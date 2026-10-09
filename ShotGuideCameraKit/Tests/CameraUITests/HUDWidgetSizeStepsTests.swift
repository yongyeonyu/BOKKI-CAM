import CameraUI
import Testing

struct HUDWidgetSizeStepsTests {
    @Test func allSizesRoundTripByOneStepStartingAtZero() {
        for isMap in [false, true] {
            for step in 0...HUDWidgetSizeSteps.maximumStep(isMap: isMap) {
                let scale = HUDWidgetSizeSteps.scale(for: step, isMap: isMap)
                #expect(HUDWidgetSizeSteps.step(for: scale, isMap: isMap) == step)
                if step > 0 {
                    let previous = HUDWidgetSizeSteps.scale(for: step - 1, isMap: isMap)
                    #expect(abs(scale - previous - 0.05) < 1e-10)
                }
            }
        }
        #expect(HUDWidgetSizeSteps.scale(for: 0, isMap: false) == 0.55)
        #expect(HUDWidgetSizeSteps.step(for: 1, isMap: false) == 9)
    }

    @Test func mapStopsAtTheFullWidthWhileOtherCardsCanGrow() {
        #expect(HUDWidgetSizeSteps.scale(for: 21, isMap: false) == 1.6)
        #expect(HUDWidgetSizeSteps.scale(for: 21, isMap: true) == 1)
        for scale in [1.0, 1.01, 1.35, 1.6, 100] {
            #expect(HUDWidgetSizeSteps.displayScale(scale, isMap: true) == 1)
            #expect(HUDWidgetSizeSteps.resizedScale(scale, isMap: true) == 1)
            #expect(HUDWidgetSizeSteps.step(for: scale, isMap: true) == 9)
        }
    }

    @Test func existingContinuousValuesAreNotSnappedUntilResized() {
        #expect(HUDWidgetSizeSteps.displayScale(0.982, isMap: true) == 0.982)
        #expect(HUDWidgetSizeSteps.displayScale(1.034, isMap: false) == 1.034)
        #expect(HUDWidgetSizeSteps.resizedScale(0.982, isMap: true) == 1)
        #expect(HUDWidgetSizeSteps.resizedScale(1.034, isMap: false) == 1.05)
        #expect(HUDWidgetSizeSteps.resizedScale(0.61, isMap: false) == 0.6)
    }

    @Test func undersizeAndInvalidInputsStayVisibleAtNonnegativeSteps() {
        #expect(HUDWidgetSizeSteps.scale(for: .min, isMap: true) == 0.55)
        #expect(HUDWidgetSizeSteps.scale(for: .max, isMap: false) == 1.6)
        for scale in [-1.0, 0, 0.5] {
            #expect(HUDWidgetSizeSteps.step(for: scale, isMap: false) == 0)
        }
        for scale in [Double.nan, .infinity, -.infinity] {
            #expect(HUDWidgetSizeSteps.displayScale(scale, isMap: true) == 1)
            #expect(HUDWidgetSizeSteps.step(for: scale, isMap: true) == 9)
        }
    }
}
