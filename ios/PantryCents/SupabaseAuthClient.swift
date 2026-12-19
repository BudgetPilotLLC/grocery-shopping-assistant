import Foundation

enum SupabaseAuthClientError: LocalizedError {
    case missingConfiguration([String])
    case invalidIdentityToken
    case invalidEmailAddress
    case invalidEmailCredentials
    case invalidEmailVerificationCode
    case invalidPassword
    case invalidPasswordRecoveryCode
    case invalidPasswordRecoverySession
    case emailNotConfirmed
    case invalidEmailConfirmationLink
    case invalidResponse
    case serverMessage(String)

    var errorDescription: String? {
        switch self {
        case .missingConfiguration(let items):
            return items.isEmpty ? "Supabase Auth is not configured." : "Missing \(items.joined(separator: ", "))."
        case .invalidIdentityToken:
            return "The identity token was not readable."
        case .invalidEmailAddress:
            return "Enter a valid email address."
        case .invalidEmailCredentials:
            return "Enter a valid email address and a password with 8 to 256 characters."
        case .invalidEmailVerificationCode:
            return "Enter the 8-digit verification code."
        case .invalidPassword:
            return "Enter a password with 8 to 256 characters."
        case .invalidPasswordRecoveryCode:
            return "Enter the 8-digit password reset code."
        case .invalidPasswordRecoverySession:
            return "The password reset session has expired. Request a new code."
        case .emailNotConfirmed:
            return "Confirm your email before signing in."
        case .invalidEmailConfirmationLink:
            return "This email confirmation link is invalid or has expired."
        case .invalidResponse:
            return "Supabase Auth returned an unreadable response."
        case .serverMessage(let message):
            return message
        }
    }
}

struct SupabaseAuthClient {
    var configuration: PantryAuthConfiguration
    var session: URLSession = .shared

    static func googleCode(_ url: URL) throws -> String {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "pantrycents", parts.host == "auth", parts.path == "/confirm",
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.fragment == nil, let items = parts.queryItems,
              !items.contains(where: { $0.name == "error" }),
              items.filter({ $0.name == "code" }).count == 1,
              let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw SupabaseAuthClientError.serverMessage("Google sign-in did not finish. Please try again.")
        }
        return code
    }

    func renewed(_ previous: AuthSession) async throws -> AuthSession {
        guard let base = configuration.supabaseURL else { throw SupabaseAuthClientError.invalidResponse }
        var request = URLRequest(url: base.appendingPathComponent("auth/v1/token").appending(queryItems: [.init(name: "grant_type", value: "refresh_token")]))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(configuration.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.httpBody = try JSONEncoder().encode(["refresh_token": previous.refreshToken])
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
        let next = Self.authSession(from: try JSONDecoder().decode(SupabaseAuthResponse.self, from: data), provider: previous.provider)
        guard next.userID == previous.userID else { throw SupabaseAuthClientError.invalidResponse }
        return next
    }

    func finishGoogle(_ url: URL, verifier: String) async throws -> AuthSession {
        let code = try Self.googleCode(url)
        guard let base = configuration.supabaseURL else { throw SupabaseAuthClientError.invalidResponse }
        var request = URLRequest(url: base.appendingPathComponent("auth/v1/token").appending(queryItems: [.init(name:"grant_type",value:"pkce")]))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(configuration.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.httpBody = try JSONEncoder().encode(["auth_code":code,"code_verifier":verifier])
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
        return Self.authSession(from: try JSONDecoder().decode(SupabaseAuthResponse.self, from: data), provider: .google)
    }

    func signInWithIDToken(
        provider: AuthProvider,
        idToken: String,
        nonce: String? = nil,
        providerAccessToken: String? = nil
    ) async throws -> AuthSession {
        let request = try Self.idTokenRequest(
            configuration: configuration,
            provider: provider,
            idToken: idToken,
            nonce: nonce,
            providerAccessToken: providerAccessToken
        )

        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)

        let payload = try JSONDecoder().decode(SupabaseAuthResponse.self, from: data)
        return Self.authSession(from: payload, provider: provider)
    }

    func signInWithEmail(email: String, password: String) async throws -> AuthSession {
        let request = try Self.emailPasswordRequest(
            configuration: configuration,
            endpoint: "token",
            queryItems: [URLQueryItem(name: "grant_type", value: "password")],
            email: email,
            password: password
        )

        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
        return Self.authSession(
            from: try JSONDecoder().decode(SupabaseAuthResponse.self, from: data),
            provider: .email
        )
    }

    func signUpWithEmail(email: String, password: String) async throws -> SupabaseEmailSignUpResult {
        let request = try Self.emailSignUpRequest(
            configuration: configuration,
            email: email,
            password: password
        )

        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)

        let payload = try Self.emailSignUpResponse(from: data)
        guard let accessToken = payload.accessToken,
              let refreshToken = payload.refreshToken,
              let expiresIn = payload.expiresIn
        else {
            return .confirmationRequired(email: payload.user.email ?? Self.normalizedEmail(email))
        }

        return .signedIn(
            AuthSession(
                userID: payload.user.id,
                email: payload.user.email,
                provider: .email,
                accessToken: accessToken,
                refreshToken: refreshToken,
                expiresAt: Date().addingTimeInterval(TimeInterval(expiresIn))
            )
        )
    }

    func resendEmailConfirmation(email: String) async throws {
        let request = try Self.emailConfirmationResendRequest(configuration: configuration, email: email)
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
    }

    func verifyEmailConfirmationCode(email: String, code: String) async throws -> AuthSession {
        let request = try Self.emailConfirmationCodeRequest(
            configuration: configuration,
            email: email,
            code: code
        )
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
        return Self.authSession(
            from: try JSONDecoder().decode(SupabaseAuthResponse.self, from: data),
            provider: .email
        )
    }

    func requestPasswordReset(email: String) async throws {
        let request = try Self.passwordRecoveryRequest(configuration: configuration, email: email)
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
    }

    func verifyPasswordRecoveryCode(email: String, code: String) async throws -> AuthSession {
        let request = try Self.passwordRecoveryCodeRequest(
            configuration: configuration,
            email: email,
            code: code
        )
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
        return Self.authSession(
            from: try JSONDecoder().decode(SupabaseAuthResponse.self, from: data),
            provider: .email
        )
    }

    func updatePassword(_ password: String, recoverySession: AuthSession) async throws -> AuthSession {
        let request = try Self.passwordUpdateRequest(
            configuration: configuration,
            recoverySession: recoverySession,
            password: password
        )
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)

        let user = try JSONDecoder().decode(SupabaseAuthUser.self, from: data)
        var updatedSession = recoverySession
        updatedSession.email = user.email ?? recoverySession.email
        updatedSession.provider = .email
        return updatedSession
    }

    static func deletionRequest(configuration: PantryAuthConfiguration, user: AuthSession) throws -> URLRequest {
        guard !user.isExpired, !user.accessToken.isEmpty, let base = configuration.supabaseURL else {
            throw SupabaseAuthClientError.serverMessage("Please sign in again.")
        }
        var request = try currentUserRequest(configuration: configuration, accessToken: user.accessToken)
        request.url = base.appendingPathComponent("functions/v1/delete-account")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["confirm": "DELETE"])
        return request
    }

    func deleteAccount(_ user: AuthSession) async throws {
        let request = try Self.deletionRequest(configuration: configuration, user: user)
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
    }

    static func isRecoveryLink(_ url: URL) -> Bool {
        [url.query, url.fragment].compactMap { $0 }.contains {
            URLComponents(string: "https://callback.invalid/?\($0)")?.queryItems?.contains {
                $0.name == "type" && $0.value == "recovery"
            } == true
        }
    }

    func sessionFromEmailConfirmationURL(_ url: URL) async throws -> AuthSession {
        let tokens = try Self.emailConfirmationTokens(from: url)
        let request = try Self.currentUserRequest(configuration: configuration, accessToken: tokens.accessToken)
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)

        let user = try JSONDecoder().decode(SupabaseAuthUser.self, from: data)
        guard user.emailConfirmedAt != nil else {
            throw SupabaseAuthClientError.serverMessage("Email confirmation is still pending.")
        }

        return AuthSession(
            userID: user.id,
            email: user.email,
            provider: .email,
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(tokens.expiresIn))
        )
    }

    static func idTokenRequest(
        configuration: PantryAuthConfiguration,
        provider: AuthProvider,
        idToken: String,
        nonce: String? = nil,
        providerAccessToken: String? = nil
    ) throws -> URLRequest {
        guard configuration.isSupabaseClientConfigured else {
            throw SupabaseAuthClientError.missingConfiguration(configuration.missingSupabaseItems)
        }
        guard let supabaseURL = configuration.supabaseURL else {
            throw SupabaseAuthClientError.missingConfiguration(["Supabase URL"])
        }

        let cleanedToken = idToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedToken.isEmpty, cleanedToken.utf8.count <= 8_192,
              nonce.map({ $0.utf8.count <= 512 }) ?? true,
              providerAccessToken.map({ $0.utf8.count <= 8_192 }) ?? true
        else {
            throw SupabaseAuthClientError.invalidIdentityToken
        }

        var components = URLComponents(
            url: supabaseURL.appendingPathComponent("auth/v1/token"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "grant_type", value: "id_token")]
        guard let url = components?.url else {
            throw SupabaseAuthClientError.missingConfiguration(["Supabase URL"])
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(configuration.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(configuration.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(
            IDTokenAuthRequest(
                provider: provider.rawValue,
                idToken: cleanedToken,
                nonce: nonce,
                accessToken: providerAccessToken
            )
        )
        return request
    }

    static func emailPasswordRequest(
        configuration: PantryAuthConfiguration,
        endpoint: String,
        queryItems: [URLQueryItem],
        email: String,
        password: String
    ) throws -> URLRequest {
        guard configuration.isSupabaseClientConfigured else {
            throw SupabaseAuthClientError.missingConfiguration(configuration.missingSupabaseItems)
        }
        guard let supabaseURL = configuration.supabaseURL else {
            throw SupabaseAuthClientError.missingConfiguration(["Supabase URL"])
        }

        let cleanedEmail = normalizedEmail(email)
        guard PantryInput.isValidEmail(cleanedEmail), PantryInput.isValidPassword(password) else {
            throw SupabaseAuthClientError.invalidEmailCredentials
        }

        var components = URLComponents(
            url: supabaseURL.appendingPathComponent("auth/v1/\(endpoint)"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = queryItems
        guard let url = components?.url else {
            throw SupabaseAuthClientError.missingConfiguration(["Supabase URL"])
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(configuration.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(configuration.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(
            EmailPasswordAuthRequest(email: cleanedEmail, password: password)
        )
        return request
    }

    static func emailSignUpRequest(
        configuration: PantryAuthConfiguration,
        email: String,
        password: String
    ) throws -> URLRequest {
        guard configuration.isSupabaseClientConfigured else {
            throw SupabaseAuthClientError.missingConfiguration(configuration.missingSupabaseItems)
        }
        guard let supabaseURL = configuration.supabaseURL else {
            throw SupabaseAuthClientError.missingConfiguration(["Supabase URL"])
        }

        let cleanedEmail = normalizedEmail(email)
        guard PantryInput.isValidEmail(cleanedEmail), PantryInput.isValidPassword(password) else {
            throw SupabaseAuthClientError.invalidEmailCredentials
        }

        var components = URLComponents(
            url: supabaseURL.appendingPathComponent("auth/v1/signup"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(
                name: "redirect_to",
                value: PantryAuthConfiguration.emailConfirmationRedirectURL.absoluteString
            )
        ]
        guard let url = components?.url else {
            throw SupabaseAuthClientError.missingConfiguration(["Supabase URL"])
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(configuration.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(configuration.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(
            EmailPasswordSignUpRequest(
                email: cleanedEmail,
                password: password
            )
        )
        return request
    }

    static func emailConfirmationResendRequest(
        configuration: PantryAuthConfiguration,
        email: String
    ) throws -> URLRequest {
        guard configuration.isSupabaseClientConfigured else {
            throw SupabaseAuthClientError.missingConfiguration(configuration.missingSupabaseItems)
        }
        guard let supabaseURL = configuration.supabaseURL else {
            throw SupabaseAuthClientError.missingConfiguration(["Supabase URL"])
        }

        let cleanedEmail = normalizedEmail(email)
        guard PantryInput.isValidEmail(cleanedEmail) else {
            throw SupabaseAuthClientError.invalidEmailAddress
        }

        var components = URLComponents(
            url: supabaseURL.appendingPathComponent("auth/v1/resend"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(
                name: "redirect_to",
                value: PantryAuthConfiguration.emailConfirmationRedirectURL.absoluteString
            )
        ]
        guard let url = components?.url else {
            throw SupabaseAuthClientError.missingConfiguration(["Supabase URL"])
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(configuration.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(configuration.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(
            EmailConfirmationResendRequest(
                type: "signup",
                email: cleanedEmail
            )
        )
        return request
    }

    static func emailConfirmationCodeRequest(
        configuration: PantryAuthConfiguration,
        email: String,
        code: String
    ) throws -> URLRequest {
        guard configuration.isSupabaseClientConfigured else {
            throw SupabaseAuthClientError.missingConfiguration(configuration.missingSupabaseItems)
        }
        guard let supabaseURL = configuration.supabaseURL else {
            throw SupabaseAuthClientError.missingConfiguration(["Supabase URL"])
        }

        let cleanedEmail = normalizedEmail(email)
        let cleanedCode = PantryInput.verificationCode(code)
        guard PantryInput.isValidEmail(cleanedEmail) else {
            throw SupabaseAuthClientError.invalidEmailAddress
        }
        guard cleanedCode.count == PantryInput.verificationCodeLength else {
            throw SupabaseAuthClientError.invalidEmailVerificationCode
        }

        var request = URLRequest(url: supabaseURL.appendingPathComponent("auth/v1/verify"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(configuration.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(configuration.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(
            EmailConfirmationCodeRequest(email: cleanedEmail, token: cleanedCode, type: "signup")
        )
        return request
    }

    static func passwordRecoveryRequest(
        configuration: PantryAuthConfiguration,
        email: String
    ) throws -> URLRequest {
        guard configuration.isSupabaseClientConfigured else {
            throw SupabaseAuthClientError.missingConfiguration(configuration.missingSupabaseItems)
        }
        guard let supabaseURL = configuration.supabaseURL else {
            throw SupabaseAuthClientError.missingConfiguration(["Supabase URL"])
        }

        let cleanedEmail = normalizedEmail(email)
        guard PantryInput.isValidEmail(cleanedEmail) else {
            throw SupabaseAuthClientError.invalidEmailAddress
        }

        var request = URLRequest(url: supabaseURL.appendingPathComponent("auth/v1/recover"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(configuration.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(configuration.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(EmailOnlyAuthRequest(email: cleanedEmail))
        return request
    }

    static func passwordRecoveryCodeRequest(
        configuration: PantryAuthConfiguration,
        email: String,
        code: String
    ) throws -> URLRequest {
        guard configuration.isSupabaseClientConfigured else {
            throw SupabaseAuthClientError.missingConfiguration(configuration.missingSupabaseItems)
        }
        guard let supabaseURL = configuration.supabaseURL else {
            throw SupabaseAuthClientError.missingConfiguration(["Supabase URL"])
        }

        let cleanedEmail = normalizedEmail(email)
        let cleanedCode = PantryInput.verificationCode(code)
        guard PantryInput.isValidEmail(cleanedEmail) else {
            throw SupabaseAuthClientError.invalidEmailAddress
        }
        guard cleanedCode.count == PantryInput.verificationCodeLength else {
            throw SupabaseAuthClientError.invalidPasswordRecoveryCode
        }

        var request = URLRequest(url: supabaseURL.appendingPathComponent("auth/v1/verify"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(configuration.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(configuration.supabaseAnonKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(
            EmailConfirmationCodeRequest(email: cleanedEmail, token: cleanedCode, type: "recovery")
        )
        return request
    }

    static func passwordUpdateRequest(
        configuration: PantryAuthConfiguration,
        recoverySession: AuthSession,
        password: String
    ) throws -> URLRequest {
        guard configuration.isSupabaseClientConfigured else {
            throw SupabaseAuthClientError.missingConfiguration(configuration.missingSupabaseItems)
        }
        guard let supabaseURL = configuration.supabaseURL else {
            throw SupabaseAuthClientError.missingConfiguration(["Supabase URL"])
        }
        guard !recoverySession.isExpired,
              !recoverySession.accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            throw SupabaseAuthClientError.invalidPasswordRecoverySession
        }
        guard PantryInput.isValidPassword(password) else {
            throw SupabaseAuthClientError.invalidPassword
        }

        var request = URLRequest(url: supabaseURL.appendingPathComponent("auth/v1/user"))
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(configuration.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(recoverySession.accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(PasswordUpdateRequest(password: password))
        return request
    }

    static func isEmailConfirmationRedirect(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "pantrycents"
            && url.host?.lowercased() == "auth"
            && url.path == "/confirm"
    }

    static func emailConfirmationTokens(from url: URL) throws -> SupabaseEmailConfirmationTokens {
        guard isEmailConfirmationRedirect(url) else {
            throw SupabaseAuthClientError.invalidEmailConfirmationLink
        }

        var values: [String: String] = [:]
        for parameterString in [url.query, url.fragment].compactMap({ $0 }) {
            let componentURL = URL(string: "https://callback.invalid/?\(parameterString)")
            for item in URLComponents(url: componentURL ?? url, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
                values[item.name] = item.value
            }
        }

        if let message = values["error_description"] ?? values["error"] {
            throw SupabaseAuthClientError.serverMessage(message)
        }

        guard let accessToken = values["access_token"], !accessToken.isEmpty,
              let refreshToken = values["refresh_token"], !refreshToken.isEmpty,
              let expiresInString = values["expires_in"],
              let expiresIn = Int(expiresInString), expiresIn > 0
        else {
            throw SupabaseAuthClientError.invalidEmailConfirmationLink
        }

        return SupabaseEmailConfirmationTokens(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresIn: expiresIn
        )
    }

    static func emailSignUpResponse(from data: Data) throws -> SupabaseEmailSignUpResponse {
        do {
            return try JSONDecoder().decode(SupabaseEmailSignUpResponse.self, from: data)
        } catch is DecodingError {
            throw SupabaseAuthClientError.invalidResponse
        }
    }

    private static func authSession(from payload: SupabaseAuthResponse, provider: AuthProvider) -> AuthSession {
        AuthSession(
            userID: payload.user.id,
            email: payload.user.email,
            provider: provider,
            accessToken: payload.accessToken,
            refreshToken: payload.refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(payload.expiresIn))
        )
    }

    private static func currentUserRequest(
        configuration: PantryAuthConfiguration,
        accessToken: String
    ) throws -> URLRequest {
        guard configuration.isSupabaseClientConfigured else {
            throw SupabaseAuthClientError.missingConfiguration(configuration.missingSupabaseItems)
        }
        guard let supabaseURL = configuration.supabaseURL else {
            throw SupabaseAuthClientError.missingConfiguration(["Supabase URL"])
        }

        var request = URLRequest(url: supabaseURL.appendingPathComponent("auth/v1/user"))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(configuration.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    private static func normalizedEmail(_ email: String) -> String {
        PantryInput.normalizedEmail(email)
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw SupabaseAuthClientError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            if let error = try? JSONDecoder().decode(SupabaseAuthError.self, from: data) {
                if error.isDuplicateEmail {
                    throw SupabaseAuthClientError.serverMessage("An account with this email already exists. Choose Sign In or Forgot Password.")
                }
                if error.errorCode == "email_not_confirmed" {
                    throw SupabaseAuthClientError.emailNotConfirmed
                }
                throw SupabaseAuthClientError.serverMessage(error.message)
            }
            throw SupabaseAuthClientError.serverMessage("Supabase Auth returned HTTP \(httpResponse.statusCode).")
        }
    }
}

private struct IDTokenAuthRequest: Encodable {
    let provider: String
    let idToken: String
    let nonce: String?
    let accessToken: String?

    enum CodingKeys: String, CodingKey {
        case provider
        case idToken = "id_token"
        case nonce
        case accessToken = "access_token"
    }
}

private struct EmailPasswordAuthRequest: Encodable {
    let email: String
    let password: String
}

private struct EmailPasswordSignUpRequest: Encodable {
    let email: String
    let password: String
}

private struct EmailOnlyAuthRequest: Encodable {
    let email: String
}

private struct PasswordUpdateRequest: Encodable {
    let password: String
}

private struct EmailConfirmationResendRequest: Encodable {
    let type: String
    let email: String
}

private struct EmailConfirmationCodeRequest: Encodable {
    let email: String
    let token: String
    let type: String
}

enum SupabaseEmailSignUpResult {
    case signedIn(AuthSession)
    case confirmationRequired(email: String)
}

struct SupabaseEmailConfirmationTokens: Equatable {
    let accessToken: String
    let refreshToken: String
    let expiresIn: Int
}

private struct SupabaseAuthResponse: Decodable {
    let accessToken: String
    let refreshToken: String
    let expiresIn: Int
    let user: SupabaseAuthUser

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case user
    }
}

struct SupabaseEmailSignUpResponse: Decodable {
    let accessToken: String?
    let refreshToken: String?
    let expiresIn: Int?
    let user: SupabaseAuthUser

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case user
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try container.decodeIfPresent(String.self, forKey: .accessToken)
        refreshToken = try container.decodeIfPresent(String.self, forKey: .refreshToken)
        expiresIn = try container.decodeIfPresent(Int.self, forKey: .expiresIn)
        user = try container.decodeIfPresent(SupabaseAuthUser.self, forKey: .user)
            ?? SupabaseAuthUser(from: decoder)
    }
}

struct SupabaseAuthUser: Decodable {
    let id: String
    let email: String?
    let emailConfirmedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case email
        case emailConfirmedAt = "email_confirmed_at"
    }
}

struct SupabaseAuthError: Decodable {
    var isDuplicateEmail: Bool {
        ["user_already_exists", "email_exists"].contains(errorCode ?? "") ||
            message.lowercased() == "user already registered"
    }

    let error: String?
    let errorCode: String?
    let errorDescription: String?
    let msg: String?

    var message: String {
        errorDescription ?? msg ?? error ?? "Supabase Auth request failed."
    }

    enum CodingKeys: String, CodingKey {
        case error
        case errorCode = "error_code"
        case errorDescription = "error_description"
        case msg
    }
}
