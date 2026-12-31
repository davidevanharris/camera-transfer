import Foundation

/// Hardware keyboard in review (iPad). Pure mapping from a key press to an action, so it can be tested.
/// Left / right only move between frames of the current burst (and stop at the ends); moving between
/// bursts is a separate key (up / down, or ⌘← / ⌘→).
enum CullKey: Hashable, Sendable {
    case left, right, up, down, space, returnKey, tab, escape, delete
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
    /// The keep buttons under the photo by position (Keep Best 1 / 2, or Keep Your K / + Best 1 / + Best 2).
    case keepChoice1, keepChoice2, keepChoice3
    // Added with the app-wide shortcut catalogue (`KeyShortcuts.burstReview`): the same code paths as
    // the buttons and menu items of Burst Review.
    case singlePhoto, edit, crop, nearby, details, clipping, fullScreen, addToAlbum
    case acceptSuggestions, rejectRest, mergePrevious, mergeNext, split
    /// Star ratings: 0 clears, 1 to 5 rate (as in Apple Photos and Lightroom).
    case rate0, rate1, rate2, rate3, rate4, rate5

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
        case .keepChoice1: return "First keep button (Keep Best 1, or Keep Your…)"
        case .keepChoice2: return "Second keep button (Keep Best 2, or Keep Your… + Best 1)"
        case .keepChoice3: return "Third keep button (Keep Your… + Best 2)"
        case .singlePhoto: return "Single Photo (leave Compare)"
        case .edit: return "Edit the photo"
        case .crop: return "Crop the photo"
        case .nearby: return "Photos Near This One"
        case .details: return "Details"
        case .clipping: return "Clipping Warning"
        case .fullScreen: return "Full Screen"
        case .addToAlbum: return "Put in the \"Look at This\" album"
        case .acceptSuggestions: return "Accept Suggestions"
        case .rejectRest: return "Reject the Others"
        case .mergePrevious: return "Merge with previous burst"
        case .mergeNext: return "Merge with next burst"
        case .split: return "Start a new burst at this frame"
        case .rate0: return "Clear the star rating"
        case .rate1: return "Rate 1 star"
        case .rate2: return "Rate 2 stars"
        case .rate3: return "Rate 3 stars"
        case .rate4: return "Rate 4 stars"
        case .rate5: return "Rate 5 stars"
        }
    }
}

enum CullKeyMap {
    static func action(for key: CullKey, modifiers: CullKeyModifiers = []) -> CullKeyAction? {
        let command = modifiers.contains(.command)
        let shift = modifiers.contains(.shift)
        let option = modifiers.contains(.option)
        switch key {
        case .left: return command ? .previousBurst : .previousFrame
        case .right: return command ? .nextBurst : .nextFrame
        case .up: return option && !command ? .mergePrevious : .previousBurst
        case .down: return option && !command ? .mergeNext : .nextBurst
        case .space: return command ? nil : .toggleZoom
        case .returnKey, .tab: return command ? nil : .nextUndecidedBurst
        case .escape: return nil
        // Delete marks the photo rejected, as Delete does in Photos; nothing is deleted here (only Finish deletes).
        case .delete: return command ? nil : .reject
        case .character(let character):
            switch String(character).lowercased() {
            case "z" where command: return shift ? .redo : .undo
            case "i" where command: return shift ? nil : .details
            case _ where command: return nil
            case "k", "p": return .keep
            case "x" where option: return .rejectRest
            case "x": return shift ? .rejectBurst : .reject
            case "u": return .clear
            case "c": return .compare
            // F stays Focus Peaking; Shift-F is Full Screen (Lightroom's screen-mode key).
            case "f": return shift ? .fullScreen : .peaking
            case "h": return .headLock
            // "." as in Apple Photos (F is focus peaking here).
            case ".": return .favorite
            // Number keys rate, as in Photos and Lightroom (⌘1 / ⌘2 are the shell's tabs); Shift with 1, 2 or 3 is
            // the keep button in that place. A hardware keyboard may report Shift-1 as "!", Shift-2 as "@" and
            // Shift-3 as "#" (US layout).
            case "1": return shift ? .keepChoice1 : .rate1
            case "2": return shift ? .keepChoice2 : .rate2
            case "3": return shift ? .keepChoice3 : .rate3
            case "!": return .keepChoice1
            case "@": return .keepChoice2
            case "#": return .keepChoice3
            case "4" where !shift: return .rate4
            case "5" where !shift: return .rate5
            case "0" where !shift: return .rate0
            // Lightroom Classic: Z zoom, E loupe, D develop, R crop, I info, J clipping, B quick collection.
            case "z": return .toggleZoom
            case "e": return .singlePhoto
            case "d": return .edit
            case "r": return .crop
            case "i": return .details
            case "j": return .clipping
            case "b": return .addToAlbum
            case "n": return .nearby
            case "a": return .acceptSuggestions
            case "s": return .split
            default: return nil
            }
        }
    }

    /// The list shown in the shortcuts sheet, from the app's catalogue (`KeyShortcuts.burstReview`).
    static var help: [(keys: String, action: CullKeyAction)] {
        ShortcutHelp.rows(for: .burstReview).compactMap { row in
            guard let action = CullKeyAction(rawValue: row.action) else { return nil }
            return (row.keys.map { $0.joined() }.joined(separator: " or "), action)
        }
    }

    /// Steps within a burst and stops at the ends (nil = stay).
    static func step(from index: Int, by offset: Int, count: Int) -> Int? {
        let target = index + offset
        return (0..<count).contains(target) ? target : nil
    }
}

extension CullKeepBestRule {
    /// The key on the keep button at `position` (0 = first), from the shortcut catalogue ("⇧1"): the number keys
    /// alone rate. nil past the third button.
    static func keyHint(position: Int) -> String? {
        let actions: [CullKeyAction] = [.keepChoice1, .keepChoice2, .keepChoice3]
        guard actions.indices.contains(position) else { return nil }
        return KeyShortcuts.burstReview.first { $0.action == actions[position].rawValue }?.keyLabel
    }
}
