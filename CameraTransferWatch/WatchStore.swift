import Foundation
import Observation
import WatchKit

/// What the screens read. Holds the newest snapshot from the iPhone (and keeps the last one across
/// launches, so an old number is shown as old rather than not at all), plays the haptic when a job ends or
/// needs you, and sends the three controls.
@MainActor
@Observable
final class WatchStore {
    private(set) var status: WatchStatus?
    private(set) var isReachable = false
    /// The command being sent now.
    private(set) var pending: WatchCommand?
    /// The iPhone's last answer to a control, shown for a few seconds.
    private(set) var banner: String?
    /// An event that arrived by the queue that must arrive (the watch app was away).
    private(set) var event: WatchEvent?

    @ObservationIgnored private var client: WatchSessionClient?
    @ObservationIgnored private var lastHaptic: [String: Date] = [:]
    @ObservationIgnored private var bannerTask: Task<Void, Never>?
    private static let cacheKey = "watch.lastStatus"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey) {
            status = WatchWire.decode(WatchStatus.self, from: data)
        }
        client = WatchSessionClient(
            onStatus: { status in Task { @MainActor in WatchStoreHolder.apply(status) } },
            onEvent: { event in Task { @MainActor in WatchStoreHolder.apply(event) } },
            onReachable: { reachable in Task { @MainActor in WatchStoreHolder.setReachable(reachable) } })
        WatchStoreHolder.current = self
    }

    // MARK: Incoming

    func receive(_ new: WatchStatus) {
        if let old = status, !new.isNewer(than: old) { return }
        let events = WatchEventDetector.events(from: status, to: new)
        status = new
        if let data = WatchWire.encode(new) { UserDefaults.standard.set(data, forKey: Self.cacheKey) }
        // The haptic is for news, not for opening the app on an old result.
        for found in events where Date().timeIntervalSince(found.at) < 60 { buzz(for: found) }
    }

    func receive(_ found: WatchEvent) {
        guard Date().timeIntervalSince(found.at) < WatchStaleness.resultLifetime else { return }
        event = found
        buzz(for: found)
    }

    func setReachable(_ value: Bool) {
        isReachable = value
    }

    /// One haptic per job and outcome a minute, whichever way the news arrived first.
    private func buzz(for found: WatchEvent) {
        let key = found.id.split(separator: "|").dropLast().joined(separator: "|")
        if let last = lastHaptic[key], Date().timeIntervalSince(last) < 60 { return }
        lastHaptic[key] = Date()
        WKInterfaceDevice.current().play(found.kind.isGood ? .success : .notification)
    }

    // MARK: Controls

    /// Only while the iPhone app answers; otherwise says so.
    func send(_ command: WatchCommand, job: WatchJob?) {
        guard pending == nil else { return }
        guard isReachable, let client else {
            show(WatchWording.notReachable)
            return
        }
        pending = command
        let request = WatchCommandRequest(id: UUID().uuidString, command: command, jobID: job?.id, sentAt: Date())
        client.send(request) { reply in
            Task { @MainActor in WatchStoreHolder.finish(command, reply: reply) }
        }
    }

    func finish(_ command: WatchCommand, reply: WatchCommandReply?) {
        pending = nil
        guard let reply else {
            show(WatchWording.notReachable)
            WKInterfaceDevice.current().play(.failure)
            return
        }
        show(reply.message)
        WKInterfaceDevice.current().play(reply.ok ? .success : .failure)
    }

    private func show(_ text: String) {
        banner = text
        bannerTask?.cancel()
        bannerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            self?.banner = nil
        }
    }
}

/// The session's callbacks cannot capture the store before it exists; they go through here.
@MainActor
enum WatchStoreHolder {
    static weak var current: WatchStore?

    static func apply(_ status: WatchStatus) { current?.receive(status) }
    static func apply(_ event: WatchEvent) { current?.receive(event) }
    static func setReachable(_ value: Bool) { current?.setReachable(value) }
    static func finish(_ command: WatchCommand, reply: WatchCommandReply?) { current?.finish(command, reply: reply) }
}
