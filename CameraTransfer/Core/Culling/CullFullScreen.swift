import Foundation
import CoreGraphics

/// The full-screen viewer's panes: one frame, or two side by side ("Compare 2"). The user steers one
/// pane at a time (the active pane); swipes, arrow keys and filmstrip taps change only that pane, and
/// never leave the group (burst) the viewer was opened on.
struct CullFullScreenPanes: Equatable, Sendable {
    /// One id (single) or two (compare). Pane 0 holds the pick the viewer was opened on (pinned).
    private(set) var ids: [CullContentID]
    /// Index into `ids` of the pane the user is steering.
    private(set) var active: Int

    init(single id: CullContentID) {
        ids = [id]
        active = 0
    }

    /// Compare: `pinned` stays in pane 0; pane 1 (active) shows `other`, or the next frame of the group
    /// (the previous one at the end). With a one-frame group the viewer stays single.
    init(pinned: CullContentID, other: CullContentID?, frames: [CullContentID]) {
        self.init(single: pinned)
        setCompare(true, frames: frames, other: other)
    }

    var isComparing: Bool { ids.count > 1 }
    var activeID: CullContentID { ids[active] }
    /// The frame in the pane the user is not steering (compare only).
    var otherID: CullContentID? { isComparing ? ids[1 - active] : nil }

    mutating func activate(_ pane: Int) {
        guard ids.indices.contains(pane) else { return }
        active = pane
    }

    /// Tab: the other pane becomes the active one.
    mutating func switchPane() {
        guard isComparing else { return }
        active = 1 - active
    }

    /// Turns "Compare 2" on or off. On: the active frame is pinned in pane 0 and pane 1 (now active)
    /// shows `other` or a neighbour. Off: the active frame is shown alone.
    mutating func setCompare(_ on: Bool, frames: [CullContentID], other: CullContentID? = nil) {
        if !on {
            ids = [activeID]
            active = 0
            return
        }
        guard !isComparing else { return }
        let pinned = activeID
        let second: CullContentID?
        if let other, other != pinned, frames.contains(other) {
            second = other
        } else if let index = frames.firstIndex(of: pinned) {
            second = frames.indices.contains(index + 1) ? frames[index + 1] : (index > 0 ? frames[index - 1] : nil)
        } else {
            second = frames.first { $0 != pinned }
        }
        guard let second else { return }
        ids = [pinned, second]
        active = 1
    }

    /// Shows `id` in the active pane (filmstrip tap). If the other pane already shows it, the two
    /// panes swap, so the same frame is never shown twice.
    mutating func show(_ id: CullContentID) {
        if let other = otherID, other == id {
            ids.swapAt(0, 1)
            return
        }
        ids[active] = id
    }

    /// Moves the active pane by `offset` frames inside `frames` (the group), skipping the frame the other
    /// pane shows. Returns false, changing nothing, at the first / last frame.
    @discardableResult
    mutating func step(_ offset: Int, frames: [CullContentID]) -> Bool {
        guard offset != 0, let index = frames.firstIndex(of: activeID) else { return false }
        let direction = offset > 0 ? 1 : -1
        var remaining = abs(offset)
        var target = index
        while remaining > 0 {
            target += direction
            guard frames.indices.contains(target) else { return false }
            if frames[target] != otherID { remaining -= 1 }
        }
        ids[active] = frames[target]
        return true
    }

    /// The frame the active pane would move to (for the paging preview), or nil at the end.
    func neighbour(_ offset: Int, frames: [CullContentID]) -> CullContentID? {
        var copy = self
        return copy.step(offset, frames: frames) ? copy.activeID : nil
    }

    /// After the group changed (regrouping, a frame removed): frames no longer in it are replaced, and
    /// compare ends when fewer than two frames are left. Returns false when nothing can be shown.
    @discardableResult
    mutating func reconcile(frames: [CullContentID]) -> Bool {
        guard let first = frames.first else { return false }
        var kept: [CullContentID] = []
        for id in ids {
            if frames.contains(id), !kept.contains(id) {
                kept.append(id)
            } else if let replacement = frames.first(where: { !kept.contains($0) && !ids.contains($0) }) ?? frames.first(where: { !kept.contains($0) }) {
                kept.append(replacement)
            }
        }
        if kept.isEmpty { kept = [first] }
        ids = kept
        active = min(active, ids.count - 1)
        return true
    }

    /// "3 of 12" for `id` in `frames`.
    static func position(of id: CullContentID, in frames: [CullContentID]) -> String? {
        guard let index = frames.firstIndex(of: id) else { return nil }
        return "\(index + 1) of \(frames.count)"
    }
}

/// Compare 2 decisions (design spec 04): "Keep A Only", "Keep B Only", "Keep Both". They apply only to
/// the two frames shown. The kept frame stays (or moves) into A, and the next frame not decided yet comes
/// into B; when none is left the viewer goes back to one photo.
enum CullCompareChoice: Equatable, Sendable {
    case keepAOnly, keepBOnly, keepBoth

    struct Outcome: Equatable, Sendable {
        /// The decisions for A and B (one Undo step).
        var decisions: [CullContentID: CullDecision]
        /// The panes after; nil means no frame is left to compare (show the winner alone).
        var next: CullFullScreenPanes?
        /// The frame shown alone when `next` is nil.
        var winner: CullContentID
    }

    static func outcome(_ choice: CullCompareChoice, panes: CullFullScreenPanes, frames: [CullContentID],
                        decisions: [CullContentID: CullDecision]) -> Outcome? {
        guard panes.isComparing else { return nil }
        let a = panes.ids[0], b = panes.ids[1]
        var changes: [CullContentID: CullDecision] = [:]
        let winner: CullContentID
        switch choice {
        case .keepAOnly:
            changes = [a: .keep, b: .reject]
            winner = a
        case .keepBOnly:
            changes = [a: .reject, b: .keep]
            winner = b
        case .keepBoth:
            changes = [a: .keep, b: .keep]
            winner = a
        }
        var after = decisions
        for (id, decision) in changes { after[id] = decision }
        let start = frames.firstIndex(of: b) ?? 0
        let order = Array(frames[min(start + 1, frames.count)...]) + Array(frames[..<min(start + 1, frames.count)])
        let candidate = order.first { $0 != winner && $0 != a && $0 != b && (after[$0] ?? .undecided) == .undecided }
        guard let candidate else { return Outcome(decisions: changes, next: nil, winner: winner) }
        return Outcome(decisions: changes, next: CullFullScreenPanes(pinned: winner, other: candidate, frames: frames), winner: winner)
    }

    /// "Kept frame 4, rejected frame 5".
    static func summary(_ outcome: Outcome, frames: [CullContentID]) -> String {
        func number(_ id: CullContentID) -> String { frames.firstIndex(of: id).map { "frame \($0 + 1)" } ?? "a frame" }
        let kept = outcome.decisions.filter { $0.value == .keep }.map(\.key).sorted { (frames.firstIndex(of: $0) ?? 0) < (frames.firstIndex(of: $1) ?? 0) }
        let rejected = outcome.decisions.filter { $0.value == .reject }.map(\.key)
        var parts: [String] = []
        if !kept.isEmpty { parts.append("Kept " + kept.map(number).joined(separator: " and ")) }
        if !rejected.isEmpty { parts.append((parts.isEmpty ? "Rejected " : "rejected ") + rejected.map(number).joined(separator: " and ")) }
        return parts.joined(separator: ", ")
    }
}

/// Compare 2 layout: side by side when the screen is wider than tall or the width is regular (iPad),
/// stacked top / bottom otherwise (iPhone in portrait).
enum CullFullScreenLayout {
    static func sideBySide(width: CGFloat, height: CGFloat, regularWidth: Bool) -> Bool {
        regularWidth || width > height
    }
}

/// Keys in the full-screen viewer (iPad hardware keyboard). Arrows move within the group only (never to
/// another burst); Esc closes; Tab switches the active pane; decisions use the review's key map.
enum CullFullScreenCommand: Equatable, Sendable {
    case close
    case step(Int)
    case switchPane
    case toggleCompare
    case action(CullKeyAction)
    /// Compare 2: 1 = Keep A Only, 2 = Keep B Only, B = Keep Both.
    case compare(CullCompareChoice)
    /// F: Focus Check on or off (design spec v2 keys).
    case focusCheck
    /// L: Linked Zoom on or off in Compare 2.
    case linkedZoom

    static func command(for key: CullKey, modifiers: CullKeyModifiers = []) -> CullFullScreenCommand? {
        if case .character(let character) = key, modifiers.isEmpty {
            switch String(character).lowercased() {
            case "1": return .compare(.keepAOnly)
            case "2": return .compare(.keepBOnly)
            case "b": return .compare(.keepBoth)
            case "f": return .focusCheck
            case "l": return .linkedZoom
            default: break
            }
        }
        switch key {
        case .escape: return .close
        case .tab: return modifiers.isEmpty ? .switchPane : nil
        case .left: return modifiers.contains(.command) ? nil : .step(-1)
        case .right: return modifiers.contains(.command) ? nil : .step(1)
        case .up, .down, .returnKey: return nil
        case .space, .character, .delete: break
        }
        guard let action = CullKeyMap.action(for: key, modifiers: modifiers) else { return nil }
        switch action {
        case .keep, .reject, .clear, .favorite, .undo, .redo, .toggleZoom: return .action(action)
        case .compare: return .toggleCompare
        case .previousFrame, .nextFrame, .previousBurst, .nextBurst, .nextUndecidedBurst,
             .peaking, .headLock, .rejectBurst, .keepChoice1, .keepChoice2, .keepChoice3,
             .singlePhoto, .edit, .crop, .nearby, .details, .clipping, .fullScreen, .addToAlbum,
             .acceptSuggestions, .rejectRest, .mergePrevious, .mergeNext, .split,
             .rate0, .rate1, .rate2, .rate3, .rate4, .rate5:
            return nil
        }
    }

    /// The command's action name in the shortcut catalogue (`KeyShortcuts.fullScreen`), for the tests that
    /// keep the Keyboard Shortcuts sheet and the keys in step.
    var shortcutAction: String {
        switch self {
        case .close: return "close"
        case .step(let offset): return "step\(offset)"
        case .switchPane: return "switchPane"
        case .toggleCompare: return "toggleCompare"
        case .action(let action): return action.rawValue
        case .compare(let choice):
            switch choice {
            case .keepAOnly: return "keepAOnly"
            case .keepBOnly: return "keepBOnly"
            case .keepBoth: return "keepBoth"
            }
        case .focusCheck: return "focusCheck"
        case .linkedZoom: return "linkedZoom"
        }
    }
}

extension ZoomMath {
    /// Linked zoom between two panes whose images may differ in pixel size: the scale for the target
    /// that shows the same part of the image as the source, i.e. the same zoom relative to "fit". For
    /// images of the same size in panes of the same size this is the source scale unchanged.
    static func linkedScale(_ scale: CGFloat, sourceImage: CGSize, sourceViewport: CGSize,
                            targetImage: CGSize, targetViewport: CGSize) -> CGFloat {
        let sourceFit = fitScale(image: sourceImage, viewport: sourceViewport)
        let targetFit = fitScale(image: targetImage, viewport: targetViewport)
        guard sourceFit > 0, targetFit > 0 else { return scale }
        return scale / sourceFit * targetFit
    }

    /// The scale a pane applies for the shared zoom: `shared` was measured on an image of size
    /// `reference` (nil = unknown, used as is); nil stays nil (fit).
    static func paneScale(shared: CGFloat?, reference: CGSize?, image: CGSize?, viewport: CGSize) -> CGFloat? {
        guard let shared else { return nil }
        guard let reference, let image, viewport.width > 0, viewport.height > 0 else { return shared }
        return linkedScale(shared, sourceImage: reference, sourceViewport: viewport, targetImage: image, targetViewport: viewport)
    }

    /// The part of the image a pane shows, in normalised image coordinates (for tests and VoiceOver).
    static func visibleRegion(centre: CGPoint, scale: CGFloat, image: CGSize, viewport: CGSize) -> CGRect {
        let content = CGSize(width: image.width * scale, height: image.height * scale)
        guard content.width > 0, content.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let offset = contentOffset(centre: centre, scale: scale, image: image, viewport: viewport)
        let x = max(0, offset.x / content.width)
        let y = max(0, offset.y / content.height)
        let width = min(1, viewport.width / content.width)
        let height = min(1, viewport.height / content.height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

/// Compare 2's Linked Zoom (design spec v2, screen 17): Same Position (default), Follow Subject (each
/// pane centres on its own detected subject at the same magnification; only when both have one), Off.
enum CullLinkedZoom: String, CaseIterable, Identifiable, Sendable {
    case samePosition
    case followSubject
    case off

    var id: String { rawValue }

    var label: String {
        switch self {
        case .samePosition: return "Same Position"
        case .followSubject: return "Follow Subject"
        case .off: return "Off"
        }
    }

    static func available(subjectInBoth: Bool) -> [CullLinkedZoom] {
        subjectInBoth ? [.samePosition, .followSubject, .off] : [.samePosition, .off]
    }

    /// "Linked Zoom · 200%", "Linked Zoom · Fit", "Zoom Not Linked". `scale` is points per image pixel.
    static func capsule(_ mode: CullLinkedZoom, scale: CGFloat?) -> String {
        guard mode != .off else { return "Zoom Not Linked" }
        guard let scale else { return "Linked Zoom \u{00B7} Fit" }
        return "Linked Zoom \u{00B7} \(CullPercent.of(scale))%"
    }
}
