import Foundation
import CoreGraphics

// Checks made before the editor applies a stored edit or changes a Photos item. Pure, for tests.

/// Whether the Photos item the app recorded for one of its files really is that file. Records are
/// kept by path, and a later import can reuse a file name once the first file is gone, so an
/// original in Photos is only changed when the item still matches the file.
enum PhotoEditLinkCheck {
    /// Why Save to Original is not offered for a file of this app.
    enum Problem: Equatable, Sendable {
        /// The app has no record of the file reaching Photos.
        case noRecord
        /// The file was made after the recorded item was added to Photos: an earlier file had this name.
        case newerFile
        /// The item's main photo is another file (for a RAW+JPEG pair, the JPEG), or a different photo.
        case otherPhoto
        /// The recorded item is no longer in Photos.
        case notInPhotos
        /// Changing a Photos item needs Limited or Full Access (the app may only add).
        case needsReadAccess
        /// The other file of a RAW+JPEG pair is open; Photos keeps edits on the main file only.
        case pairAlternateFile

        /// The line under the disabled "Save to Original in Photos" choice.
        var explanation: String {
            switch self {
            case .noRecord: return "Not available: the app has no record of this file being in Photos."
            case .newerFile: return "Not available: the Photos item recorded for this name was made from an earlier file."
            case .otherPhoto: return "Not available: in Photos this file is not the item\u{2019}s main photo (for a RAW+JPEG pair, the JPEG is). Use Save as New Photo."
            case .notInPhotos: return "Not available: the Photos item made from this file is no longer in Photos."
            case .needsReadAccess: return "Not available: changing a Photos item needs Limited or Full Access to Photos."
            case .pairAlternateFile: return "Not available: you opened the second file of this RAW+JPEG pair, and Photos keeps edits only on its main file. Use Save as New Photo."
            }
        }
    }

    /// A file that was made after its item was added to Photos cannot be what was added.
    /// An unknown creation date is not trusted.
    static func fileCanBeTheRecordedOne(fileCreated: Date?, recordedAt: Date, slack: TimeInterval = 120) -> Bool {
        guard let fileCreated else { return false }
        return fileCreated <= recordedAt.addingTimeInterval(slack)
    }

    /// The item's main photo has this file's name, and (when the item is unedited, so Photos gives
    /// its original size) the same pixel size, in either orientation, give or take 2%.
    static func itemMatchesFile(fileName: String, fileSize: CGSize, primaryNames: [String], itemOriginalSize: CGSize?) -> Bool {
        guard primaryNames.contains(where: { $0.caseInsensitiveCompare(fileName) == .orderedSame }) else { return false }
        guard let item = itemOriginalSize, item.width > 0, item.height > 0 else { return true }
        func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= max(a, b) * 0.02 + 1 }
        return (close(item.width, fileSize.width) && close(item.height, fileSize.height))
            || (close(item.width, fileSize.height) && close(item.height, fileSize.width))
    }
}

/// What the editor opens with, from the stored edit and what Photos handed over.
struct PhotoEditOpening {
    var document: PhotoEditDocument
    var history: PhotoEditHistory
    var versions: [PhotoEditNamedVersion]
    var saves: [PhotoEditSaveEvent]
    /// Shown when the editor opens.
    var note: String?
    /// A stored edit of an earlier file at the same place: not applied, and not removed unless the
    /// user edits this photo.
    var storedEditIsForAnotherFile = false

    static let earlierEditVersionName = "Earlier edit in this app"
    static let anotherFileNote = "An edit stored for an earlier file with this name was not applied: this file is a different size, so it is a different photo."
    static let editedElsewhereNote = "This photo was edited in Photos or another app. Editing starts from that edited version, so that edit stays in the result."
    static let editedElsewhereSinceNote = "This photo was edited in Photos or another app since this app\u{2019}s last edit. Editing starts from that edited version; this app\u{2019}s earlier settings are not applied again, so nothing is done twice."

    /// `fileSize`: byte size of the original now; `otherAppEdit`: Photos handed over a version
    /// edited elsewhere (already rendered, so an earlier recipe of this app must not be applied again).
    static let photosVersionName = "Edit saved in Photos"
    static let photosNewerNote = "This photo has a newer edit of this app in Photos (saved on another device, or after the edit kept here). It opens with that edit; the edit kept on this iPhone is under Versions."
    static let localNewerNote = "The edit kept on this iPhone is newer than the edit of this app saved in Photos, so it opens with it. The one in Photos is under Versions."
    static let unknownOrderNote = "This photo has an edit of this app in Photos that differs from the one kept on this iPhone. It opens with the one kept here; the one in Photos is under Versions."

    /// When the kept edit last changed: its last step or its last save.
    static func keptDate(_ record: PhotoEditRecord) -> Date? {
        let dates = (record.history?.entries.map(\.date) ?? []) + record.saves.map(\.date)
        return dates.max()
    }

    /// `recipeDate`: when Photos last saved the item's edit (nil when unknown). When this app's edit in Photos
    /// and the one kept here differ, the newer one opens, the other is kept as a version, and a note says so.
    static func plan(record: PhotoEditRecord?, fileSize: Int64?, otherAppEdit: Bool, recipeFromPhotos: PhotoEditDocument?,
                     recipeDate: Date? = nil) -> PhotoEditOpening {
        let differentFile = record?.sourceSize != nil && fileSize != nil && record?.sourceSize != fileSize
        if let record, !otherAppEdit, !differentFile, let fromPhotos = recipeFromPhotos, !fromPhotos.sameEdit(as: record.document) {
            // An earlier step of the kept edit (saved to Photos, then edited further here) is no conflict.
            let isEarlierStep = record.history?.entries.contains { $0.document.sameEdit(as: fromPhotos) } ?? false
            if !isEarlierStep {
                let kept = keptDate(record)
                let photosNewer: Bool? = {
                    guard let recipeDate, let kept else { return nil }
                    return recipeDate > kept.addingTimeInterval(5)
                }()
                var versions = record.versions
                if photosNewer == true {
                    if !record.document.isIdentity, !versions.contains(where: { $0.document.sameEdit(as: record.document) }) {
                        versions.append(PhotoEditNamedVersion(name: earlierEditVersionName, document: record.document, created: kept ?? Date()))
                    }
                    return PhotoEditOpening(document: fromPhotos,
                                            history: PhotoEditHistory(initial: fromPhotos, label: "Opened (newer edit in Photos)"),
                                            versions: versions, saves: record.saves, note: photosNewerNote)
                }
                if !versions.contains(where: { $0.document.sameEdit(as: fromPhotos) }) {
                    versions.append(PhotoEditNamedVersion(name: photosVersionName, document: fromPhotos, created: recipeDate ?? Date()))
                }
                var history = record.history ?? PhotoEditHistory(initial: record.document)
                if !history.current.sameEdit(as: record.document) { history = PhotoEditHistory(initial: record.document) }
                return PhotoEditOpening(document: record.document, history: history, versions: versions, saves: record.saves,
                                        note: photosNewer == false ? localNewerNote : unknownOrderNote)
            }
        }
        if let record {
            if let stored = record.sourceSize, let now = fileSize, stored != now {
                return PhotoEditOpening(document: PhotoEditDocument(), history: PhotoEditHistory(initial: PhotoEditDocument()),
                                        versions: [], saves: [], note: anotherFileNote, storedEditIsForAnotherFile: true)
            }
            if otherAppEdit {
                // This app's earlier settings are not applied again, but they are kept as a version: merely
                // opening the photo must never delete them.
                var versions = record.versions
                if !record.document.isIdentity, !versions.contains(where: { $0.document.sameEdit(as: record.document) }) {
                    versions.append(PhotoEditNamedVersion(name: earlierEditVersionName, document: record.document,
                                                          created: record.history?.entries.last?.date ?? Date()))
                }
                return PhotoEditOpening(document: PhotoEditDocument(),
                                        history: PhotoEditHistory(initial: PhotoEditDocument(), label: "Opened (edited elsewhere)"),
                                        versions: versions, saves: record.saves, note: editedElsewhereSinceNote)
            }
            var history = record.history ?? PhotoEditHistory(initial: record.document)
            if !history.current.sameEdit(as: record.document) {
                history = PhotoEditHistory(initial: record.document)
            }
            return PhotoEditOpening(document: record.document, history: history, versions: record.versions, saves: record.saves)
        }
        if let fromPhotos = recipeFromPhotos {
            return PhotoEditOpening(document: fromPhotos, history: PhotoEditHistory(initial: fromPhotos, label: "Opened (edit saved in Photos)"),
                                    versions: [], saves: [])
        }
        return PhotoEditOpening(document: PhotoEditDocument(), history: PhotoEditHistory(initial: PhotoEditDocument()),
                                versions: [], saves: [], note: otherAppEdit ? editedElsewhereNote : nil)
    }
}

/// Parts of an edit a save needs that are found on the device (AI masks, layer cut-outs). A save
/// never silently leaves one out.
enum PhotoEditSaveReadiness {
    /// The AI masks the mask groups that change something draw on (as the renderer skips the
    /// others). Background uses the subject.
    static func neededAIMasks(_ document: PhotoEditDocument) -> Set<PhotoEditAIMaskKind> {
        var kinds: Set<PhotoEditAIMaskKind> = []
        for group in document.groups.dropFirst() where group.isEnabled && !group.isIdentity {
            for component in group.mask?.components ?? [] {
                guard let kind = component.shape.aiKind else { continue }
                kinds.insert(kind == .background ? .subject : kind)
            }
        }
        return kinds
    }

    /// What is missing, in words ("the Subject mask", "a layer image's cut-out"); empty when ready.
    static func missing(_ document: PhotoEditDocument, aiMasks: Set<PhotoEditAIMaskKind>, layerImages: Set<String>) -> [String] {
        var parts: [String] = []
        for kind in neededAIMasks(document).sorted(by: { $0.rawValue < $1.rawValue }) where !aiMasks.contains(kind) {
            parts.append("the \(kind.title) mask")
        }
        for layer in document.layers where layer.isVisible {
            guard case .image(let content) = layer.content else { continue }
            if !layerImages.contains(content.fileName) {
                parts.append("a layer image")
            } else if content.removeBackground && !layerImages.contains(PhotoEditLayerImages.cutoutKey(content.fileName)) {
                parts.append("a layer image\u{2019}s cut-out")
            }
        }
        return parts
    }

    /// The message when a save is refused because parts are missing.
    static func refusal(_ missing: [String]) -> String {
        let list: String
        switch missing.count {
        case 0: list = ""
        case 1: list = missing[0]
        default: list = missing.dropLast().joined(separator: ", ") + " and " + (missing.last ?? "")
        }
        // Trying again never helps when Vision found no subject in a layer image: name the switch that does.
        let cutoutHint = missing.contains { $0.hasSuffix("cut-out") } ? " " + cutoutFix : ""
        return "Nothing was saved: \(list) \(missing.count == 1 ? "is" : "are") not ready (or Vision found nothing on this device), so the save would leave \(missing.count == 1 ? "it" : "them") out. Try again in a moment, or remove \(missing.count == 1 ? "it" : "them") from the edit.\(cutoutHint)"
    }

    /// What to do when a layer image's cut-out cannot be made.
    static let cutoutFix = "If Vision found no subject in a layer image, turn off Remove Background for that layer."
    /// Shown when Vision finds no subject in a layer image.
    static let noCutoutNote = "Vision found no subject in the layer image, so there is no cut-out. Turn off Remove Background for that layer to save the edit."
}
