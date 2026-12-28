import SwiftUI

// Trip albums on the Import done card: one row ("Make Album: 12–19 Dec") opens a sheet that previews
// the albums with their counts. Only the sheet's button writes anything (see Core/Features/TripAlbums).

extension ImporterModel {
    /// What the last import of the open card put in Photos, as album candidates.
    var tripAlbumCandidates: [AlbumCandidate] {
        guard let state = session, state.header.sourceID == currentSourceID else { return [] }
        return TripAlbumCandidates.make(units: state.header.units, unitCaptureDates: state.header.unitCaptureDates,
                                        status: { state.status(of: $0) }, item: { itemByID[$0] })
    }
}

/// The done card's row. Hidden without Full library access or with nothing dated to group.
struct TripAlbumRow: View {
    @Bindable var model: ImporterModel
    @State private var showsSheet = false

    var body: some View {
        let candidates = model.tripAlbumCandidates
        let plan = TripAlbumPlanner.plan(candidates, mode: .trip, known: TripAlbumRecords.load())
        if PhotoAccess.hasFullLibrary(), !plan.proposals.isEmpty {
            ImportList {
                Button {
                    showsSheet = true
                } label: {
                    ImportChevronRow(label: TripAlbumWording.rowTitle(plan, currentYear: TripAlbumNaming.year(of: Date())),
                                     footnote: TripAlbumWording.rowDetail(plan))
                }
                .buttonStyle(.plain)
            }
            .sheet(isPresented: $showsSheet) {
                NavigationStack {
                    TripAlbumSheet(candidates: candidates)
                }
            }
        }
    }
}

@MainActor
@Observable
final class TripAlbumSheetModel {
    let candidates: [AlbumCandidate]
    var mode: TripAlbumMode = .trip { didSet { replan() } }
    private(set) var plan = TripAlbumPlan()
    /// Titles (uppercased) that already name an album in Photos.
    private(set) var existing: Set<String> = []
    private(set) var running = false
    private(set) var progress: (done: Int, total: Int)?
    var errorText: String?
    @ObservationIgnored private var known: [TripAlbumRecord] = []
    @ObservationIgnored private let stopFlag = ImportCancelFlag()
    /// Bumped by every replan, so a slower look-up for the other mode never overwrites the current one.
    @ObservationIgnored private var lookUpGeneration = 0

    init(candidates: [AlbumCandidate]) {
        self.candidates = candidates
        known = TripAlbumRecords.load()
        replan()
    }

    private func replan() {
        plan = TripAlbumPlanner.plan(candidates, mode: mode, known: known)
        lookUpGeneration += 1
        let generation = lookUpGeneration
        let proposals = plan.proposals
        Task { await lookUpExisting(proposals, generation: generation) }
    }

    private func lookUpExisting(_ proposals: [TripAlbumProposal], generation: Int) async {
        let writer = LTLiveAlbumWriter()
        var found: Set<String> = []
        for proposal in proposals {
            if await writer.findAlbum(title: proposal.title, inFolder: nil) != nil { found.insert(proposal.id) }
        }
        guard generation == lookUpGeneration else { return }
        existing = found
    }

    func cancel() { stopFlag.set(true) }

    /// Adds the photos. Calls `finished` once something was added (or nothing needed adding).
    func make(finished: @escaping () -> Void) {
        guard !running, !plan.proposals.isEmpty else { return }
        running = true
        errorText = nil
        stopFlag.set(false)
        let flag = stopFlag
        let proposals = plan.proposals
        let isTrip = mode == .trip
        let previousRecords = TripAlbumRecords.load()
        let ledger = LTAlbumAddLedger()
        progress = (0, plan.photoCount)
        Task {
            var failure: Error?
            do {
                _ = try await TripAlbumRunner.run(proposals, writer: LTLiveAlbumWriter(), ledger: ledger,
                                                  isCancelled: { flag.isSet },
                                                  progress: { done, total in
                                                      Task { @MainActor in self.progress = (done, total) }
                                                  })
            } catch {
                failure = error
            }
            let results = ledger.results
            running = false
            progress = nil
            let changed = results.contains { $0.added > 0 || $0.createdAlbum }
            if isTrip && changed {
                let touched = proposals.filter { proposal in results.contains { $0.albumTitle == proposal.title } }
                TripAlbumRecords.save(TripAlbumRecords.merged(previousRecords, adding: touched))
            }
            if changed {
                let title = failure == nil ? TripAlbumWording.done(results) : LTUndoWording.stopped(results, total: proposals.reduce(0) { $0 + $1.memberIDs.count })
                ImportLog.shared.append("Trip albums: \(title)")
                UndoCenter.shared.postReportingOutcome(title) {
                    Task {
                        do {
                            let removed = try await LTAlbumAdder.undo(results, writer: LTLiveAlbumWriter())
                            if isTrip { TripAlbumRecords.save(previousRecords) }
                            let text = TripAlbumWording.undone(removed)
                            ImportLog.shared.append("Trip albums: \(text)")
                            UndoCenter.shared.reportUndoOutcome(text)
                        } catch {
                            UndoCenter.shared.reportUndoOutcome(PlainError.line("Photos did not take them out of the album. The photos themselves are unchanged.", detail: error.localizedDescription))
                        }
                    }
                }
            }
            if let failure, !(failure is CancellationError) {
                errorText = PlainError.line("Photos stopped the change." + (changed ? " What was added can be undone." : " Nothing was added."), detail: failure.localizedDescription)
            } else {
                finished()
            }
        }
    }
}

struct TripAlbumSheet: View {
    @State private var model: TripAlbumSheetModel
    @Environment(\.dismiss) private var dismiss

    init(candidates: [AlbumCandidate]) {
        _model = State(initialValue: TripAlbumSheetModel(candidates: candidates))
    }

    var body: some View {
        List {
            Section {
                Picker("Albums", selection: $model.mode) {
                    ForEach(TripAlbumMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(model.running)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } footer: {
                Text(model.mode == .trip
                     ? "Photos taken less than two days apart are one trip, from every camera. A later card from the same trip adds to the same album."
                     : "One album for each day the photos were taken.")
            }
            Section {
                ForEach(model.plan.proposals) { proposal in
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(proposal.title).font(.body)
                            Text(TripAlbumWording.destination(proposal, existsInPhotos: model.existing.contains(proposal.id)))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: Spacing.s)
                        Text(ImportCountWording.photos(proposal.memberIDs.count))
                            .font(.subheadline)
                            .monospaced()
                            .foregroundStyle(.secondary)
                    }
                    .frame(minHeight: HitTarget.minimum)
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text(model.plan.proposals.count == 1 ? "Album" : "Albums").sectionLabel()
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if let note = TripAlbumWording.undatedNote(model.plan.undatedCount) { Text(note) }
                    Text(TripAlbumWording.explanation)
                }
            }
            if let errorText = model.errorText {
                Section {
                    Text(errorText).foregroundStyle(StatusStyle.amber)
                }
            }
        }
        .navigationTitle("Make Albums")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(model.running ? "Stop" : "Cancel") {
                    if model.running { model.cancel() } else { dismiss() }
                }
            }
        }
        .interactiveDismissDisabled(model.running)
        .safeAreaInset(edge: .bottom, spacing: 0) { slot }
    }

    private var slot: some View {
        let enabled = !model.running && !model.plan.proposals.isEmpty
        let title: String
        if let progress = model.progress {
            title = "Adding \(progress.done.formatted()) of \(progress.total.formatted())\u{2026}"
        } else {
            title = TripAlbumWording.buttonTitle(model.plan)
        }
        return Button {
            model.make { dismiss() }
        } label: {
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(enabled ? Color.dsOnAccent : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 54)
                .padding(.horizontal, 20)
                .background(enabled ? Color.accentColor : Color.dsFill, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .padding(.horizontal, Spacing.screen)
        .padding(.vertical, Spacing.s)
        .background(Color(uiColor: .systemGroupedBackground))
    }
}
