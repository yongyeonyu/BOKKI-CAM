import CameraLUTRender
import Foundation
import ImageIO

// PHFAST1006: Keep native encoded pixels while updating capture metadata.
/// Updates an encoded photo without decoding or recompressing its pixels.
/// Unsupported containers or metadata mappings return nil so the caller can
/// retain its existing metadata-writing fallback.
public enum EncodedPhotoMetadataWriter {
    /// COLORREF1118: what a copy does with the custom XMP colour reference.
    public enum ColorReferenceUpdate: Equatable, Sendable {
        /// The source's reference (if any) stays as it is.
        case keep
        /// The copy carries exactly this reference.
        case set(CameraColorReference)
        /// The copy carries none.
        case remove

        /// `.set` for a reference, `.remove` for nil: the caller states what the file must carry.
        public static func exactly(_ reference: CameraColorReference?) -> ColorReferenceUpdate {
            reference.map { .set($0) } ?? .remove
        }
    }

    /// Source-compatible form of the first COLORREF1118 signature: a reference sets it, nil keeps the source's.
    public static func copying(
        _ data: Data,
        updating updates: [CFString: [CFString: Any]],
        colorReference: CameraColorReference?,
        onFailure: ((String) -> Void)? = nil
    ) -> Data? {
        copying(data, updating: updates, colorReference: colorReference.map { .set($0) } ?? .keep,
                onFailure: onFailure)
    }

    public static func copying(
        _ data: Data,
        updating updates: [CFString: [CFString: Any]],
        colorReference: ColorReferenceUpdate = .keep,   // COLORREF1118: the custom XMP group
        onFailure: ((String) -> Void)? = nil
    ) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source),
              let original = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            onFailure?("unsupported_source")
            return nil
        }
        let metadata: CGMutableImageMetadata
        if let existing = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
            guard let copy = CGImageMetadataCreateMutableCopy(existing) else {
                onFailure?("metadata_copy_failed")
                return nil
            }
            metadata = copy
        } else {
            metadata = CGImageMetadataCreateMutable()
        }
        for (group, values) in updates {
            for (key, value) in values {
                // ImageIO's image-property bridge treats GPS clock strings as
                // local dates and drops DateStamp. XMP requires one UTC instant.
                if group == kCGImagePropertyGPSDictionary,
                   key == kCGImagePropertyGPSDateStamp || key == kCGImagePropertyGPSTimeStamp {
                    continue
                }
                guard CGImageMetadataSetValueMatchingImageProperty(
                    metadata, group, key, value as AnyObject
                ) else {
                    onFailure?("unsupported_metadata_mapping:\(group)/\(key)")
                    return nil
                }
            }
        }
        if let gps = updates[kCGImagePropertyGPSDictionary],
           gps[kCGImagePropertyGPSDateStamp] != nil || gps[kCGImagePropertyGPSTimeStamp] != nil {
            guard let date = gps[kCGImagePropertyGPSDateStamp] as? String,
                  let clock = gps[kCGImagePropertyGPSTimeStamp] as? String,
                  CGImageMetadataSetValueWithPath(metadata, nil, "exif:GPSTimeStamp" as CFString,
                    (date.replacingOccurrences(of: ":", with: "-") + "T" + clock + "Z") as CFString) else {
                onFailure?("unsupported_gps_clock_mapping")
                return nil
            }
        }
        switch colorReference {
        case .keep: break
        case .set(let reference):
            guard reference.write(to: metadata) else {
                onFailure?("unsupported_color_reference")
                return nil
            }
        case .remove:
            guard CameraColorReference.remove(from: metadata) else {
                onFailure?("unsupported_color_reference_removal")
                return nil
            }
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type, 1, nil) else {
            onFailure?("unsupported_destination")
            return nil
        }
        // Supply the complete source metadata with our edits. Sparse merge on
        // HEIF can report success yet omit newly added EXIF/GPS tags.
        guard CGImageDestinationCopyImageSource(destination, source, [
            kCGImageDestinationMetadata: metadata,
            kCGImageDestinationMergeMetadata: false
        ] as CFDictionary, nil),
              let copied = CGImageSourceCreateWithData(output, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(copied, 0, nil) as? [CFString: Any] else {
            onFailure?("container_copy_failed")
            return nil
        }
        if let mismatch = propertyPreservationMismatch(original, copied: properties, updates: updates) {
            onFailure?(mismatch)
            return nil
        }
        if let missing = missingUpdate(updates, in: properties) {
            onFailure?("updated_metadata_mismatch:\(missing)")
            return nil
        }
        // COLORREF1118: the XMP group is checked like the property groups — what was asked for is
        // there, and one the source already carried is not lost.
        let expectedReference: CameraColorReference?
        switch colorReference {
        case .keep: expectedReference = CameraColorReference.reference(inImageData: data)
        case .set(let reference): expectedReference = reference
        case .remove: expectedReference = nil
        }
        if CameraColorReference.reference(in: copied) != expectedReference {
            onFailure?("color_reference_mismatch")
            return nil
        }
        guard preservesAuxiliaryPixels(source, copied: copied) else {
            onFailure?("auxiliary_data_mismatch")
            return nil
        }
        // CopyImageSource already finalized the destination; do not finalize twice.
        return output as Data
    }

    private static func propertyPreservationMismatch(
        _ original: [CFString: Any], copied: [CFString: Any],
        updates: [CFString: [CFString: Any]]
    ) -> String? {
        for (key, value) in original {
            if let edited = updates[key], let group = value as? [CFString: Any] {
                guard let copiedGroup = copied[key] as? [CFString: Any] else { return "missing_group:\(key)" }
                for (property, oldValue) in group where edited[property] == nil {
                    // ImageIO round-trips these native EXIF fractions through
                    // XMP. Variable-aperture camera values can round by a few
                    // billionths; this is representation precision, not lost data.
                    let rational = key == kCGImagePropertyExifDictionary && [
                        kCGImagePropertyExifBrightnessValue, kCGImagePropertyExifApertureValue,
                        kCGImagePropertyExifShutterSpeedValue, kCGImagePropertyExifFNumber,
                        // SPEED11130: a signed EXIF fraction too (56 full re-encodes in the device logs).
                        kCGImagePropertyExifExposureBiasValue
                    ].contains(property)
                    guard equal(oldValue, copiedGroup[property], absoluteTolerance: rational ? 1e-7 : nil) else {
                        return "preserved_property_mismatch:\(key)/\(property)"
                    }
                }
            } else if !equal(value, copied[key]) {
                return "preserved_property_mismatch:\(key)"
            }
        }
        return nil
    }

    /// SAVEHW1101: coordinates round-trip through XMP's degrees-and-minutes form and come back a few
    /// millionths of a degree off (under a metre). Treating that as lost data sent every located
    /// photo to a full re-encode (6 → 14 MB, ~170 ms) on the capture actor.
    /// IP11NIGHT1101: altitude and positioning error come back as whole metres (wrote 31.34, read 31).
    /// That is not worth a full re-encode of every located photo (300-800 ms, 2.7 to 7.5 MB on iPhone 11).
    private static func gpsCoordinateTolerance(group: CFString, key: CFString) -> Double? {
        guard group == kCGImagePropertyGPSDictionary else { return nil }
        if key == kCGImagePropertyGPSLatitude || key == kCGImagePropertyGPSLongitude { return 1e-5 }
        return key == kCGImagePropertyGPSAltitude || key == kCGImagePropertyGPSHPositioningError ? 1 : nil
    }

    /// The first update that did not reach the copy, as `group/key`, or nil when all did.
    private static func missingUpdate(
        _ updates: [CFString: [CFString: Any]], in properties: [CFString: Any]
    ) -> String? {
        for (group, values) in updates {
            guard let actual = properties[group] as? [CFString: Any] else { return "\(group)" }
            for (key, value) in values {
                if group == kCGImagePropertyGPSDictionary, key == kCGImagePropertyGPSTimeStamp,
                   let clock = value as? String, let copiedClock = actual[key] as? String {
                    guard clock.split(separator: ".").first == copiedClock.split(separator: ".").first else { return "\(group)/\(key)" }
                } else if !equal(value, actual[key], absoluteTolerance: gpsCoordinateTolerance(group: group, key: key)) {
                    return "\(group)/\(key) wrote=\(value) read=\(actual[key] ?? "none")"
                }
            }
        }
        return nil
    }

    private static func equal(_ lhs: Any, _ rhs: Any?, absoluteTolerance: Double? = nil) -> Bool {
        guard let rhs else { return false }
        if let a = lhs as? NSNumber, let b = rhs as? NSNumber {
            let x = a.doubleValue, y = b.doubleValue
            return x.isFinite && y.isFinite && abs(x - y) <= (absoluteTolerance ?? max(1, abs(x)) * 1e-12)
        }
        return (lhs as? NSObject)?.isEqual(rhs) == true
    }

    private static func preservesAuxiliaryPixels(_ source: CGImageSource, copied: CGImageSource) -> Bool {
        for type in [kCGImageAuxiliaryDataTypeDepth, kCGImageAuxiliaryDataTypeDisparity,
            kCGImageAuxiliaryDataTypePortraitEffectsMatte, kCGImageAuxiliaryDataTypeSemanticSegmentationSkinMatte,
            kCGImageAuxiliaryDataTypeSemanticSegmentationHairMatte, kCGImageAuxiliaryDataTypeSemanticSegmentationTeethMatte,
            kCGImageAuxiliaryDataTypeSemanticSegmentationGlassesMatte, kCGImageAuxiliaryDataTypeSemanticSegmentationSkyMatte,
            kCGImageAuxiliaryDataTypeHDRGainMap, kCGImageAuxiliaryDataTypeISOGainMap] {
            guard let original = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, type) as? [CFString: Any] else { continue }
            guard let actual = CGImageSourceCopyAuxiliaryDataInfoAtIndex(copied, 0, type) as? [CFString: Any],
                  let pixels = original[kCGImageAuxiliaryDataInfoData],
                  let description = original[kCGImageAuxiliaryDataInfoDataDescription],
                  equal(pixels, actual[kCGImageAuxiliaryDataInfoData]),
                  equal(description, actual[kCGImageAuxiliaryDataInfoDataDescription]) else { return false }
            if let metadata = original[kCGImageAuxiliaryDataInfoMetadata] {
                guard let copiedMetadata = actual[kCGImageAuxiliaryDataInfoMetadata],
                      CFGetTypeID(metadata as CFTypeRef) == CGImageMetadataGetTypeID(),
                      CFGetTypeID(copiedMetadata as CFTypeRef) == CGImageMetadataGetTypeID(),
                      let originalXMP = CGImageMetadataCreateXMPData(metadata as! CGImageMetadata, nil),
                      let copiedXMP = CGImageMetadataCreateXMPData(copiedMetadata as! CGImageMetadata, nil),
                      equal(originalXMP, copiedXMP) else { return false }
            }
        }
        return true
    }
}
