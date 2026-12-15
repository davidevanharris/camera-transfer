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

    static func command(for key: CullKey, modifiers: CullKeyModifiers = []) -> CullFullScreenCommand? {
        switch key {
        case .escape: return .close
        case .tab: return modifiers.isEmpty ? .switchPane : nil
        case .left: return modifiers.contains(.command) ? nil : .step(-1)
        case .right: return modifiers.contains(.command) ? nil : .step(1)
        case .up, .down, .returnKey: return nil
        case .space, .character: break
        }
        guard let action = CullKeyMap.action(for: key, modifiers: modifiers) else { return nil }
        switch action {
        case .keep, .reject, .clear, .favorite, .undo, .redo, .toggleZoom: return .action(action)
        case .compare: return .toggleCompare
        case .previousFrame, .nextFrame, .previousBurst, .nextBurst, .nextUndecidedBurst,
             .peaking, .headLock, .rejectBurst:
            return nil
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
