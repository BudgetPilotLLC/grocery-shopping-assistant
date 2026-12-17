import Foundation

enum ListImportURL {
    static func text(from url: URL) -> String? {
        guard url.scheme?.lowercased() == "pantrycents" else {
            return nil
        }

        let action = [url.host, url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))]
            .compactMap { $0 }
            .first { !$0.isEmpty }?
            .lowercased()
        guard action == "import" || action == "list" else {
            return nil
        }

        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let queryItems = components.queryItems ?? []
        let text = queryItems.first(where: { ["text", "list", "note"].contains($0.name.lowercased()) })?.value
        return cleanedImportText(text)
    }

    private static func cleanedImportText(_ text: String?) -> String? {
        guard let text else { return nil }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
