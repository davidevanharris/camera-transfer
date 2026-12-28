import Foundation

/// A step that must not run while the app is in the background, because it draws with the GPU and iOS
/// refuses GPU work from an app that is not on screen (the export then fails, or iOS ends the app). It is
/// stopped when the app leaves the screen and started again from the beginning when the app is back.
///
/// Used by the story edit's Save Video: AVFoundation's own video compositor (the cross-fades) draws on the GPU
/// and has no processor-only mode, so the export cannot go on in the background. It used to fail there
/// ("The video was not saved") as soon as the person left the app.
///
///     guard.begin(stop: { task.cancel() }, restart: { save(option) })   // the GPU part starts
///     guard.leftGPUPart()                                                // e.g. now adding to Photos
///     guard.ended()                                                      // the job's task has returned
@MainActor
final class ForegroundOnlyWork {
    enum State: Equatable {
        case idle
        /// The GPU part is running.
        case running
        /// Stopped because the app left; its task has not returned yet.
        case stopping
        /// Stopped because the app left; waiting for the app to be in front again.
        case paused
    }

    private(set) var state: State = .idle
    private var stop: (@MainActor () -> Void)?
    private var restart: (@MainActor () -> Void)?
    /// Whether the app is in front (tests replace it).
    var isAppActive: @MainActor () -> Bool

    init(isAppActive: @escaping @MainActor () -> Bool = { !BackgroundCompute.isBackground }) {
        self.isAppActive = isAppActive
    }

    /// The job was stopped because the app left the screen (not by the person, not by an error): its ending
    /// must say paused, not failed, and not stopped.
    var stoppedForBackground: Bool { state == .stopping || state == .paused }

    /// The GPU part starts. `stop` cancels it; `restart` starts the whole job again.
    func begin(stop: @escaping @MainActor () -> Void, restart: @escaping @MainActor () -> Void) {
        state = .running
        self.stop = stop
        self.restart = restart
    }

    /// The GPU part is over (the rest may run in the background).
    func leftGPUPart() {
        if state == .running { clear() }
    }

    /// The person cancelled: nothing starts again.
    func cancel() {
        clear()
    }

    /// The app left the screen (didEnterBackground, on the main thread, before it returns).
    func appEnteredBackground() {
        guard state == .running else { return }
        state = .stopping
        stop?()
    }

    /// The app is in front again.
    func appBecameActive() {
        guard state == .paused else { return }
        startAgain()
    }

    /// The job's task has returned (whatever it threw). After a stop for the background it waits for the app,
    /// or starts again at once when the app is already back.
    func ended() {
        switch state {
        case .stopping:
            state = .paused
            if isAppActive() { startAgain() }
        case .running:
            clear()
        case .idle, .paused:
            break
        }
    }

    private func startAgain() {
        let again = restart
        clear()
        again?()
    }

    private func clear() {
        state = .idle
        stop = nil
        restart = nil
    }
}
