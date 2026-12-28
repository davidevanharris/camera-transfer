import SwiftUI

// The Import screen's status (Import spec v2, 1.2 to 1.5): an unboxed status block (status word,
// step, title, count, one bar, one line), up to three plain sentences, lists, then the photos. One
// scroll view for the whole screen; the block is pinned up to AX2 and scrolls from AX3. One button
// in the bottom slot (in the scroll view from AX3).

// MARK: - Status block

struct ImportStatusBlockView: View {
    let block: ImportStatusBlock
    /// Details disclosure (running and done); nil hides it.
    var details: Binding<Bool>?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let _ = SampleTicker.watch()
        VStack(alignment: .leading, spacing: 0) {
            if block.status == .done {
                // One headline: "Done" above it and on the button said the same thing twice.
                doneHeadline
            } else {
                statusLine
            }
            if block.status != .done {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                    title.fixedSize()
                    Spacer(minLength: Spacing.s)
                    count
                }
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    title.fixedSize(horizontal: false, vertical: true)
                    count
                }
            }
            .padding(.top, Spacing.xxs)
            }
            if let fraction = block.fraction {
                ImportStatusBar(fraction: fraction, color: StatusStyle.color(block.status))
                    .padding(.top, 9)
            }
            if (block.line != nil && block.status != .done) || details != nil {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                    // Done folds "Took 4 min" into its summary line (`ImportStateBody.finish`).
                    if let line = block.line, block.status != .done {
                        Text(line)
                            .font(.footnote)
                            .monospaced()
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: Spacing.s)
                    if let details {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { details.wrappedValue.toggle() }
                        } label: {
                            HStack(spacing: Spacing.xxs) {
                                // Never broken inside the word ("De-tails" at the largest text size).
                                Text("Details").fixedSize()
                                Image(systemName: details.wrappedValue ? "chevron.up" : "chevron.down")
                                    .font(.footnote.weight(.semibold))
                            }
                            .font(.footnote)
                            .frame(minHeight: HitTarget.minimum)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityValue(details.wrappedValue ? "Expanded" : "Collapsed")
                        .accessibilityIdentifier("import.details")
                        .appShortcut(KeyShortcuts.importDetails)
                    }
                }
                .padding(.top, Spacing.xxs)
            }
        }
        .padding(.horizontal, Spacing.screen)
        .padding(.top, Spacing.xs)
        .padding(.bottom, details == nil && (block.line == nil || block.status == .done) ? 10 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    /// Done: the green check and what was added, as one headline (the status word is said by the check).
    @ViewBuilder
    private var doneHeadline: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // The check flows with the words, so the headline has the whole width: beside an icon column
                // "544 photos" no longer fit one line at the largest sizes and was broken.
                (Text(Image(systemName: StatusKind.done.symbol)).foregroundStyle(StatusStyle.color(.done))
                    + Text(verbatim: " ") + Text(headline: block.title))
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Label {
                    Text(headline: block.title)
                        .font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: StatusKind.done.symbol)
                        .foregroundStyle(StatusStyle.color(.done))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(block.accessibilityLabel)
        .accessibilityIdentifier("import.status")
    }

    /// The status word and the step on one row; the step goes under the word when both do not fit
    /// ("Importing" is never broken).
    private var statusLine: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.xs) {
                statusWord
                stepText
            }
            VStack(alignment: .leading, spacing: 0) {
                statusWord
                stepText
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(block.accessibilityLabel)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("import.status")
    }

    private var statusWord: some View {
        StatusLabel(kind: block.status, text: block.word,
                    progress: block.status == .running ? block.fraction : nil,
                    font: .subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var stepText: some View {
        if let step = block.step {
            Text("\u{00B7} \(step)").font(.subheadline).foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private var title: some View {
        Text(headline: block.title)
            .font(.title3.weight(.semibold))
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var count: some View {
        if let count = block.count {
            Text(count)
                .font(.headline)
                .monospaced()
                .accessibilityHidden(true)
        }
    }
}

/// One bar, 5 pt, the status colour on a grey track.
struct ImportStatusBar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(uiColor: .systemFill))
                Capsule().fill(color).frame(width: max(0, min(1, fraction)) * geometry.size.width)
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

/// The pinned form of the block (below the accessibility sizes): on the bar background, with one hairline.
struct ImportPinnedStatus: View {
    @Bindable var model: ImporterModel
    let block: ImportStatusBlock

    var body: some View {
        ImportStatusBlockView(block: block, details: ImportStatusDetails.binding(for: block, model: model))
            .padding(.bottom, Spacing.xs)
            .background(.bar)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.dsSeparator).frame(height: 0.5)
            }
    }
}

enum ImportStatusDetails {
    /// Details exist only while running. A finished run says where its photos went and how many in
    /// its own lines; the live figures are gone by then and would read "0 of 0".
    @MainActor
    static func binding(for block: ImportStatusBlock, model: ImporterModel) -> Binding<Bool>? {
        guard block.status == .running else { return nil }
        return Binding(get: { model.showsRunDetails }, set: { model.showsRunDetails = $0 })
    }
}

// MARK: - The one button

struct ImportSlotButton: View {
    let action: ImportSlotAction
    let perform: (ImportSlotAction) -> Void
    /// Short screens (iPhone in landscape): a lower button, so the content keeps the height.
    var compact = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button {
            perform(action)
        } label: {
            HStack(spacing: Spacing.s) {
                if let symbol = action.symbol {
                    Image(systemName: symbol).accessibilityHidden(true)
                }
                Text(action.label)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: compact ? HitTarget.minimum : 54)
            .padding(.horizontal, 20)
            .foregroundStyle(action.isSecondary ? Color.primary : Color.dsOnAccent)
            .background(action.isSecondary ? Color.dsFill : Color.accentColor, in: Capsule())
            .contentShape(Capsule())
            // Plain style does not dim custom colors.
            .opacity(isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("import.slotButton")
        // iPad keyboard (spec 2.17): Return is the button, Command-Period is Pause.
        .appShortcut(action == .pause ? KeyShortcuts.importPause : KeyShortcuts.importMain)
    }
}

/// The bottom slot: the button above the tab bar, content scrolling under a soft edge (with a text
/// button under it when the state has a second choice, such as Resume Later).
struct ImportSlotBar: View {
    let action: ImportSlotAction
    var secondary: ImportSlotAction? = nil
    let perform: (ImportSlotAction) -> Void
    /// Short screens: the lower button with its second choice beside it.
    var compact = false

    var body: some View {
        ImportSlotStack(action: action, secondary: secondary, perform: perform, compact: compact)
            .padding(.horizontal, Spacing.screen)
            .padding(.top, compact ? Spacing.xxs : 6)
            .padding(.bottom, compact ? Spacing.xs : Spacing.s)
            .dsReadableWidth()
            .background(alignment: .top) {
                LinearGradient(colors: [Color(uiColor: .systemBackground).opacity(0), Color(uiColor: .systemBackground)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 22)
                    .offset(y: -22)
                    .allowsHitTesting(false)
            }
            .background(Color(uiColor: .systemBackground))
    }
}

/// The button, and an optional text button under it (beside it on short screens, when both fit).
struct ImportSlotStack: View {
    let action: ImportSlotAction
    var secondary: ImportSlotAction?
    let perform: (ImportSlotAction) -> Void
    var compact = false

    var body: some View {
        if compact, let secondary {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.m) {
                    secondaryButton(secondary).fixedSize()
                    ImportSlotButton(action: action, perform: perform, compact: true)
                }
                stacked
            }
        } else {
            stacked
        }
    }

    private var stacked: some View {
        VStack(spacing: compact ? Spacing.xxs : Spacing.xs) {
            ImportSlotButton(action: action, perform: perform, compact: compact)
            if let secondary {
                secondaryButton(secondary)
            }
        }
    }

    private func secondaryButton(_ secondary: ImportSlotAction) -> some View {
        Button {
            perform(secondary)
        } label: {
            // In a narrow column (landscape) a long label wraps instead of being cut off.
            Text(secondary.label)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: compact)
        }
        .font(.body)
        .frame(minHeight: HitTarget.minimum)
    }
}

// MARK: - The scrolling header: status (accessibility sizes), sentences, lists, then counts

struct ImportScrollHeader: View {
    @Bindable var model: ImporterModel
    /// Show the counts line (a card is open and has files).
    var showsCounts: Bool
    var openCull: (() -> Void)?
    var showFilter: () -> Void
    /// The slot button's action (at accessibility sizes the button is here, after the sentences).
    var onSlot: (ImportSlotAction) -> Void = { _ in }
    /// A row of Next Steps on the finish screen.
    var onNextStep: (ImportNextStep) -> Void = { _ in }
    /// False when an iPad inspector shows the status beside the grid.
    var showsState = true
    /// The status block scrolls here instead of being pinned (iPhone landscape with no photos to show).
    /// The accessibility sizes always put it here.
    var showsBlock = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if !showsState {
                EmptyView()
            } else if let block = model.statusBlock {
                if typeSize.isAccessibilitySize || showsBlock {
                    ImportStatusBlockView(block: block, details: ImportStatusDetails.binding(for: block, model: model))
                }
                ImportStateBody(model: model, block: block, openCull: openCull, onNextStep: onNextStep)
                if typeSize.isAccessibilitySize, let action = block.button {
                    ImportSlotStack(action: action, secondary: block.secondaryButton, perform: onSlot)
                        .padding(.horizontal, Spacing.screen)
                }
            } else {
                ImportNoticeView(model: model)
            }
            if showsCounts && (model.statusBlock == nil || model.statusBlock?.status == .paused) {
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
                Text(model.scanCounts.headline(isScanning: model.isScanning, listIncomplete: model.currentListIncomplete))
                    .font(.headline.monospaced())
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.numericText())
                Text(([model.scanCounts.detail] + (scanDetail.map { [$0] } ?? [])).joined(separator: " \u{00B7} "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospaced()
                    // The long list of counts stops growing at AX1, so the photos stay in reach.
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minHeight: HitTarget.minimum)
            .accessibilityElement(children: .combine)
            Spacer(minLength: Spacing.s)
            if model.isScanning {
                // A slow camera can take minutes to list: the person can stop reading and use what is found.
                Button("Stop", action: model.stopReading)
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: HitTarget.minimum)
                    .accessibilityHint("Stops reading the card. The photos found so far stay.")
            }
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
        if !model.isScanning, let source = model.currentSource,
           let note = ImportListingWording.incompleteNote(percent: source.incompleteListingPercent, unreadable: source.unreadableCount,
                                                          stopped: model.readingStoppedSourceID == source.id) {
            parts.append(note)
        }
        if let progress = model.enrichProgress {
            parts.append("reading dates \(progress.done) of \(progress.total)")
        }
        if model.cardLibraryCheckPending {
            parts.append("Checking against your Photos library")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }
}

// MARK: - Don't format this card yet

/// A calm, always-visible note while any session of the card still has photos only on it.
struct CardKeepWarning: View {
    let text: String

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(StatusStyle.amber)
        }
        .font(.subheadline)
        .padding(.horizontal, Spacing.screen)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Under the block: sentences and lists

struct ImportStateBody: View {
    @Bindable var model: ImporterModel
    let block: ImportStatusBlock
    var openCull: (() -> Void)?
    var onNextStep: (ImportNextStep) -> Void = { _ in }
    /// The iPad inspector keeps Details open.
    var alwaysShowsDetails = false
    @State private var showsAllFailures = false
    @Environment(\.importCardSurface) private var cardSurface

    var body: some View {
        let _ = SampleTicker.watch()
        VStack(alignment: .leading, spacing: Spacing.m) {
            if model.showsRunDetails || alwaysShowsDetails, block.status == .running {
                detailsList
            }
            if let line = block.cardDoneLine, block.status != .done {
                Label {
                    Text(line).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(StatusStyle.green)
                }
                .font(.body)
                .padding(.horizontal, Spacing.screen)
            } else if let line = block.cardKeepLine, block.status != .done {
                // Never a green check while a photo exists only on the card.
                Label {
                    Text(line).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(StatusStyle.amber)
                }
                .font(.body)
                .padding(.horizontal, Spacing.screen)
            }
            // A card that shows none of the photos is not "keeping" them: the sentences say what to do.
            if let warning = model.cardWarningText, block.cardKeepLine == nil, !block.cardShowsNone {
                CardKeepWarning(text: warning)
            }
            if let missingID = model.missingPhotosSourceID {
                // A plain button on the screen; the screen's root presents the list.
                Button(block.cardShowsNone ? "Show the Missing Photos" : "Show Photos Only on the Card") {
                    model.showMissingPhotos(forSource: missingID)
                }
                    .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                    .padding(.horizontal, Spacing.screen)
            }
            if !block.sentences.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(block.sentences.enumerated()), id: \.offset) { _, sentence in
                        Text(sentence)
                            .font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, Spacing.screen)
                .accessibilityElement(children: .combine)
            }
            ForEach(Array(block.lists.enumerated()), id: \.offset) { _, list in
                ImportFigureListView(list: list)
            }
            if block.status == .done {
                finish
            }
            if block.status == .partlyDone, let summary = model.summary {
                failuresList(summary)
            }
            if let summary = model.summary, let problem = summary.albumProblem {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(problem).font(.body).fixedSize(horizontal: false, vertical: true)
                    if !summary.notInAlbumAssets.isEmpty {
                        Button("Add Them to the Album") { model.addMissedToAlbum() }
                            .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                    }
                }
                .padding(.horizontal, Spacing.screen)
            }
            if let checking = model.deleteChecking {
                Text("Checking each file on the card before deleting it: \(checking.done) of \(checking.total)\u{2026}")
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Spacing.screen)
            }
            if let report = model.deleteReport, block.status != .done {
                deleteResult(report)
            }
            if let message = model.message {
                messageLine(message)
            }
            if !model.queuedImports.isEmpty {
                ImportQueueRows(model: model)
                    .padding(.horizontal, Spacing.screen)
            }
        }
        .padding(.bottom, Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func deleteResult(_ report: ImportDeleteReport) -> some View {
        Label {
            Text(DeleteFromCardWording.result(deleted: report.deleted.count, failed: report.failed.count))
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: report.failed.isEmpty ? "trash" : "exclamationmark.triangle.fill")
                .foregroundStyle(report.failed.isEmpty ? Color.secondary : Color.orange)
        }
        .font(.body)
        .padding(.horizontal, Spacing.screen)
    }

    /// Done, in the order the person needs it: where the photos are, a strip, one summary line, the card
    /// and its check, then optional next steps.
    @ViewBuilder
    private var finish: some View {
        if let destination = doneDestination {
            Text(destination)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Spacing.screen)
        }
        let added = model.addedUnits
        if !added.isEmpty {
            ImportStartStrip(model: model, units: added)
        }
        let parts = ImportDoneWording.summaryParts(pairs: model.summary?.importedPairs ?? 0,
                                                   files: model.summary?.importedFiles ?? 0,
                                                   took: block.line)
        if !parts.isEmpty {
            SeparatedLine(parts: parts)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, Spacing.screen)
        }
        // What Delete from Card just did, right under the summary (it was at the very end, under Next Steps).
        if let report = model.deleteReport {
            deleteResult(report)
        }
        cardSafety
        TripAlbumRow(model: model)
        let steps = ImportNextStep.steps(cardIsFolder: model.currentSource is FolderImportSource,
                                         canEditPhotos: PhotoAccess.hasFullLibrary() && !model.importedAssetIDs.isEmpty,
                                         travelStep: TravelSettings.autoStepOn())
            .filter { $0 != .checkBeforeFormatting || !showsCheckButton }
        VStack(alignment: .leading, spacing: 0) {
            if !steps.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Next Steps")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Spacing.screen + Spacing.xs)
                    ImportList {
                        ForEach(Array(steps.enumerated()), id: \.element) { index, step in
                            if index > 0 { Divider().padding(.leading, Spacing.screen) }
                            Button {
                                onNextStep(step)
                            } label: {
                                ImportChevronRow(label: step.title, footnote: step.subtitle)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            // Learn's recap of this outing, when it has read enough of these photos (else nothing).
            LearnOutingRecapSlot(captureDates: added.flatMap { $0.items.compactMap(\.captureDate) }, surface: cardSurface,
                                 spacingAbove: Spacing.l) {
                onNextStep(.openLearn)
            }
        }
    }

    /// The card on the done screen: what is true about it, and the check right there.
    private var showsCheckButton: Bool { block.cardDoneLine != nil || block.cardKeepLine != nil }

    @ViewBuilder
    private var cardSafety: some View {
        if block.cardDoneLine != nil || block.cardKeepLine != nil {
            VStack(alignment: .leading, spacing: Spacing.s) {
                if block.cardDoneLine != nil {
                    Label {
                        Text(CardRemovalWording.copiedShort).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "sdcard").foregroundStyle(.secondary)
                    }
                } else if let line = block.cardKeepLine {
                    // Never a green check while a photo exists only on the card.
                    Label {
                        Text(CardRemovalWording.besideCheckButton(line)).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(StatusStyle.amber)
                    }
                }
                Button(ImportNextStep.checkBeforeFormatting.title) { onNextStep(.checkBeforeFormatting) }
                    .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
            }
            .font(.body)
            .padding(.horizontal, Spacing.screen)
        }
    }

    /// Under the details while an import runs. What the card holds is said once, above (the card line
    /// of the block or the "Don't format this card yet" warning, both from `CardRemovalSafety`), so
    /// this line never repeats it.
    private var runningFootnote: String {
        let stay = "The screen stays on during the import."
        let id = model.session?.header.sourceID ?? model.currentSourceID
        let verdict = id.map { model.cardRemovalVerdict(forSource: $0) } ?? .safe
        if case .keep = verdict { return stay }
        return model.cardFinished || model.addingStagedOnly
            ? stay
            : "Keep the card connected until step 1 is finished. " + stay
    }

    private var doneDestination: String? {
        guard let summary = model.summary else { return nil }
        return ImportDoneWording.destination(added: summary.imported, album: summary.albumTitle,
                                             toPhotos: (model.session?.header.options.destination ?? .photos) == .photos)
    }

    /// Details (spec 2.5): both counts, size, speed, current file, album, Cull While Importing.
    private var detailsList: some View {
        let p = model.progress
        let total = model.liveCounts?.total ?? model.runSessionTotal
        // The same journal-backed numbers as the headline; the size of the import never changes in a run.
        let counts = model.liveCounts
        let copiedText: String
        let addedText: String
        if let counts {
            copiedText = "\(counts.copiedFiles.formatted()) of \(ImportCountWording.files(counts.totalFiles))"
            addedText = "\(counts.added.formatted()) of \(ImportCountWording.photos(counts.total))"
        } else {
            copiedText = model.runFilesTotal > 0
                ? "\(min(model.runFilesTotal, model.runFilesBaseline + p.cardFilesDone).formatted()) of \(ImportCountWording.files(model.runFilesTotal))"
                : "\(min(total, model.runBaseline + p.cardUnitsDone).formatted()) of \(ImportCountWording.photos(total))"
            addedText = "\(min(total, model.runBaseline + p.deliveredUnits).formatted()) of \(ImportCountWording.photos(total))"
        }
        let sizeText: String
        if let done = counts?.addedBytes, let all = counts?.totalBytes {
            sizeText = ImportPinnedWording.bytes(done: done, total: all)
        } else {
            sizeText = ImportPinnedWording.bytes(done: p.bytesDone, total: p.bytesTotal)
        }
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            VStack(spacing: 0) {
                // Spec 1.4: Details counts files ("474 of 828 files"); the status counts photos.
                ImportFigureRow(label: "Copied from Card", value: copiedText)
                Divider().padding(.leading, Spacing.screen)
                ImportFigureRow(label: "Added to Photos", value: addedText)
                Divider().padding(.leading, Spacing.screen)
                ImportFigureRow(label: "Size", value: sizeText)
                if let speed = model.eta?.speed {
                    Divider().padding(.leading, Spacing.screen)
                    ImportFigureRow(label: "Speed", value: speed)
                }
                if !p.currentName.isEmpty, model.isImporting {
                    Divider().padding(.leading, Spacing.screen)
                    ImportFigureRow(label: p.currentIsBatch ? "In Progress" : "Current File", value: p.currentName)
                }
                Divider().padding(.leading, Spacing.screen)
                ImportFigureRow(label: "Going To",
                                value: ImportDestinationSummary.current(model.session?.header.options ?? model.options))
                if let openCull, model.isImporting {
                    Divider().padding(.leading, Spacing.screen)
                    Button(action: openCull) {
                        HStack {
                            Text("Cull While Importing").foregroundStyle(Color.accentColor)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.accentColor)
                        }
                        .font(.body)
                        .padding(.horizontal, Spacing.screen)
                        .frame(minHeight: HitTarget.minimum)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, Spacing.screen)
            if model.isImporting {
                Text(runningFootnote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Spacing.screen + Spacing.xs)
                if let note = model.pipelineNote {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Spacing.screen + Spacing.xs)
                }
            }
        }
    }

    /// Partly Done: the photos not added, with their reason (spec 2.8).
    private func failuresList(_ summary: ImportRunSummary) -> some View {
        let failures = summary.skippedForSpace + summary.failed
        let shown = showsAllFailures ? failures : Array(failures.prefix(3))
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Not Added")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, Spacing.screen + Spacing.xs)
            VStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, failure in
                    if index > 0 { Divider().padding(.leading, Spacing.screen) }
                    // The reason under the file name: side by side, a long reason squeezed the name until it
                    // broke inside it ("IMG_5700.OR" / "F").
                    ImportFigureRow(label: failure.name, value: failure.reason)
                        .environment(\.importFiguresStacked, true)
                }
                if failures.count > shown.count {
                    Divider().padding(.leading, Spacing.screen)
                    Button("Show All \(failures.count.formatted())") { showsAllFailures = true }
                        .font(.body)
                        .frame(maxWidth: .infinity, minHeight: HitTarget.minimum, alignment: .leading)
                        .padding(.horizontal, Spacing.screen)
                }
            }
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, Spacing.screen)
            if model.uncertainFailedCount > 0 {
                Text("\(ImportCountWording.photos(model.uncertainFailedCount).capitalizedFirst) may already be in Photos (the import stopped or Photos reported an error while adding them). Try Again leaves them alone; check Photos first.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Spacing.screen + Spacing.xs)
                if !model.isImporting {
                    // The reason on each of them names this button: it must exist (asked first, with the count).
                    Button("\(ImportDuplicateGuard.addAnywayTitle)\u{2026}") { model.asksToAddUncertain = true }
                        .font(.body)
                        .frame(minHeight: HitTarget.minimum)
                        .padding(.horizontal, Spacing.screen + Spacing.xs)
                }
            }
        }
    }

    private func messageLine(_ message: String) -> some View {
        HStack(alignment: .top, spacing: Spacing.s) {
            Image(systemName: "info.circle.fill").foregroundStyle(StatusStyle.grey).accessibilityHidden(true)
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
        .padding(.horizontal, Spacing.screen)
    }
}

/// A figure row: label leading, value trailing; label above value from AX1 (spec 2.18).
struct ImportFigureRow: View {
    let label: String
    let value: String
    var footnote: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.importFiguresStacked) private var forcedStacked

    var body: some View {
        let stacked = typeSize >= .accessibility1 || forcedStacked
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xxs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Spacing.m))
        layout {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(label).font(.body).fixedSize(horizontal: false, vertical: true)
                if let footnote {
                    Text(footnote).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !stacked { Spacer(minLength: Spacing.s) }
            Text(value)
                .font(.subheadline)
                .monospaced()
                .foregroundStyle(.secondary)
                .multilineTextAlignment(stacked ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Spacing.screen)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: HitTarget.minimum, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Notices when no status block shows

/// Imports waiting in line, other cards' unfinished imports, a message or the clock warning. One at a
/// time (ImportTopStatus decides).
struct ImportNoticeView: View {
    @Bindable var model: ImporterModel

    var body: some View {
        let kind = ImportTopStatus.choose(.init(
            hasQueue: !model.queuedImports.isEmpty,
            otherUnfinished: model.otherUnfinishedSessions.count,
            hasMessage: model.message != nil,
            hasClockWarning: model.clockWarning != nil))
        Group {
            switch kind {
            case .queue:
                ImportQueueRows(model: model)
            case .otherUnfinished:
                VStack(alignment: .leading, spacing: Spacing.s) {
                    ForEach(model.otherUnfinishedSessions, id: \.header.sessionID) { resume in
                        Banner(kind: .warning, title: "Import unfinished",
                               message: ImportSessionWording.interruptedMessage(resume),
                               actionTitle: "Resume", action: { model.resume(resume) })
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
            default:
                EmptyView()
            }
        }
        .padding(.horizontal, Spacing.screen)
        .dsReadableWidth()
    }
}

/// Imports of other cards waiting in line, each with Remove (and Start when nothing runs).
struct ImportQueueRows: View {
    @Bindable var model: ImporterModel

    var body: some View {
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

// MARK: - Confirmations (attached to the screen, never to the hosted header)

struct ImportStatusConfirmations: ViewModifier {
    @Bindable var model: ImporterModel

    func body(content: Content) -> some View {
        let counts = model.endCounts
        let cardName = model.endableSession.map { model.displayName(for: $0.header.sourceID) ?? $0.header.sourceName } ?? "the card"
        content
            .confirmationDialog("Discard the unfinished import?", isPresented: $model.asksToDiscard, titleVisibility: .visible) {
                Button(model.pendingResume.map(ImportSessionWording.discardButtonTitle) ?? "Discard Unfinished Import", role: .destructive) {
                    model.discardUnfinished()
                }
                Button("Keep It", role: .cancel) {}
            } message: {
                Text(model.pendingResume.map(ImportSessionWording.discardMessage) ?? "")
            }
            .alert(ImportEndWording.title, isPresented: $model.asksToEnd) {
                // Not red: ending keeps everything (red is only for deletion and failure).
                Button("End Import") { model.endImport() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(ImportEndWording.message(added: counts.added, left: counts.left, cardName: cardName))
            }
            .alert(ImportDuplicateGuard.addAnywayQuestion(model.uncertainFailedCount), isPresented: $model.asksToAddUncertain) {
                Button("\(ImportDuplicateGuard.addAnywayTitle)") { model.retryFailed(addUncertain: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(ImportDuplicateGuard.addAnywayMessage)
            }
            .alert("Delete \(ImportCountWording.files(model.deletableItems.count)) from the card?", isPresented: $model.asksToDeleteFromCard) {
                Button(model.deletableItems.count == 1 ? "Delete 1 File" : "Delete \(model.deletableItems.count.formatted()) Files", role: .destructive) { model.deleteFromSource() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(ImportDeleteWording.message(model.deletableItems, cardName: model.currentSource?.displayName ?? "the card",
                                                 destination: model.session?.header.options.destination ?? .photos,
                                                 keptOnCard: model.keptOnCard.count))
            }
    }
}

/// A titled list of figures (storage, why nothing was imported, the two cards).
struct ImportFigureListView: View {
    let list: ImportFigureList

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(list.title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, Spacing.screen + Spacing.xs)
            ImportList {
                ForEach(Array(list.rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Divider().padding(.leading, Spacing.screen) }
                    HStack(spacing: 0) {
                        if row.flagged {
                            Image(systemName: StatusKind.needsYou.symbol)
                                .foregroundStyle(StatusStyle.color(.needsYou))
                                .padding(.leading, Spacing.screen)
                                .accessibilityLabel("Needs You")
                        }
                        ImportFigureRow(label: row.label, value: row.value, footnote: row.footnote)
                            .fontWeight(row.bold ? .semibold : nil)
                    }
                }
            }
        }
    }
}

private struct ImportFiguresStackedKey: EnvironmentKey {
    static let defaultValue = false
}

private struct ImportCardSurfaceKey: EnvironmentKey {
    static let defaultValue = Color.dsSurface
}

extension EnvironmentValues {
    /// The fill of the rounded cards (Details, Next Steps, lists). On a grouped background that is the
    /// grouped card colour; on the Import screen's plain background it must be a grey, or the card vanishes.
    var importCardSurface: Color {
        get { self[ImportCardSurfaceKey.self] }
        set { self[ImportCardSurfaceKey.self] = newValue }
    }

    /// Figure rows put the label above the value (narrow columns such as the iPad inspector).
    var importFiguresStacked: Bool {
        get { self[ImportFiguresStackedKey.self] }
        set { self[ImportFiguresStackedKey.self] = newValue }
    }
}

/// iPad (spec 2.17): the status block, its sentences and Details (always open) in a trailing column,
/// with the button at its bottom edge.
struct ImportStatusInspector: View {
    @Bindable var model: ImporterModel
    let block: ImportStatusBlock
    var openCull: (() -> Void)?
    let onSlot: (ImportSlotAction) -> Void
    var onNextStep: (ImportNextStep) -> Void = { _ in }
    /// iPhone in landscape: a lower button with its second choice beside it, and less padding.
    var compact = false
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Landscape at accessibility sizes: the status block alone fills the short column, so the button
    /// scrolls with it (right under the block) instead of being pinned over it.
    private var buttonScrolls: Bool { compact && typeSize.isAccessibilitySize }

    var body: some View {
        GeometryReader { geometry in
            content.environment(\.importFiguresStacked, geometry.size.width < 400)
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    ImportStatusBlockView(block: block, details: nil)
                    if buttonScrolls, let action = block.button {
                        ImportSlotStack(action: action, secondary: block.secondaryButton, perform: onSlot, compact: true)
                            .padding(.horizontal, Spacing.screen)
                    }
                    ImportStateBody(model: model, block: block, openCull: openCull, onNextStep: onNextStep,
                                    alwaysShowsDetails: true)
                }
                .padding(.top, compact ? Spacing.xs : Spacing.m)
            }
            if !buttonScrolls, let action = block.button {
                ImportSlotStack(action: action, secondary: block.secondaryButton, perform: onSlot, compact: compact)
                    .padding(.horizontal, Spacing.screen)
                    .padding(.vertical, compact ? Spacing.s : Spacing.screen)
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }
}
