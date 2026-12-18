import UIKit
import Vision
import Foundation

struct ScanDraft: Equatable, Identifiable {
    let id = UUID()
    var product = ""
    var price = ""
    var barcode = ""
    var size = ""
    var unit = "ct"
    var receipt = false

    static func upc(_ input: String) -> String? {
        let raw = input.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        let code = raw.count == 13 && raw.first == "0" ? String(raw.dropFirst()) : raw
        guard code.range(of: #"^[0-9]{12}$"#, options: .regularExpression) != nil,
              code != "000000000000" else { return nil }
        let sum = code.utf8.enumerated().reduce(0) { $0 + (Int($1.element) - 48) * ($1.offset.isMultiple(of: 2) ? 3 : 1) }
        return sum % 10 == 0 ? code : nil
    }

    static func lines(_ text: String) -> [ScanDraft] {
        var rows = [ScanDraft]()
        var previous = ""
        for raw in text.split(whereSeparator: \.isNewline) {
            var row = raw.trimmingCharacters(in: .whitespaces)
            if row.wholeMatch(of: #/\$?[0-9]{1,4}\.[0-9]{2}(?:\s*[A-Za-z])?/#) != nil,
               !previous.isEmpty { row = previous + " " + row }
            previous = ""
            guard let match = row.firstMatch(of: #/^(.+?)\s+\$?([0-9]{1,4}\.[0-9]{2})(?:\s*[A-Za-z])?$/#) else {
                if !row.contains("@"), row.contains(where: \.isLetter), !row.contains("."), row.count <= 70 { previous = row }
                continue
            }
            var name = String(match.1)
            guard name.range(of: #"(?i)\b(sub\s*total|total|balance|cash|change|tax|savings?|coupon|discount|debit|credit|visa|card|tender|mastercard|amex|payment|refund|ebt|due|loyalty|member|rewards?|phone|auth|account|void|bogo|deposit|tips?|fee|return|receipt|register|cashier|store|address|date|order|transaction|weight|qty|each|for)\b|@|[%*/:]|\d+\.\d{2}\b(?!\s*(?:oz|fl oz|lb|gal|kg|g|ml|l)\b)|-\s*$|\b\d+\s*[xX]\s*\d+|^\s*\d+\s*[xX]\b|(?:^|\s)-\s*\d"#, options: .regularExpression) == nil,
                  match.2 != "0.00" else { continue }
            var code = ""
            if let found = name.firstMatch(of: #/\b[0-9]{12,13}\b/#) {
                guard let checked = upc(String(found.output)) else { continue }
                code = checked
                name.removeSubrange(found.range)
            }
            guard name.range(of: #"([0-9][^a-zA-Z]*){7}"#, options: .regularExpression) == nil else { continue }
            let sizes = name.lowercased().matches(of: #/\b([0-9]{1,5}(?:\.[0-9]{1,3})?)\s*(fl\s*oz|oz|ct|gal|lb|ml|kg|g|l)\b/#)
            var size = "", unit = "ct"
            if sizes.count == 1, let pack = sizes.first {
                size = String(pack.1)
                unit = String(pack.2).filter { !$0.isWhitespace }
                if unit == "floz" { unit = "fl oz" }
                name = name.replacingOccurrences(of: String(pack.0), with: "", options: .caseInsensitive)
            }
            name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard name.contains(where: \.isLetter), name.count <= 120 else { continue }
            rows.append(ScanDraft(product: name, price: String(match.2), barcode: code,
                                  size: size, unit: unit, receipt: true))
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
        let clean = { (s:String) in s.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") }
        let body = " " + clean(text) + " "
        let hits = labels.filter { _, label in
            let parts = label.components(separatedBy: " · Orlando, ")
            guard parts.count == 2, let zip = parts[1].split(separator: " ").last, zip.count == 5 else { return false }
            let street = clean(String(parts[1].dropLast(6)))
            return street.count > 5 && [clean(parts[0]), street, String(zip)].allSatisfy { body.contains(" " + $0 + " ") }
        }
        return hits.count == 1 ? hits.first!.key : ""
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
        guard consent, !store.isEmpty, let cents, let code = Self.upc(barcode),
              name.contains(where: \.isLetter), name.count <= 120,
              name.range(of: #"[@\p{Cc}]|([0-9][^a-zA-Z]*){7}"#, options: .regularExpression) == nil,
              amount.range(of: #"^[0-9]{1,6}(\.[0-9]{1,3})?$"#, options: .regularExpression) != nil,
              let number = Double(amount), number > 0, number <= 999999 else { return nil }
        return ["consent": true, "store": store, "day": day, "source": receipt ? "receipt" : "shelf",
                "upc": code, "product": name, "size": amount, "unit": unit, "cents": cents]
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
