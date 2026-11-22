import CameraContracts
import XCTest

/// RAWRECIPE1122: the recipe both apps exchange and the rules that keep a DNG and its result apart.
final class RawDevelopRecipeTests: XCTestCase {
    private let recipe = RawDevelopRecipe(
        author: .cam, captureKey: "20261122101530.482", engine: "bokkiMetalZero", exposureEV: 0.9, highlightRolloff: 0.5,
        grain: 0.2, stackMode: "hdrBracket3", stackedFrameCount: 3, lutIdentifier: "seoul", lutIntensity: 0.8)

    func testARecipeSurvivesTheCommentAndTheSideFile() throws {
        let comment = try XCTUnwrap(RawDevelopHandover.comment(for: recipe))
        XCTAssertTrue(comment.hasPrefix("bokki-recipe:{"))
        XCTAssertLessThan(comment.utf8.count, 400)
        XCTAssertEqual(RawDevelopHandover.recipe(fromComment: comment), recipe)
        XCTAssertEqual(RawDevelopHandover.decoded(try XCTUnwrap(RawDevelopHandover.encoded(recipe))), recipe)
    }

    func testAnotherCamerasCommentIsNotARecipe() {
        XCTAssertNil(RawDevelopHandover.recipe(fromComment: nil))
        XCTAssertNil(RawDevelopHandover.recipe(fromComment: "ASCII taken on holiday"))
        XCTAssertNil(RawDevelopHandover.recipe(fromComment: "bokki-recipe:{not json"))
        XCTAssertNil(RawDevelopHandover.recipe(fromComment: "bokki-recipe:{\"ev\":1}"), "an engine is required")
        XCTAssertNil(RawDevelopHandover.decoded(Data(repeating: 0x20, count: 20_000)))
    }

    func testANewerOrSparserRecipeStillOpensWithDefaults() throws {
        let text = "bokki-recipe:{\"v\":7,\"engine\":\"appleCIRAW\",\"somethingNew\":[1,2],\"ev\":99,\"rolloff\":\"x\"}"
        let read = try XCTUnwrap(RawDevelopHandover.recipe(fromComment: text))
        XCTAssertEqual(read.version, 7)
        XCTAssertEqual(read.engine, "appleCIRAW")
        XCTAssertEqual(read.exposureEV, 8)
        XCTAssertEqual(read.highlightRolloff, 0.5)
        XCTAssertEqual(read.stackMode, "off")
        XCTAssertEqual(read.stackedFrameCount, 1)
        XCTAssertNil(read.lutIdentifier)
    }

    func testValuesOutsideTheirRangeAreHeld() {
        let wild = RawDevelopRecipe(
            author: .filter, engine: "bokkiMetalZero", exposureEV: .nan, highlightRolloff: 4, grain: -1, stackMode: "",
            stackedFrameCount: 0, lutIdentifier: "", lutIntensity: .infinity)
        XCTAssertEqual(wild.exposureEV, 0)
        XCTAssertEqual(wild.highlightRolloff, 1)
        XCTAssertEqual(wild.grain, 0)
        XCTAssertEqual(wild.stackMode, "off")
        XCTAssertEqual(wild.stackedFrameCount, 1)
        XCTAssertNil(wild.lutIdentifier)
        XCTAssertEqual(wild.lutIntensity, 1)
    }

    func testTheOriginalAndTheResultAreToldApartBeforeAnyDownload() {
        XCTAssertEqual(RawDevelopHandover.kind(uniformTypeIdentifier: "com.adobe.raw-image", filename: "IMG_0412.DNG"), .original)
        XCTAssertEqual(RawDevelopHandover.kind(uniformTypeIdentifier: nil, filename: "IMG_0412.dng"), .original)
        XCTAssertEqual(RawDevelopHandover.kind(uniformTypeIdentifier: "public.heic", filename: "IMG_0412.HEIC"), .result)
        XCTAssertEqual(RawDevelopHandover.kind(uniformTypeIdentifier: "public.jpeg", filename: "BOKKI-IMG_0412.jpg"), .result)
        XCTAssertEqual(RawDevelopHandover.kind(uniformTypeIdentifier: "public.json", filename: "IMG_0412.bokki.json"), .recipe)
        XCTAssertEqual(RawDevelopHandover.kind(uniformTypeIdentifier: "com.apple.quicktime-movie", filename: "IMG_0412.MOV"), .other)
        XCTAssertEqual(RawDevelopHandover.sidecarFilename(forOriginal: "IMG_0412.DNG"), "IMG_0412.bokki.json")
    }

    func testAResultFindsItsOwnOriginalAndNoOther() {
        XCTAssertEqual(RawDevelopHandover.captureKey(dateTimeOriginal: "2026:11:22 10:15:30", subsecond: "482"), "20261122101530.482")
        XCTAssertEqual(RawDevelopHandover.captureKey(dateTimeOriginal: "2026:11:22 10:15:30", subsecond: nil), "20261122101530")
        XCTAssertEqual(RawDevelopHandover.captureKey(dateTimeOriginal: nil, subsecond: "482"), "")
        XCTAssertEqual(RawDevelopHandover.captureKey(dateTimeOriginal: "yesterday", subsecond: "1"), "")
        let originals = [(id: "a", captureKey: "20261122101530.482"), (id: "b", captureKey: "20261122101531.007"), (id: "c", captureKey: "")]
        XCTAssertEqual(RawDevelopHandover.original(for: recipe, among: originals), "a")
        // Two files with one key (a duplicate import): no guess.
        XCTAssertNil(RawDevelopHandover.original(for: recipe, among: originals + [(id: "d", captureKey: "20261122101530.482")]))
        let unkeyed = RawDevelopRecipe(author: .cam, engine: "appleCIRAW")
        XCTAssertNil(RawDevelopHandover.original(for: unkeyed, among: originals))
    }
}
