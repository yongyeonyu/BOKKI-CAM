import Foundation

public struct GuideDocument: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var layers: [GuideLayer]
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: UUID = UUID(), name: String = "Untitled Guide", layers: [GuideLayer] = [], createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id; self.name = name; self.layers = layers; self.createdAt = createdAt; self.updatedAt = updatedAt
    }
}
