import Foundation

public protocol GuideStore {
    func load() throws -> [GuideDocument]
    func save(_ documents: [GuideDocument]) throws
}

public enum GuideStoreError: Error { case invalidData, missingFile }

public struct UserDefaultsGuideStore: GuideStore {
    public let defaults: UserDefaults
    public let key: String
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(defaults: UserDefaults = .standard, key: String = "shotguide.documents") {
        self.defaults = defaults; self.key = key; self.encoder = JSONEncoder(); self.decoder = JSONDecoder()
    }
    public func load() throws -> [GuideDocument] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return try decoder.decode([GuideDocument].self, from: data)
    }
    public func save(_ documents: [GuideDocument]) throws { defaults.set(try encoder.encode(documents), forKey: key) }
}

public struct JSONGuideStore: GuideStore {
    public let url: URL
    public init(url: URL) { self.url = url }
    public func load() throws -> [GuideDocument] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([GuideDocument].self, from: Data(contentsOf: url))
    }
    public func save(_ documents: [GuideDocument]) throws {
        let data = try JSONEncoder().encode(documents)
        try data.write(to: url, options: .atomic)
    }
}

// Keep read-modify-write failures visible; a failed decode must never become an empty library.
extension GuideStore {
    func saveDocument(_ document: GuideDocument) throws {
        var documents = try load()
        if let index = documents.firstIndex(where: { $0.id == document.id }) {
            documents[index] = document
        } else {
            documents.append(document)
        }
        try save(documents)
    }
}
