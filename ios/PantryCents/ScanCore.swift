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
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let row = line.trimmingCharacters(in: .whitespaces)
            guard let match = row.firstMatch(of: #/^(.+?)\s+\$?([0-9]{1,4}\.[0-9]{2})(?:\s*[A-Za-z])?$/#),
                  match.1.contains(where: \.isLetter),
                  match.1.range(of: #"(?i)\b(sub\s*total|total|balance|cash|change|tax|savings?|coupon|discount|debit|credit|visa|card|tender|mastercard|payment|refund|ebt|due)\b|@|[0-9]{7}|-$"#, options: .regularExpression) == nil,
                  match.2 != "0.00" else { return nil }
            return ScanDraft(product: String(match.1), price: String(match.2), receipt: true)
        }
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
