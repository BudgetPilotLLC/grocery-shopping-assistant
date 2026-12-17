import Foundation

enum CatalogLoader {
    static func loadCatalog() -> [CatalogOffer] {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "csv") else {
            return []
        }
        return loadCatalog(from: url)
    }

    static func loadSampleList() -> String {
        guard let url = Bundle.main.url(forResource: "grocery-list", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else {
            return """
            Groceries:
            - 1 gal whole milk
            - 12 eggs
            - 2 lb chicken breast
            - bananas
            - rice (servings 10)
            - peanut butter
            """
        }
        return text
    }

    static func loadCatalog(from url: URL) -> [CatalogOffer] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            return []
        }
        return parseCatalog(text)
    }

    static func parseCatalog(_ text: String) -> [CatalogOffer] {
        let rows = parseCSV(text)
        guard let header = rows.first else { return [] }
        let keys = header.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        return rows.dropFirst().compactMap { row in
            let values = Dictionary(uniqueKeysWithValues: keys.enumerated().map { index, key in
                (key, index < row.count ? row[index].trimmingCharacters(in: .whitespacesAndNewlines) : "")
            })

            guard let store = values["store"], !store.isEmpty,
                  let product = values["product"], !product.isEmpty
            else {
                return nil
            }

            return CatalogOffer(
                store: store,
                product: product,
                category: values["category", default: ""],
                aliases: values["aliases", default: ""]
                    .split(separator: ";")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty },
                sizeQuantity: Double(values["size_qty", default: ""]) ?? 1,
                sizeUnit: GroceryParser.normalizeUnit(values["size_unit", default: "item"]),
                packageDescription: values["package_desc", default: ""],
                price: Double(values["price", default: ""]) ?? 0,
                servings: Double(values["servings", default: ""]) ?? 0,
                url: values["url", default: ""],
                affiliateURL: values["affiliate_url", default: ""],
                storeProductID: values["store_product_id", default: ""],
                provider: values["provider", default: ""],
                lastUpdated: values["last_updated", default: ""],
                zip: values["zip", default: ""],
                notes: values["notes", default: ""]
            )
        }
    }

    private static func parseCSV(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var isInQuotes = false
        var iterator = text.makeIterator()

        while let character = iterator.next() {
            if character == "\"" {
                if isInQuotes {
                    var peekIterator = iterator
                    if let next = peekIterator.next(), next == "\"" {
                        _ = iterator.next()
                        field.append("\"")
                    } else {
                        isInQuotes = false
                    }
                } else {
                    isInQuotes = true
                }
            } else if character == "," && !isInQuotes {
                row.append(field)
                field = ""
            } else if (character == "\n" || character == "\r") && !isInQuotes {
                if character == "\r" {
                    var peekIterator = iterator
                    if let next = peekIterator.next(), next == "\n" {
                        _ = iterator.next()
                    }
                }
                row.append(field)
                field = ""
                if row.contains(where: { !$0.isEmpty }) {
                    rows.append(row)
                }
                row = []
            } else {
                field.append(character)
            }
        }

        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            if row.contains(where: { !$0.isEmpty }) {
                rows.append(row)
            }
        }

        return rows
    }
}
