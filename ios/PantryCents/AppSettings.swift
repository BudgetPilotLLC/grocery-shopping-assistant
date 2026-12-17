import Foundation

enum ConnectionMode: String, CaseIterable, Identifiable {
    case thisDevice
    case supabase
    case budgetPilotBackend

    static var allCases: [Self] { [.supabase, .thisDevice] }

    var id: String { rawValue }

    var label: String {
        switch self {
        case .thisDevice:
            return "Demo"
        case .supabase:
            return "Supabase"
        case .budgetPilotBackend:
            return "BudgetPilot"
        }
    }
}

enum SignInProvider: String, CaseIterable, Identifiable {
    case none
    case apple
    case google
    case email

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none:
            return "None"
        case .apple:
            return "Apple"
        case .google:
            return "Google"
        case .email:
            return "Email"
        }
    }
}

struct PantryBackendConfiguration: Equatable {
    var mode: ConnectionMode
    var baseURL: String
    var token: String
    var signInProvider: SignInProvider

    var normalizedBaseURL: URL? {
        BackendURL.normalizedBaseURL(from: baseURL)
    }

    var latestListURL: URL? {
        guard let normalizedBaseURL else { return nil }
        return BackendURL.endpoint("/api/latest-list", baseURL: normalizedBaseURL)
    }

    var appleNoteURL: URL? {
        guard let normalizedBaseURL else { return nil }
        return BackendURL.endpoint("/api/apple-note", baseURL: normalizedBaseURL)
    }

    var productSearchURL: URL? {
        if mode == .supabase {
            return PantryAuthConfiguration.defaultSupabaseURL.appendingPathComponent("functions/v1/grocery-search")
        }
        guard let normalizedBaseURL else { return nil }
        return BackendURL.endpoint("/api/products/search", baseURL: normalizedBaseURL)
    }

    var isBackendReady: Bool {
        mode == .supabase || (mode == .budgetPilotBackend && normalizedBaseURL != nil)
    }
}

enum BackendURL {
    static func normalizedBaseURL(from value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= PantryInput.maxBackendURLLength,
              !trimmed.unicodeScalars.contains(where: {
                  CharacterSet.whitespacesAndNewlines.contains($0)
                      || CharacterSet.controlCharacters.contains($0)
              })
        else { return nil }

        let rawValue: String
        if trimmed.contains("://") {
            rawValue = trimmed
        } else {
            rawValue = "\(inferredScheme(for: trimmed))://\(trimmed)"
        }
        guard var components = URLComponents(string: rawValue),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = components.host,
              components.user == nil,
              components.password == nil,
              scheme == "https" || permitsDevelopmentHTTP(host: host)
        else {
            return nil
        }

        components.scheme = scheme
        components.query = nil
        components.fragment = nil
        components.path = components.path.trimmingTrailingSlashes()
        return components.url
    }

    private static func inferredScheme(for value: String) -> String {
        let authority = value.split(separator: "/", maxSplits: 1).first.map(String.init) ?? value
        let host = authority.split(separator: ":", maxSplits: 1).first.map(String.init) ?? authority
        return permitsDevelopmentHTTP(host: host) ? "http" : "https"
    }

    private static func permitsDevelopmentHTTP(host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host == "::1" || host.hasSuffix(".local") { return true }
        if host.hasPrefix("fc") || host.hasPrefix("fd") || host.hasPrefix("fe80:") { return true }

        let octets = host.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else { return false }
        return octets[0] == 10
            || octets[0] == 127
            || (octets[0] == 169 && octets[1] == 254)
            || (octets[0] == 172 && (16...31).contains(octets[1]))
            || (octets[0] == 192 && octets[1] == 168)
    }

    static func endpoint(_ apiPath: String, baseURL: URL) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }

        let baseParts = components.path.pathParts
        let apiParts = apiPath.pathParts
        let endpointParts: [String]
        if baseParts.last == "api", apiParts.first == "api" {
            endpointParts = baseParts + apiParts.dropFirst()
        } else {
            endpointParts = baseParts + apiParts
        }

        components.path = "/" + endpointParts.joined(separator: "/")
        components.query = nil
        components.fragment = nil
        return components.url
    }
}

private extension String {
    func trimmingTrailingSlashes() -> String {
        var value = self
        while value.count > 1, value.hasSuffix("/") {
            value.removeLast()
        }
        return value
    }

    var pathParts: [String] {
        split(separator: "/")
            .map(String.init)
            .filter { !$0.isEmpty }
    }
}
