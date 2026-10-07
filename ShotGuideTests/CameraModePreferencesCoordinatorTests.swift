import Foundation
import Observation
import XCTest
@testable import ShotGuide

@MainActor
final class CameraModePreferencesCoordinatorTests: XCTestCase {
    func testRFC1231006ObservationDebouncesAndRearms() async throws {
        let state = PreferenceObservationFixture()
        let coordinator = CameraModePreferencesCoordinator(notificationCenter: NotificationCenter())
        var saved: [Int] = []
        coordinator.start(tracking: { _ = state.value }, persist: { saved.append(state.value) })
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(saved, [0])

        state.value = 1
        try await Task.sleep(for: .milliseconds(80))
        state.value = 2
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(saved, [0, 2])

        state.value = 3
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(saved, [0, 2, 3])
        coordinator.stop()
    }

    func testRFC1231006DefaultsNotificationsDebounceAndStop() async throws {
        let center = NotificationCenter()
        let coordinator = CameraModePreferencesCoordinator(notificationCenter: center)
        var saves = 0
        coordinator.start(tracking: {}, persist: { saves += 1 })
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(saves, 1)

        center.post(name: UserDefaults.didChangeNotification, object: nil)
        try await Task.sleep(for: .milliseconds(80))
        center.post(name: UserDefaults.didChangeNotification, object: nil)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(saves, 2)

        center.post(name: UserDefaults.didChangeNotification, object: nil)
        coordinator.stop()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(saves, 2)
    }

    func testRFC1231006RestartRejectsPreviousObservationCallback() async throws {
        let oldState = PreferenceObservationFixture()
        let newState = PreferenceObservationFixture()
        let coordinator = CameraModePreferencesCoordinator(notificationCenter: NotificationCenter())
        var saves: [String] = []
        coordinator.start(tracking: { _ = oldState.value }, persist: { saves.append("old") })
        oldState.value = 1 // Queue an Observation callback before replacing its owner.
        coordinator.start(tracking: { _ = newState.value }, persist: { saves.append("new") })
        oldState.value = 2
        newState.value = 1
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(saves, ["new"])

        newState.value = 2
        coordinator.stop()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(saves, ["new"])
    }

    func testRFC1231006ReleaseCancelsPendingPersistence() async throws {
        let state = PreferenceObservationFixture()
        var coordinator: CameraModePreferencesCoordinator? = CameraModePreferencesCoordinator(
            notificationCenter: NotificationCenter()
        )
        weak let weakCoordinator = coordinator
        var saves = 0
        coordinator?.start(tracking: { _ = state.value }, persist: { saves += 1 })
        state.value = 1
        coordinator = nil
        XCTAssertNil(weakCoordinator)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(saves, 0)
    }
}

@MainActor
@Observable
private final class PreferenceObservationFixture {
    var value = 0
}
