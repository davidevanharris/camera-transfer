import SwiftUI
import UIKit

/// Mode picker plus the current policy decision. Shown on every camera tab and in Settings.
struct AutoTransferModePicker: View {
    @AppStorage(AutoTransferSettings.modeKey) private var mode: AutoTransferMode = .manual
    @AppStorage(AutoTransferSettings.allowUnknownCameraBatteryKey) private var allowUnknown = true
    let cameraBattery: CameraBatteryReading
    var showsDecision = true

    private var battery: PhoneBatteryMonitor { PhoneBatteryMonitor.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Auto-transfer", systemImage: mode == .manual ? "bolt.slash" : "bolt.fill")
                    .font(.headline)
                Spacer()
                Picker("Auto-transfer mode", selection: $mode) {
                    ForEach(AutoTransferMode.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.menu)
            }
            Text(mode.summary)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if showsDecision && mode != .manual {
                let decision = TransferPolicy.evaluate(mode: mode,
                                                       phonePercent: battery.percent,
                                                       phoneCharging: battery.isCharging,
                                                       camera: cameraBattery,
                                                       allowWhenCameraBatteryUnknown: allowUnknown)
                Label(decision.reason, systemImage: decision.allowed ? "checkmark.circle" : "pause.circle")
                    .font(.footnote)
                    .foregroundStyle(decision.allowed ? Color.green : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Auto-transfer card for the Ricoh and OM-3 tabs.
struct AutoTransferCard: View {
    let model: CameraBrowserViewModel
    @AppStorage(AutoTransferSettings.modeKey) private var mode: AutoTransferMode = .manual

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TimelineView(.periodic(from: .now, by: 15)) { _ in
                // Re-evaluated as readings age, so a stale camera battery never counts as current.
                AutoTransferModePicker(cameraBattery: model.cameraBatteryReading)
            }
            if mode != .manual {
                Text(model.autoTransfer.statusText)
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                if let error = model.autoTransfer.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    if model.autoTransfer.isRunning {
                        Button("Stop auto-transfer") { model.autoTransfer.stop() }
                            .buttonStyle(.bordered)
                    } else {
                        Button("Start auto-transfer") { model.startAutoTransfer() }
                            .buttonStyle(.borderedProminent)
                            .disabled(model.isDownloading || model.connection == .connecting)
                    }
                    Spacer()
                    Text("\(model.autoTransfer.transferredCount) sent")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text("Only full-size JPEGs of shots taken after auto mode was switched on are sent, and they go straight to Photos (add-only). Keep the app open: iOS drops the camera Wi-Fi about a minute after the app leaves the foreground.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Shown when the Ricoh's Wi-Fi is up but iOS could not join it automatically.
struct ManualJoinCard: View {
    let ssid: String
    let passphrase: String?
    let reason: String
    let onContinue: () -> Void

    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Join the camera's Wi-Fi manually", systemImage: "wifi.exclamationmark")
                .font(.headline)
            Text(reason)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LabeledContent("Network") {
                Text(ssid).font(.body.monospaced()).textSelection(.enabled)
            }
            if let passphrase {
                LabeledContent("Password") {
                    Text(passphrase).font(.body.monospaced()).textSelection(.enabled)
                }
                Button(copied ? "Password copied" : "Copy password") {
                    UIPasteboard.general.string = passphrase
                    copied = true
                }
                .buttonStyle(.bordered)
            }
            Text("1. Open Settings > Wi-Fi and join \"\(ssid)\".\n2. Come back here and tap Continue.")
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
            Button("I've joined - Continue", action: onContinue)
                .buttonStyle(.borderedProminent)
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Bluetooth pairing and camera selection for the Ricoh GR IV.
struct RicohPairingView: View {
    @Bindable var ble: RicohBLE
    @Binding var isExpanded: Bool

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                Text(ble.isPaired ? "Paired" : "First-time pairing")
                    .font(.subheadline.bold())
                if !ble.isPaired {
                    ForEach(Array(RicohPairingView.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1).")
                                .font(.subheadline.monospacedDigit().bold())
                                .frame(width: 22, alignment: .trailing)
                            Text(step)
                                .font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text(RicohPairingView.note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()

                if let name = ble.rememberedName {
                    HStack {
                        Label(name, systemImage: ble.isPaired ? "checkmark.seal" : "camera")
                        Spacer()
                        CameraBatteryBadge(camera: .ricoh)
                        Button("Forget", role: .destructive) { ble.forget() }
                            .font(.caption)
                    }
                } else {
                    Text("No camera selected yet. Pair finds it automatically, or use Find camera.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if ble.pairingRemoved {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(RicohBLEError.pairingRemoved.errorDescription ?? "")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                        Button("Clear pairing", role: .destructive) { ble.clearPairing() }
                            .font(.footnote)
                    }
                }

                pairButton

                HStack {
                    if ble.stage == .scanning {
                        Button("Stop searching") { ble.stopScan() }
                            .buttonStyle(.bordered)
                        ProgressView()
                    } else {
                        Button("Find camera") { ble.startScan() }
                            .buttonStyle(.bordered)
                            .disabled(ble.isPairing)
                    }
                }

                ForEach(ble.discovered) { device in
                    Button {
                        ble.choose(device)
                    } label: {
                        HStack {
                            Image(systemName: device.looksLikeCamera ? "camera.fill" : "dot.radiowaves.left.and.right")
                            Text(device.name)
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
                    .disabled(ble.isPairing)
                }
            }
            .padding(.top, 8)
        } label: {
            Label("Bluetooth pairing", systemImage: "dot.radiowaves.left.and.right")
                .font(.headline)
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var pairButton: some View {
        if ble.isPairing {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    ProgressView()
                    Text(ble.stage.label).font(.footnote)
                }
                Button("Cancel pairing", role: .cancel) { ble.cancelPairing() }
                    .font(.footnote)
            }
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let wait = Int((ble.nextPairAllowedAt?.timeIntervalSince(context.date) ?? 0).rounded(.up))
                Button {
                    ble.pair()
                } label: {
                    Label(wait > 0 ? "Pair camera (wait \(wait) s)" : (ble.isPaired ? "Pair again" : "Pair camera"),
                          systemImage: "link")
                }
                .buttonStyle(.borderedProminent)
                .disabled(wait > 0)
            }
        }
    }

    static let steps: [String] = [
        "On the GR IV: MENU > Wireless Communication > Action Mode > On.",
        "If this iPhone was paired before: delete it under the camera's Paired Devices, and forget GR_xxxxxx in iOS Settings > Bluetooth.",
        "On the camera: Wireless Communication > Pairing > Execute Pairing. Press OK past the \"Install and start GR WORLD\" QR screen(s) (that QR code is only a download link) until the camera shows \"Start pairing. Connect to the camera from GR WORLD.\"",
        "Now tap Pair camera here.",
        "iOS shows a Bluetooth Pairing Request with a 6-digit code. Check that it matches the camera, tap Pair, then press OK on the camera."
    ]

    static let note = "The camera accepts pairing only while it shows \"Start pairing...\". At any other time it refuses and disconnects, and repeated attempts can lock it out for a while, so the app makes one attempt per tap and enforces a 15-second pause between attempts. After pairing, Connect wakes the camera's Wi-Fi over Bluetooth and joins it (iOS asks you to confirm). This flow comes from public reverse engineering and has not yet been confirmed on this app's test camera; if it fails, share the debug log."
}

/// Collapsible debug log with Copy and Share (full log with app/iOS/device header).
struct DebugLogView: View {
    let lines: [String]
    var title: String = "Debug log"
    var onClear: (() -> Void)?

    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 2) {
                if lines.isEmpty {
                    Text("Empty.").font(.caption).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 16) {
                        ShareLink(item: DiagnosticsInfo.shareText(title: title, lines: lines)) {
                            Label("Share log", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            UIPasteboard.general.string = DiagnosticsInfo.shareText(title: title, lines: lines)
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                    }
                    .font(.caption)
                    .padding(.bottom, 4)
                    if lines.count > 200 {
                        Text("Showing the last 200 of \(lines.count) lines; Share and Copy include all of them.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(Array(lines.suffix(200).enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let onClear, !lines.isEmpty {
                    Button("Clear log", action: onClear)
                        .font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
        } label: {
            Label("\(title) (\(lines.count))", systemImage: "ladybug")
                .font(.subheadline)
        }
    }
}
