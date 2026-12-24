import Foundation

/// Reads and writes the Photos index file (`records.json`) a batch of records at a time.
///
/// The file is one JSON array of `LibraryAssetRecord`, the same bytes a `JSONEncoder` with sorted keys makes for
/// the whole array. Files written before this change (one plain `JSONEncoder` pass, whose key order is not
/// fixed: on newer systems it changes from one encode to the next) hold the same values and read the same. What changed is the memory used: encoding or
/// decoding the whole array at once built a tree of every value of every record (several hundred bytes per
/// record, beside the records themselves and the file's bytes), which on a library of hundreds of thousands
/// of items was hundreds of MB at once and could fail to allocate. Here only `batchSize` records are encoded or
/// decoded at a time.
enum LibraryIndexFile {
    static let batchSize = 2_000

    enum FileError: Error { case notAnArray, unterminated }

    // MARK: Writing

    /// Writes `records` to `url` atomically: a temporary file next to it, flushed to disk, then moved over it.
    /// The index is replaced only after every byte was written; on any failure (or a crash part-way) the old
    /// file stays and the temporary one is removed (now, or by the next write).
    static func write(_ records: [LibraryAssetRecord], to url: URL, batchSize: Int = batchSize) throws {
        let folder = url.deletingLastPathComponent()
        let prefix = ".\(url.lastPathComponent)."
        removeLeftovers(in: folder, prefix: prefix)
        let temporary = folder.appendingPathComponent("\(prefix)\(UUID().uuidString)\(partialSuffix)")
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            let handle = try FileHandle(forWritingTo: temporary)
            do {
                try write(records, batchSize: batchSize) { try handle.write(contentsOf: $0) }
                try handle.synchronize()
            } catch {
                try? handle.close()
                throw error
            }
            try handle.close()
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

    static let partialSuffix = ".partial"

    /// Temporary files of earlier writes that never finished (the app was ended part-way).
    private static func removeLeftovers(in folder: URL, prefix: String) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names where name.hasPrefix(prefix) && name.hasSuffix(partialSuffix) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// The encoder for one batch. Keys are sorted so every batch, and every save of the same records, writes the
    /// same bytes (a plain `JSONEncoder` may order an object's keys differently from one encode to the next).
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    /// The file's bytes, a piece at a time, to `output` (tests compare them with `makeEncoder()`'s for the
    /// whole array).
    static func write(_ records: [LibraryAssetRecord], batchSize: Int = batchSize,
                      output: (Data) throws -> Void) throws {
        let encoder = makeEncoder()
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
    /// Anything `JSONDecoder` would refuse for the whole array is refused here too (an empty element, a comma
    /// before the closing bracket, anything after it). `onBatch(records, bytes)` is told the size of every
    /// batch decoded (tests check that no batch is larger than asked).
    static func read(_ data: Data, batchSize: Int = batchSize,
                     onBatch: (_ records: Int, _ bytes: Int) -> Void = { _, _ in }) throws -> [LibraryAssetRecord] {
        let decoder = JSONDecoder()
        let size = max(1, batchSize)
        return try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [LibraryAssetRecord] in
            let bytes = raw.bindMemory(to: UInt8.self)
            let count = bytes.count
            var index = 0
            func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 }
            while index < count, isSpace(bytes[index]) { index += 1 }
            guard index < count, bytes[index] == UInt8(ascii: "[") else { throw FileError.notAnArray }
            index += 1
            var result: [LibraryAssetRecord] = []
            var batchStart: Int?
            var inBatch = 0
            var depth = 0
            var inString = false
            var escaped = false
            /// An element has started since the last top-level comma (or the opening bracket).
            var elementOpen = false
            var sawComma = false

            func flush(upTo end: Int) throws {
                guard let start = batchStart, end > start else { batchStart = nil; inBatch = 0; return }
                try autoreleasepool {
                    var piece = Data(capacity: end - start + 2)
                    piece.append(UInt8(ascii: "["))
                    piece.append(UnsafeBufferPointer(rebasing: bytes[start..<end]))
                    piece.append(UInt8(ascii: "]"))
                    let decoded = try decoder.decode([LibraryAssetRecord].self, from: piece)
                    onBatch(decoded.count, piece.count)
                    result.append(contentsOf: decoded)
                }
                batchStart = nil
                inBatch = 0
            }

            func startElement() {
                guard !elementOpen else { return }
                elementOpen = true
                if batchStart == nil { batchStart = index }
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
                    startElement()
                    inString = true
                case UInt8(ascii: "{"), UInt8(ascii: "["):
                    startElement()
                    depth += 1
                case UInt8(ascii: "]") where depth == 0:
                    // The end of the whole array: "[]" or "[a,...,z]", nothing but spaces after it.
                    if sawComma && !elementOpen { throw FileError.notAnArray }
                    try flush(upTo: index)
                    index += 1
                    while index < count, isSpace(bytes[index]) { index += 1 }
                    guard index == count else { throw FileError.notAnArray }
                    return result
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    depth -= 1
                    if depth < 0 { throw FileError.notAnArray }
                case UInt8(ascii: ",") where depth == 0:
                    guard elementOpen else { throw FileError.notAnArray }
                    elementOpen = false
                    sawComma = true
                    inBatch += 1
                    if inBatch >= size { try flush(upTo: index) }
                case _ where isSpace(byte):
                    break
                default:
                    // A bare value (a number, true, false, null) at the top level, or inside one.
                    startElement()
                }
                index += 1
            }
            throw FileError.unterminated
        }
    }
}
