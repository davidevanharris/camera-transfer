import SwiftUI
import Observation

/// Wildlife Log (43): bursts with possible animals for a date range, as general kinds, with the person's
/// confirmations. No location.
@MainActor
@Observable
final class WildlifeLogModel {
    let session: CullSessionModel
    var range: BestPhotosRange
    var filter: WildlifeKind?
    private(set) var notes: [String: WildlifeNote] = [:]
    private(set) var started = false
    @ObservationIgnored let store: WildlifeLogStore

    init(store: WildlifeLogStore = .shared, now: Date = Date()) {
        self.store = store
        session = CullSessionModel()
        session.forceShowSingles = true
        session.skipCameraChooser = true
        range = BestPhotosRange.preset(.thisWeek, now: now) ?? BestPhotosRange(start: now, end: now)
        notes = store.all()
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
        session.bursts.compactMap { burst -> WildlifeBurst? in
            guard let evidence = burst.kind, evidence.kind == .animal, session.countsAsAnimal(burst) else { return nil }
            var kind = WildlifeKind.from(labels: evidence.labels.map { (identifier: $0.identifier, confidence: $0.confidence) }).kind
            if kind == .unclear, evidence.source == .animalDetector { kind = .mammal }
            let date = session.item(burst.bestID)?.captureDate ?? .distantPast
            let kept = burst.frameIDs.filter { session.decision($0) == .keep }.count
            let species = session.speciesLine(for: burst)
            return WildlifeBurst(id: burst.id.rawValue, date: date, frames: burst.count, kept: kept, kind: kind,
                                 bestFrame: burst.bestID.rawValue, species: species)
        }
    }

    var entries: [WildlifeEntry] { WildlifeLog.entries(bursts, notes: notes) }

    var shown: [WildlifeEntry] { entries.filter { filter == nil || $0.kind == filter } }

    func set(_ note: WildlifeNote?, for entry: WildlifeEntry) {
        let previous = notes[entry.id]
        notes[entry.id] = note
        store.set(note, for: entry.id)
        if note?.notAnimal == true {
            UndoCenter.shared.post("Marked as not an animal") { [weak self] in
                self?.notes[entry.id] = previous
                self?.store.set(previous, for: entry.id)
            }
        }
    }

    var logText: String { WildlifeLog.text(shown, notes: notes) }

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
                                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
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
                                        .background(on ? Color.primary : Color(uiColor: .tertiarySystemFill), in: Capsule())
                                        .buttonStyle(.plain)
                                        .accessibilityAddTraits(on ? .isSelected : [])
                                }
                            }
                        }
                    }
                }
                .listRowBackground(Color.clear)
                if !level.canRead {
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
                            StatusLabel(kind: .running,
                                        text: CullProgressWording.line(loading: loading, done: model.session.progressDone, total: model.session.progressTotal,
                                                                       readSoFar: model.session.loadedCount, readTotal: model.session.loadedTotal),
                                        progress: CullProgressWording.fraction(loading: loading, done: model.session.progressDone, total: model.session.progressTotal))
                        }
                    }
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
                    Text(SpeciesSettings.isEnabled() || SampleMode.isActive
                         ? "Kinds are estimates and general. Species are estimated on this device and can be wrong. Open an entry to confirm or change its kind."
                         : "Kinds are estimates and general. Species are not identified. Open an entry to confirm or change its kind.")
                }
            }
            .onChange(of: model.session.isRunning) { _, running in
                if !running { model.refreshPeople() }
            }
            .navigationTitle("Wildlife Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.close(); onClose() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                        .accessibilityLabel("Close")
                }
                ToolbarItem(placement: .topBarLeading) {
                    // Rebuilt only when what it offers changes: this screen re-renders with progress.
                    StableMenu(key: shown.isEmpty) {
                        Button { presentAfterMenu { share = [.text(model.logText)] } } label: {
                            Label("Share Log as Text\u{2026}", systemImage: "text.quote")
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
                Section("Dates") {
                    ForEach(BestPhotosRange.Preset.allCases.filter { $0 != .lastTrip }) { preset in
                        Button(preset.label) {
                            if let range = BestPhotosRange.preset(preset, now: Date()) { setRange(range) }
                            dates.close()
                        }
                    }
                }
                Section("Your Own Dates") {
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

/// One entry: its bursts, and Confirm Kind, Change Kind…, Not an Animal, Notes.
struct WildlifeEntryView: View {
    let model: WildlifeLogModel
    let entry: WildlifeEntry
    @Environment(\.dismiss) private var dismiss
    @State private var notes = ""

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
                Section("Bursts") {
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
                        var note = model.notes[entry.id] ?? WildlifeNote()
                        note.notAnimal = true
                        model.set(note, for: entry)
                        dismiss()
                    }
                }
                Section("Notes") {
                    TextField("Notes", text: $notes, axis: .vertical)
                        .lineLimit(2...6)
                }
            }
            .navigationTitle("Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        var note = model.notes[entry.id] ?? WildlifeNote()
                        if note.notes != notes {
                            note.notes = notes
                            model.set(note, for: entry)
                        }
                        dismiss()
                    }
                }
            }
            .onAppear { notes = model.notes[entry.id]?.notes ?? "" }
        }
    }

    private func save(kind: WildlifeKind?) {
        var note = model.notes[entry.id] ?? WildlifeNote()
        note.kind = kind
        note.notes = notes
        model.set(note, for: entry)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        dismiss()
    }
}
