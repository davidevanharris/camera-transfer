import SwiftUI
import Observation

/// Wildlife Log (43): bursts with possible animals for a date range, by kind and (when identification is on) species,
/// with the person's confirmations. No location.
@MainActor
@Observable
final class WildlifeLogModel {
    let session: CullSessionModel
    var range: BestPhotosRange
    var filter: WildlifeKind?
    private(set) var notes: [String: WildlifeNote] = [:]
    private(set) var started = false
    @ObservationIgnored let store: WildlifeLogStore
    /// The identification setting as this screen last read it (Identify Species changes it).
    private(set) var speciesOn: Bool
    /// Screenshot mode only: entries to show instead of a real reading of Photos, and whether species are on there.
    @ObservationIgnored var sampleBursts: [WildlifeBurst]?
    var sampleSpeciesOn: Bool?
    /// The life list (named species, firsts); see WildlifeLifeListView.swift.
    var lifeList = WildlifeLifeListModel.forLog()

    init(store: WildlifeLogStore = .shared, now: Date = Date()) {
        self.store = store
        session = CullSessionModel()
        session.forceShowSingles = true
        session.skipCameraChooser = true
        range = BestPhotosRange.preset(.thisWeek, now: now) ?? BestPhotosRange(start: now, end: now)
        notes = store.all()
        speciesOn = SpeciesSettings.isEnabled()
        // The log's species pass waits while Cull analyses another source or an import runs (one heavy job at a time).
        session.speciesHold = { [weak session] in
            guard let session else { return .none }
            return SpeciesRunGate.hold(otherAnalysisRunning: session.anotherSessionIsRunning,
                                       importRunning: WildlifeLogModel.importRunning(), secondsSinceMemoryWarning: nil)
        }
    }

    /// Whether an import (card, Wi-Fi, adding to Photos, Cull's own import) is running now.
    static func importRunning() -> Bool {
        ActivityCenter.shared.activities.contains { SpeciesRunGate.importKinds.contains($0.kind) && $0.status == .running }
    }

    /// What the species part of the screen shows.
    enum SpeciesState: Equatable {
        /// The model files are not in this build.
        case missing
        /// Off: the Identify Species button.
        case off
        case on
    }

    var speciesState: SpeciesState {
        if let sampleSpeciesOn { return sampleSpeciesOn ? .on : .off }
        if !SpeciesSettings.modelInBuild { return .missing }
        return speciesOn ? .on : .off
    }

    /// Identify Species: turns identification on (the person's own choice, kept like the Settings switch) and
    /// identifies the entries found so far.
    func turnOnSpecies() {
        if sampleSpeciesOn != nil {
            sampleSpeciesOn = true
            return
        }
        SpeciesSettings.setEnabled(true)
        speciesOn = true
        identifyRemaining()
    }

    /// Identifies what has no result yet, when the reading is done and nothing holds it (other work, memory).
    func identifyRemaining(afterMemoryWarning: Bool = false) {
        speciesOn = SpeciesSettings.isEnabled()
        guard started, speciesOn, sampleBursts == nil, !session.isRunning else { return }
        session.identifyRemainingSpecies(afterMemoryWarning: afterMemoryWarning)
    }

    /// Something the log's species pass waits for is running (it starts again when this turns false).
    var waitingForOtherWork: Bool {
        session.anotherSessionIsRunning || Self.importRunning()
    }

    func start() {
        started = true
        notes = store.all()
        let calendar = Calendar.current
        let scope: CullPhotosScope = range.days(calendar) == 1 ? .day(calendar.startOfDay(for: range.start)) : .dateRange(range.start, range.end)
        session.start(PhotosCullSource(scope: scope, excludeFavorites: false, allowNetwork: false))
    }

    func close() {
        peopleTask?.cancel()
        session.close()
    }

    /// Photos saved before hand and body pose were looked at: a second, small look (cancellable) so a person's
    /// hand, foot or leg is not listed as an animal. Runs once the analysis is done; results are kept.
    var peopleChecked = 0
    var peopleTotal = 0
    @ObservationIgnored private var peopleTask: Task<Void, Never>?

    func refreshPeople() {
        guard peopleTask == nil, started, !session.isRunning, let source = session.source else { return }
        let ids = session.humanRefreshTargets()
        let work: [HumanRefresher.Entry] = ids.compactMap { id in
            guard let item = session.item(id), let analysis = session.analyses[id] else { return nil }
            return (item: item, analysis: analysis)
        }
        guard !work.isEmpty else { return }
        peopleTotal = work.count
        peopleChecked = 0
        let refresher = HumanRefresher(source: source, cache: session.gazeCache)
        peopleTask = Task { [weak self] in
            await refresher.run(work) { done, updates in
                await self?.receivePeople(done: done, updates: updates)
            }
            self?.peopleTask = nil
            self?.peopleTotal = 0
        }
    }

    private func receivePeople(done: Int, updates: [(CullContentID, FrameAnalysis)]) {
        session.replaceAnalyses(updates)
        peopleChecked = min(done, peopleTotal)
    }

    var bursts: [WildlifeBurst] {
        if let sampleBursts { return sampleBursts }
        return session.bursts.compactMap { burst -> WildlifeBurst? in
            guard let evidence = burst.kind, evidence.kind == .animal, session.countsAsAnimal(burst) else { return nil }
            var labelKind = WildlifeKind.from(labels: evidence.labels.map { (identifier: $0.identifier, confidence: $0.confidence) }).kind
            if labelKind == .unclear, evidence.source == .animalDetector { labelKind = .mammal }
            let date = session.item(burst.bestID)?.captureDate ?? .distantPast
            let kept = burst.frameIDs.filter { session.decision($0) == .keep }.count
            let species = session.speciesLine(for: burst)
            let taxon = session.showsSpecies ? WildlifeTaxon(evidence: Self.guardedEvidence(burst, in: session)) : nil
            return WildlifeBurst(id: burst.id.rawValue, date: date, frames: burst.count, kept: kept,
                                 kind: WildlifeLog.kind(taxon: taxon, labels: labelKind),
                                 bestFrame: burst.bestID.rawValue, species: species, taxon: taxon)
        }
    }

    /// The species result behind the burst's shown words (the same person guard as `guardedSpeciesText`).
    static func guardedEvidence(_ burst: CullBurstState, in session: CullSessionModel) -> SpeciesEvidence? {
        guard session.guardedSpeciesText(for: burst) != nil else { return nil }
        return SpeciesPass.best(of: burst.frameIDs.map { session.analyses[$0]?.species })
    }

    var entries: [WildlifeEntry] { WildlifeLog.entries(bursts, notes: notes) }

    var shown: [WildlifeEntry] { entries.filter { filter == nil || $0.kind == filter } }

    func set(_ note: WildlifeNote?, for entry: WildlifeEntry) {
        let previous = notes[entry.id]
        let note = note.map { WildlifeLog.covering($0, entry) }
        notes[entry.id] = note
        store.set(note, for: entry.id)
        lifeList.update(entry, note: note)
        if note?.notAnimal == true {
            UndoCenter.shared.post("Marked as not an animal") { [weak self] in
                self?.notes[entry.id] = previous
                self?.store.set(previous, for: entry.id)
                self?.lifeList.update(entry, note: previous)
            }
        }
    }

    var logText: String { WildlifeLog.text(shown, notes: notes) }

    /// Screenshot mode only (sample data, invented): a day of entries with species named by the model and one named
    /// by the person (`on`), or the same entries with identification off and the Identify Species button.
    static func sampleSpecies(on: Bool) -> WildlifeLogModel {
        let model = WildlifeLogModel()
        guard SampleMode.isActive else { return model }
        model.started = true
        model.session.phase = .finished
        model.sampleSpeciesOn = on
        let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(7 * 3600)
        func burst(_ id: String, _ minutes: Double, _ kind: WildlifeKind, frames: Int, kept: Int, _ taxon: WildlifeTaxon?) -> WildlifeBurst {
            WildlifeBurst(id: id, date: start.addingTimeInterval(minutes * 60), frames: frames, kept: kept, kind: kind,
                          bestFrame: "S|\(id)", species: on ? taxon?.text : nil, taxon: on ? taxon : nil)
        }
        func candidate(_ name: String, _ common: String, _ p: Double) -> SpeciesEvidence.Candidate {
            SpeciesEvidence.Candidate(name: name, common: common, probability: p)
        }
        let toucan = WildlifeTaxon(text: "Probably a keel-billed toucan (Ramphastos sulfuratus)", rank: .species, name: "Ramphastos sulfuratus",
                                   common: "keel-billed toucan", probability: 0.91, kind: .bird,
                                   candidates: [candidate("Ramphastos sulfuratus", "keel-billed toucan", 0.91),
                                                candidate("Ramphastos ambiguus", "yellow-throated toucan", 0.05),
                                                candidate("Pteroglossus torquatus", "collared aracari", 0.02)])
        let heron = WildlifeTaxon(text: "Probably a great blue heron (Ardea herodias)", rank: .species, name: "Ardea herodias",
                                  common: "great blue heron", probability: 0.86, kind: .bird)
        let gull = WildlifeTaxon(text: "Probably a kind of gull (genus Larus)", rank: .genus, name: "Larus", groupNoun: "gull",
                                 probability: 0.83, kind: .bird)
        let iguana = WildlifeTaxon(text: "Possibly a green iguana (Iguana iguana)", rank: .species, name: "Iguana iguana",
                                   common: "green iguana", probability: 0.71, kind: .reptile)
        let howler = WildlifeTaxon(text: "Possibly a mammal of the family Atelidae", rank: .family, name: "Atelidae",
                                   probability: 0.64, kind: .mammal)
        let butterfly = WildlifeTaxon(text: "Possibly an insect of the family Nymphalidae", rank: .family, name: "Nymphalidae",
                                      probability: 0.58, kind: .insect)
        model.sampleBursts = [
            burst("s1", 0, .bird, frames: 24, kept: 3, toucan),
            burst("s2", 6, .bird, frames: 12, kept: 1, toucan),
            burst("s3", 50, .reptile, frames: 9, kept: 2, iguana),
            burst("s4", 95, .mammal, frames: 31, kept: 4, howler),
            burst("s5", 140, .insect, frames: 7, kept: 1, butterfly),
            burst("s6", 300, .bird, frames: 18, kept: 2, heron),
            burst("s7", 340, .bird, frames: 15, kept: 0, gull)
        ]
        if on { model.notes = ["s4": WildlifeNote(kind: .mammal, species: "Mantled howler (Alouatta palliata)")] }
        if on {
            model.lifeList = .sample()
            model.lifeList.reconcile(model.entries, notes: model.notes)
        }
        return model
    }

    /// Screenshot mode only (sample data): the log after Find Wildlife, still reading ("Reading photos\u{2026}
    /// 1,240 so far") or finished with no photos in the dates.
    static func sample(reading: Bool) -> WildlifeLogModel {
        let model = WildlifeLogModel()
        guard SampleMode.isActive else { return model }
        model.started = true
        model.session.phase = reading ? .loading : .finished
        model.session.loadedCount = reading ? 1240 : 0
        return model
    }
}

struct WildlifeLogView: View {
    var onClose: () -> Void
    @State private var model: WildlifeLogModel
    @State private var open: WildlifeEntry?
    @State private var share: [ShareItem]?
    @State private var exportingSightings = false
    @State private var level = CullPhotosAccess.level
    @State private var dates = SheetGate()
    @State private var customStart = Calendar.current.startOfDay(for: Date())
    @State private var customEnd = Calendar.current.startOfDay(for: Date())

    /// `model` is given only by the screenshot scenes.
    init(onClose: @escaping () -> Void, model: WildlifeLogModel? = nil) {
        self.onClose = onClose
        _model = State(initialValue: model ?? WildlifeLogModel())
    }

    var body: some View {
        let _ = SampleTicker.watch()
        // Worked out once per render (each is a pass over every burst), not once per use.
        let entries = model.entries
        let shown = entries.filter { model.filter == nil || $0.kind == model.filter }
        let byDay = Dictionary(grouping: shown) { Calendar.current.startOfDay(for: $0.date) }
        NavigationStack {
            List {
                Section {
                    HStack(spacing: Spacing.s) {
                        // A plain button and a sheet: a menu inside the list closed as it opened whenever
                        // progress updated the row.
                        Button { openDates() } label: {
                            Label(model.range.label(), systemImage: "calendar")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, Spacing.m)
                                .frame(minHeight: 36)
                                .background(Color.dsInset, in: Capsule())
                                .accessibilityIdentifier("wildlife.dateChip")
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Choose the dates")
                        Spacer()
                    }
                    if model.started, !entries.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: Spacing.s) {
                                ForEach(WildlifeLog.counts(entries), id: \.kind) { chip in
                                    let on = model.filter == chip.kind
                                    Button("\(chip.kind?.plural ?? "All") \(chip.count)") { model.filter = chip.kind }
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, Spacing.m)
                                        .frame(minHeight: 36)
                                        .foregroundStyle(on ? Color(uiColor: .systemBackground) : Color.primary)
                                        .background(on ? Color.primary : Color.dsInset, in: Capsule())
                                        .buttonStyle(.plain)
                                        .accessibilityAddTraits(on ? .isSelected : [])
                                }
                            }
                        }
                    }
                }
                .listRowBackground(Color.clear)
                if !level.canRead && model.sampleBursts == nil {
                    Section {
                        Text("The Wildlife Log reads photos in Photos on this device.")
                        Button("Allow Access to Photos\u{2026}") { Task { level = await CullPhotosAccess.request() } }
                    }
                } else if !model.started {
                    Section {
                        Button("Find Wildlife") { model.start() }
                            .buttonStyle(StoryButtonStyle(primary: true))
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                } else {
                    if model.session.isRunning {
                        Section {
                            let loading = model.session.phase == .loading
                            if model.session.speciesPreparing {
                                StatusLabel(kind: .preparing, text: WildlifeLog.preparingLine)
                                    .accessibilityIdentifier("wildlife.preparing")
                            } else if model.session.speciesTotal > 0 {
                                StatusLabel(kind: .running,
                                            text: WildlifeLog.identifyingLine(done: model.session.speciesDone, total: model.session.speciesTotal),
                                            progress: Double(model.session.speciesDone) / Double(max(1, model.session.speciesTotal)))
                                    .accessibilityIdentifier("wildlife.identifying")
                            } else {
                                StatusLabel(kind: .running,
                                            text: CullProgressWording.line(loading: loading, done: model.session.progressDone, total: model.session.progressTotal,
                                                                           readSoFar: model.session.loadedCount, readTotal: model.session.loadedTotal),
                                            progress: CullProgressWording.fraction(loading: loading, done: model.session.progressDone, total: model.session.progressTotal))
                            }
                            if !loading {
                                // Results so far are kept; Resume carries on where it stopped.
                                Button("Pause") { model.session.pauseAnalysis() }
                                    .accessibilityIdentifier("wildlife.pause")
                            }
                        }
                    } else if model.session.pausedByYou {
                        Section {
                            StatusLabel(kind: .paused, text: "Paused. Results so far are kept.")
                            Button("Resume") { model.session.resumeAnalysis() }
                                .accessibilityIdentifier("wildlife.resume")
                        }
                    }
                    if !model.session.isRunning, !model.session.pausedByYou {
                        speciesSection(hasEntries: !entries.isEmpty)
                    }
                    if !entries.isEmpty {
                        summarySection(entries)
                    }
                    WildlifeLifeListSection(lifeList: model.lifeList, entries: entries, notes: model.notes, range: model.range)
                    if model.peopleTotal > 0 {
                        Section {
                            StatusLabel(kind: .running, text: HumanRefresh.progressLine(photos: model.peopleTotal),
                                        progress: Double(model.peopleChecked) / Double(max(1, model.peopleTotal)))
                        }
                    }
                    if let message = model.session.message, !model.session.isRunning {
                        Section { Text(message).foregroundStyle(.secondary) }
                    }
                    if entries.isEmpty && !model.session.isRunning {
                        Section {
                            Text(CullProgressWording.nothingFound(photosRead: model.session.items.count, noun: "wildlife"))
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(byDay.keys.sorted(by: >), id: \.self) { day in
                        Section(StorySuggester.dayName(day, now: Date(), calendar: .current)) {
                            ForEach(byDay[day] ?? []) { entry in
                                Button { open = entry } label: { row(entry) }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                Section {
                } footer: {
                    Text(WildlifeLog.footer(species: model.speciesState == .on || (SampleMode.isActive && model.speciesState != .off),
                                            modelInBuild: model.speciesState != .missing))
                }
            }
            .onChange(of: model.session.isRunning) { _, running in
                if !running { model.refreshPeople() }
                if !running { model.lifeList.reconcile(model.entries, notes: model.notes) }
            }
            .onChange(of: model.waitingForOtherWork) { _, waiting in
                // Cull's analysis or an import ended: identify what waited for it.
                if !waiting, model.session.speciesHeld == .otherAnalysis || model.session.speciesHeld == .importRunning {
                    model.identifyRemaining()
                }
            }
            .navigationTitle("Wildlife Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.close(); onClose() } label: { Image(systemName: "xmark").frame(width: HitTarget.minimum, height: HitTarget.minimum) }
                        .accessibilityLabel("Close")
                }
                ToolbarItem(placement: .topBarLeading) {
                    // Rebuilt only when what it offers changes: this screen re-renders with progress.
                    StableMenu(key: shown.isEmpty) {
                        Button { presentAfterMenu { share = [.text(model.logText)] } } label: {
                            Label("Share Log as Text\u{2026}", systemImage: "text.quote")
                        }
                        .disabled(shown.isEmpty)
                        Button { presentAfterMenu { exportingSightings = true } } label: {
                            Label("Export Sightings\u{2026}", systemImage: "tablecells")
                        }
                        .disabled(shown.isEmpty)
                    } label: { Image(systemName: "ellipsis.circle").frame(width: HitTarget.minimum, height: HitTarget.minimum) }
                        .equatable()
                        .accessibilityLabel("More")
                }
            }
            .sheet(item: $open) { entry in
                WildlifeEntryView(model: model, entry: entry)
            }
            .sheet(item: dates.binding) { _ in datesSheet }
            .background(PresentationProbe(box: dates.probe).frame(width: 0, height: 0).accessibilityHidden(true))
            .sheet(isPresented: Binding(get: { share != nil }, set: { if !$0 { share = nil } })) {
                if let share { ShareFlowView(items: share) }
            }
            .sheet(isPresented: $exportingSightings) { SightingsExportView(model: model, entries: shown) }
        }
    }

    private func openDates() {
        let calendar = Calendar.current
        customStart = calendar.startOfDay(for: model.range.start)
        customEnd = BestPhotosDates.lastDay(of: model.range, calendar: calendar)
        dates.open()
    }

    private func setRange(_ range: BestPhotosRange) {
        model.range = range
        if model.started { model.close(); model.start() }
    }

    private var datesSheet: some View {
        NavigationStack {
            Form {
                Section(header: Text("Dates").sectionLabel()) {
                    ForEach(BestPhotosRange.Preset.allCases.filter { $0 != .lastTrip }) { preset in
                        Button(preset.label) {
                            if let range = BestPhotosRange.preset(preset, now: Date()) { setRange(range) }
                            dates.close()
                        }
                    }
                }
                Section(header: Text("Your Own Dates").sectionLabel()) {
                    DatePicker("From", selection: $customStart, in: ...Date(), displayedComponents: .date)
                    DatePicker("To", selection: $customEnd, in: ...Date(), displayedComponents: .date)
                    Button("Use These Dates") {
                        setRange(BestPhotosDates.range(from: customStart, to: customEnd, calendar: .current))
                        dates.close()
                    }
                }
            }
            .navigationTitle("Dates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dates.close() } }
            }
        }
        .presentationDetents([.large])
    }


    /// Identify Species (off), or why identification waits; nothing when it is on and running normally.
    @ViewBuilder
    private func speciesSection(hasEntries: Bool) -> some View {
        switch model.speciesState {
        case .off where hasEntries:
            Section {
                Button("Identify Species") { model.turnOnSpecies() }
                    .accessibilityIdentifier("wildlife.identify")
                Text(WildlifeLog.identifyCostLine)
                    .font(.footnote).foregroundStyle(.secondary)
            }
        case .on:
            if let line = model.session.speciesHeld.line {
                Section {
                    Text(line).foregroundStyle(.secondary)
                    if model.session.speciesHeld != .otherAnalysis, model.session.speciesHeld != .importRunning {
                        Button("Try Again") { model.identifyRemaining(afterMemoryWarning: true) }
                    }
                }
            }
        default:
            EmptyView()
        }
    }

    /// Species seen in the dates shown: the person's names and the estimates apart.
    @ViewBuilder
    private func summarySection(_ entries: [WildlifeEntry]) -> some View {
        let summary = WildlifeLog.speciesSummary(entries, notes: model.notes)
        if !summary.named.isEmpty || !summary.estimated.isEmpty {
            Section(header: Text("Species Seen").sectionLabel()) {
                if !summary.named.isEmpty {
                    summaryRow("Named by you", WildlifeLog.summaryLine(summary.named))
                        .accessibilityIdentifier("wildlife.speciesNamed")
                }
                if !summary.estimated.isEmpty {
                    summaryRow("Estimated", WildlifeLog.summaryLine(summary.estimated))
                        .accessibilityIdentifier("wildlife.speciesEstimated")
                }
            }
        }
    }

    private func summaryRow(_ title: String, _ line: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(line).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ entry: WildlifeEntry) -> some View {
        HStack(spacing: Spacing.m) {
            if let best = entry.bestFrame, best.hasPrefix("P|") {
                AssetThumbnail(identifier: String(best.dropFirst(2)), side: 56)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(WildlifeLog.wording(entry, note: model.notes[entry.id])).font(.headline)
                if let species = WildlifeLog.speciesLine(entry, note: model.notes[entry.id]) {
                    Text(species).font(.subheadline).accessibilityIdentifier("wildlife.species")
                }
                if let badge = model.lifeList.badge(entry) { WildlifeFirstSightingBadge(text: badge) }
                Text("\(entry.date.formatted(date: .omitted, time: .shortened)) \u{00B7} \(entry.counts)")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.forward").foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One entry: its bursts, and Confirm Kind, Change Kind…, the species (pick or type a name), Not an Animal, Notes.
struct WildlifeEntryView: View {
    let model: WildlifeLogModel
    let entry: WildlifeEntry
    @Environment(\.dismiss) private var dismiss
    @State private var notes = ""
    @State private var speciesName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(WildlifeLog.wording(entry, note: model.notes[entry.id])).font(.headline)
                    if let species = WildlifeLog.speciesLine(entry, note: model.notes[entry.id]) {
                        Text(species)
                    }
                    Text(entry.counts).foregroundStyle(.secondary)
                }
                Section(header: Text("Bursts").sectionLabel()) {
                    ScrollView(.horizontal) {
                        HStack(spacing: Spacing.s) {
                            ForEach(entry.bursts) { burst in
                                if burst.bestFrame.hasPrefix("P|") {
                                    AssetThumbnail(identifier: String(burst.bestFrame.dropFirst(2)), side: 88)
                                }
                            }
                        }
                    }
                }
                Section {
                    Button("Confirm Kind") { save(kind: entry.kind == .unclear ? nil : entry.kind) }
                        .disabled(entry.kind == .unclear)
                    Menu("Change Kind\u{2026}") {
                        ForEach(WildlifeKind.allCases.filter { $0 != .unclear }) { kind in
                            Button(kind.noun.capitalizedFirst) { save(kind: kind) }
                        }
                    }
                    Button("Not an Animal") {
                        var note = WildlifeLog.typed(model.notes[entry.id], notes: notes, species: speciesName)
                            ?? model.notes[entry.id] ?? WildlifeNote()
                        note.notAnimal = true
                        model.set(note, for: entry)
                        dismiss()
                    }
                }
                if model.speciesState == .on {
                    speciesSection
                }
                WildlifeCountSection(model: model, entry: entry)
                Section(header: Text("Notes").sectionLabel()) {
                    TextField("Notes", text: $notes, axis: .vertical)
                        .lineLimit(2...6)
                }
            }
            .navigationTitle("Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        saveTyped()
                        dismiss()
                    }
                }
            }
            .onAppear {
                notes = model.notes[entry.id]?.notes ?? ""
                speciesName = model.notes[entry.id]?.namedSpecies ?? ""
            }
            // Swiped down: what was typed is kept, as Done would.
            .onDisappear { saveTyped() }
        }
    }

    /// Name the species: one of the model's five likeliest, or the person's own words. A name of theirs is shown
    /// without "Probably" and marked as theirs.
    private var speciesSection: some View {
        Section {
            let choices = WildlifeLog.choices(entry, note: model.notes[entry.id])
            if !choices.isEmpty {
                Menu("Pick the Species\u{2026}") {
                    ForEach(choices, id: \.self) { name in
                        Button(name) { speciesName = name }
                    }
                }
                .accessibilityIdentifier("wildlife.pickSpecies")
            }
            TextField("Species name", text: $speciesName)
                .textInputAutocapitalization(.sentences)
                .autocorrectionDisabled()
                .accessibilityIdentifier("wildlife.speciesName")
            if !speciesName.isEmpty {
                Button("Clear Name") { speciesName = "" }
            }
        } header: {
            Text("Species").sectionLabel()
        } footer: {
            Text(choices(isEmpty: WildlifeLog.choices(entry, note: model.notes[entry.id]).isEmpty))
        }
    }

    private func choices(isEmpty: Bool) -> String {
        isEmpty ? "Type the species if you know it. It is shown as named by you."
                : "Pick from the five likeliest or type a name. It is shown as named by you."
    }

    private func saveTyped() {
        if let note = WildlifeLog.typed(model.notes[entry.id], notes: notes, species: speciesName) {
            model.set(note, for: entry)
        }
    }

    private func save(kind: WildlifeKind?) {
        var note = model.notes[entry.id] ?? WildlifeNote()
        note.kind = kind
        note.notes = notes
        let typed = speciesName.trimmingCharacters(in: .whitespacesAndNewlines)
        note.species = typed.isEmpty ? nil : typed
        model.set(note, for: entry)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        dismiss()
    }
}
