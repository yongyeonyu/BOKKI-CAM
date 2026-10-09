import SwiftUI
import WidgetKit

@main
struct ShotGuideControls: WidgetBundle {
    var body: some Widget {
        ShotGuideCameraControl()
    }
}

struct ShotGuideCameraControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.taption.shotguide.camera-control") {
            ControlWidgetButton(action: ShotGuideCameraCaptureIntent()) {
                Label("Camera", systemImage: "camera.shutter.button.fill")
            }
        }
        .displayName("BOKKI CAM Camera")
        .description("Open BOKKI CAM directly in capture mode.")
    }
}
