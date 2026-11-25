import LockedCameraCapture
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LockedCameraViewFinder: UIViewControllerRepresentable {
    let session: LockedCameraCaptureSession

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
        picker.cameraDevice = .rear
        picker.videoQuality = .typeHigh
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        private let session: LockedCameraCaptureSession

        init(session: LockedCameraCaptureSession) {
            self.session = session
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            do {
                if let movieURL = info[.mediaURL] as? URL {
                    try copyMovie(from: movieURL)
                } else if let image = info[.originalImage] as? UIImage {
                    try writeImage(image)
                }
            } catch {
                // RELFIX1125: the capture is gone with this error; say so instead of failing quietly.
                let alert = UIAlertController(title: "Capture Not Saved", message: error.localizedDescription,
                                              preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                picker.present(alert, animated: true)
            }
        }

        private func copyMovie(from source: URL) throws {
            let destination = session.sessionContentURL.appendingPathComponent(
                "locked-\(UUID().uuidString).mov"
            )
            try FileManager.default.copyItem(at: source, to: destination)
        }

        private func writeImage(_ image: UIImage) throws {
            guard let data = image.jpegData(compressionQuality: 1) else {
                throw LockedCaptureWriteError.imageEncodingFailed
            }
            let destination = session.sessionContentURL.appendingPathComponent(
                "locked-\(UUID().uuidString).jpg"
            )
            try data.write(to: destination, options: [.atomic])
        }
    }
}

private enum LockedCaptureWriteError: LocalizedError {
    case imageEncodingFailed

    var errorDescription: String? {
        "Unable to encode the captured image."
    }
}
