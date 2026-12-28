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
    /// The Photos item recorded for the file is a different photo (checked before anything changes).
    case notTheSamePhoto
    case needsReadAccess
    case photosRefused(String)
    /// The Photos item has an edit made in Photos or another app; saving would replace it.
    case otherEditWouldBeReplaced

    var errorDescription: String? {
        switch self {
        case .renderFailed:
            return "The edited photo could not be rendered. Nothing was saved."
        case .recipeTooLarge:
            return "This edit is too large to store in Photos (very many brush strokes). Use Save as New Photo instead; nothing was changed."
        case .noLinkedPhotosItem:
            return "This file has no Photos item the app knows of. Use Save as New Photo."
        case .notTheSamePhoto:
            return "The Photos item recorded for this file is a different photo (its name or size does not match), so it was not changed. Nothing was saved. Use Save as New Photo."
        case .needsReadAccess:
            return "Changing a Photos item needs Limited or Full Access to Photos. Nothing was changed."
        case .photosRefused(let reason):
            return "Photos did not accept the edit: \(reason) Nothing was changed."
        case .otherEditWouldBeReplaced:
            return PhotoEditSaveWording.replaceOtherEditMessage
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
    static let originalDetail = "Changes this photo in Photos (saved as JPEG). Photos keeps the original; Revert there undoes it. The file in this app is not changed. If the photo has an edit made elsewhere, you are asked first."
    /// Save to Original writes a still JPEG: a Live Photo's motion does not survive it.
    static let liveOriginalNote = "This is a Live Photo: the saved version is a still photo without its motion until you revert in Photos. To keep the Live Photo as it is, use Save as New Photo."
    static func originalDetail(live: Bool) -> String {
        live ? originalDetail + " " + liveOriginalNote : originalDetail
    }
    static let fileTitle = "Export to Files"
    static let fileDetail = "Writes a new file to a folder you choose. Nothing else changes."
    static let replaceOtherEditTitle = "Replace the Edit Made Elsewhere?"
    static let replaceOtherEditMessage = "This photo in Photos already has an edit made in Photos or another app (for example a crop or a filter). Saving here replaces that edit with this one. Photos still keeps the original; Revert in Photos then returns to the original, not to the earlier edit."
    static let replaceOtherEditButton = "Replace Edit"
    /// When editing started from the version edited elsewhere: that edit is kept, not replaced.
    static let keepOtherEditTitle = "Save Over the Edit Made Elsewhere?"
    static let keepOtherEditMessage = "This photo has an edit made in Photos or another app. Your changes were made on top of it and are saved with it as one edit. Revert in Photos returns to the original. Opened here again later, it starts from the original with only your settings."
    static let keepOtherEditButton = "Save to Original"

    /// The question asked before saving over an edit made elsewhere. `editedOnTop`: the editor
    /// started from that edited version (so the edit stays in the result).
    static func otherEditQuestion(editedOnTop: Bool) -> (title: String, message: String, button: String) {
        editedOnTop ? (keepOtherEditTitle, keepOtherEditMessage, keepOtherEditButton)
            : (replaceOtherEditTitle, replaceOtherEditMessage, replaceOtherEditButton)
    }
}

/// "Favorite the new photo" on the Save sheet: offered only for Save as New Photo (Save to Original
/// changes the existing item, Export to Files makes no Photos item). When on, the new item is created
/// as a Favorite in the same Photos change that adds it. Remembered between saves; off at first.
enum PhotoEditFavoriteOnSave {
    static let key = "photoEditFavoriteNewPhoto"
    static let toggleTitle = "Favorite the New Photo"

    static func offered(savingNewPhoto: Bool) -> Bool { savingNewPhoto }

    /// Whether the new item is created as a Favorite.
    static func marksFavorite(savingNewPhoto: Bool, isOn: Bool) -> Bool { savingNewPhoto && isOn }

    static func load(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }
    static func save(_ isOn: Bool, _ defaults: UserDefaults = .standard) { defaults.set(isOn, forKey: key) }
}

/// The question when the editor is closed with changes not saved to Photos or Files.
enum PhotoEditCloseWording {
    static let title = "Save This Edit?"
    static let save = "Save\u{2026}"
    /// Says that nothing goes to Photos: the edit stays in this app only.
    static let keep = "Keep Edit Here, Not in Photos"
    static let discard = "Discard"

    /// `canKeep` false when the stored edit could not be read (nothing is written then).
    static func message(canKeep: Bool) -> String {
        canKeep
            ? "Your changes are not in Photos or Files. Keep Edit Here keeps them in this app only, to open again later; nothing is saved to Photos. Discard undoes the changes since you opened or last saved it."
            : "Your changes are not in Photos or Files, and this app cannot store them. Discard undoes the changes since you opened or last saved it."
    }
}

/// What a Photos item already carries before Save to Original.
enum PhotoEditExistingEdit: Equatable, Sendable {
    /// Unedited.
    case none
    /// An edit saved by this app (its recipe is in the adjustment data).
    case thisApp
    /// An edit made in Photos or another app: saving replaces it, so the user is asked first.
    case otherApp

    /// Pure, for tests: `hasAdjustments` from the asset; `ownAdjustmentData` true when the editing
    /// input carried adjustment data this app can read.
    static func classify(hasAdjustments: Bool, ownAdjustmentData: Bool) -> PhotoEditExistingEdit {
        guard hasAdjustments else { return .none }
        return ownAdjustmentData ? .thisApp : .otherApp
    }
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
        try PhotoEditExporter.write(image, originalProperties: original.properties, to: url, options: export, credit: .current)
        return url
    }

    /// What the new photo takes from the item in Photos, as far as the export's metadata choice allows: its
    /// date and place there (a date corrected in Photos or a place added there is not in the file).
    static func carried(date: Date?, place: PhotoExporter.PhotosPlace?,
                        metadata: PhotoEditExportOptions.Metadata) -> (date: Date?, place: PhotoExporter.PhotosPlace?) {
        switch metadata {
        case .all: return (date, place)
        case .withoutLocation: return (date, nil)
        case .none: return (nil, nil)
        }
    }

    /// Save as New Photo: through the app's checked Photos path. The temporary file is removed after.
    static func saveAsNewPhoto(_ document: PhotoEditDocument, original: PhotoEditOriginal, renderOptions: PhotoEditRenderOptions,
                               export: PhotoEditExportOptions, cutout: CIImage? = nil,
                               favorite: Bool = false) async throws -> PhotoExportResult {
        let url = try await Task.detached(priority: .userInitiated) {
            try PhotoEditSaver.writeFile(document, original: original, renderOptions: renderOptions, export: export, cutout: cutout)
        }.value
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var item: PHAsset?
        if let id = original.linkedAsset, PhotoAccess.canReadOwnAssets {
            item = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
        }
        let kept = carried(date: item?.creationDate, place: item?.location.map { PhotoExporter.PhotosPlace($0) }, metadata: export.metadata)
        return try await PhotoExporter.export([url], camera: nil, favorite: favorite, creationDate: kept.date, place: kept.place)
    }

    /// Save to Original in Photos.
    /// Throws `.otherEditWouldBeReplaced`, changing nothing, when the item has an edit made in Photos
    /// or another app and `replacingOtherEdit` is false (the caller asks the user, then calls again).
    /// The item is read again here, so an edit made after the editor opened is seen too.
    static func saveToOriginal(_ document: PhotoEditDocument, original: PhotoEditOriginal,
                               renderOptions: PhotoEditRenderOptions, replacingOtherEdit: Bool = false) async throws {
        guard let id = original.linkedAsset else { throw PhotoEditSaveError.noLinkedPhotosItem }
        guard PhotoAccess.canReadOwnAssets else { throw PhotoEditSaveError.needsReadAccess }
        let asset = try PhotoEditOriginal.fetchAsset(id)
        if case .file = original.source {
            // The app's record is by path: check the item really is this file before changing it.
            let itemSize: CGSize? = asset.hasAdjustments ? nil : CGSize(width: asset.pixelWidth, height: asset.pixelHeight)
            guard PhotoEditLinkCheck.itemMatchesFile(fileName: original.name, fileSize: original.fullSize,
                                                     primaryNames: PhotoEditOriginal.primaryNames(of: asset), itemOriginalSize: itemSize) else {
                throw PhotoEditSaveError.notTheSamePhoto
            }
        }
        let adjustment = try PhotoEditPhotosFormat.encode(document)
        let input = try await PhotoEditOriginal.contentEditingInput(for: asset)
        let existing = PhotoEditExistingEdit.classify(hasAdjustments: asset.hasAdjustments,
                                                      ownAdjustmentData: input.adjustmentData.map { PhotoEditPhotosFormat.canOpen($0) } ?? false)
        if existing == .otherApp && !replacingOtherEdit {
            throw PhotoEditSaveError.otherEditWouldBeReplaced
        }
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
