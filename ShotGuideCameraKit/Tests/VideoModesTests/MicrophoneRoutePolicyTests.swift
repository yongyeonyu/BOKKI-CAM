import XCTest
@testable import VideoModes

final class MicrophoneRoutePolicyTests: XCTestCase {
    private let builtIn = MicrophoneInputInventory.builtInOnly()

    // MARK: - Priority ladder

    func testAirPodsWinOverEverythingElse() {
        let inventory = MicrophoneInputInventory(
            hasAirPods: true, hasAux: true,
            hasBuiltInFront: true, hasBuiltInBack: true
        )
        let resolved = MicrophoneRoutePolicy.resolve(
            requested: nil, cameraPosition: .back, inventory: inventory
        )
        XCTAssertEqual(resolved.kind, .airPods)
        XCTAssertEqual(resolved.reason, "automatic")
    }

    func testExternalMicrophoneBeatsTheBuiltInPair() {
        let inventory = MicrophoneInputInventory(
            hasAux: true, hasBuiltInFront: true, hasBuiltInBack: true
        )
        let resolved = MicrophoneRoutePolicy.resolve(
            requested: nil, cameraPosition: .front, inventory: inventory
        )
        XCTAssertEqual(resolved.kind, .aux)
    }

    func testAutomaticFollowsTheCameraSide() {
        XCTAssertEqual(
            MicrophoneRoutePolicy.resolve(
                requested: nil, cameraPosition: .back, inventory: builtIn
            ).kind,
            .back
        )
        XCTAssertEqual(
            MicrophoneRoutePolicy.resolve(
                requested: nil, cameraPosition: .front, inventory: builtIn
            ).kind,
            .front
        )
    }

    func testAutomaticFallsBackToTheOtherBuiltInWhenTheFacingSourceIsMissing() {
        let rearOnly = MicrophoneInputInventory(hasBuiltInBack: true)
        XCTAssertEqual(
            MicrophoneRoutePolicy.resolve(
                requested: nil, cameraPosition: .front, inventory: rearOnly
            ).kind,
            .back
        )
    }

    func testSystemIsTheLastResort() {
        let systemOnly = MicrophoneInputInventory(hasSystemBuiltIn: true)
        let resolved = MicrophoneRoutePolicy.resolve(
            requested: nil, cameraPosition: .back, inventory: systemOnly
        )
        XCTAssertEqual(resolved.kind, .system)
        XCTAssertFalse(resolved.enhanced)
    }

    func testNoInputAtAllStillReturnsADecision() {
        let resolved = MicrophoneRoutePolicy.resolve(
            requested: nil,
            cameraPosition: .back,
            inventory: MicrophoneInputInventory()
        )
        XCTAssertEqual(resolved.kind, .system)
        XCTAssertEqual(resolved.reason, "no_input_available")
    }

    // MARK: - Explicit requests

    func testAnExplicitRequestIsHonouredWhenAvailable() {
        let inventory = MicrophoneInputInventory(
            hasAirPods: true, hasAux: true,
            hasBuiltInFront: true, hasBuiltInBack: true
        )
        XCTAssertEqual(
            MicrophoneRoutePolicy.resolve(
                requested: .back, cameraPosition: .front, inventory: inventory
            ).kind,
            .back
        )
        XCTAssertEqual(
            MicrophoneRoutePolicy.resolve(
                requested: .aux, cameraPosition: .back, inventory: inventory
            ).kind,
            .aux
        )
    }

    func testAnUnavailableRequestFallsThroughTheLadder() {
        // Asked for AirPods, none connected: the external microphone is next.
        let inventory = MicrophoneInputInventory(
            hasAux: true, hasBuiltInFront: true, hasBuiltInBack: true
        )
        let resolved = MicrophoneRoutePolicy.resolve(
            requested: .airPods, cameraPosition: .back, inventory: inventory
        )
        XCTAssertEqual(resolved.kind, .aux)
        XCTAssertEqual(resolved.reason, "requested_unavailable")
    }

    func testAnUnavailableFrontRequestLandsOnTheRearMicrophone() {
        let rearOnly = MicrophoneInputInventory(hasBuiltInBack: true)
        let resolved = MicrophoneRoutePolicy.resolve(
            requested: .front, cameraPosition: .front, inventory: rearOnly
        )
        XCTAssertEqual(resolved.kind, .back)
        XCTAssertEqual(resolved.reason, "requested_unavailable")
    }

    // MARK: - Enhanced microphone table

    func testBuiltInPairWithoutAccessories() {
        for kind in [MicrophoneRouteKind.front, .back] {
            let resolved = MicrophoneRoutePolicy.resolve(
                requested: kind, cameraPosition: kind, inventory: builtIn
            )
            XCTAssertTrue(resolved.enhanced, "\(kind) should combine both built-ins")
            XCTAssertEqual(resolved.enhancedInputs, [.back, .front])
        }
    }

    func testAuxPairsWithSystem() {
        let inventory = MicrophoneInputInventory(
            hasAux: true, hasBuiltInFront: true, hasBuiltInBack: true, hasSystemBuiltIn: true
        )
        let resolved = MicrophoneRoutePolicy.resolve(
            requested: .aux, cameraPosition: .back, inventory: inventory
        )
        XCTAssertEqual(resolved.enhancedInputs, [.system, .aux])
    }

    func testAirPodsPairWithSystem() {
        let inventory = MicrophoneInputInventory(
            hasAirPods: true, hasBuiltInFront: true, hasBuiltInBack: true, hasSystemBuiltIn: true
        )
        let resolved = MicrophoneRoutePolicy.resolve(
            requested: .airPods, cameraPosition: .front, inventory: inventory
        )
        XCTAssertEqual(resolved.enhancedInputs, [.airPods, .system])
    }

    func testOneBuiltInSourceAloneCannotBeEnhanced() {
        let frontOnly = MicrophoneInputInventory(hasBuiltInFront: true)
        let resolved = MicrophoneRoutePolicy.resolve(
            requested: .front, cameraPosition: .front, inventory: frontOnly
        )
        XCTAssertFalse(resolved.enhanced)
        XCTAssertTrue(resolved.enhancedInputs.isEmpty)
    }

    func testCinematicNeverUsesTheEnhancedMicrophone() {
        for kind in [MicrophoneRouteKind.front, .back, .aux, .airPods] {
            let inventory = MicrophoneInputInventory(
                hasAirPods: true, hasAux: true,
                hasBuiltInFront: true, hasBuiltInBack: true, hasSystemBuiltIn: true
            )
            let resolved = MicrophoneRoutePolicy.resolve(
                requested: kind, cameraPosition: .back,
                inventory: inventory, sessionKind: .cinematic
            )
            XCTAssertFalse(resolved.enhanced, "cinematic must not enhance \(kind)")
            XCTAssertTrue(resolved.enhancedInputs.isEmpty)
        }
    }

    func testCinematicStillAllowsASingleAuxOrAirPodsInput() {
        let inventory = MicrophoneInputInventory(
            hasAirPods: true, hasAux: true,
            hasBuiltInFront: true, hasBuiltInBack: true
        )
        XCTAssertEqual(
            MicrophoneRoutePolicy.resolve(
                requested: .aux, cameraPosition: .back,
                inventory: inventory, sessionKind: .cinematic
            ).kind,
            .aux
        )
        XCTAssertEqual(
            MicrophoneRoutePolicy.resolve(
                requested: .airPods, cameraPosition: .back,
                inventory: inventory, sessionKind: .cinematic
            ).kind,
            .airPods
        )
    }

    func testMultiCameraCombinationAddsTheAccessoryToBothBuiltIns() {
        let inventory = MicrophoneInputInventory(
            hasAux: true, hasBuiltInFront: true, hasBuiltInBack: true
        )
        XCTAssertEqual(
            MicrophoneRoutePolicy.resolve(
                requested: .aux, cameraPosition: .back,
                inventory: inventory, sessionKind: .multiCameraCombination
            ).enhancedInputs,
            [.back, .front, .aux]
        )
        let airPods = MicrophoneInputInventory(
            hasAirPods: true, hasBuiltInFront: true, hasBuiltInBack: true
        )
        XCTAssertEqual(
            MicrophoneRoutePolicy.resolve(
                requested: .airPods, cameraPosition: .back,
                inventory: airPods, sessionKind: .multiCameraCombination
            ).enhancedInputs,
            [.back, .front, .airPods]
        )
    }

    func testMultiCameraCombinationWithSystemAddsTheSystemInput() {
        let inventory = MicrophoneInputInventory(
            hasBuiltInFront: true, hasBuiltInBack: true, hasSystemBuiltIn: true
        )
        XCTAssertEqual(
            MicrophoneRoutePolicy.resolve(
                requested: .system, cameraPosition: .back,
                inventory: inventory, sessionKind: .multiCameraCombination
            ).enhancedInputs,
            [.back, .front, .system]
        )
    }

    func testPriorityOrderIsTheStatedOne() {
        XCTAssertEqual(
            MicrophoneRoutePolicy.fallbackPriority,
            [.airPods, .aux, .back, .front, .system]
        )
    }

    // MARK: - MICRES1026D: the pattern decides mono vs stereo

    func testEnhancedPairTakesTheStereoPattern() {
        XCTAssertEqual(
            MicrophoneRoutePolicy.polarPattern(
                prefersStereo: true,
                supported: [.omnidirectional, .subcardioid, .stereo]
            ),
            .stereo
        )
    }

    func testSingleDirectionalMicrophoneKeepsCardioidEvenWhenStereoIsOffered() {
        XCTAssertEqual(
            MicrophoneRoutePolicy.polarPattern(
                prefersStereo: false,
                supported: [.omnidirectional, .cardioid, .subcardioid, .stereo]
            ),
            .cardioid,
            "a single-microphone route must not silently become the array"
        )
    }

    func testHardwareWithoutCardioidFallsBackToSubcardioid() {
        XCTAssertEqual(
            MicrophoneRoutePolicy.polarPattern(
                prefersStereo: false,
                supported: [.omnidirectional, .subcardioid]
            ),
            .subcardioid
        )
    }

    func testHardwareWithoutStereoCannotBeAskedForThePair() {
        // iPhone 11 Pro reports no `.stereo` source. The honest answer is the
        // directional pattern; the caller records the mismatch instead of
        // pretending the pair was applied.
        XCTAssertEqual(
            MicrophoneRoutePolicy.polarPattern(
                prefersStereo: true,
                supported: [.omnidirectional, .subcardioid]
            ),
            .subcardioid
        )
    }

    func testNoSupportedPatternLeavesTheSourceAlone() {
        XCTAssertNil(
            MicrophoneRoutePolicy.polarPattern(prefersStereo: true, supported: [])
        )
        XCTAssertNil(
            MicrophoneRoutePolicy.polarPattern(
                prefersStereo: false,
                supported: [.omnidirectional]
            )
        )
    }
}
