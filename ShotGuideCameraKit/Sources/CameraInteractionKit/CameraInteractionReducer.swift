import CameraContracts
import Foundation

public enum ModePickerInteractionPhase: String, Equatable, Sendable {
    case idle
    case pressing
    case dragging
    case committing
}

public enum ModePickerInteractionIntent: Equatable, Sendable {
    case tap(CameraMode)
    case beginDrag(gestureID: UUID)
    case updateDrag(gestureID: UUID, pendingMode: CameraMode)
    case snap(gestureID: UUID, finalMode: CameraMode)
    case cancelDrag(gestureID: UUID)
}

public struct ModePickerInteractionState: Equatable, Sendable {
    public fileprivate(set) var phase: ModePickerInteractionPhase = .idle
    public fileprivate(set) var pendingMode: CameraMode?
    public fileprivate(set) var activeGestureID: UUID?
    public fileprivate(set) var commitCount = 0

    public init() {}
}

public struct ModePickerInteractionReducer: Equatable, Sendable {
    public private(set) var state = ModePickerInteractionState()

    public init() {}

    public var phase: ModePickerInteractionPhase { state.phase }
    public var pendingModeID: String? { state.pendingMode?.rawValue }
    public var gestureID: UUID? { state.activeGestureID }
    public var commitCount: Int { state.commitCount }

    @discardableResult
    public mutating func reduce(
        _ intent: ModePickerInteractionIntent,
        currentMode: CameraMode
    ) -> CameraIntent? {
        switch intent {
        case .tap(let mode):
            guard state.phase == .idle else { return nil }
            state.phase = .pressing
            state.pendingMode = mode
            state.phase = .committing
            let effect: CameraIntent? = mode == currentMode ? nil : .selectMode(mode)
            state.commitCount = effect == nil ? 0 : 1
            state.phase = .idle
            state.pendingMode = nil
            return effect

        case .beginDrag(let gestureID):
            state.phase = .dragging
            state.pendingMode = nil
            state.activeGestureID = gestureID
            state.commitCount = 0
            return nil

        case .updateDrag(let gestureID, let pendingMode):
            guard state.phase == .dragging,
                  state.activeGestureID == gestureID else {
                return nil
            }
            state.pendingMode = pendingMode
            return nil

        case .snap(let gestureID, let finalMode):
            guard state.phase == .dragging,
                  state.activeGestureID == gestureID else {
                return nil
            }
            state.pendingMode = finalMode
            state.phase = .committing
            let effect: CameraIntent? = finalMode == currentMode ? nil : .selectMode(finalMode)
            state.commitCount = effect == nil ? 0 : 1
            state.phase = .idle
            state.pendingMode = nil
            state.activeGestureID = nil
            return effect

        case .cancelDrag(let gestureID):
            guard state.phase == .dragging,
                  state.activeGestureID == gestureID else {
                return nil
            }
            state = ModePickerInteractionState()
            return nil
        }
    }

    @discardableResult
    public mutating func reduce(
        _ intent: ModePickerInteractionIntent,
        viewState: CameraViewState
    ) -> CameraIntent? {
        reduce(intent, currentMode: viewState.settings.mode)
    }
}

public struct ModePickerCenterResolver {
    public static func nearestID(
        centers: [String: Double],
        viewportCenter: Double,
        horizontalDrag: Double
    ) -> String? {
        let ordered = centers.sorted {
            let leftDistance = abs($0.value - viewportCenter)
            let rightDistance = abs($1.value - viewportCenter)
            if abs(leftDistance - rightDistance) > 0.5 {
                return leftDistance < rightDistance
            }
            if horizontalDrag < 0 { return $0.value > $1.value }
            if horizontalDrag > 0 { return $0.value < $1.value }
            return $0.key < $1.key
        }
        return ordered.first?.key
    }
}

public struct ModePickerSwipeResolver {
    public static func targetIndex(
        currentIndex: Int,
        count: Int,
        translation: Double,
        predictedEndTranslation: Double? = nil,
        itemStride: Double = 70
    ) -> Int? {
        guard currentIndex >= 0,
              currentIndex < count,
              count > 0,
              itemStride > 0 else {
            return nil
        }
        // Keep touch jitter stationary, even when velocity prediction is noisy.
        guard abs(translation) >= itemStride * 0.10 else { return currentIndex }
        let projectedTranslation: Double
        if let predictedEndTranslation,
           abs(translation) < itemStride * 0.5,
           (translation == 0
                || predictedEndTranslation == 0
                || translation.sign == predictedEndTranslation.sign),
           abs(predictedEndTranslation) > abs(translation) + itemStride * 0.25 {
            projectedTranslation = min(abs(predictedEndTranslation), itemStride)
                * (translation < 0 ? -1 : 1)
        } else {
            projectedTranslation = translation
        }
        // Short intentional swipes latch onto the adjacent mode; long drags
        // retain nearest-center selection across the full rail.
        if abs(projectedTranslation) < itemStride {
            let step = abs(projectedTranslation) >= itemStride * 0.28
                ? (projectedTranslation < 0 ? 1 : -1) : 0
            return min(max(currentIndex + step, 0), count - 1)
        }
        let rawIndex = Double(currentIndex) - projectedTranslation / itemStride
        return min(max(Int(rawIndex.rounded()), 0), count - 1)
    }
}

public struct ModePickerTransitionVisualState: Equatable, Sendable {
    public let sourceMode: CameraMode
    public let targetMode: CameraMode
    public let progress: Double
    public let centerPosition: Double

    public static func resolve(
        modes: [CameraMode],
        currentMode: CameraMode,
        horizontalTranslation: Double,
        itemStride: Double = 70
    ) -> ModePickerTransitionVisualState? {
        guard let currentIndex = modes.firstIndex(of: currentMode),
              !modes.isEmpty,
              itemStride > 0 else {
            return nil
        }

        let rawPosition = Double(currentIndex) - horizontalTranslation / itemStride
        let clampedPosition = min(max(rawPosition, 0), Double(modes.count - 1))
        let delta = clampedPosition - Double(currentIndex)

        guard abs(delta) > .ulpOfOne else {
            return ModePickerTransitionVisualState(
                sourceMode: currentMode,
                targetMode: currentMode,
                progress: 0,
                centerPosition: rawPosition
            )
        }

        let sourceIndex: Int
        let targetIndex: Int
        let progress: Double
        if delta > 0 {
            sourceIndex = Int(clampedPosition.rounded(.down))
            targetIndex = Int(clampedPosition.rounded(.up))
            progress = sourceIndex == targetIndex
                ? 1
                : clampedPosition - Double(sourceIndex)
        } else {
            sourceIndex = Int(clampedPosition.rounded(.up))
            targetIndex = Int(clampedPosition.rounded(.down))
            progress = sourceIndex == targetIndex
                ? 1
                : Double(sourceIndex) - clampedPosition
        }

        return ModePickerTransitionVisualState(
            sourceMode: modes[sourceIndex],
            targetMode: modes[targetIndex],
            progress: min(max(progress, 0), 1),
            centerPosition: rawPosition
        )
    }

    public func selectionProgress(at index: Int) -> Double {
        min(max(1 - abs(Double(index) - centerPosition), 0), 1)
    }
}

public struct CaptureTransitionOperation: Equatable, Sendable {
    public let id: UInt64
    public let expectedStartupGeneration: Int
    public let source: CaptureGraphSignature?
    public let target: CaptureGraphSignature

    public init(
        id: UInt64,
        expectedStartupGeneration: Int,
        source: CaptureGraphSignature?,
        target: CaptureGraphSignature
    ) {
        self.id = id
        self.expectedStartupGeneration = expectedStartupGeneration
        self.source = source
        self.target = target
    }
}

public struct CaptureTransitionCoordinator: Sendable {
    public private(set) var latestOperationID: UInt64 = 0

    public init() {}

    public mutating func begin(
        source: CaptureGraphSignature?,
        target: CaptureGraphSignature,
        currentLifecycleGeneration: Int
    ) -> CaptureTransitionOperation {
        latestOperationID &+= 1
        return CaptureTransitionOperation(
            id: latestOperationID,
            expectedStartupGeneration: currentLifecycleGeneration &+ 1,
            source: source,
            target: target
        )
    }

    public func isCurrent(_ operation: CaptureTransitionOperation) -> Bool {
        operation.id == latestOperationID
    }
}
