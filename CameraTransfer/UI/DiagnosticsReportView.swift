import SwiftUI

/// What the App Endings and Log screen shows. Read from the device, or made up for screenshot mode.
struct DiagnosticsSnapshot: Equatable {
    var facts: DiagnosticsDeviceFacts
    var endings: [PreviousExit]
    var timeline: [DiagnosticsTimelineEntry]

    var unexpectedCount: Int { endings.filter(\.isUnexpected).count }

    /// Shown on screen redacted, exactly as the shared file has it.
    /// The log, the endings and the names to hide are read and redacted off the main thread.
    @MainActor
    static func load() async -> DiagnosticsSnapshot {
        let facts = AppDiagnostics.deviceFacts()
        let context = await AppDiagnostics.redactionContext()
        let read = await Task.detached(priority: .userInitiated) { () -> ([DiagnosticsTimelineEntry], [PreviousExit]) in
            let timeline = DiagnosticsExport.timeline(ImportLog.shared.lines(limit: 300), limit: 300).map { entry in
                var entry = entry
                entry.text = DiagnosticsRedactor.redact(entry.text, context: context)
                return entry
            }
            let endings = LastRunMarkerStore.shared.endings().map { ending in
                var ending = ending
                ending.line = DiagnosticsRedactor.redact(ending.line, context: context)
                return ending
            }
            return (timeline, endings)
        }.value
        return DiagnosticsSnapshot(facts: facts, endings: read.1, timeline: read.0)
    }
}

/// Settings › Logs and Troubleshooting › App Endings and Log: how the app ended recently, the recent log (newest first) and one button to share all of it as a text file.
@MainActor
struct DiagnosticsReportView: View {
    /// nil: read from the device on appear.
    var sample: DiagnosticsSnapshot?
    @State private var snapshot: DiagnosticsSnapshot?
    @State private var exportURL: URL?
    @State private var preparing = false
    @State private var exportFailed = false
    @State private var confirmClear = false

    var body: some View {
        List {
            if let snapshot {
                summary(snapshot)
                shareSection
                endingsSection(snapshot)
                timelineSection(snapshot)
                deviceSection(snapshot)
                clearSection
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
        .dsInlineTitle("App Endings and Log")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .confirmationDialog("Clear the list of app endings?", isPresented: $confirmClear,
                            titleVisibility: .visible) {
            Button("Clear", role: .destructive) {
                LastRunMarkerStore.shared.clearEndings()
                reload()
            }
        } message: {
            Text("The import log stays. This can't be undone.")
        }
    }

    private func reload() {
        if let sample {
            snapshot = sample
            return
        }
        exportURL = nil
        Task {
            snapshot = await DiagnosticsSnapshot.load()
            prepareExport()
        }
    }

    // MARK: Sections

    private func summary(_ snapshot: DiagnosticsSnapshot) -> some View {
        Section {
            LabeledContent("Unexpected endings", value: "\(snapshot.unexpectedCount)")
            if let last = snapshot.endings.first {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Last time")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(last.line)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } footer: {
            Text("When the app closes without warning (a crash, too little memory, a freeze, or iOS closing it in the background), the next launch says what was running and where. It shows here the next time you open the app.")
        }
    }

    @ViewBuilder
    private var shareSection: some View {
        Section {
            if let exportURL {
                ShareLink(item: exportURL) {
                    Label("Share diagnostics", systemImage: "square.and.arrow.up")
                }
            } else if sample != nil {
                Label("Share diagnostics", systemImage: "square.and.arrow.up")
                    .foregroundStyle(Color.accentColor)
            } else if exportFailed {
                Button("Try again", action: prepareExport)
            } else {
                HStack {
                    Text("Preparing the file…")
                        .foregroundStyle(.secondary)
                    Spacer()
                    ProgressView()
                }
            }
            if exportFailed {
                Text("The file could not be made. Free some storage and try again.")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } footer: {
            Text("One text file with the log, how the app ended and device figures, for you to send by Messages or Mail. \(DiagnosticsExport.privacyNote) The app never sends it by itself.")
        }
    }

    @ViewBuilder
    private func endingsSection(_ snapshot: DiagnosticsSnapshot) -> some View {
        Section {
            if snapshot.endings.isEmpty {
                Text("Nothing recorded yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(snapshot.endings.prefix(20).enumerated()), id: \.offset) { _, ending in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: ending.isUnexpected ? "exclamationmark.triangle.fill" : "checkmark.circle")
                            .foregroundStyle(ending.isUnexpected ? Color.orange : Color.secondary)
                            .accessibilityLabel(ending.isUnexpected ? "Unexpected" : "Normal")
                        Text(ending.endedAround.formatted(date: .abbreviated, time: .shortened))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Text(ending.line)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } header: {
            Text("How the app ended").sectionLabel()
        }
    }

    @ViewBuilder
    private func timelineSection(_ snapshot: DiagnosticsSnapshot) -> some View {
        Section {
            if snapshot.timeline.isEmpty {
                Text("The log is empty.")
                    .foregroundStyle(.secondary)
            }
            ForEach(snapshot.timeline.prefix(200)) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    if let date = entry.date {
                        Text(date.formatted(date: .abbreviated, time: .standard))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text(entry.text)
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        } header: {
            Text("Recent log, newest first").sectionLabel()
        } footer: {
            Text("Shown as the shared file has it: names and places removed.")
        }
    }

    private func deviceSection(_ snapshot: DiagnosticsSnapshot) -> some View {
        Section {
            ForEach(snapshot.facts.lines, id: \.self) { line in
                Text(line)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
        } header: {
            Text("This device").sectionLabel()
        }
    }

    private var clearSection: some View {
        Section {
            Button("Clear list of app endings", role: .destructive) { confirmClear = true }
                .disabled(sample != nil)
        }
    }

    private func prepareExport() {
        guard !preparing else { return }
        preparing = true
        exportFailed = false
        Task {
            let url = await AppDiagnostics.makeExportFile()
            preparing = false
            exportURL = url
            exportFailed = url == nil
        }
    }
}

/// The row in Logs and Troubleshooting that opens it.
struct DiagnosticsReportLink: View {
    var body: some View {
        NavigationLink {
            DiagnosticsReportView()
        } label: {
            SettingsLabel(title: "App endings and log", symbol: "waveform.path.ecg", tint: .gray)
        }
    }
}

/// Screenshot mode only: made-up endings and log lines (no real device data).
enum DiagnosticsReportSamples {
    @MainActor
    static func view() -> some View {
        NavigationStack {
            DiagnosticsReportView(sample: snapshot())
        }
    }

    static func snapshot(now: Date = Date(timeIntervalSince1970: 1_798_300_000)) -> DiagnosticsSnapshot {
        let facts = DiagnosticsDeviceFacts(modelIdentifier: "iPhone17,1", osVersion: "26.2", appVersion: "2.8 (431)",
                                           freeDiskBytes: 41_200_000_000, physicalMemoryBytes: 8_000_000_000,
                                           availableMemoryMB: 2_410, thermal: "nominal", lowPower: false)
        let endings = [
            PreviousExit(kind: .backgroundWhileRunning, endedAround: now.addingTimeInterval(-1_800),
                         line: "The app was closed by iOS while the photo analysis was running in the background. Free memory 212 MB, thermal state fair, 2 h 5 min after launch."),
            PreviousExit(kind: .foreground, endedAround: now.addingTimeInterval(-86_400),
                         line: "The app was closed by iOS while the import was running in the foreground. iOS most likely closed it for using too much memory. Screen: Import. Free memory 96 MB, thermal state serious, memory warning 12 s before, 41 min after launch."),
            PreviousExit(kind: .backgroundIdle, endedAround: now.addingTimeInterval(-172_800),
                         line: "The app was closed by iOS in the background. This is normal: iOS frees memory for other apps.")
        ]
        let lines = [
            "Import method: pipelined",
            "Listed 412 files on <card>",
            "Checked 412 files against Photos: 0 Photos items at the card's times, 3 s",
            "The screen did not respond for 5 s while the photo analysis was running.",
            "Added 410 of 412 items to Photos; …5298.ORF could not be read",
            "The app was closed by iOS while the photo analysis was running in the background. Free memory 212 MB, thermal state fair."
        ]
        let timeline = lines.reversed().enumerated().map { index, text in
            DiagnosticsTimelineEntry(id: index, date: now.addingTimeInterval(-Double(index) * 95), text: text)
        }
        return DiagnosticsSnapshot(facts: facts, endings: endings, timeline: timeline)
    }
}
