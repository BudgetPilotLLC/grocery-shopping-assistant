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

    // Match the longest grocery name first so "peanut butter" wins over "butter".
    private static let shoppingSizes: [(names: [String], sizes: [String])] = [
        (["milk","whole milk","skim milk","oat milk","almond milk","soy milk","chocolate milk"], ["1 gallon","1/2 gallon"]),
        (["coconut milk","evaporated milk","condensed milk"], ["12 oz","14 oz"]),
        (["milk powder","powdered milk","milk chocolate","chocolate chips","cocoa powder"], ["8 oz","16 oz"]),
        (["egg","eggs"], ["12 ct","18 ct"]),
        (["egg whites","half and half","heavy cream","whipping cream","creamer"], ["16 fl oz","32 fl oz"]),
        (["yogurt","yoghurt"], ["6 oz","32 oz"]),
        (["cream cheese","sour cream","cottage cheese","butter","cheese","mozzarella","cheddar","parmesan","tofu"], ["8 oz","16 oz"]),
        (["peanut butter","almond butter","jelly","jam","honey"], ["16 oz","32 oz"]),
        (["bread","sourdough","rye bread","wheat bread"], ["16 oz","20 oz"]),
        (["tortillas","buns","rolls"], ["8 ct","12 ct"]),
        (["bagels","muffins","donuts","doughnuts"], ["6 ct","12 ct"]),
        (["chicken","breast","breasts","thighs","wings","drumsticks","beef","steak","steaks","pork","chops","turkey","sausage","lamb","salmon","fish","shrimp","tilapia","cod","meat","ribs"], ["1 lb","2 lb"]),
        (["bacon","ham","deli turkey","lunch meat","hot dogs"], ["8 oz","16 oz"]),
        (["banana","bananas","apple","apples","oranges","grapes","pears","peaches","tomatoes","carrots","onions","broccoli","asparagus","zucchini","green beans"], ["1 lb","2 lb"]),
        (["potatoes","sweet potatoes","rice","flour","sugar"], ["2 lb","5 lb"]),
        (["berries","blueberries","raspberries","blackberries"], ["6 oz","12 oz"]),
        (["strawberries","frozen fruit","frozen vegetables","peas","corn"], ["12 oz","16 oz"]),
        (["spinach","kale","greens","salad","mushrooms"], ["5 oz","10 oz"]),
        (["beans","chickpeas","tomato sauce","diced tomatoes","soup"], ["15 oz","30 oz"]),
        (["coffee beans","coffee","tea","nuts","almonds","cashews","raisins","granola","cereal","oats","oatmeal"], ["12 oz","24 oz"]),
        (["pasta","spaghetti","macaroni","noodles","lentils","quinoa"], ["16 oz","32 oz"]),
        (["pasta sauce","marinara","salsa","ketchup","mustard","mayonnaise","dressing"], ["16 oz","24 oz"]),
        (["chips","crackers","cookies","popcorn","pretzels","snacks"], ["8 oz","16 oz"]),
        (["juice","lemonade","iced tea"], ["52 fl oz","64 fl oz"]),
        (["water","drinking water","spring water"], ["1 gallon","1/2 gallon"]),
        (["soda","cola","coke","pepsi","seltzer","sparkling water","beer"], ["6 ct","12 ct"]),
        (["oil","vinegar","broth","stock","dish soap","shampoo","conditioner"], ["16 fl oz","32 fl oz"]),
        (["ice cream","sorbet"], ["1 pint","1 quart"]),
        (["toilet paper","paper towels"], ["6 ct","12 ct"]),
        (["trash bags","garbage bags","sandwich bags","diapers","wipes"], ["30 ct","60 ct"]),
        (["dog food","cat food"], ["3 lb","5 lb"])
    ]

    static func grocerySuggestions(_ query: String, matches: [ProductSearchResult] = []) -> [String] {
        let text = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let key = text.lowercased()
        guard text.contains(where: \.isLetter), text.count >= 2,
              !query.contains(where: \.isNewline),
              key.range(of: #"^(?:\d+(?![\d%])\b|a |an |one |two |three |four |five |six |seven |eight |nine |ten |twelve |half |dozen |gallon |[¼½¾])|\b\d+(?:[./]\d+)?\s*(?:fl oz|oz|lb[s]?|kg|g|ml|l|liters?|gal(?:lons?)?|ct|count|pack[s]?|qt|pt)\b|\s(?:x\s*)?\d+$"#, options: .regularExpression) == nil
        else { return [] }

        var sizes = [String]()
        var longest = 0
        for rule in shoppingSizes {
            for name in rule.names where name.count > longest && (key == name || key.hasSuffix(" " + name)) {
                longest = name.count
                sizes = rule.sizes
            }
        }
        // Use known package sizes for less common products. Never infer a price.
        if sizes.isEmpty {
            let words = tokenize(text)
            for match in matches where !words.isEmpty && words.isSubset(of: tokenize(match.name)) {
                let (quantity, unit) = PricingEngine.packageSize(match.packageDescription)
                guard ["oz","lb","gal","fl_oz","ct","g","kg","pt","qt"].contains(unit) else { continue }
                let amount = String(quantity).replacingOccurrences(of: #"[.]0$"#, with: "", options: .regularExpression)
                let size = amount + " " + unit.replacingOccurrences(of: "_", with: " ")
                if !sizes.contains(size) { sizes.append(size) }
                if sizes.count == 2 { break }
            }
        }
        if sizes.isEmpty { sizes = ["1 ct","2 ct"] }
        return sizes.compactMap { size in
            let line = size + " " + text
            guard line.count <= PantryInput.maxGroceryItemLength, let parsed = parseLine(line),
                  parsed.name == text else { return nil }
            return line
        }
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
            of: #"^\s*(?:[-*+]|[0-9]+[.)](?![0-9])|[a-zA-Z][.)]|\[\s?\]|\[[xX]\]|☐|☑|✓|•)\s*"#,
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
