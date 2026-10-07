import XCTest
@testable import CameraHardwareKit

final class CameraMacroFocusPolicyTests: XCTestCase {
    func testEnabledMacroKeepsDistantSubjectsWithinAutofocusRange() {
        XCTAssertEqual(CameraMacroFocusPolicy.scanRange(enabled: true, isPhysicalUltraWide: true), .unrestricted)
        XCTAssertEqual(CameraMacroFocusPolicy.scanRange(enabled: true, isPhysicalUltraWide: false), .unrestricted)
    }

    func testDisablingMacroRestrictsOnlyPhysicalUltraWideCloseFocus() {
        XCTAssertEqual(CameraMacroFocusPolicy.scanRange(enabled: false, isPhysicalUltraWide: true), .far)
        XCTAssertEqual(CameraMacroFocusPolicy.scanRange(enabled: false, isPhysicalUltraWide: false), .unrestricted)
    }

    func testDisablingMacroOrPrioritizingPhysicalLensPreventsFallback() {
        XCTAssertTrue(CameraMacroFocusPolicy.allowsFallback(enabled: true, prioritizesPhysicalLens: false))
        XCTAssertFalse(CameraMacroFocusPolicy.allowsFallback(enabled: false, prioritizesPhysicalLens: false))
        XCTAssertFalse(CameraMacroFocusPolicy.allowsFallback(enabled: true, prioritizesPhysicalLens: true))
        XCTAssertFalse(CameraMacroFocusPolicy.allowsFallback(enabled: false, prioritizesPhysicalLens: true))
    }
}
