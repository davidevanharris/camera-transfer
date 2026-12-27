import Foundation

// Results sync: where documents are kept between devices. Each device writes only its own documents, named
// by its random install ID and a part ("<id>-marks", "<id>-analysis"), so two devices never write the same
// file and there is nothing to conflict. Reading returns every device's documents; the caller merges them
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
}

/// Whether a transport can be used now, in words for Settings.
enum ResultsSyncAvailability: Equatable, Sendable {
    case available
    case unavailable(String)
}

/// The parts of a device's results, written separately: marks change often and are small; analyses are
/// large and are written less often (see ResultsSyncCoordinator).
enum ResultsSyncPart: String, CaseIterable, Sendable {
    case marks
    case analysis

    /// The part's share of a document.
    func slice(of document: ResultsDocument) -> ResultsDocument {
        var part = ResultsDocument(device: document.device)
        switch self {
        case .marks:
            part.decisions = document.decisions
            part.bestDays = document.bestDays
            part.sessions = document.sessions
        case .analysis:
            part.analyses = document.analyses
        }
        return part
    }

    /// "<install id>-marks.photoresults".
    func fileName(device: String) -> String {
        "\(device)-\(rawValue).\(ResultsFileCodec.fileExtension)"
    }
}

protocol ResultsSyncTransport: AnyObject, Sendable {
    /// Whether it can be used now (iCloud signed out, for example).
    func availability() async -> ResultsSyncAvailability
    /// Every device's documents that can be read now.
    func readAll() async throws -> ResultsSyncReadResult
    /// Writes one part of this device's results (replacing the earlier version of that part).
    func write(_ document: ResultsDocument, part: ResultsSyncPart) async throws
    /// `onChange` runs (on any thread) when another device's documents may have changed.
    func startObserving(_ onChange: @escaping @Sendable () -> Void)
    func stopObserving()
}

/// Kept in memory, for tests: documents are stored as encoded bytes, so the file format is exercised too.
final class InMemoryResultsTransport: ResultsSyncTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: Data] = [:]
    private var observer: (@Sendable () -> Void)?
    var availabilityValue: ResultsSyncAvailability = .available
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
        return ResultsFolderTransport.decodeAll(snapshot.values.map { $0 })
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
        let blobs = names.filter { $0.pathExtension == ResultsFileCodec.fileExtension }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { try? Data(contentsOf: $0) }
        return Self.decodeAll(blobs)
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
