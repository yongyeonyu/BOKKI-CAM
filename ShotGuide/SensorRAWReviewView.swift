import AVFoundation
import AVKit
import CameraCore
import enum CameraCore.HorizonLeveling
import enum CameraCore.CameraMode
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CameraSourceToDisplayTransform
import enum CameraCore.MultiCameraRole
import enum CameraCore.HorizonLockMode
import struct CameraCore.OverlayNormalizedPoint
import struct CameraCore.OverlayVectorColor
import struct CameraCore.OverlayVectorDocument
import struct CameraCore.OverlayVectorPath
import enum CameraCore.OverlayVectorPathKind
import CameraOverlayKit
import CameraModesKit
import MultiCameraModes
import enum MultiPhotoModeRuntime.MultiPhotoProductionResultPolicy
import CameraUI
import CoreImage
import CoreLocation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// RFC0121006: keep the existing RAW review image, metadata and dismissal together.
struct SensorRAWReviewView: View {
    let review: SensorRAWReview
    let onDone: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Image(uiImage: review.image)
                .resizable()
                .scaledToFit()
                .accessibilityLabel("Apple ProRAW DNG Review")
                .accessibilityIdentifier("shotguide.sensorRAW.review.image")
        }
        .safeAreaInset(edge: .top) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple ProRAW · DNG")
                        .font(.headline)
                    Text("\(review.nativeWidth) × \(review.nativeHeight) · Original RAW Review")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button(action: onDone) {
                    Image(systemName: "xmark")
                        .font(.headline.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close RAW Review")
                .accessibilityIdentifier("shotguide.sensorRAW.review.done")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .foregroundStyle(.white)
            .background(.black.opacity(0.82))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.sensorRAW.review")
    }
}
