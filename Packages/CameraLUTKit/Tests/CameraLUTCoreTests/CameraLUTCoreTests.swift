import Testing
@testable import CameraLUTCore

@Test func identityLUTHasExpectedSample() throws {
    let lut = LUTCatalog.identity3D()
    #expect(lut.sample(red: 0, green: 0, blue: 0) == (try LUTRGB(red: 0, green: 0, blue: 0)))
}
