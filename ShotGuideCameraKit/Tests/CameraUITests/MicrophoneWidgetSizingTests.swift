import CameraUI
import CoreGraphics
import Testing

struct MicrophoneWidgetSizingTests {
    @Test func paneCardsStayBoundedWhenPiPIsNarrowOrControlsConsumeThePane() {
        for pane in [CGRect(x: 11, y: 21, width: 64, height: 70),
                     CGRect(x: 100, y: 200, width: 300, height: 20),
                     CGRect(x: 5, y: 6, width: 1, height: 1),
                     CGRect(x: 0, y: 0, width: 390, height: 600)] {
            for clearance in [0.0, 6, 270, 1000, .nan] {
                let card = MicrophoneWidgetSizing.paneFrame(in: pane, bottomClearance: clearance)
                #expect(card.width > 0 && card.height > 0)
                #expect(pane.contains(card))
            }
        }
        #expect(MicrophoneWidgetSizing.paneFrame(in: .zero, bottomClearance: 0) == .zero)
    }
    @Test func everyStepUsesDashboardScaleWithoutStretchingTheCard() {
        for landscape in [false, true] {
            let base = MicrophoneWidgetSizing.baseSize(in: CGSize(width: 390, height: 844), isLandscape: landscape)
            for step in 0...HUDWidgetSizeSteps.maximumStep(isMap: false) {
                let scale = HUDWidgetSizeSteps.scale(for: step, isMap: false)
                let width = base.width * scale, height = base.height * scale
                #expect(abs(width / height - base.width / base.height) < 1e-10)
                #expect(HUDWidgetSizeSteps.step(for: scale, isMap: false) == step)
            }
        }
    }

    @Test func legacyScaleKeyIsUnchangedForExistingRoutes() {
        #expect(MicrophoneWidgetSizing.scaleKey(for: "enhanced.front") ==
            "camera.waveform.route.65-6e-68-61-6e-63-65-64-2e-66-72-6f-6e-74.vertical.v1.scale")
        #expect(MicrophoneWidgetSizing.scaleKey(for: "airpods") ==
            "camera.waveform.route.61-69-72-70-6f-64-73.vertical.v1.scale")
    }

    @Test func resizedCardsStayInsideSmallAndRotatedCanvases() {
        for canvas in [CGSize(width: 390, height: 844), CGSize(width: 844, height: 390),
                       CGSize(width: 32, height: 64), CGSize(width: 100, height: 70)] {
            for landscape in [false, true] {
                let base = MicrophoneWidgetSizing.baseSize(in: canvas, isLandscape: landscape)
                for step in [0, 9, 21] {
                    let scale = HUDWidgetSizeSteps.scale(for: step, isMap: false)
                    let size = CGSize(width: base.width * scale, height: base.height * scale)
                    for point in [CGPoint(x: -100, y: -100), CGPoint(x: 10_000, y: 10_000),
                                  CGPoint(x: CGFloat.nan, y: CGFloat.infinity)] {
                        let center = MicrophoneWidgetSizing.center(point, size: size, in: canvas, minimumTop: 300)
                        #expect(center.x.isFinite && center.y.isFinite)
                        #expect(center.x - size.width / 2 >= -1e-9)
                        #expect(center.y - size.height / 2 >= -1e-9)
                        #expect(center.x + size.width / 2 <= canvas.width + 1e-9)
                        #expect(center.y + size.height / 2 <= canvas.height + 1e-9)
                    }
                }
            }
        }
    }

    @Test func mixedSizesDoNotOverlapInDockedStackOrCoverPortraitControls() {
        let scales = [1.6, 0.55, 1.1, 1, 1.6]
        let canvas = CGSize(width: 390, height: 812)
        let top: CGFloat = 52
        let base = MicrophoneWidgetSizing.baseSize(in: canvas, isLandscape: false,
            slotCount: scales.count, dockTop: top)
        let slotHeight = base.height * (scales.max() ?? 1)
        var previousBottom: CGFloat = top
        for (index, scale) in scales.enumerated() {
            let currentTop = MicrophoneWidgetSizing.dockedTop(index: index, slotHeight: slotHeight, safeTop: 0)
            #expect(currentTop >= previousBottom)
            previousBottom = currentTop + base.height * scale
            #expect(previousBottom <= canvas.height - CameraUIControlMetrics.bottomControlsHeight)
        }
    }

    @Test func portraitBaseAspectSurvivesFittingCrowdedStacks() {
        for count in [1, 3, 5] {
            let base = MicrophoneWidgetSizing.baseSize(in: CGSize(width: 390, height: 812),
                isLandscape: false, slotCount: count, dockTop: 52)
            let reference = MicrophoneWidgetSizing.referenceSize(in: CGSize(width: 390, height: 812), isLandscape: false)
            #expect(abs(base.width / base.height - 42.0 / 96.0) < 1e-10)
            #expect(reference == CGSize(width: 42, height: 96))
            #expect(abs(base.width / reference.width - base.height / reference.height) < 1e-10)
            #expect(base.height <= reference.height)
        }
    }
}
