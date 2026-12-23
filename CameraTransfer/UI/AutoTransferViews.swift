import SwiftUI
import UIKit

extension AutoTransferMode {
    /// Menu title in plain words.
    var menuTitle: String {
        switch self {
        case .manual: return "Off"
        case .standard: return "On, Above 75% Battery"
        case .batterySaver: return "On, Above 90% Battery"
        case .gonnaChargeSoon: return "On, Above 25% Battery"
        }
    }

    /// One plain sentence about what the mode does.
    var plainSummary: String {
        switch self {
        case .manual: return "New photos stay on the camera until you import them."
        case .standard: return "Adds new JPEGs to Photos while the phone and camera are above 75%."
        case .batterySaver: return "Adds new JPEGs only while the phone and camera are above 90%."
        case .gonnaChargeSoon: return "Adds new JPEGs while the phone and camera are above 25%."
        }
    }
}

/// Mode menu plus what the battery policy decides right now. Shown on camera pages and in Settings.
struct AutoTransferModePicker: View {
    @AppStorage(AutoTransferSettings.modeKey) private var mode: AutoTransferMode = .manual
    @AppStorage(AutoTransferSettings.allowUnknownCameraBatteryKey) private var allowUnknown = true
    let cameraBattery: CameraBatteryReading
    var showsDecision = true

    private var battery: PhoneBatteryMonitor { PhoneBatteryMonitor.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.m) {
                Label {
                    Text("Auto-Transfer").font(.dsCardTitle)
                } icon: {
                    Image(systemName: mode == .manual ? "bolt.slash" : "bolt.fill")
                        .foregroundStyle(mode == .manual ? Color.secondary : Color.accentColor)
                }
                Spacer(minLength: Spacing.s)
                Picker("Auto-Transfer", selection: $mode) {
                    ForEach(AutoTransferMode.allCases) { option in
                        Text(option.menuTitle).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            Footnote(mode.plainSummary)
            if showsDecision && mode != .manual {
                let decision = TransferPolicy.evaluate(mode: mode,
                                                       phonePercent: battery.percent,
                                                       phoneCharging: battery.isCharging,
                                                       camera: cameraBattery,
                                                       allowWhenCameraBatteryUnknown: allowUnknown)
                StatusPill(text: decision.allowed ? "Battery OK" : "Paused for battery",
                           tone: decision.allowed ? .success : .warning,
                           symbol: decision.allowed ? "checkmark.circle.fill" : "pause.circle.fill")
                Footnote(decision.reason)
            }
        }
    }
}

/// Auto-transfer card on the camera pages.
struct AutoTransferCard: View {
    let model: CameraBrowserViewModel
    @AppStorage(AutoTransferSettings.modeKey) private var mode: AutoTransferMode = .manual

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            TimelineView(.periodic(from: .now, by: 15)) { _ in
                // Re-evaluated as readings age, so a stale camera battery never counts as current.
                AutoTransferModePicker(cameraBattery: model.cameraBatteryReading)
            }
            if mode != .manual {
                Divider()
                HStack(alignment: .firstTextBaseline) {
                    Text(model.autoTransfer.statusText)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Spacing.s)
                    Text("\(model.autoTransfer.transferredCount) sent")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let error = model.autoTransfer.lastError {
                    Banner(kind: .error, message: error)
                }
                if model.autoTransfer.isRunning {
                    Button("Stop auto-transfer") { model.autoTransfer.stop() }
                        .buttonStyle(.dsSecondary)
                } else {
                    Button("Start auto-transfer") { model.startAutoTransfer() }
                        .buttonStyle(.dsPrimary)
                        .disabled(model.isDownloading || model.connection == .connecting)
                }
                Footnote("Only full-size JPEGs of new shots are sent, straight to Photos. Keep the app open: Auto-Transfer pauses while the app is in the background.")
            }
        }
        .dsCard()
    }
}

/// Shown when the camera's Wi-Fi is on but iOS could not join it automatically.
struct ManualJoinCard: View {
    let ssid: String
    let passphrase: String?
    let reason: String
    /// "Try Again": runs the whole connection again (nil hides it).
    var onRetry: (() -> Void)? = nil
    let onContinue: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            CardHeader(title: "Join the camera's Wi-Fi", symbol: "wifi.exclamationmark", tint: .dsWarning)
            Footnote(reason)
            VStack(spacing: 0) {
                CopyableValueRow(title: "Network", value: ssid)
                if let passphrase {
                    Divider()
                    CopyableValueRow(title: "Password", value: passphrase)
                }
            }
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.xs)
            .background(Color.dsInset, in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
            StepList(steps: [
                "Open Settings › Wi-Fi and join \u{201C}\(ssid)\u{201D}\(passphrase == nil ? "" : " with the password above").",
                "Come back here and tap Continue."
            ])
            Button("I've joined – Continue", action: onContinue)
                .buttonStyle(.dsPrimary)
            if let onRetry {
                Button("Try Again", action: onRetry)
                    .buttonStyle(.dsSecondary)
            }
        }
        .dsCard()
    }
}

/// Bluetooth pairing and camera selection for the Ricoh GR IV.
struct RicohPairingView: View {
    @Bindable var ble: RicohBLE
    @Binding var isExpanded: Bool

    var body: some View {
        DisclosureCard(title: ble.isPaired ? "Bluetooth" : "Pair with Bluetooth",
                       symbol: "dot.radiowaves.left.and.right",
                       isExpanded: $isExpanded) {
            if let name = ble.rememberedName {
                HStack(spacing: Spacing.m) {
                    Image(systemName: ble.isPaired ? "checkmark.seal.fill" : "camera")
                        .foregroundStyle(ble.isPaired ? Color.dsSuccess : Color.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(.body.monospaced())
                        Text(ble.isPaired ? "Paired" : "Chosen, not paired yet")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Forget", role: .destructive) { ble.forget() }
                        .buttonStyle(.ds(.destructive, fullWidth: false, compact: true))
                }
            } else {
                Footnote("No camera chosen yet. Pair finds it by itself, or use Find camera.")
            }

            if !ble.isPaired {
                StepList(steps: RicohPairingView.steps)
                Footnote(RicohPairingView.note)
            }

            if ble.pairingRemoved {
                Banner(kind: .warning, message: RicohBLEError.pairingRemoved.errorDescription ?? "",
                       actionTitle: "Clear pairing", action: { ble.clearPairing() })
            }

            pairButton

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
                    .disabled(ble.isPairing)
            }

            ForEach(ble.discovered) { device in
                Button {
                    ble.choose(device)
                } label: {
                    HStack {
                        Image(systemName: device.looksLikeCamera ? "camera.fill" : "dot.radiowaves.left.and.right")
                            .foregroundStyle(Color.accentColor)
                        Text(device.name).foregroundStyle(.primary)
                        Spacer()
                        if device.id == ble.rememberedID {
                            Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                        }
                    }
                    .frame(minHeight: HitTarget.minimum)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(ble.isPairing)
            }
        }
    }

    @ViewBuilder
    private var pairButton: some View {
        if ble.isPairing {
            ProgressRow(title: ble.stage.label, onCancel: { ble.cancelPairing() })
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let wait = Int((ble.nextPairAllowedAt?.timeIntervalSince(context.date) ?? 0).rounded(.up))
                Button {
                    ble.pair()
                } label: {
                    Label(wait > 0 ? "Pair camera (wait \(wait) s)" : (ble.isPaired ? "Pair again" : "Pair camera"),
                          systemImage: "link")
                }
                .buttonStyle(ble.isPaired ? DSButtonStyle(kind: .secondary) : DSButtonStyle(kind: .primary))
                .disabled(wait > 0)
            }
        }
    }

    static let steps: [String] = [
        "On the GR IV: MENU › Wireless Communication › Action Mode › On.",
        "Paired this device before? Delete it under the camera's Paired Devices, and forget GR_xxxxxx in iOS Settings › Bluetooth.",
        "On the camera: Wireless Communication › Pairing › Execute Pairing. Press OK past the \u{201C}Install and start GR WORLD\u{201D} QR screens (that code is only a download link) until the camera says \u{201C}Start pairing. Connect to the camera from GR WORLD.\u{201D}",
        "Tap Pair camera here.",
        "iOS shows a pairing request with a 6-digit code. Check it matches the camera, tap Pair, then press OK on the camera."
    ]

    static let note = "The camera accepts pairing only while it shows \u{201C}Start pairing…\u{201D}, and repeated tries can lock it for a while, so the app waits 15 seconds between tries. After pairing, Connect wakes the camera's Wi-Fi over Bluetooth and joins it (iOS asks you to confirm). This pairing flow has not yet been confirmed on a real camera; if it fails, share the log from Troubleshooting."
}

/// Collapsible debug log with Copy and Share (full log with app/iOS/device header).
struct DebugLogView: View {
    let lines: [String]
    var title: String = "Debug log"
    var onClear: (() -> Void)?
    /// Open from the start (on a dedicated log page).
    var startsExpanded = false

    @State private var isExpanded = false
    @State private var appeared = false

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
            Label("\(title) (\(lines.count) lines)", systemImage: "doc.text.magnifyingglass")
                .font(.subheadline.weight(.medium))
        }
        .onAppear {
            guard !appeared else { return }
            appeared = true
            if startsExpanded { isExpanded = true }
        }
    }
}
