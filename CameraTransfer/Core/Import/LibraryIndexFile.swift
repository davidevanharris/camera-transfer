import Foundation

/// Reads and writes the Photos index file (`records.json`) a batch of records at a time.
///
/// The file is one JSON array of `LibraryAssetRecord`, the same bytes `JSONEncoder().encode(records)` makes,
/// so files written before and after this change read the same. What changed is the memory used: encoding or
/// decoding the whole array at once built a tree of every value of every record (several hundred bytes per
/// record, beside the records themselves and the file's bytes), which on a library of hundreds of thousands
/// of items was hundreds of MB at once and could fail to allocate. Here only `batchSize` records are encoded or
/// decoded at a time.
enum LibraryIndexFile {
    static let batchSize = 2_000

    enum FileError: Error { case notAnArray, unterminated }

    // MARK: Writing

    /// Writes `records` to `url` atomically (a temporary file next to it, then moved over it).
    static func write(_ records: [LibraryAssetRecord], to url: URL, batchSize: Int = batchSize) throws {
        let folder = url.deletingLastPathComponent()
        let temporary = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).partial")
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            let handle = try FileHandle(forWritingTo: temporary)
            defer { try? handle.close() }
            try write(records, batchSize: batchSize) { try handle.write(contentsOf: $0) }
            try handle.synchronize()
            try? handle.close()
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    /// The file's bytes, a piece at a time, to `output` (tests compare them with `JSONEncoder`'s).
    static func write(_ records: [LibraryAssetRecord], batchSize: Int = batchSize,
                      output: (Data) throws -> Void) throws {
        let encoder = JSONEncoder()
        let size = max(1, batchSize)
        try output(Data("[".utf8))
        var start = 0
        while start < records.count {
            let end = min(start + size, records.count)
            try autoreleasepool {
                // A batch encoded as an array is "[a,b,c]": its inside goes into the whole array as it is.
                let encoded = try encoder.encode(Array(records[start..<end]))
                var piece = Data()
                piece.reserveCapacity(encoded.count)
                if start > 0 { piece.append(UInt8(ascii: ",")) }
                piece.append(encoded.subdata(in: 1..<(encoded.count - 1)))
                try output(piece)
            }
            start = end
        }
        try output(Data("]".utf8))
    }

    // MARK: Reading

    /// The records in the file at `url` (mapped, not copied, into memory), or nil when there is no file or it
    /// cannot be read.
    static func read(from url: URL, batchSize: Int = batchSize) -> [LibraryAssetRecord]? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return try? read(data, batchSize: batchSize)
    }

    /// Decodes a JSON array of records `batchSize` elements at a time: the array is split at its top-level
    /// commas (strings and nesting are followed), and each run of elements is decoded on its own.
    static func read(_ data: Data, batchSize: Int = batchSize) throws -> [LibraryAssetRecord] {
        let decoder = JSONDecoder()
        let size = max(1, batchSize)
        return try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [LibraryAssetRecord] in
            let bytes = raw.bindMemory(to: UInt8.self)
            let count = bytes.count
            var index = 0
            func skipSpace() {
                while index < count, bytes[index] == 0x20 || bytes[index] == 0x0A || bytes[index] == 0x0D || bytes[index] == 0x09 {
                    index += 1
                }
            }
            skipSpace()
            guard index < count, bytes[index] == UInt8(ascii: "[") else { throw FileError.notAnArray }
            index += 1
            var result: [LibraryAssetRecord] = []
            var batchStart: Int?
            var inBatch = 0
            var depth = 0
            var inString = false
            var escaped = false
            var elementOpen = false

            func flush(upTo end: Int) throws {
                guard let start = batchStart, end > start else { batchStart = nil; inBatch = 0; return }
                try autoreleasepool {
                    var piece = Data(capacity: end - start + 2)
                    piece.append(UInt8(ascii: "["))
                    piece.append(UnsafeBufferPointer(rebasing: bytes[start..<end]))
                    piece.append(UInt8(ascii: "]"))
                    result.append(contentsOf: try decoder.decode([LibraryAssetRecord].self, from: piece))
                }
                batchStart = nil
                inBatch = 0
            }

            while index < count {
                let byte = bytes[index]
                if inString {
                    if escaped { escaped = false } else if byte == UInt8(ascii: "\\") { escaped = true } else if byte == UInt8(ascii: "\"") { inString = false }
                    index += 1
                    continue
                }
                switch byte {
                case UInt8(ascii: "\""):
                    inString = true
                    if !elementOpen { elementOpen = true; if batchStart == nil { batchStart = index } }
                case UInt8(ascii: "{"), UInt8(ascii: "["):
                    if !elementOpen { elementOpen = true; if batchStart == nil { batchStart = index } }
                    depth += 1
                case UInt8(ascii: "}"):
                    depth -= 1
                case UInt8(ascii: "]") where depth == 0:
                    // The end of the whole array.
                    try flush(upTo: index)
                    return result
                case UInt8(ascii: "]"):
                    depth -= 1
                case UInt8(ascii: ",") where depth == 0:
                    elementOpen = false
                    inBatch += 1
                    if inBatch >= size { try flush(upTo: index) }
                case 0x20, 0x0A, 0x0D, 0x09:
                    break
                default:
                    // A bare value (a number, true, false, null) at the top level.
                    if !elementOpen { elementOpen = true; if batchStart == nil { batchStart = index } }
                }
                if depth < 0 { throw FileError.notAnArray }
                index += 1
            }
            throw FileError.unterminated
        }
    }
}
