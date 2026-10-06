import Foundation

/// QRPHOTO106: photo QR contents stay local; only explicit web links can be opened.
public struct PhotoQRCodePayload: Identifiable, Equatable, Sendable {
    public let text: String
    public let url: URL?
    public var id: String { url?.absoluteString ?? text }

    public init(text: String) {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.url = Self.webURL(in: self.text)
    }

    public static func unique(_ contents: [String]) -> [Self] {
        var seen = Set<String>()
        return contents.compactMap { text in
            let item = Self(text: text)
            guard !item.text.isEmpty, seen.insert(item.id).inserted else { return nil }
            return item
        }
    }

    private static func webURL(in text: String) -> URL? {
        guard !text.isEmpty,
              text.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else { return nil }
        let candidate = text.lowercased().hasPrefix("www.") ? "https://" + text : text
        guard var components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.port.map({ (1...65_535).contains($0) }) ?? true else { return nil }
        components.scheme = scheme
        components.host = host.lowercased()
        return components.url
    }
}
