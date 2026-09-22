import MultiCameraModes

public enum MultiCameraIndependentFormatScanner {
    public enum ApplicationPhase: Equatable, Sendable {
        case candidate
        case selection
    }

    public struct Candidate<FrontFormat, BackFormat> {
        public let frontOption: MultiCameraVideoOption
        public let backOption: MultiCameraVideoOption
        public let frontFormat: FrontFormat
        public let backFormat: BackFormat
        public let hdrApplied: Bool
    }

    public struct Selection<FrontFormat, BackFormat> {
        public let candidate: Candidate<FrontFormat, BackFormat>
        public let preflight: MultiCameraIndependentFormatPreflight
    }

    public struct Result<FrontFormat, BackFormat> {
        public let selection: Selection<FrontFormat, BackFormat>?
        public let formatApplicationCount: Int
        public let formatScanApplicationCount: Int
    }

    public static func scan<Isolation: Actor, FrontFormat, BackFormat>(
        isolatedBy isolation: isolated Isolation,
        frontOptions: [MultiCameraVideoOption],
        backOptions: [MultiCameraVideoOption],
        mainPane: DualCaptureCameraSide,
        requestedHDR: Bool,
        checkpoint: MultiCameraOperationCheckpoint,
        frontFormats: (MultiCameraVideoOption) -> [FrontFormat],
        backFormats: (MultiCameraVideoOption) -> [BackFormat],
        hdrApplied: (FrontFormat, BackFormat) -> Bool,
        apply: (Candidate<FrontFormat, BackFormat>, ApplicationPhase) -> Bool,
        readCosts: () -> (hardwareCost: Float, pressureCost: Float),
        didEvaluate: (Candidate<FrontFormat, BackFormat>, MultiCameraIndependentFormatPreflight) -> Void,
        didFindBest: (Candidate<FrontFormat, BackFormat>, MultiCameraIndependentFormatPreflight, Int) -> Void,
        didRejectSelection: (Candidate<FrontFormat, BackFormat>, MultiCameraIndependentFormatPreflight) -> Void
    ) async throws -> Result<FrontFormat, BackFormat> {
        var formatApplicationCount = 0
        var formatScanApplicationCount = 0

        let candidatePairs = MultiCameraIndependentFormatPolicy.rankedCandidatePairs(
            frontOptions: frontOptions,
            backOptions: backOptions,
            mainPane: mainPane
        )
        for pair in candidatePairs {
            let frontOption = frontOptions[pair.frontIndex]
            let backOption = backOptions[pair.backIndex]
            try await checkpoint()
            let availableFrontFormats = frontFormats(frontOption)
            let availableBackFormats = backFormats(backOption)
            var best: Selection<FrontFormat, BackFormat>?

            for frontFormat in availableFrontFormats {
                for backFormat in availableBackFormats {
                    try await checkpoint()
                    let candidate = Candidate(
                        frontOption: frontOption,
                        backOption: backOption,
                        frontFormat: frontFormat,
                        backFormat: backFormat,
                        hdrApplied: hdrApplied(frontFormat, backFormat)
                    )
                    formatApplicationCount += 1
                    formatScanApplicationCount += 1
                    guard apply(candidate, .candidate) else { continue }

                    try await checkpoint()
                    let costs = readCosts()
                    let preflight = MultiCameraIndependentFormatPreflight(
                        hdrApplied: candidate.hdrApplied,
                        hardwareCost: costs.hardwareCost,
                        pressureCost: costs.pressureCost
                    )
                    if best.map({
                        MultiCameraIndependentFormatPolicy.shouldPrefer(
                            preflight,
                            over: $0.preflight,
                            requestedHDR: requestedHDR
                        )
                    }) ?? true {
                        best = Selection(candidate: candidate, preflight: preflight)
                    }
                    didEvaluate(candidate, preflight)
                }
            }

            guard let best else { continue }
            didFindBest(
                best.candidate,
                best.preflight,
                availableFrontFormats.count * availableBackFormats.count
            )
            guard best.preflight.accepted else { continue }

            try await checkpoint()
            formatApplicationCount += 1
            guard apply(best.candidate, .selection) else { continue }

            try await checkpoint()
            let selectionCosts = readCosts()
            let selectionPreflight = MultiCameraIndependentFormatPreflight(
                hdrApplied: best.candidate.hdrApplied,
                hardwareCost: selectionCosts.hardwareCost,
                pressureCost: selectionCosts.pressureCost
            )
            guard selectionPreflight.accepted else {
                didRejectSelection(best.candidate, selectionPreflight)
                continue
            }
            return Result(
                selection: best,
                formatApplicationCount: formatApplicationCount,
                formatScanApplicationCount: formatScanApplicationCount
            )
        }

        return Result(
            selection: nil,
            formatApplicationCount: formatApplicationCount,
            formatScanApplicationCount: formatScanApplicationCount
        )
    }
}
