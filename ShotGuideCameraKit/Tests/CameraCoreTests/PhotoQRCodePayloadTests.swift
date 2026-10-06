import CameraCore
import XCTest

final class PhotoQRCodePayloadTests: XCTestCase {
    func testWebLinksPreservePathsQueriesAndFragments() throws {
        let item = PhotoQRCodePayload(text: "  HTTPS://EXAMPLE.COM/pay?q=one%20two#details\n")
        XCTAssertEqual(try XCTUnwrap(item.url).absoluteString, "https://example.com/pay?q=one%20two#details")
        XCTAssertEqual(PhotoQRCodePayload(text: "www.example.com/path").url?.absoluteString,
                       "https://www.example.com/path")
        XCTAssertNotNil(PhotoQRCodePayload(text: "https://예시.한국/안내").url)
        XCTAssertNotNil(PhotoQRCodePayload(text: "http://192.168.1.2:8080/path").url)
    }

    func testNonWebContentsRemainReadableWithoutOpeningAnApp() {
        for text in ["hello", "WIFI:T:WPA;S:test;P:secret;;", "javascript:alert(1)",
                     "file:///private/a", "data:text/html,hello", "tel:+821012345678",
                     "shotguide://capture", "//example.com", "https:///", "https://user:pass@example.com",
                     "https://example.com/a\nb", "https://example.com:65536", "https://example.com:0"] {
            let item = PhotoQRCodePayload(text: text)
            XCTAssertNil(item.url, text)
            XCTAssertFalse(item.text.isEmpty)
        }
    }

    func testDuplicateWebLinksAndTextAreCollapsedInReadingOrder() {
        let items = PhotoQRCodePayload.unique([
            "HTTPS://EXAMPLE.COM/", "https://example.com/", " first ", "first", "\n", "https://example.org/"
        ])
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items[0].url?.host, "example.com")
        XCTAssertEqual(items[1].text, "first")
        XCTAssertEqual(items[2].url?.host, "example.org")
    }
}
