import Foundation
import PDFKit

// Camera manuals you add yourself. The app never fetches a manual (it never goes online) and none is
// bundled (manuals belong to their makers): "Add Manual…" copies a PDF you pick in Files into
// Application Support/Manuals and remembers which camera it is for, suggested from the PDF's title and
// first pages and confirmed by you.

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

    var displayCamera: String { cameraName ?? "No camera chosen" }
}

enum LearnManualError: LocalizedError, Equatable {
    case notPDF
    case locked
    case copyFailed(String)

    var errorDescription: String? {
        switch self {
        case .notPDF: return "That file is not a PDF this app can open."
        case .locked: return "That PDF is protected with a password, so it can't be read or searched here."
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
            return LearnManualCandidate(camera: camera, names: [camera.name, model].filter { !$0.isEmpty })
        }
        let known = Set(yourCameras.map(\.name))
        for (brand, model) in catalog?.allModels ?? [] {
            let name = "\(brand.name) \(model.name)"
            guard !known.contains(name) else { continue }
            let make = brand.exifMakes.first ?? brand.name
            let exifModel = model.exifModels.first ?? model.name
            let camera = LearnCamera(key: "\(make.uppercased())|\(exifModel.uppercased())", name: name,
                                     family: LearnCamera.family(make: make, model: exifModel))
            result.append(LearnManualCandidate(camera: camera, names: [name, model.name] + model.exifModels))
        }
        return result
    }

    /// The camera whose name appears in `text`, the most specific (longest) name winning; your own cameras
    /// win ties. nil when none appears.
    static func suggest(text: String, candidates: [LearnManualCandidate]) -> LearnCamera? {
        let haystack = " " + normalized(text) + " "
        var best: (camera: LearnCamera, length: Int)?
        for candidate in candidates {
            for name in candidate.names {
                let needle = normalized(name)
                // Very short names ("E", "R") would match anything.
                guard needle.count >= 3, haystack.contains(" " + needle + " ") else { continue }
                if needle.count > (best?.length ?? 0) {
                    best = (candidate.camera, needle.count)
                }
            }
        }
        return best?.camera
    }

    /// Upper-case letters and digits, everything else one space ("OM-1 Mark II" -> "OM 1 MARK II").
    static func normalized(_ text: String) -> String {
        var output = ""
        output.reserveCapacity(text.count)
        var lastWasSpace = true
        for scalar in text.uppercased().unicodeScalars {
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

    /// Copies the PDF at `source` into the library. Returns the new manual (no camera yet) and the
    /// suggested camera, for you to confirm.
    func add(from source: URL, yourCameras: [LearnCamera] = [], catalog: CameraCatalog? = CameraCatalog.shared,
             now: Date = Date()) throws -> (manual: LearnManual, suggestion: LearnCamera?) {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard let document = PDFDocument(url: source), document.pageCount > 0 else { throw LearnManualError.notPDF }
        if document.isLocked { throw LearnManualError.locked }
        let id = UUID()
        let fileName = "\(id.uuidString).pdf"
        let destination = directory.appendingPathComponent(fileName)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: destination)
        } catch {
            throw LearnManualError.copyFailed(error.localizedDescription)
        }
        let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
        let attributeTitle = (document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = source.deletingPathExtension().lastPathComponent
        let title = (attributeTitle?.isEmpty == false ? attributeTitle! : fallback)
        let manual = LearnManual(id: id, fileName: fileName, title: String(title.prefix(120)), cameraKey: nil, cameraName: nil,
                                 added: now, pageCount: document.pageCount, size: size)
        let candidates = LearnManualMatcher.candidates(yourCameras: yourCameras, catalog: catalog)
        let text = [fallback, LearnManualSearch.identifyingText(document)].joined(separator: "\n")
        let suggestion = LearnManualMatcher.suggest(text: text, candidates: candidates)
        change { $0.append(manual) }
        return (manual, suggestion)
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
            } else {
                list[index].bookmarks.append(page)
                list[index].bookmarks.sort()
                isOn = true
            }
        }
        return isOn
    }

    /// Removes the manual's copy from this app (the file you picked in Files is not touched).
    func remove(_ id: UUID) {
        var removed: LearnManual?
        change { list in
            guard let index = list.firstIndex(where: { $0.id == id }) else { return }
            removed = list.remove(at: index)
        }
        if let removed { try? FileManager.default.removeItem(at: fileURL(of: removed)) }
    }

    private func change(_ body: (inout [LearnManual]) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var list = loadLocked()
        body(&list)
        cache = list
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(list) { try? data.write(to: indexURL, options: .atomic) }
    }

    private func loadLocked() -> [LearnManual] {
        if let cache { return cache }
        let loaded = (try? Data(contentsOf: indexURL)).flatMap { try? JSONDecoder().decode([LearnManual].self, from: $0) } ?? []
        // A manual whose file is gone (restored from a backup without it) is left out.
        let present = loaded.filter { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0.fileName).path) }
        cache = present
        return present
    }
}
