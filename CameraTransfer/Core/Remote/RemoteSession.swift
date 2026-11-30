import Foundation
import UIKit
import Observation

/// The single remote-control session shared by the iPhone Remote tab and the Apple Watch.
/// Commands from either side go through `perform(_:)`, and every change is pushed to the Watch.
@MainActor
@Observable
final class RemoteSession {
    static let shared = RemoteSession()

    private static let cameraKey = "remoteCamera"

    private(set) var camera: RemoteCameraID
    private(set) var connection: RemoteConnectionState = .disconnected
    private(set) var statusText = "Not connected"
    private(set) var capabilities: RemoteCapabilities = []
    private(set) var isRecording = false
    private(set) var isBusy = false
    private(set) var settings: [RemoteSetting] = []
    private(set) var batteryPercent: Int?
    private(set) var shotCount = 0
    private(set) var liveImage: UIImage?
    private(set) var isLiveViewRunning = false
    private(set) var log: [String] = []
    /// Last error, shown under the controls until the next successful command.
    private(set) var errorMessage: String?

    var wantsLiveView = true {
        didSet {
            if wantsLiveView { startLiveViewIfPossible() } else { stopLiveView() }
        }
    }

    @ObservationIgnored private var remote: (any CameraRemote)?
    @ObservationIgnored private var liveViewTask: Task<Void, Never>?
    @ObservationIgnored private var watchWantsPreview = false
    @ObservationIgnored private var lastWatchFrameAt = Date.distantPast
    @ObservationIgnored private let makeRemote: (RemoteCameraID) -> any CameraRemote

    init(makeRemote: @escaping (RemoteCameraID) -> any CameraRemote = RemoteFactory.make) {
        let stored = UserDefaults.standard.string(forKey: Self.cameraKey).flatMap(RemoteCameraID.init(rawValue:))
        self.camera = stored ?? .sony
        self.makeRemote = makeRemote
    }

    var snapshot: RemoteSnapshot {
        RemoteSnapshot(camera: camera,
                       connection: connection,
                       statusText: errorMessage ?? statusText,
                       capabilities: capabilities,
                       isRecording: isRecording,
                       isBusy: isBusy,
                       settings: settings,
                       batteryPercent: batteryPercent,
                       shotCount: shotCount)
    }

    // MARK: Commands

    func perform(_ command: RemoteCommand) async {
        switch command {
        case .selectCamera(let newCamera):
            await select(newCamera)
        case .connect:
            await connect()
        case .disconnect:
            await disconnect()
        case .takePicture:
            await run("Shutter") { remote in
                try await remote.takePicture()
                self.shotCount += 1
            }
        case .halfPress(let pressed):
            await run(pressed ? "Focus" : "Release focus", showsBusy: false) { remote in
                try await remote.halfPress(pressed)
            }
        case .toggleRecording:
            let start = !isRecording
            await run(start ? "Start recording" : "Stop recording") { remote in
                if start {
                    try await remote.startRecording()
                } else {
                    try await remote.stopRecording()
                }
                self.isRecording = start
            }
        case .setSetting(let kind, let value):
            await setSetting(kind, to: value)
        case .stepSetting(let kind, let steps):
            guard let setting = settings.first(where: { $0.kind == kind }), let target = setting.stepped(by: steps) else {
                publish()
                return
            }
            await setSetting(kind, to: target)
        case .refreshSettings:
            await run("Read settings", showsBusy: false) { remote in
                self.settings = try await remote.readSettings()
            }
        case .requestSnapshot:
            publish()
        case .setWatchPreview(let on):
            watchWantsPreview = on
            publish()
        }
    }

    func focus(at point: CGPoint) async {
        await run("Touch focus", showsBusy: false) { remote in
            try await remote.focus(at: point)
        }
    }

    func clearLog() {
        log.removeAll()
    }

    // MARK: Connection

    private func select(_ newCamera: RemoteCameraID) async {
        guard newCamera != camera else {
            publish()
            return
        }
        await disconnect()
        camera = newCamera
        UserDefaults.standard.set(newCamera.rawValue, forKey: Self.cameraKey)
        statusText = "Not connected"
        publish()
    }

    private func connect() async {
        if connection == .connected || connection == .connecting { return }
        let remote = makeRemote(camera)
        self.remote = remote
        connection = .connecting
        statusText = "Connecting to \(camera.displayName)..."
        errorMessage = nil
        settings = []
        capabilities = await remote.capabilities
        publish()
        append("Connecting to \(camera.displayName)")
        do {
            try await remote.connect(log: { [weak self] line in
                Task { @MainActor in self?.append(line) }
            })
            connection = .connected
            capabilities = await remote.capabilities
            statusText = "Connected to \(camera.displayName)"
            batteryPercent = await remote.batteryPercent()
            append(statusText)
            publish()
            if capabilities.contains(.settings) {
                await perform(.refreshSettings)
            }
            startLiveViewIfPossible()
        } catch {
            connection = .failed
            statusText = Self.message(for: error)
            append("Connect failed: \(statusText)")
            await remote.disconnect()
            self.remote = nil
            publish()
        }
    }

    private func disconnect() async {
        stopLiveView()
        guard let remote else {
            connection = .disconnected
            publish()
            return
        }
        self.remote = nil
        await remote.disconnect()
        connection = .disconnected
        statusText = "Disconnected"
        isRecording = false
        settings = []
        liveImage = nil
        append("Disconnected")
        publish()
    }

    private func setSetting(_ kind: RemoteSettingKind, to value: String) async {
        await run("Set \(kind.title) to \(value)", showsBusy: false) { remote in
            try await remote.setSetting(kind, to: value)
            // Re-read: cameras often clamp or reject values, and one change can move another (e.g. mode).
            self.settings = try await remote.readSettings()
        }
    }

    /// Runs one camera command with consistent busy state, logging, error display and Watch updates.
    private func run(_ name: String,
                     showsBusy: Bool = true,
                     _ body: @MainActor (any CameraRemote) async throws -> Void) async {
        guard let remote, connection == .connected else {
            errorMessage = RemoteError.notConnected.errorDescription
            publish()
            return
        }
        if showsBusy { isBusy = true }
        publish()
        do {
            try await body(remote)
            errorMessage = nil
            append(name)
        } catch {
            errorMessage = Self.message(for: error)
            append("\(name) failed: \(errorMessage ?? "")")
        }
        if showsBusy { isBusy = false }
        publish()
    }

    // MARK: Live view

    private func startLiveViewIfPossible() {
        guard wantsLiveView, liveViewTask == nil, connection == .connected,
              capabilities.contains(.liveView), let remote else { return }
        isLiveViewRunning = true
        liveViewTask = Task { [weak self] in
            do {
                let frames = try await remote.liveViewFrames()
                for try await jpeg in frames {
                    if Task.isCancelled { break }
                    await self?.received(frame: jpeg)
                }
            } catch is CancellationError {
            } catch {
                await self?.append("Live view stopped: \(Self.message(for: error))")
            }
            await self?.liveViewEnded()
        }
    }

    private func stopLiveView() {
        liveViewTask?.cancel()
        liveViewTask = nil
        isLiveViewRunning = false
    }

    private func liveViewEnded() {
        liveViewTask = nil
        isLiveViewRunning = false
    }

    private func received(frame jpeg: Data) async {
        guard let image = UIImage(data: jpeg) else { return }
        liveImage = image
        if watchWantsPreview, Date().timeIntervalSince(lastWatchFrameAt) >= 0.5 {
            lastWatchFrameAt = Date()
            if let small = Self.watchPreview(from: image) {
                WatchRelay.shared.sendPreview(small)
            }
        }
    }

    /// A small JPEG (about 200 px wide) that fits comfortably in a WatchConnectivity message.
    nonisolated static func watchPreview(from image: UIImage, width: CGFloat = 200) -> Data? {
        guard image.size.width > 0 else { return nil }
        let scale = min(1, width / image.size.width)
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return small.jpegData(compressionQuality: 0.5)
    }

    // MARK: Helpers

    private func publish() {
        WatchRelay.shared.publish(snapshot)
    }

    func append(_ line: String) {
        let stamp = Date().formatted(date: .omitted, time: .standard)
        log.append("\(stamp)  \(line)")
        if log.count > 300 {
            log.removeFirst(log.count - 300)
        }
    }

    nonisolated static func message(for error: Error) -> String {
        if let localized = error as? LocalizedError, let text = localized.errorDescription {
            return text
        }
        return CameraError.userMessage(for: error, baseURL: nil)
    }
}
