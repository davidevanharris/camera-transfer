import Foundation

/// Limits of the camera FTP receiver. Anyone on the same Wi-Fi can reach it, so it slows and then locks out
/// password guessing, keeps the number of connections and the bytes it accepts bounded, keeps free space on
/// the phone, and drops connections that went quiet.
struct FTPLimits: Sendable {
    /// Control connections open at once (a camera uses one; the rest is room for reconnects).
    var maxSessions = 8
    /// One file (a long 4K video fits; a stream meant to fill the phone does not).
    var maxFileBytes: Int64 = 32 * 1024 * 1024 * 1024
    /// Everything one control connection uploads.
    var maxSessionBytes: Int64 = 256 * 1024 * 1024 * 1024
    /// Free space an upload must leave on the phone.
    var freeSpaceReserve: Int64 = 1024 * 1024 * 1024
    /// How often free space is checked again during an upload.
    var freeSpaceCheckInterval: Int64 = 64 * 1024 * 1024
    /// No command on the control connection (and no transfer running) for this long: closed.
    var controlIdleTimeout: TimeInterval = 300
    /// The same before a successful login (a connection that never logs in does not hold a place long).
    var loginIdleTimeout: TimeInterval = 60
    /// No bytes on a running upload's data connection for this long: the upload stops.
    var dataIdleTimeout: TimeInterval = 60

    static let standard = FTPLimits()

    /// Free space for the folder's volume, as iOS reports it for files the person wants (nil if unknown).
    static func availableBytes(at url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// A refused request: the FTP reply for the client and the line for the person's log.
struct FTPRefusal: Equatable, Sendable {
    let reply: String
    let notice: String
}

/// What an idle check decided.
enum FTPIdleOutcome: Equatable {
    case none
    /// No command for `controlIdleTimeout` and no transfer running: close the control connection.
    case closeControl
    /// A running transfer got no bytes for `dataIdleTimeout`: stop it.
    case abortTransfer
}

enum FTPIdlePolicy {
    static func check(now: Date, lastControl: Date, lastData: Date, transferring: Bool, loggedIn: Bool,
                      limits: FTPLimits = .standard) -> FTPIdleOutcome {
        if transferring {
            return now.timeIntervalSince(lastData) >= limits.dataIdleTimeout ? .abortTransfer : .none
        }
        let timeout = loggedIn ? limits.controlIdleTimeout : limits.loginIdleTimeout
        return now.timeIntervalSince(lastControl) >= timeout ? .closeControl : .none
    }
}

/// Wrong-password counting for the FTP receiver, per peer address and over all peers. Each wrong password
/// waits longer before its reply (1, 2, 4, 8 s); the fifth from one address locks that address out for
/// 10 minutes, and 20 from all addresses together lock everyone out for 5 minutes. A correct password resets
/// the counts. Counts are forgotten after 15 quiet minutes. Thread-safe.
final class FTPLoginGuard: @unchecked Sendable {
    struct Policy: Sendable {
        var peerAttempts = 5
        var peerLockout: TimeInterval = 600
        var globalAttempts = 20
        var globalLockout: TimeInterval = 300
        var forgetAfter: TimeInterval = 900
        var baseDelay: TimeInterval = 1
        var maxDelay: TimeInterval = 8
        var maxTrackedPeers = 512
    }

    enum Status: Equatable {
        case allowed
        case lockedOut(until: Date)
    }

    /// After a wrong password: how long to wait before replying, or a lockout that starts now.
    enum FailureOutcome: Equatable {
        case delay(TimeInterval)
        case lockedOut(until: Date)
    }

    private struct Record {
        var failures = 0
        var lastFailure = Date.distantPast
        var lockedUntil: Date?
    }

    let policy: Policy
    private let lock = NSLock()
    private var peers: [String: Record] = [:]
    private var overall = Record()

    init(policy: Policy = Policy()) {
        self.policy = policy
    }

    func status(peer: String, now: Date) -> Status {
        lock.withLock {
            var record = peers[peer] ?? Record()
            refresh(&record, now: now)
            peers[peer] = record.failures == 0 && record.lockedUntil == nil ? nil : record
            refresh(&overall, now: now)
            let until = [record.lockedUntil, overall.lockedUntil].compactMap { $0 }.max()
            return until.map { .lockedOut(until: $0) } ?? .allowed
        }
    }

    func recordFailure(peer: String, now: Date) -> FailureOutcome {
        lock.withLock {
            var record = peers[peer] ?? Record()
            refresh(&record, now: now)
            refresh(&overall, now: now)
            record.failures += 1
            record.lastFailure = now
            overall.failures += 1
            overall.lastFailure = now
            if record.failures >= policy.peerAttempts {
                record.lockedUntil = now.addingTimeInterval(policy.peerLockout)
            }
            if overall.failures >= policy.globalAttempts {
                overall.lockedUntil = now.addingTimeInterval(policy.globalLockout)
            }
            if peers[peer] == nil && peers.count >= policy.maxTrackedPeers,
               let oldest = peers.min(by: { $0.value.lastFailure < $1.value.lastFailure })?.key {
                peers.removeValue(forKey: oldest)
            }
            peers[peer] = record
            if let until = [record.lockedUntil, overall.lockedUntil].compactMap({ $0 }).max() {
                return .lockedOut(until: until)
            }
            let delay = policy.baseDelay * pow(2, Double(record.failures - 1))
            return .delay(min(delay, policy.maxDelay))
        }
    }

    func recordSuccess(peer: String) {
        lock.withLock {
            peers.removeValue(forKey: peer)
            overall = Record()
        }
    }

    /// Ends a lockout that has run out, and forgets failures after a quiet spell.
    private func refresh(_ record: inout Record, now: Date) {
        if let until = record.lockedUntil, until <= now {
            record = Record()
        } else if record.lockedUntil == nil, now.timeIntervalSince(record.lastFailure) >= policy.forgetAfter {
            record = Record()
        }
    }
}
