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

    /// Never throws anything but `ReadError`, never crashes on odd bytes.
    static func decode(_ data: Data) throws -> ResultsDocument {
        var json = data
        if data.starts(with: magic) {
            let body = data.dropFirst(magic.count)
            guard let inflated = try? (Data(body) as NSData).decompressed(using: .lzfse) as Data else { throw ReadError.unreadable }
            json = inflated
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
        document = sanitized(document)
        return document
    }

    /// Drops entries whose key is not one this version writes (never trusts a key to be a hash).
    static func sanitized(_ document: ResultsDocument) -> ResultsDocument {
        var copy = document
        copy.decisions = copy.decisions.filter { ResultsPhotoKey.isKey($0.key) }
        copy.analyses = copy.analyses.filter { ResultsPhotoKey.isKey(ResultsAnalysisEntry.photo(ofSlot: $0.key)) }
        copy.bestDays = copy.bestDays.filter { BestDayKey(text: $0.key) != nil }
        copy.sessions = copy.sessions.filter { ResultsPhotoKey.isKey($0.key) }
        return copy
    }
}

/// A random ID made once per install, naming this device's document. Never a device name.
enum ResultsInstallID {
    static let key = "resultsSync.installID"

    static func current(_ defaults: UserDefaults = .standard) -> String {
        if let existing = defaults.string(forKey: key), !existing.isEmpty { return existing }
        let made = UUID().uuidString.lowercased()
        defaults.set(made, forKey: key)
        return made
    }
}
