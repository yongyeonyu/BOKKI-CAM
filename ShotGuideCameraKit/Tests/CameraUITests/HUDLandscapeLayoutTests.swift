import CameraUI
import CoreGraphics
import Testing

struct HUDLandscapeLayoutTests {
    @Test func bothLandscapeDirectionsSwapCanvasAndPortraitDoesNot() {
        let size = CGSize(width: 440, height: 782)
        for angle in [-90.0, 90, 270, -270] {
            #expect(HUDLandscapeLayout.canvasSize(in: size, rotationDegrees: angle) == CGSize(width: 782, height: 440))
        }
        for angle in [0.0, 180, Double.nan, .infinity] {
            #expect(HUDLandscapeLayout.canvasSize(in: size, rotationDegrees: angle) == size)
        }
    }

    @Test func mapRemainsPortraitAndInsideRightRegionAtEveryStep() {
        for size in [CGSize(width: 782, height: 440), CGSize(width: 735, height: 375), CGSize(width: 3840, height: 2160)] {
            for step in 0...9 {
                for x in [0.0, 0.5, 1] {
                    for y in [0.0, 0.5, 1] {
                        let frame = HUDLandscapeLayout.mapFrame(in: size, normalizedX: x, normalizedY: y,
                            scale: HUDWidgetSizeSteps.scale(for: step, isMap: true))
                        #expect(HUDLandscapeLayout.mapRegion(in: size).insetBy(dx: -1e-6, dy: -1e-6).contains(frame))
                        #expect(frame.height > frame.width)
                        #expect(!HUDLandscapeLayout.sidebar(in: size).intersects(frame))
                    }
                }
            }
        }
    }

    @Test func oversizedLegacyMapIsCappedWithoutLosingRightDock() {
        let size = CGSize(width: 782, height: 440)
        let frame = HUDLandscapeLayout.mapFrame(in: size, normalizedX: 0.19, normalizedY: 1, scale: 1.6)
        #expect(frame == HUDLandscapeLayout.mapRegion(in: size))
    }

    @Test func bothLandscapeReadbacksRecoverAnUprightRightMap() {
        let display = CGSize(width: 440, height: 782)
        let upright = CGRect(x: 586.5, y: 0, width: 195.5, height: 440)
        let leftDisplay = CGRect(x: 0, y: 586.5, width: 440, height: 195.5)
        let rightDisplay = CGRect(x: 0, y: 0, width: 440, height: 195.5)
        #expect(HUDLandscapeLayout.uprightRect(leftDisplay, displaySize: display, rotationDegrees: 90) == upright)
        #expect(HUDLandscapeLayout.uprightRect(rightDisplay, displaySize: display, rotationDegrees: -90) == upright)
    }

    // HUDMAPDOCK1101
    @Test func bottomDockSitsBelowAndRightOfTheSidebarInsideTheCanvas() {
        let size = CGSize(width: 782, height: 440)
        let region = HUDLandscapeLayout.mapRegion(in: size, dock: .bottom)
        #expect(region.maxY == size.height)
        #expect(region.maxX == size.width)
        #expect(region.minX > HUDLandscapeLayout.sidebar(in: size).maxX)
        let frame = HUDLandscapeLayout.mapFrame(in: size, normalizedX: 0.5, normalizedY: 0.5, scale: 1, dock: .bottom)
        #expect(region.insetBy(dx: -0.5, dy: -0.5).contains(frame))
    }

    @Test func dropPointChoosesTheDock() {
        let size = CGSize(width: 782, height: 440)
        #expect(HUDLandscapeLayout.dock(forDropAt: CGPoint(x: 760, y: 100), in: size) == .right)
        #expect(HUDLandscapeLayout.dock(forDropAt: CGPoint(x: 400, y: 420), in: size) == .bottom)
        #expect(HUDLandscapeLayout.dock(forDropAt: CGPoint(x: 400, y: 100), in: size) == nil)
    }
}
