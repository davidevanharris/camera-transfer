import SwiftUI
import UIKit

/// One photo of Photos Near This One, full screen, like a photo opened from the library in Photos: swipe
/// left or right through the same photos in time order, pinch or double-tap to zoom, tap to hide the bars,
/// swipe down to go back. The day and time are at the top; a filmstrip and Favorite, Edit and Crop are at
/// the bottom. Nothing here deletes anything.
struct NearbyPhotoViewer: View {
    let model: NearbyPhotosModel
    let onClose: () -> Void

    @State private var position: NearbyViewerPosition?
    /// Full photos by "identifier|modified" (an edit reads the photo again); only the one shown and its
    /// neighbours stay decoded.
    @State private var images: [String: NearbyFullImage] = [:]
    @State private var zoom = CullZoomState()
    @State private var barsHidden = false
    @State private var editRequest: CullEditRequest?
    @State private var scrubber = BurstScrubber()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isCompactHeight) private var compactHeight

    init(model: NearbyPhotosModel, start: String, onClose: @escaping () -> Void) {
        self.model = model
        self.onClose = onClose
        _position = State(initialValue: NearbyViewerPosition(ids: model.ids, opening: start))
    }

    private var currentID: String? { position?.current }

    private func key(_ id: String) -> String {
        "\(id)|\(model.info[id]?.modified?.timeIntervalSince1970 ?? 0)"
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let position {
                photo(position)
            } else {
                ContentUnavailableView("Not in Photos", systemImage: "photo",
                                       description: Text("This photo is no longer in the Photos library."))
            }
            if !barsHidden {
                let column = CompactHeightLayout.nearbyToolsInColumn(compactHeight: compactHeight)
                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 0)
                    bottomArea(showsToolbar: !column)
                }
                .overlay(alignment: .trailing) {
                    if column, let id = currentID { toolColumn(id) }
                }
                .transition(.opacity)
            }
        }
        .environment(\.colorScheme, .dark)
        // Photos' keys (`KeyShortcuts.nearby`): the same code as the buttons and gestures here.
        .background {
            ShortcutKeyButtons(KeyShortcuts.entries(in: .nearbyViewer), isEnabled: canPerform, perform: { perform($0.action) })
        }
        .shortcutScreen([.nearbyViewer])
        .statusBarHidden(barsHidden)
        .persistentSystemOverlays(barsHidden ? .hidden : .automatic)
        .task(id: currentID.map(key)) { await load() }
        .cullPhotoEditor($editRequest)
        .alert("Favorites", isPresented: Binding(get: { model.message != nil && editRequest == nil },
                                                 set: { if !$0 { model.message = nil } })) {
            Button("OK", role: .cancel) { model.message = nil }
        } message: {
            Text(model.message ?? "")
        }
    }

    // MARK: Photo

    private func photo(_ position: NearbyViewerPosition) -> some View {
        let id = position.current
        let full = images[key(id)]
        let thumb = model.cachedThumbnail(id)
        return ZoomableImageView(image: full?.image,
                                 scale: zoom.scale,
                                 centre: zoom.centre,
                                 revision: zoom.revision,
                                 onSwipe: { swipe in
                                     switch swipe {
                                     case .left: step(next: true)
                                     case .right: step(next: false)
                                     case .down: onClose()
                                     case .up: break
                                     }
                                 },
                                 onDoubleTap: { point in toggleZoom(at: point) },
                                 onSingleTap: { _ in toggleBars() },
                                 onUserZoom: { scale, centre in
                                     zoom.scale = scale
                                     zoom.centre = centre
                                 },
                                 previousImage: position.previousID.flatMap { images[key($0)]?.image ?? model.cachedThumbnail($0) },
                                 nextImage: position.nextID.flatMap { images[key($0)]?.image ?? model.cachedThumbnail($0) },
                                 neighboursAreReduced: true,
                                 placeholder: full?.image == nil ? thumb : nil,
                                 canGoPrevious: position.canGoPrevious,
                                 canGoNext: position.canGoNext,
                                 allowsDecisionSwipes: false,
                                 frameKey: id)
            .ignoresSafeArea()
            .accessibilityLabel(photoLabel(id, position: position))
            .accessibilityHint("Swipe left or right with three fingers for the next or previous photo.")
            .accessibilityAction(named: Text(NearbyFavoriteWording.label(isFavorite: model.isFavorite(id)))) {
                Task { await model.toggleFavorite(id) }
            }
            .accessibilityScrollAction { edge in
                switch edge {
                case .leading: step(next: true)
                case .trailing: step(next: false)
                default: break
                }
            }
            // The zoom view fits the photo when SwiftUI updates it; a size change that comes later (the zoom
            // transition growing the viewer from its grid cell, a rotation) would leave the old fit, so the
            // fit is asked for again whenever the size settles.
            .background {
                GeometryReader { geometry in
                    Color.clear.onChange(of: geometry.size) { refit() }
                }
            }
            .overlay {
                if full?.image == nil, thumb == nil, full?.note == nil {
                    ProgressView().tint(.white)
                }
            }
    }

    private func photoLabel(_ id: String, position: NearbyViewerPosition) -> String {
        let info = model.info[id]
        var parts = ["Photo \(position.positionText)"]
        if info?.isVideo == true { parts[0] = "Video \(position.positionText)" }
        if model.isFavorite(id) { parts.append("Favorite") }
        if id == model.target { parts.append("the photo you opened this screen from") }
        if let date = info?.date { parts.append(date.formatted(date: .long, time: .shortened)) }
        return parts.joined(separator: ", ")
    }

    // MARK: Bars

    private var topBar: some View {
        let id = currentID
        let title = NearbyViewerTitle.parts(date: id.flatMap { model.info[$0]?.date })
        return HStack(alignment: .center, spacing: 8) {
            Button(action: onClose) {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .overPhotoBackground(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .accessibilityLabel("Back to Photos Near This One")
            .keyboardShortcut(.cancelAction)
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                Text(title.title)
                    .font(.headline)
                if !title.subtitle.isEmpty {
                    Text(title.subtitle)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            .minimumScaleFactor(0.8)
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .overPhotoBackground(Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            // Balances the back button so the title stays centred.
            Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    private func bottomArea(showsToolbar: Bool) -> some View {
        VStack(spacing: 6) {
            if let id = currentID, let note = note(for: id) {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .overPhotoBackground(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.horizontal, 16)
            }
            if let position, position.ids.count > 1 {
                filmstrip(position)
            }
            if showsToolbar, let id = currentID {
                toolbar(id)
            }
        }
        .padding(.bottom, 4)
    }

    private func note(for id: String) -> String? {
        if model.info[id]?.isVideo == true { return "Videos play in the Photos app. This is a still from it." }
        return images[key(id)]?.note
    }

    /// The same photos in a strip that works like the scrubber in Photos (`PhotoStrip`, as in Burst Review).
    private func filmstrip(_ position: NearbyViewerPosition) -> some View {
        let ids = position.ids
        return PhotoStrip(ids: ids, current: position.current, metrics: PhotoStripMetrics(height: 44),
                          animated: !reduceMotion,
                          onScrollSelect: { id in
                              guard select(id) else { return }
                              scrubber.ticked()
                          },
                          onScrollingChanged: { scrubber.stripScrolling($0) },
                          accessibilityLabel: "Photos near this one",
                          accessibilityValue: { id in
                              guard let index = ids.firstIndex(of: id) else { return "" }
                              return "Photo \(index + 1) of \(ids.count)" + (model.isFavorite(id) ? ", Favorite" : "")
                          },
                          onSelect: { id in select(id) }) { id, cell in
            Button {
                select(id)
            } label: {
                NearbyStripThumb(model: model, identifier: id, width: cell.width, height: 44,
                                 isFavorite: model.isFavorite(id) && !cell.isNarrow)
            }
            .buttonStyle(.plain)
        }
    }

    private func toolbar(_ id: String) -> some View {
        HStack(spacing: 0) {
            favoriteButton(id)
            Spacer(minLength: 0)
            cropButton(id)
            Spacer(minLength: 0)
            editButton(id)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: 520)
    }

    /// Phone on its side: Favorite, Crop and Edit in a column at the trailing edge, in the band beside the photo,
    /// instead of a row over its bottom (`CompactHeightLayout.nearbyToolsInColumn`).
    private func toolColumn(_ id: String) -> some View {
        VStack(spacing: 16) {
            favoriteButton(id)
            cropButton(id)
            editButton(id)
        }
        .padding(.trailing, 12)
    }

    private func favoriteButton(_ id: String) -> some View {
        let favorite = model.isFavorite(id)
        let access = model.access
        return toolButton(NearbyFavoriteWording.symbol(isFavorite: favorite),
                       label: NearbyFavoriteWording.label(isFavorite: favorite),
                       hint: access.reason ?? NearbyFavoriteWording.hint(isFavorite: favorite),
                       dimmed: !access.canChange || model.favorites.isPending(id)) {
                // Greyed out without access: a tap says why instead of failing silently.
                Task { await model.toggleFavorite(id) }
            }
            .accessibilityIdentifier("nearby.favorite")
    }

    private func cropButton(_ id: String) -> some View {
        let canEdit = self.canEdit(id)
        return toolButton("crop", label: "Crop",
                       hint: canEdit ? "Opens the crop tool. You choose there to save a copy or to change the original in Photos."
                                     : "Only photos can be cropped here.",
                       dimmed: !canEdit) {
                editRequest = CullEditRequest(source: .photosAsset(localIdentifier: id), section: .geometry)
            }
            .disabled(!canEdit)
            .accessibilityIdentifier("nearby.crop")
    }

    private func editButton(_ id: String) -> some View {
        let canEdit = self.canEdit(id)
        return toolButton("slider.horizontal.3", label: "Edit",
                       hint: canEdit ? "Opens the photo editor with all tools." : "Only photos can be edited here.",
                       dimmed: !canEdit) {
                editRequest = CullEditRequest(source: .photosAsset(localIdentifier: id))
            }
            .disabled(!canEdit)
            .accessibilityIdentifier("nearby.edit")
    }

    private func toolButton(_ symbol: String, label: String, hint: String, dimmed: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .frame(width: 52, height: 52)
                .overPhotoBackground(Circle())
                .opacity(dimmed ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityLabel(label)
        .accessibilityHint(hint)
        .help(label)
    }

    // MARK: Keyboard

    private func canEdit(_ id: String) -> Bool {
        model.library.opensEditor && (model.info[id]?.canEdit ?? false)
    }

    private func canPerform(_ entry: KeyShortcut) -> Bool {
        guard let id = currentID else { return entry.action == "close" }
        switch entry.action {
        case "edit", "crop": return canEdit(id)
        default: return true
        }
    }

    private func perform(_ action: String) {
        if action == "close" { onClose(); return }
        guard let id = currentID else { return }
        switch action {
        case "previous": step(next: false)
        case "next": step(next: true)
        // As the heart button: greyed out without access, a press says why instead of failing silently.
        case "favorite": Task { await model.toggleFavorite(id) }
        case "toggleZoom": toggleZoom(at: CGPoint(x: 0.5, y: 0.5))
        case "edit": if canEdit(id) { editRequest = CullEditRequest(source: .photosAsset(localIdentifier: id)) }
        case "crop": if canEdit(id) { editRequest = CullEditRequest(source: .photosAsset(localIdentifier: id), section: .geometry) }
        case "bars": toggleBars()
        default: break
        }
    }

    // MARK: Behaviour

    private func step(next: Bool) {
        guard var moved = position else { return }
        let changed = next ? moved.next() : moved.previous()
        guard changed else { return }
        position = moved
        zoom = CullZoomState(revision: zoom.revision + 1)
    }

    @discardableResult
    private func select(_ id: String) -> Bool {
        guard var moved = position, moved.select(id) else { return false }
        position = moved
        zoom = CullZoomState(revision: zoom.revision + 1)
        return true
    }

    private func toggleZoom(at point: CGPoint) {
        guard let id = currentID, images[key(id)]?.image != nil else { return }
        var next = zoom
        next.revision += 1
        if next.isZoomed {
            next.scale = nil
        } else {
            next.scale = 1
            next.centre = point
        }
        zoom = next
        CullHaptics.play(.detent)
    }

    /// Shows the photo at Fit again (after a size change), unless the user has zoomed in.
    private func refit() {
        guard !zoom.isZoomed else { return }
        zoom = CullZoomState(revision: zoom.revision + 1)
    }

    private func toggleBars() {
        if reduceMotion {
            barsHidden.toggle()
        } else {
            withAnimation(.easeInOut(duration: 0.2)) { barsHidden.toggle() }
        }
    }

    // MARK: Loading (on this device unless Cull Settings allows iCloud downloads)

    private func load() async {
        guard let position else { return }
        let id = position.current
        // Only the photo shown and one on each side stay decoded.
        let keep = Set(CullViewerRules.retained(around: id, in: position.ids).map(key))
        images = images.filter { keep.contains($0.key) }
        if model.cachedThumbnail(id) == nil { _ = await model.thumbnail(id) }
        // Scrubbing the strip: the thumbnail shows at once; the full photo only once the strip rests.
        if let delay = scrubber.fullImageDelay(playing: false), delay > 0 {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            if Task.isCancelled { return }
        }
        for neighbour in [id, position.nextID, position.previousID].compactMap({ $0 }) {
            let k = key(neighbour)
            guard images[k] == nil else { continue }
            if neighbour != id, model.cachedThumbnail(neighbour) == nil { _ = await model.thumbnail(neighbour) }
            let result = await model.library.fullImage(neighbour, maxPixelSize: 3000)
            if Task.isCancelled { return }
            if result.image != nil || result.note != nil { images[k] = result }
            if neighbour == id, result.image != nil {
                // The zoom view fits a new photo only if it already has its size; a photo that arrives before
                // the viewer's first layout would stay at 1:1, so Fit is asked for again once laid out.
                try? await Task.sleep(nanoseconds: 50_000_000)
                if Task.isCancelled { return }
                refit()
            }
        }
    }
}

/// One filmstrip thumbnail (read once into the shared cache).
private struct NearbyStripThumb: View {
    let model: NearbyPhotosModel
    let identifier: String
    let width: CGFloat
    let height: CGFloat
    let isFavorite: Bool
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(white: 0.15)
            if let image = image ?? model.cachedThumbnail(identifier) {
                Image(uiImage: image).resizable().scaledToFill()
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(alignment: .bottomLeading) {
            if isFavorite {
                Image(systemName: "heart.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 1)
                    .padding(3)
            }
        }
        .task(id: identifier) {
            guard image == nil, model.cachedThumbnail(identifier) == nil else { return }
            image = await model.thumbnail(identifier)
        }
    }
}
