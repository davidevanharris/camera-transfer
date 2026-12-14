import XCTest
@testable import CameraTransfer

/// Regression: after the app was killed in the middle of writing a journal or ledger line, the next
/// line was glued to the torn one and both were lost when reading (a resumed import could then add an
/// item again). JSONLines now ends a torn line before appending.
final class JSONLinesTornLineTests: XCTestCase {
    func testALineWrittenAfterATornLineSurvives() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("torn-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try JSONLines.append(Data("{\"a\":1}\n".utf8), to: url)
        // The app ends halfway through the next line.
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"b\":".utf8))
        try handle.close()
        try JSONLines.append(Data("{\"c\":3}\n".utf8), to: url)
        let lines = JSONLines.read(url).compactMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Int] }
        XCTAssertEqual(lines, [["a": 1], ["c": 3]])
    }

    func testLedgerEntryAfterATornLineIsKept() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-torn-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let first = ContentIdentity(filename: "IMG_1.JPG", size: 10, captureDate: Date(timeIntervalSince1970: 1_780_000_000),
                                    path: "DCIM/100/IMG_1.JPG", modified: nil)
        try ImportLedger(fileURL: url).append([ImportLedger.Entry(identity: first, importedAt: Date(), destination: .photos, assetIdentifier: "A")])
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"identity":{"filename":"IMG_2"#.utf8))
        try handle.close()
        let second = ContentIdentity(filename: "IMG_3.JPG", size: 10, captureDate: Date(timeIntervalSince1970: 1_780_000_100),
                                     path: "DCIM/100/IMG_3.JPG", modified: nil)
        try ImportLedger(fileURL: url).append([ImportLedger.Entry(identity: second, importedAt: Date(), destination: .photos, assetIdentifier: "B")])
        let names = ImportLedger(fileURL: url).entries().map(\.identity.filename)
        XCTAssertEqual(Set(names), ["IMG_1.JPG", "IMG_3.JPG"])
    }

    func testAppendingToAWellFormedFileAddsNoBlankLines() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("clean-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try JSONLines.append(Data("{\"a\":1}\n".utf8), to: url)
        try JSONLines.append(Data("{\"b\":2}\n".utf8), to: url)
        XCTAssertEqual(try Data(contentsOf: url), Data("{\"a\":1}\n{\"b\":2}\n".utf8))
    }
}
