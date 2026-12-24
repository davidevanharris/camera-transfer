import Foundation

/// Hardware keyboard in review (iPad). Pure mapping from a key press to an action, so it can be tested.
/// Left / right only move between frames of the current burst (and stop at the ends); moving between
/// bursts is a separate key (up / down, or ⌘← / ⌘→).
enum CullKey: Hashable, Sendable {
    case left, right, up, down, space, returnKey, tab, escape
    case character(Character)
}

struct CullKeyModifiers: OptionSet, Hashable, Sendable {
    let rawValue: Int
    static let command = CullKeyModifiers(rawValue: 1)
    static let shift = CullKeyModifiers(rawValue: 2)
    static let option = CullKeyModifiers(rawValue: 4)
    static let control = CullKeyModifiers(rawValue: 8)
}

enum CullKeyAction: String, CaseIterable, Sendable {
    case keep, reject, clear
    case previousFrame, nextFrame
    case previousBurst, nextBurst, nextUndecidedBurst
    case toggleZoom, compare, peaking, headLock
    case undo, redo
    case rejectBurst
    case favorite
    case keepBest1, keepBest2

    var title: String {
        switch self {
        case .keep: return "Keep"
        case .reject: return "Reject"
        case .clear: return "Clear decision"
        case .previousFrame: return "Previous frame (in this burst)"
        case .nextFrame: return "Next frame (in this burst)"
        case .previousBurst: return "Previous burst"
        case .nextBurst: return "Next burst"
        case .nextUndecidedBurst: return "Next burst that needs review"
        case .toggleZoom: return "Focus Check (100%) / fit"
        case .compare: return "Compare"
        case .peaking: return "Focus peaking"
        case .headLock: return "Lock zoom on the eye / head"
        case .undo: return "Undo"
        case .redo: return "Redo"
        case .rejectBurst: return "Reject whole burst"
        case .favorite: return "Favorite (heart; also keeps)"
        case .keepBest1: return "Keep Best 1, set the rest aside"
        case .keepBest2: return "Keep Best 2, set the rest aside"
        }
    }
}

enum CullKeyMap {
    static func action(for key: CullKey, modifiers: CullKeyModifiers = []) -> CullKeyAction? {
        let command = modifiers.contains(.command)
        let shift = modifiers.contains(.shift)
        switch key {
        case .left: return command ? .previousBurst : .previousFrame
        case .right: return command ? .nextBurst : .nextFrame
        case .up: return .previousBurst
        case .down: return .nextBurst
        case .space: return command ? nil : .toggleZoom
        case .returnKey, .tab: return command ? nil : .nextUndecidedBurst
        case .escape: return nil
        case .character(let character):
            switch String(character).lowercased() {
            case "z" where command: return shift ? .redo : .undo
            case _ where command: return nil
            case "k", "p": return .keep
            case "x": return shift ? .rejectBurst : .reject
            case "u": return .clear
            case "c": return .compare
            case "f": return .peaking
            case "h": return .headLock
            // "." as in Apple Photos (F is focus peaking here).
            case ".": return .favorite
            // Plain 1 and 2 (⌘1 / ⌘2 are the shell's tabs).
            case "1": return .keepBest1
            case "2": return .keepBest2
            default: return nil
            }
        }
    }

    /// The list shown in the shortcuts sheet and in the ⌘ overlay.
    static let help: [(keys: String, action: CullKeyAction)] = [
        ("K or P", .keep),
        (".", .favorite),
        ("1", .keepBest1),
        ("2", .keepBest2),
        ("X", .reject),
        ("U", .clear),
        ("Shift-X", .rejectBurst),
        ("← / →", .previousFrame),
        ("↑ / ↓ or ⌘← / ⌘→", .nextBurst),
        ("Return", .nextUndecidedBurst),
        ("Space", .toggleZoom),
        ("C", .compare),
        ("F", .peaking),
        ("H", .headLock),
        ("⌘Z / ⇧⌘Z", .undo)
    ]

    /// Steps within a burst and stops at the ends (nil = stay).
    static func step(from index: Int, by offset: Int, count: Int) -> Int? {
        let target = index + offset
        return (0..<count).contains(target) ? target : nil
    }
}
