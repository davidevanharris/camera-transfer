import SwiftUI
import Observation

/// Which frames of a burst feel firmer while scrubbing: the suggested best pick and any frame the owner kept.
@MainActor
struct BurstScrubMarks {
    private let isMarkFrame: (CullContentID) -> Bool

    init(_ isMark: @escaping (CullContentID) -> Bool) {
        isMarkFrame = isMark
    }

    /// The marks of `burst` in `model` now (none when there is no burst).
    init(model: CullSessionModel, burst: CullBurstState?) {
        let ranks = burst?.ranks ?? [:]
        self.init { id in
            ranks[id]?.suggestion == .best || model.decision(id) == .keep
        }
    }

    func isMark(_ id: CullContentID) -> Bool { isMarkFrame(id) }
}

/// The brief ring on the thumbnail of a mark frame the scrub just bumped. It clears itself shortly after.
@MainActor
@Observable
final class BurstScrubRing {
    /// The frame whose thumbnail rings now (nil: none).
    private(set) var id: CullContentID?
    @ObservationIgnored private var clearTask: Task<Void, Never>?

    /// How long the ring shows.
    static let seconds: Double = 0.45

    func show(_ id: CullContentID) {
        self.id = id
        clearTask?.cancel()
        clearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.id = nil
        }
    }

    func clear() {
        clearTask?.cancel()
        clearTask = nil
        id = nil
    }
}

/// Draws the scrub ring on a thumbnail. With Reduce Motion the ring appears and goes without growing or
/// fading; otherwise it pops in slightly larger and settles, then fades.
struct BurstScrubRingOverlay: ViewModifier {
    let ring: BurstScrubRing
    let id: CullContentID
    var cornerRadius: CGFloat = 4

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let on = ring.id == id
        content.overlay {
            if on {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .transition(reduceMotion ? AnyTransition.identity : AnyTransition.scale(scale: 1.12).combined(with: .opacity))
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: on)
    }
}

extension View {
    /// The brief ring when scrubbing passes this frame and it is a mark frame (`BurstScrubRing`).
    func burstScrubRing(_ ring: BurstScrubRing, id: CullContentID, cornerRadius: CGFloat = 4) -> some View {
        modifier(BurstScrubRingOverlay(ring: ring, id: id, cornerRadius: cornerRadius))
    }
}
