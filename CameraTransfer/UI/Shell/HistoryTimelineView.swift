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

/// Import History as a day-grouped timeline: imports and Wi-Fi sessions with thumbnails, source,
/// counts, where they went and their status. Read-only; a tap shows the items in Photos order.
struct HistoryTimelineView: View {
    var data: HistoryTimelineData = .live
    /// The empty state's one action (U15).
    var openImport: (() -> Void)? = nil
    @State private var entries: [ImportHistoryEntry] = []
    @State private var identifiers: [String: [String]] = [:]
    @State private var query = ""
    @State private var loaded = false

    var body: some View {
        let found = HistoryTimeline.search(entries, query: query)
        let days = HistoryTimeline.group(found)
        List {
            if loaded && entries.isEmpty {
                EmptyStateView(symbol: "clock.arrow.circlepath", title: "No imports yet",
                               message: "Card imports and Wi-Fi downloads appear here, by day.") {
                    if let openImport {
                        Button("Import Photos", action: openImport).buttonStyle(.ds(.primary))
                    }
                }
                .listRowBackground(Color.clear)
            } else if loaded && days.isEmpty {
                EmptyStateView(symbol: "magnifyingglass", title: "Nothing matches \u{201C}\(query)\u{201D}",
                               message: "Search by date (\u{201C}12 Dec\u{201D}), camera (\u{201C}GR IV\u{201D}) or album.") {
                    Button("Clear Search") { query = "" }.buttonStyle(.ds(.secondary))
                }
                .listRowBackground(Color.clear)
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
                        .font(.subheadline.weight(.semibold))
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

/// One import or Wi-Fi session on the timeline.
struct HistoryTimelineRow: View {
    let entry: ImportHistoryEntry
    let identifiers: [String]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.s))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Spacing.m))
        layout {
            HistoryThumbnailStack(entry: entry, identifiers: identifiers)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Text(entry.sourceName)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text(entry.endedAt.formatted(date: .omitted, time: .shortened))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                StatusLabel(kind: StatusWording.kind(for: entry), text: statusText)
                Text(HistoryTimeline.countsLine(entry))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Label(HistoryTimeline.wentTo(entry), systemImage: "arrow.turn.down.right")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    private var statusText: String {
        let kind = StatusWording.kind(for: entry)
        if let detail = StatusWording.detail(for: entry) { return "\(kind.word) \u{00B7} \(detail)" }
        return kind.word
    }
}

/// Up to three overlapping thumbnails of what the session added, or the source's symbol.
struct HistoryThumbnailStack: View {
    let entry: ImportHistoryEntry
    let identifiers: [String]

    var body: some View {
        ZStack(alignment: .topLeading) {
            if identifiers.isEmpty {
                RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                    .fill(Color.dsFill)
                    .frame(width: 56, height: 56)
                    .overlay {
                        Image(systemName: entry.isWireless ? "wifi" : "sdcard")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
            } else {
                ForEach(Array(identifiers.prefix(3).enumerated().reversed()), id: \.offset) { index, identifier in
                    HistoryThumbnail(identifier: identifier, side: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.dsSurface, lineWidth: 2))
                        .offset(x: CGFloat(index) * 5, y: CGFloat(index) * 4)
                }
            }
        }
        .frame(width: 60, height: 60, alignment: .topLeading)
        .accessibilityHidden(true)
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
                                 : "With Add only access, this app can't show what is in Photos. Full library access (Settings › Photos Access) shows the items here.")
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
