import AVFoundation
import CoreImage
import Foundation
import ImageIO
import simd

/// COLORREF1118: the colour reference BOKKI CAM writes into a capture so another app (BOKKI Filter)
/// can correct the camera's colour before a look without a chart at edit time.
///
/// The matrix is the BOKKI Chart calibration result: row-major 3×3 on linear Display P3 (the same
/// convention as `CameraCalibrationProfile.matrix`). `appliedToPixels` is true when the saved pixels
/// already went through this correction; a reader must then not apply it again.
public struct CameraColorReference: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    /// Row-major 3×3, linear Display P3.
    public var matrix: [Double]
    public var chartID: String
    public var focus: String?
    public var deviceModel: String
    public var cameraID: String
    public var createdAt: Date
    /// True when the saved pixels already carry this correction.
    public var appliedToPixels: Bool

    public init(
        version: Int = CameraColorReference.currentVersion,
        matrix: [Double],
        chartID: String,
        focus: String? = nil,
        deviceModel: String,
        cameraID: String,
        createdAt: Date,
        appliedToPixels: Bool
    ) {
        self.version = version
        self.matrix = matrix
        self.chartID = chartID
        self.focus = focus
        self.deviceModel = deviceModel
        self.cameraID = cameraID
        // The JSON keeps milliseconds, so a value made here compares equal after a round trip.
        self.createdAt = Date(timeIntervalSince1970: (createdAt.timeIntervalSince1970 * 1000).rounded() / 1000)
        self.appliedToPixels = appliedToPixels
    }

    public enum ValidationError: Error, Equatable, Sendable {
        case invalidMatrix
        case invalidVersion
        case invalidJSON
    }

    /// Nine finite values and a positive version.
    public func validate() throws {
        guard matrix.count == 9, matrix.allSatisfy(\.isFinite) else { throw ValidationError.invalidMatrix }
        guard version >= 1 else { throw ValidationError.invalidVersion }
    }

    // MARK: Codable

    private enum CodingKeys: String, CodingKey {
        case version, matrix, chartID, focus, deviceModel, cameraID, createdAt, appliedToPixels
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        matrix = try c.decode([Double].self, forKey: .matrix)
        chartID = try c.decode(String.self, forKey: .chartID)
        focus = try c.decodeIfPresent(String.self, forKey: .focus)
        deviceModel = try c.decode(String.self, forKey: .deviceModel)
        cameraID = try c.decode(String.self, forKey: .cameraID)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        appliedToPixels = try c.decode(Bool.self, forKey: .appliedToPixels)
        try validate()
    }

    public func encode(to encoder: Encoder) throws {
        try validate()
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(matrix, forKey: .matrix)
        try c.encode(chartID, forKey: .chartID)
        try c.encodeIfPresent(focus, forKey: .focus)
        try c.encode(deviceModel, forKey: .deviceModel)
        try c.encode(cameraID, forKey: .cameraID)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(appliedToPixels, forKey: .appliedToPixels)
    }

    // MARK: JSON

    nonisolated(unsafe) private static let fractionalDate: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let plainDate = ISO8601DateFormatter()
    private static let dateLock = NSLock()

    private static func formatDate(_ date: Date) -> String { dateLock.withLock { fractionalDate.string(from: date) } }
    private static func parseDate(_ text: String) -> Date? {
        dateLock.withLock { fractionalDate.date(from: text) ?? plainDate.date(from: text) }
    }

    /// Stable key order (sorted), ISO 8601 dates with milliseconds.
    public func jsonData() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(CameraColorReference.formatDate(date))
        }
        return try encoder.encode(self)
    }

    public func jsonString() throws -> String {
        guard let text = String(data: try jsonData(), encoding: .utf8) else { throw ValidationError.invalidJSON }
        return text
    }

    /// Unknown fields (a later version) are ignored; a matrix that is not 9 finite values is rejected.
    public static func decode(json data: Data) throws -> CameraColorReference {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = CameraColorReference.parseDate(text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "date"))
            }
            return date
        }
        return try decoder.decode(CameraColorReference.self, from: data)
    }

    public static func decode(json text: String) throws -> CameraColorReference {
        guard let data = text.data(using: .utf8) else { throw ValidationError.invalidJSON }
        return try decode(json: data)
    }

    // MARK: Colour

    /// sRGB-linear → P3-linear (Core Image's working space is linear sRGB primaries).
    public static let srgbToP3 = simd_double3x3(rows: [
        SIMD3(0.8224621, 0.1775380, 0.0000000),
        SIMD3(0.0331941, 0.9668058, 0.0000000),
        SIMD3(0.0170827, 0.0723974, 0.9105199),
    ])

    /// The correction in Core Image's linear working space, as a filter on `image`.
    public func apply(to image: CIImage) -> CIImage {
        Self.apply(matrix: matrix, to: image)
    }

    /// The one copy of the matrix conversion (`CameraCalibrationProfile.apply` calls this too).
    /// A matrix that is not 9 values leaves the image unchanged.
    public static func apply(matrix: [Double], to image: CIImage) -> CIImage {
        guard matrix.count == 9 else { return image }
        let m = simd_double3x3(rows: [SIMD3(matrix[0], matrix[1], matrix[2]),
                                      SIMD3(matrix[3], matrix[4], matrix[5]),
                                      SIMD3(matrix[6], matrix[7], matrix[8])])
        let w = srgbToP3.inverse * m * srgbToP3
        func row(_ r: Int) -> CIVector { CIVector(x: w[0][r], y: w[1][r], z: w[2][r], w: 0) }
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": row(0), "inputGVector": row(1), "inputBVector": row(2)
        ])
    }

    // MARK: Video (QuickTime metadata)

    /// `mdta/com.bokki.colorreference`: a UTF-8 item holding the JSON.
    public static let quickTimeIdentifier = AVMetadataIdentifier(rawValue: "mdta/com.bokki.colorreference")

    public func quickTimeMetadataItem() throws -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = Self.quickTimeIdentifier
        item.value = try jsonString() as NSString
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        return item
    }

    /// Reads the reference from items whose value is already loaded (items built in memory, or
    /// loaded with `load(.stringValue)`). Use `loadReference(from:)` for items read from a file.
    public static func reference(in items: [AVMetadataItem]) -> CameraColorReference? {
        for item in items where isReferenceItem(item) {
            if let text = loadedString(of: item), let reference = try? decode(json: text) { return reference }
        }
        return nil
    }

    /// Same, loading each matching item's value first (for `asset.load(.metadata)` results).
    public static func loadReference(from items: [AVMetadataItem]) async -> CameraColorReference? {
        for item in items where isReferenceItem(item) {
            if let text = try? await item.load(.stringValue), let reference = try? decode(json: text) {
                return reference
            }
        }
        return nil
    }

    /// The synchronous `value` property is deprecated; KVC reads the same already-loaded value.
    private static func loadedString(of item: AVMetadataItem) -> String? {
        item.value(forKey: "value") as? String
    }

    private static func isReferenceItem(_ item: AVMetadataItem) -> Bool {
        if item.identifier == quickTimeIdentifier { return true }
        return (item.key as? String) == "com.bokki.colorreference" && item.keySpace == .quickTimeMetadata
    }

    // MARK: Photo (XMP)

    public static let xmpNamespaceURI = "https://bokki.app/ns/colorreference/1.0/"
    public static let xmpPrefix = "bokkicr"
    public static let xmpPropertyName = "ColorReference"
    private static var xmpPath: CFString { "\(xmpPrefix):\(xmpPropertyName)" as CFString }

    /// A mutable copy of `metadata` (or a new one) carrying the reference in the custom XMP namespace.
    public func writing(into metadata: CGImageMetadata? = nil) throws -> CGMutableImageMetadata {
        let mutable: CGMutableImageMetadata
        if let metadata {
            guard let copy = CGImageMetadataCreateMutableCopy(metadata) else { throw ValidationError.invalidJSON }
            mutable = copy
        } else {
            mutable = CGImageMetadataCreateMutable()
        }
        guard write(to: mutable) else { throw ValidationError.invalidJSON }
        return mutable
    }

    /// Sets the property on `metadata` in place. False when the namespace or value was refused.
    @discardableResult
    public func write(to metadata: CGMutableImageMetadata) -> Bool {
        guard let text = try? jsonString() else { return false }
        _ = CGImageMetadataRegisterNamespaceForPrefix(
            metadata, Self.xmpNamespaceURI as CFString, Self.xmpPrefix as CFString, nil)
        return CGImageMetadataSetValueWithPath(metadata, nil, Self.xmpPath, text as CFString)
    }

    /// Removes every reference property from `metadata` in place, whatever prefix the file used.
    /// True when none is left.
    @discardableResult
    public static func remove(from metadata: CGMutableImageMetadata) -> Bool {
        if let tags = CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag] {
            for tag in tags {
                guard (CGImageMetadataTagCopyNamespace(tag) as String?) == xmpNamespaceURI,
                      (CGImageMetadataTagCopyName(tag) as String?) == xmpPropertyName,
                      let prefix = CGImageMetadataTagCopyPrefix(tag) as String? else { continue }
                _ = CGImageMetadataRemoveTagWithPath(metadata, nil, "\(prefix):\(xmpPropertyName)" as CFString)
            }
        }
        return reference(in: metadata) == nil
    }

    /// The reference in `metadata`, whatever prefix the file used for the namespace.
    public static func reference(in metadata: CGImageMetadata) -> CameraColorReference? {
        if let text = CGImageMetadataCopyStringValueWithPath(metadata, nil, xmpPath) as String?,
           let reference = try? decode(json: text) { return reference }
        guard let tags = CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag] else { return nil }
        for tag in tags {
            guard (CGImageMetadataTagCopyNamespace(tag) as String?) == xmpNamespaceURI,
                  (CGImageMetadataTagCopyName(tag) as String?) == xmpPropertyName,
                  let text = CGImageMetadataTagCopyValue(tag) as? String,
                  let reference = try? decode(json: text) else { continue }
            return reference
        }
        return nil
    }

    /// Reads the reference from encoded image data (HEIC, JPEG, DNG, ...), first image.
    public static func reference(inImageData data: Data) -> CameraColorReference? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { reference(in: $0) }
    }

    /// Reads the reference from an image source's first image.
    public static func reference(in source: CGImageSource, at index: Int = 0) -> CameraColorReference? {
        CGImageSourceCopyMetadataAtIndex(source, index, nil).flatMap { reference(in: $0) }
    }

    /// For a re-encode that moves no colour (stamp, light effect): the source's reference, if it
    /// had one, goes into the new data unchanged.
    public static func carrying(from source: CGImageSource, into data: Data) -> Data {
        reference(in: source)?.embedding(inImageData: data) ?? data
    }

    /// Writes the reference into encoded image data without touching the pixels; every other
    /// metadata and auxiliary image is carried over. Nil when the container refuses it.
    public func embedding(inImageData data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source) else { return nil }
        let existing = CGImageSourceCopyMetadataAtIndex(source, 0, nil)
        guard let metadata = try? writing(into: existing) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type, 1, nil),
              CGImageDestinationCopyImageSource(destination, source, [
                kCGImageDestinationMetadata: metadata,
                kCGImageDestinationMergeMetadata: false
              ] as CFDictionary, nil),
              Self.reference(inImageData: output as Data) == self else { return nil }
        return output as Data
    }
}
