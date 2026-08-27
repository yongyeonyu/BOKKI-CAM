import Testing
@testable import CreatorCameraMode
@Test func creatorPromptClampsScrollRate() {
    #expect(CreatorPrompt(text: "test", scrollRate: 100).scrollRate == 5)
}
