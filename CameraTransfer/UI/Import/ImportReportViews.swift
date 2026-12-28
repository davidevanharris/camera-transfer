import SwiftUI
import Combine

/// What happened in one import: imported (and where), not imported, the cause in one sentence,
/// the next step, Resume, per-file details and a shareable report.
struct ImportReportView: View {
    let entry: ImportHistoryEntry
    /// Nil hides Resume (the session is not the one in the journal any more).
    var onResume: (() -> Void)?
    /// The recent import log for the shared report, read off the main thread when the report opens (nil until then).
    @State private var recentLog: [String]?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Label {
                        Text(headline: entry.headline).font(.title3.weight(.semibold))
                    } icon: {
                        Image(systemName: symbol).foregroundStyle(tone.color)
                    }
                    if let cause = entry.cause {
                        Text(cause.summary).font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                        Label {
                            Text(cause.nextStep).font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "lightbulb").foregroundStyle(Color.accentColor)
                        }
                    }
                    if let whatHappened = entry.whatHappened {
                        Text(whatHappened).font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let onResume, entry.isResumable {
                        Button(action: onResume) {
                            Label("Resume (\(entry.remaining.formatted()) to go)", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.dsPrimary)
                        Footnote("Items already imported are never imported again.")
                    }
                }
                .padding(.vertical, Spacing.xs)
            }
            Section {
                if let counts = entry.countsLine {
                    LabeledContent("Imported", value: counts)
                } else {
                    LabeledContent("Imported", value: entry.imported.formatted())
                }
                DestinationLine(prefix: "Went to", text: entry.destination)
                if let unconfirmed = entry.unconfirmed, unconfirmed > 0 {
                    Text("\(unconfirmed.formatted()) \(PhotosWording.addOnlyNote).")
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let problem = entry.albumProblem {
                    Text(problem).font(.footnote).foregroundStyle(Color.dsWarning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if entry.alreadyImported > 0 {
                    LabeledContent("Already imported before", value: entry.alreadyImported.formatted())
                }
                LabeledContent("Didn't import", value: entry.notImported.formatted())
                if entry.remaining > 0 {
                    LabeledContent("Still to do", value: entry.remaining.formatted())
                }
                LabeledContent("From", value: entry.sourceName)
                LabeledContent("When", value: entry.endedAt.formatted(date: .abbreviated, time: .shortened))
            }
            if !entry.problems.isEmpty {
                Section {
                    NavigationLink {
                        ImportProblemsList(problems: entry.problems)
                    } label: {
                        LabeledContent("Show details", value: CountText.of(entry.problems.count, "file"))
                    }
                }
            }
            Section {
                if let recentLog {
                    ShareLink(item: ImportReportShare.text(entry: entry, recentLog: recentLog)) {
                        Label("Share report", systemImage: "square.and.arrow.up")
                    }
                } else {
                    HStack {
                        Label("Share report", systemImage: "square.and.arrow.up")
                        Spacer()
                        ProgressView()
                    }
                    .foregroundStyle(.secondary)
                }
            } footer: {
                Text("The report lists file names on the card, counts, error codes and the recent import log. No photos and no personal folders.")
            }
        }
        .navigationTitle("Import Report")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if recentLog == nil { recentLog = await ImportReportShare.recentLog() }
        }
    }

    private var tone: StatusTone {
        switch entry.outcome {
        case .finished: return .success
        case .finishedWithProblems, .stopped, .interrupted: return .warning
        }
    }

    private var symbol: String {
        switch entry.outcome {
        case .finished: return "checkmark.circle.fill"
        case .finishedWithProblems: return "exclamationmark.triangle.fill"
        case .stopped, .interrupted: return "pause.circle.fill"
        }
    }

}

/// The shareable text of an import report. The log is read off the main thread: it is up to 2 MB, and reading it
/// in the report's body held the main thread each time the report was drawn.
enum ImportReportShare {
    static let logLines = 150

    /// The last lines of the import log, read by `read` on a background thread.
    static func recentLog(read: @escaping @Sendable () -> [String] = { ImportLog.shared.lines(limit: ImportReportShare.logLines) }) async -> [String] {
        await Task.detached(priority: .userInitiated) { Array(read().suffix(logLines)) }.value
    }

    @MainActor
    static func text(entry: ImportHistoryEntry, recentLog: [String]) -> String {
        DiagnosticsInfo.header + "\n\n" + entry.reportText()
            + "\n\nRecent import log:\n" + recentLog.joined(separator: "\n")
    }
}

/// Per-file results of an import.
struct ImportProblemsList: View {
    let problems: [ImportHistoryEntry.Problem]

    var body: some View {
        List(Array(problems.enumerated()), id: \.offset) { _, problem in
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(alignment: .firstTextBaseline) {
                    Text(problem.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Spacer()
                    if let cause = problem.cause {
                        Text(cause.title).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(problem.reason).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = problem.detail {
                    Text("\(detail.domain) \(detail.code)").font(.caption.monospaced()).foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, Spacing.xxs)
            .accessibilityElement(children: .combine)
        }
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The last imports, newest first.
struct ImportHistoryView: View {
    @Bindable var model: ImporterModel

    var body: some View {
        List {
            if model.history.isEmpty {
                Text("No imports yet.").foregroundStyle(.secondary)
            }
            ForEach(model.history) { entry in
                NavigationLink {
                    ImportReportView(entry: entry,
                                     onResume: isCurrentSession(entry) ? { model.resumeFromHistory(entry) } : nil)
                } label: {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        HStack {
                            Text(entry.headline).font(.subheadline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            if entry.outcome != .finished {
                                StatusPill(text: entry.outcome == .interrupted ? "Interrupted" : (entry.cause?.title ?? "Problems"),
                                           tone: .warning)
                            }
                        }
                        Text("\(entry.sourceName) · \(entry.endedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.footnote).foregroundStyle(.secondary)
                        if let counts = entry.countsLine {
                            Text(counts).font(.footnote).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, Spacing.xxs)
                }
            }
        }
        .navigationTitle("Import History")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.reloadHistory() }
        .onReceive(NotificationCenter.default.publisher(for: .importHistoryChanged)) { _ in model.reloadHistory() }
    }

    private func isCurrentSession(_ entry: ImportHistoryEntry) -> Bool {
        entry.isResumable && model.unfinishedSessions.contains { $0.header.sessionID == entry.id }
    }
}
