import AuthenticationServices
import CryptoKit
import Foundation
import GoogleSignIn
import Observation
import Security
import UIKit

@MainActor
@Observable
final class AccountViewModel {
    var configuration: PantryAuthConfiguration
    private(set) var session: AuthSession?
    private(set) var isWorking = false
    private(set) var statusMessage: String?
    private(set) var pendingEmailVerificationEmail: String?
    private(set) var pendingPasswordRecoveryEmail: String?
    private(set) var isPasswordRecoveryCodeVerified = false

    @ObservationIgnored private let sessionStore: any SessionStoring
    @ObservationIgnored private let authClient: SupabaseAuthClient
    @ObservationIgnored private var currentAppleNonce: String?
    @ObservationIgnored private var passwordRecoverySession: AuthSession?

    init(
        configuration: PantryAuthConfiguration = .fromBundle(),
        sessionStore: any SessionStoring = KeychainSessionStore(),
        authClient: SupabaseAuthClient? = nil
    ) {
        self.configuration = configuration
        self.sessionStore = sessionStore
        self.authClient = authClient ?? SupabaseAuthClient(configuration: configuration)
        reloadSession()
    }

    var isSignedIn: Bool {
        activeSession != nil
    }

    var activeSession: AuthSession? {
        guard let session, !session.isExpired else { return nil }
        return session
    }

    var accountStatus: String {
        guard let session else { return "Signed out" }
        return session.isExpired ? "Session expired" : "Signed in with \(session.provider.label)"
    }

    var accountDetail: String {
        guard let session else {
            return configuration.isSupabaseClientConfigured ? "PantryCents Supabase" : "Configuration needed"
        }
        return session.displayName
    }

    var canStartAppleSignIn: Bool {
        configuration.isAppleSignInConfigured && !isWorking
    }

    @ObservationIgnored private var webLogin: ASWebAuthenticationSession?
    @ObservationIgnored private let loginAnchor = LoginAnchor()
    var usesGoogleWeb: Bool {
        configuration.isSupabaseClientConfigured && Bundle.main.object(forInfoDictionaryKey: "PantryCentsGoogleWebSignIn") as? Bool == true
    }

    private func startGoogleWeb() {
        guard let base = configuration.supabaseURL else { return }
        let verifier = AppleSignInNonce.random(length: 64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let url = base.appendingPathComponent("auth/v1/authorize").appending(queryItems: [
            .init(name: "provider", value: "google"),
            .init(name: "redirect_to", value: "pantrycents://auth/confirm"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "s256")
        ])
        isWorking = true
        statusMessage = nil
        let login = ASWebAuthenticationSession(url: url, callbackURLScheme: "pantrycents") { [weak self] callback, error in
            Task { @MainActor in
                guard let self else { return }
                defer { self.webLogin = nil; self.isWorking = false }
                guard let callback else {
                    if (error as? ASWebAuthenticationSessionError)?.code != .canceledLogin {
                        self.statusMessage = "Couldn’t open Google. Try again or use email."
                    }
                    return
                }
                do {
                    let signed = try await self.authClient.finishGoogle(callback, verifier: verifier)
                    try self.sessionStore.saveSession(signed)
                    self.session = signed
                    self.pendingEmailVerificationEmail = nil
                    self.clearPasswordRecovery()
                } catch { self.statusMessage = "Google sign-in failed. Try again or use email." }
            }
        }
        login.presentationContextProvider = loginAnchor
        webLogin = login
        if !login.start() {
            webLogin = nil
            isWorking = false
            statusMessage = "Couldn’t open Google. Try again or use email."
        }
    }

    var canStartGoogleSignIn: Bool {
        (usesGoogleWeb || configuration.isGoogleSignInConfigured) && !isWorking
    }

    var canStartEmailSignIn: Bool {
        configuration.isSupabaseClientConfigured && !isWorking
    }

    var canUseCloudLists: Bool {
        guard configuration.isSupabaseClientConfigured,
              let session,
              !session.isExpired
        else {
            return false
        }
        return true
    }

    var cloudListStatus: String {
        if !configuration.isSupabaseClientConfigured {
            return "Supabase public key needed"
        }
        guard let session else {
            return "Sign in to save lists to Supabase"
        }
        return session.isExpired ? "Sign in again to sync lists" : "Ready"
    }

    var appleStatus: String {
        let missing = configuration.missingItems(for: .apple)
        return missing.isEmpty ? "Ready" : missing.joined(separator: ", ")
    }

    var googleStatus: String {
        let missing = configuration.missingItems(for: .google)
        return missing.isEmpty ? "Ready" : missing.joined(separator: ", ")
    }

    @ObservationIgnored private var renewing = false

    func renewIfNeeded() async {
        guard !renewing, !isWorking, let old = session, !old.refreshToken.isEmpty,
              old.expiresAt.timeIntervalSinceNow < 180 else { return }
        renewing = true
        defer { renewing = false }
        do {
            let new = try await authClient.renewed(old)
            guard session == old, !isWorking else { return }
            try sessionStore.saveSession(new)
            session = new
        } catch {
            if session == old && old.isExpired { statusMessage = "Reconnect or sign in to resume syncing." }
        }
    }

    func reloadSession() {
        do {
            session = try sessionStore.loadSession()
            statusMessage = nil
        } catch {
            session = nil
            statusMessage = error.localizedDescription
        }
    }

    func prepareAppleRequest(_ request: ASAuthorizationAppleIDRequest) {
        let nonce = AppleSignInNonce.random()
        currentAppleNonce = nonce
        request.requestedScopes = [.email]
        request.nonce = AppleSignInNonce.sha256(nonce)
    }

    @MainActor
    func handleAppleAuthorization(_ result: Result<ASAuthorization, Error>) async {
        guard canStartAppleSignIn else {
            statusMessage = appleStatus
            return
        }

        switch result {
        case .failure(let error):
            statusMessage = error.localizedDescription
        case .success(let authorization):
            await completeAppleAuthorization(authorization)
        }
    }

    @MainActor
    func startGoogleSignIn() {
        guard canStartGoogleSignIn else {
            statusMessage = googleStatus
            return
        }
        if usesGoogleWeb { startGoogleWeb(); return }
        guard let presentingViewController = UIApplication.shared.pantryCentsRootViewController else {
            statusMessage = "Google Sign-In could not find the active app window."
            return
        }

        isWorking = true
        statusMessage = nil
        // Interactive sign-in must start without a cached Google auth state. AppAuth rejects
        // otherwise-valid ID tokens when their issued-at time is more than ten minutes old.
        if configuration.isGoogleSignInConfigured { GIDSignIn.sharedInstance.signOut() }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: configuration.googleIOSClientID)
        GIDSignIn.sharedInstance.signIn(withPresenting: presentingViewController) { [weak self] result, error in
            Task { @MainActor in
                self?.finishGoogleSignIn(result: result, error: error)
            }
        }
    }

    @MainActor
    func signInWithEmail(email: String, password: String) async {
        guard canStartEmailSignIn else {
            statusMessage = configuration.missingSupabaseItems.joined(separator: ", ")
            return
        }

        isWorking = true
        defer { isWorking = false }

        do {
            let authSession = try await authClient.signInWithEmail(email: email, password: password)
            try sessionStore.saveSession(authSession)
            session = authSession
            pendingEmailVerificationEmail = nil
            clearPasswordRecovery()
            statusMessage = "Signed in."
        } catch SupabaseAuthClientError.emailNotConfirmed {
            pendingEmailVerificationEmail = email
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            statusMessage = SupabaseAuthClientError.emailNotConfirmed.localizedDescription
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    @MainActor
    func signUpWithEmail(email: String, password: String) async {
        guard canStartEmailSignIn else {
            statusMessage = configuration.missingSupabaseItems.joined(separator: ", ")
            return
        }

        isWorking = true
        defer { isWorking = false }

        do {
            switch try await authClient.signUpWithEmail(email: email, password: password) {
            case .signedIn(let authSession):
                try sessionStore.saveSession(authSession)
                session = authSession
                pendingEmailVerificationEmail = nil
                clearPasswordRecovery()
                statusMessage = "Account created."
            case .confirmationRequired(let email):
                pendingEmailVerificationEmail = email
                statusMessage = "For a new account, check your inbox and spam folder for an 8-digit code."
            }
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    @MainActor
    func resendEmailVerification() async {
        guard let email = pendingEmailVerificationEmail else { return }
        guard canStartEmailSignIn else {
            statusMessage = configuration.missingSupabaseItems.joined(separator: ", ")
            return
        }

        isWorking = true
        defer { isWorking = false }

        do {
            try await authClient.resendEmailConfirmation(email: email)
            statusMessage = "For a new account, check your inbox and spam folder for an 8-digit code."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    @MainActor
    func verifyEmail(code: String) async {
        guard let email = pendingEmailVerificationEmail else { return }
        guard canStartEmailSignIn else {
            statusMessage = configuration.missingSupabaseItems.joined(separator: ", ")
            return
        }

        isWorking = true
        defer { isWorking = false }

        do {
            let authSession = try await authClient.verifyEmailConfirmationCode(email: email, code: code)
            try sessionStore.saveSession(authSession)
            session = authSession
            pendingEmailVerificationEmail = nil
            clearPasswordRecovery()
            statusMessage = "Email confirmed."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func cancelEmailVerification() {
        pendingEmailVerificationEmail = nil
        statusMessage = nil
    }

    @MainActor
    func requestPasswordReset(email: String) async {
        guard canStartEmailSignIn else {
            statusMessage = configuration.missingSupabaseItems.joined(separator: ", ")
            return
        }

        isWorking = true
        defer { isWorking = false }

        do {
            let normalizedEmail = email
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            try await authClient.requestPasswordReset(email: normalizedEmail)
            pendingEmailVerificationEmail = nil
            pendingPasswordRecoveryEmail = normalizedEmail
            passwordRecoverySession = nil
            isPasswordRecoveryCodeVerified = false
            statusMessage = "If an account exists, a password reset code was sent."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    @MainActor
    func resendPasswordReset() async {
        guard let email = pendingPasswordRecoveryEmail else { return }
        await requestPasswordReset(email: email)
    }

    @MainActor
    func verifyPasswordRecovery(code: String) async {
        guard let email = pendingPasswordRecoveryEmail else { return }
        guard canStartEmailSignIn else {
            statusMessage = configuration.missingSupabaseItems.joined(separator: ", ")
            return
        }

        isWorking = true
        defer { isWorking = false }

        do {
            passwordRecoverySession = try await authClient.verifyPasswordRecoveryCode(
                email: email,
                code: code
            )
            isPasswordRecoveryCodeVerified = true
            statusMessage = "Code verified. Choose a new password."
        } catch {
            passwordRecoverySession = nil
            isPasswordRecoveryCodeVerified = false
            statusMessage = error.localizedDescription
        }
    }

    @MainActor
    func completePasswordReset(newPassword: String) async {
        guard let passwordRecoverySession else {
            statusMessage = SupabaseAuthClientError.invalidPasswordRecoverySession.localizedDescription
            return
        }
        guard canStartEmailSignIn else {
            statusMessage = configuration.missingSupabaseItems.joined(separator: ", ")
            return
        }

        isWorking = true
        defer { isWorking = false }

        do {
            let authSession = try await authClient.updatePassword(
                newPassword,
                recoverySession: passwordRecoverySession
            )
            try sessionStore.saveSession(authSession)
            session = authSession
            pendingEmailVerificationEmail = nil
            clearPasswordRecovery()
            statusMessage = "Password updated."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func cancelPasswordRecovery() {
        clearPasswordRecovery()
        statusMessage = nil
    }

    func handlesEmailConfirmationRedirect(_ url: URL) -> Bool {
        SupabaseAuthClient.isEmailConfirmationRedirect(url)
    }

    @MainActor
    func completeEmailConfirmation(from url: URL) async {
        isWorking = true
        defer { isWorking = false }

        do {
            let authSession = try await authClient.sessionFromEmailConfirmationURL(url)
            if SupabaseAuthClient.isRecoveryLink(url) {
                passwordRecoverySession = authSession
                pendingEmailVerificationEmail = nil
                pendingPasswordRecoveryEmail = authSession.email ?? ""
                isPasswordRecoveryCodeVerified = true
                statusMessage = "Choose a new password."
                return
            }
            try sessionStore.saveSession(authSession)
            session = authSession
            pendingEmailVerificationEmail = nil
            clearPasswordRecovery()
            statusMessage = "Email confirmed."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    @MainActor
    func changePassword(_ password: String) async {
        guard let user = activeSession, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let updated = try await authClient.updatePassword(password, recoverySession: user)
            try sessionStore.saveSession(updated)
            session = updated
            statusMessage = "Password updated."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    @MainActor
    func deleteAccount() async {
        guard let user = activeSession, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await authClient.deleteAccount(user)
            if UserDefaults.standard.string(forKey: "receiptSharingOwner") == user.userID {
                UserDefaults.standard.removeObject(forKey: "receiptSharingOwner")
            }
            PantryStorage.removeListEntries(forUserID: user.userID)
            signOut()
            session = nil
            statusMessage = "Account deleted."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func signOut() {
        do {
            if configuration.isGoogleSignInConfigured { GIDSignIn.sharedInstance.signOut() }
            try sessionStore.clearSession()
            session = nil
            pendingEmailVerificationEmail = nil
            clearPasswordRecovery()
            statusMessage = "Signed out."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    @MainActor
    private func finishGoogleSignIn(result: GIDSignInResult?, error: Error?) {
        if let error {
            isWorking = false
            let nsError = error as NSError
            if nsError.domain == "org.openid.appauth.general", nsError.code == -15 {
                statusMessage = "Google returned an outdated sign-in session. Try Google sign-in again."
            } else {
                statusMessage = error.localizedDescription
            }
            return
        }
        guard let result else {
            isWorking = false
            statusMessage = SupabaseAuthClientError.invalidIdentityToken.localizedDescription
            return
        }

        result.user.refreshTokensIfNeeded { [weak self] user, refreshError in
            Task { @MainActor in
                await self?.completeGoogleAuthorization(user: user, error: refreshError)
            }
        }
    }

    @MainActor
    private func completeGoogleAuthorization(user: GIDGoogleUser?, error: Error?) async {
        defer { isWorking = false }
        if let error {
            statusMessage = error.localizedDescription
            return
        }
        guard let user,
              let idToken = user.idToken?.tokenString
        else {
            statusMessage = SupabaseAuthClientError.invalidIdentityToken.localizedDescription
            return
        }

        do {
            var authSession = try await authClient.signInWithIDToken(
                provider: .google,
                idToken: idToken,
                providerAccessToken: user.accessToken.tokenString
            )
            if authSession.email == nil {
                authSession.email = user.profile?.email
            }
            try sessionStore.saveSession(authSession)
            session = authSession
            pendingEmailVerificationEmail = nil
            clearPasswordRecovery()
            statusMessage = "Signed in."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    @MainActor
    private func completeAppleAuthorization(_ authorization: ASAuthorization) async {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = credential.identityToken,
              let idToken = String(data: tokenData, encoding: .utf8)
        else {
            statusMessage = SupabaseAuthClientError.invalidIdentityToken.localizedDescription
            return
        }

        isWorking = true
        defer {
            isWorking = false
            currentAppleNonce = nil
        }

        do {
            var authSession = try await authClient.signInWithIDToken(
                provider: .apple,
                idToken: idToken,
                nonce: currentAppleNonce
            )
            if authSession.email == nil {
                authSession.email = credential.email
            }
            try sessionStore.saveSession(authSession)
            session = authSession
            pendingEmailVerificationEmail = nil
            clearPasswordRecovery()
            statusMessage = "Signed in."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func clearPasswordRecovery() {
        pendingPasswordRecoveryEmail = nil
        passwordRecoverySession = nil
        isPasswordRecoveryCodeVerified = false
    }
}

private final class LoginAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    @MainActor func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.pantryCentsRootViewController?.view.window ?? ASPresentationAnchor()
    }
}

private extension UIApplication {
    var pantryCentsRootViewController: UIViewController? {
        let activeScene = connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        return activeScene?.windows.first(where: \.isKeyWindow)?.rootViewController
    }
}

private enum AppleSignInNonce {
    private static let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")

    static func random(length: Int = 32) -> String {
        precondition(length > 0)
        var result = ""
        var remaining = length

        while remaining > 0 {
            var random: UInt8 = 0
            let status = SecRandomCopyBytes(kSecRandomDefault, 1, &random)
            guard status == errSecSuccess else {
                continue
            }
            if random < charset.count {
                result.append(charset[Int(random)])
                remaining -= 1
            }
        }

        return result
    }

    static func sha256(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
