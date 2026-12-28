import Foundation
import CoreImage

// Batch editing: apply one recipe (copied edits or a preset) to many photos, and export many
// edited photos. Applying changes only the app's stored edits (settings). Exporting writes new
// files (to Photos through the checked add path, or to a folder the user picks). Originals are
// only read.

struct PhotoEditBatchItemResult: Sendable, Identifiable {
    /// Two problems with the same file name (or none) stay two entries.
    let id = UUID()
    var name: String
    /// Nil when it worked.
    var problem: String?
    /// The written file, when exporting.
    var file: URL?
}

enum PhotoEditBatch {
    /// The recipe a photo gets: its stored edit (if any) with the chosen sections replaced.
    /// Pure, for tests.
    static func merged(existing: PhotoEditDocument?, source: PhotoEditDocument?, sections: Set<PhotoEditSection>,
                       sourceIsRAW: Bool, targetIsRAW: Bool) -> PhotoEditDocument {
        let base = existing ?? PhotoEditDocument()
        guard let source, !sections.isEmpty else { return base }
        var result = PhotoEditSync.apply(source, to: base, sections: sections, bothRAW: sourceIsRAW && targetIsRAW, targetIsRAW: targetIsRAW)
        result.modified = Date()
        return result
    }

    /// Stores `source`'s chosen sections into the edit of the file at `url` (history keeps the
    /// previous state as an undoable step). Throws when a stored edit cannot be read (it is then
    /// left as it is).
    static func apply(_ source: PhotoEditDocument, sections: Set<PhotoEditSection>, sourceIsRAW: Bool, to url: URL,
                      store: PhotoEditStore = .shared, label: String) throws -> PhotoEditDocument {
        let id = PhotoEditSourceID.forFile(url)
        let record = try storedRecord(for: url, store: store)
        let isRAW = FileKind.classify(filename: url.lastPathComponent) == .raw
        let result = PhotoEditBatch.merged(existing: record?.document, source: source, sections: sections, sourceIsRAW: sourceIsRAW, targetIsRAW: isRAW)
        var history = record?.history ?? PhotoEditHistory(initial: record?.document ?? PhotoEditDocument())
        history.commit(result, label: label)
        let size = fileSize(url)
        let updated = PhotoEditRecord(source: id, sourceName: url.lastPathComponent, sourceSize: size, document: result, history: history,
                                      versions: record?.versions ?? [], saves: record?.saves ?? [])
        try store.save(updated)
        return result
    }

    /// The stored edit of the file at `url`; nil when there is none, or when it was made for an
    /// earlier file at the same place (another size), which the editor does not apply either.
    static func storedRecord(for url: URL, store: PhotoEditStore = .shared) throws -> PhotoEditRecord? {
        guard let record = try store.load(.forFile(url)) else { return nil }
        if let stored = record.sourceSize, let now = fileSize(url), stored != now { return nil }
        return record
    }

    private static func fileSize(_ url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    /// AI masks a recipe needs, found on a proxy of the original (as the editor does).
    static func aiMasks(for document: PhotoEditDocument, original: PhotoEditOriginal) -> [PhotoEditAIMaskKind: CIImage] {
        var needed: Set<PhotoEditAIMaskKind> = []
        for group in document.groups.dropFirst() { needed.formUnion(group.mask?.aiKinds ?? []) }
        needed.remove(.background)
        guard !needed.isEmpty, let proxy = original.image(develop: document.develop, maxLongEdge: 1536),
              let cg = PhotoEditRenderService.shared.bitmap(proxy, measure: false)?.image else { return [:] }
        var masks: [PhotoEditAIMaskKind: CIImage] = [:]
        if needed.contains(.subject), case .found(let m) = PhotoEditAIMaskFinder.subject(in: cg) { masks[.subject] = m }
        if needed.contains(.people), case .found(let m) = PhotoEditAIMaskFinder.people(in: cg) { masks[.people] = m }
        if needed.contains(.sky) { masks[.sky] = PhotoEditAIMaskFinder.sky(in: proxy, subject: masks[.subject]) }
        return masks
    }

    /// Image layers of a recipe, loaded from the edit store.
    static func layerImages(for document: PhotoEditDocument, store: PhotoEditStore = .shared) -> [String: CIImage] {
        var images: [String: CIImage] = [:]
        for layer in document.layers {
            guard case .image(let content) = layer.content,
                  let image = CIImage(contentsOf: store.layerImageURL(content.fileName), options: [.applyOrientationProperty: true]) else { continue }
            images[content.fileName] = PhotoEditRenderer.atOrigin(image)
            if content.removeBackground, let small = PhotoEditRenderService.shared.bitmap(PhotoEditRenderService.fit(image, longEdge: 2048), measure: false)?.image,
               case .found(let mask) = PhotoEditAIMaskFinder.subject(in: small) {
                images[PhotoEditLayerImages.cutoutKey(content.fileName)] = PhotoEditCutout.apply(mask: mask, to: image)
            }
        }
        return images
    }

    /// Renders and writes one photo's edit into `folder`. Call off the main actor.
    static func export(_ url: URL, document: PhotoEditDocument, options: PhotoEditExportOptions, folder: URL,
                       store: PhotoEditStore = .shared) -> PhotoEditBatchItemResult {
        let name = url.lastPathComponent
        do {
            let original = try PhotoEditOriginal.openFile(url, source: .file(url), sourceID: .forFile(url))
            var renderOptions = PhotoEditRenderOptions(quality: .final, fullSize: original.fullSize)
            renderOptions.aiMasks = aiMasks(for: document, original: original)
            renderOptions.layerImages = layerImages(for: document, store: store)
            // As the editor's own saves: a mask Vision did not find, or a missing layer picture, is never
            // left out silently (the file would lack part of the edit).
            let missing = PhotoEditSaveReadiness.missing(document, aiMasks: Set(renderOptions.aiMasks.keys),
                                                         layerImages: Set(renderOptions.layerImages.keys))
            guard missing.isEmpty else { return PhotoEditBatchItemResult(name: name, problem: PhotoEditSaveReadiness.refusal(missing)) }
            guard let image = PhotoEditSaver.renderFull(document, original: original, options: renderOptions) else {
                return PhotoEditBatchItemResult(name: name, problem: PhotoEditSaveError.renderFailed.localizedDescription)
            }
            var target = folder.appendingPathComponent(PhotoEditExporter.fileName(original: name, format: options.format))
            // Two originals with the same name in different folders do not overwrite each other.
            var n = 2
            while FileManager.default.fileExists(atPath: target.path) {
                target = folder.appendingPathComponent(PhotoEditExporter.fileName(original: name, format: options.format, suffix: "-Edited-\(n)"))
                n += 1
            }
            try PhotoEditExporter.write(image, originalProperties: original.properties, to: target, options: options, credit: .current)
            return PhotoEditBatchItemResult(name: name, problem: nil, file: target)
        } catch {
            return PhotoEditBatchItemResult(name: name, problem: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// "Applied to 12 photos. 1 could not be changed: ..." (pure, for tests).
    /// Export to Files: the files are written first, then the person chooses the folder.
    enum FilesOutcome: Equatable {
        case waitingForFolder(Int)
        case moved(Int)
        case noFolderChosen
        case failed(String)

        var line: String {
            func files(_ n: Int) -> String { "\(n) new file\(n == 1 ? "" : "s")" }
            switch self {
            case .waitingForFolder(let n): return "\(files(n)) ready: choose a folder."
            case .moved(let n): return "Exported \(files(n)) to the folder you chose."
            case .noFolderChosen: return "No files were exported: no folder was chosen."
            case .failed(let reason): return "No files were exported: \(reason)"
            }
        }
    }

    /// `files`: for Export to Files, what became of the written files (the folder is chosen after).
    static func summary(applied: Int, exported: Int?, destination: String?, problems: [PhotoEditBatchItemResult], stopped: Bool,
                        files: FilesOutcome? = nil) -> String {
        var parts: [String] = []
        if applied > 0 { parts.append("Edit settings stored for \(applied) photo\(applied == 1 ? "" : "s") (their original files are unchanged).") }
        if let exported, let destination {
            parts.append("Exported \(exported) new file\(exported == 1 ? "" : "s") to \(destination).")
        }
        if let files { parts.append(files.line) }
        if !problems.isEmpty {
            let list = problems.prefix(3).map { "\($0.name): \($0.problem ?? "")" }.joined(separator: "; ")
            parts.append("\(problems.count) could not be done: \(list)\(problems.count > 3 ? "; \u{2026}" : "").")
        }
        if stopped { parts.append("Stopped before the end; the rest were not changed.") }
        if parts.isEmpty { parts.append("Nothing was changed.") }
        return parts.joined(separator: " ")
    }
}
