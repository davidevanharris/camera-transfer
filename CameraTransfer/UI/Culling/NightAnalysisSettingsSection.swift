import SwiftUI
import UIKit

/// Settings > Cull Settings: "Analyze new photos overnight", when it runs, what the last run did, what Photos
/// access allows, and the reminder's switch (which asks iOS for permission only when it is turned on).
struct NightAnalysisSettingsSection: View {
    @AppStorage(NightAnalysisSettings.enabledKey) private var enabled = true
    @AppStorage(NightAnalysisSettings.reminderKey) private var wantsReminder = true
    @State private var permission: NightReminder.Permission = .allowed
    @State private var lastRun: NightRunSummary?
    @State private var access = CullPhotosAccess.level
    @Environment(\.openURL) private var openURL
    /// Sample screens: shown as given, nothing read or asked.
    var sample: (permission: NightReminder.Permission, lastRun: NightRunSummary?, access: CullPhotosAccessLevel)?

    private var device: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    }

    var body: some View {
        Section {
            Toggle(NightAnalysisWording.switchTitle, isOn: $enabled)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(NightAnalysisWording.explanation(device: device))
                if enabled {
                    Text(NightAnalysisWording.lastRun(lastRun, now: Date())).monospaced()
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            if enabled, let note = NightAnalysisWording.access(access) {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(access == .limited ? Color.secondary : Color.orange)
                if !access.canRead || access == .limited {
                    Button("Open iOS Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .font(.footnote)
                }
            }
            if enabled {
                Toggle(NightReminder.switchTitle, isOn: Binding(
                    get: { NightReminder.switchIsOn(permission: permission, wanted: wantsReminder) },
                    set: { turnReminder($0) }))
                    .disabled(permission == .denied)
                if let note = NightReminder.switchNote(permission) {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Overnight").sectionLabel()
        }
        .onChange(of: enabled) { _, _ in
            guard sample == nil else { return }
            NightAnalysis.scheduleNext()
        }
        .task {
            if let sample {
                permission = sample.permission
                lastRun = sample.lastRun
                access = sample.access
                return
            }
            access = CullPhotosAccess.level
            lastRun = await Task.detached(priority: .utility) { NightAnalysisStateStore.shared.load().lastRun }.value
            permission = await NightReminderPoster.currentPermission()
        }
    }

    private func turnReminder(_ on: Bool) {
        wantsReminder = on
        guard on, sample == nil, NightReminder.shouldAskOnTurningOn(permission) else { return }
        Task { permission = await NightReminderPoster.requestPermission() }
    }
}
