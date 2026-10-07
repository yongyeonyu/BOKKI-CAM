import Foundation

// RFC0061006: Preserve photo filenames and path validation without filesystem or Photos IO.
public enum DeferredPhotoFilePolicy {
    public static func isSafeFilenameScalar(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII && (
            CharacterSet.alphanumerics.contains(scalar)
                || scalar == "-"
                || scalar == "_"
                || scalar == "."
        )
    }

    public static func isValidTakeID(_ takeID: String) -> Bool {
        !takeID.isEmpty && takeID.unicodeScalars.allSatisfy(isSafeFilenameScalar)
    }

    public static func safeFilename(_ value: String) -> String {
        value.unicodeScalars.map { isSafeFilenameScalar($0) ? String($0) : "_" }.joined()
    }

    public static func isValidRelativePath(_ path: String) -> Bool {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        return !path.isEmpty
            && !path.hasPrefix("/")
            && !path.hasPrefix("~")
            && !path.contains("\\")
            && !components.isEmpty
            && components.allSatisfy { component in
                !component.isEmpty && component != "." && component != ".."
            }
    }

    public static func requestsLUT(_ configuration: MultiPhotoLUTConfiguration) -> Bool {
        requestsLUT(intensity: configuration.intensity, identifier: configuration.identifier)
    }

    public static func requestsLUT(intensity: Double, identifier: String?) -> Bool {
        guard let identifier, !identifier.isEmpty, identifier != "identity" else { return false }
        return intensity.isFinite && intensity > 0
    }
}
