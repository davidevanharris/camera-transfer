import Foundation
import PDFKit
import CryptoKit

// Camera manuals you add yourself. The app never fetches a manual (it never goes online) and none is
// bundled (manuals belong to their makers): "Add Manual…" copies a PDF you pick in Files into
// Application Support/Manuals and remembers which camera it is for, suggested from the PDF's title and
// first pages and confirmed by you. Each manual also gets a small text index (Manuals/Index, see
// LearnManualIndexStore) so search is instant.
//
// Backups: the manuals folder keeps the system default, so the PDFs are in the device's backup like the
// rest of Application Support; the indexes are left out of it (they are made again from the PDFs).

struct LearnManual: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    /// The copy's file name inside the Manuals folder.
    var fileName: String
    var title: String
    var cameraKey: String?
    var cameraName: String?
    var added: Date
    var pageCount: Int
    var size: Int64
    /// 0-based page last open in the reader.
    var lastPage = 0
    /// 0-based pages, ascending.
    var bookmarks: [Int] = []
    /// SHA-256 of the file, to notice the same manual added twice (nil for manuals added before it was kept).
    var contentHash: String?
    /// Names you gave bookmarks, by 0-based page ("112": "Pro Capture").
    var bookmarkTitles: [String: String]?

    var displayCamera: String { cameraName ?? "No camera chosen" }

    /// The name of the bookmark on a page, if you gave it one.
    func bookmarkTitle(_ page: Int) -> String? {
        bookmarkTitles?[String(page)].flatMap { $0.isEmpty ? nil : $0 }
    }

    enum CodingKeys: String, CodingKey {
        case id, fileName, title, cameraKey, cameraName, added, pageCount, size, lastPage, bookmarks, contentHash, bookmarkTitles
    }

    init(id: UUID, fileName: String, title: String, cameraKey: String?, cameraName: String?, added: Date,
         pageCount: Int, size: Int64, lastPage: Int = 0, bookmarks: [Int] = [], contentHash: String? = nil,
         bookmarkTitles: [String: String]? = nil) {
        self.id = id
        self.fileName = fileName
        self.title = title
        self.cameraKey = cameraKey
        self.cameraName = cameraName
        self.added = added
        self.pageCount = pageCount
        self.size = size
        self.lastPage = lastPage
        self.bookmarks = bookmarks
        self.contentHash = contentHash
        self.bookmarkTitles = bookmarkTitles
    }

    /// Older lists without the newer fields still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        fileName = try c.decode(String.self, forKey: .fileName)
        title = try c.decode(String.self, forKey: .title)
        cameraKey = try c.decodeIfPresent(String.self, forKey: .cameraKey)
        cameraName = try c.decodeIfPresent(String.self, forKey: .cameraName)
        added = try c.decode(Date.self, forKey: .added)
        pageCount = try c.decode(Int.self, forKey: .pageCount)
        size = try c.decode(Int64.self, forKey: .size)
        lastPage = try c.decodeIfPresent(Int.self, forKey: .lastPage) ?? 0
        bookmarks = try c.decodeIfPresent([Int].self, forKey: .bookmarks) ?? []
        contentHash = try c.decodeIfPresent(String.self, forKey: .contentHash)
        bookmarkTitles = try c.decodeIfPresent([String: String].self, forKey: .bookmarkTitles)
    }
}

enum LearnManualError: LocalizedError, Equatable {
    case notPDF
    /// It starts like a PDF but can't be opened (cut short or damaged).
    case damaged
    case locked
    /// The same file is already in the library (its title).
    case duplicate(String)
    case copyFailed(String)

    var errorDescription: String? {
        switch self {
        case .notPDF: return "That file is not a PDF. Choose the manual's PDF file."
        case .damaged: return "That PDF is damaged or was not fully downloaded. Download it again from the maker's support site, then add it."
        case .locked: return "That PDF is protected with a password, so it can't be read or searched here. Download an unprotected copy from the maker's support site."
        case .duplicate(let title): return "This manual is already added, as \u{201C}\(title)\u{201D}."
        case .copyFailed(let reason): return "The manual could not be copied into this app: \(reason)"
        }
    }
}

/// A camera a manual may be for, with the names to look for in its text.
struct LearnManualCandidate: Equatable, Sendable {
    var camera: LearnCamera
    var names: [String]
}

/// Suggests the camera of a manual from its text. Pure.
enum LearnManualMatcher {
    /// Your cameras first (from the profile), then every model the camera catalog knows.
    static func candidates(yourCameras: [LearnCamera], catalog: CameraCatalog? = CameraCatalog.shared) -> [LearnManualCandidate] {
        var result: [LearnManualCandidate] = yourCameras.map { camera in
            let model = camera.key.split(separator: "|", omittingEmptySubsequences: false).last.map(String.init) ?? ""
            return LearnManualCandidate(camera: camera, names: ([camera.name, model] + modelNames(in: camera.name)).filter { !$0.isEmpty })
        }
        var known = Set(yourCameras.map(\.name))
        // The five cameras with guides, with the names their manuals use, even without the catalog.
        for shelf in LearnManualShelf.candidates() {
            if let index = result.firstIndex(where: { CameraGuide.normalized($0.camera.key) == CameraGuide.normalized(shelf.camera.key) }) {
                result[index].names += shelf.names
            } else {
                result.append(shelf)
            }
            known.insert(shelf.camera.name)
        }
        for (brand, model) in catalog?.allModels ?? [] {
            let name = "\(brand.name) \(model.name)"
            guard !known.contains(name) else { continue }
            let exifName = model.exifModels.first ?? model.name
            if result.contains(where: { CameraGuide.normalized($0.camera.key.split(separator: "|").last.map(String.init) ?? "") == CameraGuide.normalized(exifName) }) {
                continue
            }
            let make = brand.exifMakes.first ?? brand.name
            let exifModel = model.exifModels.first ?? model.name
            let camera = LearnCamera(key: "\(make.uppercased())|\(exifModel.uppercased())", name: name,
                                     family: LearnCamera.family(make: make, model: exifModel))
            result.append(LearnManualCandidate(camera: camera, names: [name, model.name] + model.exifModels))
        }
        return result
    }

    /// The model part of a display name, as covers print it: the words from the first one with both letters
    /// and digits ("OM System OM-5 Mark II" -> "OM-5 Mark II"). Empty when no word has both.
    static func modelNames(in name: String) -> [String] {
        let words = name.split(separator: " ")
        guard let start = words.firstIndex(where: { word in word.contains(where: \.isLetter) && word.contains(where: \.isNumber) }),
              start > 0 else { return [] }
        return [words[start...].joined(separator: " ")]
    }

    /// The camera whose name appears in `text`, the most specific (longest) name winning; your own cameras
    /// win ties. nil when none appears.
    static func suggest(text: String, candidates: [LearnManualCandidate]) -> LearnCamera? {
        suggest(pieces: [(text, 1)], candidates: candidates)
    }

    /// The camera named most in weighted pieces of text (the title and file name count more than body
    /// pages). A name inside a longer name that also matched does not count ("OM-5" inside "OM-5 Mark II"),
    /// so a Mark II manual is not taken for the first model; ties go to the longer name, then to your cameras.
    static func suggest(pieces: [(text: String, weight: Double)], candidates: [LearnManualCandidate]) -> LearnCamera? {
        var scores: [Int: (score: Double, length: Int)] = [:]
        for piece in pieces {
            let haystack = " " + normalized(piece.text) + " "
            // Every occurrence of every name: (candidate, start, length).
            var found: [(candidate: Int, start: Int, length: Int)] = []
            for (index, candidate) in candidates.enumerated() {
                for name in Set(candidate.names.map(normalized)) where name.count >= 3 {
                    var searchRange = haystack.startIndex..<haystack.endIndex
                    while let range = haystack.range(of: " " + name + " ", range: searchRange) {
                        let start = haystack.distance(from: haystack.startIndex, to: range.lowerBound)
                        found.append((index, start, name.count + 2))
                        // Names are separated by one space: the next match may start at this one's last space.
                        searchRange = haystack.index(before: range.upperBound)..<haystack.endIndex
                    }
                }
            }
            found.sort { $0.length > $1.length }
            var covered: [Range<Int>] = []
            for occurrence in found {
                let span = occurrence.start..<(occurrence.start + occurrence.length)
                if covered.contains(where: { $0.lowerBound <= span.lowerBound && $0.upperBound >= span.upperBound && $0 != span }) { continue }
                covered.append(span)
                let previous = scores[occurrence.candidate] ?? (0, 0)
                scores[occurrence.candidate] = (previous.score + piece.weight, max(previous.length, occurrence.length))
            }
        }
        let best = scores.max { lhs, rhs in
            if lhs.value.score != rhs.value.score { return lhs.value.score < rhs.value.score }
            if lhs.value.length != rhs.value.length { return lhs.value.length < rhs.value.length }
            return lhs.key > rhs.key
        }
        return best.map { candidates[$0.key].camera }
    }

    /// Upper-case letters and digits, everything else one space ("OM-1 Mark II" -> "OM 1 MARK II").
    static func normalized(_ text: String) -> String {
        var output = ""
        output.reserveCapacity(text.count)
        var lastWasSpace = true
        let folded = text.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
        for scalar in folded.uppercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII {
                output.unicodeScalars.append(scalar)
                lastWasSpace = false
            } else if !lastWasSpace {
                output.append(" ")
                lastWasSpace = true
            }
        }
        return output.trimmingCharacters(in: .whitespaces)
    }
}

/// Full-text search in a manual (PDFKit's own search, on this device).
enum LearnManualSearch {
    struct Hit: Identifiable, Equatable, Sendable {
        var page: Int
        var snippet: String
        var id: String { "\(page)|\(snippet)" }
    }

    static func search(_ document: PDFDocument, for term: String, limit: Int = 200) -> [Hit] {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var hits: [Hit] = []
        for selection in document.findString(trimmed, withOptions: [.caseInsensitive, .diacriticInsensitive]) {
            guard let page = selection.pages.first else { continue }
            let index = document.index(for: page)
            let line = selection.copy() as? PDFSelection
            line?.extendForLineBoundaries()
            let snippet = (line?.string ?? selection.string ?? trimmed)
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            hits.append(Hit(page: index, snippet: String(snippet.prefix(160))))
            if hits.count >= limit { break }
        }
        return hits
    }

    /// The first page that mentions `term`, if any.
    static func firstPage(_ document: PDFDocument, for term: String) -> Int? {
        search(document, for: term, limit: 1).first?.page
    }

    /// The title and the text of the first pages, for the camera suggestion.
    static func identifyingText(_ document: PDFDocument, pages: Int = 3) -> String {
        var parts: [String] = []
        if let title = document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String { parts.append(title) }
        if let subject = document.documentAttributes?[PDFDocumentAttribute.subjectAttribute] as? String { parts.append(subject) }
        for index in 0..<min(pages, document.pageCount) {
            if let text = document.page(at: index)?.string { parts.append(String(text.prefix(4000))) }
        }
        return parts.joined(separator: "\n")
    }
}

/// The manuals you added (Application Support/Manuals: the PDFs and manuals.json).
final class LearnManualLibrary: @unchecked Sendable {
    static let shared = LearnManualLibrary()

    let directory: URL
    private let lock = NSLock()
    private var cache: [LearnManual]?
    /// Entries in manuals.json this build cannot read: written back as they are, and their PDFs are kept.
    private var damaged: [Any] = []
    /// manuals.json exists but is not a list (or can't be read): it is kept aside, never overwritten, and no
    /// PDF is removed as a leftover, since nothing says which ones it named.
    private var unreadable = false

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directory = support.appendingPathComponent("Manuals", isDirectory: true)
        }
    }

    private var indexURL: URL { directory.appendingPathComponent("manuals.json") }

    func manuals() -> [LearnManual] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    func manual(_ id: UUID) -> LearnManual? { manuals().first { $0.id == id } }

    /// The manual for a camera: by its key, or by its name.
    func manual(for camera: LearnCamera) -> LearnManual? {
        let all = manuals()
        return all.first { $0.cameraKey == camera.key } ?? all.first { $0.cameraName == camera.name }
    }

    func fileURL(of manual: LearnManual) -> URL { directory.appendingPathComponent(manual.fileName) }

    /// The manuals' text indexes (Manuals/Index).
    var indexStore: LearnManualIndexStore { LearnManualIndexStore(directory: directory.appendingPathComponent("Index", isDirectory: true)) }

    /// Copies the PDF at `source` into the library. Returns the new manual (no camera yet) and the
    /// suggested camera, for you to confirm. Refuses a file that is not a PDF, is damaged, is locked with a
    /// password, or is already in the library. A file handed to the app by another app (in Documents/Inbox
    /// or a temporary folder) is removed once copied; a file picked in Files is never touched.
    func add(from source: URL, yourCameras: [LearnCamera] = [], catalog: CameraCatalog? = CameraCatalog.shared,
             now: Date = Date()) throws -> (manual: LearnManual, suggestion: LearnCamera?) {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let document = try Self.open(source)
        let hash = Self.sha256(of: source)
        if let hash, let existing = duplicate(ofHash: hash, size: Self.fileSize(source)) {
            Self.removeIfHandedOver(source)
            throw LearnManualError.duplicate(existing.title)
        }
        let id = UUID()
        let fileName = "\(id.uuidString).pdf"
        let destination = directory.appendingPathComponent(fileName)
        Self.setBeingAdded(fileName, true)
        defer { Self.setBeingAdded(fileName, false) }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: destination)
        } catch {
            throw LearnManualError.copyFailed(error.localizedDescription)
        }
        let size = Self.fileSize(destination)
        let attributeTitle = (document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = source.deletingPathExtension().lastPathComponent
        let title = Self.readableTitle(attribute: attributeTitle, fileName: fallback)
        let manual = LearnManual(id: id, fileName: fileName, title: String(title.prefix(120)), cameraKey: nil, cameraName: nil,
                                 added: now, pageCount: document.pageCount, size: size, contentHash: hash)
        let suggestion = Self.suggestCamera(document: document, fileName: fallback, yourCameras: yourCameras, catalog: catalog)
        guard change({ $0.append(manual) }) else {
            try? FileManager.default.removeItem(at: destination)
            throw LearnManualError.copyFailed("the list of manuals in this app could not be read.")
        }
        Self.removeIfHandedOver(source)
        return (manual, suggestion)
    }

    /// PDFs being copied in by `add` now (tidying runs on another task and must leave them alone).
    private static let addingLock = NSLock()
    nonisolated(unsafe) private static var adding: Set<String> = []

    static func isBeingAdded(_ fileName: String) -> Bool {
        addingLock.lock()
        defer { addingLock.unlock() }
        return adding.contains(fileName)
    }

    private static func setBeingAdded(_ fileName: String, _ on: Bool) {
        addingLock.lock()
        defer { addingLock.unlock() }
        if on { adding.insert(fileName) } else { adding.remove(fileName) }
    }

    /// Opens a PDF to add, or says why it can't be added.
    static func open(_ url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else {
            throw looksLikePDF(url) ? LearnManualError.damaged : LearnManualError.notPDF
        }
        if document.isLocked { throw LearnManualError.locked }
        guard document.pageCount > 0 else { throw LearnManualError.damaged }
        return document
    }

    /// True when the file starts with the PDF signature ("%PDF-" within its first kilobyte).
    static func looksLikePDF(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 1024)) ?? nil
        guard let head else { return false }
        return head.range(of: Data("%PDF-".utf8)) != nil
    }

    /// The camera suggested for a manual: its title, subject and file name count five times a body page,
    /// the first page three times.
    static func suggestCamera(document: PDFDocument, fileName: String, yourCameras: [LearnCamera],
                              catalog: CameraCatalog?) -> LearnCamera? {
        var pieces: [(text: String, weight: Double)] = [(fileName, 5)]
        if let title = document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String { pieces.append((title, 5)) }
        if let subject = document.documentAttributes?[PDFDocumentAttribute.subjectAttribute] as? String { pieces.append((subject, 5)) }
        for index in 0..<min(4, document.pageCount) {
            if let text = document.page(at: index)?.string {
                pieces.append((String(text.prefix(4000)), index == 0 ? 3 : 1))
            }
        }
        let candidates = LearnManualMatcher.candidates(yourCameras: yourCameras, catalog: catalog)
        return LearnManualMatcher.suggest(pieces: pieces, candidates: candidates)
    }

    /// The PDF's own title when it reads like one, else the file name ("manual_om3_ENU" -> "manual om3 ENU").
    static func readableTitle(attribute: String?, fileName: String) -> String {
        if let attribute, attribute.count >= 3, attribute.contains(where: \.isLetter),
           !attribute.lowercased().hasSuffix(".indd"), !attribute.lowercased().hasPrefix("untitled"),
           !attribute.lowercased().hasPrefix("microsoft word") {
            return attribute
        }
        let spaced = fileName.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        return spaced.isEmpty ? "Camera manual" : spaced
    }

    static func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    /// SHA-256 of a file, read in 1 MB pieces (nil if it can't be read).
    static func sha256(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk: Data? = autoreleasepool { (try? handle.read(upToCount: 1 << 20)) ?? nil }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The manual already added with this content. Manuals added before hashes were kept are hashed now
    /// when their size matches.
    func duplicate(ofHash hash: String, size: Int64) -> LearnManual? {
        let all = manuals()
        if let match = all.first(where: { $0.contentHash == hash }) { return match }
        for manual in all where manual.contentHash == nil && manual.size == size {
            guard let computed = Self.sha256(of: fileURL(of: manual)) else { continue }
            change { list in
                if let index = list.firstIndex(where: { $0.id == manual.id }) { list[index].contentHash = computed }
            }
            if computed == hash { return manual }
        }
        return nil
    }

    /// A file another app handed over ("Open in", share) or a copy the system made for this app sits in an
    /// inbox folder (Documents/Inbox, or tmp/<app>-Inbox): once copied into the library it is removed, so
    /// nothing is left behind. Files picked in place in Files are elsewhere and are never touched.
    static func removeIfHandedOver(_ url: URL) {
        guard isHandedOver(url) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func isHandedOver(_ url: URL) -> Bool {
        let fm = FileManager.default
        let folder = url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        let temporary = fm.temporaryDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        if folder.lastPathComponent.hasSuffix("-Inbox"), folder.path.hasPrefix(temporary) { return true }
        if let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            let inbox = documents.appendingPathComponent("Inbox").standardizedFileURL.resolvingSymlinksInPath().path
            if folder.path == inbox { return true }
        }
        return false
    }

    /// Bytes the manuals and their indexes take.
    func totalSize() -> Int64 {
        let store = indexStore
        return manuals().reduce(Int64(0)) { total, manual in total + manual.size + store.size(manual.id) }
    }

    /// Removes what nothing points to: PDFs in the folder that no manual names (an add that stopped half
    /// way), indexes of removed manuals, and unfinished indexes.
    func removeLeftovers() {
        let all = manuals()
        lock.lock()
        let unknown = unreadable
        let damagedNames = damaged.compactMap { ($0 as? [String: Any])?["fileName"] as? String }
        let damagedIDs = damagedNames.compactMap { UUID(uuidString: String($0.dropLast(4))) }
        lock.unlock()
        // The list could not be read: any PDF here may be one of your manuals.
        guard !unknown else { return }
        let names = Set(all.map(\.fileName) + damagedNames)
        if let files = try? FileManager.default.contentsOfDirectory(atPath: directory.path) {
            for file in files where file.hasSuffix(".pdf") && !names.contains(file) {
                // An add still copying its PDF (it is named in the list only once copied) is not a leftover.
                guard !Self.isBeingAdded(file) else { continue }
                if UUID(uuidString: String(file.dropLast(4))) != nil {
                    try? FileManager.default.removeItem(at: directory.appendingPathComponent(file))
                }
            }
        }
        indexStore.removeLeftovers(keeping: Set(all.map(\.id) + damagedIDs))
    }

    func assign(_ id: UUID, to camera: LearnCamera?) {
        change { list in
            guard let index = list.firstIndex(where: { $0.id == id }) else { return }
            list[index].cameraKey = camera?.key
            list[index].cameraName = camera?.name
        }
    }

    func rename(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        change { list in
            guard let index = list.firstIndex(where: { $0.id == id }) else { return }
            list[index].title = String(trimmed.prefix(120))
        }
    }

    func setLastPage(_ id: UUID, page: Int) {
        change { list in
            guard let index = list.firstIndex(where: { $0.id == id }), list[index].lastPage != page else { return }
            list[index].lastPage = max(0, page)
        }
    }

    /// Adds or removes a bookmark; returns whether the page is bookmarked now.
    @discardableResult
    func toggleBookmark(_ id: UUID, page: Int) -> Bool {
        var isOn = false
        change { list in
            guard let index = list.firstIndex(where: { $0.id == id }) else { return }
            if let at = list[index].bookmarks.firstIndex(of: page) {
                list[index].bookmarks.remove(at: at)
                list[index].bookmarkTitles?[String(page)] = nil
                if list[index].bookmarkTitles?.isEmpty == true { list[index].bookmarkTitles = nil }
            } else {
                list[index].bookmarks.append(page)
                list[index].bookmarks.sort()
                isOn = true
            }
        }
        return isOn
    }

    /// Adds a bookmark with a name (or renames the one on that page). An empty name keeps it unnamed.
    func setBookmark(_ id: UUID, page: Int, title: String?) {
        let trimmed = String((title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        change { list in
            guard let index = list.firstIndex(where: { $0.id == id }) else { return }
            if !list[index].bookmarks.contains(page) {
                list[index].bookmarks.append(page)
                list[index].bookmarks.sort()
            }
            var titles = list[index].bookmarkTitles ?? [:]
            titles[String(page)] = trimmed.isEmpty ? nil : trimmed
            list[index].bookmarkTitles = titles.isEmpty ? nil : titles
        }
    }

    func removeBookmark(_ id: UUID, page: Int) {
        change { list in
            guard let index = list.firstIndex(where: { $0.id == id }) else { return }
            list[index].bookmarks.removeAll { $0 == page }
            list[index].bookmarkTitles?[String(page)] = nil
            if list[index].bookmarkTitles?.isEmpty == true { list[index].bookmarkTitles = nil }
        }
    }

    /// Removes the manual's copy and its index from this app (the file you picked in Files is not touched).
    func remove(_ id: UUID) {
        var removed: LearnManual?
        change { list in
            guard let index = list.firstIndex(where: { $0.id == id }) else { return }
            removed = list.remove(at: index)
        }
        if let removed { try? FileManager.default.removeItem(at: fileURL(of: removed)) }
        indexStore.remove(id)
    }

    /// Changes the list and saves it; false (nothing saved) while manuals.json can't be read.
    @discardableResult
    private func change(_ body: (inout [LearnManual]) -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var list = loadLocked()
        guard !unreadable else { return false }
        body(&list)
        cache = list
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let encoded = try? JSONEncoder().encode(list),
              let objects = try? JSONSerialization.jsonObject(with: encoded) as? [Any],
              let data = try? JSONSerialization.data(withJSONObject: objects + damaged) else { return false }
        try? data.write(to: indexURL, options: .atomic)
        return true
    }

    private func loadLocked() -> [LearnManual] {
        if let cache { return cache }
        var loaded: [LearnManual] = []
        damaged = []
        unreadable = false
        if FileManager.default.fileExists(atPath: indexURL.path) {
            // Entry by entry, so one entry this build can't read does not lose the others.
            if let data = try? Data(contentsOf: indexURL),
               let elements = (try? JSONSerialization.jsonObject(with: data)) as? [Any] {
                for element in elements {
                    if JSONSerialization.isValidJSONObject(element),
                       let elementData = try? JSONSerialization.data(withJSONObject: element),
                       let manual = try? JSONDecoder().decode(LearnManual.self, from: elementData) {
                        loaded.append(manual)
                    } else {
                        damaged.append(element)
                    }
                }
            } else {
                unreadable = true
                // Kept aside once, so the list can be recovered.
                let aside = directory.appendingPathComponent("manuals.unreadable.json")
                if !FileManager.default.fileExists(atPath: aside.path) {
                    try? FileManager.default.copyItem(at: indexURL, to: aside)
                }
            }
        }
        // A manual whose file is gone (restored from a backup without it) is left out.
        let present = loaded.filter { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0.fileName).path) }
        cache = present
        return present
    }
}
