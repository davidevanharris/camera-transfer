import Compression
import CryptoKit
import Foundation

// Results sync: how photos are named in a results document, what of an analysis may leave the device, and
// how a document is written to bytes. Pure and unit-tested (ResultsPrivacyTests).

/// The name of a photo in a results document: a one-way hash (SHA-256, cut to 128 bits) of what identifies
/// the photo on every device, so the document holds no file name, capture time or Photos identifier.
///
/// - A file (card, folder, this app's Library) is identified by its `CullContentID` (name, capture time and
///   size): the same file has the same key on every device. Key text "F" + hash.
/// - A Photos asset has a different local identifier on each device; the identifier Photos keeps the same
///   across a person's devices (an iCloud Photos library) is used instead, when there is one. Key "C" + hash.
enum ResultsPhotoKey {
    /// Fixed text mixed into every hash, so these keys match nothing else that hashes the same text.
    static let domain = "photo-super-app results v1|"

    static func hash(_ text: String) -> String {
        let digest = SHA256.hash(data: Data((domain + text).utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// For a file's `CullContentID` ("F|NAME|capture|size"); nil for Photos ids and for anything else.
    static func file(_ id: CullContentID) -> String? {
        guard id.rawValue.hasPrefix("F|") else { return nil }
        return "F" + hash(id.rawValue)
    }

    /// For the identifier a Photos asset has on every device of the library.
    static func photos(sharedIdentifier: String) -> String? {
        guard !sharedIdentifier.isEmpty else { return nil }
        return "C" + hash("C|" + sharedIdentifier)
    }

    /// Hash of a past cull's identity ("photos|day|2026-12-20").
    static func session(_ id: String) -> String { "S" + hash("S|" + id) }

    /// Looks like a key this version writes (32 hex digits after one letter).
    static func isKey(_ text: String) -> Bool {
        guard text.count == 33, let first = text.first, "FCS".contains(first) else { return false }
        return text.dropFirst().allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
}

/// What of a saved analysis goes into a results document.
enum ResultsAnalysisCodec {
    /// An analysis that saw people (faces, bodies, a person as the subject) is not shared at all: the other
    /// device analyses that photo itself. Others go without timing details and person checks.
    static func shareable(_ analysis: FrameAnalysis) -> FrameAnalysis? {
        if analysis.faceCount > 0 || !(analysis.faces ?? []).isEmpty || !(analysis.humanBodies ?? []).isEmpty
            || analysis.faceQuality != nil || analysis.kind?.kind == .person {
            return nil
        }
        var copy = analysis
        copy.assessorMillis = nil
        copy.human = nil
        copy.faces = nil
        copy.humanBodies = nil
        return copy
    }

    /// JSON text with sorted keys (the same result gives the same text on every device).
    static func encode(_ analysis: FrameAnalysis) -> String? {
        let encoder = CullAnalysisCache.makeEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(analysis) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Nil when this version cannot read it (a later format, or damaged).
    static func decode(_ json: String) -> FrameAnalysis? {
        try? CullAnalysisCache.makeDecoder().decode(FrameAnalysis.self, from: Data(json.utf8))
    }

    static func entry(_ analysis: FrameAnalysis, by device: String) -> ResultsAnalysisEntry? {
        guard let shared = shareable(analysis), let json = encode(shared) else { return nil }
        return ResultsAnalysisEntry(version: shared.version, detector: shared.subjectDetector?.rawValue ?? "", by: device, json: json)
    }
}

/// A results document as bytes: a short header and the JSON compressed (LZFSE). Plain JSON is read too.
enum ResultsFileCodec {
    static let fileExtension = "photoresults"
    static let contentType = "com.davidharris.CameraTransfer.results"
    static let magic = Data("PSARESULTS1\n".utf8)

    enum ReadError: Error, Equatable {
        /// Not a results document (another file, or damaged).
        case unreadable
        /// Written by a newer version of the app, in a format this version does not know.
        case newerVersion(Int)
    }

    static func encodeJSON(_ document: ResultsDocument) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(document)
    }

    static func encode(_ document: ResultsDocument) throws -> Data {
        let json = try encodeJSON(document)
        let compressed = try (json as NSData).compressed(using: .lzfse) as Data
        return magic + compressed
    }

    /// The largest results file read (a phone with every photo analysed writes far less), and the largest
    /// document it may inflate to: a damaged or hostile file never fills the memory.
    static let maxFileBytes = 128 << 20
    static let maxJSONBytes = 512 << 20
    /// Times more than this far ahead of this device's clock are not believed (a damaged file, or a clock
    /// set years ahead): such an entry would win over every later mark for ever. A device whose clock is a
    /// few days off still syncs.
    static let maxFutureMillis: Int64 = 30 * 24 * 3600 * 1000

    /// Never throws anything but `ReadError`, never crashes on odd bytes.
    static func decode(_ data: Data, maxJSONBytes: Int = ResultsFileCodec.maxJSONBytes, now: Date = Date()) throws -> ResultsDocument {
        guard data.count <= maxFileBytes else { throw ReadError.unreadable }
        var json = data
        if data.starts(with: magic) {
            guard let inflated = inflate(data.dropFirst(magic.count), limit: maxJSONBytes) else { throw ReadError.unreadable }
            json = inflated
        } else if data.count > maxJSONBytes {
            throw ReadError.unreadable
        }
        struct Header: Decodable {
            var format: String
            var version: Int
        }
        guard let header = try? JSONDecoder().decode(Header.self, from: json), header.format == ResultsDocument.formatName else {
            throw ReadError.unreadable
        }
        guard header.version <= ResultsDocument.currentVersion else { throw ReadError.newerVersion(header.version) }
        guard var document = try? JSONDecoder().decode(ResultsDocument.self, from: json) else { throw ReadError.unreadable }
        document = sanitized(document, now: now)
        return document
    }

    /// LZFSE data inflated, or nil when it is damaged or would inflate past `limit` bytes. Streams in pieces,
    /// so a small file that inflates to gigabytes stops at the limit instead of filling the memory.
    static func inflate(_ compressed: Data, limit: Int) -> Data? {
        guard !compressed.isEmpty else { return nil }
        let chunk = 1 << 20
        let destination = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { destination.deallocate() }
        var stream = compression_stream(dst_ptr: destination, dst_size: 0, src_ptr: UnsafePointer(destination), src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_LZFSE) == COMPRESSION_STATUS_OK else { return nil }
        defer { compression_stream_destroy(&stream) }
        var output = Data()
        let source = Data(compressed)
        return source.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Data? in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            stream.src_ptr = base
            stream.src_size = raw.count
            while true {
                let sourceLeft = stream.src_size
                stream.dst_ptr = destination
                stream.dst_size = chunk
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunk - stream.dst_size
                if produced > 0 {
                    guard output.count + produced <= limit else { return nil }
                    output.append(destination, count: produced)
                }
                switch status {
                case COMPRESSION_STATUS_END: return output
                case COMPRESSION_STATUS_OK:
                    // No progress at all: damaged (never loops for ever).
                    if produced == 0 && stream.src_size == sourceLeft { return nil }
                default: return nil
                }
            }
        }
    }

    /// Drops entries whose key is not one this version writes (never trusts a key to be a hash), and entries
    /// with a time before 1970 or far in the future (`maxFutureMillis`).
    static func sanitized(_ document: ResultsDocument, now: Date = Date()) -> ResultsDocument {
        let latest = ResultsTime.millis(now) + maxFutureMillis
        func believable(_ time: Int64) -> Bool { time >= 0 && time <= latest }
        var copy = document
        copy.decisions = copy.decisions.filter { ResultsPhotoKey.isKey($0.key) && believable($0.value.at) }
        copy.analyses = copy.analyses.filter { ResultsPhotoKey.isKey(ResultsAnalysisEntry.photo(ofSlot: $0.key)) }
        copy.bestDays = copy.bestDays.filter { BestDayKey(text: $0.key) != nil && believable($0.value.ranAt) }
        copy.sessions = copy.sessions.filter { ResultsPhotoKey.isKey($0.key) && believable($0.value.lastOpened) }
        return copy
    }
}

/// A random ID made once per install, naming this device's document. Never a device name.
///
/// Kept in a file excluded from backups, not in the app's settings: settings travel in a backup, so a new
/// phone restored from the old one's backup would otherwise write under the old phone's ID, and two devices
/// writing the same documents overwrite each other's results.
enum ResultsInstallID {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: String?
    /// The one ID used in this run while the stored one cannot be read (never saved; see `isProvisional`).
    nonisolated(unsafe) private static var provisional: String?

    static var fileURL: URL { ResultsDecisionLedger.directory.appendingPathComponent("install-id") }

    static func current() -> String {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let found = lookUp(at: fileURL)
        // An ID that could not be read is used for now only: the stored one is read again next time. The same one
        // for the whole run, so what is made meanwhile agrees.
        guard found.stored else {
            if let provisional { return provisional }
            provisional = found.id
            return found.id
        }
        cached = found.id
        return found.id
    }

    /// Whether `id` is this run's stand-in for an install ID that could not be read: nothing is read from or written
    /// to other devices under it (they would take this device for a new one).
    static func isProvisional(_ id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return provisional == id
    }

    /// The ID stored at `url`, made (and stored, excluded from backups) when there is none.
    static func current(at url: URL) -> String {
        lookUp(at: url).id
    }

    /// `stored`: false when the file is there but could not be read (a phone locked since it started): a new ID
    /// then is for this moment only and is never written over the real one, which would make this device a
    /// second device to every other one.
    static func lookUp(at url: URL) -> (id: String, stored: Bool) {
        let data: Data
        switch ChangeLog.readSnapshot(url) {
        case .data(let contents): data = contents
        case .unreadable: return (UUID().uuidString.lowercased(), false)
        case .missing: data = Data()
        }
        if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           UUID(uuidString: text) != nil {
            return (text.lowercased(), true)
        }
        let made = UUID().uuidString.lowercased()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(made.utf8).write(to: url, options: .atomic)
        var stored = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? stored.setResourceValues(values)
        return (made, true)
    }
}
