import Foundation
import CameraContracts
import XCTest
@testable import MultiCameraModes

final class DualAspectAudioRoutingPlanTests: XCTestCase {
    func testPrefersDirectionalRoutesAndPreservesUnusedRoutes() throws {
        let routes = [
            DualAspectAudioRouteSnapshot(id: "ambient", label: "Ambient"),
            DualAspectAudioRouteSnapshot(id: "rear-mic", label: "Rear", position: .back),
            DualAspectAudioRouteSnapshot(id: "front-mic", label: "Front", position: .front),
            DualAspectAudioRouteSnapshot(id: "front-mic", label: "Duplicate", position: .front)
        ]

        let plan = DualAspectAudioRoutingPlan(routes: routes)

        XCTAssertEqual(plan.mode, .independent)
        XCTAssertEqual(plan.verticalRouteID, "front-mic")
        XCTAssertEqual(plan.horizontalRouteID, "rear-mic")
        XCTAssertEqual(plan.unusedRouteIDs, ["ambient"])
        XCTAssertNil(plan.fallbackReason)
        XCTAssertEqual(plan.availableRoutes.map(\.id), ["ambient", "front-mic", "rear-mic"])

        let encoded = try JSONEncoder().encode(plan)
        let payload = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        XCTAssertEqual(
            Set(payload.keys),
            Set([
                "availableRoutes",
                "verticalRouteID",
                "horizontalRouteID",
                "unusedRouteIDs",
                "mode"
            ])
        )
        XCTAssertEqual(payload["mode"] as? String, "independent")

        let decoded = try JSONDecoder().decode(
            DualAspectAudioRoutingPlan.self,
            from: encoded
        )
        XCTAssertEqual(decoded, plan)
    }

    func testUsesDeterministicFallbackWhenOneDirectionalRouteIsMissing() {
        let plan = DualAspectAudioRoutingPlan(routes: [
            DualAspectAudioRouteSnapshot(id: "aux", label: "Aux"),
            DualAspectAudioRouteSnapshot(id: "front-mic", label: "Front", position: .front)
        ])

        XCTAssertEqual(plan.mode, .independent)
        XCTAssertEqual(plan.verticalRouteID, "front-mic")
        XCTAssertEqual(plan.horizontalRouteID, "aux")
        XCTAssertEqual(plan.fallbackReason, .missingDirectionalRoute)
        XCTAssertTrue(plan.unusedRouteIDs.isEmpty)
    }

    func testReadbackPreservesSharedAndUnavailableReasons() throws {
        let shared = DualAspectAudioRoutingPlan(routes: [
            DualAspectAudioRouteSnapshot(id: "device-mic", label: "Device")
        ])
        XCTAssertEqual(shared.mode, .sharedFallback)
        XCTAssertTrue(shared.usesSharedRoute)
        XCTAssertEqual(shared.verticalRouteID, "device-mic")
        XCTAssertEqual(shared.horizontalRouteID, "device-mic")
        XCTAssertEqual(shared.fallbackReason, .onlyOneAvailableRoute)

        let unavailable = DualAspectAudioRoutingPlan(routes: [])
        XCTAssertEqual(unavailable.mode, .unavailable)
        XCTAssertNil(unavailable.verticalRouteID)
        XCTAssertNil(unavailable.horizontalRouteID)
        XCTAssertEqual(unavailable.fallbackReason, .noAvailableRoutes)

        let decoded = try JSONDecoder().decode(
            DualAspectAudioRoutingPlan.self,
            from: JSONEncoder().encode(shared)
        )
        XCTAssertEqual(decoded.mode, .sharedFallback)
        XCTAssertEqual(decoded.fallbackReason, .onlyOneAvailableRoute)
        XCTAssertEqual(decoded.availableRoutes.map(\.id), ["device-mic"])

        let payload = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(shared)) as? [String: Any]
        )
        XCTAssertEqual(payload["fallbackReason"] as? String, "onlyOneAvailableRoute")
    }
}
