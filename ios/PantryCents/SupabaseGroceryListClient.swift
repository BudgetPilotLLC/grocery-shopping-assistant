import Foundation

enum SupabaseGroceryListClientError: LocalizedError {
    case missingConfiguration([String])
    case missingSession
    case expiredSession
    case invalidResponse
    case serverMessage(String)

    var errorDescription: String? {
        switch self {
        case .missingConfiguration(let items):
            return items.isEmpty ? "Supabase is not configured." : "Missing \(items.joined(separator: ", "))."
        case .missingSession:
            return "Sign in before using cloud lists."
        case .expiredSession:
            return "Sign in again before using cloud lists."
        case .invalidResponse:
            return "Supabase returned an unreadable response."
        case .serverMessage(let message):
            return message
        }
    }
}

struct SupabaseGroceryListClient {
    var configuration: PantryAuthConfiguration
    var urlSession: URLSession = .shared

    func fetchActiveList(authSession: AuthSession?) async throws -> [GroceryListEntry] {
        let session = try validSession(authSession)
        let list = try await activeList(authSession: session)
        let request = try Self.itemsRequest(
            configuration: configuration,
            authSession: session,
            listID: list.id
        )

        let (data, response) = try await urlSession.data(for: request)
        try validate(response: response, data: data)

        let items = try JSONDecoder().decode([SupabaseGroceryListItem].self, from: data)
        return Array(
            items.sorted { $0.sortOrder < $1.sortOrder }
                .prefix(PantryInput.maxGroceryListItems)
                .map(\.entry)
        )
    }

    func saveActiveList(_ entries: [GroceryListEntry], authSession: AuthSession?) async throws {
        let session = try validSession(authSession)
        let list = try await activeList(authSession: session)

        let request = try Self.replaceItemsRequest(
            configuration: configuration,
            authSession: session,
            listID: list.id,
            entries: entries
        )
        let (data, response) = try await urlSession.data(for: request)
        try validate(response: response, data: data)
    }

    static func activeListsRequest(
        configuration: PantryAuthConfiguration,
        authSession: AuthSession
    ) throws -> URLRequest {
        try authedRequest(
            configuration: configuration,
            authSession: authSession,
            path: "rest/v1/grocery_lists",
            queryItems: [
                URLQueryItem(name: "select", value: "id,name,updated_at"),
                URLQueryItem(name: "owner_id", value: "eq.\(authSession.userID)"),
                URLQueryItem(name: "household_id", value: "is.null"),
                URLQueryItem(name: "status", value: "eq.active"),
                URLQueryItem(name: "order", value: "updated_at.desc"),
                URLQueryItem(name: "limit", value: "1"),
            ]
        )
    }

    static func createListRequest(
        configuration: PantryAuthConfiguration,
        authSession: AuthSession
    ) throws -> URLRequest {
        var request = try authedRequest(
            configuration: configuration,
            authSession: authSession,
            path: "rest/v1/grocery_lists",
            method: "POST"
        )
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONEncoder().encode(
            SupabaseGroceryListInsert(ownerID: authSession.userID, name: "Grocery List")
        )
        return request
    }

    static func itemsRequest(
        configuration: PantryAuthConfiguration,
        authSession: AuthSession,
        listID: UUID
    ) throws -> URLRequest {
        try authedRequest(
            configuration: configuration,
            authSession: authSession,
            path: "rest/v1/grocery_list_items",
            queryItems: [
                URLQueryItem(name: "select", value: "id,item_text,checked,sort_order"),
                URLQueryItem(name: "grocery_list_id", value: "eq.\(listID.uuidString)"),
                URLQueryItem(name: "order", value: "sort_order.asc"),
            ]
        )
    }

    static func replaceItemsRequest(
        configuration: PantryAuthConfiguration,
        authSession: AuthSession,
        listID: UUID,
        entries: [GroceryListEntry]
    ) throws -> URLRequest {
        var request = try authedRequest(
            configuration: configuration,
            authSession: authSession,
            path: "rest/v1/rpc/replace_grocery_list_items",
            method: "POST"
        )
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONEncoder().encode(
            SupabaseGroceryListReplacement(
                groceryListID: listID,
                items: entries.prefix(PantryInput.maxGroceryListItems).enumerated().map { index, entry in
                    SupabaseGroceryListItemReplacement(
                        id: entry.id,
                        itemText: GroceryListEntry.cleanedText(entry.text),
                        checked: entry.isChecked,
                        sortOrder: index
                    )
                }
            )
        )
        return request
    }

    private func activeList(authSession: AuthSession) async throws -> SupabaseGroceryList {
        let request = try Self.activeListsRequest(configuration: configuration, authSession: authSession)
        let (data, response) = try await urlSession.data(for: request)
        try validate(response: response, data: data)

        let lists = try JSONDecoder().decode([SupabaseGroceryList].self, from: data)
        if let list = lists.first {
            return list
        }

        let createRequest = try Self.createListRequest(configuration: configuration, authSession: authSession)
        let (createData, createResponse) = try await urlSession.data(for: createRequest)
        try validate(response: createResponse, data: createData)

        guard let created = try JSONDecoder().decode([SupabaseGroceryList].self, from: createData).first else {
            throw SupabaseGroceryListClientError.invalidResponse
        }
        return created
    }

    private func validSession(_ authSession: AuthSession?) throws -> AuthSession {
        guard let authSession else {
            throw SupabaseGroceryListClientError.missingSession
        }
        guard !authSession.accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SupabaseGroceryListClientError.missingSession
        }
        guard !authSession.isExpired else {
            throw SupabaseGroceryListClientError.expiredSession
        }
        return authSession
    }

    private static func authedRequest(
        configuration: PantryAuthConfiguration,
        authSession: AuthSession,
        path: String,
        queryItems: [URLQueryItem] = [],
        method: String = "GET"
    ) throws -> URLRequest {
        guard configuration.isSupabaseClientConfigured else {
            throw SupabaseGroceryListClientError.missingConfiguration(configuration.missingSupabaseItems)
        }
        guard !authSession.isExpired else {
            throw SupabaseGroceryListClientError.expiredSession
        }
        guard let supabaseURL = configuration.supabaseURL else {
            throw SupabaseGroceryListClientError.missingConfiguration(["Supabase URL"])
        }

        var components = URLComponents(
            url: supabaseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = queryItems.isEmpty ? nil : queryItems
        guard let url = components?.url else {
            throw SupabaseGroceryListClientError.missingConfiguration(["Supabase URL"])
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(configuration.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(authSession.accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw SupabaseGroceryListClientError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            if let error = try? JSONDecoder().decode(SupabaseRESTError.self, from: data) {
                throw SupabaseGroceryListClientError.serverMessage(error.message)
            }
            throw SupabaseGroceryListClientError.serverMessage("Supabase returned HTTP \(httpResponse.statusCode).")
        }
    }
}

private struct SupabaseGroceryList: Decodable {
    let id: UUID
}

private struct SupabaseGroceryListInsert: Encodable {
    let ownerID: String
    let name: String

    enum CodingKeys: String, CodingKey {
        case ownerID = "owner_id"
        case name
    }
}

private struct SupabaseGroceryListItem: Decodable {
    let id: UUID
    let itemText: String
    let checked: Bool
    let sortOrder: Int

    var entry: GroceryListEntry {
        GroceryListEntry(id: id, text: itemText, isChecked: checked)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case itemText = "item_text"
        case checked
        case sortOrder = "sort_order"
    }
}

private struct SupabaseGroceryListReplacement: Encodable {
    let groceryListID: UUID
    let items: [SupabaseGroceryListItemReplacement]

    enum CodingKeys: String, CodingKey {
        case groceryListID = "p_grocery_list_id"
        case items = "p_items"
    }
}

private struct SupabaseGroceryListItemReplacement: Encodable {
    let id: UUID
    let itemText: String
    let checked: Bool
    let sortOrder: Int

    enum CodingKeys: String, CodingKey {
        case id
        case itemText = "item_text"
        case checked
        case sortOrder = "sort_order"
    }
}

private struct SupabaseRESTError: Decodable {
    let message: String
}
