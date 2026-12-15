import XCTest
@testable import CameraTransfer

final class StreamedChecksumTests: XCTestCase {
    func testChecksumWhileCopyingEqualsTheChecksumOfTheCopy() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("streamed-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for size in [0, 1, 999, 1_000, 1_001, 25_003] {
            let source = directory.appendingPathComponent("in-\(size).DNG")
            let target = directory.appendingPathComponent("out/\(size).DNG")
            try Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }).write(to: source)
            let streamed = try ChunkedFileCopier.copy(from: source, to: target, expectedSize: Int64(size),
                                                      chunkSize: 1_000, hashing: true, isCancelled: { false })
            XCTAssertEqual(streamed, try ImportChecksum.sha256(of: target), "size \(size): same bytes, same checksum")
            XCTAssertEqual(try Data(contentsOf: target), try Data(contentsOf: source))
            let plain = try ChunkedFileCopier.copy(from: source, to: target, expectedSize: Int64(size),
                                                   chunkSize: 1_000, hashing: false, isCancelled: { false })
            XCTAssertNil(plain)
        }
    }

    func testFolderSourceHashesRAWsWhileCopying() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("card-\(UUID().uuidString)", isDirectory: true)
        let dcim = root.appendingPathComponent("DCIM/100TEST", isDirectory: true)
        try FileManager.default.createDirectory(at: dcim, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = Data((0..<20_000).map { UInt8(truncatingIfNeeded: $0 &* 13) })
        try bytes.write(to: dcim.appendingPathComponent("P_0001.DNG"))
        let source = FolderImportSource(root: root)
        let items = try await source.listItems(progress: { _ in })
        let raw = try XCTUnwrap(items.first { $0.filename == "P_0001.DNG" })
        let target = root.appendingPathComponent("staged/P_0001.DNG")
        let hash = try await source.copyOriginalHashing(raw, to: target, progress: { _ in })
        XCTAssertEqual(hash, try ImportChecksum.sha256(of: target))
    }
}
