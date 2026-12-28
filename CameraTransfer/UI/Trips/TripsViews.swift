import SwiftUI

// Trips: a timeline of trips, each split into days that say in words what is done. A view over the app's
// records (Core/Trips), never the app's only structure: Import and Cull stay where they are. Reached from
// the Today page and from In This App.

@MainActor
@Observable
final class TripsModel {
    private(set) var snapshot = TripsSnapshot()
    private(set) var edits = TripEdits()
    private(set) var loaded = false
    @ObservationIgnored private var editsLoaded = false
    let isSample: Bool
    @ObservationIgnored private let store: TripEditsStore
    private static let writer = DispatchQueue(label: "trips.edits.save", qos: .utility)

    init(store: TripEditsStore = .shared) {
        self.store = store
        isSample = false
    }

    /// Sample mode: synthetic days, edits kept in memory only.
    init(sample: TripsSnapshot) {
        store = TripEditsStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("TripsSample"))
        snapshot = sample
        loaded = true
        isSample = true
    }

    var trips: [Trip] { TripGrouping.group(snapshot.days, edits: edits) }

    func trip(containing day: BestDayKey) -> Trip? {
        trips.first { trip in trip.days.contains { $0.day == day } }
    }

    func load() async {
        guard !isSample else { return }
        let store = self.store
        // The edits are read once: after that the model holds the newest (a save may still be on its way to
        // disk, and reading the file again could bring back an older version).
        if !editsLoaded {
            edits = await Task.detached(priority: .utility) { store.load() }.value
            editsLoaded = true
        }
        snapshot = await TripsLoader.load()
        loaded = true
    }

    func rename(_ trip: Trip, to text: String) { change { $0.rename(trip, to: text) } }

    func merge(_ trip: Trip) {
        guard let previous = TripGrouping.previous(of: trip, in: trips) else { return }
        change { $0.merge(trip, intoPrevious: previous) }
    }

    func split(_ trip: Trip, before day: BestDayKey) { change { $0.split(trip, before: day) } }

    private func change(_ edit: (inout TripEdits) -> Void) {
        var copy = edits
        edit(&copy)
        guard copy != edits else { return }
        edits = copy
        guard !isSample else { return }
        let store = self.store
        TripsModel.writer.async { store.save(copy) }
    }
}

struct TripsView: View {
    var app: AppModel?
    @State private var model: TripsModel
    @State private var expanded: Set<String> = []
    @State private var expandedDecided = false
    @State private var renaming: Trip?
    @State private var newName = ""
    @State private var albumTrip: Trip?

    init(app: AppModel?, model: TripsModel? = nil) {
        self.app = app
        _model = State(initialValue: model ?? TripsModel())
    }

    var body: some View {
        let trips = model.trips
        let year = TripAlbumNaming.year(of: Date())
        List {
            if model.loaded && !model.snapshot.usesPhotosLibrary {
                Section {
                    Label(TripWording.appRecordsOnly, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if !model.loaded {
                Section {
                    HStack(spacing: Spacing.s) {
                        ProgressView()
                        Text("Reading your photos\u{2026}").foregroundStyle(.secondary)
                    }
                    .frame(minHeight: HitTarget.minimum)
                }
            } else if trips.isEmpty {
                Section {
                    Text(TripWording.empty).foregroundStyle(.secondary)
                }
            }
            ForEach(trips) { trip in
                Section {
                    DisclosureGroup(isExpanded: binding(trip.id)) {
                        ForEach(trip.days.reversed(), id: \.day) { facts in
                            NavigationLink {
                                TripDayView(app: app, model: model, day: facts.day)
                            } label: {
                                TripDayRow(facts: facts, currentYear: year)
                            }
                            .contextMenu {
                                if facts.day != trip.start {
                                    Button(TripWording.splitHere, systemImage: "scissors") { model.split(trip, before: facts.day) }
                                }
                            }
                        }
                    } label: {
                        TripHeader(trip: trip, currentYear: year)
                    }
                    .contextMenu { tripActions(trip, in: trips) }
                    Menu {
                        tripActions(trip, in: trips)
                    } label: {
                        Label("Trip Options", systemImage: "ellipsis.circle")
                            .font(.subheadline)
                            .frame(minHeight: HitTarget.minimum)
                    }
                    .accessibilityLabel("Options for \(trip.title(currentYear: year))")
                }
            }
            if model.loaded && !trips.isEmpty {
                Section {
                } footer: {
                    Text(TripWording.groupingNote)
                }
            }
        }
        .navigationTitle(TripWording.title)
        .task {
            await model.load()
            decideExpanded()
        }
        .onAppear { decideExpanded() }
        .alert(TripWording.rename, isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Trip name", text: $newName)
            Button("Save") {
                if let trip = renaming { model.rename(trip, to: newName) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("Leave it empty to name the trip by its dates.")
        }
        .sheet(item: $albumTrip) { trip in
            NavigationStack { TripAlbumLoader(trip: trip) }
        }
    }

    @ViewBuilder
    private func tripActions(_ trip: Trip, in trips: [Trip]) -> some View {
        Button(TripWording.rename, systemImage: "pencil") {
            newName = trip.name ?? ""
            renaming = trip
        }
        if TripGrouping.previous(of: trip, in: trips) != nil {
            Button(TripWording.mergeEarlier, systemImage: "arrow.down.to.line") { model.merge(trip) }
        }
        if PhotoAccess.hasFullLibrary() && !model.isSample {
            Button(TripWording.saveAlbum, systemImage: "rectangle.stack.badge.plus") { albumTrip = trip }
        }
    }

    private func binding(_ id: String) -> Binding<Bool> {
        Binding(get: { expanded.contains(id) },
                set: { open in if open { expanded.insert(id) } else { expanded.remove(id) } })
    }

    /// The newest trip starts open, once.
    private func decideExpanded() {
        guard !expandedDecided, model.loaded, let first = model.trips.first else { return }
        expandedDecided = true
        expanded.insert(first.id)
    }
}

/// A trip's heading: its name or dates, and what it holds in words.
struct TripHeader: View {
    let trip: Trip
    let currentYear: Int

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(trip.title(currentYear: currentYear)).font(.headline)
            Text(TripWording.tripLine(trip)).font(.footnote).foregroundStyle(.secondary).monospaced()
        }
        .padding(.vertical, Spacing.xxs)
        .frame(minHeight: HitTarget.minimum, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A day of a trip: the day, what is done in words, and a strip of a few photos.
struct TripDayRow: View {
    let facts: TripDayFacts
    let currentYear: Int

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(TripWording.dayTitle(facts.day, currentYear: currentYear)).font(.body.weight(.semibold))
            let line = TripWording.dayLine(facts)
            if !line.isEmpty {
                Text(line).font(.footnote).foregroundStyle(.secondary).monospaced()
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !facts.thumbnails.isEmpty {
                TripThumbStrip(identifiers: Array(facts.thumbnails.prefix(4)), height: 52)
            }
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TripWording.dayAccessibility(facts, currentYear: currentYear))
    }
}

/// A few small thumbnails side by side (Photos thumbnails only, never the full image).
struct TripThumbStrip: View {
    let identifiers: [String]
    let height: CGFloat

    var body: some View {
        HStack(spacing: 2) {
            ForEach(identifiers, id: \.self) { identifier in
                TripThumb(identifier: identifier)
                    .frame(height: height)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.thumbnail, style: .continuous))
            }
        }
        .accessibilityHidden(true)
    }
}

struct TripThumb: View {
    let identifier: String

    var body: some View {
        if identifier.hasPrefix(TripsSamples.prefix), let index = Int(identifier.dropFirst(TripsSamples.prefix.count)) {
            Color.dsFill
                .overlay { Image(uiImage: SampleImages.image(index: index, size: CGSize(width: 160, height: 120))).resizable().scaledToFill() }
                .frame(maxWidth: .infinity)
                .clipped()
        } else {
            ImportAssetThumb(identifier: identifier)
        }
    }
}

/// One day of a trip: what is done, and the ways on: review its bursts, its best photos, the trip album.
struct TripDayView: View {
    var app: AppModel?
    let model: TripsModel
    let day: BestDayKey
    @State private var showsBest = false
    @State private var albumTrip: Trip?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let year = TripAlbumNaming.year(of: Date())
        let trip = model.trip(containing: day)
        let facts = trip?.days.first { $0.day == day } ?? TripDayFacts(day: day)
        let canRead = model.isSample || CullPhotosAccess.level.canRead
        List {
            Section {
                if !facts.thumbnails.isEmpty {
                    TripThumbStrip(identifiers: Array(facts.thumbnails.prefix(TripDayFacts.maxThumbnails)), height: 84)
                        .listRowInsets(EdgeInsets(top: Spacing.s, leading: Spacing.l, bottom: Spacing.s, trailing: Spacing.l))
                }
                let line = TripWording.dayLine(facts)
                Text(line.isEmpty ? "Nothing recorded for this day." : line)
                    .readout()
                    .fixedSize(horizontal: false, vertical: true)
                if let trip {
                    Text("Part of \(trip.title(currentYear: year))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Button {
                    app?.openCull(day: day.date(calendar: .current))
                } label: {
                    actionLabel(TripWording.reviewBursts, "square.stack.3d.up",
                                facts.burstsToReview > 0 ? TripWording.count(facts.burstsToReview, "burst", .current) + " to review" : "Cull this day\u{2019}s photos in Photos")
                }
                .disabled(!canRead || app == nil)
                Button {
                    showsBest = true
                } label: {
                    actionLabel(TripWording.bestPhotos, "sparkles", facts.bestPicks > 0 ? "Best picked" : "Best not picked yet")
                }
                .disabled(!canRead || model.isSample)
                if let trip {
                    Button {
                        albumTrip = trip
                    } label: {
                        actionLabel(TripWording.saveAlbum, "rectangle.stack.badge.plus", "One album with the whole trip")
                    }
                    .disabled(!PhotoAccess.hasFullLibrary() || model.isSample)
                }
            } footer: {
                if !canRead { Text(TripWording.noPhotosAccess) }
            }
            if let trip {
                Section {
                    if trip.start != day {
                        Button {
                            model.split(trip, before: day)
                        } label: {
                            actionLabel(TripWording.splitHere, "scissors", "This day and the ones after become their own trip")
                        }
                    } else if TripGrouping.previous(of: trip, in: model.trips) != nil {
                        Button {
                            model.merge(trip)
                        } label: {
                            actionLabel(TripWording.mergeEarlier, "arrow.down.to.line", "Join this trip to the one before it")
                        }
                    }
                }
            }
        }
        .navigationTitle(TripWording.dayTitle(day, currentYear: year))
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showsBest) {
            BestPhotosView(onClose: { showsBest = false }, range: TripDayRange.range(day))
        }
        .sheet(item: $albumTrip) { trip in
            NavigationStack { TripAlbumLoader(trip: trip) }
        }
    }

    private func actionLabel(_ title: String, _ symbol: String, _ detail: String) -> some View {
        TripActionLabel(title: title, symbol: symbol, detail: detail)
    }
}

/// An action row of a trip day: amber symbol, a title in the primary colour and a grey line under it (inside a
/// button the hierarchical styles would take the amber tint). Dimmed while the button cannot be used.
struct TripActionLabel: View {
    let title: String
    let symbol: String
    let detail: String
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Color.accentColor).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title).font(.body).foregroundStyle(Color.primary)
                Text(detail).font(.footnote).foregroundStyle(Color.dsSecondaryLabel)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .opacity(isEnabled ? 1 : 0.45)
        .frame(minHeight: HitTarget.minimum)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Best Photos' dates for one day of the phone's calendar (the end is the next midnight).
enum TripDayRange {
    static func range(_ day: BestDayKey, calendar: Calendar = .current) -> BestPhotosRange {
        let start = day.date(calendar: calendar)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return BestPhotosRange(start: start, end: end)
    }
}

/// Reads the trip's photos (identifiers and dates only, off the main thread), then shows the trip album
/// sheet of the Import done card, which writes nothing until its button is tapped.
struct TripAlbumLoader: View {
    let trip: Trip
    @State private var candidates: [AlbumCandidate]?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let candidates, !candidates.isEmpty {
                TripAlbumSheet(candidates: candidates)
            } else if candidates != nil {
                Text("No photos of these days were found in Photos.")
                    .foregroundStyle(.secondary)
                    .padding(Spacing.screen)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { CloseButton { dismiss() } }
                    }
            } else {
                ProgressView()
            }
        }
        .task {
            guard candidates == nil, let start = trip.start, let end = trip.end else { return }
            candidates = await Task.detached(priority: .userInitiated) {
                TripsLibraryReader.albumCandidates(start: start, end: end)
            }.value
        }
    }
}
