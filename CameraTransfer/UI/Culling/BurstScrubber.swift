import SwiftUI
import UIKit
import AudioToolbox

/// iPads have no haptic motor, so the scrub tick is a quiet click there instead.
enum BurstScrubClick {
    /// The shortest gap between two clicks, so a fast scrub is a soft patter and not a buzz.
    static let minimumGap: TimeInterval = 0.045

    static func shouldPlay(isPad: Bool, secondsSinceLastClick: TimeInterval?) -> Bool {
        guard isPad else { return false }
        guard let gap = secondsSinceLastClick else { return true }
        return gap >= minimumGap
    }
}

/// Moving through a burst like a Live Photo, for Burst Review and the full-screen viewer: the drag on the
/// photo, the filmstrip moving under a finger, press-and-hold playback and the selection tick.
/// It holds only the gesture's live state; the rules are in `BurstScrub`, and the views own the frame shown.
@MainActor
final class BurstScrubber {
    private let selection = UISelectionFeedbackGenerator()
    private let bump = UIImpactFeedbackGenerator(style: .medium)
    /// The brief ring on the thumbnail of the mark frame just bumped (`BurstScrubRingOverlay`).
    let ring = BurstScrubRing()
    /// The frame the last scrub tick of this gesture landed on (nil: none yet in this gesture).
    private var lastTicked: CullContentID?
    private var lastFirm: Date?
    private var lastClick: Date?
    /// A finger is on the photo or on the filmstrip, moving through frames.
    private(set) var fingerDown = false
    /// The finger is moving the filmstrip.
    private(set) var onStrip = false
    private var startIndex = 0
    private var lastStep: Date?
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
        click()
    }

    /// The quiet click that stands in for the tick on iPad. The system's soft key sound: it follows the
    /// device volume and stays silent when the iPad is muted.
    private func click() {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        guard BurstScrubClick.shouldPlay(isPad: isPad, secondsSinceLastClick: lastClick.map { Date().timeIntervalSince($0) }) else { return }
        lastClick = Date()
        AudioServicesPlaySystemSound(1104)
    }

    /// The frame changed by scrubbing to frame `index` of `frames`: the light tick, or a firmer bump and a
    /// brief ring when the scrub lands on or passes a mark frame (`BurstScrubFeel`).
    func ticked(at index: Int, frames: [CullContentID], marks: BurstScrubMarks) {
        let from = lastTicked.flatMap { frames.firstIndex(of: $0) }
        let feel = BurstScrubFeel.bump(from: from, to: index, count: frames.count,
                                       secondsSinceLastFirm: lastFirm.map { Date().timeIntervalSince($0) },
                                       isMark: { marks.isMark(frames[$0]) })
        lastTicked = frames.indices.contains(index) ? frames[index] : nil
        guard case .firm(let ringIndex) = feel else {
            ticked()
            return
        }
        // The firm bump (`CullHapticPattern.scrubPulse`): a medium impact, which plays nothing when
        // System Haptics is off, like every Cull haptic.
        bump.impactOccurred()
        bump.prepare()
        selection.prepare()
        lastStep = Date()
        lastFirm = Date()
        click()
        ring.show(frames[ringIndex])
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
        lastTicked = nil
        selection.prepare()
        bump.prepare()
    }

    /// The frame a drag of `dragX` points shows, counted from the frame it began on.
    func dragTarget(dragX: CGFloat, width: CGFloat, count: Int) -> Int {
        BurstScrub.target(start: startIndex, dragX: Double(dragX), width: Double(width), count: count)
    }

    func endDrag() {
        fingerDown = false
        onStrip = false
        lastTicked = nil
        lastStep = Date()
    }

    // MARK: Filmstrip

    /// The thumbnail strip (`PhotoStrip`) started or stopped moving under a finger (gliding counts). While
    /// it moves, each frame shows its preview and the full image waits until the strip slows.
    func stripScrolling(_ moving: Bool) {
        if moving {
            if !fingerDown { lastTicked = nil }
            onStrip = true
            fingerDown = true
            selection.prepare()
            bump.prepare()
        } else {
            endDrag()
        }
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
        fingerDown = false
        onStrip = false
        lastTicked = nil
        ring.clear()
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
