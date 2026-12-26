import SwiftUI
import Photos

/// Which photo the nearby screen is centred on.
struct NearbyPhotosTarget: Identifiable, Hashable {
    let assetIdentifier: String
    var id: String { assetIdentifier }
}

/// The photo the viewer opens on (a tap on a grid cell).
struct NearbyViewerRequest: Identifiable, Hashable {
    let start: String
    var id: String { start }
}

/// The library around one photo, in time order, with that photo marked and in view: the in-app stand-in
/// for "show in All Photos" (see NearbyPhotos.swift). Works like the library grid in Photos: a tap opens
/// the photo full screen (swipe through the same photos, zoom, Favorite, Edit), a long press offers
/// Favorite and Edit, and a heart marks Favorites. Nothing here deletes anything.
struct NearbyPhotosView: View {
    @State private var model: NearbyPhotosModel
    @State private var viewer: NearbyViewerRequest?
    /// Opens the viewer once the grid has loaded (screenshot mode).
    private let openViewerOn: String?
    @State private var editRequest: CullEditRequest?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var zoomNamespace

    init(target: NearbyPhotosTarget, library: NearbyPhotosLibrary? = nil, openViewerOn: String? = nil) {
        _model = State(initialValue: NearbyPhotosModel(library: library ?? PhotoKitNearbyLibrary(),
                                                        target: target.assetIdentifier))
        self.openViewerOn = openViewerOn
    }

    /// Three columns on an iPhone in portrait, as in Photos; more on a wider screen. Fewer, larger cells with
    /// the largest text sizes so the badges stay readable.
    private var columns: [GridItem] {
        let minimum: CGFloat = typeSize.isAccessibilitySize ? 150 : 100
        return [GridItem(.adaptive(minimum: minimum, maximum: 200), spacing: 2)]
    }

    var body: some View {
        NavigationStack {
            Group {
                switch model.state {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                case .missing:
                    ContentUnavailableView("Not in Photos", systemImage: "photo",
                                           description: Text("This photo is no longer in the Photos library, or has no date."))
                case .ready:
                    grid
                }
            }
            .navigationTitle("Photos Near This One")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.appShortcut(KeyShortcuts.nearbyDone) }
            }
            .cullWorkspace()
            .shortcutScreen([.nearby])
        }
        .task {
            await model.load()
            if let openViewerOn, model.state == .ready { open(openViewerOn) }
        }
        .fullScreenCover(item: $viewer) { request in
            NearbyPhotoViewer(model: model, start: request.start) { viewer = nil }
                .nearbyZoomTransition(sourceID: request.start, in: zoomNamespace, enabled: !reduceMotion)
        }
        .cullPhotoEditor($editRequest)
        .alert("Favorites", isPresented: Binding(get: { model.message != nil && viewer == nil && editRequest == nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK", role: .cancel) { model.message = nil }
        } message: {
            Text(model.message ?? "")
        }
    }

    private var grid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(model.ids, id: \.self) { id in
                        cell(id)
                            .id(id)
                    }
                }
                if model.access.canChange == false, let reason = model.access.reason {
                    Label(reason, systemImage: "heart.slash")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                        .padding(.top, 8)
                }
                Text(NearbyPhotosOrder.summary(ids: model.ids, target: model.target))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding()
            }
            .onAppear { proxy.scrollTo(model.target, anchor: .center) }
        }
    }

    private func cell(_ id: String) -> some View {
        let info = model.info[id]
        let favorite = model.isFavorite(id)
        return Button {
            open(id)
        } label: {
            NearbyPhotoCell(model: model, identifier: id, info: info, isFavorite: favorite,
                            isTarget: id == model.target)
        }
        .buttonStyle(.plain)
        .nearbyZoomSource(id: id, in: zoomNamespace, enabled: !reduceMotion)
        .accessibilityHint("Opens the photo full screen.")
        .contextMenu {
            Button {
                Task { await model.toggleFavorite(id) }
            } label: {
                Label(NearbyFavoriteWording.label(isFavorite: favorite), systemImage: NearbyFavoriteWording.symbol(isFavorite: favorite))
            }
            .disabled(!model.access.canChange)
            if model.library.opensEditor, info?.canEdit ?? false {
                Button {
                    editRequest = CullEditRequest(source: .photosAsset(localIdentifier: id))
                } label: {
                    Label("Edit", systemImage: "slider.horizontal.3")
                }
            }
        } preview: {
            NearbyContextPreview(model: model, identifier: id)
        }
        .accessibilityAction(named: Text(NearbyFavoriteWording.label(isFavorite: favorite))) {
            Task { await model.toggleFavorite(id) }
        }
    }

    /// Opens the viewer: zooms from the cell (iOS 18), or appears at once with Reduce Motion.
    private func open(_ id: String) {
        if reduceMotion {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { viewer = NearbyViewerRequest(start: id) }
        } else {
            viewer = NearbyViewerRequest(start: id)
        }
    }
}

/// One square thumbnail with the badges Photos shows: a heart for a Favorite (bottom left), a video's
/// length (bottom right) and a burst mark (top left). The photo the screen opened from has a thin ring.
private struct NearbyPhotoCell: View {
    let model: NearbyPhotosModel
    let identifier: String
    let info: NearbyItemInfo?
    let isFavorite: Bool
    let isTarget: Bool
    @State private var image: UIImage?

    var body: some View {
        Color(white: 0.12)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .overlay(alignment: .bottom) {
                if isFavorite || info?.isVideo == true {
                    // A soft shade under the badges so they read on a bright photo.
                    LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 28)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if isFavorite {
                    Image(systemName: "heart.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 1)
                        .padding(5)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let info, info.isVideo {
                    Text(NearbyBadgeText.duration(info.duration))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 1)
                        .padding(5)
                }
            }
            .overlay(alignment: .topLeading) {
                if info?.isBurst == true {
                    Image(systemName: "square.stack.3d.down.right.fill")
                        .font(.caption2)
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 1)
                        .padding(5)
                }
            }
            .overlay {
                if isTarget {
                    Rectangle().strokeBorder(Color.accentColor, lineWidth: 3)
                }
            }
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel(NearbyBadgeText.cellLabel(info: info, isTarget: isTarget,
                                                          time: info?.date?.formatted(date: .abbreviated, time: .shortened)))
            .accessibilityAddTraits(isTarget ? [.isImage, .isSelected] : .isImage)
            .task(id: "\(identifier)|\(info?.modified?.timeIntervalSince1970 ?? 0)") {
                if let cached = model.cachedThumbnail(identifier) {
                    image = cached
                    return
                }
                if let loaded = await model.thumbnail(identifier) { image = loaded }
            }
    }
}

/// The long-press preview: the whole photo, uncropped, as in Photos.
private struct NearbyContextPreview: View {
    let model: NearbyPhotosModel
    let identifier: String

    var body: some View {
        if let image = model.cachedThumbnail(identifier) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 360, maxHeight: 360)
        } else {
            Color(white: 0.12).frame(width: 240, height: 240)
        }
    }
}

extension View {
    /// The nearby-photos screen as a sheet.
    func cullNearbyPhotos(_ target: Binding<NearbyPhotosTarget?>) -> some View {
        sheet(item: target) { NearbyPhotosView(target: $0) }
    }

    /// The grid cell the viewer zooms out of (iOS 18 and later; off with Reduce Motion).
    @ViewBuilder
    func nearbyZoomSource(id: String, in namespace: Namespace.ID, enabled: Bool) -> some View {
        if #available(iOS 18.0, *), enabled {
            matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }

    /// The viewer zooms from its grid cell (iOS 18 and later; off with Reduce Motion).
    @ViewBuilder
    func nearbyZoomTransition(sourceID: String, in namespace: Namespace.ID, enabled: Bool) -> some View {
        if #available(iOS 18.0, *), enabled {
            navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        } else {
            self
        }
    }
}
