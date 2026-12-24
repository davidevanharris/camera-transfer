import SwiftUI
import Observation

/// The Wildlife Log's life list: the ledger as this screen holds it, read and written off the main thread.
@MainActor
@Observable
final class WildlifeLifeListModel {
    enum Scope: String, CaseIterable, Identifiable {
        case allTime, theseDates
        var id: String { rawValue }
    }

    private(set) var file = WildlifeLifeListFile()
    private(set) var loaded = false
    var scope: Scope = .allTime
    var showAll = false
    @ObservationIgnored let store: WildlifeLifeListStore
    /// Changes made before the file was read, applied once it is.
    @ObservationIgnored private var pending: [(WildlifeLifeListFile) -> WildlifeLifeListFile] = []

    init(store: WildlifeLifeListStore = .shared, sample: WildlifeLifeListFile? = nil) {
        self.store = store
        if let sample {
            file = sample
            loaded = true
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let read = await store.load()
            var file = read
            for change in pending { file = change(file) }
            pending = []
            self.file = file
            loaded = true
            if file != read { store.save(file) }
        }
    }

    var ledger: [String: WildlifeFirst] { file.ledger }

    /// The entries shown and the person's notes: named entries recorded, names taken away removed.
    func reconcile(_ entries: [WildlifeEntry], notes: [String: WildlifeNote]) {
        apply { WildlifeLifeList.reconcile($0, entries: entries, notes: notes) }
    }

    /// One entry's note changed (also on Undo).
    func update(_ entry: WildlifeEntry, note: WildlifeNote?) {
        apply { WildlifeLifeList.updating($0, entry: entry, note: note) }
    }

    private func apply(_ change: @escaping (WildlifeLifeListFile) -> WildlifeLifeListFile) {
        guard loaded else {
            pending.append(change)
            return
        }
        let changed = change(file)
        guard changed != file else { return }
        file = changed
        if store !== WildlifeLifeListModel.sampleStore { store.save(changed) }
    }

    func badge(_ entry: WildlifeEntry) -> String? {
        WildlifeLifeList.badge(entryID: entry.id, ledger: file.ledger)
    }

    /// The Wildlife Log's life list: the ledger on this device, or in screenshot mode an empty one that is never
    /// read from or written to the device (the person's own list must not show in sample screens).
    static func forLog() -> WildlifeLifeListModel {
        SampleMode.isActive ? WildlifeLifeListModel(store: sampleStore, sample: WildlifeLifeListFile()) : WildlifeLifeListModel()
    }

    /// Screenshot mode: a store nothing is written to.
    static let sampleStore = WildlifeLifeListStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("WildlifeLifeListSample"))

    /// Screenshot mode only (invented): earlier named sightings, so the sample day shows a life list.
    static func sample(now: Date = Date()) -> WildlifeLifeListModel {
        let day: TimeInterval = 86_400
        let earlier = [
            WildlifeSighting(entryID: "e1", key: "species|Ardea herodias", name: "Great blue heron (Ardea herodias)",
                             date: now.addingTimeInterval(-120 * day), burstIDs: ["e1"], bestFrame: nil),
            WildlifeSighting(entryID: "e2", key: "species|Anas platyrhynchos", name: "Mallard (Anas platyrhynchos)",
                             date: now.addingTimeInterval(-90 * day), burstIDs: ["e2"], bestFrame: nil),
            WildlifeSighting(entryID: "e3", key: "species|Ardea herodias", name: "Great blue heron",
                             date: now.addingTimeInterval(-30 * day), burstIDs: ["e3"], bestFrame: nil)
        ]
        return WildlifeLifeListModel(store: sampleStore, sample: WildlifeLifeListFile(sightings: earlier))
    }
}

/// "First sighting", on a log row.
struct WildlifeFirstSightingBadge: View {
    var text = WildlifeLifeList.firstSightingBadge

    var body: some View {
        Label(text, systemImage: "sparkle")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, Spacing.s)
            .padding(.vertical, Spacing.xxs)
            .background(Color.accentColor.opacity(0.14), in: Capsule())
            .accessibilityIdentifier("wildlife.firstSighting")
    }
}

/// The Life List section of the Wildlife Log: all time or the dates shown, then the model's estimates nobody named
/// yet as "Probable".
struct WildlifeLifeListSection: View {
    @Bindable var lifeList: WildlifeLifeListModel
    let entries: [WildlifeEntry]
    let notes: [String: WildlifeNote]
    let range: BestPhotosRange

    private let collapsedCount = 8

    var body: some View {
        let dates: Range<Date>? = lifeList.scope == .theseDates && range.start < range.end ? range.start..<range.end : nil
        let rows = WildlifeLifeList.rows(lifeList.file, dates: dates)
        let probable = WildlifeLifeList.probable(entries, notes: notes, file: lifeList.file)
        let new = WildlifeLifeList.newSpecies(in: entries, ledger: lifeList.ledger)
        if lifeList.loaded, !rows.isEmpty || !probable.isEmpty || lifeList.scope == .theseDates || !lifeList.file.ledger.isEmpty {
            Section {
                Picker("Life list dates", selection: $lifeList.scope) {
                    Text("All Time").tag(WildlifeLifeListModel.Scope.allTime)
                    Text(range.label()).tag(WildlifeLifeListModel.Scope.theseDates)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("wildlife.lifeListScope")
                HStack {
                    Text(WildlifeLifeList.speciesLine(rows)).font(.subheadline.weight(.semibold))
                    Spacer()
                    if let line = WildlifeLifeList.newSpeciesLine(new.count) {
                        WildlifeFirstSightingBadge(text: line)
                            .accessibilityIdentifier("wildlife.newSpecies")
                    }
                }
                .accessibilityElement(children: .combine)
                if rows.isEmpty {
                    Text(lifeList.scope == .theseDates ? "No species named by you in these dates." : "Name a species in an entry to start your life list.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(lifeList.showAll ? rows : Array(rows.prefix(collapsedCount))) { row in
                    lifeRow(row, dates: dates)
                }
                if rows.count > collapsedCount {
                    Button(lifeList.showAll ? "Show Fewer" : "Show All \(rows.count.formatted())") { lifeList.showAll.toggle() }
                        .frame(minHeight: HitTarget.minimum)
                }
                if !probable.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Probable").font(.subheadline.weight(.semibold))
                        Text(WildlifeLog.summaryLine(probable)).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        Text("Estimates, not on your life list until you name them.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("wildlife.probable")
                }
            } header: {
                Text("Life List").sectionLabel()
            } footer: {
                Text("Only species you named count. A genus alone is listed but not counted as a species.")
            }
        }
    }

    private func lifeRow(_ row: WildlifeLifeRow, dates: Range<Date>?) -> some View {
        HStack(spacing: Spacing.m) {
            if let best = row.bestFrame, best.hasPrefix("P|") {
                AssetThumbnail(identifier: String(best.dropFirst(2)), side: 44)
            } else {
                Image(systemName: "binoculars")
                    .frame(width: 44, height: 44)
                    .background(Color.dsInset, in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).font(.subheadline.weight(.semibold))
                Text(row.detail()).font(.footnote).foregroundStyle(.secondary)
                if dates != nil, row.firstInDates, row.countsAsSpecies {
                    WildlifeFirstSightingBadge()
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: HitTarget.minimum)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("wildlife.lifeRow")
    }
}
