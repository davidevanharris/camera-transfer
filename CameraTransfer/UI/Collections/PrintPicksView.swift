import SwiftUI
import Photos
import Observation
import UniformTypeIdentifiers

/// A Photos thumbnail by local identifier (never from the network).
struct AssetThumbnail: View {
    let identifier: String
    var side: CGFloat = 64
    var contentMode: ContentMode = .fill
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else {
                Color.secondary.opacity(0.15)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: identifier) { image = await Self.load(identifier, side: side) }
        .accessibilityHidden(true)
    }

    static func load(_ identifier: String, side: CGFloat) async -> UIImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        let scale = await MainActor.run { UITraitCollection.current.displayScale }
        return await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
            var resumed = false
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side * scale, height: side * scale),
                                                  contentMode: .aspectFill, options: options) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                guard !resumed, !degraded || image == nil else { return }
                resumed = true
                continuation.resume(returning: image)
            }
        }
    }
}

/// Print Picks (42).
@MainActor
@Observable
final class PrintPicksModel {
    let session: CullSessionModel
    let metric = Locale.current.measurementSystem != .us
    var size: PrintSize
    private(set) var identifiers: [String] = []
    private(set) var sourceLine = ""
    private(set) var loaded = false
    var selected: Set<String> = []
    @ObservationIgnored private var assets: [String: PHAsset] = [:]
    @ObservationIgnored private var sources: [String: PrintSource] = [:]
    @ObservationIgnored private var initialSelectionDone = false

    init() {
        session = CullSessionModel()
        session.forceShowSingles = true
        session.skipCameraChooser = true
        let sizes = PrintSize.sizes(metric: Locale.current.measurementSystem != .us)
        size = sizes[2]
    }

    var sizes: [PrintSize] { PrintSize.sizes(metric: metric) }
    var isAnalyzing: Bool { session.isRunning }

    /// The newest kept photos looked at (each is analysed, so the list stays a size a phone handles).
    nonisolated static let keptLimit = 300
    @ObservationIgnored private var loading = false

    /// Kept photos in Photos (decisions in this app), newest first and at most `keptLimit`; Favorites
    /// when nothing is kept. Photos is read off the main thread.
    func load() async {
        guard !loading, !loaded else { return }
        loading = true
        defer { loading = false }
        let kept = CullDecisionStore.shared.snapshot().filter { $0.value == .keep && $0.key.hasPrefix("P|") }.map { String($0.key.dropFirst(2)) }
        let found = await Task.detached(priority: .userInitiated) { Self.read(kept: kept) }.value
        if found.fromFavorites {
            sourceLine = found.ids.isEmpty ? "" : "From your \(found.ids.count) Favorites (no kept photos yet)."
        } else {
            sourceLine = found.keptTotal > found.ids.count
                ? "From your newest \(found.ids.count) of \(found.keptTotal) kept photos."
                : "From your \(found.ids.count) kept photos."
        }
        identifiers = found.ids
        var map: [String: PHAsset] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: found.ids, options: nil).enumerateObjects { asset, _, _ in map[asset.localIdentifier] = asset }
        assets = map
        sources = found.sources
        loaded = true
        if !found.ids.isEmpty {
            session.start(PhotosCullSource(scope: .assets(found.ids, title: "Print Picks"), excludeFavorites: false, allowNetwork: false))
        }
    }

    private struct Found: Sendable {
        var ids: [String] = []
        var keptTotal = 0
        var fromFavorites = false
        var sources: [String: PrintSource] = [:]
    }

    /// The photos to look at and what each print would be made from (PhotoKit; any thread).
    nonisolated private static func read(kept: [String]) -> Found {
        var found = Found()
        var images: [PHAsset] = []
        if !kept.isEmpty {
            PHAsset.fetchAssets(withLocalIdentifiers: kept, options: nil).enumerateObjects { asset, _, _ in
                if asset.mediaType == .image { images.append(asset) }
            }
        }
        found.keptTotal = images.count
        images = Self.newest(images.map { ($0, $0.creationDate) }, limit: keptLimit).map(\.0)
        if images.isEmpty {
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "favorite == YES AND mediaType == %d", PHAssetMediaType.image.rawValue)
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = 200
            PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in ids.append(asset.localIdentifier) }
            sourceLine = ids.isEmpty ? "" : "From your \(ids.count) Favorites (no kept photos yet)."
        } else {
        found.ids = images.map(\.localIdentifier)
        for asset in images { found.sources[asset.localIdentifier] = source(asset) }
        return found
    }

    /// The newest `limit` items, newest first (undated last).
    nonisolated static func newest<T>(_ items: [(T, Date?)], limit: Int) -> [(T, Date?)] {
        Array(items.sorted { ($0.1 ?? .distantPast) > ($1.1 ?? .distantPast) }.prefix(limit))
            sourceLine = "From your \(ids.count) kept photos."
        }
        identifiers = ids
        var map: [String: PHAsset] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in map[asset.localIdentifier] = asset }
        assets = map
        for id in ids { sources[id] = Self.source(map[id]) }
        loaded = true
        if !ids.isEmpty {
            session.start(PhotosCullSource(scope: .assets(ids, title: "Print Picks"), excludeFavorites: false, allowNetwork: false))
        }
    }

    nonisolated static func source(_ asset: PHAsset?) -> PrintSource {
        guard let asset else { return .jpeg }
        let resources = PHAssetResource.assetResources(for: asset)
        if resources.contains(where: { $0.type == .alternatePhoto }) { return .jpeg }
        if let main = resources.first(where: { $0.type == .photo }), let type = UTType(main.uniformTypeIdentifier), type.conforms(to: .rawImage) {
            return .raw
        }
        return .jpeg
    }

    func facts(_ id: String) -> PrintFacts {
        let asset = assets[id]
        let cid = CullContentID.photosAsset(id)
        var sharpness = PrintSharpness.notMeasured
        var source = sources[id] ?? .jpeg
        var subject: NormRect?
        if let failure = session.failures[cid], failure.localizedCaseInsensitiveContains("icloud") || failure.localizedCaseInsensitiveContains("not on this device") {
            source = .preview
        }
        if let analysis = session.analyses[cid] {
            if analysis.subjectMethod != .centre { subject = analysis.subjectBox }
            switch session.suggestions[cid] {
            case .soft?, .unusable?:
                sharpness = .soft(analysis.motionAnisotropy > 0.3 ? "Slight motion blur found." : "Appears slightly soft.")
            case nil, .pending?, .failed?:
                sharpness = .notMeasured
            default:
                sharpness = .sharp
            }
        }
        return PrintFacts(pixelWidth: asset?.pixelWidth ?? 0, pixelHeight: asset?.pixelHeight ?? 0,
                          sharpness: sharpness, source: source, subject: subject)
    }

    func verdict(_ id: String) -> PrintVerdict { PrintEstimate.verdict(facts(id), size: size) }

    /// Once measured, the suitable ones start selected.
    func selectSuitableOnce() {
        guard !initialSelectionDone, !session.isRunning, loaded else { return }
        initialSelectionDone = true
        selected = Set(identifiers.filter { verdict($0).suitable })
    }

    func close() { session.close() }
}

struct PrintPicksView: View {
    var onClose: () -> Void
    @State private var model = PrintPicksModel()
    @State private var level = CullPhotosAccess.level
    @State private var message: String?
    @State private var working = false
    @State private var share: [ShareItem]?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Print size", selection: $model.size) {
                        ForEach(model.sizes) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text("\(model.sourceLine) Estimates use pixel size and measured sharpness for a print seen at arm\u{2019}s length. A test print is the only proof.")
                }
                if !level.canRead {
                    Section {
                        Text("Print Picks reads your kept photos in Photos on this device.")
                        Button("Allow Access to Photos\u{2026}") { Task { level = await CullPhotosAccess.request(); if level.canRead { await model.load() } } }
                    }
                } else if model.loaded && model.identifiers.isEmpty {
                    Section { Text("No kept photos or Favorites yet. Keep photos in Review, then come back.").foregroundStyle(.secondary) }
                } else {
                    if model.isAnalyzing {
                        Section {
                            StatusLabel(kind: .running, text: "Measuring \(model.session.progressDone) of \(model.session.progressTotal) photos",
                                        progress: model.session.progressTotal > 0 ? Double(model.session.progressDone) / Double(model.session.progressTotal) : nil)
                        }
                    }
                    Section {
                        ForEach(model.identifiers, id: \.self) { id in row(id) }
                    }
                }
                if let message {
                    Section { Text(message).font(.footnote) }
                }
            }
            .navigationTitle("Print Picks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.close(); onClose() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                        .accessibilityLabel("Close")
                }
                ToolbarItem(placement: .topBarLeading) {
                    // One action: a plain button. A menu with one item is an extra tap, and this screen re-renders
                    // while photos are measured, which closes an open menu again.
                    Button { share = model.selected.sorted().map { .asset($0, isVideo: false) } } label: {
                        Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                    }
                    .disabled(model.selected.isEmpty)
                    .accessibilityLabel("Share")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !model.identifiers.isEmpty {
                    VStack(spacing: Spacing.xs) {
                        Text("Adds them to an album in Photos. Photos are not cropped or changed.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("Add \(model.selected.count) to Album \u{201C}To Print\u{201D}") { Task { await addToAlbum() } }
                            .buttonStyle(StoryButtonStyle(primary: true))
                            .disabled(model.selected.isEmpty || working)
                    }
                    .padding(Spacing.l)
                    .background(.bar)
                }
            }
            .sheet(isPresented: Binding(get: { share != nil }, set: { if !$0 { share = nil } })) {
                if let share { ShareFlowView(items: share) }
            }
            .task {
                level = CullPhotosAccess.level
                if level.canRead, !model.loaded { await model.load() }
            }
            .onChange(of: model.isAnalyzing) { _, running in if !running { model.selectSuitableOnce() } }
        }
    }

    private func row(_ id: String) -> some View {
        let verdict = model.verdict(id)
        let facts = model.facts(id)
        let on = model.selected.contains(id)
        return Button {
            if on { model.selected.remove(id) } else { model.selected.insert(id) }
        } label: {
            HStack(alignment: .top, spacing: Spacing.m) {
                ZStack {
                    AssetThumbnail(identifier: id, side: 72, contentMode: .fit)
                    PaperOutline(width: facts.pixelWidth, height: facts.pixelHeight, size: model.size)
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                        .frame(width: 72, height: 72)
                        .shadow(radius: 1)
                }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Label(verdict.title, systemImage: verdict.suitable ? "checkmark" : "exclamationmark.triangle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(verdict.suitable ? Color.primary : StatusStyle.amber)
                    Text(verdict.detail).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
        // A second quick tap does nothing while the first is adding.
        guard !working else { return }
                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func addToAlbum() async {
        working = true
        defer { working = false }
        let target = await CollectionAlbums.target("To Print")
        guard let album = target.album else {
            message = "Not added: \(target.problem ?? "the album could not be used.")"
            return
        }
        do {
            let added = try await CollectionAlbums.add(model.selected.sorted(), to: album)
            let text = added.count == 1 ? "Added 1 photo to To Print" : "Added \(added.count) photos to To Print"
            message = text
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            UndoCenter.shared.post(text) { Task { try? await CollectionAlbums.remove(added, from: album) } }
        } catch {
            message = "Not added: \(error.localizedDescription)"
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }
}

/// The paper's shape over a thumbnail shown whole (aspect fit).
struct PaperOutline: Shape {
    let width: Int
    let height: Int
    let size: PrintSize

    func path(in rect: CGRect) -> Path {
        guard width > 0, height > 0 else { return Path() }
        let aspect = CGFloat(width) / CGFloat(height)
        let photo = aspect >= 1
            ? CGRect(x: rect.minX, y: rect.midY - rect.width / aspect / 2, width: rect.width, height: rect.width / aspect)
            : CGRect(x: rect.midX - rect.height * aspect / 2, y: rect.minY, width: rect.height * aspect, height: rect.height)
        let keep = PrintEstimate.fit(width: width, height: height, size: size)
        let paper = CGRect(x: photo.midX - photo.width * keep.keepWidth / 2, y: photo.midY - photo.height * keep.keepHeight / 2,
                           width: photo.width * keep.keepWidth, height: photo.height * keep.keepHeight)
        return Path(paper)
    }
}
