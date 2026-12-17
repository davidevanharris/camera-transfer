import SwiftUI
import Observation

// Sample mode only (inert unless the app is launched with `-SampleScreen <name>` AND `-SampleTick YES`):
// a clock that makes the screens under test rebuild four times a second, the way they do while a real
// import or analysis publishes progress. The interaction tests (CameraTransferUITests/InteractionTests)
// launch every scene this way, because the defects they look for (a menu that closes as it opens, a
// sheet that is rebuilt under the finger) only show while the model keeps publishing.

extension SampleMode {
    /// `-SampleTick YES`: sample screens rebuild four times a second and the sample import run's
    /// counts move. Off in normal use and in the screenshots.
    static var ticks: Bool { isActive && UserDefaults.standard.bool(forKey: "SampleTick") }

    /// `-SampleInteractive YES`: sample hosts that normally cannot be closed (the editors) show a
    /// marker after Close, so a test can tell they closed.
    /// `-SampleTickHz <n>`: how many times a second (default 4; the tests also use 1).
    static var tickNanoseconds: UInt64 {
        let rate = UserDefaults.standard.integer(forKey: "SampleTickHz")
        return 1_000_000_000 / UInt64(max(1, min(rate == 0 ? 4 : rate, 20)))
    }

    static var interactive: Bool { isActive && UserDefaults.standard.bool(forKey: "SampleInteractive") }
}

@MainActor
@Observable
final class SampleTicker {
    static let shared = SampleTicker()

    private(set) var tick = 0
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Read in a view's body (`let _ = SampleTicker.watch()`): the body is evaluated again on every tick.
    /// Always 0, and nothing is observed, outside sample mode with `-SampleTick YES`.
    static func watch() -> Int {
        guard SampleMode.ticks else { return 0 }
        return shared.read()
    }

    private func read() -> Int {
        if task == nil {
            task = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: SampleMode.tickNanoseconds)
                    self?.tick &+= 1
                }
            }
        }
        return tick
    }
}
