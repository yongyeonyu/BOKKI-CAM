import Foundation
import Testing
@testable import CameraContracts

@Test func cameraModeContractsRoundTrip() throws {
    let value = CameraMode.dualCapture
    let data = try JSONEncoder().encode(value)
    #expect(try JSONDecoder().decode(CameraMode.self, from: data) == value)
}
