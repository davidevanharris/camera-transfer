import Foundation

// Every hardware-keyboard shortcut of the app, in one pure catalogue. The Keyboard Shortcuts sheet, the
// hidden shortcut buttons of each screen (whose titles iPadOS lists while ⌘ is held) and the exported list
// all read it, so the sheet cannot say something the keys do not do. Where Apple Photos and Lightroom
// Classic disagree, Lightroom wins in Cull, Best Photos and the editors, Photos in grids and viewers; a key
// the app already had keeps working.

/// A key on the keyboard. Letters are stored in lower case.
enum ShortcutKey: Hashable, Sendable {
    case character(Character)
    case left, right, up, down
    case space, returnKey, escape, delete, tab, home, end

    /// The key as a small key cap shows it.
    var glyph: String {
        switch self {
        case .character(let c): return String(c).uppercased()
        case .left: return "←"
        case .right: return "→"
        case .up: return "↑"
        case .down: return "↓"
        case .space: return "Space"
        case .returnKey: return "Return"
        case .escape: return "Esc"
        case .delete: return "Delete"
        case .tab: return "Tab"
        case .home: return "Home"
        case .end: return "End"
        }
    }

    var isArrow: Bool {
        switch self {
        case .left, .right, .up, .down: return true
        default: return false
        }
    }
}

struct ShortcutModifiers: OptionSet, Hashable, Sendable {
    let rawValue: Int
    static let command = ShortcutModifiers(rawValue: 1)
    static let shift = ShortcutModifiers(rawValue: 2)
    static let option = ShortcutModifiers(rawValue: 4)
    static let control = ShortcutModifiers(rawValue: 8)

    /// In the order the Mac menus draw them: ⌃ ⌥ ⇧ ⌘.
    var glyphs: [String] {
        var out: [String] = []
        if contains(.control) { out.append("⌃") }
        if contains(.option) { out.append("⌥") }
        if contains(.shift) { out.append("⇧") }
        if contains(.command) { out.append("⌘") }
        return out
    }
}

/// Where a shortcut works. The sheet lists the screen you are on first.
enum ShortcutContext: String, CaseIterable, Sendable {
    case global
    case burstReview, quickReview, fullScreen
    case bestPhotos, bestViewer
    case nearby, nearbyViewer
    case photoEditor, crop
    case videoEditor
    case storyEditor, storyHome
    case importer
    case library
    case learn
    case settings

    var title: String {
        switch self {
        case .global: return "Everywhere"
        case .burstReview: return "Burst Review"
        case .quickReview: return "Quick Review"
        case .fullScreen: return "Full Screen (Cull)"
        case .bestPhotos: return "Best Photos"
        case .bestViewer: return "Best Photos: One Photo"
        case .nearby: return "Photos Near This One"
        case .nearbyViewer: return "Photos Near This One: One Photo"
        case .photoEditor: return "Photo Editor"
        case .crop: return "Crop (Photo Editor)"
        case .videoEditor: return "Video Editor"
        case .storyEditor: return "Story Edit"
        case .storyHome: return "Story"
        case .importer: return "Import"
        case .library: return "In This App"
        case .learn: return "Learn"
        case .settings: return "Settings"
        }
    }

    var group: ShortcutGroup {
        switch self {
        case .global: return .general
        case .burstReview, .quickReview, .fullScreen: return .cull
        case .bestPhotos, .bestViewer: return .bestPhotos
        case .nearby, .nearbyViewer: return .viewer
        case .photoEditor: return .editor
        case .crop: return .crop
        case .videoEditor, .storyEditor, .storyHome: return .video
        case .importer: return .importer
        case .library: return .library
        case .learn: return .learn
        case .settings: return .general
        }
    }
}

/// The areas of the sheet, in order.
enum ShortcutGroup: String, CaseIterable, Sendable {
    case cull, bestPhotos, viewer, editor, crop, video, importer, library, learn, general

    var title: String {
        switch self {
        case .cull: return "Cull / Burst Review"
        case .bestPhotos: return "Best Photos"
        case .viewer: return "Photo Viewer"
        case .editor: return "Photo Editor"
        case .crop: return "Crop"
        case .video: return "Video and Story"
        case .importer: return "Import"
        case .library: return "Library / Today / Trips"
        case .learn: return "Learn"
        case .general: return "General"
        }
    }
}

/// Which convention a key follows.
enum ShortcutMirror: String, Sendable {
    case photos = "Photos"
    case lightroom = "Lightroom"
    case finalCut = "Final Cut Pro"
    case app = "This app"
}

struct KeyShortcut: Identifiable, Hashable, Sendable {
    /// Unique: context, action and key.
    var id: String { "\(contexts.first?.rawValue ?? "").\(action).\(keyLabel)" }
    /// What it does, shared by every key for the same thing (e.g. "keep" for P and K). For Cull this is the
    /// `CullKeyAction` raw value, for the video editor the `EditorKeyAction` raw value.
    let action: String
    let title: String
    let key: ShortcutKey
    let modifiers: ShortcutModifiers
    let contexts: [ShortcutContext]
    let mirrors: ShortcutMirror
    /// The same key means something else everywhere (a ⌘ menu command); on this screen the screen's
    /// meaning wins.
    var overridesGlobal = false

    var group: ShortcutGroup { contexts.first?.group ?? .general }

    /// The key caps, modifiers first ("⇧", "⌘", "Z"). Shift-/ is drawn as "?".
    var caps: [String] {
        if key == .character("/") && modifiers == .shift { return ["?"] }
        return modifiers.glyphs + [key.glyph]
    }

    /// One string, as in a menu: "⇧⌘Z", "Space", "?".
    var keyLabel: String {
        let glyphs = caps
        guard glyphs.count > 1 else { return glyphs.first ?? "" }
        let last = glyphs.last ?? ""
        let mods = glyphs.dropLast().joined()
        return last.count > 1 ? "\(mods) \(last)" : mods + last
    }

    /// No ⌘, ⌥ or ⌃: the key also types a character, so it is off while you type in a text field.
    var isBareKey: Bool { modifiers.isDisjoint(with: [.command, .option, .control]) }

    /// The same key and modifiers (case of letters ignored).
    func sameKey(as other: KeyShortcut) -> Bool { key == other.key && modifiers == other.modifiers }
}

enum KeyShortcuts {
    // MARK: Catalogue

    private static func s(_ action: String, _ title: String, _ key: ShortcutKey, _ modifiers: ShortcutModifiers = [],
                          _ contexts: [ShortcutContext], _ mirrors: ShortcutMirror, overridesGlobal: Bool = false) -> KeyShortcut {
        KeyShortcut(action: action, title: title, key: key, modifiers: modifiers, contexts: contexts,
                    mirrors: mirrors, overridesGlobal: overridesGlobal)
    }

    private static func c(_ character: Character) -> ShortcutKey { .character(character) }

    // Keys used directly on real buttons (so the button's own disabled state applies).
    static let help = s("help", "Keyboard Shortcuts", .character("/"), .shift, [.global], .app)
    static let helpCommand = s("help", "Keyboard Shortcuts", .character("/"), .command, [.global], .photos)
    /// ⌘0: Home is the first tab, but ⌘1…⌘4 stay where they were before it was added.
    static let tabHome = s("tabHome", "Go to Home", .character("0"), .command, [.global], .photos)
    static let tabImport = s("tabImport", "Go to Import", .character("1"), .command, [.global], .photos)
    static let tabCull = s("tabCull", "Go to Cull", .character("2"), .command, [.global], .photos)
    static let tabOnDevice = s("tabOnDevice", "Go to In This App", .character("3"), .command, [.global], .photos)
    static let tabLearn = s("tabLearn", "Go to Learn", .character("4"), .command, [.global], .photos)
    static let settings = s("settings", "Settings", .character(","), .command, [.global], .photos)
    static let history = s("history", "Import History", .character("y"), .command, [.global], .app)
    static let importCard = s("importCard", "Import from a Card", .character("i"), [.command, .shift], [.global], .photos)
    static let cullLatest = s("cullLatest", "Cull the Latest Import", .character("l"), [.command, .shift], [.global], .app)
    static let bestOfToday = s("bestOfToday", "Best Photos of Today", .character("b"), [.command, .shift], [.global], .app)

    static let importMain = s("importMain", "The big button (Start Import, Resume…)", .returnKey, [], [.importer], .app)
    static let importPause = s("importPause", "Pause the import", .character("."), .command, [.importer], .app)
    static let importDetails = s("importDetails", "Show or hide the import details", .space, [], [.importer], .app)

    /// The Undo button of a done message (deleted items, Library Tools); Cull and the editors have their own ⌘Z.
    static let undoMessage = s("undoMessage", "Undo (while an Undo message shows)", .character("z"), .command, [.library, .importer], .photos)

    static let storyUndo = s("storyUndo", "Undo", .character("z"), .command, [.storyEditor], .finalCut)
    static let storyPlay = s("storyPlay", "Play or Pause", .space, [], [.storyEditor], .finalCut)
    static let storyEarlier = s("storyEarlier", "Move the moment earlier", .left, .option, [.storyEditor], .app)
    static let storyLater = s("storyLater", "Move the moment later", .right, .option, [.storyEditor], .app)
    static let storyRemove = s("storyRemove", "Remove the moment", .delete, [], [.storyEditor], .finalCut)
    static let storySave = s("storySave", "Save Video…", .character("s"), .command, [.storyEditor], .finalCut)
    static let storySearch = s("storySearch", "Search Videos", .character("f"), .command, [.storyHome], .photos)

    static let nearbyDone = s("nearbyDone", "Done (back to the photo)", .escape, [], [.nearby], .photos)

    /// Global: the Go menu and the help sheet.
    static let globalShortcuts: [KeyShortcut] = [
        help, helpCommand, tabHome, tabImport, tabCull, tabOnDevice, tabLearn, settings, history,
        importCard, cullLatest, bestOfToday
    ]

    /// Burst Review. `action` is a `CullKeyAction` raw value.
    static let burstReview: [KeyShortcut] = {
        let both: [ShortcutContext] = [.burstReview, .quickReview]
        let review: [ShortcutContext] = [.burstReview]
        return [
            s("keep", "Keep (flag as pick)", c("p"), [], both, .lightroom),
            s("keep", "Keep (flag as pick)", c("k"), [], both, .app),
            s("reject", "Reject", c("x"), [], both, .lightroom),
            s("reject", "Reject", .delete, [], both, .photos),
            s("clear", "Clear the mark (unflag)", c("u"), [], both, .lightroom),
            s("favorite", "Favorite (heart; also keeps)", c("."), [], both, .photos),
            s("keepChoice1", "First keep button (Keep Best 1, or Keep Your…)", c("1"), .shift, both, .app),
            s("keepChoice2", "Second keep button (Keep Best 2, or Keep Your… + Best 1)", c("2"), .shift, both, .app),
            s("keepChoice3", "Third keep button (Keep Your… + Best 2)", c("3"), .shift, both, .app),
            s("rate1", "Rate 1 star", c("1"), [], both, .photos),
            s("rate2", "Rate 2 stars", c("2"), [], both, .photos),
            s("rate3", "Rate 3 stars", c("3"), [], both, .photos),
            s("rate4", "Rate 4 stars", c("4"), [], both, .photos),
            s("rate5", "Rate 5 stars", c("5"), [], both, .photos),
            s("rate0", "Clear the star rating", c("0"), [], both, .photos),
            s("rejectBurst", "Reject Burst (every frame)", c("x"), .shift, both, .app),
            s("previousFrame", "Previous frame in this burst", .left, [], both, .lightroom),
            s("nextFrame", "Next frame in this burst", .right, [], both, .lightroom),
            s("previousBurst", "Previous burst", .up, [], both, .app),
            s("nextBurst", "Next burst", .down, [], both, .app),
            s("previousBurst", "Previous burst", .left, .command, both, .lightroom),
            s("nextBurst", "Next burst", .right, .command, both, .lightroom),
            s("nextUndecidedBurst", "Next Burst (the next that needs review)", .returnKey, [], both, .app),
            s("toggleZoom", "Focus Check (100%) or Fit", .space, [], both, .lightroom),
            s("toggleZoom", "Focus Check (100%) or Fit", c("z"), [], both, .lightroom),
            s("undo", "Undo", c("z"), .command, both, .photos),
            s("redo", "Redo", c("z"), [.command, .shift], both, .photos),
            s("compare", "Compare or Single Photo", c("c"), [], review, .lightroom),
            s("singlePhoto", "Single Photo (leave Compare)", c("e"), [], review, .lightroom),
            s("peaking", "Focus Peaking", c("f"), [], review, .app),
            s("headLock", "Lock zoom on the eye / head", c("h"), [], review, .app),
            s("clipping", "Clipping Warning", c("j"), [], review, .lightroom),
            s("details", "Details (camera settings and scores)", c("i"), [], review, .lightroom),
            s("details", "Details (camera settings and scores)", c("i"), .command, review, .photos),
            s("fullScreen", "Full Screen", c("f"), .shift, review, .lightroom),
            s("edit", "Edit the photo", c("d"), [], review, .lightroom),
            s("crop", "Crop the photo", c("r"), [], review, .lightroom),
            s("nearby", "Photos Near This One", c("n"), [], review, .app),
            s("addToAlbum", "Put in the \"Look at This\" album (Photos)", c("b"), [], review, .lightroom),
            s("acceptSuggestions", "Accept Suggestions for this burst", c("a"), [], review, .app),
            s("rejectRest", "Reject the Others (keeps the picks)", c("x"), .option, review, .app),
            s("mergePrevious", "Merge with previous burst", .up, .option, review, .app),
            s("mergeNext", "Merge with next burst", .down, .option, review, .app),
            s("split", "Start a new burst at this frame", c("s"), [], review, .app)
        ]
    }()

    /// Full Screen from Cull. `action` names a `CullFullScreenCommand` (see `CullFullScreenCommand.shortcutAction`).
    static let fullScreen: [KeyShortcut] = {
        let fs: [ShortcutContext] = [.fullScreen]
        return [
            s("close", "Close Full Screen", .escape, [], fs, .photos),
            s("step-1", "Previous photo", .left, [], fs, .lightroom),
            s("step1", "Next photo", .right, [], fs, .lightroom),
            s("switchPane", "Switch the active side (Compare)", .tab, [], fs, .app),
            s("toggleCompare", "Compare or Single Photo", c("c"), [], fs, .lightroom),
            s("keepAOnly", "Keep A only (Compare)", c("1"), [], fs, .app),
            s("keepBOnly", "Keep B only (Compare)", c("2"), [], fs, .app),
            s("keepBoth", "Keep both (Compare)", c("b"), [], fs, .app),
            s("focusCheck", "Focus Check", c("f"), [], fs, .app),
            s("linkedZoom", "Linked zoom (Compare)", c("l"), [], fs, .app),
            s("keep", "Keep", c("p"), [], fs, .lightroom),
            s("keep", "Keep", c("k"), [], fs, .app),
            s("reject", "Reject", c("x"), [], fs, .lightroom),
            s("reject", "Reject", .delete, [], fs, .photos),
            s("clear", "Clear the mark", c("u"), [], fs, .lightroom),
            s("favorite", "Favorite", c("."), [], fs, .photos),
            s("toggleZoom", "Zoom to 100% or Fit", .space, [], fs, .lightroom),
            s("toggleZoom", "Zoom to 100% or Fit", c("z"), [], fs, .lightroom),
            s("undo", "Undo", c("z"), .command, fs, .photos),
            s("redo", "Redo", c("z"), [.command, .shift], fs, .photos)
        ]
    }()

    /// Best Photos: the list and the one-photo viewer.
    static let bestPhotos: [KeyShortcut] = {
        let list: [ShortcutContext] = [.bestPhotos]
        let viewer: [ShortcutContext] = [.bestViewer]
        return [
            s("grid", "Grid or Large Photos", c("g"), [], list, .lightroom),
            s("undo", "Undo", c("z"), .command, list, .photos),
            s("close", "Close", .escape, [], viewer, .photos),
            s("previous", "Previous photo", .left, [], viewer, .photos),
            s("next", "Next photo", .right, [], viewer, .photos),
            s("favorite", "Favorite or Remove Favorite", c("."), [], viewer, .photos),
            s("rate1", "Rate 1 star", c("1"), [], viewer, .photos),
            s("rate2", "Rate 2 stars", c("2"), [], viewer, .photos),
            s("rate3", "Rate 3 stars", c("3"), [], viewer, .photos),
            s("rate4", "Rate 4 stars", c("4"), [], viewer, .photos),
            s("rate5", "Rate 5 stars", c("5"), [], viewer, .photos),
            s("rate0", "Clear the star rating", c("0"), [], viewer, .photos),
            s("toggleZoom", "Zoom to 100% or Fit", .space, [], viewer, .lightroom),
            s("toggleZoom", "Zoom to 100% or Fit", c("z"), [], viewer, .lightroom),
            s("notThisOne", "Not This One (hide it from the list)", c("x"), [], viewer, .lightroom),
            s("edit", "Edit the photo", c("d"), [], viewer, .lightroom),
            s("crop", "Crop the photo", c("r"), [], viewer, .lightroom),
            s("nearby", "Photos Near This One", c("n"), [], viewer, .app)
        ]
    }()

    /// Photos Near This One: the grid and the one-photo viewer (Photos rules here).
    static let nearby: [KeyShortcut] = {
        let viewer: [ShortcutContext] = [.nearbyViewer]
        return [
            nearbyDone,
            s("close", "Back to Photos Near This One", .escape, [], viewer, .photos),
            s("previous", "Previous photo", .left, [], viewer, .photos),
            s("next", "Next photo", .right, [], viewer, .photos),
            s("favorite", "Favorite or Remove Favorite", c("."), [], viewer, .photos),
            s("toggleZoom", "Zoom to 100% or Fit", .space, [], viewer, .photos),
            s("toggleZoom", "Zoom to 100% or Fit", c("z"), [], viewer, .photos),
            s("edit", "Edit the photo", .returnKey, [], viewer, .photos),
            s("crop", "Crop the photo", c("c"), [], viewer, .photos),
            s("bars", "Show or hide the controls", c("t"), [], viewer, .lightroom)
        ]
    }()

    /// The photo editor (Lightroom first) and its crop tool.
    static let photoEditor: [KeyShortcut] = {
        let ed: [ShortcutContext] = [.photoEditor]
        let crop: [ShortcutContext] = [.crop]
        return [
            s("close", "Close the editor", .escape, [], ed, .photos),
            s("undo", "Undo", c("z"), .command, ed, .photos),
            s("redo", "Redo", c("z"), [.command, .shift], ed, .photos),
            s("save", "Save…", c("s"), .command, ed, .photos),
            s("save", "Save… (Export)", c("e"), [.command, .shift], ed, .lightroom),
            s("copyEdits", "Copy Edits…", c("c"), [.command, .shift], ed, .lightroom),
            s("pasteEdits", "Paste Edits", c("v"), [.command, .shift], ed, .lightroom),
            s("showOriginal", "Show Original", c("\\"), [], ed, .lightroom),
            s("showOriginal", "Show Original", c("m"), [], ed, .photos),
            s("beforeAfter", "Before and After Split", c("y"), [], ed, .lightroom),
            s("clipping", "Show Clipping", c("j"), [], ed, .lightroom),
            s("resetAll", "Reset All Edits", c("r"), [.command, .shift], ed, .lightroom),
            s("rotateLeft", "Rotate Left", c("["), .command, ed, .lightroom),
            s("rotateRight", "Rotate Right", c("]"), .command, ed, .lightroom),
            s("rotateLeft", "Rotate Left", c("r"), .command, ed, .photos),
            s("sectionLight", "Light (Adjust)", c("a"), [], ed, .photos),
            s("sectionCrop", "Crop", c("r"), [], ed, .lightroom),
            s("sectionCrop", "Crop", c("c"), [], ed, .photos),
            s("sectionMasks", "Masks", c("k"), [], ed, .lightroom),
            s("sectionRetouch", "Retouch", c("q"), [], ed, .lightroom),
            s("presets", "Presets…", c("p"), [.command, .option], ed, .app),
            s("versions", "Versions…", c("v"), [.command, .option], ed, .app),
            s("historySheet", "History…", c("h"), [.command, .option], ed, .app),
            // ⌘1…⌘9 pick the tool in the order of the tool strip (over the Go menu's tabs while the editor is open).
            s("section1", "First tool (in the strip's order)", c("1"), .command, ed, .app, overridesGlobal: true),
            s("section2", "Second tool", c("2"), .command, ed, .app, overridesGlobal: true),
            s("section3", "Third tool", c("3"), .command, ed, .app, overridesGlobal: true),
            s("section4", "Fourth tool", c("4"), .command, ed, .app, overridesGlobal: true),
            s("section5", "Fifth tool", c("5"), .command, ed, .app),
            s("section6", "Sixth tool", c("6"), .command, ed, .app),
            s("section7", "Seventh tool", c("7"), .command, ed, .app),
            s("section8", "Eighth tool", c("8"), .command, ed, .app),
            s("section9", "Ninth tool", c("9"), .command, ed, .app),
            s("cropFlipH", "Flip Horizontal", c("h"), .shift, crop, .app),
            s("cropFlipV", "Flip Vertical", c("v"), .shift, crop, .app),
            s("cropStraighten", "Auto Straighten", c("a"), .shift, crop, .app),
            s("cropReset", "Reset Crop", c("r"), [.command, .option], crop, .lightroom)
        ]
    }()

    /// The video editor (Final Cut Pro keys). `action` is an `EditorKeyAction` raw value.
    static let videoEditor: [KeyShortcut] = {
        let v: [ShortcutContext] = [.videoEditor]
        return [
            s("playPause", "Play or Pause", .space, [], v, .finalCut),
            s("playBackward", "Play Backwards (again: faster)", c("j"), [], v, .finalCut),
            s("stop", "Stop", c("k"), [], v, .finalCut),
            s("playForward", "Play Forwards (again: faster)", c("l"), [], v, .finalCut),
            s("previousFrame", "Back One Frame", .left, [], v, .finalCut),
            s("previousFrame", "Back One Frame", c(","), [], v, .finalCut),
            s("nextFrame", "Forward One Frame", .right, [], v, .finalCut),
            s("nextFrame", "Forward One Frame", c("."), [], v, .finalCut),
            s("previousEdit", "Previous Edit Point", .up, [], v, .finalCut),
            s("nextEdit", "Next Edit Point", .down, [], v, .finalCut),
            s("goToStart", "Go to Start", .home, [], v, .finalCut),
            s("goToEnd", "Go to End", .end, [], v, .finalCut),
            s("trimStart", "Trim Start to Playhead", c("i"), [], v, .finalCut),
            s("trimEnd", "Trim End to Playhead", c("o"), [], v, .finalCut),
            s("rangeStart", "Set Range Start", c("i"), .shift, v, .finalCut),
            s("rangeEnd", "Set Range End", c("o"), .shift, v, .finalCut),
            s("selectClipRange", "Select the Clip's Range", c("x"), [], v, .finalCut),
            s("clearRange", "Clear Range", c("x"), .option, v, .finalCut),
            s("blade", "Split at Playhead", c("b"), [], v, .finalCut),
            s("addMarker", "Add Marker", c("m"), [], v, .finalCut),
            s("toggleSnapping", "Snapping On or Off", c("n"), [], v, .finalCut),
            s("delete", "Delete (Close Gap)", .delete, [], v, .finalCut),
            s("replaceWithGap", "Replace with Gap", .delete, .shift, v, .finalCut),
            s("duplicate", "Duplicate", c("d"), .command, v, .finalCut),
            s("undo", "Undo", c("z"), .command, v, .finalCut),
            s("redo", "Redo", c("z"), [.command, .shift], v, .finalCut),
            s("copyAttributes", "Copy Attributes", c("c"), .command, v, .finalCut),
            s("pasteAttributes", "Paste Attributes", c("v"), [.command, .option], v, .finalCut),
            s("zoomIn", "Zoom In", c("="), .command, v, .finalCut),
            s("zoomOut", "Zoom Out", c("-"), .command, v, .finalCut),
            s("zoomToFit", "Zoom to Fit", c("z"), .shift, v, .finalCut),
            s("save", "Save Now", c("s"), .command, v, .finalCut),
            s("export", "Export", c("e"), .command, v, .finalCut),
            s("deselect", "Deselect", .escape, [], v, .finalCut)
        ]
    }()

    static let story: [KeyShortcut] = [storyUndo, storyPlay, storyEarlier, storyLater, storyRemove, storySave, storySearch]
    static let importer: [KeyShortcut] = [importMain, importPause, importDetails]
    static let library: [KeyShortcut] = [undoMessage]

    /// Every shortcut, in the order the sheet lists them.
    static let all: [KeyShortcut] = globalShortcuts + burstReview + fullScreen + bestPhotos + nearby + photoEditor
        + videoEditor + story + importer + library

    // MARK: Lookup

    static func entries(in context: ShortcutContext) -> [KeyShortcut] {
        all.filter { $0.contexts.contains(context) }
    }

    /// The entry for a key press on a screen, exactly (no global fallback).
    static func entry(for key: ShortcutKey, modifiers: ShortcutModifiers, in context: ShortcutContext) -> KeyShortcut? {
        let normalised = normalise(key)
        return entries(in: context).first { $0.key == normalised && $0.modifiers == modifiers }
    }

    /// Letters compare in lower case.
    static func normalise(_ key: ShortcutKey) -> ShortcutKey {
        if case .character(let c) = key, let lower = String(c).lowercased().first { return .character(lower) }
        return key
    }
}

// MARK: - The help sheet's content

struct ShortcutHelpRow: Identifiable, Equatable, Sendable {
    var id: String { "\(context.rawValue).\(action)" }
    let context: ShortcutContext
    let action: String
    let title: String
    /// One entry per key that does it, each a list of key caps.
    let keys: [[String]]
    let mirrors: [ShortcutMirror]
}

struct ShortcutHelpSection: Identifiable, Equatable, Sendable {
    var id: String { context.rawValue }
    let context: ShortcutContext
    let title: String
    let isCurrent: Bool
    let rows: [ShortcutHelpRow]
}

enum ShortcutHelp {
    /// The sheet: the screen you are on first, then the ones that work everywhere, then every other area
    /// in `ShortcutGroup` order. `query` filters by action name or key ("⌘Z", "crop").
    static func sections(current: [ShortcutContext], query: String = "") -> [ShortcutHelpSection] {
        let currentScreens = current.filter { $0 != .global }
        var order: [ShortcutContext] = currentScreens
        if !order.contains(.global) { order.append(.global) }
        for group in ShortcutGroup.allCases {
            for context in ShortcutContext.allCases where context.group == group && !order.contains(context) {
                order.append(context)
            }
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return order.compactMap { context in
            let rows = rows(for: context).filter { row in
                trimmed.isEmpty
                    || row.title.lowercased().contains(trimmed)
                    || row.keys.contains { $0.joined().lowercased().contains(trimmed) }
            }
            guard !rows.isEmpty else { return nil }
            let isCurrent = currentScreens.contains(context)
            return ShortcutHelpSection(context: context,
                                       title: isCurrent ? "This Screen: \(context.title)" : context.title,
                                       isCurrent: isCurrent, rows: rows)
        }
    }

    /// One row per action, its keys in catalogue order.
    static func rows(for context: ShortcutContext) -> [ShortcutHelpRow] {
        var rows: [ShortcutHelpRow] = []
        for entry in KeyShortcuts.entries(in: context) {
            if let index = rows.firstIndex(where: { $0.action == entry.action }) {
                let row = rows[index]
                rows[index] = ShortcutHelpRow(context: context, action: row.action, title: row.title,
                                              keys: row.keys + [entry.caps],
                                              mirrors: row.mirrors.contains(entry.mirrors) ? row.mirrors : row.mirrors + [entry.mirrors])
            } else {
                rows.append(ShortcutHelpRow(context: context, action: entry.action, title: entry.title,
                                            keys: [entry.caps], mirrors: [entry.mirrors]))
            }
        }
        return rows
    }

    /// Whether a shortcut may fire: keys that type a character are off while a text field has the cursor.
    static func isAllowed(_ shortcut: KeyShortcut, whileTyping typing: Bool) -> Bool {
        !typing || !shortcut.isBareKey
    }

    /// A key on a real button: off while what the screen presented covers it, and (keys that type) while typing.
    static func isActive(_ shortcut: KeyShortcut, presenterKeysOn: Bool, whileTyping typing: Bool) -> Bool {
        presenterKeysOn && isAllowed(shortcut, whileTyping: typing)
    }

    /// Every shortcut as Markdown tables, one per screen, grouped by area.
    static func markdown() -> String {
        var out = "# Keyboard Shortcuts\n\nPress ? (or ⌘/) on any screen to see these in the app. Keys that type a letter are off while you type in a text field.\n"
        for group in ShortcutGroup.allCases {
            let contexts = ShortcutContext.allCases.filter { $0.group == group }
            let tables = contexts.map { ($0, rows(for: $0)) }.filter { !$0.1.isEmpty }
            guard !tables.isEmpty else { continue }
            out += "\n## \(group.title)\n"
            for (context, rows) in tables {
                out += "\n### \(context.title)\n\n| Action | Key | Mirrors |\n|---|---|---|\n"
                for row in rows {
                    let keys = row.keys.map { caps -> String in
                        let label = caps.count > 1 ? caps.joined(separator: " ") : (caps.first ?? "")
                        return "`\(label.replacingOccurrences(of: "|", with: "\\|"))`"
                    }.joined(separator: " or ")
                    out += "| \(row.title) | \(keys) | \(row.mirrors.map(\.rawValue).joined(separator: ", ")) |\n"
                }
            }
        }
        return out
    }
}

/// A screen's own keys stay in the window while a sheet or full-screen cover it presented is on top (its
/// hidden key buttons are still there). They are on only while nothing it presented covers it, so a key
/// in the photo editor opened from Burst Review never also rejects or keeps photos behind it.
enum ShortcutCover {
    static func presenterKeysOn(covers: [Bool]) -> Bool { !covers.contains(true) }
}
