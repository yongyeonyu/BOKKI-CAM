// QUECTL1003: Keep persisted queue order aligned with the current capture inventory.
public struct CaptureProcessingQueueOrder: Codable, Equatable, Sendable {
    public private(set) var orderedIDs: [String]

    public init(orderedIDs: [String] = []) {
        self.orderedIDs = orderedIDs
    }

    /// Removes stale and duplicate IDs, then appends new captures in chronological order.
    public func resolve(chronologicalIDs: [String]) -> [String] {
        let availableIDs = Set(chronologicalIDs)
        var seen = Set<String>()
        var result: [String] = []

        for id in orderedIDs where availableIDs.contains(id) && seen.insert(id).inserted {
            result.append(id)
        }
        for id in chronologicalIDs where seen.insert(id).inserted {
            result.append(id)
        }

        return result
    }

    /// Reorders pending captures while keeping the current slots of locked captures fixed.
    @discardableResult
    public mutating func setOrder(
        _ requestedIDs: [String],
        chronologicalIDs: [String],
        lockedIDs: Set<String> = []
    ) -> Bool {
        let currentOrder = resolve(chronologicalIDs: chronologicalIDs)
        let lockedAtIndices = currentOrder.enumerated().compactMap { element in
            let (index, id) = element
            return lockedIDs.contains(id) ? (index, id) : nil
        }
        let pendingIDs = currentOrder.filter { !lockedIDs.contains($0) }
        let pendingSet = Set(pendingIDs)
        var seenRequested = Set<String>()
        let requestedPending = requestedIDs.filter {
            pendingSet.contains($0) && seenRequested.insert($0).inserted
        }
        let requestedSet = Set(requestedPending)
        let finalPending = requestedPending + pendingIDs.filter { !requestedSet.contains($0) }

        var pendingIterator = finalPending.makeIterator()
        var lockedIndex = 0
        var result: [String] = []
        result.reserveCapacity(currentOrder.count)
        for (index, id) in currentOrder.enumerated() {
            if lockedIndex < lockedAtIndices.count, lockedAtIndices[lockedIndex].0 == index {
                result.append(id)
                lockedIndex += 1
            } else if let nextPendingID = pendingIterator.next() {
                result.append(nextPendingID)
            }
        }

        guard result != currentOrder else { return false }
        orderedIDs = result
        return true
    }
}
