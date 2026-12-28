import Foundation
import NetworkExtension

/// Forgets a Wi-Fi network this app joined (NEHotspotConfigurationManager in the app; a fake in tests).
protocol HotspotConfigurationRemoving {
    func removeConfiguration(forSSID ssid: String)
    /// Every network this app configured that iOS still keeps (only this app's; nil: unknown).
    func configuredSSIDs() async -> [String]?
}

extension HotspotConfigurationRemoving {
    func configuredSSIDs() async -> [String]? { nil }
}

struct SystemHotspotConfigurations: HotspotConfigurationRemoving {
    func removeConfiguration(forSSID ssid: String) {
        NEHotspotConfigurationManager.shared.removeConfiguration(forSSID: ssid)
    }

    func configuredSSIDs() async -> [String]? {
        await withCheckedContinuation { continuation in
            NEHotspotConfigurationManager.shared.getConfiguredSSIDs { continuation.resume(returning: $0) }
        }
    }
}

/// Why the app may be done with a camera's Wi-Fi.
enum CameraNetworkEvent: Equatable {
    /// iOS could not join the network.
    case joinFailed
    /// The network was joined but the camera never answered.
    case connectFailed
    /// The user tapped Disconnect.
    case disconnected
    /// An Auto-Transfer session ended.
    case sessionEnded
}

/// When the app keeps or forgets the camera's Wi-Fi (pure, unit tested). The network is joined to
/// last (not join-once), so it stays while the app is in the background and a download can go on.
/// The cost is that iOS would rejoin the camera by itself later and leave the internet, so the app
/// forgets the network as soon as it is done with the camera, and never while a transfer runs.
enum CameraNetworkPolicy {
    /// The one line on the camera page that explains this ("iPad" or "iPhone").
    static func explanation(device: String) -> String {
        "This \(device) stays on the camera\u{2019}s Wi-Fi while photos copy, then leaves it."
    }

    /// Forget the network now?
    /// - transferRunning: a download or Auto-Transfer session is still using the camera.
    /// - stillConnected: the camera's page is still connected (the user is browsing it).
    static func shouldForget(_ event: CameraNetworkEvent, transferRunning: Bool, stillConnected: Bool) -> Bool {
        if transferRunning { return false }
        switch event {
        case .joinFailed, .connectFailed, .disconnected:
            return true
        case .sessionEnded:
            return !stillConnected
        }
    }
}

/// Remembers which camera networks this app joined and forgets them by `CameraNetworkPolicy`. The
/// names are kept in UserDefaults so a network left behind (the app was closed mid-transfer) is
/// forgotten at the next launch.
@MainActor
final class CameraNetworkKeeper {
    static let shared = CameraNetworkKeeper()
    static let defaultsKey = "joinedCameraNetworks"

    private let manager: HotspotConfigurationRemoving
    private let defaults: UserDefaults
    private(set) var joined: [CameraModel: String] = [:]

    init(manager: HotspotConfigurationRemoving = SystemHotspotConfigurations(), defaults: UserDefaults = .standard) {
        self.manager = manager
        self.defaults = defaults
        let stored = defaults.dictionary(forKey: CameraNetworkKeeper.defaultsKey) as? [String: String] ?? [:]
        for (raw, ssid) in stored {
            if let camera = CameraModel(rawValue: raw) { joined[camera] = ssid }
        }
    }

    /// Before a join: drop any configuration iOS kept for this name (it may hold an old password), and
    /// write the name down before iOS is asked: if the app is ended while iOS joins (or while the join
    /// is checked), the next launch still forgets it.
    func prepareJoin(ssid: String, camera: CameraModel? = nil) {
        manager.removeConfiguration(forSSID: ssid)
        if let camera {
            joined[camera] = ssid
            save()
        }
    }

    /// After a join attempt: remember a joined network; forget a failed one.
    func joinFinished(ssid: String, camera: CameraModel, result: HotspotJoinResult, transferRunning: Bool) {
        switch result {
        case .joined:
            joined[camera] = ssid
            save()
        case .failed:
            guard CameraNetworkPolicy.shouldForget(.joinFailed, transferRunning: transferRunning, stillConnected: false) else { return }
            manager.removeConfiguration(forSSID: ssid)
            if joined[camera] == ssid {
                joined[camera] = nil
                save()
            }
        }
    }

    /// The app may be done with the camera: forgets its network when the policy says so. Returns the
    /// forgotten name, if any.
    @discardableResult
    func release(camera: CameraModel, event: CameraNetworkEvent, transferRunning: Bool, stillConnected: Bool = false) -> String? {
        guard let ssid = joined[camera],
              CameraNetworkPolicy.shouldForget(event, transferRunning: transferRunning, stillConnected: stillConnected) else {
            return nil
        }
        manager.removeConfiguration(forSSID: ssid)
        joined[camera] = nil
        save()
        return ssid
    }

    /// At launch nothing is transferring: forget every camera network left from an earlier run.
    func forgetLeftovers() {
        guard !joined.isEmpty else { return }
        for ssid in Set(joined.values) {
            manager.removeConfiguration(forSSID: ssid)
        }
        joined = [:]
        save()
    }

    /// At launch, after `forgetLeftovers`: every network this app configured that iOS still keeps (also
    /// ones never written down, from older versions) is forgotten, except a join of this run. The app
    /// only ever configures camera networks, so iOS does not rejoin a camera by itself after the app
    /// was ended mid-transfer. Returns the names forgotten.
    @discardableResult
    func forgetEveryLeftover() async -> [String] {
        guard let configured = await manager.configuredSSIDs() else { return [] }
        let current = Set(joined.values)
        let stale = configured.filter { !current.contains($0) }
        for ssid in stale { manager.removeConfiguration(forSSID: ssid) }
        return stale
    }

    private func save() {
        var stored: [String: String] = [:]
        for (camera, ssid) in joined { stored[camera.rawValue] = ssid }
        defaults.set(stored, forKey: CameraNetworkKeeper.defaultsKey)
    }
}
