import SwiftUI
import Photos
import UIKit

/// Where the timeline's data comes from (the real stores, or sample data in screenshot mode).
struct HistoryTimelineData: Sendable {
    var loadEntries: @Sendable () -> [ImportHistoryEntry]
    /// Photos identifiers each entry added, by entry id.
    var loadIdentifiers: @Sendable ([ImportHistoryEntry]) -> [String: [String]]
    /// Entries in the history file this build cannot read.
    var loadUnreadable: @Sendable () -> Int = { 0 }

    static let live = HistoryTimelineData(
        loadEntries: { ImportHistoryStore.shared.entries() },
        loadIdentifiers: { entries in
            let ledger = ImportLedger.shared.entries().compactMap { entry -> (date: Date, identifier: String)? in
                guard entry.destination == .photos, let id = entry.assetIdentifier else { return nil }
                return (entry.importedAt, id)
            }
            let links = PhotoLinkStore.shared.allLinks().map { (date: $0.addedAt, identifier: $0.localIdentifier) }
            var result: [String: [String]] = [:]
            for entry in entries {
                result[entry.id] = HistoryTimeline.assetIdentifiers(for: entry, ledger: ledger, links: links)
            }
            return result
        },
        loadUnreadable: { ImportHistoryStore.shared.unreadableCount() })
}

/// History as a day-grouped timeline: imports and Wi-Fi sessions with thumbnails, source, counts, where
/// they went and their status. Read-only; a tap shows the items in Photos order.
struct HistoryTimelineView: View {
    var data: HistoryTimelineData = .live
    /// The empty state's one action (U15).
    var openImport: (() -> Void)? = nil
    @State private var entries: [ImportHistoryEntry] = []
    @State private var identifiers: [String: [String]] = [:]
    @State private var query = ""
    @State private var kind = HistoryTimeline.Kind.all
    @State private var loaded = false
    @State private var unreadable = 0

    var body: some View {
        let found = HistoryTimeline.search(HistoryTimeline.filter(entries, kind: kind), query: query)
        let days = HistoryTimeline.group(found)
        List {
            if !entries.isEmpty {
                Section { chips }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
            if !loaded {
                StatusLabel(kind: .running, text: "Reading History")
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            } else if entries.isEmpty {
                EmptyStateView(symbol: "clock.arrow.circlepath", title: "Nothing Yet",
                               message: "Every import and Wi-Fi download shows up here, with where the photos went.") {
                    if let openImport {
                        Button("Go to Import", action: openImport).buttonStyle(.ds(.primary))
                    }
                }
                .listRowBackground(Color.clear)
            } else if days.isEmpty {
                EmptyStateView(symbol: "magnifyingglass", title: "No Matches",
                               message: "Search by date (\u{201C}12 Dec\u{201D}), camera (\u{201C}GR IV\u{201D}) or album.") {
                    Button("Show All") { query = ""; kind = .all }.buttonStyle(.ds(.secondary))
                }
                .listRowBackground(Color.clear)
            }
            if let note = HistoryTimeline.unreadableNote(unreadable) {
                Section {
                    Label(note, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(days) { day in
                Section {
                    ForEach(day.entries) { entry in
                        NavigationLink {
                            HistoryEntryDetail(entry: entry, identifiers: identifiers[entry.id] ?? [])
                        } label: {
                            HistoryTimelineRow(entry: entry, identifiers: identifiers[entry.id] ?? [])
                        }
                    }
                } header: {
                    Text(HistoryTimeline.dayTitle(day.date))
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .textCase(nil)
                        .accessibilityAddTraits(.isHeader)
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $query, prompt: "Date, camera or album")
        .navigationTitle("Import History")
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .refreshable { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: .importHistoryChanged)) { _ in
            Task { await reload() }
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.s) {
                ForEach(HistoryTimeline.Kind.allCases, id: \.self) { option in
                    let isOn = option == kind
                    Button { kind = option } label: {
                        Text(option.title)
                            .font(.subheadline.weight(isOn ? .semibold : .regular))
                            .padding(.horizontal, Spacing.l)
                            .frame(minHeight: HitTarget.minimum)
                            .foregroundStyle(isOn ? Color(uiColor: .systemBackground) : Color.primary)
                            .background(isOn ? Color.primary : Color.dsFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
    }

    private func reload() async {
        let data = self.data
        let result = await Task.detached(priority: .userInitiated) { () -> ([ImportHistoryEntry], [String: [String]], Int) in
            let entries = data.loadEntries()
            return (entries, data.loadIdentifiers(entries), data.loadUnreadable())
        }.value
        entries = result.0
        identifiers = result.1
        unreadable = result.2
        loaded = true
    }
}

/// One import or Wi-Fi session in the grouped list: status icon and word, what happened, time and
/// source, a sentence when it needs one, up to five thumbnails plus "+N", and where it went.
struct HistoryTimelineRow: View {
    let entry: ImportHistoryEntry
    let identifiers: [String]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let kind = StatusWording.kind(for: entry)
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: kind.symbol)
                    .foregroundStyle(StatusStyle.color(kind))
                Text(kind.word)
            }
            .font(.footnote.weight(.semibold))
            Text(entry.headlineUnderStatus)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Text(HistoryTimeline.metaLine(entry))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let detail = StatusWording.detail(for: entry) {
                Text(detail).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HistoryThumbnailStrip(identifiers: identifiers, total: entry.imported, limit: typeSize.isAccessibilitySize ? 2 : 5)
            Label("Went to \(HistoryTimeline.wentTo(entry))", systemImage: "arrow.turn.down.right")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HistoryTimeline.spokenSummary(entry, status: kind.word))
    }
}

/// Up to `limit` thumbnails and "+N". Nothing when Photos can't be read (add-only access): the counts
/// say it, and empty placeholders would only suggest something is missing. Never wider than the row:
/// fewer thumbnails when five do not fit (a small iPhone, large text).
struct HistoryThumbnailStrip: View {
    let identifiers: [String]
    /// How many items the session added (the "+N" counts these, not only the thumbnails found).
    var total = 0
    var limit = 5

    var body: some View {
        let readable = identifiers.contains { $0.hasPrefix("sample:") } || PhotosReadable.canRead
        if readable && !identifiers.isEmpty {
            ViewThatFits(in: .horizontal) {
                strip(limit: min(limit, 5))
                strip(limit: min(limit, 4))
                strip(limit: min(limit, 3))
                strip(limit: min(limit, 2))
                strip(limit: 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHidden(true)
        }
    }

    private func strip(limit: Int) -> some View {
        HStack(spacing: Spacing.xs) {
            ForEach(identifiers.prefix(limit), id: \.self) { identifier in
                HistoryThumbnail(identifier: identifier, side: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            let shown = min(limit, identifiers.count)
            if let more = HistoryTimeline.moreCount(shown: shown, identifiers: identifiers.count, total: total) {
                Text("+\(more.formatted())")
                    .font(.subheadline.weight(.medium).monospaced())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 2)
                    .foregroundStyle(.secondary)
                    .frame(width: 52, height: 52)
                    .background(Color.dsFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .fixedSize()
    }
}

/// One Photos item's thumbnail, read on this device only (never from iCloud). Sample identifiers
/// ("sample:3") draw generated images.
struct HistoryThumbnail: View {
    let identifier: String
    let side: CGFloat
    /// Fills the space it is given (a grid cell) instead of a fixed `side`; `side` then only sets the
    /// size of the image read.
    var fills = false
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.dsFill
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(.tertiary)
            }
        }
        .frame(width: fills ? nil : side, height: fills ? nil : side)
        .frame(maxWidth: fills ? .infinity : nil, maxHeight: fills ? .infinity : nil)
        .clipped()
        .task(id: identifier) { image = await HistoryThumbnail.load(identifier, side: side) }
    }

    @MainActor
    static func load(_ identifier: String, side: CGFloat) async -> UIImage? {
        if identifier.hasPrefix("sample:"), let index = Int(identifier.dropFirst("sample:".count)) {
            return SampleImages.image(index: index, size: CGSize(width: side * 2, height: side * 2))
        }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        // The asset comes from one batched fetch off the main thread (one per screen of cells, not one per
        // cell on the main thread).
        guard status == .authorized || status == .limited,
              let asset = await HistoryPhotoAssets.fetcher.value(for: identifier) else { return nil }
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        let scale = UIScreen.main.scale
        let target = CGSize(width: side * scale, height: side * scale)
        return await withCheckedContinuation { continuation in
            var resumed = false
            PHImageManager.default().requestImage(for: asset, targetSize: target, contentMode: .aspectFill, options: options) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                guard !resumed, !degraded || image == nil else { return }
                resumed = true
                continuation.resume(returning: image)
            }
        }
    }
}

/// A session's items in Photos order (by capture date), with its summary on top.
struct HistoryEntryDetail: View {
    let entry: ImportHistoryEntry
    let identifiers: [String]
    /// Where the entry's capture-time and location changes are read from (screenshot mode passes its own).
    var changeStore: MetadataChangeStore = .shared
    @State private var ordered: [String]?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    StatusLabel(kind: StatusWording.kind(for: entry),
                                text: StatusWording.detail(for: entry).map { "\(StatusWording.kind(for: entry).word) \u{00B7} \($0)" },
                                font: .headline)
                    Text(entry.headlineUnderStatus).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    if let extra = HistoryTimeline.extraCounts(entry) {
                        Text(extra).font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Label("Went to \(HistoryTimeline.wentTo(entry))", systemImage: "arrow.turn.down.right")
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(entry.startedAt.formatted(date: .abbreviated, time: .shortened)) \u{2013} \(entry.endedAt.formatted(date: .omitted, time: .shortened))")
                        .font(.footnote).foregroundStyle(.secondary)
                    NavigationLink {
                        ImportReportView(entry: entry, onResume: nil)
                    } label: {
                        Label("Full Report", systemImage: "doc.text")
                            .frame(minHeight: HitTarget.minimum)
                    }
                }
                .padding(.horizontal, Spacing.screen)
                HistoryMetadataChangesSection(entry: entry, store: changeStore)
                if let ordered {
                    if ordered.isEmpty {
                        Footnote(PhotosReadable.canRead
                                 ? "No items of this session are in Photos on this device."
                                 : "With \"Add to Photos only\", this app can't show what is in Photos. Full access to Photos (Settings › Photos Access & Saving) shows the items here.")
                            .padding(.horizontal, Spacing.screen)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 120 : 90), spacing: 2)], spacing: 2) {
                            ForEach(ordered, id: \.self) { identifier in
                                // Square cells of one width: the thumbnail fills its cell (a fixed 120 pt
                                // thumbnail in a narrower cell made the columns uneven).
                                Color.clear
                                    .aspectRatio(1, contentMode: .fit)
                                    .overlay { HistoryThumbnail(identifier: identifier, side: 120, fills: true) }
                                    .clipped()
                                    .accessibilityElement()
                                    .accessibilityLabel("Photo")
                            }
                        }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, Spacing.m)
        }
        .navigationTitle(entry.sourceName)
        .navigationBarTitleDisplayMode(.inline)
        // Off the main thread: a fetch and sort of a few thousand photos held the screen.
        .task {
            let identifiers = identifiers
            ordered = await Task.detached(priority: .userInitiated) { HistoryEntryDetail.photosOrder(identifiers) }.value
        }
    }

    /// Identifiers sorted as Photos shows them (capture date); sample ones keep their order. Items not
    /// in Photos (or not readable) are left out.
    nonisolated static func photosOrder(_ identifiers: [String]) -> [String] {
        let samples = identifiers.filter { $0.hasPrefix("sample:") }
        if !samples.isEmpty { return samples }
        guard PhotosReadable.canRead, !identifiers.isEmpty else { return [] }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let result = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: options)
        var ordered: [String] = []
        result.enumerateObjects { asset, _, _ in ordered.append(asset.localIdentifier) }
        return ordered
    }
}

enum PhotosReadable {
    static var canRead: Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return status == .authorized || status == .limited
    }
}
