import Foundation
import CoreImage
import Photos

// Saving an edit. Two ways into Photos, each saying exactly what changes:
// - Save as New Photo (default): a new Photos item made from the rendered edit, through the app's
//   checked add path (`PhotoExporter`, which reads the item back). The original file and any
//   existing Photos item are not changed.
// - Save to Original in Photos: the Photos item gets this edit as its edited version, with the
//   recipe in its adjustment data. Photos keeps the original: "Revert" in Photos removes the edit,
//   and this app can open the item again with every slider where it was.
// Neither ever writes to the file kept in this app.

enum PhotoEditSaveError: LocalizedError, Equatable {
    case renderFailed
    case recipeTooLarge
    case noLinkedPhotosItem
    case needsReadAccess
    case photosRefused(String)

    var errorDescription: String? {
        switch self {
        case .renderFailed:
            return "The edited photo could not be rendered. Nothing was saved."
        case .recipeTooLarge:
            return "This edit is too large to store in Photos (very many brush strokes). Use Save as New Photo instead; nothing was changed."
        case .noLinkedPhotosItem:
            return "This file has no Photos item the app knows of. Use Save as New Photo."
        case .needsReadAccess:
            return "Changing a Photos item needs Limited or Full Access to Photos. Nothing was changed."
        case .photosRefused(let reason):
            return "Photos did not accept the edit: \(reason) Nothing was changed."
        }
    }
}

/// The words of each save choice (pure, for tests and the save sheet).
enum PhotoEditSaveWording {
    static let newPhotoTitle = "Save as New Photo"
    static func newPhotoDetail(format: String) -> String {
        "Adds a new \(format) to Photos. The original stays unchanged, in Photos and in this app."
    }
    static let originalTitle = "Save to Original in Photos"
    static let originalDetail = "Photos shows the edited version and keeps the original: Revert in Photos removes the edit. This app can open it again with all settings. The file in this app is not changed."
    static let fileTitle = "Export to Files"
    static let fileDetail = "Writes a new file to a folder you choose. Nothing else changes."
    static let keepTitle = "Keep Editing Later"
    static let keepDetail = "The edit is kept in this app only (as settings, not pixels) and opens again where you left it."
}

enum PhotoEditSaver {
    /// Renders the full-resolution result. Call off the main actor.
    /// `cutout`: a subject mask (on the original, any size); everything outside it becomes
    /// transparent (background removal).
    static func renderFull(_ document: PhotoEditDocument, original: PhotoEditOriginal, options: PhotoEditRenderOptions,
                           cutout: CIImage? = nil) -> CIImage? {
        guard let source = original.image(develop: document.develop) else { return nil }
        var o = options
        o.quality = .final
        o.fullSize = original.fullSize
        let image = PhotoEditRenderer.render(document, source: source, options: o)
        guard let cutout else { return image }
        let e = PhotoEditRenderer.atOrigin(source).extent
        let m = PhotoEditRenderer.atOrigin(cutout)
        let stretched = m.transformed(by: CGAffineTransform(scaleX: e.width / max(m.extent.width, 1), y: e.height / max(m.extent.height, 1)))
            .cropped(to: e)
        var maskOptions = o
        maskOptions.includeFinishing = false
        let placed = PhotoEditRenderer.finish(stretched, document: document, options: maskOptions)
        return PhotoEditCutout.apply(mask: placed, to: image)
    }

    /// Writes the edit to a new temporary file and returns its URL.
    static func writeFile(_ document: PhotoEditDocument, original: PhotoEditOriginal, renderOptions: PhotoEditRenderOptions,
                          export: PhotoEditExportOptions, cutout: CIImage? = nil) throws -> URL {
        guard let image = renderFull(document, original: original, options: renderOptions, cutout: cutout) else { throw PhotoEditSaveError.renderFailed }
        let folder = try PhotoEditExporter.temporaryFolder()
        let url = folder.appendingPathComponent(PhotoEditExporter.fileName(original: original.name, format: export.format))
        try PhotoEditExporter.write(image, originalProperties: original.properties, to: url, options: export)
        return url
    }

    /// Save as New Photo: through the app's checked Photos path. The temporary file is removed after.
    static func saveAsNewPhoto(_ document: PhotoEditDocument, original: PhotoEditOriginal, renderOptions: PhotoEditRenderOptions,
                               export: PhotoEditExportOptions, cutout: CIImage? = nil) async throws -> PhotoExportResult {
        let url = try await Task.detached(priority: .userInitiated) {
            try PhotoEditSaver.writeFile(document, original: original, renderOptions: renderOptions, export: export, cutout: cutout)
        }.value
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        return try await PhotoExporter.export([url], camera: nil)
    }

    /// The Photos item an edit can be saved into: the item itself, or the one made from the file.
    static func targetAsset(for original: PhotoEditOriginal) -> String? {
        original.linkedAsset
    }

    /// Save to Original in Photos.
    static func saveToOriginal(_ document: PhotoEditDocument, original: PhotoEditOriginal,
                               renderOptions: PhotoEditRenderOptions) async throws {
        guard let id = targetAsset(for: original) else { throw PhotoEditSaveError.noLinkedPhotosItem }
        guard PhotoAccess.canReadOwnAssets else { throw PhotoEditSaveError.needsReadAccess }
        let asset = try PhotoEditOriginal.fetchAsset(id)
        let adjustment = try PhotoEditPhotosFormat.encode(document)
        let input = try await PhotoEditOriginal.contentEditingInput(for: asset)
        let output = PHContentEditingOutput(contentEditingInput: input)
        output.adjustmentData = PHAdjustmentData(formatIdentifier: PhotoEditPhotosFormat.identifier,
                                                 formatVersion: PhotoEditPhotosFormat.version, data: adjustment)
        let target = output.renderedContentURL
        try await Task.detached(priority: .userInitiated) {
            guard let image = PhotoEditSaver.renderFull(document, original: original, options: renderOptions) else { throw PhotoEditSaveError.renderFailed }
            var export = PhotoEditExportOptions()
            export.format = .jpeg
            export.quality = 0.92
            export.colorSpace = .displayP3
            export.metadata = .all
            try PhotoEditExporter.write(image, originalProperties: original.properties, to: target, options: export)
        }.value
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetChangeRequest(for: asset)
                request.contentEditingOutput = output
            }
        } catch {
            throw PhotoEditSaveError.photosRefused(error.localizedDescription)
        }
    }
}
