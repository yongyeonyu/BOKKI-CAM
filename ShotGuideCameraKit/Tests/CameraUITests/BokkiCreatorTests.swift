import XCTest
@testable import CameraUI

final class BokkiCreatorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func asset(_ id: String, _ offset: TimeInterval, _ kind: CreatorAsset.Kind = .photo,
                       _ role: CreatorAsset.Role = .primary) -> CreatorAsset {
        CreatorAsset(localIdentifier: id, kind: kind, capturedAt: now.timeIntervalSince1970 + offset,
                     duration: kind == .video ? 3 : 0, role: role)
    }

    func testThreeDaysAndOutOfOrderCompletion() throws {
        var lib = CreatorLibrary()
        let id = try XCTUnwrap(lib.create(" 방콕 여행 ", now: now))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Bangkok"))
        let period = try XCTUnwrap(CreatorPeriod(first: now, last: now.addingTimeInterval(2*86400), calendar: cal))
        let offset = period.end.timeIntervalSince(now)
        lib.configure(.dates, project: id, period: period, now: now)
        lib.receive(asset("expired", offset))
        lib.receive(asset("late", offset-1, .video))
        lib.configure(.off, now: period.end)
        lib.receive(asset("early", 1))
        lib.receive(asset("early", 1))
        lib.receive(asset("past", -1))
        XCTAssertEqual(lib.projects[0].assets.map(\.id), ["early","late"])
        XCTAssertEqual(lib.projects[0].name, "방콕 여행")
        XCTAssertEqual(period.end.timeIntervalSince(period.start), 3*86400)
        XCTAssertNil(CreatorPeriod(first: period.end, last: now, calendar: cal))
    }

    func testAskOnceAndKeepAnswerAfterRestart() throws {
        var lib = CreatorLibrary()
        let id = try XCTUnwrap(lib.create("Bangkok"))
        lib.configure(.ask, now: now)
        lib.receive(asset("a", 2, .photo, .original))
        lib.receive(asset("b", 3, .video))
        lib.receive(asset("a", 2, .photo, .original))
        XCTAssertEqual(lib.pending.map(\.count), [1,1])
        lib.answer(id)
        lib = try JSONDecoder().decode(CreatorLibrary.self, from: JSONEncoder().encode(lib))
        lib.receive(asset("c", 2, .photo, .processed))
        XCTAssertEqual(lib.projects[0].assets.map(\.id), ["a","c"])
        lib.answer(nil)
        lib.receive(asset("d", 3, .video, .processed))
        XCTAssertTrue(lib.pending.isEmpty)
        lib.removeCapture(asset("a", 2).group, from: id)
        lib.receive(asset("a", 2))
        XCTAssertTrue(lib.projects[0].assets.isEmpty)
        XCTAssertTrue(lib.pending.isEmpty)
    }

    func testManifestIsReferencesOnlyAndEditKeepsStableID() throws {
        var lib = CreatorLibrary()
        XCTAssertNil(lib.create("   "))
        let id = try XCTUnwrap(lib.create("Trip"))
        lib.configure(.selected, project: id, now: now)
        lib.receive(asset("v", 2, .video))
        lib.rename(id, to: "Bangkok")
        let project = lib.projects[0]
        XCTAssertEqual(project.filename, id.uuidString + ".bokkicreator")
        let data = try JSONEncoder().encode(project)
        let doc = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(doc.keys), ["version","id","name","updatedAt","assets"])
        let item = try XCTUnwrap((doc["assets"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(item.keys), ["kind","role","capturedAt","duration","localIdentifier"])
        XCTAssertEqual(item["capturedAt"] as? Double, now.timeIntervalSince1970+2)
        XCTAssertEqual(doc["name"] as? String, "Bangkok")
    }

    func testAlwaysAskAndSwitchProjectWithoutMovingEarlierShots() throws {
        var lib = CreatorLibrary()
        let a = try XCTUnwrap(lib.create("A"))
        let b = try XCTUnwrap(lib.create("B"))
        lib.configure(.selected, project: a, now: now)
        lib.configure(.selected, project: b, now: now.addingTimeInterval(10))
        lib.receive(asset("b", 10))
        lib.receive(asset("a", 9))
        XCTAssertEqual(lib.projects.map { $0.assets.map(\.id) }, [["b"],["a"]])
        lib.configure(.ask, now: now.addingTimeInterval(20))
        lib.receive(asset("c", 21))
        lib.receive(asset("d", 21, .video))
        XCTAssertEqual(lib.pending.count, 2)
    }

    func testPendingReplayAndLateCompanionAfterSwitch() throws {
        var lib = CreatorLibrary()
        let first = try XCTUnwrap(lib.create("Trip"))
        lib.configure(.ask, now: now)
        XCTAssertTrue(lib.receive(asset("a", 1, .photo, .original)))
        XCTAssertFalse(lib.receive(asset("a", 1.1, .photo, .original)))
        XCTAssertEqual(lib.pending.count, 1)
        lib.answer(first)
        let second = try XCTUnwrap(lib.create("Other"))
        lib.configure(.selected, project: second, now: now.addingTimeInterval(2))
        XCTAssertTrue(lib.receive(asset("b", 1, .photo, .processed)))
        XCTAssertTrue(lib.receive(asset("c", 2, .video)))
        let data = try JSONEncoder().encode(lib)
        let state = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(state.keys), ["projects", "rules", "skipped", "pending"])
        lib = try JSONDecoder().decode(CreatorLibrary.self, from: data)
        XCTAssertFalse(lib.receive(asset("b", 2.5, .photo, .processed)))
        XCTAssertEqual(lib.projects.map { $0.assets.map(\.id) }, [["c"], ["a", "b"]])
        lib.removeCapture(asset("a", 1).group, from: first)
        XCTAssertFalse(lib.receive(asset("delayed", 1, .photo, .processed)))
        XCTAssertTrue(lib.projects[1].assets.isEmpty)
    }

    func testFiftyThousandReferencesStayOrderedAcrossReload() throws {
        var lib = CreatorLibrary()
        let id = try XCTUnwrap(lib.create("Bangkok"))
        lib.configure(.selected, project: id, now: now)
        for i in 0..<50_000 {
            // Each adjacent pair finishes in reverse order, one millisecond apart.
            let k = i ^ 1
            let item = asset("sample-\(k)/L0/001", Double(k) / 1000, k.isMultiple(of: 3) ? .video : .photo)
            XCTAssertTrue(lib.receive(item, now: now))
        }
        let manifest = try JSONEncoder().encode(lib.projects[0])
        XCTAssertLessThanOrEqual(manifest.count, 16 * 1024 * 1024)
        lib = try JSONDecoder().decode(CreatorLibrary.self, from: JSONEncoder().encode(lib))
        XCTAssertFalse(lib.receive(asset("sample-1/L0/001", 90)))
        let items = lib.projects[0].assets
        XCTAssertEqual(items.count, 50_000)
        XCTAssertTrue(items.enumerated().allSatisfy { $0.element.id == "sample-\($0.offset)/L0/001" })
    }
}
