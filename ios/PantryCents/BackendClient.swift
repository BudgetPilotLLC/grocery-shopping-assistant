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
            dataSource: dataSource ?? "store_api"
        )
    }
}

private struct ErrorResponse: Decodable {
    let error: String
}
