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
        // Analyses go in 16 shards by photo key.
        let (shardFiles, encodeSeconds) = try time("encode 16 analysis shards", &times) {
            try ResultsSyncPart.analysisShards.map { try ResultsFileCodec.encode($0.slice(of: document)) }
        }
        let shardJSON = try ResultsSyncPart.analysisShards.map { try ResultsFileCodec.encodeJSON($0.slice(of: document)).count }
        let (decodedShards, decodeSeconds) = try time("decode 16 shards", &times) { try shardFiles.map { try ResultsFileCodec.decode($0) } }
        XCTAssertEqual(decodedShards.reduce(0) { $0 + $1.analyses.count }, analysed, "every analysis in exactly one shard")
        let counts = decodedShards.map(\.analyses.count)
        XCTAssertLessThan(Double(counts.max()!), Double(analysed) / 16 * 1.25, "shards are even")
        // The file a build on TestFlight wrote (one document with every analysis) still reads and merges.
        let legacy = try ResultsFileCodec.encode(ResultsDocument(device: "x").withAnalyses(document.analyses))
        let (legacyDecoded, _) = try time("decode one legacy analysis file", &times) { try ResultsFileCodec.decode(legacy) }
        XCTAssertEqual(legacyDecoded.analyses.count, analysed)
        let decodedMarks = try ResultsFileCodec.decode(marksFile)
        let (_, mergeSeconds) = time("merge two full documents", &times) { ResultsMerge.merge(document, pad.export(analyses: true)) }
        let (summary, importSeconds) = time("import on the iPad", &times) { pad.engine.importNow([decodedMarks] + decodedShards) }
        XCTAssertGreaterThan(summary.decisions, 0)
        let (again, againSeconds) = time("import the same again", &times) { pad.engine.importNow([decodedMarks] + decodedShards) }
        XCTAssertTrue(again.addedNothing)

        // One new analysis changes one shard only.
        var added = document
        let newShot = ResultsPhotoKey.file(ResultsSamples.file(marks + 1))!
        added.analyses[newShot] = ResultsAnalysisCodec.entry(fullAnalysis(99_999), by: "scale-phone")
        let changed = try ResultsSyncPart.analysisShards.filter {
            try ResultsFileCodec.encodeJSON($0.slice(of: added)) != ResultsFileCodec.encodeJSON($0.slice(of: document))
        }
        XCTAssertEqual(changed, [.analysis(shard: ResultsSyncPart.shard(ofSlot: newShot))])

        let total = shardFiles.reduce(0) { $0 + $1.count }
        let largest = shardFiles.map(\.count).max()!
        let perAnalysis = Double(total) / Double(analysed)
        // A shard reaches the file cap at about 16 × (cap / bytes per analysis) analysed photos.
        let capAt = Double(ResultsSyncPart.shardCount) * Double(ResultsFileCodec.maxFileBytes) / perAnalysis
        let sizes = String(format: "marks file %.1f MB; analyses %.1f MB in 16 shards (largest %.2f MB, JSON %.1f MB), legacy single file %.1f MB; one new analysis uploads %.2f MB instead of %.1f MB; a shard would reach the %d MB cap at about %.1f million analysed photos",
                           Double(marksFile.count) / 1e6, Double(total) / 1e6, Double(largest) / 1e6,
                           Double(shardJSON.max()!) / 1e6, Double(legacy.count) / 1e6, Double(largest) / 1e6, Double(legacy.count) / 1e6,
                           ResultsFileCodec.maxFileBytes >> 20, capAt / 1e6)
        print("results-scale: " + times.joined(separator: "; ") + "; " + sizes)

        // Well inside the limits a results file has (`ResultsFileCodec.maxFileBytes`, `maxJSONBytes`).
        XCTAssertLessThan(largest, ResultsFileCodec.maxFileBytes / 64)
        XCTAssertLessThan(shardJSON.max()!, ResultsFileCodec.maxJSONBytes / 64)
        XCTAssertGreaterThan(capAt, 1_000_000, "a million analysed photos fit")
        for (seconds, label) in [(exportSeconds, "export"), (marksSeconds, "marks export"), (encodeSeconds, "encode"),
                                 (decodeSeconds, "decode"), (mergeSeconds, "merge"), (importSeconds, "import"),
                                 (againSeconds, "import again")] {
            XCTAssertLessThan(seconds, 60, label)
        }
    }
}

private extension ResultsDocument {
    func withAnalyses(_ analyses: [String: ResultsAnalysisEntry]) -> ResultsDocument {
        var copy = self
        copy.analyses = analyses
        return copy
    }
}
