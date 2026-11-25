import XCTest
import Foundation
import Darwin
@testable import Headroom

final class PromptPeekTests: XCTestCase {
    private let normal = "Plane die Karten für K3"

    private func line(_ text: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["message": ["content": text]])
    }

    // Nur Bool-Vergleiche: Auch bei Fehlern erscheinen keine Eingabetexte.
    private func same(_ actual: String?, _ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(actual == expected, "Unerwartetes Vorschauergebnis", file: file, line: line)
    }

    private func control() throws {
        same(PromptPeek.text(line: try line(normal)), normal)
    }

    private func withFile(_ body: (URL, FileIdentity) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("fake.jsonl")
        try (line(normal) + Data([10]) + line("Zweite erfundene Zeile") + Data([10])).write(to: url)
        let fd = open(url.path, O_RDONLY)
        XCTAssertTrue(fd >= 0)
        defer { close(fd) }
        let identity = try XCTUnwrap(FileIdentity.of(descriptor: fd)?.identity)
        same(PromptPeek.read(path: url.path, offset: 0, identity: identity), normal)
        try body(url, identity)
    }

    func testStringContent() throws {
        try control()
        for raw in [#"{"content":"Falsch","message":{"nested":{"content":"Falsch"},"content":"Richtig"}}"#,
                    #"{"other":{"message":{"content":"Falsch"}},"message":{"content":"Richtig"}}"#] {
            same(PromptPeek.text(line: Data(raw.utf8)), "Richtig")
        }
        XCTAssertTrue(PromptPeek.text(line: Data(#"{"message":{"nested":{"content":"Falsch"}}}"#.utf8)) == nil)
    }

    func testArrayContentFirstText() throws {
        let data = Data(#"{"message":{"content":[{"type":"image","nested":{"text":"Falsch"}},{"text":42},{"text":"Erster Text"},{"text":"Zweiter Text"}]}}"#.utf8)
        same(PromptPeek.text(line: data), "Erster Text")
        XCTAssertTrue(PromptPeek.text(line: Data(#"{"message":{"content":[{"image":"fake"}]}}"#.utf8)) == nil)
        try control()
    }

    func testContentAfterFourKilobytesIsNil() throws {
        let data = Data(("{\"padding\":\"" + String(repeating: " ", count: 4096) + "\",\"message\":{\"content\":\"Fake\"}}").utf8)
        XCTAssertTrue(PromptPeek.text(line: data) == nil)
        try withFile { url, identity in
            try data.write(to: url)
            XCTAssertTrue(PromptPeek.read(path: url.path, offset: 0, identity: identity) == nil)
        }
        try control()
    }

    func testCutsAtEightyCharacters() throws {
        same(PromptPeek.text(line: try line(String(repeating: "ä😀 ", count: 40))), String(String(repeating: "ä😀 ", count: 40).prefix(80)))
        XCTAssertTrue(PromptPeek.maxCharacters == 80 && PromptPeek.maxBytes == 4096)
        try control()
    }

    func testDecodesEscapesAndUnicode() {
        same(PromptPeek.text(line: Data(#"{"message":{"content":"\u00e4 \uD83D\uDE00 \" \\ \/ \b\f Ende"}}"#.utf8)), "ä 😀 \" \\ /  Ende")
    }

    func testTruncatedEscapeStops() throws {
        for suffix in ["\\", "\\u", "\\u12", "\\uZZZZ", "\\uD83D", "\\uDE00", "\\q"] {
            same(PromptPeek.text(line: Data(("{\"message\":{\"content\":\"Anfang Rest" + suffix).utf8)), "Anfang")
            XCTAssertTrue(PromptPeek.text(line: Data(("{\"message\":{\"content\":\"Anfang" + suffix).utf8)) == nil)
        }
        same(PromptPeek.text(line: Data([UInt8](#"{"message":{"content":"Anfang Rest"#.utf8) + [0xF0, 0x9F])), "Anfang")
        XCTAssertTrue(PromptPeek.text(line: Data([UInt8](#"{"message":{"content":"Anfang"#.utf8) + [0xF0, 0x9F])) == nil)
        try control()
    }

    func testDropsPartialTokenAtBufferBoundary() {
        let header = #"{"padding":""#
        let content = #"","message":{"content":"Anfang dann sk-AB"#
        let padding = String(repeating: " ", count: PromptPeek.maxBytes - header.utf8.count - content.utf8.count)
        let data = Data((header + padding + content + "FAKEweiter\"}}").utf8)
        XCTAssertTrue(data.count > PromptPeek.maxBytes)
        same(PromptPeek.text(line: data), "Anfang dann")
    }

    func testDropsPartialTokenAfterLongBlob() {
        let data = Data((#"{"message":{"content":"Hier Blob "# + String(repeating: "A", count: 3000) + " dann sk-AB").utf8)
        same(PromptPeek.text(line: data), "Hier Blob [redacted] dann")
    }

    func testDropsPartialTokensAtInvalidByte() {
        for token in ["sk-AB", "AKIAFAKE", String(repeating: "a0", count: 10), "FAKE" + String(repeating: "Z", count: 30)] {
            let data = Data((#"{"message":{"content":"Anfang "# + token).utf8) + Data([0xFF])
            same(PromptPeek.text(line: data), "Anfang")
        }
    }

    func testClosedShortTokenAndTruncatedBeginningStayReadable() throws {
        same(PromptPeek.text(line: try line("Anfang sk-AB")), "Anfang sk-AB")
        for separator in [" ", #"\n"#, #"\t"#] {
            same(PromptPeek.text(line: Data((#"{"message":{"content":"Anfang"# + separator).utf8)), "Anfang")
        }
    }

    func testRedactsPrefixedAndQuotedAssignments() throws {
        for (input, expected) in [
            ("DB_PASSWORD=fakepass", "PASSWORD=[redacted]"),
            ("GITHUB_TOKEN=ghp_FAKEFAKEFAKEFAKEFAKEFAKE", "TOKEN=[redacted]"),
            ("export API_KEY=abc", "export API_KEY=[redacted]"),
            (#""password": "fakepass""#, #""password=[redacted]"#),
            ("password: geheim zwei drei", "password=[redacted] zwei drei")
        ] {
            same(SecretRedaction.redact(input), expected)
            same(PromptPeek.text(line: try line(input)), expected)
        }
    }

    func testQuotedAssignmentValuesAreFullyRedacted() throws {
        for input in [#""password": "alpha beta""#, "password='x y z'",
                      #""password": " FAKEhunter2""#, #"password: "abc def"#] {
            let expected = input.hasPrefix("\"") ? "\"password=[redacted]" : "password=[redacted]"
            same(SecretRedaction.redact(input), expected)
            same(PromptPeek.text(line: try line(input)), expected)
        }
        same(SecretRedaction.redact("password=FAKEhunter2"), "password=[redacted]")
        // Nach dem schließenden Anführungszeichen geht der Wert weiter (so schwärzte es auch das alte `\S+`).
        for input in [#"password=""FAKEhunter2"#, #"password="abc"def"#, "password='x'tail"] {
            same(SecretRedaction.redact(input), "password=[redacted]")
        }
        for input in ["Das password ist wichtig", #"he said "key findings""#] {
            same(SecretRedaction.redact(input), input)
            same(PromptPeek.text(line: try line(input)), input)
        }
    }

    func testTruncatedConfirmedWordBoundaryKeepsCleanText() {
        for ending in [" ", #"\n"#, #"\t"#] {
            let input = Data((#"{"message":{"content":"Anfang Wort"# + ending).utf8)
            same(PromptPeek.text(line: input), "Anfang Wort")
        }
    }

    func testTruncatedOtherControlsDoNotConfirmWordBoundary() {
        for ending in [#"\f"#, #"\r"#] {
            let input = Data((#"{"message":{"content":"Anfang sk-AB"# + ending).utf8)
            same(PromptPeek.text(line: input), "Anfang")
        }
    }

    func testTruncatedControlSplitSecretDropsWholeTokenAfterCleaning() throws {
        let input = Data(#"{"message":{"content":"Anfang sk-AB\fCDEFGHIJKLMNOPQ"#.utf8)
        same(PromptPeek.text(line: input), "Anfang")
        same(PromptPeek.text(line: try line("Anfang sk-AB\u{0C}CDEFGHIJKLMNOPQ")), "Anfang [redacted]")
        same(PromptPeek.text(line: Data(#"{"message":{"content":"Anfang Rest"#.utf8)), "Anfang")
    }

    func testRedactsURLCredentials() throws {
        let input = "mysql://root:fakepass@db.invalid/x"
        let expected = "mysql://[redacted]@db.invalid/x"
        same(SecretRedaction.redact(input), expected)
        same(PromptPeek.text(line: try line(input)), expected)
    }

    func testNonSecretWordsAndURLsUntouched() throws {
        for text in ["Das Passwort ist wichtig", "key findings", "Schlüssel", "https://example.invalid/pfad", "Hinweis: weiter"] {
            same(SecretRedaction.redact(text), text)
            same(PromptPeek.text(line: try line(text)), text)
        }
    }

    func testAllRedactionPatternsCompile() {
        XCTAssertTrue(SecretRedaction.patternCount == 11)
        XCTAssertTrue(SecretRedaction.compiledCount == SecretRedaction.patternCount)
    }

    func testControlCharactersRemoved() throws {
        same(PromptPeek.text(line: try line("Links\u{202E}\nMitte\tRechts\rEnde\u{0000}")), "Links Mitte Rechts Ende")
        XCTAssertTrue(PromptPeek.text(line: try line("\u{202E}\u{0000}")) == nil)
        try control()
    }

    func testRedactsEachPattern() {
        let tokens = ["-----BEGIN FAKE KEY----- fake Ende", "BeArEr FAKE0000", "sk-FAKE-0000000000000000",
                      "ghp_FAKE0000000000000000", "gho_FAKE0000000000000000", "ghu_FAKE0000000000000000",
                      "ghs_FAKE0000000000000000", "ghr_FAKE0000000000000000", "github_pat_FAKE0000000000000000",
                      "xoxa-FAKE000000", "xoxb-FAKE000000", "xoxp-FAKE000000", "xoxr-FAKE000000", "xoxs-FAKE000000",
                      "AKIAFAKE000000000000", String(repeating: "a0", count: 16), "eyJFAKE" + String(repeating: "0", count: 40) + "=="]
        for token in tokens {
            same(SecretRedaction.redact("Vor " + token + (token.hasPrefix("-----") ? "" : " Nach")),
                 "Vor [redacted]" + (token.hasPrefix("-----") ? "" : " Nach"))
        }
        same(SecretRedaction.redact(normal), normal)
    }

    func testRedactsBeforeCut() throws {
        let prefix = String(repeating: "Wort ", count: 14)
        same(PromptPeek.text(line: try line(prefix + "sk-FAKE-" + String(repeating: "0", count: 40))), prefix + "[redacted]")
        try control()
    }

    func testKeyValueKeepsName() {
        for name in ["token", "key", "secret", "password", "passwort", "pwd", "api_key", "api-key", "apikey", "PASSWORD"] {
            same(SecretRedaction.redact("Vor " + name + ": FAKEhunter2 Nach"), "Vor " + name + "=[redacted] Nach")
        }
        same(SecretRedaction.redact("password=FAKEhunter2"), "password=[redacted]")
        same(SecretRedaction.redact(normal), normal)
    }

    func testReadChecksIdentity() throws {
        try withFile { url, identity in
            let replacement = url.deletingLastPathComponent().appendingPathComponent("replacement")
            try line("Erfundener Ersatz").write(to: replacement)
            try FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: replacement, to: url)
            XCTAssertTrue(PromptPeek.read(path: url.path, offset: 0, identity: identity) == nil)
        }
    }

    func testReadRequiresLineStart() throws {
        try withFile { url, identity in
            XCTAssertTrue(PromptPeek.read(path: url.path, offset: 1, identity: identity) == nil)
            let offset = Int64(try line(normal).count + 1)
            same(PromptPeek.read(path: url.path, offset: offset, identity: identity), "Zweite erfundene Zeile")
            try (Data("{}\n".utf8) + line(normal)).write(to: url)
            XCTAssertTrue(PromptPeek.read(path: url.path, offset: 0, identity: identity) == nil)
            same(PromptPeek.read(path: url.path, offset: 3, identity: identity), normal)
        }
    }

    func testReadRefusesSymlink() throws {
        try withFile { url, identity in
            let link = url.deletingLastPathComponent().appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: url.path)
            XCTAssertTrue(PromptPeek.read(path: link.path, offset: 0, identity: identity) == nil)
            XCTAssertTrue(PromptPeek.read(path: url.deletingLastPathComponent().path, offset: 0, identity: identity) == nil)
        }
    }

    func testNegativeOrPastEndOffset() throws {
        try withFile { url, identity in
            for offset: Int64 in [-1, Int64.max, 100_000] {
                XCTAssertTrue(PromptPeek.read(path: url.path, offset: offset, identity: identity) == nil)
            }
            XCTAssertTrue(PromptPeek.read(path: url.path + ".missing", offset: 0, identity: identity) == nil)
        }
    }

    func testRandomBytesNeverCrash() throws {
        var state: UInt64 = 17
        for length in 0..<512 {
            let bytes = (0..<length).map { _ -> UInt8 in
                state = state &* 6364136223846793005 &+ 1
                return UInt8(truncatingIfNeeded: state >> 32)
            }
            XCTAssertTrue(PromptPeek.text(line: Data(bytes)) == nil)
            _ = PromptPeek.text(line: Data(#"{"message":{"content":""#.utf8) + Data(bytes))
        }
        try control()
    }

    func testNormalTextUntouched() throws {
        for text in [normal, "Fix the build in SSHRunner.swift", "nobody@example.invalid"] {
            same(SecretRedaction.redact(text), text)
            same(PromptPeek.text(line: try line(text)), text)
        }
    }

    func testZeroWidthSplitSecretRedacted() throws {
        for token in ["sk-FAKE\u{200B}0000000000000000", "AKIA\u{2060}FAKE000000000000"] {
            same(PromptPeek.text(line: try line("Vor " + token + " Nach")), "Vor [redacted] Nach")
        }
        try control()
    }

    func testUnwrapsTaskNotificationAndCommandBeforeCutAndRedacts() throws {
        let notification = """
        <task-notification>
        <task-id>a1234567890abcdef</task-id>
        <tool-use-id>toolu_0123456789abcdefghijkl</tool-use-id>
        <output-file>/private/tmp/claude-501/very/long/path/to/task/output.txt</output-file>
        <status>completed</status>
        <summary>Agent "Prüfe das Layout im Hauptfenster" completed</summary>
        </task-notification>
        """
        same(PromptPeek.text(line: try line(notification)), "Agent \"Prüfe das Layout im Hauptfenster\" completed")

        let secretNotification = """
        <task-notification>
        <task-id>a1234567890</task-id>
        <summary>Agent sk-FAKE0000000000000000 fertig</summary>
        </task-notification>
        """
        same(PromptPeek.text(line: try line(secretNotification)), "Agent [redacted] fertig")

        let command = "<command-name>/plan</command-name><command-args>Hover-Anzeige</command-args>"
        same(PromptPeek.text(line: try line(command)), "/plan Hover-Anzeige")
        try control()
    }
}
