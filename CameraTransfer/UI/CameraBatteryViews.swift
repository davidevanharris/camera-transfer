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
                    Text(BatteryAge.text(since: reading.date, now: now))
                        .font(.caption2)
                }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .opacity(0.7)
            } else {
                Label(reading.valueText, systemImage: reading.symbolName)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(reading.isLow ? Color.red : Color.primary)
            }
        } else {
            Text("—")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

/// Pinned status bar at the top of each camera screen: connection, battery (with its source and
/// age). Tapping the battery opens the details.
struct CameraStatusHeader: View {
    let app: AppModel
    let camera: CameraModel
    @State private var showDetails = false
    private var store: CameraBatteryStore { CameraBatteryStore.shared }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let status = store.status(for: camera, now: context.date)
            let connection = CameraConnectionText.text(app: app, camera: camera, battery: status, now: context.date)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    connectionLabel(connection)
                    Spacer(minLength: 8)
                    batteryButton(status, now: context.date)
                }
                VStack(alignment: .leading, spacing: 6) {
                    connectionLabel(connection)
                    batteryButton(status, now: context.date)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
        }
    }

    private func connectionLabel(_ connection: (text: String, isConnected: Bool)) -> some View {
        Label {
            Text(connection.text)
        } icon: {
            Image(systemName: connection.isConnected ? "dot.radiowaves.left.and.right" : "wifi.slash")
                .foregroundStyle(connection.isConnected ? Color.green : Color.secondary)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private func batteryButton(_ status: CameraBatteryStatus, now: Date) -> some View {
        Button {
            showDetails = true
        } label: {
            batteryLabel(status, now: now)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(CameraBatteryText.accessibility(status, now: now))
        .accessibilityHint("Shows where the battery value comes from")
        .popover(isPresented: $showDetails) {
            CameraBatteryDetails(camera: camera)
                .presentationCompactAdaptation(.popover)
        }
    }

    @ViewBuilder
    private func batteryLabel(_ status: CameraBatteryStatus, now: Date) -> some View {
        if let reading = status.reading {
            VStack(alignment: .trailing, spacing: 1) {
                Label(reading.valueText, systemImage: reading.symbolName)
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(status.isStale ? Color.secondary : (reading.isLow ? Color.red : Color.primary))
                Text(status.isStale
                     ? "last read \(BatteryAge.text(since: reading.date, now: now))"
                     : "\(reading.source.shortLabel), \(BatteryAge.text(since: reading.date, now: now))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .opacity(status.isStale ? 0.7 : 1)
        } else {
            VStack(alignment: .trailing, spacing: 1) {
                Label("—", systemImage: "info.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(status.placeholderText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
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
                    .font(.body.monospacedDigit().weight(.semibold))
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
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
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
            case .connected: return ("Connected over Wi-Fi", true)
            case .connecting: return ("Connecting...", false)
            case .needsManualJoin: return ("Join the camera's Wi-Fi", false)
            case .failed, .idle: break
            }
            if model.autoTransfer.isRunning { return ("Auto-transfer session", true) }
            if camera == .ricoh && RicohBLE.shared.isConnected && RicohBLE.shared.isPaired {
                return ("Connected over Bluetooth", true)
            }
            if camera == .djiAction6 && DJIBLE.shared.isConnected {
                return (DJIRemoteController.shared.phase == .connected ? "Remote connected over Bluetooth" : "Connected over Bluetooth", true)
            }
        } else if camera.route == .ftpPush {
            let ftp = app.ftpController
            if ftp.isRunning {
                return ftp.connectedClients > 0 ? ("Camera connected over FTP", true) : ("FTP server on, waiting for the camera", false)
            }
            return ("FTP server off", false)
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
    func cameraStatusHeader(app: AppModel, camera: CameraModel) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            CameraStatusHeader(app: app, camera: camera)
        }
    }
}
