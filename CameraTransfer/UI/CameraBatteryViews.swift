import SwiftUI

/// Compact battery indicator for a Cameras list row: icon + value when current, the dimmed
/// last-known value with its age when not, or "—".
struct CameraBatteryBadge: View {
    let camera: CameraModel
    private var store: CameraBatteryStore { CameraBatteryStore.shared }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let status = store.status(for: camera, now: context.date)
            content(status, now: context.date)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(CameraBatteryText.accessibility(status, now: context.date))
        }
    }

    @ViewBuilder
    private func content(_ status: CameraBatteryStatus, now: Date) -> some View {
        if let reading = status.reading {
            if status.isStale {
                VStack(alignment: .trailing, spacing: 0) {
                    Label(reading.valueText, systemImage: reading.symbolName)
                        .lineLimit(1)
                        .fixedSize()
                    Text(BatteryAge.text(since: reading.date, now: now))
                        .font(.caption2)
                }
                .font(.footnote.monospaced())
                .foregroundStyle(.secondary)
                .opacity(0.7)
            } else {
                Label(reading.valueText, systemImage: reading.symbolName)
                    .lineLimit(1)
                    .fixedSize()
                    .font(.footnote.monospaced())
                    .foregroundStyle(reading.isLow ? Color.red : Color.primary)
            }
        } else {
            Text("—")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

/// Pinned status strip at the top of each camera page: connection on the left, battery (with its
/// source and age) on the right. Quiet by design; tapping the battery shows where the value came from.
struct CameraStatusHeader: View {
    let app: AppModel
    let camera: CameraModel
    /// Opens the camera's connection and auto-transfer sheet (Wi-Fi cameras).
    var onDetails: (() -> Void)? = nil
    @State private var showDetails = false
    @AppStorage(AutoTransferSettings.modeKey) private var autoMode: AutoTransferMode = .manual
    @Environment(\.dynamicTypeSize) private var typeSize
    private var store: CameraBatteryStore { CameraBatteryStore.shared }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let status = store.status(for: camera, now: context.date)
            let connection = CameraConnectionText.text(app: app, camera: camera, battery: status, now: context.date)
            // One row when the whole status line fits beside the battery; otherwise stacked, so the
            // status ("Connected · Auto-Transfer paused") wraps over the full width and is never cut off.
            if typeSize.isAccessibilitySize {
                stacked(connection, now: context.date, status: status)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.m) {
                        connectionLabel(connection, oneLine: true)
                        Spacer(minLength: Spacing.s)
                        batteryButton(now: context.date, status: status)
                    }
                    .modifier(HeaderStrip())
                    stacked(connection, now: context.date, status: status)
                }
            }
        }
    }

    private func stacked(_ connection: (text: String, isConnected: Bool), now: Date, status: CameraBatteryStatus) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            connectionLabel(connection, oneLine: false)
            batteryButton(now: now, status: status)
        }
        .modifier(HeaderStrip())
    }

    private struct HeaderStrip: ViewModifier {
        /// Compact on iPhone in landscape: a thinner strip, so the photos keep the short screen.
        @Environment(\.verticalSizeClass) private var verticalSizeClass

        func body(content: Content) -> some View {
            content
                .padding(.horizontal, Spacing.screen)
                .padding(.vertical, verticalSizeClass == .compact ? 0 : Spacing.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
        }
    }

    /// "Connected", or "Connected · Auto-Transfer paused" when the battery holds it back; with a details
    /// button for Wi-Fi cameras. A running Auto-Transfer shows as the connection itself.
    @ViewBuilder
    private func connectionLabel(_ connection: (text: String, isConnected: Bool), oneLine: Bool) -> some View {
        let suffix = app.browsers[camera].flatMap { AutoTransferWording.headerSuffix($0.autoTransfer.state(userHasCamera: $0.userHasCamera, mode: autoMode)) }
        let text = connection.text + (suffix.map { " \u{00B7} \($0)" } ?? "")
        let label = Label(text, systemImage: connection.isConnected ? "dot.radiowaves.left.and.right" : "wifi.slash")
            .font(.subheadline)
            .foregroundStyle(connection.isConnected ? Color.primary : Color.secondary)
            .lineLimit(oneLine ? 1 : nil)
            .fixedSize(horizontal: oneLine, vertical: !oneLine)
        if let onDetails {
            Button(action: onDetails) {
                HStack(spacing: Spacing.xs) {
                    label
                    Image(systemName: "info.circle")
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: HitTarget.minimum)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the connection and auto-transfer.")
        } else {
            label
        }
    }

    private func batteryButton(now: Date, status: CameraBatteryStatus) -> some View {
        Button {
            showDetails = true
        } label: {
            BatteryReadout(camera: camera, style: .prominent)
                .frame(minHeight: HitTarget.minimum)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(CameraBatteryText.accessibility(status, now: now))
        .accessibilityHint("Shows where the battery value comes from")
        .popover(isPresented: $showDetails) {
            CameraBatteryDetails(camera: camera)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// Details popover: every source with its raw value and time.
struct CameraBatteryDetails: View {
    let camera: CameraModel
    private var store: CameraBatteryStore { CameraBatteryStore.shared }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let status = store.status(for: camera, now: context.date)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("\(camera.displayName) battery")
                        .font(.headline)
                    if status.allReadings.isEmpty {
                        Text(status.placeholderText)
                            .font(.subheadline)
                    }
                    ForEach(status.allReadings, id: \.source) { reading in
                        readingBlock(reading, shown: reading == status.reading,
                                     stale: reading == status.reading ? status.isStale : true,
                                     now: context.date)
                    }
                    if let pair = status.disagreement {
                        Text("The sources disagree (\(pair.0.valueText) vs \(pair.1.valueText)). Showing \(pair.0.source.detailLabel), the more reliable source.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    if case .readable(let text) = status.availability {
                        Text(text)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if camera == .djiAction6 {
                        Text("Sent by the camera itself: the 0x0D/0x02 battery push over Bluetooth or the Wi-Fi datalink, or the R SDK status push when it includes the battery. The Osmo Action 6 may not send it on every link; until a value arrives it shows —. Charging is not reported.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("A value older than \(Int(store.staleAfter / 60)) min, or read before the camera disconnected, is shown dimmed as a last-known value and is not used by auto-transfer.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding()
            }
            .frame(minWidth: 280, idealWidth: 340, maxWidth: 420, maxHeight: 520)
        }
    }

    private func readingBlock(_ reading: BatteryReading, shown: Bool, stale: Bool, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Label(reading.valueText, systemImage: reading.symbolName)
                    .font(.body.monospaced().weight(.semibold))
                Spacer()
                if shown {
                    Text(stale ? "last known" : "shown")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            row("Source", reading.source.detailLabel + (reading.detail.map { ", \($0)" } ?? ""))
            row("Raw value", reading.raw)
            row("Read", reading.date.formatted(date: .omitted, time: .standard) + " (\(BatteryAge.text(since: reading.date, now: now)))")
            if let external = reading.externalPower {
                row("Power", external ? "External power (AC adapter)" : "Battery")
            }
        }
        .padding(Spacing.m)
        .background(Color.dsInset, in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func row(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.footnote.monospaced()).textSelection(.enabled)
        }
    }
}

/// Texts shared by the battery views.
enum CameraBatteryText {
    static func accessibility(_ status: CameraBatteryStatus, now: Date) -> String {
        guard let reading = status.reading else {
            return "Camera battery unknown. \(status.placeholderText)"
        }
        var text = "Camera battery \(reading.valueText)"
        if reading.externalPower == true { text += ", on external power" }
        if status.isStale {
            text += ", last read \(BatteryAge.text(since: reading.date, now: now)), not current"
        } else {
            text += ", \(reading.source.shortLabel)"
        }
        return text
    }
}

/// The connection line of the status header.
enum CameraConnectionText {
    @MainActor
    static func text(app: AppModel, camera: CameraModel, battery: CameraBatteryStatus, now: Date) -> (text: String, isConnected: Bool) {
        if let model = app.browsers[camera] {
            switch model.connection {
            case .connected: return ("Connected", true)
            case .connecting: return ("Connecting…", false)
            case .needsManualJoin: return ("Join the camera's Wi-Fi", false)
            case .failed, .idle: break
            }
            if model.autoTransfer.isRunning { return ("Auto-Transfer running", true) }
            if camera == .ricoh && RicohBLE.shared.isConnected && RicohBLE.shared.isPaired {
                return ("Connected over Bluetooth", true)
            }
            if camera == .djiAction6 && DJIBLE.shared.isConnected {
                return (DJIRemoteController.shared.phase == .connected ? "Remote connected over Bluetooth" : "Connected over Bluetooth", true)
            }
        } else if camera.route == .ftpPush {
            let ftp = app.ftpController
            if ftp.isRunning {
                return ftp.connectedClients > 0 ? ("Camera connected", true) : ("Waiting for the camera", false)
            }
            return ("Receiver off", false)
        }
        switch battery.connection {
        case .connected: return ("Connected", true)
        case .lastSeen(let date): return ("Not connected, last seen \(BatteryAge.text(since: date, now: now))", false)
        case .never: return ("Not connected", false)
        }
    }
}

extension View {
    /// Pins the camera status header (connection + battery) above a camera screen's content.
    func cameraStatusHeader(app: AppModel, camera: CameraModel, onDetails: (() -> Void)? = nil) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            CameraStatusHeader(app: app, camera: camera, onDetails: onDetails)
        }
    }
}
