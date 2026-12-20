import Foundation

enum GroceryParser {
    private static let unitAliases: [String: String] = [
        "pound": "lb",
        "pounds": "lb",
        "lbs": "lb",
        "lb": "lb",
        "ounce": "oz",
        "ounces": "oz",
        "oz": "oz",
        "fl ounce": "fl_oz",
        "fl ounces": "fl_oz",
        "fluid ounce": "fl_oz",
        "fluid ounces": "fl_oz",
        "fl oz": "fl_oz",
        "floz": "fl_oz",
        "gallon": "gal",
        "gallons": "gal",
        "gal": "gal",
        "quart": "qt",
        "quarts": "qt",
        "qt": "qt",
        "pint": "pt",
        "pints": "pt",
        "pt": "pt",
        "cup": "cup",
        "cups": "cup",
        "count": "ct",
        "counts": "ct",
        "ct": "ct",
        "each": "ct",
        "ea": "ct",
        "dozen": "dozen",
        "doz": "dozen",
        "gram": "g",
        "grams": "g",
        "g": "g",
        "kilogram": "kg",
        "kilograms": "kg",
        "kg": "kg",
        "bag": "bag",
        "bags": "bag",
        "box": "box",
        "boxes": "box",
        "bunch": "bunch",
        "bunches": "bunch",
        "can": "can",
        "cans": "can",
        "jar": "jar",
        "jars": "jar",
        "loaf": "loaf",
        "loaves": "loaf",
        "pack": "pack",
        "packs": "pack",
        "package": "pack",
        "packages": "pack",
        "pkg": "pack",
        "item": "item",
    ]

    private static let numberWords: [String: Double] = [
        "a": 1,
        "an": 1,
        "one": 1,
        "two": 2,
        "three": 3,
        "four": 4,
        "five": 5,
        "six": 6,
        "seven": 7,
        "eight": 8,
        "nine": 9,
        "ten": 10,
        "twelve": 12,
    ]

    private static let ignoredTokens: Set<String> = [
        "the",
        "and",
        "for",
        "with",
        "fresh",
        "plain",
        "large",
        "small",
        "medium",
        "oz",
        "lb",
        "lbs",
        "ct",
    ]

    static func milkSuggestions(_ query: String) -> [String] {
        let text = query.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        let kinds = ["milk", "whole milk", "skim milk", "nonfat milk", "fat free milk", "fat-free milk",
                     "low fat milk", "low-fat milk", "reduced fat milk", "reduced-fat milk",
                     "1% milk", "2% milk", "organic milk", "organic whole milk", "lactose-free milk",
                     "almond milk", "soy milk", "oat milk", "chocolate milk"]
        guard kinds.contains(text) else { return [] }
        return ["1 gallon " + text, "1/2 gallon " + text]
    }

    static func parseNoteText(_ text: String) -> [GroceryItem] {
        text.components(separatedBy: .newlines).compactMap(parseLine)
    }

    static func parseLine(_ line: String) -> GroceryItem? {
        let original = line.trimmingCharacters(in: .whitespacesAndNewlines)
        var cleaned = cleanLine(original)
        guard !cleaned.isEmpty, !looksLikeHeading(cleaned) else { return nil }

        let servings = extractServings(from: &cleaned)
        let parsed = parseQuantityName(cleaned)
        let name = normalizeDisplayName(parsed.name)
        guard !name.isEmpty else { return nil }

        return GroceryItem(
            line: original,
            name: name,
            quantity: parsed.quantity,
            unit: parsed.unit,
            servingsRequested: servings
        )
    }

    static func tokenize(_ value: String) -> Set<String> {
        let lowered = value.lowercased()
        let scalars = lowered.unicodeScalars.map { scalar in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        let cleaned = String(scalars)
        return Set(
            cleaned
                .split(separator: " ")
                .map(String.init)
                .filter { $0.count > 1 && !ignoredTokens.contains($0) }
        )
    }

    static func normalizeUnit(_ unit: String) -> String {
        let cleaned = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return unitAliases[cleaned] ?? cleaned.replacingOccurrences(of: " ", with: "_")
    }

    private static func cleanLine(_ line: String) -> String {
        var cleaned = line.trimmingCharacters(in: .whitespacesAndNewlines)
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
        return cleaned
    }

    private static func looksLikeHeading(_ line: String) -> Bool {
        if line.hasSuffix(":") && line.split(separator: " ").count <= 4 {
            return true
        }
        return [
            "groceries",
            "grocery list",
            "shopping list",
            "costco",
            "sams",
            "sam's",
            "aldi",
            "publix",
            "amazon",
        ].contains(line.lowercased())
    }

    private static func extractServings(from text: inout String) -> Double? {
        let pattern = #"\(?\b(?:serves|servings?|feeds)\s*:?\s*(\d+(?:\.\d+)?)\b\)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let servingsRange = Range(match.range(at: 1), in: text),
              let matchRange = Range(match.range, in: text),
              let servings = Double(text[servingsRange])
        else {
            return nil
        }
        text.removeSubrange(matchRange)
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " -;"))
        return servings
    }

    private static func parseQuantityName(_ text: String) -> (quantity: Double, unit: String, name: String) {
        if let match = firstMatch(in: text, pattern: #"(?i)^(.*\bmilk)\s+(\d+(?:\.\d+)?|\d+/\d+)\s*(gal(?:lons?)?|qt|pt|fl oz)$"#),
           let qty = parseNumber(match[2]) { return (qty, normalizeUnit(match[3]), match[1]) }
        if let match = firstMatch(in: text, pattern: #"(?i)^(?:a |one |1 )?(half[- ]gallon|gallon)(?: of)? (.+)$"#) {
            return (match[1].lowercased() == "gallon" ? 1 : 0.5, "gal", match[2])
        }
        if text.range(of: #"(?i)^\d+\s*%.*\bmilk\b"#, options: .regularExpression) != nil {
            return (1, "item", text)
        }
        let trailingPattern = #"^(.+?)\s+[xX]\s*(\d+(?:\.\d+)?|\d+\s*/\s*\d+)$"#
        if let match = firstMatch(in: text, pattern: trailingPattern),
           match.count == 3,
           let quantity = parseNumber(match[2]) {
            return (quantity, "ct", match[1])
        }

        let unitPattern = unitAliases.keys
            .sorted { $0.count > $1.count }
            .map(NSRegularExpression.escapedPattern(for:))
            .joined(separator: "|")
        let numberPattern = #"(\d+\s*/\s*\d+|\d+(?:\.\d+)?|"# + numberWords.keys.joined(separator: "|") + #")"#
        let leadingPattern = #"^"# + numberPattern + #"\s*("# + unitPattern + #")?\b\s*(.+)$"#
        if let match = firstMatch(in: text, pattern: leadingPattern, options: [.caseInsensitive]),
           match.count == 4,
           let parsedQuantity = parseNumber(match[1]) {
            var quantity = parsedQuantity
            var unit = normalizeUnit(match[2].isEmpty ? "item" : match[2])
            if unit == "dozen" {
                quantity *= 12
                unit = "ct"
            }
            return (quantity, unit, match[3])
        }

        return (1, "item", text)
    }

    private static func parseNumber(_ value: String) -> Double? {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let word = numberWords[cleaned] {
            return word
        }
        if cleaned.contains("/") {
            let parts = cleaned.replacingOccurrences(of: " ", with: "").split(separator: "/")
            guard parts.count == 2,
                  let numerator = Double(parts[0]),
                  let denominator = Double(parts[1]),
                  denominator != 0
            else {
                return nil
            }
            return numerator / denominator
        }
        return Double(cleaned)
    }

    private static func normalizeDisplayName(_ value: String) -> String {
        var cleaned = value.trimmingCharacters(in: CharacterSet(charactersIn: " -:;,."))
        cleaned = cleaned.replacingOccurrences(
            of: #"\([^)]*\)"#,
            with: "",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"\s+"#,
            with: " ",
            options: .regularExpression
        )
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func firstMatch(
        in text: String,
        pattern: String,
        options: NSRegularExpression.Options = []
    ) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range) else {
            return nil
        }
        return (0..<match.numberOfRanges).map { index in
            guard let range = Range(match.range(at: index), in: text) else { return "" }
            return String(text[range])
        }
    }
}
