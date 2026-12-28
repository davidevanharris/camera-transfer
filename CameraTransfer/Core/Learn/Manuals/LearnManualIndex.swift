import Foundation
import PDFKit

// A small text index per manual, made once when the manual is added, so search is instant even in a
// 500-page manual. It lives next to the manuals (Manuals/Index): <id>.txt holds one line per page
// (page number, a heading guess, the search key and the cleaned text), <id>.json the page count and the
// PDF's own contents list. It is built page by page: the whole text of a manual is never in memory.
// The index can always be made again from the PDF, so it is left out of device backups.

/// What the index knows about a manual besides its pages' text.
struct LearnManualIndexMeta: Codable, Equatable, Sendable {
    static let currentVersion = 1

    struct OutlineEntry: Codable, Equatable, Sendable {
        var title: String
        /// 0-based.
        var page: Int
        var depth: Int
    }

    var version: Int
    var pageCount: Int
    /// The PDF's own table of contents, flattened (empty when the PDF has none).
    var outline: [OutlineEntry]
    /// First lines that read like headings, for a contents list when there is no outline (page, title).
    var headings: [OutlineEntry]
    var pagesWithText: Int
    var built: Date
}

/// Where the indexes are, and their files.
struct LearnManualIndexStore: Sendable {
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    func textURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).txt") }
    func metaURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).json") }
    func partialURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).txt.partial") }

    /// True when the index of the manual is complete and of the current version.
    func isReady(_ id: UUID) -> Bool {
        guard let meta = meta(id), meta.version == LearnManualIndexMeta.currentVersion else { return false }
        return FileManager.default.fileExists(atPath: textURL(id).path)
    }

    func meta(_ id: UUID) -> LearnManualIndexMeta? {
        guard let data = try? Data(contentsOf: metaURL(id)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(LearnManualIndexMeta.self, from: data)
    }

    /// Bytes the index of a manual takes.
    func size(_ id: UUID) -> Int64 {
        [textURL(id), metaURL(id), partialURL(id)].reduce(Int64(0)) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    func remove(_ id: UUID) {
        for url in [textURL(id), metaURL(id), partialURL(id)] { try? FileManager.default.removeItem(at: url) }
    }

    /// Removes indexes of manuals that are gone, and any unfinished index (a build that was stopped).
    func removeLeftovers(keeping ids: Set<UUID>) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names {
            let base = name.components(separatedBy: ".").first ?? ""
            // An index still being built is not a leftover (the Manuals screen tidies each time it shows).
            let unfinished = name.hasSuffix(".partial") && !Self.isBuilding(directory.appendingPathComponent(name))
            let orphan = UUID(uuidString: base).map { !ids.contains($0) } ?? false
            if unfinished || orphan {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            }
        }
    }

    /// Partial files of builds running now, in any store value (the store is a plain value; builds and
    /// tidying run on different tasks).
    private static let buildingLock = NSLock()
    nonisolated(unsafe) private static var building: Set<String> = []

    static func isBuilding(_ partial: URL) -> Bool {
        buildingLock.lock()
        defer { buildingLock.unlock() }
        return building.contains(partial.standardizedFileURL.path)
    }

    private static func setBuilding(_ partial: URL, _ on: Bool) {
        buildingLock.lock()
        defer { buildingLock.unlock() }
        if on { building.insert(partial.standardizedFileURL.path) } else { building.remove(partial.standardizedFileURL.path) }
    }

    func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    // MARK: Writing

    enum BuildError: LocalizedError, Equatable {
        case unreadable
        case locked

        var errorDescription: String? {
            switch self {
            case .unreadable: return "The manual could not be read to make it searchable."
            case .locked: return "The manual is protected with a password, so it can't be searched."
            }
        }
    }

    /// Opens a fresh copy of the PDF every so many pages, so PDFKit's cached pages are let go.
    static let pagesPerOpen = 25

    /// Builds the index of the PDF at `pdf`, page by page. `progress` gets (pages done, page count).
    /// Throws `CancellationError` when the task is cancelled (nothing is left behind).
    func build(_ id: UUID, pdf: URL, progress: (Int, Int) -> Void = { _, _ in }) throws {
        try prepareDirectory()
        let partial = partialURL(id)
        Self.setBuilding(partial, true)
        defer { Self.setBuilding(partial, false) }
        try? FileManager.default.removeItem(at: partial)
        guard FileManager.default.createFile(atPath: partial.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: partial) else { throw BuildError.unreadable }
        var finished = false
        defer {
            try? handle.close()
            if !finished { try? FileManager.default.removeItem(at: partial) }
        }
        guard let first = PDFDocument(url: pdf), first.pageCount > 0 else { throw BuildError.unreadable }
        if first.isLocked { throw BuildError.locked }
        let pageCount = first.pageCount
        let outline = Self.outline(of: first)
        var headings: [LearnManualIndexMeta.OutlineEntry] = []
        var lastHeadingKey = ""
        var withText = 0
        var document: PDFDocument? = first
        var buffer = Data()
        buffer.reserveCapacity(256 * 1024)
        try handle.write(contentsOf: Data("{\"v\":\(LearnManualIndexMeta.currentVersion),\"pages\":\(pageCount)}\n".utf8))
        for index in 0..<pageCount {
            try Task.checkCancellation()
            if index > 0 && index % Self.pagesPerOpen == 0 {
                document = nil
                document = PDFDocument(url: pdf)
            }
            autoreleasepool {
                let raw = document?.page(at: index)?.string ?? ""
                let display = LearnManualText.clean(raw)
                if !display.isEmpty { withText += 1 }
                let key = LearnManualText.key(display)
                var heading = ""
                if let guess = LearnManualText.headingGuess(raw) {
                    let guessKey = LearnManualText.queryKey(guess)
                    // Running headers repeat on every page: keep a heading only when it changes.
                    if guessKey != lastHeadingKey, !guessKey.allSatisfy({ $0.isNumber || $0 == " " }) {
                        heading = guess
                        headings.append(.init(title: guess, page: index, depth: 0))
                    }
                    lastHeadingKey = guessKey
                }
                let line = "\(index)\t\(heading)\t\(key)\t\(display)\n"
                buffer.append(Data(line.utf8))
            }
            if buffer.count > 192 * 1024 {
                try handle.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
            }
            progress(index + 1, pageCount)
        }
        try handle.write(contentsOf: buffer)
        try handle.close()
        try Task.checkCancellation()
        // Too many headings means they are not headings (each page starts with body text).
        if headings.count > max(40, pageCount / 2) { headings = [] }
        let meta = LearnManualIndexMeta(version: LearnManualIndexMeta.currentVersion, pageCount: pageCount, outline: outline,
                                        headings: headings, pagesWithText: withText, built: Date())
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try? FileManager.default.removeItem(at: textURL(id))
        try FileManager.default.moveItem(at: partial, to: textURL(id))
        try encoder.encode(meta).write(to: metaURL(id), options: .atomic)
        finished = true
    }

    /// Outline levels read; a damaged PDF's deeper (or looping) outline stops here instead of the stack.
    static let outlineDepthLimit = 32

    /// The PDF's outline, flattened (at most 2000 entries, `outlineDepthLimit` levels and 20,000 nodes visited).
    static func outline(of document: PDFDocument) -> [LearnManualIndexMeta.OutlineEntry] {
        guard let root = document.outlineRoot else { return [] }
        var result: [LearnManualIndexMeta.OutlineEntry] = []
        var visited = 0
        func walk(_ node: PDFOutline, depth: Int) {
            guard depth < outlineDepthLimit else { return }
            for index in 0..<node.numberOfChildren {
                visited += 1
                guard result.count < 2000, visited <= 20_000 else { return }
                guard let child = node.child(at: index) else { continue }
                let page = (child.destination?.page ?? (child.action as? PDFActionGoTo)?.destination.page).map { document.index(for: $0) }
                let title = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if let page, page >= 0, page < document.pageCount, !title.isEmpty {
                    result.append(.init(title: String(title.prefix(200)), page: page, depth: depth))
                }
                walk(child, depth: depth + 1)
            }
        }
        walk(root, depth: 0)
        return result
    }

    // MARK: Reading

    /// One page line of the index.
    struct PageLine {
        var page: Int
        var heading: Substring
        var key: Substring
        var display: Substring
    }

    /// Calls `body` with each page line of the index, read in chunks (stop by returning false).
    func forEachPage(_ id: UUID, _ body: (PageLine) -> Bool) {
        guard let handle = try? FileHandle(forReadingFrom: textURL(id)) else { return }
        defer { try? handle.close() }
        var pending = Data()
        var isHeader = true
        func handleLine(_ data: Data) -> Bool {
            if isHeader { isHeader = false; return true }
            guard let line = String(data: data, encoding: .utf8) else { return true }
            let parts = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count == 4, let page = Int(parts[0]) else { return true }
            return body(PageLine(page: page, heading: parts[1], key: parts[2], display: parts[3]))
        }
        while true {
            let chunk = (try? handle.read(upToCount: 256 * 1024)) ?? nil
            guard let chunk, !chunk.isEmpty else { break }
            pending.append(chunk)
            var start = pending.startIndex
            while let newline = pending[start...].firstIndex(of: 0x0A) {
                if !handleLine(pending[start..<newline]) { return }
                start = pending.index(after: newline)
            }
            pending = Data(pending[start...])
        }
        if !pending.isEmpty { _ = handleLine(pending) }
    }

    /// The cleaned text of one page (nil when the index has no such page).
    func text(_ id: UUID, page: Int) -> String? {
        var found: String?
        forEachPage(id) { line in
            if line.page == page { found = String(line.display); return false }
            return true
        }
        return found
    }
}
