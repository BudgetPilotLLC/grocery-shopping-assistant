import Foundation

enum BackendClientError: LocalizedError {
    case missingBaseURL
    case invalidResponse
    case temporarilyUnavailable
    case serverMessage(String)

    var errorDescription: String? {
        switch self {
        case .missingBaseURL:
            return "Add a backend URL first."
        case .temporarilyUnavailable:
            return "Search temporarily unavailable"
        case .invalidResponse:
            return "The backend response was not recognized."
        case .serverMessage(let message):
            return message
        }
    }
}

struct BackendClient {
    let configuration: PantryBackendConfiguration
    var userAccessToken = ""
    var auth: PantryAuthConfiguration = .fromBundle()
    var session: URLSession = .shared

    func fetchLatestList() async throws -> String {
        guard let url = configuration.latestListURL else {
            throw BackendClientError.missingBaseURL
        }

        var request = URLRequest(url: url)
        applyAuth(to: &request)
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)

        let payload = try JSONDecoder().decode(LatestListResponse.self, from: data)
        return payload.text
    }

    func pushAppleNote(text: String, stores: [String], zip: String) async throws {
        guard let url = configuration.appleNoteURL else {
            throw BackendClientError.missingBaseURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuth(to: &request)
        request.httpBody = try JSONEncoder().encode(
            AppleNoteRequest(text: text, stores: stores, zip: zip)
        )

        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
    }

    func searchProducts(
        query: String,
        stores: [String],
        zip: String,
        limit: Int = 4
    ) async throws -> [ProductSearchResult] {
        let request = try Self.productSearchRequest(
            configuration: configuration,
            userAccessToken: userAccessToken,
            query: query,
            stores: stores,
            zip: zip,
            limit: limit,
            auth: auth
        )
        for attempt in 0...1 {
            do {
                let (data, response) = try await session.data(for: request)
                if let http = response as? HTTPURLResponse,
                   [502, 504].contains(http.statusCode) {
                    if attempt == 1 { throw BackendClientError.temporarilyUnavailable }
                    try await Task.sleep(nanoseconds: 500_000_000)
                    continue
                }
                try validate(response: response, data: data)
                let payload = try JSONDecoder().decode(ProductSearchResponse.self, from: data)
                return payload.products.compactMap { $0.productSearchResult }
            } catch let error as URLError where attempt == 0 &&
                [.timedOut, .networkConnectionLost].contains(error.code) {
                try await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        throw BackendClientError.invalidResponse
    }

    static func productSearchRequest(
        configuration: PantryBackendConfiguration,
        userAccessToken: String = "",
        query: String,
        stores: [String],
        zip: String,
        limit: Int,
        auth: PantryAuthConfiguration = .fromBundle()
    ) throws -> URLRequest {
        let hosted = configuration.mode == .supabase
        let zip = zip.trimmingCharacters(in: .whitespacesAndNewlines)
        if hosted {
            guard stores.contains("Kroger") else { throw BackendClientError.serverMessage("Select Kroger for live prices.") }
            guard zip.range(of: #"^[0-9]{5}$"#, options: .regularExpression) != nil else {
                throw BackendClientError.serverMessage("Enter a five-digit ZIP code.")
            }
            guard !userAccessToken.isEmpty, !auth.supabaseAnonKey.isEmpty else {
                throw BackendClientError.serverMessage("Sign in again to load prices.")
            }
        }
        guard var components = configuration.productSearchURL.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }) else {
            throw BackendClientError.missingBaseURL
        }

        var queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: String(max(1, limit))),
        ]
        if !zip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            queryItems.append(URLQueryItem(name: "zip", value: zip))
        }
        queryItems.append(contentsOf: (hosted ? ["Kroger"] : stores).map { URLQueryItem(name: "store", value: $0) })
        components.queryItems = queryItems

        guard let url = components.url else {
            throw BackendClientError.missingBaseURL
        }
        var request = URLRequest(url: url)
        let token = configuration.token.trimmingCharacters(in: .whitespacesAndNewlines)
        if hosted {
            request.setValue(auth.supabaseAnonKey, forHTTPHeaderField: "apikey")
            request.timeoutInterval = 18
        } else if !token.isEmpty {
            request.setValue(token, forHTTPHeaderField: "X-Grocery-Token")
        }
        let accessToken = userAccessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !accessToken.isEmpty {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private func applyAuth(to request: inout URLRequest) {
        let token = configuration.token.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            request.setValue(token, forHTTPHeaderField: "X-Grocery-Token")
        }
        let accessToken = userAccessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !accessToken.isEmpty {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw BackendClientError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            if let error = try? JSONDecoder().decode(ErrorResponse.self, from: data),
               !error.error.isEmpty {
                throw BackendClientError.serverMessage(error.error)
            }
            throw BackendClientError.serverMessage("Backend returned HTTP \(httpResponse.statusCode).")
        }
    }
}

private struct LatestListResponse: Decodable {
    let text: String
}

private struct AppleNoteRequest: Encodable {
    let text: String
    let stores: [String]
    let zip: String
}

private struct ProductSearchResponse: Decodable {
    let products: [ServerProductSearchResult]
}

private struct ServerProductSearchResult: Decodable {
    let id: String
    let name: String
    let listItemText: String?
    let category: String?
    let store: String?
    let provider: String?
    let brand: String?
    let storeProductID: String?
    let packageDescription: String?
    let price: Double?
    let pricePerServing: Double?
    let url: String?
    let zip: String?
    let score: Double?
    let dataSource: String?
    let priceType: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case listItemText = "list_item_text"
        case category
        case store
        case provider
        case brand
        case storeProductID = "store_product_id"
        case packageDescription = "package_desc"
        case price
        case pricePerServing = "price_per_serving"
        case url
        case zip
        case score
        case dataSource = "data_source"
        case priceType = "price_type"
    }

    var productSearchResult: ProductSearchResult? {
        let listItem = (listItemText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = listItem.isEmpty ? name : listItem
        guard !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return ProductSearchResult(
            id: id,
            name: name,
            listItemText: displayName,
            category: category ?? "",
            store: store ?? "",
            provider: provider ?? "backend",
            brand: brand ?? "",
            storeProductID: storeProductID ?? "",
            packageDescription: packageDescription ?? "",
            price: price,
            pricePerServing: pricePerServing,
            url: url ?? "",
            zip: zip ?? "",
            score: score ?? 0,
            dataSource: priceType == "promo" && dataSource == "live" ? "promotion" : (dataSource ?? "store_api")
        )
    }
}

private struct ErrorResponse: Decodable {
    let error: String
}

struct RegionEstimate: Codable, Identifiable {
    let label, reported: String
    let cents, ads, page: Int
    var id: String { label }
    static func latest(_ rows: [Self]) -> [Self] {
        guard let date = rows.map({ $0.reported }).max() else { return [] }
        return rows.filter { $0.reported == date && $0.cents > 0 && $0.ads >= 10 }
    }
}

struct LocalBranch: Decodable, Equatable, Identifiable {
    let provider_store_id, banner, name, zip: String
    var id: String { provider_store_id }
    var address: String { name + " · " + zip }

    static func market(_ zip: String) -> String? {
        guard zip.range(of: #"^[0-9]{5}$"#, options: .regularExpression) != nil else { return nil }
        if zip.hasPrefix("328") || ["34761","34734","34787","32703","32789","32792"].contains(zip) {
            return "(zip.like.328*,zip.eq.34761,zip.eq.32789)"
        }
        if zip.hasPrefix("336") { return "(zip.like.336*)" }
        return nil
    }
}

struct LocalPrice: Decodable {
    let store_key, banner, zip: String
    let upc: String?
    let product_name, package_unit, source, captured_at, expires_at: String
    let price, package_qty: Double

    func offer(at branch: LocalBranch, shoppingZIP: String, now: Date = .now) -> CatalogOffer? {
        let iso = ISO8601DateFormatter()
        let simple = iso.date(from: expires_at)
        iso.formatOptions.insert(.withFractionalSeconds)
        guard let expiry = simple ?? iso.date(from: expires_at), expiry > now,
              store_key == branch.id, banner == branch.banner, zip == branch.zip,
              let market = LocalBranch.market(shoppingZIP), market == LocalBranch.market(zip),
              price > 0, package_qty > 0, ["weekly_ad","receipt","shelf"].contains(source) else { return nil }
        guard banner != "Amazon Fresh" || zip == shoppingZIP else { return nil }
        let timestamp = iso.date(from: captured_at) ?? ISO8601DateFormatter().date(from: captured_at)
        let day = ISO8601DateFormatter()
        day.formatOptions = [.withFullDate]
        guard let captured = timestamp ?? day.date(from: captured_at), captured <= now, captured < expiry else { return nil }
        let identity = upc.flatMap { $0.isEmpty ? nil : $0 } ?? [product_name.lowercased(), String(package_qty), package_unit].joined(separator: "|")
        let label = source == "weekly_ad" ? "Advertised special" : "Verified price"
        return CatalogOffer(store: banner, product: product_name, category: "", aliases: [product_name],
            sizeQuantity: package_unit == "ml" ? package_qty / 29.5735295625 : (package_unit == "l" ? package_qty * 1000 / 29.5735295625 : package_qty),
            sizeUnit: ["fl oz","ml","l"].contains(package_unit) ? "fl_oz" : package_unit,
            packageDescription: "\(package_qty.formatted()) \(package_unit)", price: price, servings: 0,
            url: "", affiliateURL: "", storeProductID: store_key + ":" + identity, provider: "pantrycents",
            lastUpdated: captured_at, zip: shoppingZIP, notes: label + " · " + branch.address, validUntil: expiry)
    }
}

extension BackendClient {
    func localRows<T: Decodable>(_ table: String, zip: String) async throws -> [T] {
        guard let market = LocalBranch.market(zip) ?? (table == "personal_grocery_history" && zip.range(of: #"^[0-9]{5}$"#, options:.regularExpression) != nil ? "" : nil) else { return [] }
        guard configuration.mode == .supabase, let root = auth.supabaseURL,
              !userAccessToken.isEmpty else { throw BackendClientError.missingBaseURL }
        var parts = URLComponents(url: root.appendingPathComponent("rest/v1/" + table), resolvingAgainstBaseURL: false)!
        var params = [URLQueryItem(name: "or", value: market)]
        if table == "usda_southeast" {
            params = [.init(name:"select",value:"label,reported,cents,ads,page"),.init(name:"order",value:"reported.desc,label"),.init(name:"limit",value:"500")]
        } else if table == "personal_grocery_history" {
            params = [.init(name:"select",value:"banner,zip,purchased,product,pack,quantity,line_cents,unit_cents,basis,review"),.init(name:"zip",value:"eq." + zip),.init(name:"order",value:"purchased.desc,product"),.init(name:"limit",value:"500")]
        } else if table == "stores" {
            params += [.init(name: "provider", value: "eq.pantrycents"), .init(name: "region", value: "eq.FL"),
                       .init(name: "select", value: "provider_store_id,banner,name,zip")]
        } else {
            params.append(.init(name: "order", value: "captured_at.desc,store_key,upc"))
        }
        parts.queryItems = params
        var request = URLRequest(url: parts.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue(auth.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + userAccessToken, forHTTPHeaderField: "Authorization")
        let (data,response) = try await session.data(for: request)
        try validate(response: response, data: data)
        return try JSONDecoder().decode([T].self, from: data)
    }
}
