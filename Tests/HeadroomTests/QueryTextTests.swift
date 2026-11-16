import XCTest
import HeadroomQueryCore

final class QueryTextTests: XCTestCase {
    func testRemovesLineAndParagraphSeparators() {
        XCTAssertEqual(QueryText.clean(" Café ✓ ", maxLength: 80), "Café ✓")
        XCTAssertEqual(QueryText.clean("a\u{2028}b\u{2029}c\u{202E}d\u{200B}e\u{0007}f", maxLength: 80), "abcdef")
        XCTAssertEqual(QueryText.clean("a\nb\rc\td", maxLength: 80), "a b c d")
    }

    func testCombiningFloodIsCapped() {
        XCTAssertEqual(QueryText.clean("a\u{0301}", maxLength: 80), "a\u{0301}")
        let flood = "a" + String(repeating: "\u{0301}", count: 10_000)
        let cleaned = QueryText.clean(flood, maxLength: 80)
        XCTAssertFalse(cleaned.isEmpty)
        XCTAssertLessThanOrEqual(cleaned.count, 80)
        XCTAssertLessThanOrEqual(cleaned.unicodeScalars.count, 320)
    }

    func testLocalCleanUnchanged() {
        XCTAssertEqual(QueryText.clean("Fix\nbug\u{7}", maxLength: 60), "Fix bug")
        XCTAssertEqual(QueryText.clean(" \t Title ", maxLength: 60), "Title")
        XCTAssertEqual(QueryText.clean(String(repeating: "x", count: 80), maxLength: 60).count, 60)
        XCTAssertEqual(QueryText.clean("Café ✓", maxLength: 60), "Café ✓")
        XCTAssertEqual(QueryText.clean("\u{202E}evil", maxLength: 60), "evil")
    }

    func testHostLimit40() {
        XCTAssertEqual(QueryText.clean(" host ", maxLength: 40), "host")
        XCTAssertEqual(QueryText.clean(String(repeating: "x", count: 80), maxLength: 40), String(repeating: "x", count: 40))
        XCTAssertEqual(QueryText.clean(String(repeating: "é", count: 41), maxLength: 40), String(repeating: "é", count: 40))
    }
}
