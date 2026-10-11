import Foundation

// RFC0101006: keep the bounded album page/prefetch and pixel target policy in CameraCore.
public enum PhotoLibraryPaging {
    // CINALB1006: a recent recording's graded output can arrive after its
    // native original. Prefer its concrete Photos identity, not the newest row.
    public static func preferredCaptureAssetID(
        processedIdentifiers: String?, originalIdentifiers: String?
    ) -> String? {
        for identifiers in [processedIdentifiers, originalIdentifiers] {
            if let identifier = identifiers?.split(separator: ";")
                .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
                .first(where: { !$0.isEmpty }) {
                return identifier
            }
        }
        return nil
    }

    public static func selection(
        preferredIndex: Int?, preservedIndex: Int?, currentIndex: Int,
        count: Int, followsRecentCapture: Bool
    ) -> Int {
        guard count > 0 else { return 0 }
        if followsRecentCapture, let preferredIndex, (0..<count).contains(preferredIndex) {
            return preferredIndex
        }
        if let preservedIndex, (0..<count).contains(preservedIndex) {
            return preservedIndex
        }
        return min(max(currentIndex, 0), count - 1)
    }

    public static func prefetchIndices(selection: Int, count: Int) -> Set<Int> {
        guard count > 0 else { return [] }
        let selected = min(max(selection, 0), count - 1)
        let lowerBound = max(0, selected - 1)
        let upperBound = min(count - 1, selected + 1)
        return Set(lowerBound...upperBound)
    }

    public static func pageIndices(selection: Int, count: Int) -> [Int] {
        guard count > 0 else { return [] }
        let selected = min(max(selection, 0), count - 1)
        let lowerBound = max(0, selected - 1)
        let upperBound = min(count - 1, selected + 1)
        return Array(lowerBound...upperBound)
    }

    public static func targetSize(viewport: CGSize, scale: CGFloat) -> CGSize {
        CGSize(
            width: max(1, ceil(viewport.width * scale)),
            height: max(1, ceil(viewport.height * scale))
        )
    }
}
