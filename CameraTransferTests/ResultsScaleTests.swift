import XCTest
@testable import CameraTransfer

/// Results sync at the size of a large library: 50,000 marks and 20,000 analysed photos. Measures export,
/// the file, reading it, merging and applying on a second device, and prints the numbers ("results-scale:").
/// The limits are generous (a slow simulator); they catch a step that became quadratic, not a few percent.
final class ResultsScaleTests: XCTestCase {
    private var devices: [SimulatedDevice] = []

    override func tearDown() {
        devices.forEach { $0.remove() }
        devices = []
        super.tearDown()
    }

    private func device(_ name: String) -> SimulatedDevice {
        let made = SimulatedDevice(name)
        devices.append(made)
        return made
    }

    /// A full analysis as the analyser saves it: feature print (768 bytes), focus grid, model scores.
    private func fullAnalysis(_ n: Int) -> FrameAnalysis {
        var analysis = ResultsSamples.analysis(sharpness: Double(n % 1000) / 1000)
        analysis.focusGrid = (0..<9).map { Double(($0 * 7 + n) % 13) / 13 }
        // Like a real print: no pattern a compressor could use.
        var state = UInt64(n) &* 0x9E37_79B9_7F4A_7C15 &+ 1
        analysis.featurePrint = Data((0..<768).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return UInt8(truncatingIfNeeded: state >> 33)
        })
        analysis.subjectSharpness = Double(state % 100_000) / 100_000
        analysis.modelScores = ["learnedAesthetic": 0.41, "learnedTechnical": 0.63]
        analysis.frameSharpness = 0.3
        analysis.noiseSigma = 0.01
        analysis.aesthetics = 0.2
        analysis.workingLongEdge = 1024
        return analysis
    }

    private func time<T>(_ label: String, _ times: inout [String], _ body: () throws -> T) rethrows -> (T, Double) {
        let start = Date()
        let value = try body()
        let seconds = Date().timeIntervalSince(start)
        times.append(String(format: "%@ %.2f s", label, seconds))
        return (value, seconds)
    }

    func testFiftyThousandMarksAndTwentyThousandAnalyses() throws {
        let marks = 50_000
        let analysed = 20_000
        let phone = device("scale-phone")
        let pad = device("scale-pad")
        let shots = (0..<marks).map(ResultsSamples.file)
        var changes: [CullContentID: CullDecision] = [:]
        for (index, shot) in shots.enumerated() { changes[shot] = index % 3 == 0 ? .reject : .keep }
        phone.decisions.set(changes)
        for index in 0..<analysed {
            phone.cache.store(fullAnalysis(index), forKey: shots[index].rawValue)
            pad.cache.store(fullAnalysis(index + 1), forKey: shots[index].rawValue)  // the iPad has these photos
        }
        // Some clears too (taken back later).
        phone.advance(10)
        phone.decisions.set(Dictionary(shots.prefix(2_000).map { ($0, CullDecision.undecided) }, uniquingKeysWith: { a, _ in a }))

        var times: [String] = []
        let (document, exportSeconds) = time("export with analyses", &times) { phone.export(analyses: true) }
        XCTAssertEqual(document.decisions.count, marks)
        XCTAssertEqual(document.analyses.count, analysed)
        let (marksOnly, marksSeconds) = time("export marks only", &times) { phone.export(analyses: false) }
        let (marksFile, _) = try time("encode marks file", &times) { try ResultsFileCodec.encode(ResultsSyncPart.marks.slice(of: marksOnly)) }
        let (analysisFile, encodeSeconds) = try time("encode analysis file", &times) {
            try ResultsFileCodec.encode(ResultsSyncPart.analysis.slice(of: document))
        }
        let analysisJSON = try ResultsFileCodec.encodeJSON(ResultsSyncPart.analysis.slice(of: document))
        let (decoded, decodeSeconds) = try time("decode analysis file", &times) { try ResultsFileCodec.decode(analysisFile) }
        XCTAssertEqual(decoded.analyses.count, analysed)
        let decodedMarks = try ResultsFileCodec.decode(marksFile)
        let (_, mergeSeconds) = time("merge two full documents", &times) { ResultsMerge.merge(document, pad.export(analyses: true)) }
        let (summary, importSeconds) = time("import on the iPad", &times) { pad.receive(decodedMarks, decoded) }
        XCTAssertGreaterThan(summary.decisions, 0)
        let (again, againSeconds) = time("import the same again", &times) { pad.receive(decodedMarks, decoded) }
        XCTAssertTrue(again.addedNothing)

        let sizes = String(format: "marks file %.1f MB, analysis file %.1f MB (JSON %.1f MB)",
                           Double(marksFile.count) / 1e6, Double(analysisFile.count) / 1e6, Double(analysisJSON.count) / 1e6)
        print("results-scale: " + times.joined(separator: "; ") + "; " + sizes)

        // Well inside the limits a results file has (`ResultsFileCodec.maxFileBytes`, `maxJSONBytes`).
        XCTAssertLessThan(analysisFile.count, ResultsFileCodec.maxFileBytes / 4)
        XCTAssertLessThan(analysisJSON.count, ResultsFileCodec.maxJSONBytes / 4)
        for (seconds, label) in [(exportSeconds, "export"), (marksSeconds, "marks export"), (encodeSeconds, "encode"),
                                 (decodeSeconds, "decode"), (mergeSeconds, "merge"), (importSeconds, "import"),
                                 (againSeconds, "import again")] {
            XCTAssertLessThan(seconds, 60, label)
        }
    }
}
