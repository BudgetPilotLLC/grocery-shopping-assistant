import Foundation
import Security

protocol SessionStoring {
    func loadSession() throws -> AuthSession?
    func saveSession(_ session: AuthSession) throws
    func clearSession() throws
}

enum KeychainSessionStoreError: LocalizedError {
    case unexpectedStatus(OSStatus)
    case invalidData

    var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            return "Keychain returned status \(status)."
        case .invalidData:
            return "Saved session data could not be read."
        }
    }
}

struct KeychainSessionStore: SessionStoring {
    private let service = "com.budgetpilot.pantrycents.auth"
    private let account = "supabase-session"

    func loadSession() throws -> AuthSession? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            #if targetEnvironment(simulator)
            return try simulatorFallbackSession()
            #else
            return nil
            #endif
        }
        #if targetEnvironment(simulator)
        if status == errSecMissingEntitlement {
            return try simulatorFallbackSession()
        }
        #endif
        guard status == errSecSuccess else {
            throw KeychainSessionStoreError.unexpectedStatus(status)
        }
        guard let data = item as? Data else {
            throw KeychainSessionStoreError.invalidData
        }
        return try JSONDecoder().decode(AuthSession.self, from: data)
    }

    func saveSession(_ session: AuthSession) throws {
        let data = try JSONEncoder().encode(session)
        try clearSession()

        var query = baseQuery
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        let status = SecItemAdd(query as CFDictionary, nil)
        #if targetEnvironment(simulator)
        if status == errSecMissingEntitlement {
            try saveSimulatorFallback(data)
            return
        }
        #endif
        guard status == errSecSuccess else {
            throw KeychainSessionStoreError.unexpectedStatus(status)
        }
        #if targetEnvironment(simulator)
        UserDefaults.standard.removeObject(forKey: simulatorFallbackKey)
        #endif
    }

    func clearSession() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        #if targetEnvironment(simulator)
        UserDefaults.standard.removeObject(forKey: simulatorFallbackKey)
        if status == errSecMissingEntitlement {
            return
        }
        #endif
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainSessionStoreError.unexpectedStatus(status)
        }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    #if targetEnvironment(simulator)
    // Unsigned simulator builds cannot access Keychain; this never compiles into device builds.
    private var simulatorFallbackKey: String {
        "\(service).\(account).simulator"
    }

    private func simulatorFallbackSession() throws -> AuthSession? {
        guard let data = UserDefaults.standard.data(forKey: simulatorFallbackKey) else {
            return nil
        }
        return try JSONDecoder().decode(AuthSession.self, from: data)
    }

    private func saveSimulatorFallback(_ data: Data) throws {
        UserDefaults.standard.set(data, forKey: simulatorFallbackKey)
        guard UserDefaults.standard.data(forKey: simulatorFallbackKey) != nil else {
            throw KeychainSessionStoreError.invalidData
        }
    }
    #endif
}
