import Foundation

// LVNOT3001A: compare against the last published snapshot, not the last sensor frame.
public struct MotionHUDPublicationGate: Sendable {
    public struct Snapshot: Sendable {
        public let roll: Double
        public let bubbleX: Double
        public let bubbleY: Double
        public let hasLevelRoll: Bool
        public let acceleration: Double

        public init(roll: Double, bubbleX: Double, bubbleY: Double, hasLevelRoll: Bool, acceleration: Double) {
            self.roll = roll
            self.bubbleX = bubbleX
            self.bubbleY = bubbleY
            self.hasLevelRoll = hasLevelRoll
            self.acceleration = acceleration
        }
    }

    private var published: Snapshot?
    private var publishedAt: TimeInterval = -.infinity
    public init() {}

    public mutating func shouldPublish(_ next: Snapshot, at time: TimeInterval) -> Bool {
        if let previous = published {
            let delta = 0.00035
            guard time - publishedAt >= 0.1,
                  abs(next.roll - previous.roll) >= delta
                    || abs(next.bubbleX - previous.bubbleX) >= delta
                    || abs(next.bubbleY - previous.bubbleY) >= delta
                    || next.hasLevelRoll != previous.hasLevelRoll
                    || abs(next.acceleration - previous.acceleration) >= 0.005 else { return false }
        }
        published = next
        publishedAt = time
        return true
    }
}
