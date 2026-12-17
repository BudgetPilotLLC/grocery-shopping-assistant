import Foundation

enum AuthProvider: String, Codable, CaseIterable, Identifiable {
    case apple
    case google
    case email

    var id: String { rawValue }

    var label: String {
        switch self {
        case .apple:
            return "Apple"
        case .google:
            return "Google"
        case .email:
            return "Email"
        }
    }
}

struct PantryAuthConfiguration: Equatable {
    static let projectRef = "lrrzzznsdgclfdmdrsxp"
    static let defaultSupabaseURL = URL(string: "https://lrrzzznsdgclfdmdrsxp.supabase.co")!
    static let emailConfirmationRedirectURL = URL(string: "pantrycents://auth/confirm")!

    var supabaseURL: URL?
    var supabaseAnonKey: String
    var appleRedirectURL: URL?
    var appleSignInEnabled: Bool
    var googleIOSClientID: String
    var googleReversedClientID: String
    var googleSignInEnabled: Bool

    init(
        supabaseURL: URL?,
        supabaseAnonKey: String,
        appleRedirectURL: URL?,
        appleSignInEnabled: Bool,
        googleIOSClientID: String,
        googleReversedClientID: String,
        googleSignInEnabled: Bool
    ) {
        self.supabaseURL = supabaseURL
        self.supabaseAnonKey = Self.cleanedValue(supabaseAnonKey)
        self.appleRedirectURL = appleRedirectURL
        self.appleSignInEnabled = appleSignInEnabled
        self.googleIOSClientID = Self.cleanedValue(googleIOSClientID)
        self.googleReversedClientID = Self.cleanedValue(googleReversedClientID)
        self.googleSignInEnabled = googleSignInEnabled
    }

    static func fromBundle(_ bundle: Bundle = .main) -> PantryAuthConfiguration {
        let supabaseURL = cleanedURL(
            bundle.object(forInfoDictionaryKey: "PantryCentsSupabaseURL") as? String
        ) ?? defaultSupabaseURL
        let appleRedirectURL = cleanedURL(
            bundle.object(forInfoDictionaryKey: "PantryCentsAppleRedirectURL") as? String
        )

        return PantryAuthConfiguration(
            supabaseURL: supabaseURL,
            supabaseAnonKey: cleanedValue(
                bundle.object(forInfoDictionaryKey: "PantryCentsSupabaseAnonKey") as? String
            ),
            appleRedirectURL: appleRedirectURL,
            appleSignInEnabled: cleanedBool(
                bundle.object(forInfoDictionaryKey: "PantryCentsAppleSignInEnabled") as? String
            ),
            googleIOSClientID: cleanedValue(
                bundle.object(forInfoDictionaryKey: "PantryCentsGoogleIOSClientID") as? String
            ),
            googleReversedClientID: cleanedValue(
                bundle.object(forInfoDictionaryKey: "PantryCentsGoogleReversedClientID") as? String
            ),
            googleSignInEnabled: cleanedBool(
                bundle.object(forInfoDictionaryKey: "PantryCentsGoogleSignInEnabled") as? String
            )
        )
    }

    var isSupabaseClientConfigured: Bool {
        supabaseURL != nil && !supabaseAnonKey.isEmpty
    }

    var isAppleSignInConfigured: Bool {
        isSupabaseClientConfigured && appleSignInEnabled
    }

    var isGoogleSignInConfigured: Bool {
        isSupabaseClientConfigured
            && googleSignInEnabled
            && !googleIOSClientID.isEmpty
            && !googleReversedClientID.isEmpty
    }

    func missingItems(for provider: AuthProvider) -> [String] {
        var items = missingSupabaseItems
        switch provider {
        case .apple:
            if !appleSignInEnabled {
                items.append("Waiting for Apple Developer Program")
            }
        case .google:
            if googleIOSClientID.isEmpty {
                items.append("Google iOS client ID")
            }
            if googleReversedClientID.isEmpty {
                items.append("Google reversed client ID")
            }
            if !googleSignInEnabled {
                items.append("Google Sign-In SDK setup")
            }
        case .email:
            break
        }
        return items
    }

    var missingSupabaseItems: [String] {
        var items: [String] = []
        if supabaseURL == nil {
            items.append("Supabase URL")
        }
        if supabaseAnonKey.isEmpty {
            items.append("Supabase public key")
        }
        return items
    }

    private static func cleanedURL(_ value: String?) -> URL? {
        let cleaned = cleanedValue(value)
        guard !cleaned.isEmpty else { return nil }
        return URL(string: cleaned)
    }

    static func cleanedValue(_ value: String?) -> String {
        let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("$("), trimmed.hasSuffix(")") {
            return ""
        }
        return trimmed
    }

    static func cleanedBool(_ value: String?) -> Bool {
        switch cleanedValue(value).lowercased() {
        case "1", "true", "yes", "on", "enabled":
            return true
        default:
            return false
        }
    }
}

struct AuthSession: Codable, Equatable {
    var userID: String
    var email: String?
    var provider: AuthProvider
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date

    var isExpired: Bool {
        expiresAt <= Date().addingTimeInterval(60)
    }

    var displayName: String {
        guard let email, !email.isEmpty else { return provider.label }
        return email
    }
}
