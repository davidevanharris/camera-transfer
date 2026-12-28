import Foundation

// Results sync: where documents are kept between devices. Each device writes only its own documents, named
// by its random install ID and a part ("<id>-marks", "<id>-analysis-00" … "<id>-analysis-15"), so two
// devices never write the same file and there is nothing to conflict. Builds up to the first TestFlight
// wrote all analyses in one "<id>-analysis" document: it is still read and merged like any other. Reading returns every device's documents; the caller merges them
// (ResultsMerge), so reading this device's own documents back is harmless.
//
// Transports here: an in-memory one for tests and a folder one (manual sharing and tests). The iCloud
// transport is ResultsSyncICloudTransport.swift, the only file that talks to iCloud.

/// What a transport found.
struct ResultsSyncReadResult: Sendable {
    var documents: [ResultsDocument] = []
    /// Documents from a newer version of the app (ignored, left where they are).
    var newer = 0
    /// Files that are not readable results documents (ignored, left where they are).
    var unreadable = 0
    /// Names of every results file there, read or not (not downloaded yet, unreadable): this device's own
    /// files missing here were removed (iCloud storage cleared, for example) and are written again.
    var present: Set<String> = []
}

/// Whether a transport can be used now, in words for Settings.
enum ResultsSyncAvailability: Equatable, Sendable {
    case available
    case unavailable(String)
}

/// The parts of a device's results, written separately: marks change often and are small; analyses are
/// large and are written less often (see ResultsSyncCoordinator), in 16 shards by photo key, so a new
/// analysis uploads only its shard (about a sixteenth of them) and no file nears the size cap
/// (`ResultsFileCodec.maxFileBytes`) even for a very large library.
enum ResultsSyncPart: Hashable, Sendable {
    case marks
    case analysis(shard: Int)

    static let shardCount = 16
    static let analysisShards: [ResultsSyncPart] = (0..<shardCount).map { .analysis(shard: $0) }
    static let allCases: [ResultsSyncPart] = [.marks] + analysisShards

    /// "marks", "analysis-00" … "analysis-15": the file name's ending and the key the coordinator keeps.
    var rawValue: String {
        switch self {
        case .marks: return "marks"
        case .analysis(let shard): return String(format: "analysis-%02d", shard)
        }
    }

    init?(rawValue: String) {
        if rawValue == "marks" { self = .marks; return }
        guard rawValue.hasPrefix("analysis-"), let shard = Int(rawValue.dropFirst("analysis-".count)),
              (0..<Self.shardCount).contains(shard) else { return nil }
        self = .analysis(shard: shard)
    }

    var isAnalysis: Bool {
        if case .analysis = self { return true }
        return false
    }

    /// The shard an analysis slot belongs to: by its photo key (every detector's result for a photo is in
    /// the same shard). Photo keys are "F" or "C" and a hex hash, so the first hex digit spreads them
    /// evenly; anything else falls back to a fixed hash.
    static func shard(ofSlot slot: String) -> Int {
        let photo = ResultsAnalysisEntry.photo(ofSlot: slot).utf8
        if photo.count > 1, let digit = Int(String(UnicodeScalar(photo[photo.index(after: photo.startIndex)])), radix: 16) {
            return digit % shardCount
        }
        var hash: UInt32 = 2_166_136_261
        for byte in photo { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
        return Int(hash % UInt32(shardCount))
    }

    /// The part's share of a document.
    func slice(of document: ResultsDocument) -> ResultsDocument {
        var slice = ResultsDocument(device: document.device)
        slice.part = rawValue
        switch self {
        case .marks:
            slice.decisions = document.decisions
            slice.bestDays = document.bestDays
            slice.sessions = document.sessions
        case .analysis(let shard):
            slice.analyses = document.analyses.filter { Self.shard(ofSlot: $0.key) == shard }
        }
        return slice
    }

    /// "<install id>-marks.photoresults", "<install id>-analysis-07.photoresults".
    func fileName(device: String) -> String {
        "\(device)-\(rawValue).\(ResultsFileCodec.fileExtension)"
    }

    /// The single analysis document builds up to the first TestFlight wrote ("<install id>-analysis"):
    /// read like any other; this device's own is removed once all its shards are written.
    static func legacyAnalysisFileName(device: String) -> String {
        "\(device)-analysis.\(ResultsFileCodec.fileExtension)"
    }
}

protocol ResultsSyncTransport: AnyObject, Sendable {
    /// Whether it can be used now (iCloud signed out, for example).
    func availability() async -> ResultsSyncAvailability
    /// Every device's documents that can be read now.
    func readAll() async throws -> ResultsSyncReadResult
    /// Writes one part of this device's results (replacing the earlier version of that part).
    func write(_ document: ResultsDocument, part: ResultsSyncPart) async throws
    /// Removes one of this device's own results files (only ever its own obsolete single analysis file).
    /// Nothing when it is not there.
    func removeOwn(named name: String) async throws
    /// Which account the documents belong to (archived), or nil when the transport has no accounts or none
    /// is signed in. Compared with `isSameAccount`: results of one account never go into another.
    func currentAccount() async -> Data?
    func isSameAccount(_ a: Data, _ b: Data) -> Bool
    /// `onChange` runs (on any thread) when another device's documents may have changed.
    func startObserving(_ onChange: @escaping @Sendable () -> Void)
    func stopObserving()
}

extension ResultsSyncTransport {
    func currentAccount() async -> Data? { nil }
    func isSameAccount(_ a: Data, _ b: Data) -> Bool { a == b }
}

/// Kept in memory, for tests: documents are stored as encoded bytes, so the file format is exercised too.
final class InMemoryResultsTransport: ResultsSyncTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: Data] = [:]
    private var observer: (@Sendable () -> Void)?
    var availabilityValue: ResultsSyncAvailability = .available
    /// The signed-in account (tests switch it); nil: none.
    var accountValue: Data? = Data("account-a".utf8)
    /// The next write fails with this error (once).
    var failNextWrite: Error?
    private(set) var writeCount = 0
    private(set) var readCount = 0

    func availability() async -> ResultsSyncAvailability {
        lock.lock(); defer { lock.unlock() }
        return availabilityValue
    }

    func readAll() async throws -> ResultsSyncReadResult {
        lock.lock()
        readCount += 1
        let snapshot = files
        lock.unlock()
        var result = ResultsFolderTransport.decodeAll(snapshot.keys.sorted().map { snapshot[$0]! })
        result.present = Set(snapshot.keys)
        return result
    }

    func removeOwn(named name: String) async throws {
        lock.lock(); defer { lock.unlock() }
        files[name] = nil
    }

    func currentAccount() async -> Data? {
        lock.lock(); defer { lock.unlock() }
        return accountValue
    }

    func write(_ document: ResultsDocument, part: ResultsSyncPart) async throws {
        let data = try ResultsFileCodec.encode(document)
        lock.lock()
        defer { lock.unlock() }
        if let failure = failNextWrite {
            failNextWrite = nil
            throw failure
        }
        writeCount += 1
        files[part.fileName(device: document.device)] = data
    }

    func startObserving(_ onChange: @escaping @Sendable () -> Void) {
        lock.lock(); defer { lock.unlock() }
        observer = onChange
    }

    func stopObserving() {
        lock.lock(); defer { lock.unlock() }
        observer = nil
    }

    // MARK: Tests

    /// Puts another device's file in place and tells the observer, as a sync service would.
    func receive(_ data: Data, named name: String, notify: Bool = true) {
        lock.lock()
        files[name] = data
        let observer = notify ? self.observer : nil
        lock.unlock()
        observer?()
    }

    /// Removes a file, as clearing iCloud storage would.
    func delete(named name: String) {
        lock.lock(); defer { lock.unlock() }
        files[name] = nil
    }

    func data(named name: String) -> Data? {
        lock.lock(); defer { lock.unlock() }
        return files[name]
    }

    var fileNames: [String] {
        lock.lock(); defer { lock.unlock() }
        return files.keys.sorted()
    }

    var isObserving: Bool {
        lock.lock(); defer { lock.unlock() }
        return observer != nil
    }
}

/// Documents as files in one folder: the format manual sharing uses, and a stand-in for a synced folder.
/// Writes are atomic (a reader sees the old file or the new one).
final class ResultsFolderTransport: ResultsSyncTransport, @unchecked Sendable {
    let folder: URL

    init(folder: URL) {
        self.folder = folder
    }

    func availability() async -> ResultsSyncAvailability { .available }

    func readAll() async throws -> ResultsSyncReadResult {
        let names = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let files = names.filter { $0.pathExtension == ResultsFileCodec.fileExtension }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var result = Self.decodeAll(files.compactMap { try? Data(contentsOf: $0) })
        result.present = Set(files.map(\.lastPathComponent))
        return result
    }

    func removeOwn(named name: String) async throws {
        let url = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    func write(_ document: ResultsDocument, part: ResultsSyncPart) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try ResultsFileCodec.encode(document)
        try data.write(to: folder.appendingPathComponent(part.fileName(device: document.device)), options: .atomic)
    }

    func startObserving(_ onChange: @escaping @Sendable () -> Void) {}
    func stopObserving() {}

    static func decodeAll(_ blobs: [Data]) -> ResultsSyncReadResult {
        var result = ResultsSyncReadResult()
        for data in blobs {
            do {
                result.documents.append(try ResultsFileCodec.decode(data))
            } catch ResultsFileCodec.ReadError.newerVersion {
                result.newer += 1
            } catch {
                result.unreadable += 1
            }
        }
        return result
    }
}
