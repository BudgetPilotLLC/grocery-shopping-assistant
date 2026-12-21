import XCTest
import UIKit

private final class TemporaryGatewayFailure: URLProtocol {
    static var statuses = [Int]()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let status = Self.statuses.isEmpty ? 500 : Self.statuses.removeFirst()
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"products":[]}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}


private final class OrlandoFeed: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let path = url.lastPathComponent
        let body: String
        switch path {
        case "stores":
            body = #"[{"provider_store_id":"publix-405","name":"Good Homes Plaza","banner":"Publix","zip":"34761"}]"#
        case "personal_grocery_history":
            body = #"[{"banner":"Amazon Fresh","zip":"32818","product":"Cereal","pack":"12 oz","quantity":2,"line_cents":799,"unit_cents":400,"basis":"ordered package","review":false,"purchased":"2026-12-18"}]"#
        case "fl_current_prices":
            body = #"[{"store_key":"publix-405","banner":"Publix","zip":"34761","upc":"","product_name":"Milk","package_unit":"gal","source":"receipt","captured_at":"2026-12-18","expires_at":"2099-12-22T00:00:00Z","price":3.99,"package_qty":1}]"#
        default:
            body = #"{"products":[{"id":"123","name":"Milk","store":"Kroger","zip":"32818","data_source":"live","price_type":"promo","price":3.49,"package_desc":"1 gal"}]}"#
        }
        let ok = request.value(forHTTPHeaderField:"Authorization") == "Bearer test" &&
            request.value(forHTTPHeaderField:"apikey") == "public" &&
            (path == "personal_grocery_history" ? url.absoluteString.contains("zip=eq.32818") && !url.absoluteString.contains("34761") : path == "grocery-search" || url.absoluteString.contains("34761"))
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: ok ? 200 : 403, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
final class PantryCentsCoreTests: XCTestCase {

    func testGrocerySuggestionsWorkAcrossAisles() throws {
        let examples: [(String, [String])] = [
            ("eggs", ["12 ct","18 ct"]), ("organic chicken breasts", ["1 lb","2 lb"]),
            ("brown rice", ["2 lb","5 lb"]), ("bananas", ["1 lb","2 lb"]),
            ("orange juice", ["52 fl oz","64 fl oz"]), ("wheat bread", ["16 oz","20 oz"]),
            ("peanut butter", ["16 oz","32 oz"]), ("milk chocolate", ["8 oz","16 oz"]),
            ("paper towels", ["6 ct","12 ct"]), ("Dragon fruit", ["1 ct","2 ct"])
        ]
        for (name, sizes) in examples {
            let choices = GroceryParser.grocerySuggestions(name)
            XCTAssertEqual(choices, sizes.map { $0 + " " + name }, name)
            for choice in choices {
                let item = try XCTUnwrap(GroceryParser.parseLine(choice))
                XCTAssertEqual(item.name, name)
                XCTAssertTrue(GroceryParser.grocerySuggestions(choice).isEmpty)
            }
        }
        let result = ProductSearchResult(offer: CatalogOffer(store: "Publix", product: "Red lentil crisps",
            category: "Snacks", aliases: [], sizeQuantity: 4.5, sizeUnit: "oz", packageDescription: "4.5 oz",
            price: 2, servings: 0, url: "", affiliateURL: "", storeProductID: "", provider: "", lastUpdated: "",
            zip: "32818", notes: ""), score: 1)
        XCTAssertEqual(GroceryParser.grocerySuggestions("lentil crisps", matches: [result]), ["4.5 oz lentil crisps"])
        XCTAssertEqual(GroceryParser.parseLine("4.5 oz lentil crisps")?.quantity, 4.5)
        XCTAssertTrue(GroceryParser.grocerySuggestions("3 boxes crackers").isEmpty)
    }

    func testMilkSuggestionsPreserveTypeAndParseQuantities() {
        XCTAssertEqual(GroceryParser.grocerySuggestions("  MILK "), ["1 gallon MILK", "1/2 gallon MILK"])
        for type in ["milk","whole milk","2% milk","almond milk"] {
            let rows = GroceryParser.grocerySuggestions(type).compactMap(GroceryParser.parseLine)
            XCTAssertEqual(rows.map(\.quantity), [1,0.5])
            XCTAssertEqual(rows.map(\.unit), ["gal","gal"])
            XCTAssertEqual(rows.map(\.name), [type,type])
        }
        for query in ["1 gallon milk","milk 1/2 gal","2 lb chicken","eggs 12 ct","rice x2",""] {
            XCTAssertTrue(GroceryParser.grocerySuggestions(query).isEmpty)
        }
    }

    func testPlanningPricesStaySeparate() {
        func order(_ cents:Int, _ day:String, _ review:Bool=false) -> DeliveryLine {
            DeliveryLine(banner:"Amazon Fresh",zip:"32818",purchased:day,product:"Whole milk",pack:"1 gal",basis:"ordered package",quantity:2,line_cents:2*cents,unit_cents:cents,review:review)
        }
        let paid = order(399,"2026-12-14")
        let region = RegionEstimate(label:"Bananas · per lb",reported:"2026-12-18",cents:59,ads:40,page:12)
        let items = ["Whole milk 1 gal","Whole milk 0.5 gal","Bananas","2 lb bananas","Milk"].map { GroceryListEntry(text:$0) } + [GroceryListEntry(text:"1 lb bananas",isChecked:true)]
        let prices = GroceryBudget.quotes(items,orders:[paid,order(499,"2026-12-01")], region:[region])
        XCTAssertEqual(prices.map { $0.cents },[399,59])
        XCTAssertTrue(GroceryBudget.recent([paid,order(299,paid.purchased)]).isEmpty)
        XCTAssertTrue(GroceryBudget.recent([paid,order(499,"2026-12-15",true)]).isEmpty)
    }

    func testPrivateDigitalTextAndRegionalData() {
        XCTAssertNil(ScanDraft.digitalText("Email only"))
        XCTAssertNil(ScanDraft.digitalText("<html>\nSubtotal $2.00"))
        XCTAssertNotNil(ScanDraft.digitalText("Milk $2.00\r\nSubtotal $2.00"))
        let older = RegionEstimate(label:"Apples",reported:"2026-12-11",cents:123,ads:20,page:11)
        let newest = RegionEstimate(label:"Bananas",reported:"2026-12-18",cents:59,ads:40,page:12)
        XCTAssertEqual(RegionEstimate.latest([older,newest]).map { $0.label }, ["Bananas"])
    }

    func testSixRetailerFeedToBasket() throws {
        for (key, banner, zip) in [("publix-405","Publix","34761"),("walmart-4588","Walmart","32808"),
            ("aldi-fl-32808-1768","ALDI","32808"),("winn-dixie-2269","Winn-Dixie","32826"),
            ("sams-club-6218","Sam's Club","32818"),("amazon-fresh-delivery-32818","Amazon Fresh","32818")] {
            let branch = LocalBranch(provider_store_id:key,banner:banner,name:"Orlando",zip:zip)
            let row = LocalPrice(store_key:key,banner:banner,zip:zip,upc:nil,product_name:"Whole Milk",
                package_unit:"gal",source:"weekly_ad",captured_at:"2026-12-20",expires_at:"2099-12-25T00:00:00Z",price:3.49,package_qty:1)
            let offer = try XCTUnwrap(row.offer(at:branch,shoppingZIP:"32818"),banner)
            let basket = PricingEngine.analyze(text:"whole milk",catalog:[offer],stores:[banner],zip:"32818")
            XCTAssertEqual(basket.splitTotal,3.49,banner)
            XCTAssertEqual(basket.cheapestSingleStore?.store,banner)
            if banner == "Amazon Fresh" { XCTAssertNil(row.offer(at:branch,shoppingZIP:"32801")) }
        }
    }
    func testMilkComparesWholePackagesWithoutUPCs() throws {
        func row(_ name: String, _ store: String, _ qty: Double, _ price: Double) throws -> CatalogOffer {
            let b = LocalBranch(provider_store_id: store, banner: store, name: "Orlando", zip: "32818")
            let r = LocalPrice(store_key: store, banner: store, zip: b.zip, upc: nil, product_name: name,
                package_unit: "gal", source: "receipt", captured_at: "2026-12-19", expires_at: "2099-12-25T00:00:00Z",
                price: price, package_qty: qty)
            return try XCTUnwrap(r.offer(at: b, shoppingZIP: b.zip))
        }
        let offers = try [row("Publix Whole Milk", "Publix", 1, 3.99),
                          row("Friendly Farms Whole Milk", "ALDI", 0.5, 2.29),
                          row("Great Value 2% Milk", "Walmart", 1, 3.49),
                          row("Almond Milk", "Publix", 1, 1.29),
                          row("Milk Chocolate", "ALDI", 1, 0.69)]
        func basket(_ query: String) -> BasketAnalysis {
            PricingEngine.analyze(text: query, catalog: offers, stores: ["ALDI","Publix","Walmart"], zip: "32818")
        }
        let unknown = offer(store: "ALDI", product: "Milk", aliases: ["milk"], price: 0.50)
        XCTAssertEqual(PricingEngine.analyze(text: "milk", catalog: [unknown], stores: ["ALDI"]).matchedCount, 0)
        XCTAssertEqual(basket("milk").splitTotal, 3.49)
        XCTAssertEqual(basket("milk").cheapestSingleStore?.store, "Walmart")
        XCTAssertEqual(basket("milk").items.first?.item.unit, "gal")
        XCTAssertEqual(basket("whole milk").splitTotal, 3.99)
        XCTAssertEqual(basket("a gallon of whole milk").splitTotal, 3.99)
        XCTAssertEqual(basket("half gallon of whole milk").splitTotal, 2.29)
        XCTAssertEqual(basket("milk 1/2 gal").splitTotal, 2.29)
        XCTAssertEqual(basket("2% milk").splitTotal, 3.49)
        XCTAssertEqual(basket("1% milk").matchedCount, 0)
        XCTAssertEqual(basket("almond milk").splitTotal, 1.29)
        XCTAssertNotEqual(offers[0].storeProductID, offers[3].storeProductID)
        var draft = ScanDraft(product: "Whole milk", price: "3.99", size: "1", unit: "gal")
        XCTAssertNotNil(draft.contribution(store: "publix-405", day: "2026-12-19", consent: true))
        draft.barcode = "123"
        XCTAssertNil(draft.contribution(store: "publix-405", day: "2026-12-19", consent: true))
    }
    func testOrlandoStoreAndPromotionRequests() async throws {
        let settings = URLSessionConfiguration.ephemeral
        settings.protocolClasses = [OrlandoFeed.self]
        let session = URLSession(configuration: settings)
        defer { session.invalidateAndCancel() }
        var auth = PantryAuthConfiguration.fromBundle()
        auth.supabaseURL = PantryAuthConfiguration.defaultSupabaseURL
        auth.supabaseAnonKey = "public"
        let config = PantryBackendConfiguration(mode: .supabase, baseURL: "", token: "", signInProvider: .none)
        let client = BackendClient(configuration: config, userAccessToken: "test", auth: auth, session: session)
        let branches: [LocalBranch] = try await client.localRows("stores", zip: "32818")
        let prices: [LocalPrice] = try await client.localRows("fl_current_prices", zip: "32818")
        let branch = try XCTUnwrap(branches.first)
        let delivery: [DeliveryLine] = try await client.localRows("personal_grocery_history", zip:"32818")
        XCTAssertEqual(delivery.first?.checkedPrice,false)
        let milk = try XCTUnwrap(prices.first?.offer(at: branch, shoppingZIP: "32818"))
        let search = try await client.searchProducts(query: "milk", stores: ["Kroger"], zip: "32818")
        let offers = PricingEngine.liveCatalogOffers(from: search) + [milk]
        let result = PricingEngine.analyze(text: "milk", catalog: offers, stores: ["Publix","Kroger"], zip: "32818")
        XCTAssertEqual(result.splitTotal, 3.49)
        XCTAssertEqual(result.items.first?.bestOffer?.offer.notes, "Advertised special")
        XCTAssertEqual(result.storeTotals.last?.total, 3.99)
    }

    func testOnlyUnambiguousPairsAllowUnrelatedRepeatReview() {
        let receipt = "MILK 3.99\nBLUEBERRY MUFFINS F 5.59\nCORN MUFFINS .00\nEGGS 4.99\nEGGS 0.00"
        let rows = ScanDraft.lines(receipt)
        XCTAssertFalse(ScanDraft.requiresBatchReview(receipt, rows: rows))
        XCTAssertEqual(rows.map(\.deal), ["","bogo","free","bogo","free"])
        for extra in ["\nCOUPON 0.50", "\nUNKNOWN 0.00", "\nDISCOUNT -1.00", "\nMILK 3.99\nMILK 0.00"] {
            XCTAssertTrue(ScanDraft.requiresBatchReview(receipt + extra, rows: ScanDraft.lines(receipt + extra)))
        }
    }
    func testOrlandoPriceFeedKeepsBranchesSeparate() throws {
        XCTAssertEqual(LocalBranch.market("32818"), LocalBranch.market("34761"))
        XCTAssertNotEqual(LocalBranch.market("32818"), LocalBranch.market("33602"))
        XCTAssertNil(LocalBranch.market("328"))
        let store = LocalBranch(provider_store_id: "publix-405", banner: "Publix", name: "Good Homes Plaza", zip: "34761")
        let other = LocalBranch(provider_store_id: "publix-605", banner: "Publix", name: "Other", zip: "32839")
        for source in ["receipt", "weekly_ad"] {
            let row = LocalPrice(store_key: store.id, banner: store.banner, zip: store.zip, upc: "012345678905",
                product_name: "Whole milk", package_unit: "gal", source: source, captured_at: "2026-12-18",
                expires_at: "2026-12-21T00:00:00.123456+00:00", price: 3.99, package_qty: 1)
            let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-19T10:00:00Z"))
            XCTAssertNil(row.offer(at: other, shoppingZIP: "32818", now: now))
            XCTAssertNil(row.offer(at: store, shoppingZIP: "33602", now: now))
            XCTAssertNil(row.offer(at: store, shoppingZIP: "32818", now: .distantFuture))
            var offer = try XCTUnwrap(row.offer(at: store, shoppingZIP: "32818", now: now))
            XCTAssertTrue(offer.notes.contains(source == "receipt" ? "Verified price" : "Advertised special"))
            offer.validUntil = .distantFuture
            let basket = PricingEngine.analyze(text: "milk\nalmond milk", catalog: [offer], stores: ["Publix"], zip: "32818")
            XCTAssertEqual(basket.splitTotal, 3.99)
            XCTAssertEqual(basket.matchedCount, 1)
            XCTAssertNil(basket.cheapestSingleStore)
            XCTAssertNoThrow(try basket.comparisonBody(demo: false))
        }
    }

    func testCloudMergeKeepsBothDevicesAndIntentionalClears() {
        let milk = GroceryListEntry(text: "Milk")
        let bread = GroceryListEntry(text: "Bread")
        let eggs = GroceryListEntry(text: "Eggs")
        var renamed = milk
        renamed.text = "Whole milk"
        var checked = milk
        checked.isChecked = true
        let merged = ListCheckpoint(base: [milk], current: [bread, checked]).merged(with: [renamed, eggs])
        XCTAssertEqual(merged.map(\.text), ["Bread", "Whole milk", "Eggs"])
        XCTAssertTrue(merged[1].isChecked)
        XCTAssertEqual(ListCheckpoint(base: [milk], current: []).merged(with: [milk, eggs]), [eggs])
        XCTAssertEqual(ListCheckpoint(base: [milk], current: [milk]).merged(with: []), [])
    }

    func testOfflineListStateSurvivesRelaunchAndClearsWithAccount() {
        let user = UUID().uuidString
        let milk = GroceryListEntry(text: "Milk")
        PantryStorage.cacheList(.init(base: [milk], current: []), for: user)
        XCTAssertEqual(PantryStorage.checkpoint(user)?.base, [milk])
        XCTAssertEqual(PantryStorage.checkpoint(user)?.current, [])
        XCTAssertNil(PantryStorage.checkpoint(UUID().uuidString))
        PantryStorage.removeListEntries(forUserID: user)
        XCTAssertNil(PantryStorage.checkpoint(user))
    }

    func testReceiptReplenishmentDeduplicatesAndKeepsCheckedState() {
        let milk = GroceryListEntry(text: "Milk", isChecked: true)
        let rows = ScanDraft.lines("MILK F 3.99\nCORN MUFFINS 0.00\nEGGS 4.99\nEGGS 4.99\nTAX 1.00\nVISA 12.12")
        let updated = ScanDraft.shoppingList([milk], adding: rows)
        XCTAssertEqual(updated.map(\.text), ["Corn Muffins", "Eggs", "Milk"])
        XCTAssertEqual(updated.last, milk)
        XCTAssertEqual(ScanDraft.shoppingList(updated, adding: rows), updated)
    }

    func testGoogleCallbackOnlyAcceptsOneCodeAtExpectedRoute() throws {
        XCTAssertEqual(try SupabaseAuthClient.googleCode(URL(string: "pantrycents://auth/confirm?code=one")!), "one")
        for value in ["https://auth/confirm?code=x","pantrycents://auth/reset?code=x","pantrycents://auth/confirm?code=x&code=y","pantrycents://auth/confirm?error=denied","pantrycents://auth/confirm#access_token=x"] {
            XCTAssertThrowsError(try SupabaseAuthClient.googleCode(URL(string: value)!))
        }
    }

    func testAutomaticCloudSaveRequiresOwnLoadedAndChangedList() {
        let list = [GroceryListEntry(text: "milk")]
        XCTAssertFalse(CloudListSavePolicy.shouldSave(owner: "a", session: "a", snapshot: nil, current: list))
        XCTAssertFalse(CloudListSavePolicy.shouldSave(owner: "a", session: "b", snapshot: list, current: []))
        XCTAssertFalse(CloudListSavePolicy.shouldSave(owner: "a", session: "a", snapshot: list, current: list))
        XCTAssertTrue(CloudListSavePolicy.shouldSave(owner: "a", session: "a", snapshot: list, current: []))
        XCTAssertTrue(CloudListSavePolicy.shouldSave(owner: "a", session: "a", snapshot: [], current: list))
    }

    func testDuplicateSignupErrors() throws {
        for code in ["email_exists", "user_already_exists", "email_not_confirmed", "over_email_send_rate_limit"] {
            let data = try JSONEncoder().encode(["error_code": code])
            let error = try JSONDecoder().decode(SupabaseAuthError.self, from: data)
            XCTAssertEqual(error.isDuplicateEmail, code.hasSuffix("_exists"))
        }
    }

    func testReceiptUnitsForReview() {
        let lines = ScanDraft.lines("Milk 1 Gallon 3.99\nEggs 12 Count 4.99\nJuice 52 Fluid Ounces 3.49\nSpaghetti 16 Ounces 1.29")
        XCTAssertEqual(lines.map { $0.size + " " + $0.unit }, ["1 gal","12 ct","52 fl oz","16 oz"])
        XCTAssertEqual(ScanDraft.lines("Apples 2 lb 32 oz 3.99").first?.size,"")
    }

    func testWholeFoodsPilotBasket() {
        let branch = LocalBranch(provider_store_id:"whole-foods-10580",banner:"Whole Foods Market",name:"Winter Park North",zip:"32789")
        let values = [("Cauliflower",4.43,"ct"),("Honeycrisp Apples",3.66,"lb"),("Navel Oranges",2.54,"lb"),("Granny Smith Apples",2.77,"lb"),("Pomegranate",4.43,"ct")]
        let offers = values.compactMap { name, price, unit in
            LocalPrice(store_key:branch.id,banner:branch.banner,zip:branch.zip,upc:"",product_name:"Organic "+name,package_unit:unit,source:"weekly_ad",captured_at:"2026-12-20T13:23:08.839635+00:00",expires_at:"2099-12-25T05:00:00+00:00",price:price,package_qty:1).offer(at:branch,shoppingZIP:"32818",now:Date(timeIntervalSince1970:1800000000))
        }
        let basket = PricingEngine.analyze(text:values.map{$0.0}.joined(separator:"\n"),catalog:offers,stores:[branch.banner],zip:"32818")
        XCTAssertEqual(basket.matchedCount,5)
        XCTAssertEqual(basket.splitTotal,17.83,accuracy:0.001)
    }
    func testFreshOrder() {
        let text = """
        Order Details fresh
        Ordered November 3, 2025
        Orlando FL 32818
        Item(s) Subtotal: $35.44
        Items in your order (4)
        365 by Whole Foods Market Pretzels 24 oz $10.44
        Qty: 2
        Chicken breast $25.00
        Qty: 2
        Weight: 8.96 lb ($2.79/lb)
        """
        let items = DeliveryLine.parse(text)
        XCTAssertEqual(items.first?.banner,"Amazon Fresh")
        XCTAssertEqual(items.first?.unit_cents,522)
        XCTAssertEqual(items.first?.checkedPrice,true)
        XCTAssertEqual(items.last?.checkedPrice,true)
        XCTAssertFalse(DeliveryLine.clearPack("Cereal pack of 2 12 oz"))
        XCTAssertFalse(DeliveryLine.clearPack("Cereal 2 x 12 oz"))
        XCTAssertTrue(DeliveryLine.clearPack("Cereal 12 oz"))
        XCTAssertEqual(items.last?.unit_cents,279)
        XCTAssertEqual(items.last?.basis,"lb")
        XCTAssertEqual(DeliveryLine.parse(text.replacingOccurrences(of:"Details fresh",with:"Details Whole Foods Market")).first?.banner,"Whole Foods Market")
        XCTAssertTrue(DeliveryLine.parse(text.replacingOccurrences(of:"35.44",with:"35.45")).isEmpty)
        XCTAssertTrue(DeliveryLine.parse(text.replacingOccurrences(of:"(4)",with:"(3)")).isEmpty)
    }
    func testReceiptPhotoRecognition() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 250)).image { canvas in
            UIColor.white.setFill()
            canvas.fill(CGRect(x: 0, y: 0, width: 800, height: 250))
            for (text, x, y) in [("MILK", 30, 30), ("3.99", 600, 30), ("TOTAL", 30, 140), ("3.99", 600, 140)] {
                (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 52), .foregroundColor: UIColor.black])
            }
        }
        let text = try ScanReader.recognize([image], receipt: true)
        XCTAssertEqual(ScanDraft.lines(text).map(\.cents), [399], text)
    }

    func testBarcodePhotoRecognition() throws {
        // UPC-A 036000291452, encoded with guard bars and quiet zones.
        let left = ["0001101","0011001","0010011","0111101","0100011","0110001","0101111","0111011","0110111","0001011"]
        let right = [2,9,1,4,5,2].map { left[$0] }.joined().map { $0 == "1" ? "0" : "1" }.joined()
        let bars = "101" + [0,3,6,0,0,0].map { left[$0] }.joined() + "01010" + right + "101"
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 400), format: format).image { canvas in
            UIColor.white.setFill()
            canvas.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
            UIColor.black.setFill()
            for (i, bar) in bars.enumerated() where bar == "1" {
                canvas.fill(CGRect(x: 62 + i * 5, y: 50, width: 5, height: 300))
            }
        }
        let code = try ScanReader.recognize([image], receipt: false)
        XCTAssertEqual(ScanDraft.upc(code), "036000291452")
    }

    func testReceiptEndAndAddressVariants() {
        let labels = ["a":"Publix \u{b7} Orlando, 5265 S John Young Pkwy 32839"]
        let header = "PUBLIX\n5265 South John Young Parkway"
        XCTAssertEqual(ScanDraft.branch(header, labels: labels), "a")
        XCTAssertEqual(ScanDraft.branch(header + " FL 32818", labels: labels), "")
        XCTAssertEqual(ScanDraft.branch(header, labels: labels.merging(["b":labels["a"]!]) { a,_ in a }), "")
        let receipt = "MILK 3.00\nEGGS\n2.50\nSUB-TOTAL 5.50\nTHANK YOU 5.50"
        XCTAssertEqual(ScanDraft.lines(receipt).map(\.product), ["MILK","EGGS"])
        XCTAssertTrue(ScanDraft.allowsAutomaticSharing(receipt))
        XCTAssertFalse(ScanDraft.allowsAutomaticSharing(receipt + "\nCOUPON 0.50"))
    }

    func testFreeCompanionAndSavingsFooter() throws {
        let rows = ScanDraft.lines("BLUEBERRY MUFFINS F 5.59\nCORN MUFFINS F $0.00\nMILK 3.99\nTOTAL 9.58")
        XCTAssertEqual(rows.map(\.deal), ["bogo","free",""])
        XCTAssertEqual(rows[1].matchingItem?["cents"] as? Int, 0)
        XCTAssertNil(rows[1].cents)
        XCTAssertTrue(ScanDraft.allowsAutomaticSharing("MILK 3.99\nTOTAL SAVINGS 0.99\nTHANK YOU FOR SHOPPING"))
        XCTAssertFalse(ScanDraft.allowsAutomaticSharing("CORN MUFFINS 0.00"))
        XCTAssertEqual(ScanDraft.lines("MILK 3.99\nCOUPON -0.50\nEGGS 3.50").map(\.deal), ["possible",""])
    }

    func testReceiptOptInCannotTransferBetweenAccounts() {
        let capture = ScanAuthorization(user: "first", automatic: true)
        XCTAssertTrue(capture.permitsSharing(activeUser: "first", enabled: true))
        XCTAssertFalse(capture.permitsSharing(activeUser: "second", enabled: true))
        XCTAssertFalse(capture.permitsSharing(activeUser: nil, enabled: true))
        XCTAssertFalse(capture.permitsSharing(activeUser: "first", enabled: false))
        XCTAssertFalse(ScanAuthorization(user: "first", automatic: false).permitsSharing(activeUser: "first", enabled: true))
    }

    func testReceiptMetadataDoesNotEnterEitherSubmissionPath() {
        var item = ScanDraft(product: "Milk", price: "3.49", barcode: "036000291452", size: "1", unit: "gal", receipt: true)
        XCTAssertNotNil(item.contribution(store: "publix-405", day: "2026-12-14", consent: true))
        XCTAssertNotNil(item.matchingItem)
        for name in ["CUSTOMER JANE DOE", "name@example.com", "CARD 1234", "555-123-4567", "MEMBER ID", "ADDRESS 12 MAIN"] {
            item.product = name
            XCTAssertNil(item.matchingItem)
            XCTAssertNil(item.contribution(store: "publix-405", day: "2026-12-14", consent: true))
            item.product = "Milk"
            item.companion = name
            XCTAssertNil(item.matchingItem)
            item.companion = ""
        }
    }

    func testPublixPairs() {
        let rows = ScanDraft.lines("BLUEBERRY MUFFINS F 5.59\nCORN MUFFINS .00\nGM CTC CRL GS F 8.99\nGM CTC CRL GS 0.00\nPILLS GRANDS SOUTHERN 20C F 6.29\nPILLS GRANDS SOUTHERN 20C F 0.00\nNESTLE MINI CHOC CHIP 5.07\nPRETZELS PEANUTBUTTER PBX F 5.99\nPUBLIX MILK RF GREEN GA F 3.99")
        XCTAssertEqual(rows.count, 9)
        XCTAssertEqual(rows.filter { $0.deal == "bogo" }.map(\.companion), ["CORN MUFFINS","GM CTC CRL GS","PILLS GRANDS SOUTHERN 20C"])
        XCTAssertEqual(rows.compactMap(\.cents).reduce(0,+), 3592)
        XCTAssertEqual(rows.filter { $0.deal == "bogo" }.compactMap(\.cents).reduce(0,+), 2087)
        XCTAssertEqual(ScanDraft.lines("MILK 3.99\nTEA 0.00").first?.deal, "")
    }

    func testPrivateMatching() throws {
        let rows = ScanDraft.lines("PUBLIX MILK 4.29\nEGGS 12 CT 2.50\nTOTAL 6.79")
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first?.matchingItem?["cents"] as? Int, 429)
        XCTAssertEqual(rows.last?.matchingItem?["pack"] as? String, "12 ct")
        XCTAssertNil(ScanDraft(product: "Customer 23456789", price: "2.00", receipt: true).matchingItem)
    }

    func testGoodHomesPlaza() {
        let stores = ["publix-405":"Publix \u{b7} Ocoee, 8863 W Colonial Dr 34761"]
        for receipt in ["Publix 8863 West Colonial Drive Ocoee FL 34761", "PUBLIX\nGOOD HOMES PLAZA", "Publix Store #0405 34761"] {
            XCTAssertEqual(ScanDraft.branch(receipt, labels: stores), "publix-405")
        }
        XCTAssertEqual(ScanDraft.branch("Publix 34761", labels: stores), "")
        XCTAssertEqual(ScanDraft.branch("Publix Good Homes Plaza 32818", labels: stores), "")
    }

    func testReceiptAutofill() throws {
        let rows = ScanDraft.lines("MILK 1 GAL 036000291452 3.12 F\nJUICE 52 FL OZ\n$3.75\nCOUPON 2.00\nCARD 036000291452 4.00\nEGGS 036000291453 2.00\nBANANA 2 @ 0.50 1.00")
        XCTAssertEqual(rows.map(\.product), ["MILK","JUICE"])
        XCTAssertEqual(rows.map(\.barcode), ["036000291452",""])
        XCTAssertEqual(rows.map(\.size), ["1","52"])
        XCTAssertEqual(rows.map(\.unit), ["gal","fl oz"])
        let labels = ["a":"ALDI · Orlando, 1768 N John Young Parkway 32808"]
        XCTAssertEqual(ScanDraft.branch("ALDI\n1768 N John Young Parkway\nOrlando FL 32808", labels: labels), "a")
        XCTAssertEqual(ScanDraft.branch("ALDI 32808", labels: labels), "")
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-18T15:00:00Z"))
        XCTAssertNotNil(ScanDraft.receiptDay("12/17/26", now: now))
        XCTAssertNil(ScanDraft.receiptDay("12/17/26 12/18/26", now: now))
        XCTAssertNil(ScanDraft.receiptDay("11/01/26", now: now))
    }

    func testReceiptReviewAndConsent() throws {
        let rows = ScanDraft.lines("MILK 3.99 F\nEGGS $2.25\nTAX 0.10\nTOTAL 6.34\nVISA 6.34\nCARD 123456789 0.99")
        XCTAssertEqual(rows.map(\.cents), [399,225])
        var row = try XCTUnwrap(rows.first)
        row.barcode = "0036000291452"
        row.size = "1"
        XCTAssertNil(row.contribution(store: "pilot", day: "2026-12-17", consent: false))
        let body = try XCTUnwrap(row.contribution(store: "pilot", day: "2026-12-17", consent: true))
        XCTAssertEqual(body["upc"] as? String, "036000291452")
        XCTAssertEqual(Set(body.keys), Set(["upc","size","product","store","unit","cents","source","day","consent"]))
        XCTAssertNil(ScanDraft.upc("036000291453"))
        XCTAssertNil(ScanDraft.upc("000000000000"))
        row.price = "1.005"
        XCTAssertNil(row.cents)
    }
    func testSearchRetriesTransientGatewayFailureOnlyOnce() async throws {
        let settings = URLSessionConfiguration.ephemeral
        settings.protocolClasses = [TemporaryGatewayFailure.self]
        let session = URLSession(configuration: settings)
        defer { session.invalidateAndCancel() }
        var auth = PantryAuthConfiguration.fromBundle()
        auth.supabaseAnonKey = "public"
        let config = PantryBackendConfiguration(mode: .supabase, baseURL: "", token: "", signInProvider: .none)
        let client = BackendClient(configuration: config, userAccessToken: "test", auth: auth, session: session)
        TemporaryGatewayFailure.statuses = [502, 200]
        _ = try await client.searchProducts(query: "milk", stores: ["Kroger"], zip: "45202")
        XCTAssertTrue(TemporaryGatewayFailure.statuses.isEmpty)
        for sequence in [[504, 504, 200], [429, 200], [401, 200]] {
            TemporaryGatewayFailure.statuses = sequence
            do {
                _ = try await client.searchProducts(query: "milk", stores: ["Kroger"], zip: "45202")
                XCTFail("Unexpected search success")
            } catch is BackendClientError {
                XCTAssertEqual(TemporaryGatewayFailure.statuses, [200])
            }
        }
    }
    func testCartonCountAndNetWeightAreNotMultipliers() {
        for description in ["12 ct / 24 oz", "12 CT/24 OZ", "12 count / 24 ounces"] {
            let size = PricingEngine.packageSize(description)
            XCTAssertEqual(size.0, 12)
            XCTAssertEqual(size.1, "ct")
        }
        XCTAssertEqual(PricingEngine.packageSize("6 x 12 fl oz").0, 72)
    }
    func testHostedSearchAndPackageSizes() throws {
        let config = PantryBackendConfiguration(mode: .supabase, baseURL: "https://example.org", token: "private", signInProvider: .none)
        var auth = PantryAuthConfiguration.fromBundle()
        auth.supabaseAnonKey = "public"
        let request = try BackendClient.productSearchRequest(configuration: config, userAccessToken: "session",
            query: "milk", stores: ["Aldi", "Kroger"], zip: "45202", limit: 4, auth: auth)
        XCTAssertEqual(request.url?.host, PantryAuthConfiguration.defaultSupabaseURL.host)
        XCTAssertEqual(request.url?.path, "/functions/v1/grocery-search")
        XCTAssertFalse(request.url!.absoluteString.contains("Aldi"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "public")
        XCTAssertNil(request.value(forHTTPHeaderField: "X-Grocery-Token"))
        XCTAssertEqual(PricingEngine.packageSize("1/2 gal").0, 0.5)
        XCTAssertEqual(GroceryParser.parseLine("1/2 gal milk")?.quantity, 0.5)
        XCTAssertEqual(GroceryParser.parseLine("1/2 gal milk")?.unit, "gal")
        XCTAssertEqual(PricingEngine.packageSize("12 ct").0, 12)
        XCTAssertEqual(PricingEngine.packageSize("6 x 12 fl oz").0, 72)
        XCTAssertEqual(PricingEngine.packageSize("variable").1, "unknown")
    }
    func testHostedBasketUsesOfferIndicesAndRejectsStaleTotals() throws {
        let prices = [offer(store: "Aldi", product: "Milk", aliases: ["milk"], sizeUnit: "gal", price: 3, zip: "32801")]
        let basket = PricingEngine.analyze(text: "milk", catalog: prices, stores: ["Aldi"], zip: "32801")
        let request = try basket.comparisonBody(demo: false)
        XCTAssertFalse(String(decoding: request, as: UTF8.self).lowercased().contains("milk"))
        let response = #"{"demo":false,"results":[[{"candidate":0,"count":1,"cents":300}]],"matchedCount":1,"splitCents":300,"cheapest":{"store":"Aldi","cents":300},"savingsCents":0}"#
        let compared = try basket.applyingComparison(Data(response.utf8), demo: false)
        XCTAssertTrue(compared.cloudCompared)
        XCTAssertEqual(compared.splitSavings, 0)
        XCTAssertThrowsError(try basket.applyingComparison(Data(response.replacingOccurrences(of: "300", with: "100").utf8), demo: false))
    }
    func testRecoveryRoutingAndDeletionScope() throws {
        XCTAssertTrue(SupabaseAuthClient.isRecoveryLink(URL(string: "pantrycents://auth/confirm#type=recovery")!))
        XCTAssertFalse(SupabaseAuthClient.isRecoveryLink(URL(string: "pantrycents://auth/confirm#type=signup")!))
        let config = PantryAuthConfiguration(supabaseURL: PantryAuthConfiguration.defaultSupabaseURL,
            supabaseAnonKey: "anon-public-key", appleRedirectURL: nil, appleSignInEnabled: false,
            googleIOSClientID: "", googleReversedClientID: "", googleSignInEnabled: false)
        var user = testAuthSession()
        let request = try SupabaseAuthClient.deletionRequest(configuration: config, user: user)
        XCTAssertEqual(request.url?.path, "/functions/v1/delete-account")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(try JSONDecoder().decode([String:String].self, from: XCTUnwrap(request.httpBody)), ["confirm":"DELETE"])
        user.expiresAt = .distantPast
        XCTAssertThrowsError(try SupabaseAuthClient.deletionRequest(configuration: config, user: user))
    }
    func testProviderBasketRejectsSamplesAndOtherZIPs() {
        let prices = [
            offer(store: "Aldi", product: "Milk", aliases: ["milk"], sizeUnit: "gal", price: 1, zip: "Sample"),
            offer(store: "Kroger", product: "Milk", aliases: ["milk"], sizeUnit: "gal", price: 2, zip: "45202"),
            offer(store: "Kroger", product: "Milk", aliases: ["milk"], sizeUnit: "gal", price: 4, zip: "32801"),
        ]
        let result = PricingEngine.analyze(text: "milk", catalog: prices, stores: ["Aldi", "Kroger"], zip: "32801")
        XCTAssertEqual(result.splitTotal, 4)
        XCTAssertEqual(result.cheapestSingleStore?.store, "Kroger")
        XCTAssertEqual(PricingEngine.analyze(text: "milk", catalog: prices, stores: ["Aldi"], zip: "32801").matchedCount, 0)
    }

    func testNinthOfferCountsForStoreTotals() {
        let cheap = offer(store: "Aldi", product: "Milk", aliases: ["milk"], sizeUnit: "gal", price: 1)
        let other = offer(store: "Publix", product: "Milk", aliases: ["milk"], sizeUnit: "gal", price: 3)
        let result = PricingEngine.analyze(text: "milk", catalog: Array(repeating: cheap, count: 8) + [other], stores: ["Aldi", "Publix"])
        XCTAssertEqual(result.storeTotals.first { $0.store == "Publix" }?.missingCount, 0)
    }
    func testSharedInputValidationBoundsAndNormalizesValues() {
        XCTAssertTrue(PantryInput.isValidEmail(" Haley@example.com "))
        XCTAssertTrue(PantryInput.isValidEmail("haley+shopping@example.com"))
        XCTAssertFalse(PantryInput.isValidEmail("not-an-email"))
        XCTAssertFalse(PantryInput.isValidEmail("haley @example.com"))
        XCTAssertFalse(PantryInput.isValidEmail("haley@exam<ple.com"))
        XCTAssertTrue(PantryInput.isValidPassword(String(repeating: "a", count: 8)))
        XCTAssertFalse(PantryInput.isValidPassword(String(repeating: "a", count: 257)))
        XCTAssertEqual(PantryInput.verificationCode("12a34 5678"), "12345678")
        XCTAssertEqual(PantryInput.zipCode("30301 1234"), "30301-1234")
        XCTAssertTrue(PantryInput.isCompleteZIPCode("30301-1234"))
        XCTAssertFalse(PantryInput.isCompleteZIPCode("303"))
    }

    func testGroceryInputIsBoundedAtTheModelLayer() {
        let longItem = String(repeating: "a", count: PantryInput.maxGroceryItemLength + 20)
        XCTAssertEqual(
            GroceryListEntry.cleanedText(longItem).count,
            PantryInput.maxGroceryItemLength
        )
        XCTAssertEqual(
            GroceryListEntry.cleanedText("O'Brien's milk\u{0000} 2%"),
            "O'Brien's milk 2%"
        )

        let longList = Array(
            repeating: "milk",
            count: PantryInput.maxGroceryListItems + 10
        ).joined(separator: "\n")
        XCTAssertEqual(
            GroceryListEntry.entries(fromNoteText: longList).count,
            PantryInput.maxGroceryListItems
        )
    }

    func testParserParsesCommonGroceryLines() {
        let items = GroceryParser.parseNoteText(
            """
            Groceries:
            - 1 gal whole milk
            - 12 eggs
            - rice (servings 10)
            bananas x2
            """
        )

        XCTAssertEqual(items.map(\.name), ["whole milk", "eggs", "rice", "bananas"])
        XCTAssertEqual(items[0].quantity, 1)
        XCTAssertEqual(items[0].unit, "gal")
        XCTAssertEqual(items[1].quantity, 12)
        XCTAssertEqual(items[1].unit, "item")
        XCTAssertEqual(items[2].servingsRequested, 10)
        XCTAssertEqual(items[3].quantity, 2)
        XCTAssertEqual(items[3].unit, "ct")
    }

    func testPricingAnalyzesSplitBasket() {
        let catalog = [
            offer(store: "Aldi", product: "Whole Milk", aliases: ["milk", "whole milk"], sizeUnit: "gal", price: 3.15),
            offer(store: "Publix", product: "Whole Milk", aliases: ["milk", "whole milk"], sizeUnit: "gal", price: 4.49),
            offer(store: "Aldi", product: "Large Eggs", aliases: ["eggs"], sizeQuantity: 12, price: 2.89),
            offer(store: "Publix", product: "Large Eggs", aliases: ["eggs"], sizeQuantity: 12, price: 3.69),
        ]

        let analysis = PricingEngine.analyze(
            text: "- milk\n- 12 eggs",
            catalog: catalog,
            stores: ["Aldi", "Publix"]
        )

        XCTAssertEqual(analysis.itemCount, 2)
        XCTAssertEqual(analysis.matchedCount, 2)
        XCTAssertEqual(analysis.splitTotal, 6.04)
        XCTAssertEqual(analysis.cheapestSingleStore?.store, "Aldi")
    }

    func testKrogerIsAvailableAsALiveOnlyStore() {
        XCTAssertTrue(PricingEngine.defaultStores.contains("Kroger"))
        XCTAssertTrue(PricingEngine.liveOnlyStores.contains("Kroger"))
    }

    func testImportURLAcceptsShortcutsText() {
        let url = URL(string: "pantrycents://import?text=Groceries%3A%0A-%20milk%0A-%20eggs")!

        XCTAssertEqual(ListImportURL.text(from: url), "Groceries:\n- milk\n- eggs")
    }

    func testImportURLRejectsUnexpectedScheme() {
        let url = URL(string: "https://example.com/import?text=milk")!

        XCTAssertNil(ListImportURL.text(from: url))
    }

    func testListEntriesIgnoreHeadingsAndTrackActiveText() {
        let entries = GroceryListEntry.entries(
            fromNoteText: "Groceries:\n- milk\n- eggs\nPublix:\n- bananas"
        )

        XCTAssertEqual(entries.map(\.text), ["milk", "eggs", "bananas"])

        var checkedEntries = entries
        checkedEntries[1].isChecked = true
        XCTAssertEqual(checkedEntries.activeNoteText, "milk\nbananas")
        XCTAssertEqual(checkedEntries.allNoteText, "milk\neggs\nbananas")
        XCTAssertEqual(checkedEntries.activeCount, 2)
        XCTAssertEqual(checkedEntries.checkedCount, 1)
    }

    func testListEntryCleanupSupportsChecklistEditing() {
        XCTAssertEqual(GroceryListEntry.cleanedText("- milk # cold section"), "milk")
        XCTAssertEqual(GroceryListEntry.cleanedText("[x] eggs"), "eggs")
        XCTAssertEqual(GroceryListEntry.cleanedText("todo: bananas"), "bananas")
    }

    func testProductSearchFindsGenericCatalogMatches() {
        let catalog = [
            offer(store: "Aldi", product: "Whole Milk", aliases: ["milk", "whole milk"], sizeUnit: "gal", price: 3.15),
            offer(store: "Publix", product: "Publix Whole Milk", aliases: ["milk", "whole milk"], price: 4.49),
            offer(store: "Aldi", product: "Large Eggs", aliases: ["eggs"], sizeQuantity: 12, price: 2.89),
        ]

        let matches = PricingEngine.searchProducts(
            query: "milk",
            catalog: catalog,
            stores: ["Aldi", "Publix"],
            limit: 3
        )

        XCTAssertEqual(matches.count, 2)
        XCTAssertTrue(matches.contains { $0.name == "Whole Milk" })
        XCTAssertTrue(matches.allSatisfy { $0.listItemText.contains("Milk") })
    }

    func testProductSearchFiltersStoresAndKeepsSampleZipRows() {
        let catalog = [
            offer(store: "Aldi", product: "Large Eggs", aliases: ["eggs"], sizeQuantity: 12, price: 2.89),
            offer(store: "Publix", product: "Large Eggs", aliases: ["eggs"], sizeQuantity: 12, price: 3.69),
        ]

        let matches = PricingEngine.searchProducts(
            query: "eggs",
            catalog: catalog,
            stores: ["Aldi"],
            zip: "30301",
            limit: 3
        )

        XCTAssertEqual(matches.map(\.store), ["Aldi"])
    }

    func testLiveStoreResultsBecomeComparisonOffers() throws {
        let liveResult = ProductSearchResult(
            id: "store-api:kroger-milk",
            name: "Simple Truth Organic Whole Milk",
            listItemText: "Simple Truth Organic Whole Milk",
            category: "Dairy",
            store: "Kroger",
            provider: "kroger",
            brand: "Simple Truth Organic",
            storeProductID: "0001111041700",
            packageDescription: "1/2 gal",
            price: 3.99,
            pricePerServing: nil,
            url: "https://www.kroger.com/p/0001111041700",
            zip: "45202",
            score: 1.2,
            dataSource: "live"
        )
        let identityOnlyResult = ProductSearchResult(
            id: "usda:milk",
            name: "Branded Whole Milk",
            listItemText: "Branded Whole Milk",
            store: "",
            provider: "usda_fdc",
            brand: "Example",
            packageDescription: "1 gal",
            price: nil,
            pricePerServing: nil,
            score: 1,
            dataSource: "product_catalog"
        )

        let offers = PricingEngine.liveCatalogOffers(
            from: [liveResult, liveResult, identityOnlyResult]
        )

        let offer = try XCTUnwrap(offers.first)
        XCTAssertEqual(offers.count, 1)
        XCTAssertEqual(offer.store, "Kroger")
        XCTAssertEqual(offer.product, "Simple Truth Organic Whole Milk")
        XCTAssertEqual(offer.price, 3.99)
        XCTAssertEqual(offer.packageDescription, "1/2 gal")
        XCTAssertEqual(offer.storeProductID, "0001111041700")
        XCTAssertEqual(offer.provider, "kroger")
        XCTAssertEqual(offer.zip, "45202")
        XCTAssertEqual(offer.notes, "Live provider price")
        XCTAssertEqual(offer.sizeQuantity, 0.5)
        XCTAssertEqual(PricingEngine.analyze(text: "1 gal whole milk", catalog: offers, zip: "45202").splitTotal, 7.98)
        XCTAssertEqual(PricingEngine.analyze(text: "1 lb whole milk", catalog: offers, zip: "45202").matchedCount, 0)

        let analysis = PricingEngine.analyze(
            text: "whole milk",
            catalog: offers,
            stores: ["Kroger"],
            zip: "45202"
        )
        XCTAssertEqual(analysis.splitTotal, 7.98)
        XCTAssertEqual(analysis.items.first?.bestOffer?.purchaseLink?.url.absoluteString, liveResult.url)
    }

    func testBackendURLBuildsExpectedEndpoints() throws {
        let baseURL = try XCTUnwrap(BackendURL.normalizedBaseURL(from: "127.0.0.1:8787/api/"))

        XCTAssertEqual(baseURL.absoluteString, "http://127.0.0.1:8787/api")
        XCTAssertEqual(
            BackendURL.endpoint("/api/latest-list", baseURL: baseURL)?.absoluteString,
            "http://127.0.0.1:8787/api/latest-list"
        )
        XCTAssertEqual(
            BackendURL.endpoint("/api/apple-note", baseURL: baseURL)?.absoluteString,
            "http://127.0.0.1:8787/api/apple-note"
        )
    }

    func testBackendURLRejectsUnsupportedSchemes() {
        XCTAssertNil(BackendURL.normalizedBaseURL(from: "javascript:alert(1)"))
        XCTAssertNil(BackendURL.normalizedBaseURL(from: "file:///tmp/pantry.txt"))
        XCTAssertNil(BackendURL.normalizedBaseURL(from: "http://api.example.com"))
        XCTAssertEqual(
            BackendURL.normalizedBaseURL(from: "api.example.com")?.absoluteString,
            "https://api.example.com"
        )
    }

    func testBackendProductSearchRequestIncludesStoreAndZipFilters() throws {
        let configuration = PantryBackendConfiguration(
            mode: .budgetPilotBackend,
            baseURL: "http://127.0.0.1:8787",
            token: "local-token",
            signInProvider: .none
        )

        let request = try BackendClient.productSearchRequest(
            configuration: configuration,
            userAccessToken: "signed-in-access-token",
            query: "whole milk",
            stores: ["Amazon", "Aldi"],
            zip: "30301",
            limit: 4
        )

        let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.path, "/api/products/search")
        XCTAssertEqual(components.queryItems?.first(where: { $0.name == "q" })?.value, "whole milk")
        XCTAssertEqual(components.queryItems?.filter { $0.name == "store" }.compactMap(\.value), ["Amazon", "Aldi"])
        XCTAssertEqual(components.queryItems?.first(where: { $0.name == "zip" })?.value, "30301")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Grocery-Token"), "local-token")
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "Authorization"),
            "Bearer signed-in-access-token"
        )
    }

    func testAuthConfigurationTreatsBuildSettingPlaceholdersAsMissing() {
        let configuration = PantryAuthConfiguration(
            supabaseURL: PantryAuthConfiguration.defaultSupabaseURL,
            supabaseAnonKey: "$(PANTRYCENTS_SUPABASE_ANON_KEY)",
            appleRedirectURL: URL(string: "https://lrrzzznsdgclfdmdrsxp.supabase.co/auth/v1/callback"),
            appleSignInEnabled: PantryAuthConfiguration.cleanedBool("$(PANTRYCENTS_APPLE_SIGN_IN_ENABLED)"),
            googleIOSClientID: PantryAuthConfiguration.cleanedValue("$(PANTRYCENTS_GOOGLE_IOS_CLIENT_ID)"),
            googleReversedClientID: "",
            googleSignInEnabled: false
        )

        XCTAssertFalse(configuration.isSupabaseClientConfigured)
        XCTAssertEqual(configuration.missingItems(for: .apple), ["Supabase public key", "Waiting for Apple Developer Program"])
    }

    func testGoogleConfigurationRequiresPublicIDsAndEnabledFeature() {
        let configuration = PantryAuthConfiguration(
            supabaseURL: PantryAuthConfiguration.defaultSupabaseURL,
            supabaseAnonKey: "public-client-key",
            appleRedirectURL: nil,
            appleSignInEnabled: false,
            googleIOSClientID: "123.apps.googleusercontent.com",
            googleReversedClientID: "com.googleusercontent.apps.123",
            googleSignInEnabled: true
        )

        XCTAssertTrue(configuration.isGoogleSignInConfigured)
        XCTAssertEqual(configuration.missingItems(for: .google), [])
    }

    func testSupabaseIDTokenRequestUsesAnonKeyOnly() throws {
        let configuration = PantryAuthConfiguration(
            supabaseURL: PantryAuthConfiguration.defaultSupabaseURL,
            supabaseAnonKey: "anon-public-key",
            appleRedirectURL: nil,
            appleSignInEnabled: true,
            googleIOSClientID: "",
            googleReversedClientID: "",
            googleSignInEnabled: false
        )

        let request = try SupabaseAuthClient.idTokenRequest(
            configuration: configuration,
            provider: .apple,
            idToken: "identity-token",
            nonce: "raw-nonce"
        )

        XCTAssertEqual(
            request.url?.absoluteString,
            "https://lrrzzznsdgclfdmdrsxp.supabase.co/auth/v1/token?grant_type=id_token"
        )
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "anon-public-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer anon-public-key")

        let body = try XCTUnwrap(request.httpBody)
        let payload = try JSONSerialization.jsonObject(with: body) as? [String: String]
        XCTAssertEqual(payload?["provider"], "apple")
        XCTAssertEqual(payload?["id_token"], "identity-token")
        XCTAssertEqual(payload?["nonce"], "raw-nonce")
        XCTAssertFalse(String(data: body, encoding: .utf8)?.contains("service") ?? true)
    }

    func testSupabaseGoogleIDTokenRequestIncludesAccessTokenAndOmitsNonce() throws {
        let configuration = PantryAuthConfiguration(
            supabaseURL: PantryAuthConfiguration.defaultSupabaseURL,
            supabaseAnonKey: "anon-public-key",
            appleRedirectURL: nil,
            appleSignInEnabled: false,
            googleIOSClientID: "123.apps.googleusercontent.com",
            googleReversedClientID: "com.googleusercontent.apps.123",
            googleSignInEnabled: true
        )

        let request = try SupabaseAuthClient.idTokenRequest(
            configuration: configuration,
            provider: .google,
            idToken: "google-id-token",
            providerAccessToken: "google-access-token"
        )

        let body = try XCTUnwrap(request.httpBody)
        let payload = try XCTUnwrap(
            JSONSerialization.jsonObject(with: body) as? [String: String]
        )
        XCTAssertEqual(payload["provider"], "google")
        XCTAssertEqual(payload["id_token"], "google-id-token")
        XCTAssertEqual(payload["access_token"], "google-access-token")
        XCTAssertNil(payload["nonce"])
    }

    func testSupabaseEmailPasswordRequestsUseClientKeyAndExpectedEndpoints() throws {
        let configuration = PantryAuthConfiguration(
            supabaseURL: PantryAuthConfiguration.defaultSupabaseURL,
            supabaseAnonKey: "anon-public-key",
            appleRedirectURL: nil,
            appleSignInEnabled: false,
            googleIOSClientID: "",
            googleReversedClientID: "",
            googleSignInEnabled: false
        )

        let signInRequest = try SupabaseAuthClient.emailPasswordRequest(
            configuration: configuration,
            endpoint: "token",
            queryItems: [URLQueryItem(name: "grant_type", value: "password")],
            email: "HALey@example.com ",
            password: "secure-pass"
        )
        let signUpRequest = try SupabaseAuthClient.emailSignUpRequest(
            configuration: configuration,
            email: "haley@example.com",
            password: "secure-pass"
        )

        XCTAssertEqual(signInRequest.url?.absoluteString, "https://lrrzzznsdgclfdmdrsxp.supabase.co/auth/v1/token?grant_type=password")
        XCTAssertEqual(signUpRequest.url?.path, "/auth/v1/signup")
        XCTAssertEqual(
            URLComponents(url: try XCTUnwrap(signUpRequest.url), resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "redirect_to" })?.value,
            "pantrycents://auth/confirm"
        )
        XCTAssertEqual(signInRequest.value(forHTTPHeaderField: "apikey"), "anon-public-key")
        XCTAssertEqual(signInRequest.value(forHTTPHeaderField: "Authorization"), "Bearer anon-public-key")

        let body = try XCTUnwrap(signInRequest.httpBody)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
        XCTAssertEqual(payload["email"], "haley@example.com")
        XCTAssertEqual(payload["password"], "secure-pass")

        let signUpBody = try XCTUnwrap(signUpRequest.httpBody)
        let signUpPayload = try XCTUnwrap(JSONSerialization.jsonObject(with: signUpBody) as? [String: String])
        XCTAssertEqual(signUpPayload["email"], "haley@example.com")
        XCTAssertEqual(signUpPayload["password"], "secure-pass")
        XCTAssertNil(signUpPayload["email_redirect_to"])
    }

    func testSupabaseConfirmationResendRequestUsesTheAppRedirect() throws {
        let configuration = PantryAuthConfiguration(
            supabaseURL: PantryAuthConfiguration.defaultSupabaseURL,
            supabaseAnonKey: "anon-public-key",
            appleRedirectURL: nil,
            appleSignInEnabled: false,
            googleIOSClientID: "",
            googleReversedClientID: "",
            googleSignInEnabled: false
        )

        let request = try SupabaseAuthClient.emailConfirmationResendRequest(
            configuration: configuration,
            email: "HALEY@example.com "
        )

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/auth/v1/resend")
        XCTAssertEqual(
            URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "redirect_to" })?.value,
            "pantrycents://auth/confirm"
        )
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer anon-public-key")

        let body = try XCTUnwrap(request.httpBody)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
        XCTAssertEqual(payload["type"], "signup")
        XCTAssertEqual(payload["email"], "haley@example.com")
        XCTAssertNil(payload["email_redirect_to"])
    }

    func testSupabasePasswordRecoveryRequestUsesNormalizedEmail() throws {
        let configuration = PantryAuthConfiguration(
            supabaseURL: PantryAuthConfiguration.defaultSupabaseURL,
            supabaseAnonKey: "anon-public-key",
            appleRedirectURL: nil,
            appleSignInEnabled: false,
            googleIOSClientID: "",
            googleReversedClientID: "",
            googleSignInEnabled: false
        )

        let request = try SupabaseAuthClient.passwordRecoveryRequest(
            configuration: configuration,
            email: "HALEY@example.com "
        )

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/auth/v1/recover")
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "anon-public-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer anon-public-key")

        let body = try XCTUnwrap(request.httpBody)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
        XCTAssertEqual(payload, ["email": "haley@example.com"])
    }

    func testSupabasePasswordRecoveryCodeRequestUsesRecoveryOTP() throws {
        let configuration = PantryAuthConfiguration(
            supabaseURL: PantryAuthConfiguration.defaultSupabaseURL,
            supabaseAnonKey: "anon-public-key",
            appleRedirectURL: nil,
            appleSignInEnabled: false,
            googleIOSClientID: "",
            googleReversedClientID: "",
            googleSignInEnabled: false
        )

        let request = try SupabaseAuthClient.passwordRecoveryCodeRequest(
            configuration: configuration,
            email: "haley@example.com",
            code: "12345678"
        )

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/auth/v1/verify")

        let body = try XCTUnwrap(request.httpBody)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
        XCTAssertEqual(payload["email"], "haley@example.com")
        XCTAssertEqual(payload["token"], "12345678")
        XCTAssertEqual(payload["type"], "recovery")

        XCTAssertThrowsError(
            try SupabaseAuthClient.passwordRecoveryCodeRequest(
                configuration: configuration,
                email: "haley@example.com",
                code: "1234"
            )
        ) { error in
            guard case SupabaseAuthClientError.invalidPasswordRecoveryCode = error else {
                return XCTFail("Expected an invalid password recovery code error.")
            }
        }
    }

    func testSupabasePasswordUpdateUsesRecoverySessionToken() throws {
        let configuration = PantryAuthConfiguration(
            supabaseURL: PantryAuthConfiguration.defaultSupabaseURL,
            supabaseAnonKey: "anon-public-key",
            appleRedirectURL: nil,
            appleSignInEnabled: false,
            googleIOSClientID: "",
            googleReversedClientID: "",
            googleSignInEnabled: false
        )
        let recoverySession = AuthSession(
            userID: "user-id",
            email: "haley@example.com",
            provider: .email,
            accessToken: "recovery-access-token",
            refreshToken: "recovery-refresh-token",
            expiresAt: Date().addingTimeInterval(3_600)
        )

        let request = try SupabaseAuthClient.passwordUpdateRequest(
            configuration: configuration,
            recoverySession: recoverySession,
            password: "new-password"
        )

        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.path, "/auth/v1/user")
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "anon-public-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer recovery-access-token")

        let body = try XCTUnwrap(request.httpBody)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
        XCTAssertEqual(payload, ["password": "new-password"])
    }

    func testSupabaseConfirmationCodeRequestUsesSignupOTP() throws {
        let configuration = PantryAuthConfiguration(
            supabaseURL: PantryAuthConfiguration.defaultSupabaseURL,
            supabaseAnonKey: "anon-public-key",
            appleRedirectURL: nil,
            appleSignInEnabled: false,
            googleIOSClientID: "",
            googleReversedClientID: "",
            googleSignInEnabled: false
        )

        let request = try SupabaseAuthClient.emailConfirmationCodeRequest(
            configuration: configuration,
            email: "HALEY@example.com ",
            code: "12345678"
        )

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/auth/v1/verify")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer anon-public-key")

        let body = try XCTUnwrap(request.httpBody)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
        XCTAssertEqual(payload["email"], "haley@example.com")
        XCTAssertEqual(payload["token"], "12345678")
        XCTAssertEqual(payload["type"], "signup")
    }

    func testSupabaseConfirmationCodeRequiresEightDigits() {
        let configuration = PantryAuthConfiguration(
            supabaseURL: PantryAuthConfiguration.defaultSupabaseURL,
            supabaseAnonKey: "anon-public-key",
            appleRedirectURL: nil,
            appleSignInEnabled: false,
            googleIOSClientID: "",
            googleReversedClientID: "",
            googleSignInEnabled: false
        )

        XCTAssertThrowsError(
            try SupabaseAuthClient.emailConfirmationCodeRequest(
                configuration: configuration,
                email: "haley@example.com",
                code: "1234567a"
            )
        )
    }

    func testSupabaseEmailSignUpResponseAcceptsConfirmationOnlyUserPayload() throws {
        let data = Data(
            """
            {
              "id": "user-1",
              "email": "haley@example.com",
              "email_confirmed_at": null
            }
            """.utf8
        )

        let response = try SupabaseAuthClient.emailSignUpResponse(from: data)

        XCTAssertEqual(response.user.id, "user-1")
        XCTAssertEqual(response.user.email, "haley@example.com")
        XCTAssertNil(response.accessToken)
        XCTAssertNil(response.refreshToken)
    }

    func testSupabaseConfirmationRedirectParsesImplicitSessionTokens() throws {
        let url = try XCTUnwrap(URL(string: "pantrycents://auth/confirm#access_token=access-token&refresh_token=refresh-token&expires_in=3600"))

        let tokens = try SupabaseAuthClient.emailConfirmationTokens(from: url)

        XCTAssertEqual(tokens.accessToken, "access-token")
        XCTAssertEqual(tokens.refreshToken, "refresh-token")
        XCTAssertEqual(tokens.expiresIn, 3600)
    }

    func testSupabaseConfirmationRedirectRejectsUnexpectedDestination() {
        XCTAssertThrowsError(
            try SupabaseAuthClient.emailConfirmationTokens(
                from: URL(string: "pantrycents://import?text=milk")!
            )
        )
    }

    func testAuthSessionExpirationUsesClockBuffer() {
        let expired = AuthSession(
            userID: "user-1",
            email: "haley@example.com",
            provider: .apple,
            accessToken: "access",
            refreshToken: "refresh",
            expiresAt: Date().addingTimeInterval(30)
        )
        let fresh = AuthSession(
            userID: "user-1",
            email: nil,
            provider: .google,
            accessToken: "access",
            refreshToken: "refresh",
            expiresAt: Date().addingTimeInterval(3600)
        )

        XCTAssertTrue(expired.isExpired)
        XCTAssertFalse(fresh.isExpired)
        XCTAssertEqual(fresh.displayName, "Google")
    }

    func testUserScopedListCacheDoesNotCrossAccounts() {
        let firstUserID = "test-user-\(UUID().uuidString)"
        let secondUserID = "test-user-\(UUID().uuidString)"
        defer {
            PantryStorage.removeListEntries(forUserID: firstUserID)
            PantryStorage.removeListEntries(forUserID: secondUserID)
        }

        PantryStorage.saveListEntries([GroceryListEntry(text: "milk")], forUserID: firstUserID)

        XCTAssertEqual(PantryStorage.loadListEntries(forUserID: firstUserID).map(\.text), ["milk"])
        XCTAssertTrue(PantryStorage.loadListEntries(forUserID: secondUserID).isEmpty)
    }

    func testSupabaseGroceryListFetchRequestUsesUserSessionToken() throws {
        let configuration = PantryAuthConfiguration(
            supabaseURL: PantryAuthConfiguration.defaultSupabaseURL,
            supabaseAnonKey: "public-client-key",
            appleRedirectURL: nil,
            appleSignInEnabled: false,
            googleIOSClientID: "",
            googleReversedClientID: "",
            googleSignInEnabled: false
        )
        let authSession = testAuthSession()

        let request = try SupabaseGroceryListClient.activeListsRequest(
            configuration: configuration,
            authSession: authSession
        )

        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertTrue(request.url?.absoluteString.contains("/rest/v1/grocery_lists?") ?? false)
        XCTAssertTrue(request.url?.absoluteString.contains("owner_id=eq.user-1") ?? false)
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "public-client-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer user-access-token")
    }

    func testSupabaseGroceryListReplacementPayloadPreservesChecklistState() throws {
        let listID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let firstID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let secondID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
        let configuration = PantryAuthConfiguration(
            supabaseURL: PantryAuthConfiguration.defaultSupabaseURL,
            supabaseAnonKey: "public-client-key",
            appleRedirectURL: nil,
            appleSignInEnabled: false,
            googleIOSClientID: "",
            googleReversedClientID: "",
            googleSignInEnabled: false
        )

        let request = try SupabaseGroceryListClient.replaceItemsRequest(
            configuration: configuration,
            authSession: testAuthSession(),
            listID: listID,
            entries: [
                GroceryListEntry(id: firstID, text: "milk", isChecked: false),
                GroceryListEntry(id: secondID, text: "eggs", isChecked: true),
            ]
        )

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertTrue(request.url?.absoluteString.contains("/rest/v1/rpc/replace_grocery_list_items") ?? false)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Prefer"), "return=minimal")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer user-access-token")

        let body = try XCTUnwrap(request.httpBody)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let items = try XCTUnwrap(payload["p_items"] as? [[String: Any]])
        XCTAssertEqual(payload["p_grocery_list_id"] as? String, listID.uuidString)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0]["item_text"] as? String, "milk")
        XCTAssertEqual(items[0]["checked"] as? Bool, false)
        XCTAssertEqual(items[0]["sort_order"] as? Int, 0)
        XCTAssertEqual(items[1]["item_text"] as? String, "eggs")
        XCTAssertEqual(items[1]["checked"] as? Bool, true)
        XCTAssertEqual(items[1]["sort_order"] as? Int, 1)
    }

    func testSupabaseGroceryListReplacementSupportsEmptyList() throws {
        let configuration = PantryAuthConfiguration(
            supabaseURL: PantryAuthConfiguration.defaultSupabaseURL,
            supabaseAnonKey: "public-client-key",
            appleRedirectURL: nil,
            appleSignInEnabled: false,
            googleIOSClientID: "",
            googleReversedClientID: "",
            googleSignInEnabled: false
        )

        let request = try SupabaseGroceryListClient.replaceItemsRequest(
            configuration: configuration,
            authSession: testAuthSession(),
            listID: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
            entries: []
        )

        let body = try XCTUnwrap(request.httpBody)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual((payload["p_items"] as? [[String: Any]])?.count, 0)
    }

    func testSupabaseGroceryListRequestRejectsExpiredSession() {
        let configuration = PantryAuthConfiguration(
            supabaseURL: PantryAuthConfiguration.defaultSupabaseURL,
            supabaseAnonKey: "public-client-key",
            appleRedirectURL: nil,
            appleSignInEnabled: false,
            googleIOSClientID: "",
            googleReversedClientID: "",
            googleSignInEnabled: false
        )
        let expired = AuthSession(
            userID: "user-1",
            email: nil,
            provider: .apple,
            accessToken: "user-access-token",
            refreshToken: "refresh-token",
            expiresAt: Date().addingTimeInterval(10)
        )

        XCTAssertThrowsError(
            try SupabaseGroceryListClient.activeListsRequest(
                configuration: configuration,
                authSession: expired
            )
        )
    }
}

private func offer(
    store: String,
    product: String,
    aliases: [String],
    sizeQuantity: Double = 1,
    sizeUnit: String = "item",
    price: Double,
    zip: String = ""
) -> CatalogOffer {
    CatalogOffer(
        store: store,
        product: product,
        category: "Test",
        aliases: aliases,
        sizeQuantity: sizeQuantity,
        sizeUnit: sizeUnit,
        packageDescription: "Test package",
        price: price,
        servings: 0,
        url: "",
        affiliateURL: "",
        storeProductID: "",
        provider: "",
        lastUpdated: "",
        zip: zip,
        notes: ""
    )
}

private func testAuthSession() -> AuthSession {
    AuthSession(
        userID: "user-1",
        email: "haley@example.com",
        provider: .apple,
        accessToken: "user-access-token",
        refreshToken: "refresh-token",
        expiresAt: Date().addingTimeInterval(3600)
    )
}
