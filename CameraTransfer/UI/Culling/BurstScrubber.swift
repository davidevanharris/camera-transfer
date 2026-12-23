import SwiftUI
import UIKit

/// Moving through a burst like a Live Photo, for Burst Review and the full-screen viewer: the drag on the
/// photo, the filmstrip scrubber with its edge auto-scroll, press-and-hold playback and the selection tick.
/// It holds only the gesture's live state; the rules are in `BurstScrub`, and the views own the frame shown.
@MainActor
final class BurstScrubber {
    private let selection = UISelectionFeedbackGenerator()
    /// A finger is on the photo or on the filmstrip, moving through frames.
    private(set) var fingerDown = false
    /// The finger is on the filmstrip (the strip then scrolls only by its edge zones, never to the centre).
    private(set) var onStrip = false
    private var startIndex = 0
    private var lastStep: Date?
    private var edgeTask: Task<Void, Never>?
    private var edgeDirection = 0
    private var edgeInterval = BurstScrub.slowEdgeStep
    private var playTask: Task<Void, Never>?

    init() {}

    /// Seconds to wait before the full image of the frame now shown is decoded (nil: not while playing).
    func fullImageDelay(playing: Bool) -> TimeInterval? {
        BurstSharpenRule.delayBeforeFullImage(fingerDown: fingerDown, playing: playing,
                                              secondsSinceLastStep: lastStep.map { Date().timeIntervalSince($0) })
    }

    /// The frame changed by scrubbing: one light selection tick, as in Photos.
    func ticked() {
        selection.selectionChanged()
        selection.prepare()
        lastStep = Date()
    }

    /// The frame changed by an arrow key (no haptic: a key is felt already).
    func noteStep() {
        lastStep = Date()
    }

    // MARK: Drag on the photo

    func beginDrag(at index: Int) {
        fingerDown = true
        onStrip = false
        startIndex = index
        selection.prepare()
    }

    /// The frame a drag of `dragX` points shows, counted from the frame it began on.
    func dragTarget(dragX: CGFloat, width: CGFloat, count: Int) -> Int {
        BurstScrub.target(start: startIndex, dragX: Double(dragX), width: Double(width), count: count)
    }

    func endDrag() {
        fingerDown = false
        onStrip = false
        lastStep = Date()
        stopEdgeScroll()
    }

    // MARK: Filmstrip

    /// A finger moved on the filmstrip at `x` (points, in the strip's visible width). Shows the frame under
    /// it; in an edge zone of a strip that scrolls, moves on one frame at a time, faster deeper in.
    /// `show(index, direction)` shows a frame (direction is -1 / +1 for an edge step, so the view scrolls
    /// the strip there, else 0); `currentIndex` is the frame shown now.
    func stripMoved(x: CGFloat, stripWidth: CGFloat, rowOrigin: CGFloat, cellWidth: CGFloat, count: Int, scrollable: Bool,
                    currentIndex: @escaping @MainActor () -> Int?, show: @escaping @MainActor (Int, Int) -> Void) {
        if !onStrip {
            onStrip = true
            fingerDown = true
            selection.prepare()
        }
        let zone = BurstScrub.edgeZone(cellWidth: Double(cellWidth))
        let direction = scrollable ? BurstScrub.edgeDirection(x: Double(x), width: Double(stripWidth), zone: zone) : 0
        if direction != 0 {
            edgeInterval = BurstScrub.edgeStepInterval(x: Double(x), width: Double(stripWidth), zone: zone)
            startEdgeScroll(direction, count: count, currentIndex: currentIndex, show: show)
            return
        }
        stopEdgeScroll()
        if let index = BurstScrub.frameIndex(atX: Double(x), rowOrigin: Double(rowOrigin), cellWidth: Double(cellWidth), count: count) {
            show(index, 0)
        }
    }

    func stripEnded() {
        endDrag()
    }

    private func startEdgeScroll(_ direction: Int, count: Int, currentIndex: @escaping @MainActor () -> Int?,
                                 show: @escaping @MainActor (Int, Int) -> Void) {
        guard edgeTask == nil || edgeDirection != direction else { return }
        edgeTask?.cancel()
        edgeDirection = direction
        edgeTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                guard let index = currentIndex() else { break }
                let next = index + direction
                guard next >= 0, next < count else { break }
                show(next, direction)
                try? await Task.sleep(nanoseconds: UInt64(self.edgeInterval * 1_000_000_000))
            }
        }
    }

    private func stopEdgeScroll() {
        edgeTask?.cancel()
        edgeTask = nil
        edgeDirection = 0
    }

    // MARK: Press and hold

    /// Plays frames `0..<count` once at `interval` seconds each, then stays on the last until `stopPlaying`.
    func play(count: Int, interval: TimeInterval, show: @escaping @MainActor (Int) -> Void) {
        playTask?.cancel()
        playTask = Task { @MainActor in
            for index in 0..<count {
                if Task.isCancelled { return }
                show(index)
                try? await Task.sleep(nanoseconds: UInt64(max(0.01, interval) * 1_000_000_000))
            }
        }
    }

    func stopPlaying() {
        playTask?.cancel()
        playTask = nil
    }

    /// The screen closed or the burst changed: nothing keeps running.
    func cancelAll() {
        stopPlaying()
        stopEdgeScroll()
        fingerDown = false
        onStrip = false
    }
}

/// Decodes screen-size previews of the burst on screen ahead of time (`BurstPreloadPlan`), one at a time,
/// nearest the current frame first, so every frame shows at once while scrubbing.
enum BurstScrubPreload {
    /// The plan for this burst now, with its memory budget.
    @MainActor
    static func plan(model: CullSessionModel, frames: [CullContentID], current: CullContentID?,
                     viewportPixels: Int) -> (plan: BurstPreloadPlan, budget: Int) {
        let pressure = AnalysisMemoryPressure.shared
        pressure.startListening()
        let budget = BurstPreloadPlan.budgetBytes(physicalMemory: ProcessInfo.processInfo.physicalMemory,
                                                  secondsSinceWarning: pressure.secondsSinceWarning())
        let index = current.flatMap { frames.firstIndex(of: $0) } ?? 0
        let plan = BurstPreloadPlan.make(count: frames.count, current: index, viewportLongEdgePixels: viewportPixels,
                                         aspect: aspect(model: model, frames: frames, index: index), budget: budget)
        return (plan, budget)
    }

    /// Changes when the preload must start again: another burst or size, after a memory warning, or (for a
    /// burst too long to preload whole) when the current frame has moved a good way from the planned window.
    @MainActor
    static func key(model: CullSessionModel, burst: CullContentID, frames: [CullContentID], current: CullContentID?,
                    viewportPixels: Int, generation: Int) -> String {
        let made = plan(model: model, frames: frames, current: current, viewportPixels: viewportPixels).plan
        var window = "all"
        if made.indices.count < frames.count {
            let index = current.flatMap { frames.firstIndex(of: $0) } ?? 0
            window = "\(index / BurstPreloadPlan.replanStride(planned: made.indices.count))"
        }
        return "\(burst.rawValue)|\(frames.count)|\(made.edge)|\(window)|\(generation)"
    }

    /// Runs the plan; `ready` is called with each frame whose preview was just decoded. Ends when done or
    /// cancelled (another burst, the screen closed).
    @MainActor
    static func run(model: CullSessionModel, frames: [CullContentID], current: CullContentID?, viewportPixels: Int,
                    ready: @MainActor (CullContentID) -> Void) async {
        guard let source = model.source, frames.count > 1 else { return }
        let (plan, budget) = plan(model: model, frames: frames, current: current, viewportPixels: viewportPixels)
        let wanted = plan.indices.map { frames[$0] }
        model.images.keepScrubPreviews(only: Set(wanted), limit: budget)
        for id in wanted {
            if Task.isCancelled { return }
            guard model.images.cachedScrub(id) == nil, let item = model.item(id) else { continue }
            if await model.images.scrubPreview(for: item, source: source, edge: plan.edge) != nil, !Task.isCancelled {
                ready(id)
            }
        }
    }

    /// Long / short side of the burst's photos, from a picture already decoded (1.5 when none is).
    @MainActor
    private static func aspect(model: CullSessionModel, frames: [CullContentID], index: Int) -> Double {
        guard frames.indices.contains(index) else { return 1.5 }
        let id = frames[index]
        guard let image = model.images.cachedDisplay(id)?.image ?? model.images.cachedThumbnail(id),
              image.size.width > 0, image.size.height > 0 else { return 1.5 }
        return Double(max(image.size.width, image.size.height) / min(image.size.width, image.size.height))
    }
}

/// The photo's context menu only where press and hold does not play the burst (Compare panes).
struct BurstPaneMenu<Items: View>: ViewModifier {
    let enabled: Bool
    @ViewBuilder let items: () -> Items

    func body(content: Content) -> some View {
        if enabled {
            content.contextMenu { items() }
        } else {
            content
        }
    }
}
