public enum MultiCameraPreviewFrameDeliveryPolicy {
    public static func requiresSoftwarePreviewFrames(
        isMultiCameraMode: Bool,
        softwarePreviewSelected: Bool,
        previewEffectsRequireFrames: Bool
    ) -> Bool {
        isMultiCameraMode && (softwarePreviewSelected || previewEffectsRequireFrames)
    }
}
