import SwiftUI

/// "Safe to format?" for the current card: checks every file for a copy this app verified (in Photos,
/// in the app's folder, or on a backup drive made with Back Up to a Drive) and gives a verdict with
/// counts and the files that have no verified copy. Never says safe unless every file was verified.
struct SafeToFormatView: View {
    let source: ImportSource
    /// The importer's listing (dates for matching; the only list for cards read directly).
    let items: [ImportItem]
    /// The importer is still listing the card: `items` is only part of it.
    var stillListing = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var compareContents = false
    @State private var running = false
    @State private var progressText: String?
    @State private var report: SafeToFormatReport?
    @State private var coversWholeCard = false
    @State private var task: Task<Void, Never>?
    @State private var cancel = ImportCancelFlag()
    /// The verdict takes VoiceOver focus when it appears (the focused Stop button goes away).
    @AccessibilityFocusState private var verdictFocused: Bool

    private var folderRoot: URL? { (source as? FolderImportSource)?.root }

    var body: some View {
        List {
            if let report {
                resultSections(report)
            } else {
                Section {
                    Text("Checks each file on \(source.displayName) for a verified copy: in Photos (imported by this app and still there), in this app\u{2019}s folder, or on a drive you backed up to with Back Up Originals. This app never formats your card.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                if folderRoot != nil {
                    Section {
                        Toggle("Compare File Contents", isOn: $compareContents)
                            .disabled(running)
                    } footer: {
                        Text("Reads every file on the card, so it takes longer. Needed for copies in this app\u{2019}s folder and on backup drives to count.")
                    }
                } else {
                    Section {
                        Footnote("This card is read directly, so only its photos and videos can be checked. To check every file, open the card with Browse Files.")
                    }
                }
            }
            Section {
                if running {
                    HStack(spacing: Spacing.m) {
                        ProgressView()
                        Text(progressText ?? "Checking\u{2026}")
                            .font(.subheadline.monospaced())
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    Button("Stop Checking", role: .cancel) {
                        cancel.stop(.user)
                        task?.cancel()
                    }
                } else {
                    Button(report == nil ? "Check" : "Check Again") { start() }
                        .fontWeight(.semibold)
                }
            }
        }
        .dsInlineTitle("Check Before Formatting")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            cancel.stop(.user)
            task?.cancel()
            allowSleep()
        }
    }

    @ViewBuilder
    private func resultSections(_ report: SafeToFormatReport) -> some View {
        let status: StatusKind = report.verdict == .safe ? .done : (report.verdict == .notSafe ? .needsYou : .nothingNew)
        Section {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Label {
                    Text(headline: SafeToFormatWording.headline(report, coversWholeCard: coversWholeCard))
                        .font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    ImportStatusIcon(status: status)
                }
                Text(SafeToFormatWording.explanation(report, coversWholeCard: coversWholeCard))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, Spacing.xs)
            .accessibilityElement(children: .combine)
            .accessibilityFocused($verdictFocused)
            ShareLink(item: SafeToFormatWording.shareText(report, cardName: source.displayName, coversWholeCard: coversWholeCard)) {
                Text("Share Report\u{2026}")
            }
            if SafeToFormatWording.offersFullAccess(report) {
                // Add-only access: the copies are in Photos, but this app cannot look. iOS Settings is
                // where full access is given; then Check Again.
                Button(SafeToFormatWording.allowFullAccess) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
        }
        Section(header: Text("Copies").sectionLabel()) {
            LabeledContent("Files checked", value: report.totalFiles.formatted())
            LabeledContent("With a verified copy", value: report.verifiedCount.formatted())
            ForEach(CopyLocation.allCases, id: \.self) { location in
                let count = report.count(in: location)
                if count > 0 { LabeledContent("In \(location.label)", value: count.formatted()) }
            }
            if !report.ignored.isEmpty {
                LabeledContent("Not checked (system files)", value: report.ignored.count.formatted())
            }
            if !report.hashFailures.isEmpty {
                LabeledContent("Couldn\u{2019}t be read", value: report.hashFailures.count.formatted())
            }
        }
        if !report.unverified.isEmpty {
            let listTitle: String = report.onlyNeedsPhotosAccess ? "Can\u{2019}t Check Now (\(report.unverified.count.formatted()))"
                                                                 : "No Verified Copy (\(report.unverified.count.formatted()))"
            Section(listTitle) {
                // Every file (the list is lazy), so the proof is complete.
                ForEach(report.unverified, id: \.file.id) { status in
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(status.file.relativePath)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("\(ImportFormat.bytes(status.file.size)) \u{00B7} \(SafeToFormatWording.reason(status))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// Through `KeepAwake`, so an import that ends meanwhile never lets the screen lock during the check.
    static let keepAwakeOwner = "format-check"

    /// The screen may sleep again, unless an import or download still keeps it awake.
    private func allowSleep() {
        KeepAwake.release(Self.keepAwakeOwner)
    }

    private func start() {
        cancel = ImportCancelFlag()
        let flag = cancel
        running = true
        report = nil
        progressText = "Listing files\u{2026}"
        // A long check (Compare File Contents) must not stop because the screen locked.
        KeepAwake.hold(Self.keepAwakeOwner)
        let root = folderRoot
        let listed = items
        // A camera's listing cut short: the check never calls the card safe (audit finding 8).
        // A listing still running is partial in the same way.
        let cutShort = SafeToFormatListing.isPartial(incompletePercent: source.incompleteListingPercent, stillListing: stillListing)
        let compare = compareContents && root != nil
        task = Task {
            let result = await Task.detached(priority: .userInitiated) { () -> (SafeToFormatReport, Bool) in
                var files: [CardFileEntry]
                var whole = false
                var listingProblems = 0
                if let root {
                    let accessing = root.startAccessingSecurityScopedResource()
                    defer { if accessing { root.stopAccessingSecurityScopedResource() } }
                    let listing = CardFileLister.listAll(root: root, isCancelled: { flag.isSet })
                    files = CardFileLister.merge(listing.entries, with: listed)
                    listingProblems = listing.problems
                    whole = true
                } else {
                    files = listed.map(CardFileEntry.init)
                    if cutShort { listingProblems = 1 }
                }
                var hashes: [String: String] = [:]
                var failures: [String] = []
                if compare, let root {
                    let accessing = root.startAccessingSecurityScopedResource()
                    defer { if accessing { root.stopAccessingSecurityScopedResource() } }
                    (hashes, failures) = SafeToFormatChecker.hashCardFiles(files, url: { CardFileLister.url(for: $0, root: root) },
                                                                          isCancelled: { flag.isSet },
                                                                          progress: { done, total in
                        Task { @MainActor in progressText = "Reading file \((done + 1).formatted()) of \(total.formatted())\u{2026}" }
                    })
                }
                Task { @MainActor in progressText = "Looking for copies\u{2026}" }
                let (providers, opened) = SafeToFormatSources.make(appFolder: LibraryStore.shared.documentsURL,
                                                                   backupFolders: BackupFolderStore.shared.folders())
                defer { SafeToFormatSources.stopAccessing(opened) }
                let checker = SafeToFormatChecker(providers: providers)
                // A stopped check never gives a verdict about files it did not finish.
                if flag.isSet { files = [] }
                return (checker.report(for: files, cardHashes: hashes, hashFailures: failures, listingProblems: listingProblems), whole)
            }.value
            running = false
            progressText = nil
            allowSleep()
            guard !flag.isSet else { return }
            report = result.0
            coversWholeCard = result.1
            // The verdict decides whether a card gets formatted: felt, heard, and focused.
            let headline = SafeToFormatWording.headline(result.0, coversWholeCard: result.1)
            UINotificationFeedbackGenerator().notificationOccurred(result.0.verdict == .safe ? .success : .warning)
            AccessibilityNotification.Announcement(headline).post()
            verdictFocused = true
            ImportLog.shared.append("Safe to format? \(result.0.title): \(result.0.verifiedCount) of \(result.0.totalFiles) verified")
        }
    }
}
