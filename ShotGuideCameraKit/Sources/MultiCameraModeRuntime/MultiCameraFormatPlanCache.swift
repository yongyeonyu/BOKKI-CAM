import MultiCameraModes
import Foundation

public struct MultiCamFormatPlanKey: Hashable, Sendable {
    public let frontDeviceID: String
    public let backDeviceID: String
    public let frontSensorGeneration: UInt64
    public let backSensorGeneration: UInt64
    public let frontResolution: MultiCameraCaptureResolution
    public let frontFrameRate: Double
    public let backResolution: MultiCameraCaptureResolution
    public let backFrameRate: Double
    public let codec: MultiCameraCaptureCodec
    public let hdrEnabled: Bool
    public let processingMode: MultiCameraPreviewProcessingMode
    public let mainPane: DualCaptureCameraSide
    public let stabilizationModeRawValue: Int

    public init(
        frontDeviceID: String,
        backDeviceID: String,
        frontSensorGeneration: UInt64,
        backSensorGeneration: UInt64,
        configuration: MultiCameraCaptureConfiguration,
        stabilizationModeRawValue: Int = 0
    ) {
        self.frontDeviceID = frontDeviceID
        self.backDeviceID = backDeviceID
        self.frontSensorGeneration = frontSensorGeneration
        self.backSensorGeneration = backSensorGeneration
        frontResolution = configuration.resolution(for: .front)
        frontFrameRate = configuration.frameRate(for: .front)
        backResolution = configuration.resolution(for: .back)
        backFrameRate = configuration.frameRate(for: .back)
        codec = configuration.codec
        hdrEnabled = configuration.hdrEnabled
        processingMode = configuration.processingMode
        mainPane = configuration.mainPane
        self.stabilizationModeRawValue = stabilizationModeRawValue
    }
}

public struct ValidatedMultiCamFormatPlan: Equatable, Sendable {
    public let frontOption: MultiCameraVideoOption
    public let backOption: MultiCameraVideoOption
    public let frontFormatID: String
    public let backFormatID: String
    public let hdrApplied: Bool

    public init(
        frontOption: MultiCameraVideoOption,
        backOption: MultiCameraVideoOption,
        frontFormatID: String,
        backFormatID: String,
        hdrApplied: Bool
    ) {
        self.frontOption = frontOption
        self.backOption = backOption
        self.frontFormatID = frontFormatID
        self.backFormatID = backFormatID
        self.hdrApplied = hdrApplied
    }
}

public struct MultiCamFormatPlanCache: Sendable {
    private let capacity: Int
    private var plans: [MultiCamFormatPlanKey: ValidatedMultiCamFormatPlan] = [:]
    private var insertionOrder: [MultiCamFormatPlanKey] = []

    public init(capacity: Int = 24) {
        self.capacity = max(1, capacity)
    }

    public func plan(for key: MultiCamFormatPlanKey) -> ValidatedMultiCamFormatPlan? {
        plans[key]
    }

    public mutating func insert(
        _ plan: ValidatedMultiCamFormatPlan,
        for key: MultiCamFormatPlanKey
    ) {
        insertionOrder.removeAll { $0 == key }
        plans[key] = plan
        insertionOrder.append(key)
        while insertionOrder.count > capacity {
            plans.removeValue(forKey: insertionOrder.removeFirst())
        }
    }

    public mutating func removePlan(for key: MultiCamFormatPlanKey) {
        plans.removeValue(forKey: key)
        insertionOrder.removeAll { $0 == key }
    }
}
