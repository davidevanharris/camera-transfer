import UIKit

// Photo analysis stops when the app leaves the screen, and goes on when it is back.
//
// It used to keep going in the background under a continued processing task (iOS 26 and later), or to
// freeze wherever it was when iOS suspended the app (earlier iOS, or when the system refused the task).
// Either way the app sat in the background holding decoded 20 MP frames, Vision buffers, the review's
// images and possibly the species model, while the person used other apps: the app most likely to be
// ended by iOS for memory. To the person that is a crash when they come back ("it always crashes after
// leaving the app", December 2026). Now:
// - on leaving, the run is cancelled at once; frames already being measured finish and are saved (each
//   result is cached as soon as it exists), no new frame starts;
// - that wind-down runs inside a short grace period from iOS (beginBackgroundTask), handed back as soon
//   as the frames in flight have ended, or when iOS says the time is up, whichever comes first, and
//   exactly once;
// - the big images are let go;
// - back in front, the analysis goes on from where it stopped (saved frames are not measured again).

/// The grace period iOS gives an app that has just left the screen (`beginBackgroundTask`). A seam so
/// tests can count begins and ends and fire the expiry themselves.
@MainActor
struct BackgroundGracePeriod {
    /// Starts one; the closure runs when iOS ends the time. `.invalid`: iOS gave none.
    var begin: (_ name: String, _ expired: @escaping @MainActor () -> Void) -> UIBackgroundTaskIdentifier
    var end: (UIBackgroundTaskIdentifier) -> Void

    static let system = BackgroundGracePeriod(
        begin: { name, expired in
            UIApplication.shared.beginBackgroundTask(withName: name) {
                MainActor.assumeIsolated { expired() }
            }
        },
        end: { identifier in UIApplication.shared.endBackgroundTask(identifier) })
}

/// Lets a cancelled analysis run end inside a grace period: waits for `work` (the run's task), then runs
/// `finish` (write what is buffered, let memory go) and hands the time back. When iOS ends the time first,
/// `finish` runs then and the time is handed back at once. The grace period is ended exactly once either way.
@MainActor
final class AnalysisWindDown {
    private let grace: BackgroundGracePeriod
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    private var finish: (@MainActor (_ superseded: Bool) -> Void)?
    private var waiter: Task<Void, Never>?
    /// Increases with each `start`, so a late end of an older wind-down does nothing to a newer one.
    private var generation = 0

    init(grace: BackgroundGracePeriod = .system) {
        self.grace = grace
    }

    /// Whether a grace period is held now.
    var isHolding: Bool { identifier != .invalid }

    /// Starts a wind-down. A wind-down still under way is finished first. `finish` gets `superseded` true when it
    /// runs because the app came back (`supersede`): a newer run may be under way, so it must not let memory go.
    func start(waitingFor work: Task<Void, Never>?, finish: @escaping @MainActor (_ superseded: Bool) -> Void) {
        complete()
        generation += 1
        let current = generation
        self.finish = finish
        identifier = grace.begin("Pause photo analysis") { [weak self] in
            guard let self, self.generation == current else { return }
            self.complete()
        }
        waiter = Task { @MainActor [weak self] in
            await work?.value
            guard let self, self.generation == current else { return }
            self.complete()
        }
    }

    /// The app is in front again (a newer run may start at once): the wind-down still under way ends now, its
    /// `finish` told it was superseded, so it cannot let go of memory later under the resumed run. Its generation
    /// is retired, so a late end of the old work or a late expiry from iOS does nothing.
    func supersede() {
        generation += 1
        complete(superseded: true)
    }

    /// Runs `finish` (once) and hands the time back (once).
    func complete() {
        complete(superseded: false)
    }

    private func complete(superseded: Bool) {
        waiter?.cancel()
        waiter = nil
        let pending = finish
        finish = nil
        pending?(superseded)
        if identifier != .invalid {
            grace.end(identifier)
            identifier = .invalid
        }
    }
}

/// Block observers of `center`, removed when this goes away. Each block runs on the main actor: at once when the
/// notification is posted on the main thread (UIKit's lifecycle notifications are, and a grace period must be
/// asked for before didEnterBackground returns), else on the next turn of the main actor.
final class NotificationObservers {
    private let center: NotificationCenter
    private var tokens: [NSObjectProtocol] = []

    init(center: NotificationCenter, _ entries: [(Notification.Name, @MainActor () -> Void)]) {
        self.center = center
        for (name, action) in entries {
            tokens.append(center.addObserver(forName: name, object: nil, queue: nil) { _ in
                if Thread.isMainThread {
                    MainActor.assumeIsolated { action() }
                } else {
                    Task { @MainActor in action() }
                }
            })
        }
    }

    deinit {
        for token in tokens { center.removeObserver(token) }
    }
}
