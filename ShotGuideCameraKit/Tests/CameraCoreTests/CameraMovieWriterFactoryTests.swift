@preconcurrency import AVFoundation
import CameraCore
import CoreMedia
import Foundation
import XCTest

final class CameraMovieWriterFactoryTests: XCTestCase {
    func testMakeWriterAndValidatedInputSucceedsForValidH264() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("W4WriterTest-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("out.mov")
        let writer = try CameraMovieWriterFactory.makeWriter(
            outputURL: url,
            fileType: .mov,
            fragmentInterval: CMTime(seconds: 5, preferredTimescale: 600)
        )
        XCTAssertEqual(writer.movieFragmentInterval.seconds, 5, accuracy: 0.01)

        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 320,
            AVVideoHeightKey: 240
        ]
        let input = try CameraMovieWriterFactory.addValidatedInput(
            to: writer,
            mediaType: .video,
            outputSettings: settings,
            expectsMediaDataInRealTime: true
        )
        XCTAssertTrue(writer.inputs.contains { $0 === input })
        try CameraMovieWriterFactory.startWriting(writer, atSourceTime: .zero)
        XCTAssertEqual(writer.status, .writing)
        writer.cancelWriting()
    }

    func testAddValidatedInputRejectsInvalidSettingsWithoutCrashing() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("W4WriterInvalid-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("bad.mov")
        let writer = try CameraMovieWriterFactory.makeWriter(outputURL: url, fileType: .mov)
        // Missing width/height for video codec triggers canApply == false or NSException.
        let invalidSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.proRes422,
            AVVideoWidthKey: 320,
            AVVideoHeightKey: 240,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 1_000_000]
        ]
        XCTAssertThrowsError(try CameraMovieWriterFactory.addValidatedInput(
            to: writer,
            mediaType: .video,
            outputSettings: invalidSettings
        )) { error in
            guard case CameraMovieWriterError.unsupportedSettings = error else {
                return XCTFail("Expected unsupportedSettings, got \(error)")
            }
        }
    }
}
