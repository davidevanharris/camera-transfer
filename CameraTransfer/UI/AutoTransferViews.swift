import SwiftUI
import UIKit

extension AutoTransferMode {
    /// Menu title in plain words (Settings undo message).
    var menuTitle: String {
        switch self {
        case .manual: return "Off"
        case .standard: return "On, Above 75% Battery"
        case .batterySaver: return "On, Above 90% Battery"
        case .gonnaChargeSoon: return "On, Above 25% Battery"
        }
    }
}

/// Off / On, with the battery threshold as its own row while On, plus what the battery rule decides
/// right now. Shown on camera pages and in Settings. The stored mode is unchanged (Off, or On with a
/// threshold); `AutoTransferChoice` maps between the two.
struct AutoTransferModePicker: View {
    @AppStorage(AutoTransferSettings.modeKey) private var mode: AutoTransferMode = .manual
    @AppStorage(AutoTransferChoice.lastOnModeKey) private var lastOn: AutoTransferMode = .standard
    @AppStorage(AutoTransferSettings.allowUnknownCameraBatteryKey) private var allowUnknown = true
    let cameraBattery: CameraBatteryReading
    var showsDecision = true

    private var battery: PhoneBatteryMonitor { PhoneBatteryMonitor.shared }

    private var isOn: Binding<Bool> {
        Binding(get: { mode != .manual },
                set: { on in
                    if on {
                        mode = AutoTransferChoice.onMode(lastOn: lastOn)
                    } else {
                        if mode != .manual { lastOn = mode }
                        mode = .manual
                    }
                })
    }

    private var threshold: Binding<Int> {
        Binding(get: { mode.threshold ?? 75 },
                set: { value in
                    let chosen = AutoTransferChoice.mode(forThreshold: value)
                    lastOn = chosen
                    mode = chosen
                })
    }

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
                Picker("Auto-Transfer", selection: isOn) {
                    Text("Off").tag(false)
                    Text("On").tag(true)
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            Footnote(AutoTransferWording.summary(mode: mode, destination: AutoTransferDestination.peek()))
            if let value = mode.threshold {
                HStack(spacing: Spacing.m) {
                    Text("Only when battery is above")
                        .font(.subheadline)
                    Spacer(minLength: Spacing.s)
                    Picker("Only when battery is above", selection: threshold) {
                        ForEach(AutoTransferChoice.thresholds, id: \.self) { option in
                            Text(AutoTransferChoice.thresholdLabel(option)).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }
                Footnote(AutoTransferChoice.thresholdNote(value))
            }
            if showsDecision && mode != .manual {
                let decision = TransferPolicy.evaluate(mode: mode,
                                                       phonePercent: battery.percent,
                                                       phoneCharging: battery.isCharging,
                                                       camera: cameraBattery,
                                                       allowWhenCameraBatteryUnknown: allowUnknown)
                if !decision.allowed {
                    StatusPill(text: "Paused for battery", tone: .warning, symbol: "pause.circle.fill")
                    Footnote(decision.reason)
                }
            }
        }
    }
}

/// Auto-Transfer card on the camera pages: the Off / On choice, then one sentence for where it stands.
struct AutoTransferCard: View {
    let model: CameraBrowserViewModel
    @AppStorage(AutoTransferSettings.modeKey) private var mode: AutoTransferMode = .manual
    @AppStorage(CameraWiFiJoinGate.askBeforeJoiningKey) private var askBeforeJoining = true

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            TimelineView(.periodic(from: .now, by: 15)) { _ in
                // Re-evaluated as readings age, so a stale camera battery never counts as current.
                AutoTransferModePicker(cameraBattery: model.cameraBatteryReading)
            }
            if mode != .manual {
                let state = model.autoTransferState
                Divider()
                Text(AutoTransferWording.sentence(state))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                if case .couldnt(let failure) = state, !failure.detail.isEmpty {
                    Footnote(failure.detail)
                }
                if let error = model.autoTransfer.lastError {
                    Banner(kind: .error, message: error)
                }
                if model.autoTransfer.isRunning {
                    Button("Stop Auto-Transfer") { model.autoTransfer.stop() }
                        .buttonStyle(.dsSecondary)
                } else {
                    Button(model.joinFailedUntilAsked ? CameraWiFiJoinGate.tryAgain : "Start Auto-Transfer") { model.startAutoTransfer() }
                        .buttonStyle(.dsPrimary)
                        .disabled(model.isDownloading || model.connection == .connecting)
                    if model.isDownloading || model.connection == .connecting {
                        Footnote(model.isDownloading ? "Available when your import ends." : "Available once connecting ends.")
                    }
                }
                Footnote("Keep the app open: Auto-Transfer pauses while the app is in the background.")
                if model.camera == .ricoh || model.camera == .djiAction6 {
                    Toggle("Ask before joining the camera\u{2019}s Wi-Fi", isOn: $askBeforeJoining)
                        .font(.subheadline)
                    Footnote(askBeforeJoining
                             ? "Joining takes this \(DeviceWords.word) off its usual Wi-Fi, so Auto-Transfer asks first."
                             : "Auto-Transfer joins by itself, but still asks first during a call or while another app plays or records sound.")
                }
            }
        }
        .dsCard()
    }
}

/// The question before this device leaves its usual Wi-Fi for the camera's (`CameraWiFiJoinGate`). Not
/// a sheet or alert: a card the person answers when they like. Shown on the camera page and Import home.
struct CameraWiFiJoinPromptCard: View {
    let model: CameraBrowserViewModel
    /// The failed-join line too (Import home); the camera page has it in its Auto-Transfer card.
    var showsFailure = true

    var body: some View {
        if let prompt = model.joinPrompt {
            VStack(alignment: .leading, spacing: Spacing.m) {
                Label {
                    Text(prompt.message)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: prompt.primaryJoins ? "wifi" : "phone.fill")
                        .foregroundStyle(prompt.primaryJoins ? Color.accentColor : Color.dsWarning)
                }
                HStack(spacing: Spacing.m) {
                    Button(prompt.primary) { model.answerJoinPrompt(join: prompt.primaryJoins) }
                        .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
                    Button(prompt.secondary) { model.answerJoinPrompt(join: !prompt.primaryJoins) }
                        .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                }
            }
            .dsCard()
        } else if showsFailure && model.showsJoinFailure {
            // After a failed join nothing is tried again by itself: one quiet line and one button.
            HStack(spacing: Spacing.m) {
                Label(CameraWiFiJoinGate.failedMessage, systemImage: "wifi.exclamationmark")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: Spacing.s)
                Button(CameraWiFiJoinGate.tryAgain) { model.startAutoTransfer() }
                    .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
            }
            .dsCard()
        }
    }
}

/// The line on the camera page while Auto-Transfer has the camera, with its Stop button. While it is
/// making way for the person's Connect or Import, it says so instead.
struct AutoTransferBanner: View {
    let model: CameraBrowserViewModel

    var body: some View {
        if model.autoTransfer.isRunning {
            let banner = AutoTransferWording.banner(yielding: model.autoTransfer.yielding, userConnected: model.isConnected)
            if let title = banner.actionTitle {
                Banner(kind: .info, message: banner.message, actionTitle: title, action: { model.autoTransfer.stop() })
            } else {
                Banner(kind: .info, message: banner.message)
            }
        }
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
                    CopyableValueRow(title: "Password", value: passphrase, isSecret: true)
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
