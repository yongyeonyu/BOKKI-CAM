import Foundation
import Testing
@testable import CameraContracts

/// REVIEW1130: `CaptureClock(seconds:)` must not trap on non-finite or out-of-range input.
@Test func captureClockConvertsFiniteSecondsAsBefore() {
    #expect(CaptureClock(seconds: 1.5).nanoseconds == 1_500_000_000)
    #expect(CaptureClock(seconds: 0).nanoseconds == 0)
    #expect(CaptureClock(seconds: -2.25).nanoseconds == -2_250_000_000)
    #expect(CaptureClock(seconds: 0.000_000_000_6).nanoseconds == 1)
}

@Test func captureClockClampsNonFiniteSeconds() {
    #expect(CaptureClock(seconds: .nan).nanoseconds == 0)
    #expect(CaptureClock(seconds: .infinity).nanoseconds == .max)
    #expect(CaptureClock(seconds: -.infinity).nanoseconds == .min)
    #expect(CaptureClock(seconds: 1e12).nanoseconds == .max)
    #expect(CaptureClock(seconds: -1e12).nanoseconds == .min)
}

@Test func captureClockOffsetSaturates() {
    #expect(CaptureClock(nanoseconds: 100).offset(to: CaptureClock(nanoseconds: 250)) == 150)
    #expect(CaptureClock(nanoseconds: .min).offset(to: CaptureClock(nanoseconds: .max)) == .max)
    #expect(CaptureClock(nanoseconds: .max).offset(to: CaptureClock(nanoseconds: .min)) == .min)
}
