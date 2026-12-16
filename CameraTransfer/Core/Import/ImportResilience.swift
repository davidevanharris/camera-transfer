import Foundation
import UIKit

// A card read that fails once is not a card that is gone. These are the pure decisions the import
// engine and the import screen use to tell the two apart, to carry on by themselves when a source
// comes back, and to say what happened in plain facts. Nothing here touches the card, Photos or the
// journal.

// MARK: - Retrying one file

/// How a failed read of one file from a source that can be checked is retried, and how long the
/// source's root may stay unreachable before the import counts it as disconnected.
struct ImportReadRetryPolicy: Equatable, Sendable {
    /// The pauses before each retry of the same file (the number of retries is the count).
    var retryDelays: [TimeInterval]
    /// The source's root must be unreachable this long, without a break, to count as disconnected.
    var unreachableGrace: TimeInterval
    /// How often the root is looked at while it is unreachable.
    var pollInterval: TimeInterval
    /// Times the root may vanish and come back during one file before the file is given up on.
    var maxReturns: Int

    /// 3 retries over about 10 s; the root may be away for 15 s.
    static let standard = ImportReadRetryPolicy(retryDelays: [2, 3, 5], unreachableGrace: 15, pollInterval: 1, maxReturns: 5)
    /// No waiting at all (tests).
    static let immediate = ImportReadRetryPolicy(retryDelays: [0, 0, 0], unreachableGrace: 0, pollInterval: 0, maxReturns: 5)

    enum Decision: Equatable {
        case retry(after: TimeInterval)
        case giveUp
    }

    enum RootDecision: Equatable {
        case keepWaiting
        case disconnected
    }

    /// After `failures` failed reads of one file (1 = the first read failed) with the root reachable.
    func decide(failures: Int) -> Decision {
        guard failures >= 1, failures <= retryDelays.count else { return .giveUp }
        return .retry(after: max(0, retryDelays[failures - 1]))
    }

    /// While the root is unreachable: wait on, or call it disconnected.
    func rootDecision(unreachableFor seconds: TimeInterval) -> RootDecision {
        seconds >= unreachableGrace ? .disconnected : .keepWaiting
    }

    /// Whether a failed read is worth another try. Never for a stop that was asked for, a full
    /// device, Photos errors, a verification mismatch or an item the source never listed.
    static func isRetryable(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        if error is ImportVerificationError || error is PhotoExportError || error is ImportDeliveryError { return false }
        if let sourceError = error as? ImportSourceError {
            switch sourceError {
            case .notAvailable, .sizeMismatch: return true
            case .unknownItem, .deleteNotSupported: return false
            }
        }
        switch ImportFailureClassifier.classify(error, phase: .copying, file: "") {
        case .storageFull, .photosUnsupported, .photosPermission, .photosBusy, .cancelled, .suspended,
             .duplicateCheckFailed:
            return false
        case .sourceDisconnected, .readError, .folderAccessLost, .unknown:
            return true
        }
    }

    /// The cause a read that is out of retries gets. The root still being reachable means the card
    /// is there and this one file does not read: it is a failed file, never "disconnected".
    static func finalCause(_ classified: ImportFailureCause, rootReachable: Bool?, file: String) -> ImportFailureCause {
        if classified == .sourceDisconnected, rootReachable == true { return .readError(file: file) }
        return classified
    }
}

// MARK: - What the app was doing

/// What the app itself was doing when an import stopped (nil: not known).
struct ImportAppFacts: Equatable, Sendable {
    var inForeground: Bool?
    var screenLocked: Bool?
}

/// Keeps `ImportAppFacts` up to date from the system's notifications, readable from any thread.
final class ImportAppStateMonitor: @unchecked Sendable {
    static let shared = ImportAppStateMonitor()

    private let lock = NSLock()
    private var current = ImportAppFacts()
    private var observers: [NSObjectProtocol] = []

    var facts: ImportAppFacts {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    private func update(_ change: (inout ImportAppFacts) -> Void) {
        lock.lock()
        change(&current)
        lock.unlock()
    }

    /// Reads the present state and follows it from now on (once).
    @MainActor
    func start() {
        guard observers.isEmpty else { return }
        let application = UIApplication.shared
        update {
            $0.inForeground = application.applicationState == .active
            $0.screenLocked = !application.isProtectedDataAvailable
        }
        let center = NotificationCenter.default
        let pairs: [(Notification.Name, (inout ImportAppFacts) -> Void)] = [
            (UIApplication.didBecomeActiveNotification, { $0.inForeground = true }),
            (UIApplication.willResignActiveNotification, { $0.inForeground = false }),
            (UIApplication.didEnterBackgroundNotification, { $0.inForeground = false }),
            (UIApplication.protectedDataWillBecomeUnavailableNotification, { $0.screenLocked = true }),
            (UIApplication.protectedDataDidBecomeAvailableNotification, { $0.screenLocked = false }),
        ]
        for (name, change) in pairs {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.update(change)
            })
        }
    }
}

// MARK: - What happened

/// Plain facts about why an import stopped: the last file, the system error, how long since a read
/// worked, whether the app was in front, whether the phone was locked, whether the card's folder was
/// still reachable. No volume identifiers and no names beyond the card-relative file path.
struct ImportStopDiagnostics: Codable, Equatable, Sendable {
    var lastFile: String?
    var errorDomain: String?
    var errorCode: Int?
    var secondsSinceLastRead: Int?
    var appInForeground: Bool?
    var screenLocked: Bool?
    var sourceReachable: Bool?
    /// Reads of the last file that were tried (1 = no retry).
    var readAttempts: Int?

    /// "What happened: ..." in one sentence per fact, only the facts that are known.
    var line: String {
        var parts: [String] = []
        if let lastFile { parts.append("the last file was \(lastFile)") }
        if let errorDomain, let errorCode {
            parts.append("the error was \(errorDomain) \(errorCode)")
        } else {
            parts.append("no read error was reported")
        }
        if let readAttempts, readAttempts > 1 { parts.append("the read was tried \(readAttempts) times") }
        if let secondsSinceLastRead {
            parts.append(secondsSinceLastRead == 1 ? "1 second since a read last worked" : "\(secondsSinceLastRead) seconds since a read last worked")
        } else {
            parts.append("no read had worked yet")
        }
        if let appInForeground { parts.append(appInForeground ? "the app was in front" : "the app was not in front") }
        if let screenLocked { parts.append(screenLocked ? "the phone was locked" : "the phone was unlocked") }
        if let sourceReachable { parts.append(sourceReachable ? "the card\u{2019}s folder was still reachable" : "the card\u{2019}s folder was not reachable") }
        return "What happened: " + parts.joined(separator: "; ") + "."
    }

    /// Builds the facts. `now` and `lastRead` give the seconds since a read last worked.
    static func make(lastFile: String?, error: ImportErrorDetail?, readAttempts: Int?, lastRead: Date?, now: Date,
                     app: ImportAppFacts, sourceReachable: Bool?) -> ImportStopDiagnostics {
        ImportStopDiagnostics(lastFile: lastFile, errorDomain: error?.domain, errorCode: error?.code,
                              secondsSinceLastRead: lastRead.map { max(0, Int(now.timeIntervalSince($0).rounded())) },
                              appInForeground: app.inForeground, screenLocked: app.screenLocked,
                              sourceReachable: sourceReachable, readAttempts: readAttempts)
    }
}

// MARK: - Carrying on by itself

/// Whether an import that stopped because its source went away, or because iOS paused it, starts
/// again by itself, and how. Never when the person paused or ended it, never while a run or a
/// listing is going, never for another card, never in a loop.
enum ImportAutoResumeDecision {
    struct Input: Equatable {
        var appActive: Bool
        var isImporting: Bool
        var isScanning: Bool
        /// A resume is already waiting for a listing to end.
        var resumeAlreadyWaiting: Bool
        /// The person paused or ended this import.
        var markedByPerson: Bool
        var sessionHasWorkLeft: Bool
        var stopReason: ImportStopReason?
        /// The session's source is in the list of sources.
        var sourceListed: Bool
        var sourceReachable: Bool
        /// The card now connected is the card of the import (false only when both are known and differ).
        var sameVolume: Bool
        var autoResumesSoFar: Int
        var secondsSinceLastAutoResume: TimeInterval?
    }

    enum Action: Equatable {
        case none
        /// Open the source again (it is read again) and start by itself once it is read.
        case reopenAndResume
    }

    static let maxAutoResumes = 5
    static let minimumSecondsBetween: TimeInterval = 15

    static func decide(_ input: Input) -> Action {
        guard input.appActive, !input.isImporting, !input.isScanning, !input.resumeAlreadyWaiting,
              !input.markedByPerson, input.sessionHasWorkLeft else { return .none }
        guard let reason = input.stopReason, reason.resumesWhenSourceReturns else { return .none }
        guard input.sourceListed, input.sourceReachable, input.sameVolume else { return .none }
        guard input.autoResumesSoFar < maxAutoResumes else { return .none }
        if let seconds = input.secondsSinceLastAutoResume, seconds < minimumSecondsBetween { return .none }
        return .reopenAndResume
    }

    /// Both identities known and different: another card.
    static func sameVolume(recorded: String?, now: String?) -> Bool {
        guard let recorded, let now else { return true }
        return recorded == now
    }
}
