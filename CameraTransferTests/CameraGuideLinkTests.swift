import XCTest
@testable import CameraTransfer

// Camera Guides: which source addresses become a tappable link (opened in Safari, never fetched by the
// app) and which stay plain text.

final class CameraGuideLinkTests: XCTestCase {
    func testOpensOnlyHTTPSWithAHostAndNoUserInfo() {
        let open = [
            "https://example.org/manual",
            "https://example.org",
            "HTTPS://example.org/a",
            "https://www.example.org/watch?v=abc123",
            "https://example.org:8443/page"
        ]
        for text in open {
            XCTAssertNotNil(CameraGuideLink.openableURL(text), text)
        }
        let refused: [String?] = [
            nil,
            "",
            "http://example.org/page",
            "ftp://example.org/file",
            "javascript:alert(1)",
            "mailto:someone@example.org",
            "file:///etc/hosts",
            "tel:123",
            "https://",
            "https:///path-only",
            "https:example.org",
            "https://user@example.org/",
            "https://user:secret@example.org/",
            "https://@example.org/",
            " https://example.org/",
            "https://example.org/a b",
            "https://example.org/\n",
            "example.org/page",
            "//example.org/page"
        ]
        for text in refused {
            XCTAssertNil(CameraGuideLink.openableURL(text), String(describing: text))
        }
    }

    func testReturnsTheSameAddress() {
        let text = "https://www.example.org/watch?v=abc123"
        XCTAssertEqual(CameraGuideLink.openableURL(text)?.absoluteString, text)
    }

    func testSourceDecodesItsURLAndExposesLinkOrText() throws {
        let json = """
        [
          {"id": "s1", "title": "Manual", "author": "Maker", "site": "Maker", "kind": "makerDoc", "url": "https://example.org/manual"},
          {"id": "s2", "title": "Notes", "author": "A. Writer", "site": "Journal", "kind": "article"},
          {"id": "s3", "title": "Old page", "author": "A. Writer", "site": "Journal", "kind": "article", "url": "http://example.org/old"},
          {"id": "v1", "title": "Setup video", "author": "Channel", "site": "YouTube", "kind": "video", "url": "https://user@example.org/v"}
        ]
        """
        let sources = try JSONDecoder().decode([CameraGuideSource].self, from: Data(json.utf8))
        XCTAssertEqual(sources.map(\.url), ["https://example.org/manual", nil, "http://example.org/old", "https://user@example.org/v"])
        XCTAssertEqual(sources[0].link?.absoluteString, "https://example.org/manual")
        XCTAssertNil(sources[1].link, "no address: plain text")
        XCTAssertNil(sources[2].link, "http: plain text")
        XCTAssertNil(sources[3].link, "user info: plain text")
    }

    func testVoiceOverLabelSaysSafariOnlyForLinks() throws {
        let link = CameraGuideSource(id: "s1", title: "Manual", author: "Maker", site: "Maker", date: nil, kind: .makerDoc,
                                     detail: nil, url: "https://example.org/manual")
        var text = link
        text.url = nil
        XCTAssertEqual(CameraGuideWording.sourceLabel(link), "Maker: \u{201C}Manual\u{201D}. Opens in Safari.")
        XCTAssertEqual(CameraGuideWording.sourceLabel(link, kind: true), "Maker: Maker: \u{201C}Manual\u{201D}. Opens in Safari.")
        XCTAssertEqual(CameraGuideWording.sourceLabel(text), "Maker: \u{201C}Manual\u{201D}")
        XCTAssertFalse(CameraGuideWording.sourcesNote.isEmpty)
    }

    func testBundledGuidesOfferLinksAndDecode() throws {
        let library = CameraGuideLibrary.bundled()
        XCTAssertFalse(library.guides.isEmpty)
        for guide in library.guides {
            XCTAssertTrue(guide.sources.contains { $0.link != nil }, "\(guide.id): no source links")
            for source in guide.sources {
                XCTAssertEqual(source.link != nil, source.url != nil, "\(guide.id) \(source.id)")
            }
        }
    }
}
