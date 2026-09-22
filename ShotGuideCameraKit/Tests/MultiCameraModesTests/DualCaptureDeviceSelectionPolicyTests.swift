import XCTest
@testable import MultiCameraModes

final class DualCaptureDeviceSelectionPolicyTests: XCTestCase {
    func testSelectorAdmitsIPadCenterStageUltraWideCamera() {
        let frontUltraWide = DualCaptureDeviceDescriptor(
            id: "ipad-front-ultrawide",
            position: .front,
            deviceType: .ultraWide,
            isVirtual: false
        )
        let backWide = DualCaptureDeviceDescriptor(
            id: "ipad-back-wide",
            position: .back,
            deviceType: .wide,
            isVirtual: false
        )

        XCTAssertEqual(
            DualCaptureDevicePairSelector.select(from: [[frontUltraWide, backWide]]),
            DualCaptureDevicePairSelection(
                frontID: frontUltraWide.id,
                backID: backWide.id
            )
        )
    }

    func testSelectorRejectsCamerasOutsideSameSupportedSet() {
        let front = DualCaptureDeviceDescriptor(
            id: "front",
            position: .front,
            deviceType: .wide,
            isVirtual: false
        )
        let back = DualCaptureDeviceDescriptor(
            id: "back",
            position: .back,
            deviceType: .wide,
            isVirtual: false
        )

        XCTAssertNil(DualCaptureDevicePairSelector.select(from: [[front], [back]]))
    }

    func testSelectorUsesRequestedCompatibleBackCamera() {
        let front = DualCaptureDeviceDescriptor(
            id: "front",
            position: .front,
            deviceType: .wide,
            isVirtual: false
        )
        let backWide = DualCaptureDeviceDescriptor(
            id: "back-wide",
            position: .back,
            deviceType: .wide,
            isVirtual: false
        )
        let backTelephoto = DualCaptureDeviceDescriptor(
            id: "back-telephoto",
            position: .back,
            deviceType: .telephoto,
            isVirtual: false
        )

        XCTAssertEqual(
            DualCaptureDevicePairSelector.select(
                from: [[front, backWide], [front, backTelephoto]],
                preferredBackID: backTelephoto.id
            ),
            DualCaptureDevicePairSelection(frontID: front.id, backID: backTelephoto.id)
        )
        XCTAssertNil(
            DualCaptureDevicePairSelector.select(
                from: [[front, backWide], [front, backTelephoto]],
                preferredBackID: "unsupported"
            )
        )
    }

    func testSelectorPreservesExplicitAvailablePairForAppSupportValidation() {
        let front = DualCaptureDeviceDescriptor(
            id: "front",
            position: .front,
            deviceType: .wide,
            isVirtual: false
        )
        let requestedBack = DualCaptureDeviceDescriptor(
            id: "requested-back",
            position: .back,
            deviceType: .telephoto,
            isVirtual: false
        )
        let supportedBack = DualCaptureDeviceDescriptor(
            id: "supported-back",
            position: .back,
            deviceType: .wide,
            isVirtual: false
        )

        XCTAssertEqual(
            DualCaptureDevicePairSelector.select(
                availableDevices: [front, requestedBack, supportedBack],
                supportedSets: [[front, supportedBack]],
                preferredFrontID: front.id,
                preferredBackID: requestedBack.id
            ),
            DualCaptureDevicePairSelection(frontID: front.id, backID: requestedBack.id)
        )
    }

    func testSelectorUsesFirstSupportedSetForPreferredFront() {
        let preferredFront = DualCaptureDeviceDescriptor(
            id: "preferred-front",
            position: .front,
            deviceType: .wide,
            isVirtual: false
        )
        let firstBack = DualCaptureDeviceDescriptor(
            id: "first-back",
            position: .back,
            deviceType: .telephoto,
            isVirtual: false
        )
        let secondBack = DualCaptureDeviceDescriptor(
            id: "second-back",
            position: .back,
            deviceType: .wide,
            isVirtual: false
        )

        XCTAssertEqual(
            DualCaptureDevicePairSelector.select(
                availableDevices: [preferredFront, firstBack, secondBack],
                supportedSets: [[preferredFront, firstBack], [preferredFront, secondBack]],
                preferredFrontID: preferredFront.id
            ),
            DualCaptureDevicePairSelection(frontID: preferredFront.id, backID: firstBack.id)
        )
        XCTAssertEqual(
            DualCaptureDevicePairSelector.select(
                availableDevices: [preferredFront, firstBack, secondBack],
                supportedSets: [[preferredFront, firstBack], [preferredFront, secondBack]],
                preferredFrontID: preferredFront.id,
                preferredBackID: secondBack.id
            ),
            DualCaptureDevicePairSelection(frontID: preferredFront.id, backID: secondBack.id)
        )
    }

    func testSelectorUsesFirstSupportedSetForPreferredBack() {
        let firstFront = DualCaptureDeviceDescriptor(
            id: "first-front",
            position: .front,
            deviceType: .trueDepth,
            isVirtual: false
        )
        let secondFront = DualCaptureDeviceDescriptor(
            id: "second-front",
            position: .front,
            deviceType: .wide,
            isVirtual: false
        )
        let preferredBack = DualCaptureDeviceDescriptor(
            id: "preferred-back",
            position: .back,
            deviceType: .wide,
            isVirtual: false
        )

        XCTAssertEqual(
            DualCaptureDevicePairSelector.select(
                availableDevices: [firstFront, secondFront, preferredBack],
                supportedSets: [[firstFront, preferredBack], [secondFront, preferredBack]],
                preferredBackID: preferredBack.id
            ),
            DualCaptureDevicePairSelection(frontID: firstFront.id, backID: preferredBack.id)
        )
        XCTAssertEqual(
            DualCaptureDevicePairSelector.select(
                availableDevices: [firstFront, secondFront, preferredBack],
                supportedSets: [[firstFront, preferredBack], [secondFront, preferredBack]],
                preferredFrontID: secondFront.id,
                preferredBackID: preferredBack.id
            ),
            DualCaptureDevicePairSelection(frontID: secondFront.id, backID: preferredBack.id)
        )
    }

    func testSelectorFallsBackToDefaultRankingAndPreferredBack() {
        let frontTrueDepth = DualCaptureDeviceDescriptor(
            id: "front-true-depth",
            position: .front,
            deviceType: .trueDepth,
            isVirtual: false
        )
        let frontWide = DualCaptureDeviceDescriptor(
            id: "front-wide",
            position: .front,
            deviceType: .wide,
            isVirtual: false
        )
        let backTelephoto = DualCaptureDeviceDescriptor(
            id: "back-telephoto",
            position: .back,
            deviceType: .telephoto,
            isVirtual: false
        )
        let backWide = DualCaptureDeviceDescriptor(
            id: "back-wide",
            position: .back,
            deviceType: .wide,
            isVirtual: false
        )
        let supportedSets = [[frontTrueDepth, backTelephoto], [frontWide, backWide]]
        let available = [frontTrueDepth, frontWide, backTelephoto, backWide]

        XCTAssertEqual(
            DualCaptureDevicePairSelector.select(
                availableDevices: available,
                supportedSets: supportedSets
            ),
            DualCaptureDevicePairSelection(frontID: frontWide.id, backID: backWide.id)
        )
        XCTAssertEqual(
            DualCaptureDevicePairSelector.select(
                availableDevices: available,
                supportedSets: supportedSets,
                preferredFrontID: "not-supported",
                preferredBackID: backTelephoto.id
            ),
            DualCaptureDevicePairSelection(frontID: frontTrueDepth.id, backID: backTelephoto.id)
        )
    }
}
