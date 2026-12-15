import Foundation

// Video editor: hardware keyboard shortcuts (pure, tested). Close to Final Cut Pro where the app's own
// key table (Cull spec §7) does not say otherwise.

enum EditorKey: Hashable, Sendable {
    case character(Character)
    case space, left, right, up, down, delete, escape, home, end, returnKey
}

struct EditorKeyModifiers: OptionSet, Hashable, Sendable {
    let rawValue: Int
    static let command = EditorKeyModifiers(rawValue: 1)
    static let shift = EditorKeyModifiers(rawValue: 2)
    static let option = EditorKeyModifiers(rawValue: 4)
}

enum EditorKeyAction: String, CaseIterable, Sendable {
    case playPause, playBackward, stop, playForward
    case previousFrame, nextFrame, previousEdit, nextEdit, goToStart, goToEnd
    case trimStart, trimEnd, rangeStart, rangeEnd, selectClipRange, clearRange
    case blade, addMarker, toggleSnapping, delete, replaceWithGap, duplicate
    case undo, redo, copyAttributes, pasteAttributes
    case zoomIn, zoomOut, zoomToFit, save, export, deselect, showShortcuts

    /// Shown in Keyboard Shortcuts and the ⌘-hold overlay.
    var title: String {
        switch self {
        case .playPause: return "Play or Pause"
        case .playBackward: return "Play Backwards (press again: faster)"
        case .stop: return "Stop"
        case .playForward: return "Play Forwards (press again: faster)"
        case .previousFrame: return "Back One Frame"
        case .nextFrame: return "Forward One Frame"
        case .previousEdit: return "Previous Edit Point"
        case .nextEdit: return "Next Edit Point"
        case .goToStart: return "Go to Start"
        case .goToEnd: return "Go to End"
        case .trimStart: return "Trim Start to Playhead"
        case .trimEnd: return "Trim End to Playhead"
        case .rangeStart: return "Set Range Start"
        case .rangeEnd: return "Set Range End"
        case .selectClipRange: return "Select the Clip's Range"
        case .clearRange: return "Clear Range"
        case .blade: return "Split at Playhead"
        case .addMarker: return "Add Marker"
        case .toggleSnapping: return "Snapping On or Off"
        case .delete: return "Delete (Close Gap)"
        case .replaceWithGap: return "Replace with Gap"
        case .duplicate: return "Duplicate"
        case .undo: return "Undo"
        case .redo: return "Redo"
        case .copyAttributes: return "Copy Attributes"
        case .pasteAttributes: return "Paste Attributes"
        case .zoomIn: return "Zoom In"
        case .zoomOut: return "Zoom Out"
        case .zoomToFit: return "Zoom to Fit"
        case .save: return "Save Now"
        case .export: return "Export"
        case .deselect: return "Deselect"
        case .showShortcuts: return "Keyboard Shortcuts"
        }
    }

    var keys: String {
        switch self {
        case .playPause: return "Space"
        case .playBackward: return "J"
        case .stop: return "K"
        case .playForward: return "L"
        case .previousFrame: return ", or ←"
        case .nextFrame: return ". or →"
        case .previousEdit: return "↑"
        case .nextEdit: return "↓"
        case .goToStart: return "Home"
        case .goToEnd: return "End"
        case .trimStart: return "I"
        case .trimEnd: return "O"
        case .rangeStart: return "⇧I"
        case .rangeEnd: return "⇧O"
        case .selectClipRange: return "X"
        case .clearRange: return "⌥X"
        case .blade: return "B"
        case .addMarker: return "M"
        case .toggleSnapping: return "N"
        case .delete: return "Delete"
        case .replaceWithGap: return "⇧Delete"
        case .duplicate: return "⌘D"
        case .undo: return "⌘Z"
        case .redo: return "⇧⌘Z"
        case .copyAttributes: return "⌘C"
        case .pasteAttributes: return "⌥⌘V"
        case .zoomIn: return "⌘="
        case .zoomOut: return "⌘−"
        case .zoomToFit: return "⇧Z"
        case .save: return "⌘S"
        case .export: return "⌘E"
        case .deselect: return "Esc"
        case .showShortcuts: return "⌘/"
        }
    }
}

enum EditorKeyMap {
    static func action(for key: EditorKey, modifiers: EditorKeyModifiers) -> EditorKeyAction? {
        let command = modifiers.contains(.command)
        let shift = modifiers.contains(.shift)
        let option = modifiers.contains(.option)
        switch key {
        case .space: return command ? nil : .playPause
        case .left: return command ? .previousEdit : .previousFrame
        case .right: return command ? .nextEdit : .nextFrame
        case .up: return .previousEdit
        case .down: return .nextEdit
        case .home: return .goToStart
        case .end: return .goToEnd
        case .delete: return shift ? .replaceWithGap : .delete
        case .escape: return .deselect
        case .returnKey: return nil
        case .character(let raw):
            let c = raw.lowercased().first ?? raw
            if command {
                switch c {
                case "z": return shift ? .redo : .undo
                case "c": return .copyAttributes
                case "v": return option ? .pasteAttributes : nil
                case "d": return .duplicate
                case "=", "+": return .zoomIn
                case "-": return .zoomOut
                case "s": return .save
                case "e": return .export
                case "/", "?": return .showShortcuts
                default: return nil
                }
            }
            switch c {
            case "j": return .playBackward
            case "k": return .stop
            case "l": return .playForward
            case "i": return shift ? .rangeStart : .trimStart
            case "o": return shift ? .rangeEnd : .trimEnd
            case "x": return option ? .clearRange : .selectClipRange
            case "b": return .blade
            case "m": return .addMarker
            case "n": return .toggleSnapping
            case ",", "<": return .previousFrame
            case ".", ">": return .nextFrame
            case "z": return shift ? .zoomToFit : nil
            case "\u{7F}", "\u{8}": return shift ? .replaceWithGap : .delete
            default: return nil
            }
        }
    }
}
