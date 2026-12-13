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

/// Top of the DJI screen: what is official, what is experimental, and the dependable route.
struct DJIIntroCard: View {
    /// Opens the Import tab (nil hides the entry).
    let openImporter: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let openImporter {
                Button(action: openImporter) {
                    HStack {
                        Label("Import from card or USB", systemImage: "externaldrive")
                            .font(.headline)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.bold())
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
                Text("The dependable route: the microSD card in a card reader, or the camera on a USB-C cable with USB Mode on (swipe down > Settings > USB Mode). Opens the Import tab, which finds it automatically.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
            }
            Text("Remote uses DJI's official Bluetooth remote protocol. Wi-Fi transfer uses DJI Mimo's media protocol as reverse-engineered by the community: it is experimental, has not been tried with this app on an Action 6, and a DJI firmware update can break it. The camera must have been activated once in DJI Mimo.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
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
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Remote", systemImage: "av.remote")
                    .font(.headline)
                Spacer()
                Text("DJI R SDK, official")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            phaseView
            if remote.phase == .connected {
                statusView
                controls
            }
            if let message = remote.lastMessage {
                Text(message)
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let errorText {
                Text(errorText)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("The first time, the camera asks you to confirm this iPhone on its screen. An iPhone cannot wake a sleeping camera (DJI's wake-up is a Bluetooth broadcast that iOS apps cannot send): wake it with one of its buttons. The remote and the Wi-Fi transfer cannot run at the same time.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        .confirmationDialog("Put the camera to sleep?", isPresented: $confirmSleep, titleVisibility: .visible) {
            Button("Sleep", role: .destructive) {
                act { try await remote.sleepCamera() }
            }
        } message: {
            Text("This iPhone cannot wake it again. Press a button on the camera to wake it.")
        }
    }

    @ViewBuilder
    private var phaseView: some View {
        switch remote.phase {
        case .idle, .failed:
            if case .failed(let message) = remote.phase {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                errorText = nil
                remote.connectRemote()
            } label: {
                Label("Connect remote", systemImage: "dot.radiowaves.left.and.right")
            }
            .buttonStyle(.borderedProminent)
            .disabled(mediaBusy)
            if mediaBusy {
                Text("The Wi-Fi transfer is connected. Disconnect it to use the remote.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        case .connecting(let step):
            HStack(spacing: 8) {
                ProgressView()
                Text(step).font(.footnote)
            }
            Button("Cancel", role: .cancel) { remote.disconnectRemote() }
                .font(.footnote)
        case .awaitingApproval(let code):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Confirm the connection on the camera's screen.")
                        .font(.footnote.bold())
                }
                Text("Code sent to the camera: \(code). The camera may show it in its prompt.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Cancel", role: .cancel) { remote.disconnectRemote() }
                    .font(.footnote)
            }
        case .connected:
            HStack {
                Label(remote.sleepRequested ? "Connected (camera asleep)" : "Connected", systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.green)
                Spacer()
                Button("Disconnect") { remote.disconnectRemote() }
                    .font(.footnote)
                    .buttonStyle(.bordered)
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
                Text("Waiting for the camera's status...")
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
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
            Text(value)
                .font(.footnote.monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
        }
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
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Menu {
                    ForEach(DJICameraMode.selectable) { mode in
                        Button(mode.name) {
                            act { try await remote.switchMode(mode) }
                        }
                    }
                } label: {
                    Label("Mode", systemImage: "camera.badge.ellipsis")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            HStack {
                Button {
                    act { try await remote.startRecording() }
                } label: {
                    Label("Start recording", systemImage: "record.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    act { try await remote.stopRecording() }
                } label: {
                    Label("Stop", systemImage: "stop.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            HStack {
                Button(role: .destructive) {
                    confirmSleep = true
                } label: {
                    Label("Sleep", systemImage: "moon.zzz")
                }
                .buttonStyle(.bordered)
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

/// Bluetooth camera selection and the steps of the experimental Wi-Fi transfer.
struct DJIWirelessCard: View {
    @Bindable var ble: DJIBLE
    @Binding var isExpanded: Bool
    @AppStorage(DJIIdentityStore.useSharedIdentifierKey) private var useSharedIdentifier = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(DJIWirelessCard.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1).")
                            .font(.subheadline.monospacedDigit().bold())
                            .frame(width: 22, alignment: .trailing)
                        Text(step)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text(DJIWirelessCard.note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider()

                if let name = ble.rememberedName {
                    HStack {
                        Label(name, systemImage: DJIIdentityStore.isMediaPaired() ? "checkmark.seal" : "camera")
                        Spacer()
                        Button("Forget", role: .destructive) { ble.forget() }
                            .font(.caption)
                    }
                } else {
                    Text("No camera selected yet. Connect picks the first DJI camera it finds, or use Find camera.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    if ble.stage == .scanning {
                        Button("Stop searching") { ble.stopScan() }
                            .buttonStyle(.bordered)
                        ProgressView()
                    } else {
                        Button("Find camera") { ble.startScan() }
                            .buttonStyle(.bordered)
                    }
                }

                ForEach(ble.discovered) { device in
                    Button {
                        ble.choose(device)
                    } label: {
                        HStack {
                            Image(systemName: "camera.fill")
                            VStack(alignment: .leading) {
                                Text(device.name)
                                if let model = device.modelName {
                                    Text(model).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if device.id == ble.rememberedID {
                                Image(systemName: "checkmark")
                            }
                            Text("\(device.rssi) dBm")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }

                Toggle(isOn: $useSharedIdentifier) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pair with the shared identifier")
                            .font(.footnote)
                        Text("Fallback if pairing with this iPhone's own identifier fails: sends the identifier other third-party apps use.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.top, 8)
        } label: {
            Label("Wi-Fi transfer (experimental)", systemImage: "wifi")
                .font(.headline)
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    static let steps: [String] = [
        "On the camera, swipe down > Settings > Wireless Connection and make sure it is on. Close DJI Mimo on other phones so it does not hold the camera.",
        "Tap Connect below. The first time, the camera asks you to confirm this iPhone on its screen: confirm it.",
        "The app reads the camera's Wi-Fi name and password over Bluetooth and asks iOS to join that network (tap Join). It then lists the camera's files over Wi-Fi; this takes a few seconds per 45 files.",
        "Pick files and tap Download, or use an auto-transfer mode. Disconnect takes the camera out of playback mode; its Wi-Fi switches itself off when idle."
    ]

    static let note = "This uses DJI Mimo's media protocol as documented by the open-source projects osmo-sync and Osmosis. It is experimental: untested with this app on a real Action 6, and a DJI firmware update can break it. If something fails, open the debug log at the bottom and tap Share log. Videos are added to Photos only if \"Add videos to Photos\" is on under Import from card or USB."
}
