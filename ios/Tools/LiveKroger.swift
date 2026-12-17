import Foundation

@main struct LiveCheck {
    static func main() async throws {
        guard let key = readLine(), let token = readLine(), !key.isEmpty, !token.isEmpty else {
            throw URLError(.userAuthenticationRequired)
        }
        var auth = PantryAuthConfiguration.fromBundle()
        auth.supabaseAnonKey = key
        let config = PantryBackendConfiguration(mode: .supabase, baseURL: "", token: "", signInProvider: .none)
        let client = BackendClient(configuration: config, userAccessToken: token, auth: auth)
        let zip = "45202"
        var results = [ProductSearchResult]()
        for term in ["whole milk", "eggs"] {
            let rows = try await client.searchProducts(query: term, stores: ["Kroger"], zip: zip, limit: 8)
            results += rows
        }
        let catalog = PricingEngine.liveCatalogOffers(from: results)
        for carton in catalog where carton.packageDescription == "12 ct / 24 oz" {
            let check = PricingEngine.analyze(text: "24 eggs", catalog: [carton], stores: ["Kroger"], zip: zip)
            print("Carton check", carton.sizeQuantity, carton.sizeUnit, check.splitTotal)
            guard check.items.first?.bestOffer?.packageCount == 2,
                  check.splitTotal == (carton.price * 100).rounded() * 2 / 100 else {
                throw URLError(.cannotParseResponse)
            }
        }
        for text in ["1 gal whole milk\n12 eggs", "2 gal whole milk\n24 eggs", "1/2 gal whole milk\n18 eggs", "12 eggs\nmissingxyz"] {
            let local = PricingEngine.analyze(text: text, catalog: catalog, stores: ["Kroger"], zip: zip)
            var request = URLRequest(url: PantryAuthConfiguration.defaultSupabaseURL.appendingPathComponent("functions/v1/basket-compare"))
            request.httpMethod = "POST"
            request.setValue(key, forHTTPHeaderField: "apikey")
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try local.comparisonBody(demo: false)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let cloud = try local.applyingComparison(data, demo: false)
            print(text.replacingOccurrences(of: "\n", with: ", "), local.splitTotal, cloud.splitTotal, cloud.matchedCount, cloud.splitSavings as Any)
            for item in cloud.items { if let m = item.bestOffer { print(m.packageCount, m.offer.product, m.offer.packageDescription) } }
            guard local.splitTotal == cloud.splitTotal, cloud.matchedCount == (text.contains("missing") ? 1 : 2),
                cloud.splitSavings == (text.contains("missing") ? nil : 0) else { throw URLError(.cannotParseResponse) }
        }
    }
}
