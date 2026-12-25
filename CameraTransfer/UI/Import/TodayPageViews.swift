import SwiftUI
import Photos

// The Today page's own rows on Import home (ImportHomeView keeps the import rows: unfinished imports,
// cards and cameras). The counts come from `TodayPageLoader`, read off the main thread by `TodayPageRefresh`
// when an import is recorded, a tab is switched, the screen appears again or the app comes back. Nothing
// here starts background work of its own.

/// Holds the Today page's data. Shared by the rows and `TodayPageRefresh`.
@MainActor
@Observable
final class TodayPageModel {
    static let shared = TodayPageModel()

    private(set) var data: TodayPageData = .empty
    @ObservationIgnored private var loadedKey: String?
    @ObservationIgnored private var requestedKey: String?
    @ObservationIgnored private var isSample = false

    /// Sample mode: fixed data, nothing read.
    func useSample(_ sample: TodayPageData) {
        isSample = true
        data = sample
    }

    func load(_ key: TodayCardModel.Key) async {
        guard !isSample else { return }
        guard key.active else {
            loadedKey = nil
            return
        }
        requestedKey = key.text
        guard key.text != loadedKey else { return }
        var loaded = await TodayPageLoader.load()
        loaded.numbers.favorites = await TodayPageModel.favoritesTakenToday()
        guard requestedKey == key.text else { return }
        loadedKey = key.text
        if data != loaded { data = loaded }
    }

    func forget() { loadedKey = nil }

    /// Favorites among the photos taken today: one count from Photos, Full access only (nil otherwise).
    nonisolated static func favoritesTakenToday(now: Date = Date()) async -> Int? {
        await Task.detached(priority: .utility) { () -> Int? in
            guard PhotoAccess.hasFullLibrary() else { return nil }
            let calendar = Calendar.current
            let start = calendar.startOfDay(for: now)
            let end = calendar.date(byAdding: .day, value: 1, to: start) ?? now
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "favorite == YES AND creationDate >= %@ AND creationDate < %@",
                                            start as NSDate, end as NSDate)
            options.includeAssetSourceTypes = [.typeUserLibrary]
            return PHAsset.fetchAssets(with: options).count
        }.value
    }
}

/// Reads the Today page's data again when it may have changed. On Import home's list (always present).
struct TodayPageRefresh: ViewModifier {
    let app: AppModel
    @Environment(\.scenePhase) private var scenePhase

    private var key: TodayCardModel.Key {
        let history = app.importer.history
        let text = [history.first?.id ?? "-", String(history.count), String(history.first?.imported ?? 0),
                    app.selectedTab.rawValue].joined(separator: "|")
        return TodayCardModel.Key(text: text, active: scenePhase == .active)
    }

    func body(content: Content) -> some View {
        content
            .task(id: key) { await TodayPageModel.shared.load(key) }
            .onDisappear { TodayPageModel.shared.forget() }
    }
}

/// One Needs You row: what is waiting, and one button that opens the screen that does it.
struct TodayNeedRowView: View {
    let row: TodayNeedRow
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.s))
            : AnyLayout(HStackLayout(spacing: Spacing.m))
        layout {
            HStack(spacing: Spacing.m) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(row.title).font(.body.weight(.semibold)).monospacedDigit()
                    Text(row.detail).font(.footnote).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            if !typeSize.isAccessibilitySize { Spacer(minLength: Spacing.s) }
            Button(row.button, action: open)
                .buttonStyle(.ds(.tinted, fullWidth: false, compact: true))
                .frame(minHeight: HitTarget.minimum)
                .accessibilityLabel("\(row.button): \(row.title)")
        }
        .padding(.vertical, Spacing.xxs)
    }

    private var symbol: String {
        switch row.kind {
        case .bursts: return "square.stack.3d.up"
        case .overnight: return "moon.stars"
        case .finish: return "checkmark.circle"
        }
    }
}

/// "Nothing needs you right now": the calm first row when nothing is waiting.
struct TodayAllClearRow: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            Image(systemName: "checkmark.circle")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(TodayPageWording.allClearTitle).font(.body.weight(.semibold))
                Text(TodayPageWording.allClearDetail).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .combine)
    }
}

/// Today's numbers in words: four figures side by side (two by two at large text sizes).
struct TodayNumbersRow: View {
    let numbers: TodayNumbers
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let items = figures
        let columns = Array(repeating: GridItem(.flexible(), spacing: Spacing.s, alignment: .leading),
                            count: typeSize.isAccessibilitySize ? 1 : (typeSize >= .xxLarge ? 2 : items.count))
        LazyVGrid(columns: columns, alignment: .leading, spacing: Spacing.m) {
            ForEach(items, id: \.label) { item in
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(item.value.formatted()).readout(.figure)
                    Text(item.label).sectionLabel()
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(item.value.formatted()) \(item.label.lowercased())")
            }
        }
        .padding(.vertical, Spacing.xs)
    }

    private var figures: [(label: String, value: Int)] {
        var result: [(label: String, value: Int)] = [("Imported", numbers.imported), ("Kept", numbers.kept), ("Rejected", numbers.rejected)]
        if let favorites = numbers.favorites { result.append(("Favorites", favorites)) }
        return result
    }
}

/// One Learn tip: its headline and finding; opens Learn.
struct TodayTipRow: View {
    let tip: TodayTip
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: Spacing.m) {
                Image(systemName: "lightbulb")
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(tip.title).font(.body.weight(.semibold))
                    Text(tip.finding).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .frame(minHeight: HitTarget.minimum)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens Learn")
    }
}

/// The way to Trips.
struct TodayTripsRowLabel: View {
    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: "calendar")
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(TripWording.title).font(.body.weight(.semibold))
                Text(TripWording.entrySubtitle).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: HitTarget.minimum)
        .accessibilityElement(children: .combine)
    }
}

/// Library Analysis while it runs, or once with new results: opens the results screen.
struct TodayLibraryAnalysisRow: View {
    let card: TodayLibraryAnalysis

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: "chart.bar.xaxis")
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(card.title).font(.body.weight(.semibold))
                Text(card.detail).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                if card.running, card.total > 0 {
                    ProgressView(value: min(1, Double(card.analysed) / Double(max(1, card.total))))
                        .tint(.accentColor)
                        .accessibilityHidden(true)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: HitTarget.minimum)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens Library Analysis")
    }
}
