import Testing
@testable import CameraPreviewCore

@Test func previewFitNeverCropsSource() {
    let scale = PreviewAspectTransform.scale(
        sourceWidth: 1920,
        sourceHeight: 1080,
        viewportWidth: 390,
        viewportHeight: 844,
        mode: .aspectFit
    )
    #expect(scale == 390.0 / 1920.0)
}

@Test func pipFrameClampsInsidePreview() {
    let frame = PreviewNormalizedRect(x: 0.9, y: 0.9, width: 0.4, height: 0.4)
    #expect(frame.x + frame.width == 1)
    #expect(frame.y + frame.height == 1)
}
