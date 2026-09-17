@preconcurrency import AVFoundation
@preconcurrency import CoreLocation
import CoreMedia
import Darwin
import Foundation
import ImageIO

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

    /// e.g. "1.0.0 (90918)" — the form shown in Settings.
    var displayString: String { "\(version) (\(build))" }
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
        let timeFormatter = DateFormatter()
        timeFormatter.calendar = Calendar(identifier: .gregorian)
        timeFormatter.locale = Locale(identifier: "en_US_POSIX")
        timeFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        timeFormatter.dateFormat = "HH:mm:ss.SSSSSS"
        gps[kCGImagePropertyGPSTimeStamp] = timeFormatter.string(from: timestamp)
        timeFormatter.dateFormat = "yyyy:MM:dd"
        gps[kCGImagePropertyGPSDateStamp] = timeFormatter.string(from: timestamp)
        if let altitude {
            gps[kCGImagePropertyGPSAltitude] = abs(altitude)
            gps[kCGImagePropertyGPSAltitudeRef] = altitude < 0 ? 1 : 0
        }
        return gps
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

    static func current(
        capturedAt: Date = Date(),
        location: CaptureLocationSnapshot?,
        mediaFields: [String: String] = [:]
    ) -> CaptureMetadataSnapshot {
        CaptureMetadataSnapshot(
            capturedAt: capturedAt,
            location: location,
            manufacturer: "Apple",
            hardwareModel: Self.publicHardwareModel(),
            operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
            appVersion: AppVersionInfo.current.version,
            buildNumber: AppVersionInfo.current.build,
            mediaFields: mediaFields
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
            mediaFields: mediaFields.merging(fields) { _, new in new }
        )
    }

    var photoLibraryLocation: CLLocation? { location?.location }

    var quickTimeMetadataItems: [AVMetadataItem] {
        var items = [
            Self.metadataItem(identifier: .quickTimeMetadataCreationDate, value: Self.iso8601(capturedAt)),
            Self.metadataItem(identifier: .commonIdentifierMake, value: manufacturer),
            Self.metadataItem(identifier: .commonIdentifierModel, value: hardwareModel),
            Self.metadataItem(
                identifier: .commonIdentifierSoftware,
                value: "ShotGuide \(appVersion) (\(buildNumber)); \(operatingSystem)"
            )
        ]
        if let location {
            items.append(Self.metadataItem(
                identifier: .quickTimeMetadataLocationISO6709,
                value: location.iso6709
            ))
        }
        if !mediaFields.isEmpty,
           let data = try? JSONSerialization.data(withJSONObject: mediaFields, options: [.sortedKeys]),
           let value = String(data: data, encoding: .utf8) {
            items.append(Self.metadataItem(
                identifier: AVMetadataIdentifier(rawValue: "mdta/com.taption.shotguide.capture"),
                value: value
            ))
        }
        return items
    }

    func embeddingImageMetadata(in data: Data, codec: CapturePhotoCodec) -> Data? {
        guard codec != .raw,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source) else { return nil }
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
        tiff[kCGImagePropertyTIFFSoftware] = "ShotGuide \(appVersion) (\(buildNumber))"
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

        CGImageDestinationAddImageFromSource(destination, source, 0, properties)
        for auxiliaryType in Self.auxiliaryTypes {
            guard let auxiliary = CGImageSourceCopyAuxiliaryDataInfoAtIndex(
                source,
                0,
                auxiliaryType
            ) else { continue }
            CGImageDestinationAddAuxiliaryDataInfo(destination, auxiliaryType, auxiliary)
        }
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    private static let auxiliaryTypes: [CFString] = [
        kCGImageAuxiliaryDataTypeDepth,
        kCGImageAuxiliaryDataTypeDisparity,
        kCGImageAuxiliaryDataTypePortraitEffectsMatte,
        kCGImageAuxiliaryDataTypeSemanticSegmentationSkinMatte,
        kCGImageAuxiliaryDataTypeSemanticSegmentationHairMatte,
        kCGImageAuxiliaryDataTypeSemanticSegmentationTeethMatte,
        kCGImageAuxiliaryDataTypeSemanticSegmentationGlassesMatte,
        kCGImageAuxiliaryDataTypeSemanticSegmentationSkyMatte
    ]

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

    private static func imageUserComment(
        mediaFields: [String: String],
        operatingSystem: String
    ) -> String {
        let fields = mediaFields
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ";")
        return fields.isEmpty ? "ShotGuide;\(operatingSystem)" : "ShotGuide;\(operatingSystem);\(fields)"
    }

    private static func iso8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private static func exifDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.string(from: date)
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

    private let manager = CLLocationManager()
    private var latestLocation: CLLocation?
    private var enabled = false
    private var active = false
    private var rideHUD = false

    var authorizationStatus: CLAuthorizationStatus { manager.authorizationStatus }
    var isFullAccuracy: Bool { manager.accuracyAuthorization == .fullAccuracy }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 10
        manager.activityType = .other
        manager.pausesLocationUpdatesAutomatically = true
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
        guard enabled else { return "위치 태그 꺼짐" }
        switch manager.authorizationStatus {
        case .notDetermined:
            return "위치 권한 확인 중"
        case .denied, .restricted:
            return "위치 권한 없음 · 촬영은 계속 가능"
        case .authorizedAlways, .authorizedWhenInUse:
            guard manager.accuracyAuthorization == .fullAccuracy else {
                return "정확한 위치가 꺼져 있어 태그하지 않음"
            }
            return snapshot() == nil ? "현재 위치 확인 중" : "현재 위치 태그 준비됨"
        @unknown default:
            return "위치 상태 확인 불가"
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
    }

    private func notifyStatus() {
        statusDidChange?(statusText)
    }
}
