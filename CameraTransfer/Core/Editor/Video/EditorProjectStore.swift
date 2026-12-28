import Foundation

// Video editor: projects on disk, in Application Support (never in Documents, so they do not show up as
// loose files in the Files app):
//
//   Application Support/VideoEditor/Projects/<uuid>/project.json      the current state (autosaved)
//                                                  /project.previous.json   the state before the last save
//                                                  /Versions/<uuid>.json     saved versions ("Restore Version")
//                                                  /Media/                   voice-overs and music copied in
//
// Deleting a project deletes only that folder: the editor's own data. Originals in Photos and in the app's
// On iPhone files are never touched.

struct EditorProjectSummary: Identifiable, Hashable, Sendable {
    var id: UUID
    var title: String
    var modified: Date
    var duration: EditorTime
    var clipCount: Int
    /// The first video or photo, for a thumbnail.
    var firstMedia: EditorMediaRef?
    var firstSourceTime: EditorTime
    var origin: String?
}

struct EditorProjectVersion: Identifiable, Hashable, Sendable, Codable {
    var id: UUID
    var name: String
    var saved: Date
    var duration: EditorTime
    var clipCount: Int
}

final class EditorProjectStore: @unchecked Sendable {
    static let shared = EditorProjectStore()

    let root: URL
    private let lock = NSLock()
    private let fileManager = FileManager.default

    init(root: URL? = nil) {
        if let root {
            self.root = root
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.root = support.appendingPathComponent("VideoEditor", isDirectory: true).appendingPathComponent("Projects", isDirectory: true)
        }
        try? fileManager.createDirectory(at: self.root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        var url = self.root
        try? url.setResourceValues(values)
    }

    func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    func mediaFolder(_ id: UUID) -> URL { folder(id).appendingPathComponent("Media", isDirectory: true) }
    private func projectFile(_ id: UUID) -> URL { folder(id).appendingPathComponent("project.json") }
    private func previousFile(_ id: UUID) -> URL { folder(id).appendingPathComponent("project.previous.json") }
    private func versionsFolder(_ id: UUID) -> URL { folder(id).appendingPathComponent("Versions", isDirectory: true) }

    // MARK: Projects

    func save(_ project: EditorProject) throws {
        lock.lock()
        defer { lock.unlock() }
        let folder = folder(project.id)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try EditorProjectCoding.encode(project)
        let file = projectFile(project.id)
        if fileManager.fileExists(atPath: file.path) {
            let previous = previousFile(project.id)
            try? fileManager.removeItem(at: previous)
            try? fileManager.copyItem(at: file, to: previous)
        }
        try data.write(to: file, options: [.atomic])
    }

    /// Reads a project; falls back to the copy from before the last save if the current file is damaged.
    func load(_ id: UUID) throws -> EditorProject {
        lock.lock()
        defer { lock.unlock() }
        do {
            return try EditorProjectCoding.decode(Data(contentsOf: projectFile(id)))
        } catch EditorProjectError.newerVersion(let version) {
            throw EditorProjectError.newerVersion(version)
        } catch {
            if let data = try? Data(contentsOf: previousFile(id)), let project = try? EditorProjectCoding.decode(data) {
                return project
            }
            throw error
        }
    }

    func list() -> [EditorProjectSummary] {
        lock.lock()
        defer { lock.unlock() }
        guard let folders = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        var result: [EditorProjectSummary] = []
        for folder in folders {
            guard let id = UUID(uuidString: folder.lastPathComponent),
                  let data = try? Data(contentsOf: projectFile(id)),
                  let project = try? EditorProjectCoding.decode(data) else { continue }
            let first = project.clips.first { $0.kind == .video || $0.kind == .photo }
            result.append(EditorProjectSummary(id: id, title: project.title, modified: project.modified,
                                               duration: project.duration, clipCount: project.clips.count,
                                               firstMedia: first?.media, firstSourceTime: first?.sourceRange.start ?? .zero,
                                               origin: project.origin?.source))
        }
        return result.sorted { $0.modified > $1.modified }
    }

    /// Deletes the project's own folder (its recipe, versions, recorded voice-overs). Never media elsewhere.
    func delete(_ id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        let folder = folder(id)
        guard folder.path.hasPrefix(root.path), folder != root else { return }
        if fileManager.fileExists(atPath: folder.path) { try fileManager.removeItem(at: folder) }
    }

    /// A copy with a new id and title; its Media folder is copied too.
    func duplicate(_ id: UUID, title: String) throws -> EditorProject {
        try duplicate(load(id), title: title)
    }

    /// A copy of `project` as it is in memory (the open editor's state, which can be ahead of the autosave),
    /// with a new id and title; its Media folder is copied too. `project` itself is not changed or saved.
    func duplicate(_ project: EditorProject, title: String) throws -> EditorProject {
        let oldMedia = mediaFolder(project.id)
        var project = project
        project.id = UUID()
        project.title = title
        project.created = Date()
        project.modified = Date()
        try save(project)
        if fileManager.fileExists(atPath: oldMedia.path) {
            try? fileManager.copyItem(at: oldMedia, to: mediaFolder(project.id))
        }
        return project
    }

    // MARK: Versions

    @discardableResult
    func saveVersion(_ project: EditorProject, name: String) throws -> EditorProjectVersion {
        lock.lock()
        defer { lock.unlock() }
        let folder = versionsFolder(project.id)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let version = EditorProjectVersion(id: UUID(), name: name, saved: Date(), duration: project.duration, clipCount: project.clips.count)
        let wrapper = VersionFile(version: version, project: project)
        let data = try EditorProjectCoding.encoder().encode(wrapper)
        try data.write(to: folder.appendingPathComponent(version.id.uuidString + ".json"), options: [.atomic])
        return version
    }

    func versions(of id: UUID) -> [EditorProjectVersion] {
        lock.lock()
        defer { lock.unlock() }
        guard let files = try? fileManager.contentsOfDirectory(at: versionsFolder(id), includingPropertiesForKeys: nil) else { return [] }
        return files.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return (try? EditorProjectCoding.decoder().decode(VersionHeader.self, from: data))?.version
        }.sorted { $0.saved > $1.saved }
    }

    /// The project as it was in a version (keeps the current project's id).
    func loadVersion(_ version: UUID, of id: UUID) throws -> EditorProject {
        lock.lock()
        defer { lock.unlock() }
        let url = versionsFolder(id).appendingPathComponent(version.uuidString + ".json")
        let data = try Data(contentsOf: url)
        do {
            var project = try EditorProjectCoding.decoder().decode(VersionFile.self, from: data).project
            project.id = id
            return project
        } catch let error as EditorProjectError {
            throw error
        } catch {
            throw EditorProjectError.unreadable(error.localizedDescription)
        }
    }

    func deleteVersion(_ version: UUID, of id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        try? fileManager.removeItem(at: versionsFolder(id).appendingPathComponent(version.uuidString + ".json"))
    }

    // MARK: Media copied into a project

    /// Copies a file chosen in Files (music, a sound) into the project's Media folder. The chosen file is
    /// only read.
    func importMedia(from url: URL, into id: UUID) throws -> EditorMediaRef {
        let folder = mediaFolder(id)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = uniqueName(url.lastPathComponent, in: folder)
        try fileManager.copyItem(at: url, to: folder.appendingPathComponent(name))
        return .projectFile(name)
    }

    /// A new file URL in the project's Media folder (voice-over recordings).
    func newMediaURL(in id: UUID, baseName: String, fileExtension: String) throws -> (URL, EditorMediaRef) {
        let folder = mediaFolder(id)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = uniqueName(baseName + "." + fileExtension, in: folder)
        return (folder.appendingPathComponent(name), .projectFile(name))
    }

    private func uniqueName(_ name: String, in folder: URL) -> String {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = name
        var counter = 2
        while fileManager.fileExists(atPath: folder.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
            counter += 1
        }
        return candidate
    }

    private struct VersionFile: Codable {
        var version: EditorProjectVersion
        var project: EditorProject
    }

    private struct VersionHeader: Decodable {
        var version: EditorProjectVersion
    }
}

/// Saves at most once per `delay` while edits keep coming, and always on `flush`.
@MainActor
final class EditorAutosaver {
    private let store: EditorProjectStore
    private let delay: Duration
    private var pending: EditorProject?
    private var task: Task<Void, Never>?
    private(set) var lastError: String?
    var onSaved: (() -> Void)?
    /// Called on the main actor when a save fails (the editor shows it).
    var onFailed: ((String) -> Void)?

    init(store: EditorProjectStore = .shared, delay: Duration = .seconds(1)) {
        self.store = store
        self.delay = delay
    }

    func schedule(_ project: EditorProject) {
        pending = project
        guard task == nil else { return }
        task = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.delay)
            if Task.isCancelled { return }
            self.task = nil
            self.flush()
        }
    }

    /// Saves what is pending now. False when the save failed: the project stays pending (a later flush
    /// or edit tries again), and `onFailed` says so.
    @discardableResult
    func flush() -> Bool {
        task?.cancel()
        task = nil
        guard let project = pending else { return true }
        do {
            try store.save(project)
            if pending == project { pending = nil }
            lastError = nil
            onSaved?()
            return true
        } catch {
            let text = PlainError.line("Couldn't save the project. The last saved version is kept. Free some space and try again.", detail: error.localizedDescription)
            lastError = text
            onFailed?(text)
            return false
        }
    }

    /// Something is not saved yet (an edit waiting for the delay, or a save that failed).
    var hasUnsaved: Bool { pending != nil }
}
