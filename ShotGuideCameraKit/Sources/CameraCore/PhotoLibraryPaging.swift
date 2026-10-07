import Foundation

// RFC0101006: keep the bounded album page/prefetch and pixel target policy in CameraCore.
public enum PhotoLibraryPaging {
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
