import SwiftUI

/// Merges two time-ordered logs whose lines start with "HH:mm:ss" (stable: equal seconds keep
/// each log's own order, the first log's lines first).
enum DebugLogMerge {
    static func merge(_ first: [String], _ second: [String]) -> [String] {
        var result: [String] = []
        result.reserveCapacity(first.count + second.count)
        var i = 0
        var j = 0
        while i < first.count && j < second.count {
            if first[i].prefix(8) <= second[j].prefix(8) {
                result.append(first[i])
                i += 1
            } else {
                result.append(second[j])
                j += 1
            }
        }
        result.append(contentsOf: first[i...])
        result.append(contentsOf: second[j...])
        return result
    }
}

/// Top of the DJI page: the dependable route first, then what is official and what is beta.
struct DJIIntroCard: View {
    /// Opens the Import tab (nil hides the entry).
    let openImporter: (() -> Void)?
    /// The notes on how the remote and the Wi-Fi beta work, behind an (i) so the actions come first.
    @State private var showsAbout = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            if let openImporter {
                Button(action: openImporter) {
                    NavigationRowLabel(title: "Import from the card or USB",
                                       subtitle: "Recommended. Use a card reader, or connect the camera by cable with USB Mode on (swipe down › Settings › USB Mode).",
                                       symbol: "sdcard.fill")
                }
                .buttonStyle(.plain)
                Divider()
            }
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showsAbout.toggle() }
            } label: {
                Label("Wi-Fi transfer is a beta", systemImage: "info.circle")
                    .font(.footnote)
                    .frame(minHeight: HitTarget.minimum, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .accessibilityValue(showsAbout ? "Expanded" : "Collapsed")
            if showsAbout {
                Footnote("Remote control uses DJI's official Bluetooth protocol. Wi-Fi transfer is a beta built on community research into DJI Mimo; it hasn't been tried on an Action 6 yet and a DJI update can break it. The camera must have been set up once in DJI Mimo.")
            }
        }
        .dsCard()
    }
}

/// "Remote": DJI's R SDK over Bluetooth (status readout, shutter, record, mode, sleep).
struct DJIRemoteCard: View {
    let remote: DJIRemoteController
    /// The Wi-Fi transfer is using (or about to use) the camera; the remote must wait.
    let mediaBusy: Bool

    @State private var errorText: String?
    @State private var confirmSleep = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            CardHeader(title: "Remote control", symbol: "av.remote") {
                StatusPill(text: "Official", tone: .neutral, symbol: "checkmark.seal")
            }
            phaseView
            if remote.phase == .connected {
                statusView
                controls
            }
            if let message = remote.lastMessage {
                Footnote(message)
            }
            if let errorText {
                Banner(kind: .error, message: errorText)
            }
            Footnote("The first time, confirm this device on the camera's screen. A phone can't wake a sleeping camera: press one of its buttons. The remote and Wi-Fi transfer can't run at the same time.")
        }
        .dsCard()
        .confirmationDialog("Put the camera to sleep?", isPresented: $confirmSleep, titleVisibility: .visible) {
            Button("Sleep", role: .destructive) {
                act { try await remote.sleepCamera() }
            }
        } message: {
            Text("This \(DeviceWords.word) cannot wake it again. Press a button on the camera to wake it.")
        }
    }

    @ViewBuilder
    private var phaseView: some View {
        switch remote.phase {
        case .idle, .failed:
            if case .failed(let message) = remote.phase {
                Banner(kind: .error, message: message)
            }
            Button {
                errorText = nil
                remote.connectRemote()
            } label: {
                Label("Connect remote", systemImage: "dot.radiowaves.left.and.right")
            }
            .buttonStyle(.dsSecondary)
            .disabled(mediaBusy)
            if mediaBusy {
                Footnote("Wi-Fi transfer is connected. Disconnect it to use the remote.")
            }
        case .connecting(let step):
            ProgressRow(title: step, onCancel: { remote.disconnectRemote() })
        case .awaitingApproval(let code):
            ProgressRow(title: "Confirm on the camera's screen", detail: "Code sent to the camera: \(code)",
                        onCancel: { remote.disconnectRemote() })
        case .connected:
            HStack {
                StatusPill(text: remote.sleepRequested ? "Connected · camera asleep" : "Connected", tone: .success)
                Spacer()
                Button("Disconnect") { remote.disconnectRemote() }
                    .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
            }
        }
    }

    @ViewBuilder
    private var statusView: some View {
        let status = remote.remoteStatus
        VStack(alignment: .leading, spacing: 4) {
            if let status {
                row("Mode", status.modeName + (status.isCapturing ? " - \(status.stateName)" : ""))
                if status.isRecording {
                    row("Recording", "REC " + DJIRemoteStatus.clock(UInt32(status.recordSeconds)))
                }
                let format = [status.resolutionLabel, status.frameRateLabel].compactMap { $0 }.joined(separator: ", ")
                if !format.isEmpty { row("Format", format) }
                row("Storage left", storageText(status))
                if let warning = status.overheatText { row("Temperature", warning) }
                if status.isAsleep { row("Power", "asleep") }
            }
            if let text = remote.remoteStatusText {
                row(status == nil ? "Mode" : "Camera shows", text.label)
            }
            row("Battery", DJIRemoteCard.batteryText(CameraBatteryStore.shared.status(for: .djiAction6)))
            if status == nil && remote.remoteStatusText == nil {
                Text("Waiting for the camera's status…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let version = remote.version {
                row("Camera", version)
            }
        }
    }

    private func storageText(_ status: DJIRemoteStatus) -> String {
        var parts: [String] = []
        if status.remainingMB > 0 {
            parts.append(String(format: "%.1f GB", Double(status.remainingMB) / 1024))
        }
        if status.isPhotoMode {
            if status.remainingPhotos > 0 { parts.append("\(status.remainingPhotos) photos") }
        } else if status.remainingSeconds > 0 {
            parts.append(DJIRemoteStatus.clock(status.remainingSeconds) + " of video")
        }
        return parts.isEmpty ? "not reported" : parts.joined(separator: ", ")
    }

    /// The battery as CameraBatteryStore has it (same value as the status header): "80%", a
    /// last-known value marked as such, or "—" until the camera has sent one.
    static func batteryText(_ status: CameraBatteryStatus) -> String {
        guard let reading = status.reading else { return "—" }
        return status.isStale ? "\(reading.valueText) (last known)" : reading.valueText
    }

    private func row(_ title: String, _ value: String) -> some View {
        FactRow(title: title, value: value)
    }

    @ViewBuilder
    private var controls: some View {
        let busy = remote.busyAction != nil || remote.sleepRequested
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    act { try await remote.pressShutter() }
                } label: {
                    Label("Shutter", systemImage: "circle.inset.filled")
                }
                .buttonStyle(.ds(.primary, compact: true))
                // The list of modes never changes; battery and status updates must not close it while open.
                StableMenu(key: "mode") {
                    ForEach(DJICameraMode.selectable) { mode in
                        Button(mode.name) {
                            act { try await remote.switchMode(mode) }
                        }
                    }
                } label: {
                    Label("Mode", systemImage: "camera.badge.ellipsis")
                }
                .equatable()
                .buttonStyle(.ds(.secondary, compact: true))
            }
            HStack {
                Button {
                    act { try await remote.startRecording() }
                } label: {
                    Label("Record", systemImage: "record.circle")
                }
                .buttonStyle(.ds(.secondary, compact: true))
                Button {
                    act { try await remote.stopRecording() }
                } label: {
                    Label("Stop", systemImage: "stop.circle")
                }
                .buttonStyle(.ds(.secondary, compact: true))
            }
            HStack {
                Button(role: .destructive) {
                    confirmSleep = true
                } label: {
                    Label("Sleep", systemImage: "moon.zzz")
                }
                .buttonStyle(.ds(.destructive, fullWidth: false, compact: true))
                Spacer()
                if let action = remote.busyAction {
                    ProgressView()
                    Text(action).font(.caption)
                }
            }
        }
        .font(.subheadline)
        .disabled(busy)
    }

    private func act(_ action: @escaping () async throws -> Void) {
        errorText = nil
        Task {
            do {
                try await action()
            } catch {
                errorText = CameraError.userMessage(for: error, baseURL: nil)
            }
        }
    }
}

/// Bluetooth camera selection and the steps of the beta Wi-Fi transfer.
struct DJIWirelessCard: View {
    @Bindable var ble: DJIBLE
    @Binding var isExpanded: Bool
    @AppStorage(DJIIdentityStore.useSharedIdentifierKey) private var useSharedIdentifier = false

    var body: some View {
        DisclosureCard(title: "Wi-Fi transfer (beta)", symbol: "wifi", isExpanded: $isExpanded) {
            StepList(steps: DJIWirelessCard.steps)
            Footnote(DJIWirelessCard.note)

            if let name = ble.rememberedName {
                HStack(spacing: Spacing.m) {
                    Image(systemName: DJIIdentityStore.isMediaPaired() ? "checkmark.seal.fill" : "camera")
                        .foregroundStyle(DJIIdentityStore.isMediaPaired() ? Color.dsSuccess : Color.secondary)
                    Text(name).font(.body.monospaced())
                    Spacer()
                    Button("Forget", role: .destructive) { ble.forget() }
                        .buttonStyle(.ds(.destructive, fullWidth: false, compact: true))
                }
            } else {
                Footnote("No camera chosen yet. Connect picks the first DJI camera it finds, or use Find camera.")
            }

            if ble.stage == .scanning {
                HStack {
                    ProgressView()
                    Text("Looking for cameras…").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Button("Stop") { ble.stopScan() }
                        .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                }
            } else {
                Button("Find camera") { ble.startScan() }
                    .buttonStyle(.dsSecondary)
            }

            ForEach(ble.discovered) { device in
                Button {
                    ble.choose(device)
                } label: {
                    HStack {
                        Image(systemName: "camera.fill").foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading) {
                            Text(device.name).foregroundStyle(.primary)
                            if let model = device.modelName {
                                Text(model).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if device.id == ble.rememberedID {
                            Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                        }
                    }
                    .frame(minHeight: HitTarget.minimum)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Toggle(isOn: $useSharedIdentifier) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pair with the shared identifier")
                        .font(.subheadline)
                    Text("Try this if pairing fails: it sends the identifier other third-party apps use.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    static let steps: [String] = [
        "On the camera, swipe down › Settings › Wireless Connection and make sure it is on. Close DJI Mimo on other phones so it doesn't hold the camera.",
        "Tap Connect. The first time, confirm this device on the camera's screen.",
        "The app gets the camera's Wi-Fi details over Bluetooth and asks iOS to join (tap Join). Listing the files takes a few seconds per 45 files.",
        "Choose files and tap Download, or turn on auto-transfer. Disconnect takes the camera out of playback; its Wi-Fi turns itself off when idle."
    ]

    static let note = "Built on DJI Mimo's media protocol as documented by the open-source projects osmo-sync and Osmosis. If something fails, share the log from Troubleshooting (••• menu). Videos go to Photos only if \u{201C}Add DJI Videos to Photos\u{201D} is on in the import options."
}
