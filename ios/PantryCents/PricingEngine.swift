import Foundation

enum PricingEngine {
    static let defaultStores = ["Amazon", "Amazon Fresh", "Publix", "Aldi", "Sam's Club", "Kroger"]
    static let liveOnlyStores = ["Amazon Fresh", "Whole Foods Market", "Publix", "Walmart", "ALDI", "Winn-Dixie", "Sam's Club", "Kroger"]

    private static let weightToOunces = [
        "oz": 1.0,
        "lb": 16.0,
        "g": 0.03527396195,
        "kg": 35.27396195,
    ]

    private static let volumeToFluidOunces = [
        "fl_oz": 1.0,
        "cup": 8.0,
        "pt": 16.0,
        "qt": 32.0,
        "gal": 128.0,
    ]

    private static let countUnits: Set<String> = [
        "ct",
        "item",
        "pack",
        "bag",
        "box",
        "bunch",
        "can",
        "jar",
        "loaf",
    ]

    static func analyze(
        text: String,
        catalog: [CatalogOffer],
        stores: [String] = defaultStores,
        zip: String = ""
    ) -> BasketAnalysis {
        analyze(
            items: GroceryParser.parseNoteText(text),
            catalog: catalog,
            stores: stores,
            zip: zip
        )
    }

    static func analyze(
        items: [GroceryItem],
        catalog: [CatalogOffer],
        stores: [String] = defaultStores,
        zip: String = ""
    ) -> BasketAnalysis {
        let selectedStoreSet = Set(stores)
        // Pick the source before filtering stores so missing prices never fall back to demo data.
        let demo = catalog.allSatisfy(\.isSample)
        let allOffers = catalog.filter {
            ($0.validUntil ?? .distantFuture) > Date() && $0.isSample == demo && selectedStoreSet.contains($0.store)
                && $0.price.isFinite && $0.price > 0
                && zipMatches(offerZip: $0.zip, requestedZip: zip)
        }
        var itemResults: [ItemAnalysis] = []
        var splitTotal = 0.0
        var matchedCount = 0

        for original in items {
            let item = demo ? original : shoppingAmount(original)
            let matches = allOffers
                .map { matchOffer(item: item, offer: $0) }
                .filter { $0.score >= 0.18 && $0.packageCount > 0 }
                .sorted {
                    if $0.totalPrice != $1.totalPrice {
                        return $0.totalPrice < $1.totalPrice
                    }
                    let firstServing = $0.pricePerServing ?? 9_999
                    let secondServing = $1.pricePerServing ?? 9_999
                    if firstServing != secondServing {
                        return firstServing < secondServing
                    }
                    return $0.score > $1.score
                }

            let best = matches.first
            if let best {
                splitTotal += best.totalPrice
                matchedCount += 1
            }
            itemResults.append(ItemAnalysis(item: item, bestOffer: best, offers: matches))
        }

        let storeTotals = buildStoreTotals(itemResults: itemResults, stores: stores)
        let completeStoreTotals = storeTotals.filter { $0.missingCount == 0 }
        let cheapestSingleStore = items.isEmpty ? nil : completeStoreTotals.min {
            $0.total < $1.total
        }
        let servingPrices = itemResults.compactMap { $0.bestOffer?.pricePerServing }
        let averageServing = servingPrices.isEmpty
            ? nil
            : servingPrices.reduce(0, +) / Double(servingPrices.count)

        return BasketAnalysis(
            items: itemResults,
            missing: itemResults.filter { $0.bestOffer == nil },
            splitTotal: splitTotal.roundedToCents(),
            matchedCount: matchedCount,
            itemCount: itemResults.count,
            averagePricePerServing: averageServing?.roundedTo(places: 3),
            storeTotals: storeTotals,
            cheapestSingleStore: cheapestSingleStore,
            stores: stores,
            zip: zip
        )
    }

    // In the Florida market, compare plain milk by the gallon unless a size is given.
    static func shoppingAmount(_ item: GroceryItem) -> GroceryItem {
        guard item.unit == "item", isDairyMilk(item.name) else { return item }
        return GroceryItem(line: item.line, name: item.name, quantity: item.quantity, unit: "gal",
                           servingsRequested: item.servingsRequested)
    }

    private static func isDairyMilk(_ text: String) -> Bool {
        let tokens = GroceryParser.tokenize(text)
        return tokens.contains("milk") && tokens.isDisjoint(with: [
            "almond","soy","coconut","oat","cashew","pea","rice","hemp","flax","plant","macadamia","goat",
            "powder","powdered","evaporated","condensed","chocolate","strawberry","vanilla","flavored",
            "creamer","shake","protein","formula","yogurt","candy","bar","cookies","cream","dry","malt","mix"
        ])
    }

    private static func compatibleMilk(_ name: String, _ product: String) -> Bool {
        guard GroceryParser.tokenize(name).contains("milk") else { return true }
        if isDairyMilk(name) && !isDairyMilk(product) { return false }
        func fat(_ value: String) -> String? {
            let v = value.lowercased()
            for n in ["0","1","2"] where v.range(of: "\\b" + n + "\\s*%", options: .regularExpression) != nil { return n }
            if v.contains("whole") { return "whole" }
            if v.contains("skim") || v.contains("nonfat") || v.contains("fat free") { return "0" }
            return nil
        }
        if let requested = fat(name), requested != fat(product) { return false }
        return true
    }

    static func matchOffer(item: GroceryItem, offer: CatalogOffer) -> MatchedOffer {
        let itemTokens = GroceryParser.tokenize(item.name)
        let haystack = ([offer.product, offer.category] + offer.aliases).joined(separator: " ")
        let offerTokens = GroceryParser.tokenize(haystack)
        let overlap = itemTokens.intersection(offerTokens)
        let union = itemTokens.union(offerTokens)
        var score = union.isEmpty ? 0 : Double(overlap.count) / Double(union.count)

        let loweredName = item.name.lowercased()
        let loweredAliases = offer.aliases.map { $0.lowercased() }
        if loweredAliases.contains(loweredName) {
            score += 0.6
        } else if loweredAliases.contains(where: { loweredName.contains($0) || $0.contains(loweredName) }) {
            score += 0.35
        }
        if !itemTokens.isEmpty && itemTokens.isSubset(of: offerTokens) {
            score += 0.25
        }

        if (offer.notes == "Live provider price" || offer.notes == "Advertised special" || offer.provider == "pantrycents") && !itemTokens.isSubset(of: offerTokens) && !loweredAliases.contains(loweredName) {
            score = 0
        }
        if !compatibleMilk(item.name, offer.product) { score = 0 }
        let packageCount = packagesNeeded(item: item, offer: offer)
        let totalPrice = (offer.price * 100).rounded() * Double(packageCount) / 100
        return MatchedOffer(
            offer: offer,
            score: score,
            packageCount: packageCount,
            totalPrice: totalPrice,
            purchaseLink: buildPurchaseLink(for: offer)
        )
    }

    static func searchProducts(
        query: String,
        catalog: [CatalogOffer],
        stores: [String] = defaultStores,
        zip: String = "",
        limit: Int = 6
    ) -> [ProductSearchResult] {
        let normalizedQuery = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !normalizedQuery.isEmpty else { return [] }

        let selectedStoreSet = Set(stores)
        return catalog
            .filter { selectedStoreSet.contains($0.store) }
            .filter { zipMatches(offerZip: $0.zip, requestedZip: zip) }
            .map { ProductSearchResult(offer: $0, score: productSearchScore(query: normalizedQuery, offer: $0)) }
            .filter { $0.score >= 0.16 }
            .sorted { first, second in
                if first.score != second.score {
                    return first.score > second.score
                }
                if first.price != second.price {
                    return (first.price ?? 9_999) < (second.price ?? 9_999)
                }
                let firstServing = first.pricePerServing ?? 9_999
                let secondServing = second.pricePerServing ?? 9_999
                if firstServing != secondServing {
                    return firstServing < secondServing
                }
                if first.store != second.store {
                    return first.store < second.store
                }
                return first.name < second.name
            }
            .prefix(max(0, limit))
            .map { $0 }
    }

    static func liveCatalogOffers(from results: [ProductSearchResult]) -> [CatalogOffer] {
        var seen = Set<String>()
        return results.compactMap { result in
            guard ["store_api", "live", "promotion"].contains(result.dataSource),
                  let price = result.price,
                  price.isFinite, price > 0,
                  !result.zip.isEmpty, result.zip.lowercased() != "sample",
                  !result.store.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                return nil
            }

            let key = [
                result.provider.lowercased(),
                result.store.lowercased(),
                result.storeProductID.lowercased(),
                result.name.lowercased(),
                result.packageDescription.lowercased(),
                result.zip.lowercased(),
            ].joined(separator: "|")
            guard seen.insert(key).inserted else { return nil }

            let aliases = uniqueNonemptyStrings([
                result.listItemText,
                result.name,
                result.brand,
            ])
            let servings: Double
            if let pricePerServing = result.pricePerServing, pricePerServing > 0 {
                servings = price / pricePerServing
            } else {
                servings = 0
            }

            let size = packageSize(result.packageDescription)
            return CatalogOffer(
                store: result.store,
                product: result.name,
                category: result.category,
                aliases: aliases,
                sizeQuantity: size.0,
                sizeUnit: size.1,
                packageDescription: result.packageDescription,
                price: price,
                servings: servings,
                url: result.url,
                affiliateURL: "",
                storeProductID: result.storeProductID,
                provider: result.provider,
                lastUpdated: "",
                zip: result.zip,
                notes: result.dataSource == "promotion" ? "Advertised special" : "Live provider price"
            )
        }
    }

    static func packageSize(_ description: String) -> (Double, String) {
        let text = description.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let unknown = (1.0, "unknown")
        // Kroger lists carton count and net weight side by side. A slash
        // does not mean that each egg weighs the full carton weight.
        if let count = text.range(of: #"^\d+\s*(?:ct|count)\s*/\s*\d"#, options: .regularExpression),
           let amount = Double(text[count].prefix(while: { $0.isNumber })),
           (1...100000).contains(amount) {
            return (amount, "ct")
        }
        let pattern = #"^(?:(\d+)\s*(?:x|×|pk\s*/)\s*)?(\d+(?:\.\d+)?)(?:/(\d+))?\s*([a-z_ ]+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return unknown }
        func field(_ i: Int) -> String {
            Range(match.range(at: i), in: text).map { String(text[$0]) } ?? ""
        }
        let quantity = (Double(field(1)) ?? 1) * (Double(field(2)) ?? 0) / (Double(field(3)) ?? 1)
        let unit = GroceryParser.normalizeUnit(field(4))
        guard quantity >= 0.001, quantity <= 100000,
              baseAmount(quantity: quantity, unit: unit) != nil || countUnits.contains(unit) else { return unknown }
        return (quantity, unit)
    }

    private static func packagesNeeded(item: GroceryItem, offer: CatalogOffer) -> Int {
        guard item.quantity.isFinite, item.quantity > 0, item.quantity <= 100000 else { return 0 }
        if item.servingsRequested != nil && offer.servings <= 0 { return 0 }
        if let servingsRequested = item.servingsRequested, offer.servings > 0 {
            guard servingsRequested > 0, servingsRequested / offer.servings <= 100000 else { return 0 }
            return max(1, Int(ceil(servingsRequested / offer.servings)))
        }

        let requestedBase = baseAmount(quantity: item.quantity, unit: item.unit)
        let offerBase = baseAmount(quantity: offer.sizeQuantity, unit: offer.sizeUnit)
        if let requestedBase,
           let offerBase,
           requestedBase.unit == offerBase.unit,
           offerBase.quantity > 0 {
            let ratio = requestedBase.quantity / offerBase.quantity
            guard ratio <= 100000 else { return 0 }
            return max(1, Int(ceil(ratio - 4 * Double.ulpOfOne * ratio)))
        }

        if item.unit == offer.sizeUnit, countUnits.contains(item.unit), offer.sizeQuantity > 0 {
            return max(1, Int(ceil(item.quantity / offer.sizeQuantity)))
        }

        return item.unit == "item" ? max(1, Int(ceil(item.quantity))) : 0
    }

    private static func uniqueNonemptyStrings(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.compactMap { value in
            let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return nil }
            let key = cleaned.lowercased()
            return seen.insert(key).inserted ? cleaned : nil
        }
    }

    private static func baseAmount(quantity: Double, unit: String) -> (quantity: Double, unit: String)? {
        let normalizedUnit = GroceryParser.normalizeUnit(unit)
        if let multiplier = weightToOunces[normalizedUnit] {
            return (quantity * multiplier, "weight_oz")
        }
        if let multiplier = volumeToFluidOunces[normalizedUnit] {
            return (quantity * multiplier, "volume_fl_oz")
        }
        if normalizedUnit == "dozen" {
            return (quantity * 12, "count")
        }
        if normalizedUnit == "ct" || normalizedUnit == "item" {
            return (quantity, "count")
        }
        return nil
    }

    static func buildStoreTotals(itemResults: [ItemAnalysis], stores: [String]) -> [StorePlan] {
        stores.map { store in
            var total = 0.0
            var items: [StorePlanItem] = []
            var missing: [String] = []

            for itemResult in itemResults {
                let offers = itemResult.offers.filter { $0.offer.store == store }
                guard let best = offers.min(by: { first, second in
                    if first.totalPrice != second.totalPrice {
                        return first.totalPrice < second.totalPrice
                    }
                    return (first.pricePerServing ?? 9_999) < (second.pricePerServing ?? 9_999)
                }) else {
                    missing.append(itemResult.item.name)
                    continue
                }

                total += best.totalPrice
                items.append(StorePlanItem(itemName: itemResult.item.name, match: best))
            }

            return StorePlan(
                store: store,
                total: total.roundedToCents(),
                items: items,
                missing: missing
            )
        }
        .sorted {
            if $0.missingCount != $1.missingCount {
                return $0.missingCount < $1.missingCount
            }
            let firstTotal = $0.total == 0 ? 999_999 : $0.total
            let secondTotal = $1.total == 0 ? 999_999 : $1.total
            return firstTotal < secondTotal
        }
    }

    private static func buildPurchaseLink(for offer: CatalogOffer) -> PurchaseLink? {
        if let affiliateURL = safeURL(offer.affiliateURL) {
            return PurchaseLink(url: affiliateURL, type: .affiliate, source: "catalog-affiliate-url")
        }
        if let url = safeURL(offer.url) {
            return PurchaseLink(url: url, type: .store, source: "catalog-url")
        }
        return nil
    }

    private static func safeURL(_ value: String) -> URL? {
        guard let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host != nil
        else {
            return nil
        }
        return url
    }

    private static func productSearchScore(query: String, offer: CatalogOffer) -> Double {
        guard compatibleMilk(query, offer.product) else { return 0 }
        let queryTokens = GroceryParser.tokenize(query)
        let haystack = ([offer.product, offer.category, offer.store, offer.provider] + offer.aliases)
            .joined(separator: " ")
        let offerTokens = GroceryParser.tokenize(haystack)
        guard !queryTokens.isEmpty, !offerTokens.isEmpty else { return 0 }

        let overlap = queryTokens.intersection(offerTokens)
        let union = queryTokens.union(offerTokens)
        var score = union.isEmpty ? 0 : Double(overlap.count) / Double(union.count)

        let loweredQuery = query.lowercased()
        let loweredProduct = offer.product.lowercased()
        let loweredAliases = offer.aliases.map { $0.lowercased() }

        if loweredQuery == loweredProduct {
            score += 0.75
        } else if loweredProduct.contains(loweredQuery) {
            score += 0.35
        }
        if loweredAliases.contains(loweredQuery) {
            score += 0.55
        } else if loweredAliases.contains(where: { loweredQuery.contains($0) || $0.contains(loweredQuery) }) {
            score += 0.25
        }
        if queryTokens.isSubset(of: offerTokens) {
            score += 0.2
        }

        return score
    }

    private static func zipMatches(offerZip: String, requestedZip: String) -> Bool {
        let trimmedRequest = requestedZip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedRequest.isEmpty else { return true }
        let trimmedOffer = offerZip.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedOffer.isEmpty || trimmedOffer.lowercased() == "sample" || trimmedOffer == trimmedRequest
    }
}

extension BasketAnalysis {
    // Send only numeric pricing inputs and store identifiers. Names and links stay on device.
    func comparisonBody(demo: Bool) throws -> Data {
        let lines: [[String: Any]] = items.map { row in
            let candidates: [[String: Any]] = row.offers.map { match in
                let offer = match.offer
                return ["store": offer.store, "price": offer.price, "sample": offer.isSample,
                        "zip": offer.zip, "sizeQuantity": offer.sizeQuantity,
                        "sizeUnit": offer.sizeUnit, "servings": offer.servings]
            }
            var line: [String: Any] = ["unit": row.item.unit, "quantity": row.item.quantity, "offers": candidates]
            line["servingsRequested"] = row.item.servingsRequested
            return line
        }
        return try JSONSerialization.data(withJSONObject: [
            "stores": stores, "demo": demo, "lines": lines,
            "zip": demo ? "" : zip.trimmingCharacters(in: .whitespacesAndNewlines)
        ])
    }

    func applyingComparison(_ data: Data, demo: Bool) throws -> BasketAnalysis {
        struct Result: Decodable {
            struct Match: Decodable { let candidate, count, cents: Int }
            struct Plan: Decodable { let store: String; let cents: Int }
            let results: [[Match]]
            let demo: Bool
            let splitCents, matchedCount: Int
            let cheapest: Plan?
            let savingsCents: Int?
        }
        let result = try JSONDecoder().decode(Result.self, from: data)
        let invalid = URLError(.cannotParseResponse)
        guard result.demo == demo, result.results.count == items.count else { throw invalid }
        let rows = try items.enumerated().map { i, row in
            let matches = try result.results[i].map { entry in
                guard row.offers.indices.contains(entry.candidate), (1...100000).contains(entry.count),
                      entry.cents > 0 else { throw invalid }
                let original = row.offers[entry.candidate]
                guard original.offer.isSample == demo,
                      (original.offer.price * 100).rounded() * Double(entry.count) == Double(entry.cents)
                else { throw invalid }
                return MatchedOffer(offer: original.offer, score: original.score, packageCount: entry.count,
                    totalPrice: Double(entry.cents) / 100, purchaseLink: original.purchaseLink)
            }
            return ItemAnalysis(item: row.item, bestOffer: matches.first, offers: matches)
        }
        let plans = PricingEngine.buildStoreTotals(itemResults: rows, stores: stores)
        let best = plans.first { $0.missing.isEmpty }
        let missing = rows.filter { $0.bestOffer == nil }
        let serving = rows.compactMap { $0.bestOffer?.pricePerServing }
        let split = rows.reduce(0.0) { $0 + ($1.bestOffer?.totalPrice ?? 0) }
        guard best?.store == result.cheapest?.store,
              best.map({ ($0.total * 100).rounded() }) == result.cheapest.map({ Double($0.cents) }),
              (split * 100).rounded() == Double(result.splitCents),
              result.matchedCount == rows.count - missing.count,
              best.map({ (($0.total - split) * 100).rounded() }) == result.savingsCents.map({ Double($0) })
        else { throw invalid }
        return BasketAnalysis(cloudCompared: true, items: rows, missing: missing,
            splitTotal: Double(result.splitCents) / 100, matchedCount: result.matchedCount,
            itemCount: rows.count, averagePricePerServing: serving.isEmpty ? nil : serving.reduce(0, +) / Double(serving.count),
            storeTotals: plans, cheapestSingleStore: best, stores: stores, zip: zip)
    }
}

extension CatalogOffer {
    var isSample: Bool {
        zip.lowercased() == "sample" || notes.lowercased().contains("sample placeholder")
    }
}

private extension Double {
    func roundedToCents() -> Double {
        roundedTo(places: 2)
    }

    func roundedTo(places: Int) -> Double {
        let divisor = pow(10.0, Double(places))
        return (self * divisor).rounded() / divisor
    }
}
