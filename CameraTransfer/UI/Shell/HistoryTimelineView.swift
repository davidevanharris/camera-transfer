import SwiftUI
import Photos
import UIKit

/// Where the timeline's data comes from (the real stores, or sample data in screenshot mode).
struct HistoryTimelineData: Sendable {
    var loadEntries: @Sendable () -> [ImportHistoryEntry]
    /// Photos identifiers each entry added, by entry id.
    var loadIdentifiers: @Sendable ([ImportHistoryEntry]) -> [String: [String]]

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
        })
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

    var body: some View {
        let found = HistoryTimeline.search(HistoryTimeline.filter(entries, kind: kind), query: query)
        let days = HistoryTimeline.group(found)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.m, pinnedViews: []) {
                if !entries.isEmpty { chips }
                if !loaded {
                    StatusLabel(kind: .running, text: "Reading History")
                        .padding(.top, Spacing.xl)
                        .frame(maxWidth: .infinity)
                } else if entries.isEmpty {
                    EmptyStateView(symbol: "clock.arrow.circlepath", title: "Nothing yet",
                                   message: "Every import and Wi-Fi download shows up here, with where the photos went.") {
                        if let openImport {
                            Button("Import Photos", action: openImport).buttonStyle(.ds(.primary))
                        }
                    }
                } else if days.isEmpty {
                    EmptyStateView(symbol: "magnifyingglass", title: "Nothing matches",
                                   message: "Search by date (\u{201C}12 Dec\u{201D}), camera (\u{201C}GR IV\u{201D}) or album.") {
                        Button("Show Everything") { query = ""; kind = .all }.buttonStyle(.ds(.secondary))
                    }
                }
                ForEach(days) { day in
                    Text(HistoryTimeline.dayTitle(day.date))
                        .font(.title2.weight(.bold))
                        .padding(.top, Spacing.s)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(Array(day.entries.enumerated()), id: \.element.id) { index, entry in
                        NavigationLink {
                            HistoryEntryDetail(entry: entry, identifiers: identifiers[entry.id] ?? [])
                        } label: {
                            HistoryTimelineRow(entry: entry, identifiers: identifiers[entry.id] ?? [],
                                               isLast: index == day.entries.count - 1)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.bottom, Spacing.xxl)
            .frame(maxWidth: Spacing.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .background(Color.dsBackground)
        .searchable(text: $query, prompt: "Date, camera or album")
        .navigationTitle("History")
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
        let result = await Task.detached(priority: .userInitiated) { () -> ([ImportHistoryEntry], [String: [String]]) in
            let entries = data.loadEntries()
            return (entries, data.loadIdentifiers(entries))
        }.value
        entries = result.0
        identifiers = result.1
        loaded = true
    }
}

/// One import or Wi-Fi session: status on a timeline rail, then a card with title, meta line, sentence,
/// up to five thumbnails plus "+N", and where it went.
struct HistoryTimelineRow: View {
    let entry: ImportHistoryEntry
    let identifiers: [String]
    var isLast = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let kind = StatusWording.kind(for: entry)
        HStack(alignment: .top, spacing: Spacing.m) {
            VStack(spacing: Spacing.xs) {
                Image(systemName: kind.symbol)
                    .font(.title2)
                    .foregroundStyle(StatusStyle.color(kind))
                    .accessibilityHidden(true)
                if !isLast {
                    Rectangle().fill(Color.dsSeparator).frame(width: 2).frame(maxHeight: .infinity)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 28)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(entry.headline)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(HistoryTimeline.metaLine(entry))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = StatusWording.detail(for: entry) {
                    Text("\(kind.word) \u{00B7} \(detail)").font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HistoryThumbnailStrip(identifiers: identifiers, limit: typeSize.isAccessibilitySize ? 3 : 5)
                Label(HistoryTimeline.wentTo(entry), systemImage: "arrow.turn.down.right")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .padding(.bottom, Spacing.s)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HistoryTimeline.spokenSummary(entry, status: kind.word))
        .accessibilityAddTraits(.isButton)
    }
}

/// Up to `limit` thumbnails and "+N". Nothing when Photos can't be read (add-only access): the counts
/// say it, and empty placeholders would only suggest something is missing.
struct HistoryThumbnailStrip: View {
    let identifiers: [String]
    var limit = 5

    var body: some View {
        let readable = identifiers.contains { $0.hasPrefix("sample:") } || PhotosReadable.canRead
        if readable && !identifiers.isEmpty {
            HStack(spacing: Spacing.xs) {
                ForEach(identifiers.prefix(limit), id: \.self) { identifier in
                    HistoryThumbnail(identifier: identifier, side: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                if identifiers.count > limit {
                    Text("+\(identifiers.count - limit)")
                        .font(.subheadline.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 52, height: 52)
                        .background(Color.dsFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// One Photos item's thumbnail, read on this device only (never from iCloud). Sample identifiers
/// ("sample:3") draw generated images.
struct HistoryThumbnail: View {
    let identifier: String
    let side: CGFloat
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
        .frame(width: side, height: side)
        .clipped()
        .task(id: identifier) { image = await HistoryThumbnail.load(identifier, side: side) }
    }

    @MainActor
    static func load(_ identifier: String, side: CGFloat) async -> UIImage? {
        if identifier.hasPrefix("sample:"), let index = Int(identifier.dropFirst("sample:".count)) {
            return SampleImages.image(index: index, size: CGSize(width: side * 2, height: side * 2))
        }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else { return nil }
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
    @State private var ordered: [String]?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    StatusLabel(kind: StatusWording.kind(for: entry),
                                text: StatusWording.detail(for: entry).map { "\(StatusWording.kind(for: entry).word) \u{00B7} \($0)" },
                                font: .headline)
                    Text(entry.headline).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    Text(HistoryTimeline.countsLine(entry)).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Label(HistoryTimeline.wentTo(entry), systemImage: "arrow.turn.down.right")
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
                if let ordered {
                    if ordered.isEmpty {
                        Footnote(PhotosReadable.canRead
                                 ? "No items of this session are in Photos on this device."
                                 : "With Add only access, this app can't show what is in Photos. Full library access (Settings › Saving to Photos) shows the items here.")
                            .padding(.horizontal, Spacing.screen)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 120 : 90), spacing: 2)], spacing: 2) {
                            ForEach(ordered, id: \.self) { identifier in
                                HistoryThumbnail(identifier: identifier, side: 120)
                                    .frame(maxWidth: .infinity)
                                    .aspectRatio(1, contentMode: .fill)
                                    .clipped()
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
        .task { ordered = HistoryEntryDetail.photosOrder(identifiers) }
    }

    /// Identifiers sorted as Photos shows them (capture date); sample ones keep their order. Items not
    /// in Photos (or not readable) are left out.
    @MainActor
    static func photosOrder(_ identifiers: [String]) -> [String] {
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
