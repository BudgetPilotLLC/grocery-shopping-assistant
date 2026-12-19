import CryptoKit
import Foundation
import Security

enum PantryStorage {
    private enum Key {
        static let noteText = "pantrycents.noteText"
        static let listEntries = "pantrycents.listEntries"
        static let zipCode = "pantrycents.zipCode"
        static let selectedStores = "pantrycents.selectedStores"
        static let hasSavedList = "pantrycents.hasSavedList"
        static let connectionMode = "pantrycents.connectionMode"
        static let backendBaseURL = "pantrycents.backendBaseURL"
        static let backendToken = "pantrycents.backendToken"
        static let signInProvider = "pantrycents.signInProvider"
    }

    static func loadNoteText() -> String {
        let entries = loadListEntries()
        if !entries.isEmpty {
            return entries.allNoteText
        }
        guard UserDefaults.standard.bool(forKey: Key.hasSavedList) else {
            return CatalogLoader.loadSampleList()
        }
        return UserDefaults.standard.string(forKey: Key.noteText) ?? CatalogLoader.loadSampleList()
    }

    static func saveNoteText(_ value: String) {
        UserDefaults.standard.set(value, forKey: Key.noteText)
        UserDefaults.standard.set(true, forKey: Key.hasSavedList)
    }

    static func loadListEntries() -> [GroceryListEntry] {
        if let data = UserDefaults.standard.data(forKey: Key.listEntries),
           let entries = try? JSONDecoder().decode([GroceryListEntry].self, from: data) {
            return entries
        }

        guard UserDefaults.standard.bool(forKey: Key.hasSavedList),
              let noteText = UserDefaults.standard.string(forKey: Key.noteText)
        else {
            return GroceryListEntry.entries(fromNoteText: CatalogLoader.loadSampleList())
        }

        return GroceryListEntry.entries(fromNoteText: noteText)
    }

    static func saveListEntries(_ value: [GroceryListEntry]) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: Key.listEntries)
        }
        saveNoteText(value.allNoteText)
    }

    static func loadListEntries(forUserID userID: String) -> [GroceryListEntry] {
        if let data = ProtectedListStore.load(forUserID: userID),
           let entries = try? JSONDecoder().decode([GroceryListEntry].self, from: data) {
            return entries
        }

        let legacyKey = userListEntriesKey(userID)
        guard let data = UserDefaults.standard.data(forKey: legacyKey),
              let entries = try? JSONDecoder().decode([GroceryListEntry].self, from: data)
        else { return [] }

        if ProtectedListStore.save(data, forUserID: userID) {
            UserDefaults.standard.removeObject(forKey: legacyKey)
        }
        return entries
    }

    static func saveListEntries(_ value: [GroceryListEntry], forUserID userID: String) {
        guard !userID.isEmpty, let data = try? JSONEncoder().encode(value) else { return }
        if ProtectedListStore.save(data, forUserID: userID) {
            UserDefaults.standard.removeObject(forKey: userListEntriesKey(userID))
        }
    }

    static func checkpoint(_ userID: String) -> ListCheckpoint? {
        guard let data = ProtectedListStore.load(forUserID: "pending-list:" + userID) else { return nil }
        return try? JSONDecoder().decode(ListCheckpoint.self, from: data)
    }

    static func cacheList(_ state: ListCheckpoint, for userID: String) {
        guard !userID.isEmpty, let data = try? JSONEncoder().encode(state) else { return }
        ProtectedListStore.save(data, forUserID: "pending-list:" + userID)
        saveListEntries(state.current, forUserID: userID)
    }

    static func removeListEntries(forUserID userID: String) {
        ProtectedListStore.remove(forUserID: "pending-list:" + userID)
        ProtectedListStore.remove(forUserID: userID)
        UserDefaults.standard.removeObject(forKey: userListEntriesKey(userID))
    }

    static func loadZipCode() -> String {
        PantryInput.zipCode(UserDefaults.standard.string(forKey: Key.zipCode) ?? "")
    }

    static func saveZipCode(_ value: String) {
        UserDefaults.standard.set(value, forKey: Key.zipCode)
    }

    static func loadSelectedStores(fallback: [String]) -> Set<String> {
        guard let stores = UserDefaults.standard.array(forKey: Key.selectedStores) as? [String],
              !stores.isEmpty
        else {
            return Set(fallback)
        }
        return Set(stores)
    }

    static func saveSelectedStores(_ value: Set<String>) {
        UserDefaults.standard.set(Array(value).sorted(), forKey: Key.selectedStores)
    }

    static func resetList() -> String {
        let sample = CatalogLoader.loadSampleList()
        saveNoteText(sample)
        saveListEntries(GroceryListEntry.entries(fromNoteText: sample))
        return sample
    }

    static func loadBackendConfiguration() -> PantryBackendConfiguration {
        let legacyToken = UserDefaults.standard.string(forKey: Key.backendToken) ?? ""
        var backendToken = BackendTokenStore.load() ?? ""
        if backendToken.isEmpty, !legacyToken.isEmpty, BackendTokenStore.save(legacyToken) {
            backendToken = legacyToken
        }
        UserDefaults.standard.removeObject(forKey: Key.backendToken)

        return PantryBackendConfiguration(
            mode: UserDefaults.standard.string(forKey: Key.connectionMode) == ConnectionMode.thisDevice.rawValue
                ? .thisDevice : .supabase,
            baseURL: PantryInput.limited(
                UserDefaults.standard.string(forKey: Key.backendBaseURL) ?? "",
                to: PantryInput.maxBackendURLLength
            ),
            token: PantryInput.limited(backendToken, to: PantryInput.maxBackendTokenLength),
            signInProvider: SignInProvider(rawValue: UserDefaults.standard.string(forKey: Key.signInProvider) ?? "")
                ?? .none
        )
    }

    static func saveBackendConfiguration(_ value: PantryBackendConfiguration) {
        UserDefaults.standard.set(value.mode.rawValue, forKey: Key.connectionMode)
        UserDefaults.standard.set(value.baseURL, forKey: Key.backendBaseURL)
        BackendTokenStore.save(value.token)
        UserDefaults.standard.removeObject(forKey: Key.backendToken)
        UserDefaults.standard.set(value.signInProvider.rawValue, forKey: Key.signInProvider)
    }

    private static func userListEntriesKey(_ userID: String) -> String {
        "\(Key.listEntries).\(userID)"
    }
}

private enum ProtectedListStore {
    private static let directoryName = "PrivateLists"

    static func load(forUserID userID: String) -> Data? {
        guard let url = fileURL(forUserID: userID) else { return nil }
        return try? Data(contentsOf: url)
    }

    @discardableResult
    static func save(_ data: Data, forUserID userID: String) -> Bool {
        guard !userID.isEmpty,
              let directoryURL,
              let fileURL = fileURL(forUserID: userID)
        else { return false }

        do {
            try FileManager.default.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.complete]
            )
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var protectedURL = fileURL
            try protectedURL.setResourceValues(values)
            return true
        } catch {
            return false
        }
    }

    static func remove(forUserID userID: String) {
        guard let url = fileURL(forUserID: userID) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static var directoryURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("PantryCents", isDirectory: true)
            .appendingPathComponent(directoryName, isDirectory: true)
    }

    private static func fileURL(forUserID userID: String) -> URL? {
        guard !userID.isEmpty, let directoryURL else { return nil }
        let digest = SHA256.hash(data: Data(userID.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return directoryURL.appendingPathComponent("\(digest).json", isDirectory: false)
    }
}

private enum BackendTokenStore {
    private static let service = "com.budgetpilot.pantrycents.backend"
    private static let account = "server-token"

    static func load() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data {
            return String(data: data, encoding: .utf8)
        }
        #if targetEnvironment(simulator)
        if status == errSecMissingEntitlement || status == errSecItemNotFound {
            return UserDefaults.standard.string(forKey: fallbackKey)
        }
        #endif
        return nil
    }

    @discardableResult
    static func save(_ token: String) -> Bool {
        let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(baseQuery as CFDictionary)
        #if targetEnvironment(simulator)
        UserDefaults.standard.removeObject(forKey: fallbackKey)
        #endif
        guard !cleaned.isEmpty, let data = cleaned.data(using: .utf8) else { return true }

        var query = baseQuery
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        #if targetEnvironment(simulator)
        if status == errSecMissingEntitlement {
            UserDefaults.standard.set(cleaned, forKey: fallbackKey)
            return true
        }
        #endif
        return status == errSecSuccess
    }

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    #if targetEnvironment(simulator)
    private static let fallbackKey = "\(service).\(account).simulator"
    #endif
}
