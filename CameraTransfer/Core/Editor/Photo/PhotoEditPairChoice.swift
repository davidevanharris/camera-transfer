import Foundation
import Photos

// Which file of a Photos item the editor opens. A camera's RAW+JPEG pair is one Photos item with two
// files: the main one (usually the JPEG) and an alternate (usually the RAW). Photos hands the editor
// the main one; the user can choose the other, remembered as a default. The decisions are pure (for
// tests); reading the other file is in `PhotoEditPairFiles`.

/// The two files of a pair, by what they are rather than by Photos' roles.
enum PhotoEditPairFile: String, CaseIterable, Sendable {
    case raw
    /// The JPEG or HEIF the camera made.
    case processed
}

/// What a file resource of a Photos item is, for the editor.
enum PhotoEditResourceRole: Sendable, Equatable {
    case main
    case alternate
    case other

    init(_ type: PHAssetResourceType) {
        switch type {
        case .photo: self = .main
        case .alternatePhoto: self = .alternate
        default: self = .other
        }
    }
}

/// A RAW+JPEG (or RAW+HEIF) pair: exactly one main photo and one alternate, one of them RAW.
struct PhotoEditPair: Equatable, Sendable {
    let mainIsRAW: Bool
    let mainName: String
    let alternateName: String

    /// What the main file is.
    var mainFile: PhotoEditPairFile { mainIsRAW ? .raw : .processed }

    /// The kind of the processed file ("JPEG", "HEIF").
    var processedKind: String { PhotoEditOpenedFile.kind(fileName: mainIsRAW ? alternateName : mainName) }
}

enum PhotoEditPairChoice {
    /// The remembered choice (`PhotoEditPairFile` raw value); absent until the user chooses.
    static let key = "photoEditPairPreferredFile"

    /// The pair among an item's resources, nil when it is not a RAW+JPEG/HEIF pair.
    static func pair(_ resources: [(role: PhotoEditResourceRole, name: String)]) -> PhotoEditPair? {
        let mains = resources.filter { $0.role == .main }
        let alternates = resources.filter { $0.role == .alternate }
        guard mains.count == 1, alternates.count == 1, let main = mains.first, let alternate = alternates.first else { return nil }
        let mainRAW = isRAW(main.name), alternateRAW = isRAW(alternate.name)
        // Exactly one RAW; the other must be a photo the editor opens (not two RAWs, not a video).
        guard mainRAW != alternateRAW else { return nil }
        let other = mainRAW ? alternate.name : main.name
        guard isProcessedPhoto(other) else { return nil }
        return PhotoEditPair(mainIsRAW: mainRAW, mainName: main.name, alternateName: alternate.name)
    }

    /// The choice is offered only for a pair with no edit saved in Photos: an edit there was made on
    /// the main file, so it would not fit the other one.
    static func choiceOffered(pair: PhotoEditPair?, hasAdjustments: Bool) -> Bool {
        pair != nil && !hasAdjustments
    }

    /// Whether the editor opens the alternate file instead of the main one.
    static func opensAlternate(pair: PhotoEditPair?, preference: PhotoEditPairFile?, hasAdjustments: Bool) -> Bool {
        guard let pair, let preference, choiceOffered(pair: pair, hasAdjustments: hasAdjustments) else { return false }
        return preference != pair.mainFile
    }

    static func load(_ defaults: UserDefaults = .standard) -> PhotoEditPairFile? {
        defaults.string(forKey: key).flatMap(PhotoEditPairFile.init(rawValue:))
    }

    static func save(_ file: PhotoEditPairFile, _ defaults: UserDefaults = .standard) {
        defaults.set(file.rawValue, forKey: key)
    }

    static func isRAW(_ name: String) -> Bool { FileKind.classify(filename: name) == .raw }

    private static func isProcessedPhoto(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return FileKind.classify(filename: name) == .jpeg || ["heic", "heif", "hif"].contains(ext)
    }
}

/// The line saying which file is open ("Editing the RAW").
enum PhotoEditOpenedFile {
    /// "RAW", "JPEG", "HEIF", "PNG", "TIFF", or "photo".
    static func kind(fileName: String) -> String {
        if FileKind.classify(filename: fileName) == .raw { return "RAW" }
        switch (fileName as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": return "JPEG"
        case "heic", "heif", "hif": return "HEIF"
        case "png": return "PNG"
        case "tif", "tiff": return "TIFF"
        default: return "photo"
        }
    }

    /// `otherAppEdit`: Photos handed over the version edited in Photos or another app.
    static func line(fileName: String, otherAppEdit: Bool) -> String {
        let k = kind(fileName: fileName)
        if otherAppEdit { return "Editing the version edited in Photos (\(k))" }
        return k == "photo" ? "Editing the photo" : "Editing the \(k)"
    }

    /// The button that opens the other file of a pair.
    static func switchTitle(to file: PhotoEditPairFile, pair: PhotoEditPair) -> String {
        file == .raw ? "Edit RAW Instead" : "Edit \(pair.processedKind) Instead"
    }

    /// Why there is no choice for a pair (an edit is saved in Photos).
    static let noChoiceWithPhotosEdit = "The RAW can be chosen only while the photo has no edit saved in Photos."
}

/// Reads the alternate file of a pair into a temporary folder of this app, offline unless iCloud
/// originals are allowed (`PhotoEditOriginal.writePairFile`). One file at a time: earlier ones are removed first, and when the editor closes.
enum PhotoEditPairFiles {
    static var folder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Photo Edit Pair Files", isDirectory: true)
    }

    static func removeAll() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A safe file name from a resource's original name.
    static func fileName(_ original: String) -> String {
        let last = (original as NSString).lastPathComponent
        return last.isEmpty || last == "." || last == ".." ? "Photo.dng" : last
    }
}
