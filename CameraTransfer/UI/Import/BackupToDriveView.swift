import SwiftUI

/// What a backup copies: a card opened through Files, or this app's own folder.
struct BackupSourceDescription {
    /// "SD card", "On iPhone".
    var name: String
    /// The folder the files are read from (security-scoped when it came from the Files picker).
    var root: URL
    /// Folder created on the drive for this source, so several cards can share one backup folder.
    var folderOnDrive: String
    /// Dates from the importer's listing, for the manifest's identities ("Safe to format?" matching).
    var knownItems: [ImportItem] = []
    /// The card's identity (`CardIdentity` kind and key): an earlier backup's checksums count only
    /// for the same card.
    var cardIdentity: String? = nil
}

/// "Back Up to a Drive…": pick a folder on a drive in Files, copy every file there, read each copy
/// back and compare its SHA-256 with the original, then show the manifest summary.
struct BackupToDriveView: View {
    let source: BackupSourceDescription
    @State private var pickFolder = false
    @State private var destination: URL?
    @State private var running = false
    @State private var progress: BackupProgress?
    @State private var eta: ImportETA?
    @State private var estimator = ImportETAEstimator()
    @State private var report: BackupRunReport?
    @State private var errorText: String?
    @State private var task: Task<Void, Never>?
    @State private var cancel = ImportCancelFlag()

    var body: some View {
        List {
            if let report {
                resultSections(report)
            } else {
                Section {
                    Text("Copies every file from \(NameInText.quoted(source.name)) into a folder you choose, for example on a drive connected by USB-C. Each copy is read back and compared with the original before it counts as backed up.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    Button {
                        pickFolder = true
                    } label: {
                        LabeledContent("Back Up To") {
                            Text(destination?.lastPathComponent ?? "Choose\u{2026}")
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    .disabled(running)
                } footer: {
                    Text("Files go into a folder named \u{201C}\(source.folderOnDrive)\u{201D} there. Files already backed up and verified are skipped, so you can run it again after a break.")
                }
            }
            if let errorText {
                Section {
                    Label {
                        Text(errorText).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(StatusTone.warning.color)
                    }
                }
            }
            Section {
                if running {
                    progressRows
                    Button("Stop", role: .cancel) { cancel.stop(.user) }
                } else if report == nil {
                    Button("Back Up Originals") { start() }
                        .fontWeight(.semibold)
                        .disabled(destination == nil)
                } else {
                    Button("Back Up Again") { start() }
                }
            }
        }
        .navigationTitle("Back Up Originals")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $pickFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                destination = url
                report = nil
                errorText = nil
            }
        }
        .onDisappear { cancel.stop(.user) }
    }

    @ViewBuilder
    private var progressRows: some View {
        if let progress {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text("Backing up \(min(progress.fileIndex + 1, progress.fileCount)) of \(progress.fileCount)")
                    .font(.subheadline.weight(.semibold).monospaced())
                ProgressView(value: Double(progress.bytesDone), total: Double(max(progress.bytesTotal, 1)))
                Text("\(ImportFormat.bytes(progress.bytesDone)) of \(ImportFormat.bytes(progress.bytesTotal))"
                     + (eta?.speed.map { " \u{00B7} \($0)" } ?? ""))
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let line = eta?.overallLine {
                    Text(line)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            HStack(spacing: Spacing.m) {
                ProgressView()
                Text("Getting ready\u{2026}").font(.subheadline)
            }
        }
    }

    @ViewBuilder
    private func resultSections(_ report: BackupRunReport) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Label {
                    Text(report.isComplete ? "Backed up and verified" : (report.cancelled ? "Backup stopped" : "Backup finished with problems"))
                        .font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: report.isComplete ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(report.isComplete ? StatusTone.success.color : StatusTone.warning.color)
                }
                Text(report.summaryLine).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, Spacing.xs)
            .accessibilityElement(children: .combine)
        }
        Section {
            LabeledContent("Files verified", value: "\(report.verifiedCount) of \(report.results.count)")
            LabeledContent("Copied now", value: "\(report.copiedCount)")
            LabeledContent("Saved as", value: BackupManifest.fileName)
            if let error = report.manifestError {
                Text(PlainError.line("The list of verified files could not be written. The copies are made; run the backup again to write the list.", detail: "\(error)"))
                    .font(.footnote)
                    .foregroundStyle(StatusTone.warning.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Manifest").sectionLabel()
        } footer: {
            Text("The manifest lists every verified file with its checksum. Check Before Formatting uses it to count copies on this drive.")
        }
        let problems = report.failed + report.conflicts
        if !problems.isEmpty {
            Section(header: Text("Not Backed Up (\(problems.count))").sectionLabel()) {
                ForEach(Array(problems.prefix(300).enumerated()), id: \.offset) { _, result in
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(result.item.relativePath).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        Text(outcomeText(result.outcome)).font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func outcomeText(_ outcome: BackupFileOutcome) -> String {
        switch outcome {
        case .failed(let reason): return reason
        case .conflict: return "A different file with this name is already there; it was left alone."
        default: return ""
        }
    }

    private func start() {
        guard let destination else { return }
        running = true
        report = nil
        errorText = nil
        progress = nil
        eta = nil
        estimator.reset()
        cancel = ImportCancelFlag()
        let flag = cancel
        let source = self.source
        let drive = destination.appendingPathComponent(source.folderOnDrive, isDirectory: true)
        task = Task {
            let accessing = source.root.startAccessingSecurityScopedResource()
            defer { if accessing { source.root.stopAccessingSecurityScopedResource() } }
            let driveAccess = destination.startAccessingSecurityScopedResource()
            defer { if driveAccess { destination.stopAccessingSecurityScopedResource() } }
            let items: [BackupItem] = await Task.detached(priority: .userInitiated) {
                let entries = CardFileLister.merge(CardFileLister.allFiles(root: source.root), with: source.knownItems)
                return entries.compactMap { entry -> BackupItem? in
                    guard let sourceURL = CardFileLister.url(for: entry, root: source.root) else { return nil }
                    return BackupItem(sourceURL: sourceURL, relativePath: entry.relativePath,
                               expectedSize: entry.size, identity: entry.identity)
                }
            }.value
            do {
                let engine = UncheckedBox(VerifiedBackupEngine())
                let result = try await Task.detached(priority: .userInitiated) {
                    try engine.value.run(items: items, to: drive, cardIdentity: source.cardIdentity, isCancelled: { flag.isSet }, progress: { value in
                        Task { @MainActor in update(value) }
                    })
                }.value
                report = result
                // The activity pill: the result, then it leaves by itself.
                ActivityCenter.shared.finish(.backup, status: flag.isSet ? .paused
                                                : (result.verifiedCount == result.results.count ? .done : .partlyDone),
                                             title: flag.isSet ? "Backup paused" : "Backed up \(source.name)",
                                             detail: result.summaryLine)
                BackupFolderStore.shared.remember(destination)
                ImportLog.shared.append("Backup of \(source.name): \(result.summaryLine)")
            } catch {
                errorText = PlainError.line("The backup stopped. Files already copied are kept; the originals are not changed. Run it again to go on.", detail: error.localizedDescription)
                ActivityCenter.shared.finish(.backup, status: .couldnt, title: "Couldn\u{2019}t Back Up", detail: source.name)
            }
            running = false
        }
    }

    @MainActor
    private func update(_ value: BackupProgress) {
        progress = value
        ActivityCenter.shared.update(.backup, verb: JobWords.backup.running + " files", done: min(value.fileIndex + 1, value.fileCount),
                                     total: value.fileCount, detail: "From \u{201C}\(source.name)\u{201D}")
        let input = ImportETAEstimator.Input(cardBytesDone: value.bytesDone, cardBytesTotal: value.bytesTotal,
                                             cardFinished: false,
                                             photosItemsDone: value.fileIndex, photosItemsTotal: value.fileCount,
                                             photosBytesDone: value.bytesDone, photosBytesTotal: value.bytesTotal,
                                             pipelined: false)
        if let estimate = estimator.update(input, now: Date()) { eta = estimate }
    }
}
