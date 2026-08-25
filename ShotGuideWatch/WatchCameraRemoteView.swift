import SwiftUI

struct WatchCameraRemoteView: View {
    @ObservedObject var remote: WatchCameraRemoteSession

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(.black)
                if let thumbnail = remote.thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                } else {
                    Image(systemName: "camera.fill")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 86)

            Text(remote.isRecording ? durationText : remote.mode.uppercased())
                .font(.caption.monospacedDigit())
                .foregroundStyle(remote.isRecording ? .red : .primary)

            HStack(spacing: 18) {
                Button(action: remote.flip) {
                    Image(systemName: "arrow.triangle.2.circlepath.camera")
                }
                .buttonStyle(.plain)

                Button(action: remote.capture) {
                    ZStack {
                        Circle().fill(remote.isRecording ? .red : .white)
                        if remote.isRecording {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(.white)
                                .frame(width: 17, height: 17)
                        }
                    }
                    .frame(width: 48, height: 48)
                }
                .buttonStyle(.plain)

                Button(action: remote.pause) {
                    Image(systemName: remote.isPaused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(.plain)
                .disabled(!remote.isRecording)
            }
        }
        .padding(.horizontal, 8)
        .disabled(!remote.isReachable)
    }

    private var durationText: String {
        let seconds = Int(remote.duration.rounded(.down))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
