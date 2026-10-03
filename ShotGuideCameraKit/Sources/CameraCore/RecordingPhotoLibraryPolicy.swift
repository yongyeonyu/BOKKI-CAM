import CameraContracts

// CRAUTO1002: Creator takes always go to Photos; other modes keep the user's preference.
public enum RecordingPhotoLibraryPolicy {
    public static func shouldSave(mode: CameraMode, saveToPhotos: Bool) -> Bool {
        mode == .creator || saveToPhotos
    }
}
