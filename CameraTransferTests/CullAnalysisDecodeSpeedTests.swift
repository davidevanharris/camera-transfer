import XCTest
@testable import CameraTransfer

/// Opening a large library's saved analyses decodes every line of analysis.jsonl. The lines are decoded in parts
/// at once in front (`CullAnalysisCache.decodeFile(_:parts:)`); these tests prove the result is the same as
/// decoding line by line, and print how long each takes.
final class CullAnalysisDecodeSpeedTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = CullTestSupport.temporaryDirectory()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    /// Lines for `keys` keys, every key written several times across the file: current results that replace
    /// each other, failure marks before and after results, older-version results of two versions, and a torn
    /// last line. Keys repeat far apart, so the same key falls in different parts.
    private func writeFile(lines: Int, keys: Int, printValues: Int = 128) -> URL {
        let cache = CullAnalysisCache(directory: directory)
        cache.batchSize = 512
        let print = FeaturePrintMath.quantize((0..<printValues).map { Float($0 % 17) - 8 })
        for index in 0..<lines {
            let key = "k\(index % keys)"
            switch index % 9 {
            case 0, 5:
                cache.storeFailure("unreadable \(index)", forKey: key)
            case 1:
                var old = FrameAnalysis()
                old.version = FrameAnalysis.currentVersion - 1
                old.subjectSharpness = Double(index)
                cache.store(old, forKey: key)
            case 2:
                var older = FrameAnalysis()
                older.version = FrameAnalysis.currentVersion - 2
                older.subjectSharpness = Double(index)
                cache.store(older, forKey: key)
            default:
                // Only some keys ever get a current result, so marks and older results survive for the rest.
                guard (index % keys) % 3 != 0 else { continue }
                var analysis = FrameAnalysis()
                analysis.subjectSharpness = Double(index)
                analysis.featurePrint = print
                cache.store(analysis, forKey: key)
            }
        }
        cache.flush()
        if let handle = try? FileHandle(forWritingTo: cache.fileURL) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data("{\"k\":\"torn\",\"a\":{\"vers".utf8))
            try? handle.close()
        }
        return cache.fileURL
    }

    private func assertSame(_ lhs: CullAnalysisCache.Decoded, _ rhs: CullAnalysisCache.Decoded, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(lhs.entries, rhs.entries, "current results", file: file, line: line)
        XCTAssertEqual(lhs.stale, rhs.stale, "older-version results", file: file, line: line)
        XCTAssertEqual(lhs.marks, rhs.marks, "failure marks", file: file, line: line)
        XCTAssertEqual(lhs.lines, rhs.lines, "line count", file: file, line: line)
        XCTAssertEqual(lhs.tornTail, rhs.tornTail, "torn tail", file: file, line: line)
    }

    func testDecodingInPartsGivesTheSameResultAsLineByLine() {
        let url = writeFile(lines: 3001, keys: 401)
        let serial = CullAnalysisCache.decodeFile(url, parts: 1)
        XCTAssertFalse(serial.entries.isEmpty)
        XCTAssertFalse(serial.stale.isEmpty)
        XCTAssertFalse(serial.marks.isEmpty)
        XCTAssertTrue(serial.tornTail)
        for parts in [2, 3, 4, 7, 64, 5000] {
            assertSame(serial, CullAnalysisCache.decodeFile(url, parts: parts))
        }
    }

    func testSmallFilesAndAnEmptyFileDecodeTheSame() {
        let missing = directory.appendingPathComponent("none.jsonl")
        assertSame(CullAnalysisCache.decodeFile(missing, parts: 1), CullAnalysisCache.decodeFile(missing, parts: 4))
        let url = writeFile(lines: 5, keys: 2)
        assertSame(CullAnalysisCache.decodeFile(url, parts: 1), CullAnalysisCache.decodeFile(url, parts: 4))
    }

    func testOneFileIsDecodedInOnePartBelowTwoThousandLines() {
        XCTAssertEqual(CullAnalysisCache.decodeParts(lines: 1999), 1)
        XCTAssertGreaterThanOrEqual(CullAnalysisCache.decodeParts(lines: 20000), 1)
        XCTAssertLessThanOrEqual(CullAnalysisCache.decodeParts(lines: 20000), 4)
    }

    /// A library of about 6,000 analysed photos (lines with a full-size feature print). Prints the time for
    /// line by line and for four parts; the results must match.
    func testDecodeTimeLineByLineAndInParts() {
        let url = writeFile(lines: 12000, keys: 6000, printValues: 768)
        let bytes = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
        func time(_ parts: Int) -> (CullAnalysisCache.Decoded, Double) {
            var best = Double.infinity
            var result = CullAnalysisCache.Decoded()
            for _ in 0..<3 {
                let start = CFAbsoluteTimeGetCurrent()
                result = CullAnalysisCache.decodeFile(url, parts: parts)
                best = min(best, CFAbsoluteTimeGetCurrent() - start)
            }
            return (result, best)
        }
        let (serial, serialTime) = time(1)
        let (parallel, parallelTime) = time(4)
        assertSame(serial, parallel)
        print(String(format: "CullAnalysisDecode: %d lines, %.1f MB: line by line %.0f ms, 4 parts %.0f ms (%.1fx)",
                     serial.lines, Double(bytes) / 1_048_576, serialTime * 1000, parallelTime * 1000, serialTime / parallelTime))
    }
}
