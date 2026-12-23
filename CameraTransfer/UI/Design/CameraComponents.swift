import SwiftUI

// Camera-specific shared components: how a camera is named and drawn, its one-line status, and the
// battery readout used on the Cameras list and at the top of each camera page.

extension CameraModel {
    /// Symbol of the camera's tile.
    var tileSymbol: String {
        switch self {
        case .olympus, .om5: return "camera.aperture"
        case .ricoh: return "camera.fill"
        case .djiAction6: return "video.fill"
        case .sony: return "antenna.radiowaves.left.and.right"
        }
    }

    /// How the camera reaches this device, in plain words (one short line).
    var routeLine: String {
        switch self {
        case .olympus: return "Camera Wi-Fi"
        case .om5: return "Camera Wi-Fi (Beta)"
        case .ricoh: return "Bluetooth, then camera Wi-Fi"
        case .djiAction6: return "Card, USB or Wi-Fi (Beta)"
        case .sony: return "Camera sends photos over FTP"
        }
    }
}

/// The status line of one camera: a pill (text, tone, symbol) and an optional detail line.
struct CameraStatusSummary: Equatable {
    var text: String
    var tone: StatusTone
    var symbol: String?
    var detail: String?

    @MainActor
    static func make(app: AppModel, camera: CameraModel) -> CameraStatusSummary {
        let mode = AutoTransferSettings.mode()
        if let model = app.browsers[camera] {
            var summary: CameraStatusSummary
            switch model.connection {
            case .connected:
                summary = CameraStatusSummary(text: "Connected", tone: .success, symbol: "wifi")
            case .connecting:
                summary = CameraStatusSummary(text: "Connecting…", tone: .active, symbol: "ellipsis.circle")
            case .needsManualJoin:
                summary = CameraStatusSummary(text: "Join its Wi-Fi", tone: .warning, symbol: "wifi.exclamationmark")
            case .failed:
                summary = CameraStatusSummary(text: "Couldn't connect", tone: .warning, symbol: "exclamationmark.triangle.fill")
            case .idle:
                summary = CameraStatusSummary(text: "Not connected", tone: .neutral, symbol: "wifi.slash")
                if camera == .ricoh && RicohBLE.shared.isConnected && RicohBLE.shared.isPaired {
                    summary = CameraStatusSummary(text: "Bluetooth ready", tone: .success, symbol: "dot.radiowaves.left.and.right")
                }
                if camera == .djiAction6 && app.djiRemote.phase == .connected {
                    summary = CameraStatusSummary(text: "Remote connected", tone: .success, symbol: "av.remote")
                }
            }
            let autoState = model.autoTransfer.state(userHasCamera: model.userHasCamera, mode: mode)
            if model.autoTransfer.isRunning {
                summary = CameraStatusSummary(text: AutoTransferWording.shortLabel(autoState) ?? "Auto-Transfer running",
                                              tone: .active, symbol: "bolt.fill")
            }
            var details: [String] = []
            if model.isDownloading {
                details.append("Downloading \(min(model.completedCount + 1, model.totalCount)) of \(model.totalCount)")
            } else if model.isConnected {
                let new = model.newPhotos.count
                details.append(new == 0 ? "Nothing new" : "\(new) new")
            }
            if !model.autoTransfer.isRunning, let label = AutoTransferWording.shortLabel(autoState) {
                details.append(label)
            }
            if model.autoTransfer.transferredCount > 0 {
                details.append("\(model.autoTransfer.transferredCount) added to Photos")
            }
            if model.autoTransfer.keptInAppCount > 0 {
                details.append("\(model.autoTransfer.keptInAppCount) copied to this app")
            }
            summary.detail = details.isEmpty ? nil : details.joined(separator: " · ")
            return summary
        }
        if camera.route == .ftpPush {
            let ftp = app.ftpController
            var summary: CameraStatusSummary
            if ftp.isRunning {
                summary = ftp.connectedClients > 0
                    ? CameraStatusSummary(text: "Camera connected", tone: .success, symbol: "checkmark.circle.fill")
                    : CameraStatusSummary(text: "Waiting for camera", tone: .active, symbol: "antenna.radiowaves.left.and.right")
            } else if ftp.pausedReason != nil {
                summary = CameraStatusSummary(text: "Paused", tone: .warning, symbol: "pause.circle.fill")
            } else {
                summary = CameraStatusSummary(text: "Receiver off", tone: .neutral, symbol: "antenna.radiowaves.left.and.right.slash")
            }
            var details: [String] = []
            if ftp.receivedCount > 0 { details.append("\(ftp.receivedCount) received") }
            if ftp.photosAdded > 0 { details.append("\(ftp.photosAdded) added to Photos") }
            summary.detail = details.isEmpty ? nil : details.joined(separator: " · ")
            return summary
        }
        var summary = CameraStatusSummary(text: "Use a card or USB", tone: .neutral, symbol: "sdcard")
        summary.detail = app.importer.statusLine
        return summary
    }
}

/// Battery level of a camera, kept up to date as readings age.
/// Compact: symbol + value (list rows). Prominent: larger value with its source and age (camera page).
struct BatteryReadout: View {
    enum Style { case compact, prominent }

    let camera: CameraModel
    var style: Style = .compact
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
        switch style {
        case .compact: compact(status, now: now)
        case .prominent: prominent(status, now: now)
        }
    }

    @ViewBuilder
    private func compact(_ status: CameraBatteryStatus, now: Date) -> some View {
        if let reading = status.reading {
            VStack(alignment: .trailing, spacing: 0) {
                HStack(spacing: Spacing.xs) {
                    Image(systemName: reading.symbolName)
                        .foregroundStyle(color(reading, stale: status.isStale))
                    Text(reading.valueText)
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(status.isStale ? Color.secondary : Color.primary)
                }
                .font(.subheadline.weight(.semibold).monospacedDigit())
                if status.isStale {
                    Text(BatteryAge.text(since: reading.date, now: now))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        } else if Self.reportsBattery(status) {
            // A camera that never reports its battery shows nothing here, not an empty battery.
            HStack(spacing: Spacing.xs) {
                Image(systemName: "battery.0percent")
                Text("—")
            }
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private func prominent(_ status: CameraBatteryStatus, now: Date) -> some View {
        if let reading = status.reading {
            VStack(alignment: .trailing, spacing: 1) {
                HStack(spacing: Spacing.xs) {
                    Image(systemName: reading.symbolName)
                        .foregroundStyle(color(reading, stale: status.isStale))
                    Text(reading.valueText)
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(status.isStale ? Color.secondary : Color.primary)
                }
                // The same size as the Cameras list row: the battery is a status, not a headline.
                .font(.subheadline.weight(.semibold).monospacedDigit())
                Text(status.isStale
                     ? "Last read \(BatteryAge.text(since: reading.date, now: now))"
                     : "\(reading.source.shortLabel.capitalizedFirst) · \(BatteryAge.text(since: reading.date, now: now))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if Self.reportsBattery(status) {
            VStack(alignment: .trailing, spacing: 1) {
                HStack(spacing: Spacing.xs) {
                    Image(systemName: "battery.0percent")
                    Text("—")
                }
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.tertiary)
                Text(shortPlaceholder(status))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// False for a camera that has no way to report its battery: then no placeholder either.
    private static func reportsBattery(_ status: CameraBatteryStatus) -> Bool {
        if case .unavailable = status.availability { return false }
        return true
    }

    private func shortPlaceholder(_ status: CameraBatteryStatus) -> String {
        switch status.availability {
        case .readable: return "Not read yet"
        case .unavailable: return "No battery info"
        case .pending: return "Not sent yet"
        }
    }

    private func color(_ reading: BatteryReading, stale: Bool) -> Color {
        if stale { return .secondary }
        if reading.isLow { return .dsDanger }
        if reading.externalPower == true { return .dsSuccess }
        return .primary
    }
}

extension String {
    /// The string with its first character upper-cased.
    var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}

/// One camera on the Cameras list: tile, name, how it connects, status and battery.
struct CameraCard: View {
    let camera: CameraModel
    let status: CameraStatusSummary
    var isSelected = false

    /// One glanceable row: a monochrome icon, the name with its battery, and one status line. Colour
    /// only for a warning; blue stays for actions and selection.
    var body: some View {
        HStack(alignment: .center, spacing: Spacing.m) {
            Image(systemName: camera.tileSymbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                // Name and battery side by side when the name fits on one line; otherwise the battery
                // goes under the name (never "Ri-coh" or "8/2/%" at large text).
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                        name.fixedSize()
                        Spacer(minLength: Spacing.s)
                        BatteryReadout(camera: camera, style: .compact)
                    }
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        name.fixedSize(horizontal: false, vertical: true)
                        BatteryReadout(camera: camera, style: .compact)
                    }
                }
                Text(statusLine)
                    .font(.footnote)
                    .foregroundStyle(status.tone == .warning ? Color.orange : Color.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, Spacing.xxs)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        Text(camera.displayName)
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
    }

    /// "Connected · 18 new" or "Not connected · Wi-Fi and Bluetooth".
    private var statusLine: String {
        [status.text, status.detail ?? camera.routeLine].joined(separator: " \u{00B7} ")
    }

    @ViewBuilder
    private var detail: some View {
        if let text = status.detail {
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }
}
