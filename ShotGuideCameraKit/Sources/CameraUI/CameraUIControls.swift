import SwiftUI

public struct CameraModePill: View {
    private let title: String
    private let isCentered: Bool

    public init(title: String, isCentered: Bool) {
        self.title = title
        self.isCentered = isCentered
    }

    public var body: some View {
        Text(title)
            .font(.system(size: 13, weight: .medium))
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .allowsTightening(true)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(Color.white.opacity(0.9))
            .frame(width: CameraUIControlMetrics.modeTextWidth)
            .padding(.horizontal, 4)
            .frame(height: CameraUIControlMetrics.modePillHeight)
            .background(Color.black.opacity(0.52), in: Capsule())
            .frame(
                width: CameraUIControlMetrics.modeItemWidth,
                height: CameraUIControlMetrics.modeItemHeight
            )
            .opacity(isCentered ? 0 : 1)
    }
}

public enum CameraCaptureVisualStyle: Equatable, Sendable {
    case photo
    case video(isRecording: Bool)
}

public struct CameraCaptureVisual: View {
    private let style: CameraCaptureVisualStyle

    public init(style: CameraCaptureVisualStyle) {
        self.style = style
    }

    public var body: some View {
        switch style {
        case .photo:
            ZStack {
                Circle()
                    .fill(Color(white: 0.42))
                    .frame(
                        width: CameraUIControlMetrics.photoShutterOuterDiameter,
                        height: CameraUIControlMetrics.photoShutterOuterDiameter
                    )
                Circle()
                    .fill(.white)
                    .frame(
                        width: CameraUIControlMetrics.photoShutterInnerDiameter,
                        height: CameraUIControlMetrics.photoShutterInnerDiameter
                    )
            }
        case .video(let isRecording):
            Circle()
                .stroke(.white, lineWidth: 4)
                .frame(
                    width: CameraUIControlMetrics.videoShutterDiameter,
                    height: CameraUIControlMetrics.videoShutterDiameter
                )
                .overlay {
                    if isRecording {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.red)
                            .frame(width: 30, height: 30)
                    } else {
                        Circle().fill(.red).padding(7)
                    }
                }
                .animation(.easeInOut(duration: 0.18), value: isRecording)
        }
    }
}
