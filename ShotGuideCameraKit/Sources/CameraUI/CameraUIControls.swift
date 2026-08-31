import SwiftUI

public struct CameraModePill: View {
    private let title: String
    private let selectionProgress: CGFloat
    private let selectedUsesLightText: Bool
    private let contentRotationDegrees: Double

    public init(title: String, isCentered: Bool) {
        self.title = title
        self.selectionProgress = isCentered ? 1 : 0
        self.selectedUsesLightText = false
        self.contentRotationDegrees = 0
    }

    public init(
        title: String,
        selectionProgress: CGFloat,
        selectedUsesLightText: Bool,
        contentRotationDegrees: Double = 0
    ) {
        self.title = title
        self.selectionProgress = min(max(selectionProgress, 0), 1)
        self.selectedUsesLightText = selectedUsesLightText
        self.contentRotationDegrees = contentRotationDegrees.isFinite
            ? contentRotationDegrees
            : 0
    }

    public var body: some View {
        Text(title)
            .font(.system(size: 13, weight: .medium))
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .allowsTightening(true)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .rotationEffect(.degrees(contentRotationDegrees * Double(selectionProgress)))
            .foregroundStyle(
                Color(
                    white: selectedUsesLightText
                        ? 1
                        : 1 - selectionProgress * 0.78
                )
                .opacity(0.9)
            )
            .frame(width: CameraUIControlMetrics.modeTextWidth)
            .padding(.horizontal, 4)
            .frame(height: CameraUIControlMetrics.modePillHeight)
            .background(
                Color.black.opacity(0.52 * (1 - selectionProgress)),
                in: Capsule()
            )
            .frame(
                width: CameraUIControlMetrics.modeItemWidth,
                height: CameraUIControlMetrics.modeItemHeight
            )
            .animation(.easeInOut(duration: 0.18), value: contentRotationDegrees)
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
