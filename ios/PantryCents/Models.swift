import Foundation

enum PantryInput {
    static let maxEmailLength = 254
    static let minPasswordLength = 8
    static let maxPasswordLength = 256
    static let verificationCodeLength = 8
    static let maxGroceryItemLength = 200
    static let maxGroceryListItems = 500
    static let maxBackendURLLength = 2_048
    static let maxBackendTokenLength = 8_192

    static func limited(_ value: String, to maximum: Int) -> String {
        String(value.prefix(maximum))
    }

    static func normalizedEmail(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func isValidEmail(_ value: String) -> Bool {
        let email = normalizedEmail(value)
        guard !email.isEmpty, email.count <= maxEmailLength,
              !email.unicodeScalars.contains(where: {
                  CharacterSet.whitespacesAndNewlines.contains($0)
                      || CharacterSet.controlCharacters.contains($0)
              })
        else { return false }

        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[0].count <= 64 else { return false }
        let localPart = parts[0]
        let allowedLocalCharacters = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.!#$%&'*+-/=?^_`{|}~"
        )
        guard !localPart.hasPrefix("."), !localPart.hasSuffix("."), !localPart.contains(".."),
              localPart.unicodeScalars.allSatisfy({ allowedLocalCharacters.contains($0) })
        else { return false }

        let domain = parts[1]
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 2 && labels.allSatisfy { label in
            guard !label.isEmpty, label.count <= 63,
                  label.first != "-", label.last != "-"
            else { return false }
            return label.unicodeScalars.allSatisfy { scalar in
                (48...57).contains(scalar.value)
                    || (65...90).contains(scalar.value)
                    || (97...122).contains(scalar.value)
                    || scalar.value == 45
            }
        }
    }

    static func isValidPassword(_ value: String) -> Bool {
        (minPasswordLength...maxPasswordLength).contains(value.count)
    }

    static func verificationCode(_ value: String) -> String {
        asciiDigits(in: value, limit: verificationCodeLength)
    }

    static func zipCode(_ value: String) -> String {
        let digits = asciiDigits(in: value, limit: 9)
        guard digits.count > 5 else { return digits }
        return "\(digits.prefix(5))-\(digits.dropFirst(5))"
    }

    static func isCompleteZIPCode(_ value: String) -> Bool {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty
            || cleaned.range(of: #"^[0-9]{5}(?:-[0-9]{4})?$"#, options: .regularExpression) != nil
    }

    private static func asciiDigits(in value: String, limit: Int) -> String {
        var result = ""
        for scalar in value.unicodeScalars where (48...57).contains(scalar.value) {
            result.unicodeScalars.append(scalar)
            if result.count == limit { break }
        }
        return result
    }
}

struct GroceryListEntry: Identifiable, Codable, Equatable {
    var id: UUID
    var text: String
    var isChecked: Bool

    init(id: UUID = UUID(), text: String, isChecked: Bool = false) {
        self.id = id
        self.text = text
        self.isChecked = isChecked
    }

    static func entries(fromNoteText text: String) -> [GroceryListEntry] {
        let entries: [GroceryListEntry] = text.components(separatedBy: .newlines).compactMap { line in
            guard GroceryParser.parseLine(line) != nil else { return nil }
            let cleaned = cleanedText(line)
            return cleaned.isEmpty ? nil : GroceryListEntry(text: cleaned)
        }
        return Array(entries.prefix(PantryInput.maxGroceryListItems))
    }

    static func cleanedText(_ value: String) -> String {
        var cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.replacingOccurrences(
            of: #"^\s*(?:[-*+]|[0-9]+[.)]|[a-zA-Z][.)]|\[\s?\]|\[[xX]\]|☐|☑|✓|•)\s*"#,
            with: "",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"\s+#.*$"#,
            with: "",
            options: .regularExpression
        )
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("todo:") {
            cleaned = String(cleaned.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        cleaned = cleaned.components(separatedBy: .controlCharacters).joined(separator: " ")
        cleaned = cleaned.replacingOccurrences(
            of: #"\s+"#,
            with: " ",
            options: .regularExpression
        )
        return PantryInput.limited(cleaned, to: PantryInput.maxGroceryItemLength)
    }
}

extension Array where Element == GroceryListEntry {
    var activeNoteText: String {
        filter { !$0.isChecked }
            .map(\.text)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    var allNoteText: String {
        map(\.text)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    var activeCount: Int {
        filter { !$0.isChecked }.count
    }

    var checkedCount: Int {
        filter(\.isChecked).count
    }
}

struct GroceryItem: Identifiable, Equatable {
    let id = UUID()
    let line: String
    let name: String
    let quantity: Double
    let unit: String
    let servingsRequested: Double?

    var quantityLabel: String {
        let prettyQuantity = Int(exactly: quantity).map(String.init) ?? String(format: "%g", quantity)
        guard unit != "item" else { return prettyQuantity }
        return "\(prettyQuantity) \(unit.replacingOccurrences(of: "_", with: " "))"
    }
}

struct CatalogOffer: Identifiable, Equatable {
    let id = UUID()
    let store: String
    let product: String
    let category: String
    let aliases: [String]
    let sizeQuantity: Double
    let sizeUnit: String
    let packageDescription: String
    let price: Double
    let servings: Double
    let url: String
    let affiliateURL: String
    let storeProductID: String
    let provider: String
    let lastUpdated: String
    let zip: String
    let notes: String
    var validUntil: Date? = nil

    var pricePerServing: Double? {
        guard servings > 0 else { return nil }
        return price / servings
    }
}

struct MatchedOffer: Identifiable, Equatable {
    let id = UUID()
    let offer: CatalogOffer
    let score: Double
    let packageCount: Int
    let totalPrice: Double
    let purchaseLink: PurchaseLink?

    var pricePerServing: Double? {
        offer.pricePerServing
    }
}

struct ItemAnalysis: Identifiable, Equatable {
    let id = UUID()
    let item: GroceryItem
    let bestOffer: MatchedOffer?
    let offers: [MatchedOffer]
}

struct StorePlan: Identifiable, Equatable {
    let id = UUID()
    let store: String
    let total: Double
    let items: [StorePlanItem]
    let missing: [String]

    var matchedCount: Int { items.count }
    var missingCount: Int { missing.count }
}

struct StorePlanItem: Identifiable, Equatable {
    let id = UUID()
    let itemName: String
    let match: MatchedOffer
}

struct BasketAnalysis: Equatable {
    var cloudCompared = false
    var splitSavings: Double? {
        guard let cheapestSingleStore, itemCount > 0, matchedCount == itemCount else { return nil }
        return max(0, (cheapestSingleStore.total * 100).rounded() - (splitTotal * 100).rounded()) / 100
    }
    let items: [ItemAnalysis]
    let missing: [ItemAnalysis]
    let splitTotal: Double
    let matchedCount: Int
    let itemCount: Int
    let averagePricePerServing: Double?
    let storeTotals: [StorePlan]
    let cheapestSingleStore: StorePlan?
    let stores: [String]
    let zip: String
}

struct PurchaseLink: Equatable {
    enum LinkType: String {
        case affiliate
        case store
    }

    let url: URL
    let type: LinkType
    let source: String
}

struct ProductSearchResult: Identifiable, Equatable {
    let id: String
    let name: String
    let listItemText: String
    let category: String
    let store: String
    let provider: String
    let brand: String
    let storeProductID: String
    let packageDescription: String
    let price: Double?
    let pricePerServing: Double?
    let url: String
    let zip: String
    let score: Double
    let dataSource: String

    init(offer: CatalogOffer, score: Double) {
        self.id = [
            offer.provider,
            offer.storeProductID,
            offer.store,
            offer.product,
            offer.packageDescription,
            offer.zip,
        ]
        .joined(separator: "|")
        self.name = offer.product
        self.listItemText = offer.product
        self.category = offer.category
        self.store = offer.store
        self.provider = offer.provider
        self.brand = ""
        self.storeProductID = offer.storeProductID
        self.packageDescription = offer.packageDescription
        self.price = offer.price
        self.pricePerServing = offer.pricePerServing
        self.url = offer.url
        self.zip = offer.zip
        self.score = score
        self.dataSource = offer.provider == "pantrycents" ? offer.notes : "catalog"
    }

    init(
        id: String,
        name: String,
        listItemText: String,
        category: String = "",
        store: String,
        provider: String,
        brand: String,
        storeProductID: String = "",
        packageDescription: String,
        price: Double?,
        pricePerServing: Double?,
        url: String = "",
        zip: String = "",
        score: Double,
        dataSource: String
    ) {
        self.id = id
        self.name = name
        self.listItemText = listItemText
        self.category = category
        self.store = store
        self.provider = provider
        self.brand = brand
        self.storeProductID = storeProductID
        self.packageDescription = packageDescription
        self.price = price
        self.pricePerServing = pricePerServing
        self.url = url
        self.zip = zip
        self.score = score
        self.dataSource = dataSource
    }
}

enum CloudListSavePolicy {
    static func shouldSave(owner: String?, session: String, snapshot: [GroceryListEntry]?, current: [GroceryListEntry]) -> Bool {
        guard owner == session, let snapshot else { return false }
        return snapshot != current
    }
}

// Preserve remote additions and apply only the fields edited on this device.
struct ListCheckpoint: Codable {
    let base: [GroceryListEntry]
    let current: [GroceryListEntry]

    func merged(with remote: [GroceryListEntry]) -> [GroceryListEntry] {
        let old = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let local = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let server = Set(remote.map(\.id))
        var result = current.filter { !server.contains($0.id) && old[$0.id] != $0 }
        for var item in remote {
            if let original = old[item.id] {
                guard let change = local[item.id] else {
                    if item != original { result.append(item) }
                    continue
                }
                if change.text != original.text { item.text = change.text }
                if change.isChecked != original.isChecked { item.isChecked = change.isChecked }
            }
            result.append(item)
        }
        return result
    }
}
