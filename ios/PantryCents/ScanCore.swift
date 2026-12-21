import UIKit
import Vision
import Foundation

struct ScanAuthorization: Equatable {
    let user: String
    let automatic: Bool

    func permitsSharing(activeUser: String?, enabled: Bool) -> Bool {
        !user.isEmpty && activeUser == user && automatic && enabled
    }
}

struct ScanDraft: Equatable, Identifiable {
    static func digitalText(_ input: String) -> String? {
        let text = input.replacingOccurrences(of: "\r\n", with: "\n")
        guard text.utf8.count <= 100000, !text.contains("\0"),
              text.split(separator:"\n").count <= 1200,
              text.range(of: #"(?im)^\s*(?:items? )?sub ?total\s*:?\s*\$?\d+\.\d{2}\s*$"#, options: .regularExpression) != nil,
              text.range(of: #"(?i)<html|<!doctype|<script"#, options: .regularExpression) == nil else { return nil }
        return text
    }
    let id = UUID()
    var product = ""
    var price = ""
    var barcode = ""
    var size = ""
    var unit = "ct"
    var receipt = false
    var deal = ""
    var companion = ""
    var freeLine: Bool { receipt && ["0.00", ".00"].contains(price) }

    static func upc(_ input: String) -> String? {
        let raw = input.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        let code = raw.count == 13 && raw.first == "0" ? String(raw.dropFirst()) : raw
        guard code.range(of: #"^[0-9]{12}$"#, options: .regularExpression) != nil,
              code != "000000000000" else { return nil }
        let sum = code.utf8.enumerated().reduce(0) { $0 + (Int($1.element) - 48) * ($1.offset.isMultiple(of: 2) ? 3 : 1) }
        return sum % 10 == 0 ? code : nil
    }

    var receiptKey: String {
        product.uppercased().replacingOccurrences(of: #" +F$"#, with: "", options: .regularExpression)
    }

    static func shoppingList(_ existing: [GroceryListEntry], adding rows: [ScanDraft]) -> [GroceryListEntry] {
        func key(_ raw: String) -> String {
            raw.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }
        var seen = Set(existing.map { key($0.text) })
        var additions: [GroceryListEntry] = []
        for line in rows where line.matchingItem != nil {
            let name = GroceryListEntry.cleanedText(line.receiptKey)
            guard name.count >= 2, safeLabel(name), seen.insert(key(name)).inserted else { continue }
            additions.append(GroceryListEntry(text: name == name.uppercased() ? name.capitalized : name))
        }
        return additions + existing
    }

    static func lines(_ text: String) -> [ScanDraft] {
        var rows = [ScanDraft]()
        var previous = ""
        for raw in text.split(whereSeparator: \.isNewline) {
            var row = raw.trimmingCharacters(in: .whitespaces)
            row = row.replacingOccurrences(of: #"(?i)\s+\$?\.00(?:\s+F)?$"#, with: " 0.00", options: .regularExpression)
            if row.range(of: #"(?i)^(sub[\s-]*total|grand total|total|amount due|balance due)\b"#, options: .regularExpression) != nil { break }
            if row.range(of: #"(?i)^(?:bogo|buy\s+one|coupon|discount|promo|you saved|savings?|store coupon|digital coupon)\b|[-−]\s*\$?\d+\.\d{2}|\d+\.\d{2}\s*-$"#, options: .regularExpression) != nil {
                if !rows.isEmpty && rows[rows.count-1].deal.isEmpty { rows[rows.count-1].deal = "possible" }
                previous = ""
                continue
            }
            if row.wholeMatch(of: #/\$?[0-9]{1,4}\.[0-9]{2}(?:\s*[A-Za-z])?/#) != nil,
               !previous.isEmpty { row = previous + " " + row }
            previous = ""
            guard let match = row.firstMatch(of: #/^(.+?)\s+\$?([0-9]{1,4}\.[0-9]{2})(?:\s*[A-Za-z])?$/#) else {
                if !row.contains("@"), row.contains(where: \.isLetter), !row.contains("."), row.count <= 70 { previous = row }
                continue
            }
            var name = String(match.1)
            guard name.range(of: #"(?i)\b(sub\s*total|total|balance|cash|change|tax|savings?|coupon|discount|debit|credit|visa|card|tender|mastercard|amex|payment|refund|ebt|due|loyalty|member|rewards?|phone|auth|account|void|bogo|deposit|tips?|fee|return|receipt|register|cashier|store|address|date|order|transaction|weight|qty|each|for)\b|@|[%*/:]|\d+\.\d{2}\b(?!\s*(?:oz|fl oz|lb|gal|kg|g|ml|l)\b)|-\s*$|\b\d+\s*[xX]\s*\d+|^\s*\d+\s*[xX]\b|(?:^|\s)-\s*\d"#, options: .regularExpression) == nil else { continue }
            var code = ""
            if let found = name.firstMatch(of: #/\b[0-9]{12,13}\b/#) {
                guard let checked = upc(String(found.output)) else { continue }
                code = checked
                name.removeSubrange(found.range)
            }
            guard name.range(of: #"([0-9][^a-zA-Z]*){7}"#, options: .regularExpression) == nil else { continue }
            let sizes = name.lowercased().matches(of: #/\b([0-9]{1,5}(?:\.[0-9]{1,3})?)\s*(fl\s*oz|fluid ounces?|ounces?|oz|count|ct|gallons?|gal|pounds?|lbs?|ml|kg|g|l)\b/#)
            var size = "", unit = "ct"
            if sizes.count == 1, let pack = sizes.first {
                size = String(pack.1)
                unit = String(pack.2).filter { !$0.isWhitespace }
                switch unit {
                case "floz", "fluidounce", "fluidounces": unit = "fl oz"
                case "ounce", "ounces": unit = "oz"
                case "count": unit = "ct"
                case "gallon", "gallons": unit = "gal"
                case "pound", "pounds", "lbs": unit = "lb"
                default: break
                }
                name = name.replacingOccurrences(of: String(pack.0), with: "", options: .caseInsensitive)
            }
            name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard name.contains(where: \.isLetter), name.count <= 120 else { continue }
            let free = match.2 == "0.00"
            rows.append(ScanDraft(product: name, price: String(match.2), barcode: code,
                                  size: size, unit: unit, receipt: true, deal: free ? "free" : ""))
        }
        // Pair only within the current receipt. Prefer the same item, never reuse a paid line.
        var used = Set<Int>()
        for i in rows.indices where rows[i].freeLine {
            let key = rows[i].receiptKey
            let paid = rows.indices.filter { !used.contains($0) && rows[$0].cents != nil &&
                (rows[i].barcode.isEmpty || rows[$0].barcode.isEmpty || rows[i].barcode == rows[$0].barcode) &&
                (rows[i].size.isEmpty || rows[$0].size.isEmpty ||
                    (rows[i].size == rows[$0].size && rows[i].unit == rows[$0].unit)) }
            let exact = paid.filter { rows[$0].receiptKey == key }
            let matches = exact.isEmpty && key.hasSuffix(" MUFFINS") ?
                paid.filter { rows[$0].receiptKey.hasSuffix(" MUFFINS") } : exact
            guard matches.count == 1, let j = matches.first else { continue }
            used.insert(j)
            rows[j].deal = "bogo"
            rows[j].companion = key
        }
        return rows
    }

    static func receiptDay(_ text: String, now: Date = Date()) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "America/New_York")
        formatter.dateFormat = "M/d/yyyy"
        let dates = Set(text.matches(of: #/\b([0-9]{1,2})[\/-]([0-9]{1,2})[\/-]((?:20)?[0-9]{2})\b/#).map {
            "\($0.1)/\($0.2)/" + ($0.3.count == 2 ? "20" : "") + String($0.3)
        })
        guard dates.count == 1, let day = formatter.date(from: dates.first!),
              day <= now, day > now.addingTimeInterval(-604800) else { return nil }
        return day
    }

    static func branch(_ text: String, labels: [String:String]) -> String {
        let aliases = ["parkway":"pkwy","road":"rd","drive":"dr","avenue":"ave","street":"st",
                       "boulevard":"blvd","place":"pl","highway":"hwy","east":"e","west":"w",
                       "north":"n","south":"s","trail":"trl","lane":"ln","circle":"cir"]
        func clean(_ input: String) -> String {
            input.lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: "")
                .replacingOccurrences(of: "wal-mart", with: "walmart")
                .split { !$0.isLetter && !$0.isNumber }.map { aliases[String($0)] ?? String($0) }.joined(separator: " ")
        }
        let body = " " + clean(text) + " "
        let zips = Set(text.matches(of: #/\b3[2-4][0-9]{3}\b/#).map { String($0.output) })
        let hits = labels.filter { key, label in
            let parts = label.components(separatedBy: " \u{b7} ")
            guard parts.count == 2, let comma = parts[1].firstIndex(of: ","),
                  let zip = parts[1].split(separator: " ").last, zip.count == 5,
                  zips.isEmpty || zips == [String(zip)],
                  body.contains(" " + clean(parts[0]) + " ") else { return false }
            let street = clean(String(parts[1][parts[1].index(after: comma)...].dropLast(6)))
            if street.count > 5 && body.contains(" " + street + " ") { return true }
            guard key == "publix-405" else { return false }
            return body.contains(" good homes plaza ") ||
                (zips.contains("34761") && text.range(of: #"(?i)\b(?:publix|store)\s*#\s*0?405\b"#, options: .regularExpression) != nil)
        }
        return hits.count == 1 ? hits.first!.key : ""
    }

    // A free line only affects its pair when every zero amount is accounted for.
    // Individual deal flags are still enforced by receipt_review on the server.
    static func requiresBatchReview(_ text: String, rows: [ScanDraft]) -> Bool {
        let free = rows.filter(\.freeLine).map(\.receiptKey).sorted()
        guard !free.isEmpty else { return !allowsAutomaticSharing(text) }
        let paired = rows.filter { $0.deal == "bogo" }.map(\.companion).sorted()
        let zero = #"(?m)[ \t]+\$?0?\.00(?:[ \t]+F)?[ \t]*\r?$"#
        guard free == paired, !rows.contains(where: { $0.deal == "possible" }),
              let regex = try? NSRegularExpression(pattern: zero),
              regex.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)) == free.count
        else { return true }
        return !allowsAutomaticSharing(text.replacingOccurrences(of: zero, with: "", options: .regularExpression))
    }

    static func allowsAutomaticSharing(_ text: String) -> Bool {
        let body = text.split(whereSeparator: \.isNewline).filter {
            $0.range(of: #"(?i)^\s*(?:total savings|your savings|you saved|savings summary|thank you for|rewards balance)\b"#, options: .regularExpression) == nil
        }.joined(separator: "\n")
        return body.range(of: #"(?i)\b(coupons?|discounts?|savings?|rewards?|loyalty|member|bogo|void|returns?|refund|promo|sale|qty|each|weight)\b|\b\d+\s+for\b|\s\$?0?\.00\b|@|%|[-−]\s*\$?\d+\.\d\d|\d+\.\d\d\s*-|\b\d+\s*[xX]\b"#, options: .regularExpression) == nil
    }

    // Apply the same exclusions before either submission path, including paired labels.
    static func safeLabel(_ text: String) -> Bool {
        text.contains(where: \.isLetter) &&
        text.range(of: #"(?i)@|[\p{Cc}]|([0-9][^A-Z]*){7}|\b(customer|phone|e-?mail|card|payment|address|cashier|account|loyalty|visa|amex|mastercard|debit|credit|auth|member|rewards?|transaction|balance|receipt|tel|name|subtotal|total|change|cash|tax)\b"#, options: .regularExpression) == nil
    }

    var matchingItem: [String: Any]? {
        guard receipt, let cents = freeLine ? 0 : self.cents,
              product.count <= 80, Self.safeLabel(product),
              companion.isEmpty || (companion.count <= 80 && Self.safeLabel(companion)) else { return nil }
        return ["companion": companion, "deal": deal, "product": product, "cents": cents, "upc": Self.upc(barcode) ?? "",
                "pack": size.isEmpty ? "" : size + " " + unit]
    }

    var cents: Int? {
        let normalized = price.replacingOccurrences(of: ",", with: ".")
        guard normalized.range(of: #"^[0-9]{1,4}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let value = Decimal(string: normalized), value > 0 else { return nil }
        return NSDecimalNumber(decimal: value * 100).intValue
    }

    func contribution(store: String, day: String, consent: Bool) -> [String: Any]? {
        let name = product.trimmingCharacters(in: .whitespacesAndNewlines)
        let amount = size.replacingOccurrences(of: ",", with: ".")
        guard consent, deal.isEmpty, !store.isEmpty, let cents, barcode.isEmpty || Self.upc(barcode) != nil,
              Self.safeLabel(name), name.count <= 120, companion.isEmpty,
              amount.range(of: #"^[0-9]{1,6}(\.[0-9]{1,3})?$"#, options: .regularExpression) != nil,
              let number = Double(amount), number > 0, number <= 999999 else { return nil }
        return ["consent": true, "store": store, "day": day, "source": receipt ? "receipt" : "shelf",
                "upc": Self.upc(barcode) ?? "", "product": name, "size": amount, "unit": unit, "cents": cents]
    }
}

enum ScanReader {
    // A straight-on UPC can still be read if Vision is unavailable. Require
    // matching checked codes on multiple scan lines and all three guards.
    static func horizontalUPC(_ image: CGImage) -> String? {
        let w = image.width, h = image.height
        guard w >= 95, h >= 10,
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let patterns = ["3211","2221","2122","1411","1132","1231","1114","1312","1213","3112"]
        var hits = [String: Int]()
        for line in 2...8 {
            let row = UnsafeBufferPointer(start: pixels.advanced(by: w * (h * line / 10)), count: w)
            let threshold = (Int(row.min()!) + Int(row.max()!)) / 2
            var runs = [0]
            for pixel in row {
                if (Int(pixel) < threshold) != runs.count.isMultiple(of: 2) { runs.append(0) }
                runs[runs.count - 1] += 1
            }
            guard runs.count >= 61 else { continue }
            var found = Set<String>()
            for start in stride(from: 1, through: runs.count - 60, by: 2) {
                let module = Double(runs[start..<(start+59)].reduce(0,+)) / 95
                guard Double(runs[start-1]) >= 5 * module, Double(runs[start+59]) >= 5 * module else { continue }
                let widths = runs[start..<(start+59)].map { Int((Double($0) / module).rounded()) }
                guard widths.prefix(3).allSatisfy({ $0 == 1 }), widths.suffix(3).allSatisfy({ $0 == 1 }),
                      widths[27...31].allSatisfy({ $0 == 1 }) else { continue }
                for bars in [widths, Array(widths.reversed())] {
                    var code = ""
                    for digit in 0..<12 {
                        let i = 3 + digit * 4 + (digit >= 6 ? 5 : 0)
                        let pattern = bars[i..<(i+4)].map(String.init).joined()
                        guard let value = patterns.firstIndex(of: pattern) else { break }
                        code += String(value)
                    }
                    if let upc = ScanDraft.upc(code) { found.insert(upc) }
                }
            }
            for code in found { hits[code, default: 0] += 1 }
        }
        return hits.count == 1 && hits.first!.value >= 3 ? hits.first!.key : nil
    }

    static func recognize(_ images: [UIImage], receipt: Bool) throws -> String {
        try images.map { image in
            try autoreleasepool {
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let scale = min(image.scale, 3200 / max(image.size.width, image.size.height))
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                let flat = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                    image.draw(in: CGRect(origin: .zero, size: size))
                }
                guard let cg = flat.cgImage else { throw URLError(.cannotDecodeContentData) }
                let handler = VNImageRequestHandler(cgImage: cg)
                if !receipt {
                    let request = VNDetectBarcodesRequest()
                    request.symbologies = [.ean13]
                    try? handler.perform([request])
                    let codes = request.results?.compactMap(\.payloadStringValue) ?? []
                    if !codes.isEmpty { return codes.count == 1 ? codes[0] : "" }
                    return horizontalUPC(cg) ?? ""
                }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = false
                try handler.perform([request])
                // Vision often separates the description and right-aligned price.
                var rows: [[VNRecognizedTextObservation]] = []
                for part in (request.results ?? []).sorted(by: { $0.boundingBox.midY > $1.boundingBox.midY }) {
                    if let first = rows.last?.first?.boundingBox,
                       abs(first.midY - part.boundingBox.midY) < min(first.height, part.boundingBox.height) * 0.55 {
                        rows[rows.count - 1].append(part)
                    } else { rows.append([part]) }
                }
                return rows.map { row in
                    row.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                        .compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
                }.joined(separator: "\n")
            }
        }.joined(separator: "\n")
    }
}

struct DeliveryLine: Codable {
    let banner, zip, purchased, product, pack, basis: String
    let quantity, line_cents, unit_cents: Int
    let review: Bool
    var checkedPrice: Bool {
        guard !review, quantity > 0, quantity <= 100, unit_cents > 0, unit_cents <= 999999, line_cents > 0 else { return false }
        if basis == "lb" {
            guard pack.hasSuffix(" lb total"), let weight = Double(pack.dropLast(9)), weight > 0 else { return false }
            return abs(weight * Double(unit_cents) - Double(line_cents)) <= 1
        }
        return basis == "ordered package" && quantity * unit_cents == line_cents &&
            !pack.localizedCaseInsensitiveContains("unconfirmed")
    }
    static func clearPack(_ name: String) -> Bool {
        let packs = name.matches(of: #/(?i)\b[0-9]+(?:\.[0-9]+)?\s*(?:fl oz|oz|lb|count|ct|gal|ml)\b/#)
        guard packs.count == 1, let one = packs.first, one.range.upperBound == name.endIndex,
              let size = Double(one.0.prefix(while: { $0.isNumber || $0 == "." })), size > 0 else { return false }
        return name.range(of: #"(?i)\b(pack|assorted|varies|bundle|each|multipack|coupon|save|off)\b|[0-9]\s*[x×]|%"#, options: .regularExpression) == nil
    }
    var draft: ScanDraft {
        ScanDraft(product: product, price: String(format: "%d.%02d", unit_cents/100, unit_cents%100), receipt: true)
    }
    static func recognizes(_ text: String) -> Bool {
        text.localizedCaseInsensitiveContains("items in your order") || text.localizedCaseInsensitiveContains("order details")
    }
    static func parse(_ text: String) -> [Self] {
        let clean = text.replacingOccurrences(of: "\r", with: "")
        guard let marker = clean.range(of: "items in your order", options: .caseInsensitive) else { return [] }
        let header = String(clean[..<marker.lowerBound])
        let body = String(clean[marker.upperBound...])
        let fresh = header.range(of: #"(?im)(?:^|order details\s+)(?:amazon )?fresh\s*$"#, options:.regularExpression) != nil
        let whole = header.localizedCaseInsensitiveContains("Whole Foods Market")
        guard fresh != whole,
              let day = header.firstMatch(of: #/(?i)ordered +([A-Za-z]+ [0-9]{1,2}, 20[0-9]{2})/#),
              let location = header.firstMatch(of: #/(?i)\bFL +([0-9]{5})\b/#),
              let subtotal = header.firstMatch(of: #/(?i)subtotal:?\s*\$([0-9]+\.[0-9]{2})/#),
              let count = body.firstMatch(of: #/^\s*\(([0-9]+)\)/#) else { return [] }
        let date = DateFormatter()
        date.locale = Locale(identifier:"en_US_POSIX")
        date.timeZone = TimeZone(identifier:"America/New_York")
        date.dateFormat = "MMMM d, yyyy"
        guard let d = date.date(from:String(day.1)), d <= Date() else { return [] }
        date.dateFormat = "yyyy-MM-dd"
        var rows = [Self]()
        var pending: (String,Int,Bool)?
        for line in body.split(whereSeparator: \.isNewline).map({String($0).trimmingCharacters(in:.whitespaces)}) {
            if let item = line.firstMatch(of: #/^(.+?)\s*\$([0-9]{1,4}\.[0-9]{2})$/#) {
                guard pending == nil, let cents = Int(item.2.replacingOccurrences(of:".",with:"")), cents > 0 else { return [] }
                let name = String(item.1.prefix(80)).trimmingCharacters(in:.whitespaces)
                guard name.count > 1, ScanDraft.safeLabel(name) else { return [] }
                pending = (name,cents,item.1.count > 80)
            } else if let q = line.firstMatch(of: #/(?i)^qty:?\s*([0-9]{1,2})$/#) {
                guard let (name,total,truncated) = pending, let n=Int(q.1), n>0, total>=n else { return [] }
                let pack = name.firstMatch(of: #/(?i)\b[0-9]+(?:\.[0-9]+)?\s*(?:fl oz|oz|lb|count|ct|gal|ml)\b/#)
                rows.append(Self(banner: fresh ? "Amazon Fresh":"Whole Foods Market", zip:String(location.1), purchased:date.string(from:d), product:name, pack:pack.map {String($0.0)} ?? "Size unconfirmed", basis:"ordered package",quantity:n,line_cents:total,unit_cents:(total+n/2)/n,review:truncated || total % n != 0 || !Self.clearPack(name)))
                pending = nil
            } else if line.lowercased().hasPrefix("weight:") {
                guard let last=rows.popLast(), let weight=line.firstMatch(of:#/(?i)weight:\s*([0-9.]+) lb\s*\(\$([0-9]+\.[0-9]{2})\/lb\)/#),
                      let lb=Double(weight.1), let price=Int(weight.2.replacingOccurrences(of:".",with:"")), price>0,
                      abs(lb*Double(price)-Double(last.line_cents)) <= 1 else { return [] }
                rows.append(Self(banner:last.banner,zip:last.zip,purchased:last.purchased,product:last.product,pack:String(weight.1)+" lb total",basis:"lb",quantity:last.quantity,line_cents:last.line_cents,unit_cents:price,review:false))
            }
        }
        guard pending == nil, rows.reduce(0,{$0+$1.quantity}) == Int(count.1),
              rows.reduce(0,{$0+$1.line_cents}) == Int(subtotal.1.replacingOccurrences(of:".",with:"")) else { return [] }
        return rows
    }
}

struct GroceryBudget {
    struct Quote {
        let item, source: String
        let cents: Int
    }
    static func key(_ text: String) -> String {
        text.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    static func recent(_ orders: [DeliveryLine]) -> [DeliveryLine] {
        let groups = Dictionary(grouping: orders.filter { $0.basis == "ordered package" && !$0.pack.isEmpty && !$0.product.isEmpty }) {
            key($0.product + " " + $0.pack)
        }
        return groups.values.compactMap { group -> DeliveryLine? in
            guard let newest = group.max(by: { $0.purchased < $1.purchased }), newest.checkedPrice,
                  group.filter({ $0.purchased == newest.purchased }).allSatisfy({ $0.checkedPrice && $0.unit_cents == newest.unit_cents }) else { return nil }
            return newest
        }.sorted { ($0.purchased,$0.product,$0.pack) > ($1.purchased,$1.product,$1.pack) }
    }
    static func quotes(_ entries: [GroceryListEntry], orders: [DeliveryLine], region: [RegionEstimate]) -> [Quote] {
        var prices = [String:Quote]()
        for line in recent(orders) {
            let name = line.product + " " + line.pack
            prices[key(name)] = Quote(item:name,source:line.banner + " · paid " + line.purchased,cents:line.unit_cents)
        }
        return entries.filter { !$0.isChecked }.compactMap { entry in
            let k = key(entry.text)
            if let paid = prices[k] { return paid }
            let matches = region.filter { row in
                let parts = row.label.components(separatedBy: " · ")
                guard parts.count == 2 else { return false }
                let name = key(parts[0])
                let unit = key(parts[1]).replacingOccurrences(of:" per ",with:" ")
                let pack = unit.hasPrefix("per ") ? "1 " + unit.dropFirst(4) : unit
                let short = pack.hasSuffix(" package") ? String(pack.dropLast(8)) : pack
                return [name+" "+pack,pack+" "+name,name+" "+short,short+" "+name].contains(k) ||
                    (name == "bananas" && short == "1 lb" && k == "bananas")
            }
            guard matches.count == 1, let row = matches.first else { return nil }
            return Quote(item:row.label,source:"USDA Southeast · " + row.reported,cents:row.cents)
        }
    }
}
