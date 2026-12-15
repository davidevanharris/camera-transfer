import SwiftUI

// The Import screen's status. One scroll view for the whole screen: the status card and the counts
// scroll with the grid (they are its header), so nothing is ever cut off at any text size. While an
// import runs, only a compact progress stays pinned at the top; the explanations scroll.

// MARK: - Pinned progress (while an import runs)

/// One title line, a progress bar, the time left and Stop. Kept short so it never crowds the screen.
struct ImportPinnedProgress: View {
    @Bindable var model: ImporterModel

    var body: some View {
        let p = model.progress
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .center, spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(ImportPinnedWording.title(cardFinished: model.cardFinished, done: p.unitsDone, total: p.unitsTotal))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                    Text(ImportPinnedWording.timeLine(model.eta))
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: Spacing.s)
                Button("Stop", role: .cancel) { model.cancel() }
                    .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                    .fixedSize()
                    .accessibilityHint("Stops the import. Files not imported yet stay to do; Resume carries on.")
            }
            ProgressView(value: min(1, max(0, Double(p.bytesDone) / Double(max(p.bytesTotal, 1)))))
                .tint(.accentColor)
                .accessibilityLabel("Import progress")
        }
        .padding(.horizontal, Spacing.screen)
        .padding(.vertical, Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.dsSeparator).frame(height: 0.5)
        }
    }
}

// MARK: - The scrolling header: status, then counts

struct ImportScrollHeader: View {
    @Bindable var model: ImporterModel
    /// Show the counts line (a card is open and has files).
    var showsCounts: Bool
    var openCull: (() -> Void)?
    var showFilter: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            let kind = ImportStatusPanel.kind(for: model)
            if kind != .none {
                ImportStatusPanel(model: model, kind: kind, openCull: openCull)
                    .padding(.horizontal, Spacing.screen)
                    .dsReadableWidth()
            }
            if showsCounts {
                countsHeader
            }
        }
        .padding(.top, Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Running counts, and the reading progress while the card is still being read. Wraps; never cut.
    private var countsHeader: some View {
        HStack(alignment: .center, spacing: Spacing.s) {
            if model.isScanning {
                ProgressView().controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(model.scanCounts.headline(isScanning: model.isScanning))
                    .font(.headline.monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.numericText())
                Text(([model.scanCounts.detail] + (scanDetail.map { [$0] } ?? [])).joined(separator: " \u{00B7} "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minHeight: HitTarget.minimum)
            .accessibilityElement(children: .combine)
            Spacer(minLength: Spacing.s)
            Button(action: showFilter) {
                Label("Filter", systemImage: model.filter == ImportFilter() ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .frame(width: HitTarget.minimum, height: HitTarget.minimum)
            }
            .accessibilityLabel(model.filter == ImportFilter() ? "Filter" : "Filter, on")
        }
        .padding(.leading, Spacing.screen)
        .padding(.trailing, Spacing.s)
        .padding(.bottom, Spacing.xs)
        .accessibilityElement(children: .contain)
    }

    private var scanDetail: String? {
        var parts: [String] = []
        if case .listing(let text) = model.phase { parts.append(text) }
        if model.visible.count != model.items.count {
            parts.append("\(model.visible.count) shown")
        }
        if let progress = model.enrichProgress {
            parts.append("reading dates \(progress.done) of \(progress.total)")
        }
        if model.cardLibraryCheckPending {
            parts.append("checking Photos")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }
}

// MARK: - The status card

/// One status at a time: the running import's details, the last result, the open card's unfinished
/// import, the queue, other cards' unfinished imports, a message or the clock warning.
struct ImportStatusPanel: View {
    @Bindable var model: ImporterModel
    let kind: ImportTopStatus
    /// Opens the Cull tab (culling works while an import runs).
    var openCull: (() -> Void)? = nil

    static func kind(for model: ImporterModel) -> ImportTopStatus {
        ImportTopStatus.choose(.init(
            isImporting: model.isImporting,
            hasResult: model.summary != nil,
            unfinishedForOpenCard: model.pendingResume != nil && model.pendingResume?.header.sourceID == model.currentSourceID,
            hasQueue: !model.queuedImports.isEmpty,
            otherUnfinished: model.otherUnfinishedSessions.count,
            hasMessage: model.message != nil,
            hasClockWarning: model.clockWarning != nil))
    }

    private var destinationText: String {
        ImportDestinationSummary.current(model.session?.header.options ?? model.options)
    }

    var body: some View {
        Group {
            switch kind {
            case .running:
                card { runningContent }
            case .result:
                if let summary = model.summary {
                    card { resultContent(summary) }
                }
            case .unfinished:
                if let resume = model.pendingResume {
                    card { unfinishedContent(resume) }
                }
            case .queue:
                card {
                    queueRows
                    messageLine
                }
            case .otherUnfinished:
                VStack(alignment: .leading, spacing: Spacing.s) {
                    // Every unfinished import of another card is listed; none is ever replaced.
                    ForEach(model.otherUnfinishedSessions, id: \.header.sessionID) { resume in
                        Banner(kind: .warning, title: "Import unfinished",
                               message: ImportSessionWording.interruptedMessage(resume),
                               actionTitle: "Resume", action: { model.resume(resume) })
                    }
                    if model.message != nil {
                        card { messageLine }
                    }
                }
            case .message:
                if let message = model.message {
                    Banner(kind: .info, message: message, onDismiss: { model.message = nil })
                }
            case .clockWarning:
                if let warning = model.clockWarning {
                    Banner(kind: .warning, title: "Check the camera\u{2019}s clock", message: warning.message,
                           onDismiss: { model.clockWarningDismissedFor = model.currentSourceID })
                }
            case .none:
                EmptyView()
            }
        }
        // The confirmations are presented by the screen (`ImportStatusConfirmations`): this card can
        // be hosted inside the grid, where SwiftUI cannot present them.
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            content()
        }
        .dsCard()
    }

    /// A message that came up while this status shows: a line in the same card, not a second banner.
    @ViewBuilder
    private var messageLine: some View {
        if let message = model.message {
            HStack(alignment: .top, spacing: Spacing.s) {
                Image(systemName: "info.circle.fill").foregroundStyle(Color.accentColor).accessibilityHidden(true)
                Text(message)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button {
                    model.message = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                }
                .buttonStyle(.plain)
                .padding(.vertical, -Spacing.m)
                .accessibilityLabel("Dismiss")
            }
        }
    }

    // MARK: Running

    @ViewBuilder
    private var runningContent: some View {
        let p = model.progress
        // The card's state, which decides whether it can be removed: always visible.
        if let warning = model.cardKeepWarning {
            statusLabel(warning, symbol: "exclamationmark.triangle.fill", tint: .orange)
        } else if model.addingStagedOnly {
            statusLabel("Adding files already copied off the card. The card doesn\u{2019}t need to be connected.",
                        symbol: "photo.on.rectangle", tint: .secondary)
        } else if model.cardFinished {
            statusLabel(model.cardFinishedText, symbol: "checkmark.circle.fill", tint: .green)
        } else {
            statusLabel("Keep the card connected until everything is copied off it.", symbol: "sdcard", tint: .secondary)
        }
        messageLine
        if let openCull {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.m) {
                    Text("You can cull while this runs.").font(.subheadline).fixedSize()
                    Spacer(minLength: Spacing.s)
                    Button("Open Cull", action: openCull)
                        .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                        .fixedSize()
                }
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("You can cull while this runs.").font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open Cull", action: openCull)
                        .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                        .fixedSize()
                }
            }
        }
        DisclosureGroup(isExpanded: $model.showsRunDetails) {
            VStack(alignment: .leading, spacing: Spacing.s) {
                DestinationLine(text: destinationText)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    if p.mode == .pipelined && !model.cardFinished && !model.addingStagedOnly {
                        Text("Off the card: \(min(p.cardUnitsDone, p.unitsTotal).formatted()) of \(p.unitsTotal.formatted())")
                    }
                    if let card = model.eta?.cardLine, !model.cardFinished {
                        Text(card)
                    }
                    if let photos = model.eta?.photosLine {
                        Text(photos)
                    }
                    if let speed = model.eta?.speed {
                        Text("Reading the card at \(speed)")
                    }
                    Text(ImportPinnedWording.bytes(done: p.bytesDone, total: p.bytesTotal))
                    if p.rawChecksWaiting > 0 {
                        // In Photos already; their RAW files are checked beside the import.
                        Text("Checking RAWs: \(p.rawChecksWaiting == 1 ? "1 pair" : "\(p.rawChecksWaiting) pairs")")
                    }
                    if !p.currentName.isEmpty {
                        // On its own line, so the numbers above are never cut mid-word.
                        Text("Now: \(p.currentName)")
                    }
                }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                if let note = model.pipelineNote {
                    Footnote(note)
                }
                if model.canOpenAnotherSource && model.queuedImports.isEmpty {
                    Footnote("Everything is off this card: you can open another card now. Its import waits in line and starts by itself when this one has finished.")
                }
                Footnote("The screen stays on while this runs. If you lock the phone or switch apps, iOS may pause the import; it carries on by itself when you come back.")
            }
            .padding(.top, Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text("Details").font(.subheadline.weight(.semibold))
        }
        if !model.queuedImports.isEmpty {
            queueRows
        }
    }

    private func statusLabel(_ text: String, symbol: String, tint: Color) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
        .font(.subheadline)
    }

    // MARK: Result

    /// The session of the result can be resumed now (its card is open, or its files need no card).
    private func canResumeResult(_ summary: ImportRunSummary) -> Bool {
        guard let pending = model.pendingResume, pending.header.sessionID == model.session?.header.sessionID,
              summary.stopReason != .systemPaused, !model.cardShowsNoneOf(pending) else { return false }
        return pending.header.sourceID == model.currentSourceID || !pending.stagedAwaitingIDs.isEmpty
    }

    @ViewBuilder
    private func resultContent(_ summary: ImportRunSummary) -> some View {
        let stillToDo = model.session?.remaining(includingFailed: false).count ?? 0
        let cardConnected = model.session.map { $0.header.sourceID == model.currentSourceID && model.currentSource != nil } ?? false
        let status = ImportResultWording.status(summary, stillToDo: stillToDo, cardConnected: cardConnected)
        HStack(alignment: .top, spacing: Spacing.m) {
            Image(systemName: symbol(status.tone))
                .font(.title3)
                .foregroundStyle(color(status.tone))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(status.title)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let next = status.next {
                    Text(next)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        if let note = model.resumeNote {
            Footnote(note)
        }
        messageLine
        HStack(spacing: Spacing.s) {
            if canResumeResult(summary) {
                Button("Resume") { model.resume() }
                    .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
                    .fixedSize()
            }
            Button("Done") { model.done() }
                .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                .fixedSize()
        }
        if status.showsDestination {
            DestinationLine(prefix: "\(summary.imported) went to",
                            text: ImportDestinationSummary.actual(model.session?.header.options ?? model.options, summary: summary))
        }
        if let problem = summary.albumProblem {
            Banner(kind: .warning, message: problem)
            if !summary.notInAlbumAssets.isEmpty {
                Button("Add Them to the Album") { model.addMissedToAlbum() }
                    .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
            }
        }
        if !summary.failed.isEmpty || !summary.skippedForSpace.isEmpty {
            DisclosureGroup("Not imported (\(summary.failed.count + summary.skippedForSpace.count))") {
                ForEach(summary.skippedForSpace + summary.failed) { failure in
                    VStack(alignment: .leading) {
                        Text(failure.name).font(.caption.bold())
                        Text(failure.reason).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.footnote)
            Button("Try Again") { model.retryFailed() }
                .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
            if model.uncertainFailedCount > 0 {
                Footnote("\(model.uncertainFailedCount) may already be in Photos (the app ended while adding them). Try Again leaves them alone; check Photos first.")
                Button("Add \(model.uncertainFailedCount) Anyway") { model.retryFailed(addUncertain: true) }
                    .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
            }
            if let kept = model.session?.stagedFailedIDs.count, kept > 0 {
                Footnote("\(kept) of them are kept in this app (not in Photos). Keep the card until they are in Photos or saved to Files.")
                Button("Save \(kept) to Files") { model.keepFailedInAppFolder() }
                    .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
            }
        }
        if let timings = model.history.first(where: { $0.id == model.session?.header.sessionID })?.timings, !timings.line.isEmpty {
            Label(timings.line, systemImage: "speedometer")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let session = model.session, session.header.options.deleteAfterImport, session.header.options.allowsDelete,
           model.deleteReport == nil, !model.deletableItems.isEmpty {
            Button("Delete \(model.deletableItems.count) imported files from \(session.header.sourceName)\u{2026}", role: .destructive) {
                model.asksToDeleteFromCard = true
            }
            .buttonStyle(.ds(.destructive, fullWidth: true, compact: true))
        }
        if let checking = model.deleteChecking {
            Text("Checking each file on the card before deleting it: \(checking.done) of \(checking.total)\u{2026}")
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let report = model.deleteReport {
            Text("Deleted \(report.deleted.count) files from the card." + (report.failed.isEmpty ? "" : " \(report.failed.count) could not be deleted."))
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(report.failed.prefix(20).enumerated()), id: \.offset) { _, failure in
                Text("\(failure.0): \(failure.1)").font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if !model.queuedImports.isEmpty {
            queueRows
        }
    }

    private func symbol(_ tone: ImportResultStatus.Tone) -> String {
        switch tone {
        case .success: return "checkmark.circle.fill"
        case .neutral: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        }
    }

    private func color(_ tone: ImportResultStatus.Tone) -> Color {
        switch tone {
        case .success: return StatusTone.success.color
        case .neutral: return StatusTone.neutral.color
        case .warning: return StatusTone.warning.color
        }
    }

    // MARK: Unfinished import of the open card

    @ViewBuilder
    private func unfinishedContent(_ resume: ImportSessionState) -> some View {
        let connected = model.currentSource != nil && resume.header.sourceID == model.currentSourceID
        // The card is read and shows none of the items: Resume would add nothing, so say so and
        // offer Read Again (never "Tap Resume" for a Resume that cannot work).
        let showsNone = model.cardShowsNoneOf(resume)
        let name = model.displayName(for: resume.header.sourceID) ?? resume.header.sourceName
        let text: String = {
            guard showsNone, case .refuse(let reason) = model.resumePlan(for: resume).action(isScanning: false, sourceName: name) else {
                return ImportSessionWording.interruptedMessage(resume, cardConnected: connected)
            }
            return "The import from \(resume.header.sourceName) is unfinished. " + reason
        }()
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(StatusTone.warning.color)
        }
        .font(.subheadline)
        if let note = model.resumeNote, !showsNone {
            Footnote(note)
        }
        messageLine
        HStack(spacing: Spacing.s) {
            if showsNone {
                Button("Read Again") { model.relist() }
                    .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
                    .fixedSize()
            } else {
                Button("Resume") { model.resume() }
                    .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
                    .fixedSize()
            }
            Button("Discard\u{2026}") { model.asksToDiscard = true }
                .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                .fixedSize()
        }
        if !resume.stagedFailedIDs.isEmpty {
            Button("Save \(resume.stagedFailedIDs.count) to Files") { model.keepFailedInAppFolder(resume) }
                .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
        }
    }

    // MARK: Queue

    /// Imports of other cards waiting in line, each with Remove (and Start when nothing runs).
    private var queueRows: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(Array(model.queuedImports.enumerated()), id: \.element.id) { index, queued in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Image(systemName: "clock").foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(ImportQueuePolicy.waitingLine(sourceName: queued.sourceName, items: queued.units.count, position: index))
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Spacing.xs)
                    Button("Remove") { model.removeQueued(queued.id) }
                        .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                        .fixedSize()
                        .accessibilityLabel("Remove \(queued.sourceName) from the queue")
                }
            }
            if !model.isImporting {
                Button("Start Waiting Imports") { model.startNextQueued() }
                    .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
            }
        }
    }
}

/// The status card's confirmations, attached to the screen itself (never to the hosted header).
struct ImportStatusConfirmations: ViewModifier {
    @Bindable var model: ImporterModel

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Discard the unfinished import?", isPresented: $model.asksToDiscard, titleVisibility: .visible) {
                Button(model.pendingResume.map(ImportSessionWording.discardButtonTitle) ?? "Discard Unfinished Import", role: .destructive) {
                    model.discardUnfinished()
                }
                Button("Keep It", role: .cancel) {}
            } message: {
                Text(model.pendingResume.map(ImportSessionWording.discardMessage) ?? "")
            }
            .alert("Delete \(model.deletableItems.count) files from the card?", isPresented: $model.asksToDeleteFromCard) {
                Button("Delete \(model.deletableItems.count) Files", role: .destructive) { model.deleteFromSource() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(ImportDeleteWording.message(model.deletableItems, cardName: model.currentSource?.displayName ?? "the card"))
            }
    }
}
