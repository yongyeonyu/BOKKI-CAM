// RFC0081006: lossless app/runtime configuration conversion; retain role overrides.
import Foundation
import MultiCameraModeRuntime

extension CaptureVideoResolution {
    var multiCameraRuntimeValue: MultiCameraCaptureResolution {
        MultiCameraCaptureResolution(width: width, height: height)
    }
}

extension CaptureVideoCodec {
    var multiCameraRuntimeValue: MultiCameraCaptureCodec {
        switch self {
        case .h264: .h264
        case .hevc: .hevc
        case .proRes422: .proRes422
        case .av1Experimental: .av1Experimental
        }
    }
}

extension MultiCamProcessingMode {
    var multiCameraRuntimeValue: MultiCameraPreviewProcessingMode {
        switch self {
        case .hardwareOnly: .hardwareOnly
        case .softwareAndHardware: .softwareAndHardware
        }
    }
}

extension DualCaptureVideoConfiguration {
    var multiCameraRuntimeValue: MultiCameraCaptureConfiguration {
        MultiCameraCaptureConfiguration(
            resolution: resolution.multiCameraRuntimeValue,
            frameRate: frameRate,
            frontResolution: frontResolution?.multiCameraRuntimeValue,
            frontFrameRate: frontFrameRate,
            backResolution: backResolution?.multiCameraRuntimeValue,
            backFrameRate: backFrameRate,
            codec: codec.multiCameraRuntimeValue,
            hdrEnabled: hdrEnabled,
            performancePolicy: performancePolicy,
            encodingQuality: encodingQuality,
            encoderTopology: encoderTopology,
            processingMode: processingMode.multiCameraRuntimeValue,
            mainPane: mainPane
        )
    }
}

extension MultiCameraCaptureConfiguration {
    var dualCaptureValue: DualCaptureVideoConfiguration {
        DualCaptureVideoConfiguration(
            resolution: CaptureVideoResolution(width: resolution.width, height: resolution.height),
            frameRate: frameRate,
            frontResolution: frontResolution.map {
                CaptureVideoResolution(width: $0.width, height: $0.height)
            },
            frontFrameRate: frontFrameRate,
            backResolution: backResolution.map {
                CaptureVideoResolution(width: $0.width, height: $0.height)
            },
            backFrameRate: backFrameRate,
            codec: codec.dualCaptureValue,
            hdrEnabled: hdrEnabled,
            performancePolicy: performancePolicy,
            encodingQuality: encodingQuality,
            encoderTopology: encoderTopology,
            processingMode: processingMode.dualCaptureValue,
            mainPane: mainPane
        )
    }
}

extension MultiCameraCaptureCodec {
    var dualCaptureValue: CaptureVideoCodec {
        switch self {
        case .h264: .h264
        case .hevc: .hevc
        case .proRes422: .proRes422
        case .av1Experimental: .av1Experimental
        }
    }
}

extension MultiCameraPreviewProcessingMode {
    var dualCaptureValue: MultiCamProcessingMode {
        switch self {
        case .hardwareOnly: .hardwareOnly
        case .softwareAndHardware: .softwareAndHardware
        }
    }
}

extension DualCaptureVideoOption {
    var multiCameraRuntimeValue: MultiCameraVideoOption {
        MultiCameraVideoOption(
            resolution: resolution.multiCameraRuntimeValue,
            frameRate: frameRate,
            width: width,
            height: height
        )
    }
}

extension MultiCameraVideoOption {
    var dualCaptureValue: DualCaptureVideoOption {
        DualCaptureVideoOption(
            resolution: CaptureVideoResolution(width: resolution.width, height: resolution.height),
            frameRate: frameRate,
            width: width,
            height: height
        )
    }
}
