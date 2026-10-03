import CameraOverlayKit
import Foundation
import XCTest

final class TeleprompterPerformanceTests: XCTestCase {
    func testPRMBEN1002ReadingPlanBenchmark() throws {
        let paragraph = "지금 읽을 문장을 화면 가운데 표시합니다. 긴 대본도 순서대로 정확하게 읽고, 잠시 멈춘 뒤 이어서 읽습니다.\n"
        for repetitions in [20, 2000] {
            let script = String(repeating: paragraph, count: repetitions)
            var initial: [Double] = []
            var reflow: [Double] = []
            var count = 0
            for iteration in 0..<8 {
                let start = ProcessInfo.processInfo.systemUptime
                let document = TeleprompterDocument(script: script)
                let first = TeleprompterReadingPlan(document: document, charactersPerLine: 12,
                    visibleLines: 1, secondsPerCharacter: TeleprompterCadence.defaultSecondsPerCharacter)
                let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
                if iteration > 0 { initial.append(elapsed) }
                XCTAssertFalse(first.passages.isEmpty)
                let reflowStart = ProcessInfo.processInfo.systemUptime
                let second = TeleprompterReadingPlan(document: document, charactersPerLine: 28,
                    visibleLines: 1, secondsPerCharacter: TeleprompterCadence.defaultSecondsPerCharacter)
                let reflowElapsed = (ProcessInfo.processInfo.systemUptime - reflowStart) * 1000
                if iteration > 0 { reflow.append(reflowElapsed) }
                count = second.passages.count
            }
            let data = try JSONSerialization.data(withJSONObject: [
                "bytes": script.utf8.count, "characters": script.count,
                "initial_ms": initial, "reflow_ms": reflow, "passages": count,
                "thermal_state": ProcessInfo.processInfo.thermalState.rawValue
            ], options: [.sortedKeys])
            print("PRMKAR1003 " + String(decoding: data, as: UTF8.self))
        }
    }
}
