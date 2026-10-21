import AVFoundation
import Combine
import CoreTransferable
import Foundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct PhotoLibraryPickedFile: Transferable, Sendable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .item) { received in
            var destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("shotguide-picker-\(UUID().uuidString)")
            // AVPlayer relies on the extension to recognise the container.
            if !received.file.pathExtension.isEmpty {
                destination.appendPathExtension(received.file.pathExtension)
            }
            try FileManager.default.copyItem(at: received.file, to: destination)
            return PhotoLibraryPickedFile(url: destination)
        }
    }
}

// RFC0101006: one album-screen owner holds only the picker copy and its loading task.
@MainActor
final class PhotoLibraryPickerSelection: ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var player: AVPlayer?
    private(set) var fileURL: URL?
    private var loadTask: Task<Void, Never>?

    func load(_ item: PhotosPickerItem?) {
        guard let item else {
            clear()
            return
        }
        load(
            isImage: item.supportedContentTypes.contains(where: { $0.conforms(to: .image) }),
            copiedFile: { try await item.loadTransferable(type: PhotoLibraryPickedFile.self)?.url }
        )
    }

    /// The operation returns a working copy, never the provider's original file.
    /// Separating transfer from its lifetime also allows controlled late-return tests.
    func load(isImage: Bool, copiedFile: @escaping @MainActor () async throws -> URL?) {
        clear()
        loadTask = Task { @MainActor [weak self] in
            do {
                guard let url = try await copiedFile() else {
                    CameraDiagnostics.shared.record("photo_library_picker_failed", fields: [
                        "reason": "empty_result"
                    ])
                    return
                }
                var keepFile = false
                defer {
                    if !keepFile {
                        try? FileManager.default.removeItem(at: url)
                    }
                }
                try Task.checkCancellation()
                guard let self else { return }
                if isImage, let image = UIImage(contentsOfFile: url.path) {
                    self.fileURL = url
                    self.image = image
                    keepFile = true
                    CameraDiagnostics.shared.record("photo_library_picker_loaded", fields: [
                        "kind": "photo"
                    ])
                    return
                }

                let player = AVPlayer(url: url)
                self.fileURL = url
                self.player = player
                keepFile = true
                CameraDiagnostics.shared.record("photo_library_picker_loaded", fields: [
                    "kind": "video"
                ])
            } catch is CancellationError {
                return
            } catch {
                CameraDiagnostics.shared.record(error: error, event: "photo_library_picker_failed")
            }
        }
    }

    func clear() {
        loadTask?.cancel()
        loadTask = nil
        player?.pause()
        player = nil
        image = nil
        if let url = fileURL {
            try? FileManager.default.removeItem(at: url)
            fileURL = nil
        }
    }

    deinit {
        loadTask?.cancel()
        if let url = fileURL {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
