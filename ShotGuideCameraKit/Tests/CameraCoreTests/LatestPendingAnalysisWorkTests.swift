import CameraCore
import Testing

struct LatestPendingAnalysisWorkTests {
    private final class Frame { let value: Int; init(_ value: Int) { self.value = value } }

    @Test func invalidationNeverAddsASecondWorkerAndRetainsOnlyTheNewestFrame() {
        var work = LatestPendingAnalysisWork<Frame>()
        let active = Frame(0)
        #expect(work.offer(active) === active)
        weak var superseded: Frame?
        for generation in 1...100 {
            work.discardPending()
            #expect(work.isScheduled)
            let pending = Frame(generation)
            if generation == 99 { superseded = pending }
            #expect(work.offer(pending) == nil)
        }
        #expect(superseded == nil)
        #expect(work.complete()?.value == 100)
        #expect(work.isScheduled)
        #expect(work.complete() == nil)
        #expect(!work.isScheduled)
    }

    @Test func suspensionDropsPendingWithoutReleasingAnActiveWorker() {
        var work = LatestPendingAnalysisWork<Int>()
        #expect(work.offer(1) == 1)
        #expect(work.offer(2) == nil)
        work.discardPending()
        #expect(work.isScheduled)
        #expect(work.complete() == nil)
        #expect(!work.isScheduled)
        #expect(work.offer(3) == 3)
    }
}
