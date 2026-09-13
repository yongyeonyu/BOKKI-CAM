import CameraContracts

/// Preview and recording consume the same unrotated video-data frames.
public enum DualAspectFrameRotation {
    public static func offset(
        orientation: CameraPhysicalOrientation,
        defaultOrientation: CameraPhysicalOrientation
    ) -> Double {
        orientation.modeTextRotationAngle - defaultOrientation.modeTextRotationAngle
    }

    public static func degrees(
        source: CameraOrientationResolution?,
        fallback: Double,
        orientation: CameraPhysicalOrientation,
        defaultOrientation: CameraPhysicalOrientation
    ) -> Double {
        CameraSourceToDisplayTransform(
            rotationDegrees: (source?.previewRotationDegrees ?? fallback)
                + offset(orientation: orientation, defaultOrientation: defaultOrientation),
            mirrorsHorizontally: false
        ).rotationDegrees
    }
}
