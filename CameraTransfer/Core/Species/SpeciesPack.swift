import Foundation
import CryptoKit

// The model container ("CTPACK01"), the format written by tools/species-id/pack.py:
//   8 bytes magic, 8 bytes header length (little endian), the header (JSON: entries with path, size, sha256, and
//   an id), then the files' bytes in the order of the entries.
// The app bundles ONE plain file in this format. A plain file is copied into the app byte for byte, so it is
// identical from build to build (an .mlpackage in the target would be compiled by Xcode, and that output can
// differ between Xcode versions). On the device it is unpacked once, compiled once and the compiled copy is kept
// in Application Support under the pack's id (SpeciesModelStore). Reading is streamed in blocks: the whole
// file is never held in memory.

struct SpeciesPackEntry: Codable, Equatable, Sendable {
    var path: String
    var sha256: String
    var size: Int
}

struct SpeciesPackHeader: Codable, Equatable, Sendable {
    var entries: [SpeciesPackEntry]
    var id: String
}

enum SpeciesPackError: Error, Equatable {
    case notAPack
    case truncated
    case unsafePath(String)
    case checksum(String)
    case idMismatch
    case cannotWrite
}

enum SpeciesPack {
    static let magic = Data("CTPACK01".utf8)
    private static let block = 4 << 20

    static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    /// The id: SHA-256 over the lines "path TAB size TAB sha256 LF" of the entries, in order.
    static func packID(_ entries: [SpeciesPackEntry]) -> String {
        let text = entries.map { "\($0.path)\t\($0.size)\t\($0.sha256)\n" }.joined()
        return hex(SHA256.hash(data: Data(text.utf8)))
    }

    /// Builds a pack in memory (used by the tests; the real one is made by the conversion tool).
    static func make(files: [(path: String, data: Data)]) -> Data {
        let sorted = files.sorted { $0.path < $1.path }
        let entries = sorted.map { SpeciesPackEntry(path: $0.path, sha256: hex(SHA256.hash(data: $0.data)), size: $0.data.count) }
        let header = SpeciesPackHeader(entries: entries, id: packID(entries))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = (try? encoder.encode(header)) ?? Data()
        var length = UInt64(json.count).littleEndian
        var out = magic
        withUnsafeBytes(of: &length) { out.append(contentsOf: $0) }
        out.append(json)
        for file in sorted { out.append(file.data) }
        return out
    }

    /// Reads and checks the header; returns it with the offset of the first file.
    static func readHeader(_ handle: FileHandle) throws -> (header: SpeciesPackHeader, payloadOffset: UInt64) {
        guard let start = try handle.read(upToCount: 16), start.count == 16, start.prefix(8) == magic else { throw SpeciesPackError.notAPack }
        var length: UInt64 = 0
        for (i, byte) in start.suffix(8).enumerated() { length |= UInt64(byte) << UInt64(8 * i) }
        guard length > 0, length < 64 << 20, let json = try handle.read(upToCount: Int(length)), json.count == Int(length) else {
            throw SpeciesPackError.truncated
        }
        guard let header = try? JSONDecoder().decode(SpeciesPackHeader.self, from: json) else { throw SpeciesPackError.notAPack }
        guard packID(header.entries) == header.id else { throw SpeciesPackError.idMismatch }
        return (header, 16 + length)
    }

    /// The id of the pack file (reads only the header).
    static func id(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try readHeader(handle).header.id
    }

    /// Writes every file of the pack under `directory`, checking each file's SHA-256 as it is written.
    @discardableResult
    static func unpack(at url: URL, to directory: URL) throws -> SpeciesPackHeader {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let (header, _) = try readHeader(handle)
        let fileManager = FileManager.default
        for entry in header.entries {
            let parts = entry.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            if entry.path.hasPrefix("/") || parts.contains("..") || parts.contains("") { throw SpeciesPackError.unsafePath(entry.path) }
            let destination = parts.reduce(directory) { $0.appendingPathComponent($1) }
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard fileManager.createFile(atPath: destination.path, contents: nil) else { throw SpeciesPackError.cannotWrite }
            let out = try FileHandle(forWritingTo: destination)
            defer { try? out.close() }
            var hasher = SHA256()
            var left = entry.size
            while left > 0 {
                try autoreleasepool {
                    guard let data = try handle.read(upToCount: min(left, block)), !data.isEmpty else { throw SpeciesPackError.truncated }
                    hasher.update(data: data)
                    try out.write(contentsOf: data)
                    left -= data.count
                }
            }
            if hex(hasher.finalize()) != entry.sha256 { throw SpeciesPackError.checksum(entry.path) }
        }
        return header
    }
}
