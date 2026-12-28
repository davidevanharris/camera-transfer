import Foundation
@testable import CameraTransfer

/// A synthetic Photos library for results sync tests: local identifiers differ per device, the shared
/// identifier is the same.
final class FakeResultsPhotos: ResultsLocalPhotos, @unchecked Sendable {
    private let lock = NSLock()
    /// local -> shared
    var shared: [String: String] = [:]
    var byDay: [String: [(identifier: String, isVideo: Bool)]] = [:]
    var counts: [String: Int] = [:]

    func sharedIdentifiers(forLocal identifiers: [String]) -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        var result: [String: String] = [:]
        for id in identifiers { if let value = shared[id] { result[id] = value } }
        return result
    }

    func assets(on day: BestDayKey) -> [(identifier: String, isVideo: Bool)] {
        lock.lock(); defer { lock.unlock() }
        return byDay[day.text] ?? []
    }

    func photoCount(from start: Date, to end: Date, excludeFavorites: Bool) -> Int {
        lock.lock(); defer { lock.unlock() }
        return counts[BestDayKey(start).text] ?? 0
    }
}

/// One simulated device: its own stores in a temporary folder, its own clock and install ID.
final class SimulatedDevice {
    let folder: URL
    let device: String
    let decisions: CullDecisionStore
    let cache: CullAnalysisCache
    let bestDays: BestDayStore
    let sessions: CullSessionIndexStore
    let ledger: ResultsDecisionLedger
    let inbox: ResultsInboxStore
    let photos = FakeResultsPhotos()
    let engine: ResultsLocalEngine
    var clock: Date

    init(_ device: String, clock: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ResultsSync-\(device)-\(UUID().uuidString)")
        self.device = device
        self.clock = clock
        decisions = CullDecisionStore(directory: folder.appendingPathComponent("cull"))
        cache = CullAnalysisCache(directory: folder.appendingPathComponent("cull"), timer: { _, _ in })
        bestDays = BestDayStore(directory: folder.appendingPathComponent("best"))
        sessions = CullSessionIndexStore(directory: folder.appendingPathComponent("cull"))
        inbox = ResultsInboxStore(directory: folder.appendingPathComponent("sync"))
        let box = ClockBox()
        ledger = ResultsDecisionLedger(directory: folder.appendingPathComponent("sync"), device: device, now: { box.now })
        engine = ResultsLocalEngine(device: device, decisions: decisions, cache: cache, bestDays: bestDays, sessions: sessions,
                                    ledger: ledger, inbox: inbox, photos: photos, history: nil, calendar: .current,
                                    now: { box.now })
        clockBox = box
        box.now = clock
        ledger.observe(decisions)
    }

    private let clockBox: ClockBox

    final class ClockBox: @unchecked Sendable {
        var now = Date()
    }

    /// Moves this device's clock.
    func advance(_ seconds: TimeInterval) {
        clock = clock.addingTimeInterval(seconds)
        clockBox.now = clock
    }

    func setClock(_ date: Date) {
        clock = date
        clockBox.now = date
    }

    func mark(_ decision: CullDecision, _ ids: [CullContentID]) {
        decisions.set(decision, for: ids)
    }

    func export(analyses: Bool = true) -> ResultsDocument { engine.exportNow(includeAnalyses: analyses) }

    @discardableResult
    func receive(_ documents: ResultsDocument...) -> ResultsImportSummary { engine.importNow(documents) }

    func remove() {
        try? FileManager.default.removeItem(at: folder)
    }
}

enum ResultsSamples {
    static let captured = Date(timeIntervalSince1970: 1_790_000_000)

    /// A synthetic card file id ("SAMPLE_0001.JPG").
    static func file(_ index: Int) -> CullContentID {
        .file(filename: String(format: "SAMPLE_%04d.JPG", index), captureDate: captured.addingTimeInterval(Double(index)),
              size: Int64(4_000_000 + index))
    }

    static func analysis(sharpness: Double = 0.42, version: Int = FrameAnalysis.currentVersion) -> FrameAnalysis {
        var analysis = FrameAnalysis()
        analysis.version = version
        analysis.subjectSharpness = sharpness
        analysis.subjectMethod = .saliency
        analysis.subjectBox = NormRect(x: 0.3, y: 0.3, width: 0.2, height: 0.2)
        analysis.assessorMillis = ["sample": 12]
        return analysis
    }
}
