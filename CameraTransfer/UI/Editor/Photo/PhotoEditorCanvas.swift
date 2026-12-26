import SwiftUI

/// The photo: fitted, pinch to zoom past 100% (the full-resolution original is rendered for the
/// visible part), drag to move when zoomed, double-tap for fit / 100%, press and hold to see the
/// original, an optional before/after split, clipping overlay, and the white-balance picker.
struct PhotoEditorCanvas: View {
    @Bindable var model: PhotoEditorModel
    /// Set by the workspace's Compare button (press and hold).
    var compareHeld = false

    @State private var zoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var pan: CGSize = .zero
    @GestureState private var holding = false
    @State private var bounds: CGSize = .zero
    /// While cropping: the photo frame held during a crop drag and the pause after it (nil: zoomed
    /// to the current crop, `PhotoEditCropZoom`).
    @State private var cropHold: CGRect?
    @State private var pendingCropZoom: Task<Void, Never>?
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showsOriginal: Bool { holding || compareHeld || model.showingOriginal }

    /// Zoom, pan, double-tap and hold-to-compare (off while cropping, painting or picking a colour).
    private var gesturesOn: Bool { model.canvasTool == .none && !model.isCropping && !model.isPainting && model.section != .retouch }

    /// Coordinate space of the canvas, for handles drawn over the photo.
    static let space = "PhotoEditorCanvas"

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let fit = fitRect(content: model.previewSize, in: size)
            let frame = model.isCropping
                ? (cropHold ?? PhotoEditCropZoom.frame(photo: model.previewSize, crop: model.document.geometry.crop, canvas: size))
                : displayedFrame(fit: fit, bounds: size)
            ZStack {
                CullWorkspace.surface
                if let image = showsOriginal ? (model.originalPreview ?? model.preview) : model.preview {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                } else {
                    ProgressView().tint(.white)
                }
                if !showsOriginal, let tile = model.detailTile {
                    Image(decorative: tile.image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: frame.width * CGFloat(tile.rect.width), height: frame.height * CGFloat(tile.rect.height))
                        .position(x: frame.minX + frame.width * CGFloat(tile.rect.x + tile.rect.width / 2),
                                  y: frame.minY + frame.height * CGFloat(tile.rect.y + tile.rect.height / 2))
                }
                if !showsOriginal, model.showClipping, let overlay = model.clippingOverlay {
                    Image(decorative: overlay, scale: 1)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                        .allowsHitTesting(false)
                }
                if model.wantsMaskOverlay && !showsOriginal, let overlay = model.maskOverlay {
                    Image(decorative: overlay, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                if model.splitCompare && !showsOriginal, let original = model.originalPreview {
                    splitOverlay(original: original, frame: frame)
                }
                if showsOriginal {
                    Text("Original")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, Spacing.m)
                        .padding(.vertical, Spacing.xs)
                        .overPhotoBackground(Capsule())
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, Spacing.s)
                        .accessibilityHidden(true)
                }
            }
            .clipped()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Photo")
            .accessibilityValue(showsOriginal ? "Showing the original" : (model.hasChanges ? "Edited" : "No changes"))
            .accessibilityAddTraits(.isImage)
            .accessibilityAction(named: model.showingOriginal ? "Show Edited" : "Show Original") {
                model.showingOriginal.toggle()
            }
            .accessibilityAction(named: zoom > 1.01 ? "Fit to Screen" : "Zoom to 100 Percent") {
                toggleZoom(fit: fitRect(content: model.previewSize, in: bounds))
            }
            .contentShape(Rectangle())
            .gesture(gesturesOn ? zoomAndPan(fit: fit, bounds: size) : nil)
            .simultaneousGesture(gesturesOn ? holdToCompare : nil)
            .onTapGesture(count: 2) {
                guard gesturesOn else { return }
                toggleZoom(fit: fit)
            }
            .overlay {
                if model.isCropping && !showsOriginal {
                    PhotoEditorCropOverlay(model: model, frame: frame, onDrag: { active in cropDrag(active, current: frame) })
                        .clipped()
                } else if model.section == .local && model.groupIndex > 0 && !showsOriginal {
                    PhotoEditorMaskOverlay(model: model, frame: frame)
                } else if model.section == .retouch && !showsOriginal {
                    PhotoEditorRetouchOverlay(model: model, frame: frame)
                } else if model.section == .layers && !showsOriginal {
                    PhotoEditorLayerOverlay(model: model, frame: frame)
                } else if model.canvasTool == .whiteBalancePicker {
                    pickerLayer(frame: frame)
                }
            }
            .coordinateSpace(name: Self.space)
            .overlay(alignment: .bottom) {
                if !showsOriginal, let group = model.localGroup {
                    Button {
                        model.selectGroup(0)
                    } label: {
                        Label("Editing \u{201C}\(group.name)\u{201D} \u{00B7} Done", systemImage: "circle.bottomrighthalf.pattern.checkered")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, Spacing.m)
                            .padding(.vertical, Spacing.xs)
                            .overPhotoBackground(Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, Spacing.s)
                    .accessibilityLabel("Editing mask \(group.name)")
                    .accessibilityHint("Returns to adjusting the whole photo.")
                }
            }
            .onChange(of: model.isCropping) { _, cropping in
                pendingCropZoom?.cancel()
                cropHold = nil
                if cropping {
                    zoom = 1
                    offset = .zero
                    model.clearDetail()
                }
            }
            .onAppear { updateBounds(size) }
            .onChange(of: size) { _, newSize in updateBounds(newSize) }
            .onChange(of: model.renderGeneration) { _, _ in requestDetailIfNeeded(fit: fit, bounds: size) }
            .onChange(of: zoom) { _, _ in requestDetailIfNeeded(fit: fit, bounds: size) }
            .onChange(of: offset) { _, _ in requestDetailIfNeeded(fit: fit, bounds: size) }
        }
    }

    // MARK: Crop zoom

    /// A crop drag holds the current view; a moment after it ends the photo zooms so the new crop
    /// fills the canvas (a jump with Reduce Motion).
    private func cropDrag(_ active: Bool, current: CGRect) {
        pendingCropZoom?.cancel()
        if active {
            if cropHold == nil { cropHold = current }
            return
        }
        pendingCropZoom = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(PhotoEditCropZoom.delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            if reduceMotion {
                cropHold = nil
            } else {
                withAnimation(.easeInOut(duration: 0.35)) { cropHold = nil }
            }
        }
    }

    // MARK: Geometry of the view

    private func fitRect(content: CGSize, in size: CGSize) -> CGRect {
        guard content.width > 0, content.height > 0, size.width > 0, size.height > 0 else {
            return CGRect(origin: .zero, size: size)
        }
        let s = min(size.width / content.width, size.height / content.height)
        let w = content.width * s, h = content.height * s
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    private var currentZoom: CGFloat { min(max(zoom * pinch, 1), maxZoom) }

    /// Zoom (relative to fit) at which one photo pixel is one screen pixel.
    private func hundredPercent(fit: CGRect) -> CGFloat {
        guard let original = model.original, fit.width > 0 else { return 2 }
        let out = PhotoEditGeometryMath.outputSize(source: original.fullSize, geometry: model.document.geometry)
        return max(1, out.width / (fit.width * displayScale))
    }

    private var maxZoom: CGFloat {
        let fit = fitRect(content: model.previewSize, in: bounds)
        return max(hundredPercent(fit: fit) * 4, 4)
    }

    private func displayedFrame(fit: CGRect, bounds: CGSize) -> CGRect {
        let z = currentZoom
        let w = fit.width * z, h = fit.height * z
        let o = clampedOffset(CGSize(width: offset.width + pan.width, height: offset.height + pan.height), size: CGSize(width: w, height: h), bounds: bounds)
        return CGRect(x: (bounds.width - w) / 2 + o.width, y: (bounds.height - h) / 2 + o.height, width: w, height: h)
    }

    private func clampedOffset(_ o: CGSize, size: CGSize, bounds: CGSize) -> CGSize {
        let maxX = max(0, (size.width - bounds.width) / 2)
        let maxY = max(0, (size.height - bounds.height) / 2)
        return CGSize(width: min(max(o.width, -maxX), maxX), height: min(max(o.height, -maxY), maxY))
    }

    private func updateBounds(_ size: CGSize) {
        bounds = size
        model.setDisplayLongEdge(max(size.width, size.height) * displayScale)
    }

    // MARK: Gestures

    private func zoomAndPan(fit: CGRect, bounds: CGSize) -> some Gesture {
        SimultaneousGesture(
            MagnifyGesture()
                .updating($pinch) { value, state, _ in state = value.magnification }
                .onEnded { value in
                    zoom = min(max(zoom * value.magnification, 1), maxZoom)
                    if zoom < 1.01 { zoom = 1; offset = .zero }
                },
            DragGesture(minimumDistance: 12)
                .updating($pan) { value, state, _ in
                    if zoom > 1.01 { state = value.translation }
                }
                .onEnded { value in
                    guard zoom > 1.01 else { return }
                    let w = fit.width * zoom, h = fit.height * zoom
                    offset = clampedOffset(CGSize(width: offset.width + value.translation.width, height: offset.height + value.translation.height),
                                           size: CGSize(width: w, height: h), bounds: bounds)
                }
        )
    }

    private var holdToCompare: some Gesture {
        LongPressGesture(minimumDuration: 0.35)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .updating($holding) { value, state, _ in
                if case .second(true, _) = value { state = true }
            }
    }

    private func toggleZoom(fit: CGRect) {
        let target = zoom > 1.01 ? 1 : hundredPercent(fit: fit)
        if reduceMotion {
            zoom = target
            offset = .zero
        } else {
            withAnimation(.easeInOut(duration: 0.2)) {
                zoom = target
                offset = .zero
            }
        }
        if target <= 1.01 { model.clearDetail() }
    }

    /// Past the preview's own pixels, asks the model for a full-resolution render of what is visible.
    private func requestDetailIfNeeded(fit: CGRect, bounds: CGSize) {
        let frame = displayedFrame(fit: fit, bounds: bounds)
        let shownPixels = frame.width * displayScale
        guard model.previewSize.width > 0, shownPixels > model.previewSize.width * 1.15 else {
            model.clearDetail()
            return
        }
        let visible = frame.intersection(CGRect(origin: .zero, size: bounds))
        guard !visible.isNull, visible.width > 1, visible.height > 1 else { return }
        let rect = PhotoEditRect(x: Double((visible.minX - frame.minX) / frame.width), y: Double((visible.minY - frame.minY) / frame.height),
                                 width: Double(visible.width / frame.width), height: Double(visible.height / frame.height))
        model.requestDetail(rect: rect, pixels: CGSize(width: visible.width * displayScale, height: visible.height * displayScale))
    }

    // MARK: Overlays

    private func splitOverlay(original: CGImage, frame: CGRect) -> some View {
        let x = frame.minX + frame.width * model.splitPosition
        return ZStack {
            Image(decorative: original, scale: 1)
                .resizable()
                .interpolation(.high)
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
                .mask(alignment: .topLeading) {
                    Rectangle()
                        .frame(width: max(0, x), height: .infinity)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            Rectangle()
                .fill(Color.white)
                .frame(width: 2, height: frame.height)
                .position(x: x, y: frame.midY)
            Image(systemName: "arrow.left.and.right.circle.fill")
                .font(.title)
                .symbolRenderingMode(.palette)
                .foregroundStyle(Color.black, Color.white)
                .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                .contentShape(Rectangle())
                .position(x: x, y: frame.midY)
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    model.splitPosition = min(max((drag.location.x - frame.minX) / max(frame.width, 1), 0), 1)
                })
                .accessibilityElement()
                .accessibilityLabel("Before and after divider")
                .accessibilityValue("\(Int(model.splitPosition * 100)) percent original")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: model.splitPosition = min(1, model.splitPosition + 0.1)
                    case .decrement: model.splitPosition = max(0, model.splitPosition - 0.1)
                    @unknown default: break
                    }
                }
            Text("Before")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, Spacing.s)
                .padding(.vertical, 2)
                .overPhotoBackground(Capsule())
                .foregroundStyle(.white)
                .position(x: max(frame.minX + 36, x - 40), y: frame.minY + 18)
                .accessibilityHidden(true)
            Text("After")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, Spacing.s)
                .padding(.vertical, 2)
                .overPhotoBackground(Capsule())
                .foregroundStyle(.white)
                .position(x: min(frame.maxX - 32, x + 36), y: frame.minY + 18)
                .accessibilityHidden(true)
        }
    }

    private func pickerLayer(frame: CGRect) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                let p = PhotoEditPoint(x: Double((tap.location.x - frame.minX) / max(frame.width, 1)),
                                       y: Double((tap.location.y - frame.minY) / max(frame.height, 1)))
                guard (0...1).contains(p.x), (0...1).contains(p.y) else { return }
                model.pickNeutral(atOutput: p)
            })
            .overlay(alignment: .top) {
                Label("Tap something that should be neutral grey or white", systemImage: "eyedropper")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, Spacing.m)
                    .padding(.vertical, Spacing.s)
                    .overPhotoBackground(Capsule())
                    .foregroundStyle(.white)
                    .padding(.top, Spacing.s)
            }
            .accessibilityElement()
            .accessibilityLabel("White balance picker")
            .accessibilityHint("Tap a neutral grey or white part of the photo.")
            .accessibilityAddTraits(.allowsDirectInteraction)
    }
}
