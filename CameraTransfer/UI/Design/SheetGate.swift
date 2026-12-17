import SwiftUI
import Observation

/// A sheet that always opens when asked.
///
/// With a plain `@State` flag, a tap that asks for the sheet while the previous one is still leaving is
/// dropped by SwiftUI: the flag stays true, no sheet is on screen, and every later tap sets a flag that
/// is already true, so nothing ever opens again. The gate knows whether the sheet is really on screen
/// (its content reports appearing and disappearing) and:
/// - a request while the old sheet is leaving waits until it has gone, then opens;
/// - a request when the flag says "open" but nothing is on screen starts over.
@MainActor
@Observable
final class SheetGate {
    var isPresented = false
    private(set) var isOnScreen = false
    @ObservationIgnored private var wantsOpen = false
    @ObservationIgnored private var askedAt: Date?
    @ObservationIgnored private let now: () -> Date
    /// A sheet asked for this long ago and still not on screen was dropped.
    @ObservationIgnored var droppedAfter: TimeInterval = 0.7
    /// Runs the retry; replaced in tests.
    @ObservationIgnored var later: (@escaping @MainActor () -> Void) -> Void = { work in
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 60_000_000)
            work()
        }
    }

    init(now: @escaping () -> Date = { Date() }) {
        self.now = now
    }

    var binding: Binding<Bool> {
        Binding(get: { self.isPresented }, set: { self.isPresented = $0 })
    }

    func open() {
        let at = now()
        if isOnScreen && !isPresented {
            // The old sheet is still leaving: open when it has gone.
            wantsOpen = true
            return
        }
        if isPresented && !isOnScreen {
            // Asked for, not on screen. A moment ago: it is on its way. Longer: the request was dropped.
            guard let askedAt, at.timeIntervalSince(askedAt) >= droppedAfter else {
                if askedAt == nil { self.askedAt = at }
                return
            }
            isPresented = false
            self.askedAt = at
            later { [weak self] in
                guard let self, !self.isOnScreen else { return }
                self.isPresented = true
            }
            return
        }
        askedAt = at
        isPresented = true
    }

    func close() {
        wantsOpen = false
        isPresented = false
    }

    func contentAppeared() {
        isOnScreen = true
    }

    func contentDisappeared() {
        isOnScreen = false
        // Swiped away: the binding is already false. Closed by the system without it: keep them in step.
        isPresented = false
        if wantsOpen {
            wantsOpen = false
            askedAt = now()
            isPresented = true
        }
    }
}
