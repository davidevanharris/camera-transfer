import CoreGraphics
import Foundation

/// Small rules the cull viewers share (Burst Review, Quick Review, Full Screen, the Best Photos viewer and
/// Similar Photos review), kept free of SwiftUI so they are tested on their own.
enum CullViewerRules {
    /// The frame a Keep or Reject on `id` moves to: the next undecided frame after it, else the first
    /// undecided one; nil when that decision leaves nothing undecided.
    static func frameAfterDecision(on id: CullContentID, frames: [CullContentID],
                                   isUndecided: (CullContentID) -> Bool) -> CullContentID? {
        let undecided = frames.filter { $0 != id && isUndecided($0) }
        guard let index = frames.firstIndex(of: id) else { return undecided.first }
        return frames[(index + 1)...].first { $0 != id && isUndecided($0) } ?? undecided.first
    }

    /// Quick Review: the frame on screen, which is also the one Keep, Reject and Favorite act on. A frame
    /// that is not (or no longer) in the burst is never acted on: the burst's best frame is shown instead.
    static func shownFrame(current: CullContentID?, frames: [CullContentID], best: CullContentID) -> CullContentID {
        if let current, frames.contains(current) { return current }
        return best
    }

    /// A swipe or button decision arrives when its fly-off ends. It is recorded for the frame that flew
    /// off (`decided`); the viewer moves on only if that frame is still the one on screen, so a quick
    /// second action (another burst, another frame) is never undone or skipped by the late callback.
    static func movesOn(after decided: CullContentID, current: CullContentID?) -> Bool {
        decided == current
    }

    /// A Keep or Reject press while the fly-off of an earlier press on the same frame is still playing is
    /// ignored: the photo still shows that frame, so the press would decide it again, over the first press
    /// (Keep then Reject left the frame Rejected and the next one undecided). A request older than
    /// `staleAfter` seconds no longer blocks (its fly-off could not play).
    static func acceptsDecisionPress(pending: CullSwipeRequest?, shown: CullContentID?, now: Date = Date(),
                                     staleAfter: TimeInterval = 1) -> Bool {
        guard let pending, pending.kind != .favorite, let frame = pending.frameID else { return true }
        return frame != shown || now.timeIntervalSince(pending.made) > staleAfter
    }

    /// Quick Review, when the bursts change (analysis regroups them): choose a burst again only when the
    /// one shown has gone, or when none was chosen yet and the end of the bursts was not reached. After the
    /// last burst the "Every burst is reviewed" screen stays.
    static func needsStartBurst(selected: CullContentID?, selectedExists: Bool, reachedEnd: Bool) -> Bool {
        if selected != nil { return !selectedExists }
        return !reachedEnd
    }

    /// The photos kept decoded at full size: the one shown and the one on each side of it (for paging).
    static func retained<ID: Hashable>(around id: ID, in items: [ID]) -> Set<ID> {
        guard let index = items.firstIndex(of: id) else { return [id] }
        return Set([index - 1, index, index + 1].compactMap { items.indices.contains($0) ? items[$0] : nil })
    }

    /// Compare with three or four panes: the frames beside the current one are shown from reduced copies
    /// (about 2048 px), so four full-size images are never held at once.
    static func comparePaneUsesReducedImage(paneIndex: Int, paneCount: Int) -> Bool {
        paneCount > 2 && paneIndex > 0
    }

    /// The shared zoom is in points per image pixel, measured on an image whose long edge is
    /// `referenceLongEdge` pixels. A pane that shows a copy with a different long edge applies the scale
    /// that shows the same part of the photo at the same size: each pixel of a smaller copy stands for
    /// several pixels of the photo, so it is drawn larger (100% of a 6000 px photo is about 2.93 on its
    /// 2048 px copy). The same conversion as a scrub preview and the panes' live linked zoom. Nil (fit)
    /// stays nil; with no reference the scale is used as is.
    static func scale(_ shared: CGFloat?, referenceLongEdge: CGFloat?, shownLongEdge: CGFloat?) -> CGFloat? {
        BurstScrub.previewScale(shared.map(Double.init), fullLongEdge: referenceLongEdge.map(Double.init),
                                previewLongEdge: shownLongEdge.map(Double.init)).map { CGFloat($0) }
    }

    /// A full-size photo is shown only for the frame it was loaded for: a load that finishes after the
    /// review moved on (another frame, another burst) is dropped, and the previous burst's photo is never
    /// shown for the next burst's frame.
    /// Burst Review opening a burst (`burst`, with `frames`): the frame to show, or nil to stay on
    /// `current`. Stays only when it is the same burst regrouped (it holds the burst shown before) and
    /// `current` is still in it; any other burst starts on `openingFrame`, never on a frame of the burst left.
    static func frameOnOpening(burst: CullContentID, frames: [CullContentID], best: CullContentID,
                               firstKept: CullContentID? = nil,
                               previousBurst: CullContentID?, current: CullContentID?) -> CullContentID? {
        let sameBurstRegrouped = previousBurst.map { frames.contains($0) } ?? false
        if sameBurstRegrouped, let current, frames.contains(current) { return nil }
        return openingFrame(frames: frames, best: best, firstKept: firstKept)
    }

    /// The frame a burst opens on (first open, Next Burst, after Reject Burst, coming back to it): your first
    /// kept frame when you have kept any, else the starred best pick (`best`, the first frame while the burst
    /// is still analysed). Nil for a burst with no frames.
    static func openingFrame(frames: [CullContentID], best: CullContentID, firstKept: CullContentID?) -> CullContentID? {
        if let firstKept, frames.contains(firstKept) { return firstKept }
        return frames.contains(best) ? best : frames.first
    }

    /// A burst opened before its analysis finished starts on its first frame; once the best pick is known,
    /// the viewer moves to it, but only while you are still on the frame it opened on and have not moved
    /// (scrolled, tapped, swiped, decided) in that burst: the view is never pulled away from what you are
    /// looking at. Returns the frame to move to, or nil to stay.
    static func frameWhenPickKnown(openedOn: CullContentID?, current: CullContentID?, userMoved: Bool,
                                   frames: [CullContentID], best: CullContentID,
                                   firstKept: CullContentID?) -> CullContentID? {
        guard !userMoved, let openedOn, current == openedOn else { return nil }
        guard let target = openingFrame(frames: frames, best: best, firstKept: firstKept), target != current else { return nil }
        return target
    }

    /// The open burst's frames changed but it kept its id (Start a new burst here, a split at a scene change,
    /// Merge then Undo): when the frame on screen has left the burst, the frame to show instead (its opening
    /// frame), so the photo, the strip and "Frame x of y" are the same burst again. Nil to stay.
    static func frameWhenFramesChange(current: CullContentID?, frames: [CullContentID], best: CullContentID,
                                      firstKept: CullContentID?) -> CullContentID? {
        if let current, frames.contains(current) { return nil }
        return openingFrame(frames: frames, best: best, firstKept: firstKept)
    }

    /// The frame saved for a relaunch after iOS ends the app: only one you moved to. The frame the burst opened
    /// on is not saved, so a burst opened before its pick was known opens on the pick next time, not on its
    /// first frame for good.
    static func frameToRemember(current: CullContentID?, openedOn: CullContentID?, userMoved: Bool) -> CullContentID? {
        guard let current else { return nil }
        return current == openedOn && !userMoved ? nil : current
    }

    static func imageForShownFrame(loadedFor: CullContentID?, shown: CullContentID?) -> Bool {
        guard let loadedFor, let shown else { return false }
        return loadedFor == shown
    }

    static func longEdge(_ size: CGSize?) -> CGFloat? {
        size.map { max($0.width, $0.height) }
    }

    /// The width the Nearby, Crop and Edit buttons take at the top right (44 pt each, 8 pt apart): the badges
    /// at the top left keep clear of it, plus a gap, so they never sit under the buttons on a narrow phone.
    static func editButtonsReserve(canEdit: Bool, hasNearby: Bool) -> CGFloat {
        let count = (hasNearby ? 1 : 0) + (canEdit ? 2 : 0)
        guard count > 0 else { return 0 }
        return CGFloat(count) * 44 + CGFloat(count - 1) * 8 + 8
    }
}

/// What a released drag (or a Keep / Reject button) does in a photo view that does not decide (the Best
/// Photos viewer): no Keep, and a swipe down is reported without the reject fly-off.
enum CullSwipeDecisions {
    enum Result: Equatable {
        /// Play this outcome as usual.
        case play(CullSwipeOutcome)
        /// Spring back, then report this swipe (no fly-off, no badge).
        case report(ZoomSwipe)
    }

    static func result(_ outcome: CullSwipeOutcome, allowsDecisions: Bool) -> Result {
        guard !allowsDecisions else { return .play(outcome) }
        switch outcome {
        case .keep: return .play(.none)
        case .reject: return .report(.down)
        default: return .play(outcome)
        }
    }
}

/// The Best Photos viewer pages through the suggestions of the chosen category (`list`).
enum BestViewerPaging {
    struct Entry: Equatable {
        let id: CullContentID
        let position: Int
    }

    /// The photo the viewer is on. When it left the list (analysis re-ranked it, a filter changed), the
    /// first photo after the last position seen, else the first photo; nil for an empty list.
    static func resolve(_ id: CullContentID, in list: [Entry], lastPosition: Int?) -> CullContentID? {
        if list.contains(where: { $0.id == id }) { return id }
        if let lastPosition, let after = list.first(where: { $0.position > lastPosition }) { return after.id }
        return list.first?.id
    }

    /// "3 of 20": where the photo is in what the viewer pages through.
    static func counter(index: Int?, count: Int) -> String? {
        guard let index, count > 0 else { return nil }
        return "\(index + 1) of \(count)"
    }
}
