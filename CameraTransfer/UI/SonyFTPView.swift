import SwiftUI
import UIKit
import Observation

struct FTPLogEntry: Identifiable, Hashable {
    let id = UUID()
    let date: Date
    let text: String
    let isFile: Bool
}

@MainActor
@Observable
final class FTPServerController {
    var isRunning = false
    var errorMessage: String?
    var addresses: [LocalAddress] = []
    var port = AppDefaults.ftpPort
    var username = AppDefaults.ftpUsername
    var password = ""
    var log: [FTPLogEntry] = []
    var receivedCount = 0
    var receivedBytes: Int64 = 0
    var connectedClients = 0
    /// Set whenever a file arrives so other views (Library) can refresh.
    var lastReceivedAt: Date?
    /// What the user asked for with the toggle. The listener itself may be paused by the auto-transfer policy.
    var wantsRunning = false
    /// Why the policy stopped the listener (nil when not paused).
    var pausedReason: String?
    var photosAdded = 0

    @ObservationIgnored private var server: FTPServer?
    /// Files Photos confirmed while the app runs: a resend after the copy was removed is not added twice.
    @ObservationIgnored private var delivered = DeliveredFileRecord()
    /// Raised for each server started: events of a server stopped since (the policy stops and restarts the
    /// listener, iOS ends it while the app is suspended) arrive late and must not change the new one's state.
    @ObservationIgnored private(set) var serverGeneration = 0
    @ObservationIgnored private var policyTask: Task<Void, Never>?

    init() {
        refreshInfo()
    }

    /// Re-checks the phone-side policy: stops the listener when it denies, restarts it when it allows again.
    func evaluatePolicy() {
        guard wantsRunning else { return }
        let mode = AutoTransferSettings.mode()
        if mode == .manual {
            if pausedReason != nil {
                pausedReason = nil
                startServer()
            }
            return
        }
        let decision = PhoneBatteryMonitor.shared.decision(for: .notApplicable, mode: mode)
        if !decision.allowed {
            if isRunning {
                stopServer()
                append("Server paused. \(decision.reason)", isFile: false)
            }
            pausedReason = decision.reason
        } else if pausedReason != nil || !isRunning {
            if pausedReason != nil {
                append("Battery OK again; restarting the server.", isFile: false)
            }
            pausedReason = nil
            if !isRunning { startServer() }
        }
    }

    private func startPolicyLoop() {
        policyTask?.cancel()
        policyTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 15_000_000_000)
                } catch {
                    return
                }
                self?.evaluatePolicy()
            }
        }
    }

    func refreshInfo() {
        addresses = SampleMode.isActive ? SampleData.ftpAddresses : NetworkInterfaces.ipv4Addresses()
        if !isRunning {
            port = AppDefaults.ftpPortValue()
            username = AppDefaults.ftpUsernameValue()
            password = AppDefaults.ftpPasswordValue()
        }
    }

    func setRunning(_ shouldRun: Bool) {
        if shouldRun { start() } else { stop() }
    }

    func start() {
        wantsRunning = true
        pausedReason = nil
        startPolicyLoop()
        let decision = PhoneBatteryMonitor.shared.decision(for: .notApplicable)
        if AutoTransferSettings.mode() != .manual && !decision.allowed {
            pausedReason = decision.reason
            append("Server paused. \(decision.reason)", isFile: false)
            return
        }
        startServer()
    }

    func stop() {
        wantsRunning = false
        pausedReason = nil
        policyTask?.cancel()
        policyTask = nil
        stopServer()
    }

    private func startServer() {
        guard server == nil else { return }
        errorMessage = nil
        refreshInfo()
        guard (1024...65535).contains(port), let portValue = UInt16(exactly: port) else {
            errorMessage = FTPServerError.invalidPort(port).errorDescription
            return
        }
        guard !password.isEmpty else {
            errorMessage = "Set an FTP password in Settings first."
            return
        }
        let root = LibraryStore.shared.folder(for: .sony)
        serverGeneration += 1
        let generation = serverGeneration
        let newServer = FTPServer(port: portValue, root: root, username: username, password: password) { [weak self] event in
            Task { @MainActor in
                self?.receive(event, from: generation)
            }
        }
        do {
            try newServer.start()
            server = newServer
            isRunning = true
            connectedClients = 0
            KeepAwake.begin(.sonyReceiver)
            append("Server starting on port \(port)...", isFile: false)
        } catch {
            errorMessage = "Could not start the FTP server: \(error.localizedDescription)"
        }
    }

    private func stopServer() {
        server?.stop()
        server = nil
        serverGeneration += 1
        isRunning = false
        connectedClients = 0
        KeepAwake.end(.sonyReceiver)
    }

    func clearLog() {
        log = []
    }

    /// An event of the server started as `generation`. One from a server stopped since (a late `.failed` when
    /// iOS ended the listener during a suspension, arriving after the policy started a new one) used to stop
    /// the running server's bookkeeping and turn the switch off: now it only goes to the log. A file it
    /// received is still counted and handled (the file is real).
    func receive(_ event: FTPEvent, from generation: Int) {
        guard generation != serverGeneration else { return handle(event) }
        switch event {
        case .fileReceived, .transferFailed, .log, .loggedIn, .stopped, .notice:
            handle(event)
        case .started, .failed, .clientConnected, .clientDisconnected:
            break
        }
    }

    private func handle(_ event: FTPEvent) {
        switch event {
        case .started(let port):
            append("Listening on port \(port).", isFile: false)
            refreshInfo()
        case .stopped:
            append("Server stopped.", isFile: false)
        case .failed(let message):
            errorMessage = message
            append(message, isFile: false)
            server = nil
            isRunning = false
            wantsRunning = false
            policyTask?.cancel()
            policyTask = nil
            connectedClients = 0
            KeepAwake.end(.sonyReceiver)
        case .clientConnected(let host):
            connectedClients += 1
            append("Camera connected from \(host).", isFile: false)
        case .clientDisconnected(let host):
            connectedClients = max(0, connectedClients - 1)
            append("Disconnected: \(host).", isFile: false)
        case .loggedIn(let host):
            append("Logged in: \(host).", isFile: false)
        case .fileReceived(let name, let size, let url):
            receivedCount += 1
            receivedBytes += size
            lastReceivedAt = Date()
            append("Received \(name) (\(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)))", isFile: true)
            if AutoTransferSettings.mode() != .manual && FileKind.classify(filename: name) == .jpeg {
                addToPhotos(url)
            }
        case .transferFailed(let message):
            append(message, isFile: false)
        case .notice(let message):
            // Refusals (wrong passwords, lockouts, no space, too many connections, idle connections) always show.
            append(message, isFile: false)
        case .log(let message):
            // Keep raw protocol chatter out of the visible log except failures; it is noisy.
            if message.contains("Rejected") || message.contains("failed") {
                append(message, isFile: false)
            }
        }
    }

    /// Auto mode: add a received JPEG to Photos (add-only); delete the local copy unless "keep a copy" is on.
    private func addToPhotos(_ url: URL) {
        Task {
            // An upload the camera ended early (it slept, the Wi-Fi dropped) can still look complete
            // to FTP: such a file stays in the app folder and never goes to Photos.
            if let problem = DownloadValidator.problem(at: url, expected: RemotePhoto(folder: "", filename: url.lastPathComponent)) {
                self.append("\(url.lastPathComponent) kept in the app folder, not added to Photos: \(problem)", isFile: false)
                return
            }
            // Size, modification date and content hash of exactly what is handed to Photos, so the app's
            // copy is removed only if the file at this path is still that one afterwards.
            let recorded = await Task.detached(priority: .utility) { ExportedFileIdentity.read(url) }.value
            // The camera sent again a file Photos already confirmed (it missed the 226 after auto mode had
            // removed the first copy): not added a second time.
            if let recorded, self.delivered.contains(name: url.lastPathComponent, identity: recorded) {
                self.append("\(url.lastPathComponent) is already in Photos; the camera sent it again.", isFile: false)
                if !AutoTransferSettings.keepCopy() {
                    let current = await Task.detached(priority: .utility) { ExportedFileIdentity.read(url) }.value
                    if case .delete = AutoAddDeletion.decide(name: url.lastPathComponent, recorded: recorded,
                                                             current: current, photosConfirmed: true) {
                        try? LibraryStore.shared.deleteFile(at: url)
                    }
                }
                return
            }
            do {
                let result = try await PhotoExporter.export([url], camera: .sony)
                if result.confirmed > 0 && result.failures.isEmpty {
                    self.photosAdded += 1
                    if let recorded { self.delivered.insert(name: url.lastPathComponent, identity: recorded) }
                    self.append("Added \(url.lastPathComponent) to Photos.", isFile: true)
                    // Only a copy Photos confirmed by reading it back, and still the same file, is removed.
                    if !AutoTransferSettings.keepCopy() {
                        let current = await Task.detached(priority: .utility) { ExportedFileIdentity.read(url) }.value
                        switch AutoAddDeletion.decide(name: url.lastPathComponent, recorded: recorded,
                                                      current: current, photosConfirmed: true) {
                        case .delete:
                            do {
                                try LibraryStore.shared.deleteFile(at: url)
                                self.lastReceivedAt = Date()
                            } catch {
                                self.append("\(url.lastPathComponent) is in Photos; its copy in the app folder could not be removed and was kept.", isFile: false)
                            }
                        case .keep(let reason):
                            self.append(reason, isFile: false)
                        }
                    }
                } else if result.unconfirmed > 0 && result.failures.isEmpty {
                    self.photosAdded += 1
                    self.append("\(url.lastPathComponent) \(PhotosWording.addOnlyNote); kept in the app folder.", isFile: true)
                } else {
                    self.append("Could not add \(url.lastPathComponent) to Photos (kept in the app folder): " + result.failures.joined(separator: "; "), isFile: false)
                }
            } catch {
                self.append("Could not add \(url.lastPathComponent) to Photos (kept in the app folder): \(CameraError.userMessage(for: error, baseURL: nil))", isFile: false)
            }
        }
    }

    private func append(_ text: String, isFile: Bool) {
        log.insert(FTPLogEntry(date: Date(), text: text, isFile: isFile), at: 0)
        if log.count > 3000 {
            log.removeLast(log.count - 3000)
        }
    }
}

struct SonyFTPView: View {
    @Bindable var controller: FTPServerController
    @AppStorage(AutoTransferSettings.modeKey) private var mode: AutoTransferMode = .manual
    @State private var showSetup = true
    @State private var showActivity = false
    @Environment(\.openCameraFirmware) private var openFirmware

    private var recentFiles: [FTPLogEntry] { Array(controller.log.filter(\.isFile).prefix(5)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                receiverCard
                credentialsCard
                VStack(alignment: .leading, spacing: Spacing.m) {
                    AutoTransferModePicker(cameraBattery: .notApplicable)
                    if mode != .manual {
                        Footnote("Each JPEG the camera sends goes straight to Photos. The A7CR's battery can't be read over FTP, so only this device's battery is checked. Added so far: \(controller.photosAdded).")
                    }
                }
                .dsCard()
                DisclosureCard(title: "Set up the camera", symbol: "list.number", isExpanded: $showSetup) {
                    StepList(steps: SonyFTPView.steps)
                }
                recentCard
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.top, Spacing.m)
            .padding(.bottom, Spacing.xxl)
            .dsReadableWidth()
        }
        .background(Color.dsBackground)
        .navigationTitle("Sony A7CR")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                StableMenu(key: "more") {
                    Button { controller.refreshInfo() } label: { Label("Refresh addresses", systemImage: "arrow.clockwise") }
                    Section {
                        if let openFirmware {
                            Button { presentAfterMenu { openFirmware() } } label: { Label("Firmware", systemImage: "cpu") }
                        }
                        Button { presentAfterMenu { showActivity = true } } label: { Label("Troubleshooting", systemImage: "stethoscope") }
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .equatable()
            }
        }
        .sheet(isPresented: $showActivity) {
            NavigationStack {
                FTPActivityView(controller: controller)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showActivity = false } }
                    }
            }
        }
        .onAppear {
            controller.refreshInfo()
            controller.evaluatePolicy()
            if controller.receivedCount > 0 { showSetup = false }
        }
        .onChange(of: mode) { _, _ in
            controller.evaluatePolicy()
        }
    }

    private var receiverCard: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Toggle(isOn: Binding(get: { controller.wantsRunning },
                                 set: { controller.setRunning($0) })) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Receive from the camera").font(.dsCardTitle)
                    Text(controller.isRunning
                         ? (controller.connectedClients > 0 ? "Camera connected" : "Waiting for the camera")
                         : "Off")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .tint(.accentColor)
            if let paused = controller.pausedReason {
                Banner(kind: .warning, title: "Paused for battery",
                       message: paused + " It starts again by itself when the battery allows.")
            }
            if let error = controller.errorMessage {
                Banner(kind: .error, message: error)
            }
            if controller.isRunning {
                // Side by side when they fit; stacked at large text (never a word broken mid-word).
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.xl) { figures }
                    VStack(alignment: .leading, spacing: Spacing.s) { figures }
                }
            }
            Footnote("Keep this app open while the camera sends. The screen stays on while receiving.")
        }
        .dsCard()
    }

    @ViewBuilder
    private var figures: some View {
        figure("\(controller.connectedClients)", "connected")
        figure("\(controller.receivedCount)", "received")
        figure(ByteCountFormatter.string(fromByteCount: controller.receivedBytes, countStyle: .file), "in total")
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.dsFigure).lineLimit(1).fixedSize()
            Text(label).font(.footnote).foregroundStyle(.secondary).lineLimit(1).fixedSize()
        }
        .accessibilityElement(children: .combine)
    }

    private var credentialsCard: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            CardHeader(title: "Enter these on the camera", symbol: "keyboard")
            VStack(spacing: 0) {
                if controller.addresses.isEmpty {
                    Text("No network yet. Join a Wi-Fi network or turn on Personal Hotspot.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, Spacing.m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(controller.addresses) { address in
                        CopyableValueRow(title: "Host (\(address.friendlyName))", value: address.address)
                        Divider()
                    }
                }
                CopyableValueRow(title: "Port", value: String(controller.port))
                Divider()
                CopyableValueRow(title: "User", value: controller.username)
                Divider()
                CopyableValueRow(title: "Password", value: controller.password, isSecret: true)
            }
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.xs)
            .background(Color.dsInset, in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
            Footnote("Also set Passive Mode to On and Secure Protocol to Off. Port, user and password can be changed in Settings.")
        }
        .dsCard()
    }

    private var recentCard: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            CardHeader(title: "Recently received", symbol: "clock")
            if recentFiles.isEmpty {
                Footnote("Nothing received yet.")
            } else {
                ForEach(recentFiles) { entry in
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: "photo").foregroundStyle(.secondary)
                        Text(entry.text).font(.subheadline)
                        Spacer(minLength: Spacing.s)
                        Text(entry.date, style: .time).font(.footnote).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .dsCard()
    }

    static let steps: [String] = [
        "Put this device and the camera on the same network: turn on Personal Hotspot here and join it from the camera (MENU › Network › Wi-Fi › Access Point Set.), or join both to the same Wi-Fi.",
        "Turn on Receive from the camera above. Allow Local Network access if iOS asks.",
        "On the camera: MENU › Network › Transfer/Remote › FTP Transfer Func. › Server Setting (names vary a little by firmware). Pick a server slot and enter the host, port, user and password shown above. On your hotspot, use the Personal Hotspot host.",
        "In the same Server Setting: Passive Mode On, Secure Protocol Off. Directory can stay empty.",
        "Back in FTP Transfer Func.: turn FTP Function on, choose the server slot, then use FTP Transfer to send pictures (JPEG, RAW or RAW+JPEG). Auto FTP Transfer sends each shot as you take it.",
        "Received files appear in the Library tab and in \(AppIdentity.filesPath("Sony A7CR")).",
        "For hands-off auto-transfer: turn on the camera's Auto FTP Transfer with file type JPEG only, then choose an auto-transfer setting above."
    ]
}

/// The receiver's full activity (connections, files, refusals), for Troubleshooting.
struct FTPActivityView: View {
    let controller: FTPServerController

    var body: some View {
        List {
            if controller.log.isEmpty {
                Text("Nothing yet.").foregroundStyle(.secondary)
            } else {
                ForEach(controller.log) { entry in
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: entry.isFile ? "checkmark.circle.fill" : "info.circle")
                            .foregroundStyle(entry.isFile ? Color.dsSuccess : Color.secondary)
                        VStack(alignment: .leading) {
                            Text(entry.text).font(.subheadline)
                            Text(entry.date, style: .time).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Receiver Activity")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !controller.log.isEmpty {
                // Share and Clear are two buttons, not a menu: the log grows while the camera sends, and a menu
                // that depends on it would close again each time a line arrives.
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ShareLink(item: DiagnosticsInfo.shareText(title: "Sony FTP activity",
                                                              lines: controller.log.reversed().map { "\($0.date.formatted(date: .omitted, time: .standard)) \($0.text)" })) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    Button(role: .destructive) { controller.clearLog() } label: { Label("Clear", systemImage: "trash") }
                }
            }
        }
    }
}
