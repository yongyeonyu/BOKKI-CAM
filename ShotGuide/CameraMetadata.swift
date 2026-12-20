@preconcurrency import AVFoundation
@preconcurrency import CoreLocation
import CoreLocation
import CoreMedia
import Darwin
import Foundation
import ImageIO
import CameraCore
import enum CameraContracts.RawDevelopHandover
import struct CameraContracts.RawDevelopRecipe
import CameraLUTRender
import CameraMediaProcessing
import LUTKit
import UIKit

/// The app's marketing version and build number.
///
/// Read in one place so diagnostics, embedded media metadata and the settings
/// screen can never drift apart.
struct AppVersionInfo: Sendable, Equatable {
    let version: String
    let build: String

    static let current = AppVersionInfo(
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "unknown",
        build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
    )

}

struct CaptureLocationSnapshot: Codable, Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    let altitude: Double?
    let horizontalAccuracy: Double
    let verticalAccuracy: Double?
    let timestamp: Date

    static func validated(
        from location: CLLocation,
        now: Date = Date(),
        hasFullAccuracy: Bool
    ) -> CaptureLocationSnapshot? {
        let age = now.timeIntervalSince(location.timestamp)
        guard hasFullAccuracy,
              CLLocationCoordinate2DIsValid(location.coordinate),
              location.horizontalAccuracy >= 0,
              location.horizontalAccuracy <= 100,
              age >= -5,
              age <= 30 else { return nil }
        let validAltitude = location.verticalAccuracy >= 0 && location.verticalAccuracy <= 100
        return CaptureLocationSnapshot(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            altitude: validAltitude ? location.altitude : nil,
            horizontalAccuracy: location.horizontalAccuracy,
            verticalAccuracy: validAltitude ? location.verticalAccuracy : nil,
            timestamp: location.timestamp
        )
    }

    var location: CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            altitude: altitude ?? 0,
            horizontalAccuracy: horizontalAccuracy,
            verticalAccuracy: verticalAccuracy ?? -1,
            timestamp: timestamp
        )
    }

    var iso6709: String {
        if let altitude {
            return String(
                format: "%+08.4f%+09.4f%+.1f/",
                locale: Locale(identifier: "en_US_POSIX"),
                latitude,
                longitude,
                altitude
            )
        }
        return String(
            format: "%+08.4f%+09.4f/",
            locale: Locale(identifier: "en_US_POSIX"),
            latitude,
            longitude
        )
    }

    var imageGPSDictionary: [CFString: Any] {
        var gps: [CFString: Any] = [
            kCGImagePropertyGPSLatitude: abs(latitude),
            kCGImagePropertyGPSLatitudeRef: latitude >= 0 ? "N" : "S",
            kCGImagePropertyGPSLongitude: abs(longitude),
            kCGImagePropertyGPSLongitudeRef: longitude >= 0 ? "E" : "W",
            kCGImagePropertyGPSHPositioningError: horizontalAccuracy
        ]
        gps[kCGImagePropertyGPSTimeStamp] = Self.gpsTimeFormatter.string(from: timestamp)
        gps[kCGImagePropertyGPSDateStamp] = Self.gpsDateFormatter.string(from: timestamp)
        if let altitude {
            gps[kCGImagePropertyGPSAltitude] = abs(altitude)
            gps[kCGImagePropertyGPSAltitudeRef] = altitude < 0 ? 1 : 0
        }
        return gps
    }

    /// REVIEW1130 S6: made once, not per photo. Only `string(from:)` is called after setup, which DateFormatter
    /// allows from any thread (iOS 7+).
    static let gpsTimeFormatter = makeUTCFormatter("HH:mm:ss.SSSSSS")
    static let gpsDateFormatter = makeUTCFormatter("yyyy:MM:dd")

    private static func makeUTCFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = format
        return formatter
    }
}

struct CaptureMetadataSnapshot: Codable, Equatable, Sendable {
    let capturedAt: Date
    let location: CaptureLocationSnapshot?
    let manufacturer: String
    let hardwareModel: String
    let operatingSystem: String
    let appVersion: String
    let buildNumber: String
    let mediaFields: [String: String]
    /// COLORREF1118: the BOKKI Chart calibration that applies to this capture, for BOKKI Filter.
    /// Nil when no calibration applies, and then nothing is written. `appliedToPixels` says whether the
    /// file this snapshot is written into already carries the correction: false for an original, true
    /// only for output that went through the correction (see `gradedOutput`).
    var colorReference: CameraColorReference? = nil
    /// SAVEFMT1126: the file format chosen when this capture was made. A save that runs later uses it
    /// instead of the setting at that moment; nil (older pending work) falls back to the current setting.
    var saveFormat: CaptureSaveFormat? = nil
    // Job-local opt-in. Older journals decode nil and continue with their original grade.
    var adaptiveLookID: String? = nil

    /// SENSLUT1101: the sensor state recorded with a take or still, if it was.
    var sensorContext: CameraLUTSensorContext? {
        CameraLUTSensorContext(userComment: mediaFields.map { "\($0.key)=\($0.value)" }.joined(separator: ";"))
    }

    static func current(
        capturedAt: Date = Date(),
        location: CaptureLocationSnapshot?,
        mediaFields: [String: String] = [:],
        colorReference: CameraColorReference? = nil
    ) -> CaptureMetadataSnapshot {
        CaptureMetadataSnapshot(
            capturedAt: capturedAt,
            location: location,
            manufacturer: "Apple",
            hardwareModel: Self.publicHardwareModel(),
            operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
            appVersion: AppVersionInfo.current.version,
            buildNumber: AppVersionInfo.current.build,
            mediaFields: mediaFields,
            colorReference: colorReference,
            saveFormat: SaveFormatConverter.currentFormat
        )
    }

    func addingMediaFields(_ fields: [String: String]) -> CaptureMetadataSnapshot {
        CaptureMetadataSnapshot(
            capturedAt: capturedAt,
            location: location,
            manufacturer: manufacturer,
            hardwareModel: hardwareModel,
            operatingSystem: operatingSystem,
            appVersion: appVersion,
            buildNumber: buildNumber,
            mediaFields: mediaFields.merging(fields) { _, new in new },
            colorReference: colorReference,
            saveFormat: saveFormat, adaptiveLookID: adaptiveLookID
        )
    }

    // MARK: COLORREF1118

    /// The reference for a capture made with `lutID` (the look's id) at this moment: the active
    /// calibration of that look on this camera, still unapplied (`appliedToPixels` false).
    /// Nil for no look, the Apple default / untuned Custom, a look without a calibration, or calibration off.
    /// Read through the same hook the look render corrects with (`CameraLUTInputCorrection`), which the
    /// calibration store installs, so what is written is what a render would apply.
    static func colorReference(forLUTID lutID: String?) -> CameraColorReference? {
        guard var reference = appliedColorReference(forLUTID: lutID) else { return nil }
        reference.appliedToPixels = false
        return reference
    }

    /// The reference a full-frame render of `lutID` corrects with now, marked applied.
    static func appliedColorReference(forLUTID lutID: String?) -> CameraColorReference? {
        guard let lutID, lutID != "identity" else { return nil }
        _ = CameraCalibrationStore.shared   // installs the hook on first use
        return CameraLUTInputCorrection.appliedReference(forLUTID: CameraLUTRecipe.baseIdentifier(lutID))
    }

    /// PHOTOLOSS1118: the same snapshot for another frame of the shot (a burst frame's own time).
    func settingCapturedAt(_ date: Date) -> CaptureMetadataSnapshot {
        CaptureMetadataSnapshot(
            capturedAt: date, location: location, manufacturer: manufacturer,
            hardwareModel: hardwareModel, operatingSystem: operatingSystem, appVersion: appVersion,
            buildNumber: buildNumber, mediaFields: mediaFields, colorReference: colorReference,
            saveFormat: saveFormat, adaptiveLookID: adaptiveLookID)
    }

    /// PHOTOLOSS1118: one snapshot per burst frame, each at least a millisecond after the one before
    /// (the frame's own capture time when it has one), so no two frames share a time or a name.
    static func burstFrameSnapshots(_ snapshot: CaptureMetadataSnapshot, frameTimes: [Date]) -> [CaptureMetadataSnapshot] {
        var previous: Date?
        return frameTimes.map { time in
            var date = max(time, snapshot.capturedAt)
            if let previous, date.timeIntervalSince(previous) < 0.001 { date = previous.addingTimeInterval(0.001) }
            previous = date
            return snapshot.settingCapturedAt(date)
        }
    }

    func settingColorReference(_ reference: CameraColorReference?) -> CaptureMetadataSnapshot {
        CaptureMetadataSnapshot(
            capturedAt: capturedAt, location: location, manufacturer: manufacturer,
            hardwareModel: hardwareModel, operatingSystem: operatingSystem, appVersion: appVersion,
            buildNumber: buildNumber, mediaFields: mediaFields, colorReference: reference,
            saveFormat: saveFormat, adaptiveLookID: adaptiveLookID)
    }

    /// The snapshot for a file whose pixels were produced by a look render.
    /// - A full-frame look at intensity above 0 whose calibration is active went through the correction
    ///   hook (`CameraLUTInputCorrection`), so the reference is the profile that was applied, with
    ///   `appliedToPixels` true: a reader must not apply it again.
    /// - A regional or background-only look corrected only part of the frame, which one matrix cannot
    ///   describe: no reference is written.
    /// - Anything else (no look, identity, no active calibration) changed no colour through the
    ///   correction, so the capture's reference stays as it was (`appliedToPixels` false).
    func gradedOutput(lutID: String?, intensity: Double, fullFrame: Bool = true) -> CaptureMetadataSnapshot {
        guard colorReference != nil || lutID != nil else { return self }
        guard fullFrame else { return settingColorReference(nil) }
        guard intensity > 0, let applied = Self.appliedColorReference(forLUTID: lutID) else { return self }
        return settingColorReference(applied)
    }

    /// `gradedOutput` read from the media fields a look render records (`lutIdentifier`,
    /// `lutIntensity`, `lutScope`). Fields without a look leave the snapshot as it is.
    func gradedOutput(fields: [String: String]) -> CaptureMetadataSnapshot {
        guard let lutID = fields["lutIdentifier"] else { return self }
        let scope = fields["lutScope"] ?? "full_frame"
        return gradedOutput(
            lutID: lutID, intensity: fields["lutIntensity"].flatMap(Double.init) ?? 0,
            fullFrame: scope == "full_frame")
    }

    /// `gradedOutput(fields:)` for a file that was already rendered: the reference the render wrote
    /// into `renderedData` (applied, recorded at render time) is the truth, not the calibration store
    /// now. A job resumed in a later session, or a calibration changed after the render, then still
    /// describes the pixels. A full-frame look whose file carries no applied reference ran without a
    /// correction, so the capture's own reference stays; a regional look writes none.
    func gradedOutput(fields: [String: String], renderedData: Data) -> CaptureMetadataSnapshot {
        guard fields["lutIdentifier"] != nil else { return self }
        guard (fields["lutScope"] ?? "full_frame") == "full_frame" else { return settingColorReference(nil) }
        if let rendered = CameraColorReference.reference(inImageData: renderedData), rendered.appliedToPixels {
            return settingColorReference(rendered)
        }
        return self
    }

    /// COLORREF1118: metadata for a still a look render produced (`fields` are the render's media
    /// fields). The one path `saveProcessedPhoto` and the deferred queue both use.
    func embeddingProcessedImageMetadata(
        in data: Data, fields: [String: String], codec: CapturePhotoCodec
    ) -> Data? {
        addingMediaFields(fields).gradedOutput(fields: fields, renderedData: data)
            .embeddingImageMetadata(in: data, codec: codec)
    }

    // CAMLOOK1215: a recipe describes the look, independently of lens calibration and QR processing.
    static func lookRecipeFields(identifier: String, intensity: Double, applied: Bool) -> [String: String] {
        let id = CameraLUTPresets.currentIdentifier(identifier)
        guard intensity.isFinite, intensity > 0, intensity <= 1,
              CameraLUTPresets.group(forIdentifier: id) != nil else { return [:] }
        return ["lutRecipeVersion": "1", "lutIdentifier": id, "lutIntensity": String(intensity),
                "lutScope": "full_frame", "lutApplied": applied ? "1" : "0"]
    }

    // FIVE1215: call only when the writer has committed to a full-frame grade,
    // or for its separate ungraded companion. A selected look alone is insufficient.
    func videoLook(_ item: CameraLUTItem, intensity: Double, applied: Bool) -> CaptureMetadataSnapshot {
        let snapshot = applied ? gradedOutput(lutID: item.id, intensity: intensity) : self
        guard !item.isUserImported, !item.hasNoEffect, !CameraLUTPresets.isPhotoOnly(item.id) else {
            return snapshot
        }
        return snapshot.addingMediaFields(Self.lookRecipeFields(
            identifier: item.id, intensity: intensity, applied: applied))
    }

    // Only the copy published to Photos gets an editable recipe. Never re-encode or change
    // the journal input, which may still be used to render a derivative after a restart.
    static func taggingLookOriginal(_ data: Data, identifier: String, intensity: Double) -> Data {
        let fields = lookRecipeFields(identifier: identifier, intensity: intensity, applied: false)
        guard !fields.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return data
        }
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let existing = exif?[kCGImagePropertyExifUserComment]
        let comment = existing as? String ?? ""
        guard existing == nil || (comment.hasPrefix("BOKKI CAM;") && !comment.contains(";lut")
            && !comment.contains("outputRole=processed")) else { return data }
        let suffix = fields.keys.sorted().map { "\($0)=\(fields[$0] ?? "")" }.joined(separator: ";")
        let updated = (comment.isEmpty ? "BOKKI CAM" : comment) + ";" + suffix
        return EncodedPhotoMetadataWriter.copying(data, updating: [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: updated]
        ], colorReference: .keep) ?? data
    }

    var photoLibraryLocation: CLLocation? { location?.location }

    /// RELFIX1125: a job queued before a look was renamed or merged still carries the old id; the file gets today's.
    static func currentLookFields(_ fields: [String: String]) -> [String: String] {
        var fields = fields
        if let id = fields["lutIdentifier"] { fields["lutIdentifier"] = CameraLUTPresets.currentIdentifier(id) }
        return fields
    }

    var quickTimeMetadataItems: [AVMetadataItem] {
        var items = [
            Self.metadataItem(identifier: .quickTimeMetadataCreationDate, value: Self.iso8601(capturedAt)),
            Self.metadataItem(identifier: .commonIdentifierMake, value: manufacturer),
            Self.metadataItem(identifier: .commonIdentifierModel, value: hardwareModel),
            Self.metadataItem(
                identifier: .commonIdentifierSoftware,
                value: "BOKKI CAM \(appVersion) (\(buildNumber)); \(operatingSystem)"
            )
        ]
        if let location {
            items.append(Self.metadataItem(
                identifier: .quickTimeMetadataLocationISO6709,
                value: location.iso6709
            ))
        }
        if !mediaFields.isEmpty,
           let data = try? JSONSerialization.data(withJSONObject: Self.currentLookFields(mediaFields),
                                                  options: [.sortedKeys]),
           let value = String(data: data, encoding: .utf8) {
            items.append(Self.metadataItem(
                identifier: AVMetadataIdentifier(rawValue: "mdta/com.taption.shotguide.capture"),
                value: value
            ))
        }
        // COLORREF1118: the colour reference, read by BOKKI Filter.
        if let colorReference, let item = try? colorReference.quickTimeMetadataItem() {
            items.append(item)
        }
        return items
    }

    func embeddingImageMetadata(in data: Data, codec: CapturePhotoCodec) -> Data? {
        guard codec != .raw,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source) else { return nil }
        let date = Self.exifDate(capturedAt)
        var updates: [CFString: [CFString: Any]] = [
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: manufacturer,
                kCGImagePropertyTIFFModel: hardwareModel,
                kCGImagePropertyTIFFSoftware: "BOKKI CAM \(appVersion) (\(buildNumber))",
                kCGImagePropertyTIFFDateTime: date
            ],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: date,
                kCGImagePropertyExifDateTimeDigitized: date,
                kCGImagePropertyExifUserComment: Self.imageUserComment(
                    mediaFields: mediaFields, operatingSystem: operatingSystem
                )
            ]
        ]
        if let location { updates[kCGImagePropertyGPSDictionary] = location.imageGPSDictionary }
        if let copied = EncodedPhotoMetadataWriter.copying(
            data, updating: updates,
            // COLORREF1118: the snapshot states what this file carries; nil removes a stale one.
            colorReference: .exactly(colorReference), onFailure: { reason in
            CameraDiagnostics.shared.record("photo_metadata_lossless_fallback", fields: [
                "reason": reason, "codec": codec.rawValue
            ])
        }) { return copied }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type, 1, nil) else {
            return nil
        }
        let properties = (
            CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as NSDictionary?
        )?.mutableCopy() as? NSMutableDictionary ?? NSMutableDictionary()
        let tiff = (
            properties[kCGImagePropertyTIFFDictionary] as? NSDictionary
        )?.mutableCopy() as? NSMutableDictionary ?? NSMutableDictionary()
        tiff[kCGImagePropertyTIFFMake] = manufacturer
        tiff[kCGImagePropertyTIFFModel] = hardwareModel
        tiff[kCGImagePropertyTIFFSoftware] = "BOKKI CAM \(appVersion) (\(buildNumber))"
        tiff[kCGImagePropertyTIFFDateTime] = Self.exifDate(capturedAt)
        properties[kCGImagePropertyTIFFDictionary] = tiff

        let exif = (
            properties[kCGImagePropertyExifDictionary] as? NSDictionary
        )?.mutableCopy() as? NSMutableDictionary ?? NSMutableDictionary()
        exif[kCGImagePropertyExifDateTimeOriginal] = Self.exifDate(capturedAt)
        exif[kCGImagePropertyExifDateTimeDigitized] = Self.exifDate(capturedAt)
        exif[kCGImagePropertyExifUserComment] = Self.imageUserComment(
            mediaFields: mediaFields,
            operatingSystem: operatingSystem
        )
        properties[kCGImagePropertyExifDictionary] = exif
        if let location {
            properties[kCGImagePropertyGPSDictionary] = location.imageGPSDictionary
        }

        properties[kCGImageDestinationLossyCompressionQuality] = 1.0  // PHOTOQ1101 (user: no compression, at least Apple's size)
        CGImageDestinationAddImageFromSource(destination, source, 0, properties)
        // HDRKEEP1101: the shared list also carries the HDR/ISO gain maps this fallback used to drop.
        CameraAuxiliaryImageData.copy(from: source, to: destination)
        guard CGImageDestinationFinalize(destination) else { return nil }
        // COLORREF1118: the re-encode writes properties only; the XMP group goes in as a container copy.
        if let carried = colorReference {
            return carried.embedding(inImageData: output as Data) ?? (output as Data)
        }
        return output as Data
    }

    private static func metadataItem(
        identifier: AVMetadataIdentifier,
        value: String
    ) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value as NSString
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        return item
    }

    // NATLOOK1215: only trust the recipe supplied by the Natural developer for this capture.
    func carryingNaturalRecipe(from metadata: [String: String]) -> CaptureMetadataSnapshot {
        guard metadata["naturalDeveloped"] == "true", let comment = metadata["naturalRecipeComment"] else {
            return self
        }
        return addingMediaFields(["naturalRecipeComment": comment])
    }

    private static func imageUserComment(
        mediaFields: [String: String],
        operatingSystem: String
    ) -> String {
        var current = currentLookFields(mediaFields)
        let natural = current.removeValue(forKey: "naturalRecipeComment")
        let fields = current
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ";")
        let comment = fields.isEmpty ? "BOKKI CAM;\(operatingSystem)" : "BOKKI CAM;\(operatingSystem);\(fields)"
        let plain = asciiUserComment(comment)
        guard var recipe = RawDevelopHandover.recipe(fromComment: natural),
              recipe.version == RawDevelopRecipe.currentVersion, recipe.author == .cam else { return plain }
        // Only a completed full-frame render can name a look for the matching DNG.
        if current["lutRecipeVersion"] == "1", current["lutApplied"] == "1",
           current["lutScope"] == "full_frame", let id = current["lutIdentifier"],
           let amount = current["lutIntensity"].flatMap(Double.init),
           !lookRecipeFields(identifier: id, intensity: amount, applied: true).isEmpty {
            recipe.lutIdentifier = id
            recipe.lutIntensity = amount
        }
        // Keep one valid JSON object for Filter. The delimiters also let existing
        // CameraLUTSensorContext readers find numeric fields inside the string.
        guard let encoded = RawDevelopHandover.encoded(recipe),
              var object = (try? JSONSerialization.jsonObject(with: encoded)) as? [String: Any]
        else { return plain }
        object["camFields"] = plain + ";"
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              data.count <= 16_384, let json = String(data: data, encoding: .utf8)
        else { return RawDevelopHandover.comment(for: recipe) ?? plain }
        return RawDevelopHandover.commentPrefix + json
    }

    /// SPEED11130: EXIF UserComment is stored as ASCII, so ImageIO reads `180°` (Cinema shutter) back as `180?`.
    /// The lossless metadata copy compares what it wrote with what it reads, so every Cinema photo failed that
    /// check and was re-encoded in full (829 `photo_metadata_lossless_fallback` rows in the device logs, all this
    /// comment). The comment keeps its meaning in ASCII instead.
    static func asciiUserComment(_ comment: String) -> String {
        var ascii = String.UnicodeScalarView()
        for scalar in comment.replacingOccurrences(of: "°", with: "deg").unicodeScalars {
            ascii.append(scalar.isASCII ? scalar : "?")
        }
        return String(ascii)
    }

    private static func iso8601(_ date: Date) -> String {
        DiagnosticTimestamp.iso8601Fractional.string(from: date)
    }

    static func exifDate(_ date: Date) -> String {
        exifDateFormatters.formatter(for: .current).string(from: date)
    }

    /// REVIEW1130 S6: one formatter per time zone, made once instead of on every call (several per photo). The zone is
    /// still read per call, as before, so a zone change while the app runs is followed. Only `string(from:)` is called
    /// on a shared formatter, which DateFormatter allows from any thread (iOS 7+).
    private static let exifDateFormatters = ExifDateFormatterCache()

    private final class ExifDateFormatterCache: @unchecked Sendable {
        private let lock = NSLock()
        private var formatters: [TimeZone: DateFormatter] = [:]

        func formatter(for zone: TimeZone) -> DateFormatter {
            lock.lock()
            defer { lock.unlock() }
            if let cached = formatters[zone] { return cached }
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = zone
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
            formatters[zone] = formatter
            return formatter
        }
    }

    private static func publicHardwareModel() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafeBytes(of: &systemInfo.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}

@MainActor
final class CameraLocationService: NSObject, @preconcurrency CLLocationManagerDelegate {
    var statusDidChange: ((String) -> Void)?
    var locationDidChange: ((CLLocation?) -> Void)?
    var mapDirectionDidChange: (() -> Void)?
    private(set) var mapOrientation: RideHUDMapOrientation = .northUp

    private let manager = CLLocationManager()
    private var latestLocation: CLLocation?
    private var enabled = false
    private var active = false
    private var rideHUD = false
    private var latestHeading: CLHeading?
    private var lastHeadingDeliveryUptime: TimeInterval = 0
    private var pendingHeadingDelivery: DispatchWorkItem?
    private var headingMonitoring = false

    var authorizationStatus: CLAuthorizationStatus { manager.authorizationStatus }
    var isFullAccuracy: Bool { manager.accuracyAuthorization == .fullAccuracy }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 10
        manager.activityType = .other
        manager.pausesLocationUpdatesAutomatically = true
        manager.headingFilter = 1
    }

    // MAPDIR1005: sensor ownership follows active HUD demand; north-up needs no
    // compass stream. No extra authorization flow is needed beyond location.
    func updateMapOrientation(_ orientation: RideHUDMapOrientation) {
        guard mapOrientation != orientation else { return }
        mapOrientation = orientation
        updateMonitoring()
        mapDirectionDidChange?()
    }

    func updateHeadingOrientation(_ orientation: UIDeviceOrientation) {
        let headingOrientation: CLDeviceOrientation
        switch orientation {
        case .portrait: headingOrientation = .portrait
        case .portraitUpsideDown: headingOrientation = .portraitUpsideDown
        case .landscapeLeft: headingOrientation = .landscapeLeft
        case .landscapeRight: headingOrientation = .landscapeRight
        default: return // Preserve the last useful pose for flat/unknown devices.
        }
        guard manager.headingOrientation != headingOrientation else { return }
        manager.headingOrientation = headingOrientation
        latestHeading = nil // Wait for a sample calculated using the new axis.
        mapDirectionDidChange?()
    }

    func currentHeadingDegrees(at now: Date = Date()) -> Double? {
        guard mapOrientation == .courseUp, let heading = latestHeading else { return nil }
        return RideHUDMapDirectionPolicy.compassHeadingDegrees(
            trueHeading: heading.trueHeading, magneticHeading: heading.magneticHeading,
            accuracyDegrees: heading.headingAccuracy,
            timestampSeconds: heading.timestamp.timeIntervalSince1970,
            nowSeconds: now.timeIntervalSince1970)
    }

    func applyingMapDirection(to location: RideLocationSnapshot?, telemetry: RideTelemetryState?,
                              now: Date = Date()) -> (location: RideLocationSnapshot, telemetry: RideTelemetryState?)? {
        guard var location, RideHUDMapCameraPolicy.isUsableFix(
            latitude: location.latitude, longitude: location.longitude,
            horizontalAccuracy: location.horizontalAccuracy,
            timestampSeconds: location.timestamp.timeIntervalSince1970,
            nowSeconds: now.timeIntervalSince1970) else { return nil }
        let heading = currentHeadingDegrees(at: now)
        var telemetry = telemetry
        location.headingDegrees = heading
        telemetry?.headingDegrees = heading
        telemetry?.mapOrientation = mapOrientation
        return (location, telemetry)
    }

    func update(enabled: Bool, active: Bool, rideHUD: Bool = false) {
        self.enabled = enabled
        self.active = active
        self.rideHUD = rideHUD
        manager.desiredAccuracy = rideHUD ? kCLLocationAccuracyBestForNavigation : kCLLocationAccuracyBest
        manager.distanceFilter = rideHUD ? 1 : 10
        manager.activityType = rideHUD ? .fitness : .other
        manager.pausesLocationUpdatesAutomatically = !rideHUD
        guard enabled || rideHUD else {
            manager.stopUpdatingLocation()
            latestLocation = nil
            locationDidChange?(nil)
            notifyStatus()
            updateMonitoring()
            return
        }
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        updateMonitoring()
        notifyStatus()
    }

    func snapshot(at date: Date = Date()) -> CaptureLocationSnapshot? {
        guard enabled,
              let latestLocation else { return nil }
        return CaptureLocationSnapshot.validated(
            from: latestLocation,
            now: date,
            hasFullAccuracy: manager.accuracyAuthorization == .fullAccuracy
        )
    }

    var statusText: String {
        guard enabled else { return "Location tag off" }
        switch manager.authorizationStatus {
        case .notDetermined:
            return "Checking location permission"
        case .denied, .restricted:
            return "No location permission · capture continues"
        case .authorizedAlways, .authorizedWhenInUse:
            guard manager.accuracyAuthorization == .fullAccuracy else {
                return "Precise location is off; not tagged"
            }
            return snapshot() == nil ? "Checking current location" : "Location tag ready"
        @unknown default:
            return "Location status unavailable"
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        updateMonitoring()
        notifyStatus()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        latestLocation = locations.max(by: { $0.timestamp < $1.timestamp })
        locationDidChange?(latestLocation)
        notifyStatus()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading heading: CLHeading) {
        guard headingMonitoring else { return }
        latestHeading = heading
        let elapsed = ProcessInfo.processInfo.systemUptime - lastHeadingDeliveryUptime
        if elapsed >= 0.2 {
            publishHeading()
        } else if pendingHeadingDelivery == nil {
            // Coalesce the final heading instead of publishing at sensor frequency.
            let work = DispatchWorkItem { [weak self] in self?.publishHeading() }
            pendingHeadingDelivery = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (0.2 - elapsed), execute: work)
        }
    }

    private func publishHeading() {
        pendingHeadingDelivery?.cancel()
        pendingHeadingDelivery = nil
        guard headingMonitoring else { return }
        lastHeadingDeliveryUptime = ProcessInfo.processInfo.systemUptime
        mapDirectionDidChange?()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code != .locationUnknown {
            latestLocation = nil
            locationDidChange?(nil)
        }
        notifyStatus()
    }

    private func updateMonitoring() {
        let authorized = manager.authorizationStatus == .authorizedAlways
            || manager.authorizationStatus == .authorizedWhenInUse
        if (enabled || rideHUD) && active && authorized {
            manager.startUpdatingLocation()
        } else {
            manager.stopUpdatingLocation()
        }
        let needsHeading = active && rideHUD && authorized && mapOrientation == .courseUp
            && CLLocationManager.headingAvailable()
        if needsHeading != headingMonitoring {
            headingMonitoring = needsHeading
            if needsHeading {
                updateHeadingOrientation(UIDevice.current.orientation)
                manager.startUpdatingHeading()
            } else {
                manager.stopUpdatingHeading()
                pendingHeadingDelivery?.cancel()
                pendingHeadingDelivery = nil
                latestHeading = nil
            }
        }
    }

    private func notifyStatus() {
        statusDidChange?(statusText)
    }
}

/// STAMP1101 (user: place line in English, from the map): reverse-geocoded place names for the photo
/// stamp. `name(near:)` never waits: it returns a name cached within 300 m and, when none is cached,
/// starts a lookup so the next shot nearby has one. Offline, the place line is simply left out.
final class PhotoStampPlaceNames: @unchecked Sendable {
    static let shared = PhotoStampPlaceNames()

    private let lock = NSLock()
    private var cached: (location: CLLocation, name: String)?
    private var lookingUp = false
    private let geocoder = CLGeocoder()

    func name(near location: CLLocation) -> String? {
        lock.lock()
        let hit = cached.flatMap { $0.location.distance(from: location) <= 300 ? $0.name : nil }
        let start = hit == nil && !lookingUp
        if start { lookingUp = true }
        lock.unlock()
        if start { lookUp(location) }
        return hit
    }

    /// Warms the cache for the current position (called when the camera gets a location fix).
    func prefetch(_ location: CLLocation) {
        _ = name(near: location)
    }

    private func lookUp(_ location: CLLocation) {
        geocoder.reverseGeocodeLocation(location, preferredLocale: Locale(identifier: "en_US")) { [weak self] marks, _ in
            guard let self else { return }
            let name = marks?.first.flatMap(Self.line(for:))
            self.lock.withLock {
                if let name { self.cached = (location, name) }
                self.lookingUp = false
            }
        }
    }

    /// `Seongsu-dong, Seoul` — the neighbourhood and the city, the way a travel stamp reads.
    static func line(for mark: CLPlacemark) -> String? {
        let parts = [mark.subLocality ?? mark.name, mark.locality ?? mark.administrativeArea]
            .compactMap { $0 }.filter { !$0.isEmpty }
        var unique: [String] = []
        for part in parts where !unique.contains(part) { unique.append(part) }
        return unique.isEmpty ? (mark.country) : unique.joined(separator: ", ")
    }
}
