import Testing
@testable import CameraOverlayCore

@Test func overlayRectClampsToNormalizedBounds() {
    let rect = NormalizedRect(x: 0.8, y: 0.9, width: 0.8, height: 0.8)
    #expect(rect.x + rect.width == 1)
    #expect(rect.y + rect.height == 1)
}
