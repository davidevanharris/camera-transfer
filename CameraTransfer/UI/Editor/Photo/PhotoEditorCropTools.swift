import SwiftUI

/// Crop, rotate, flip, straighten and perspective controls.
struct PhotoEditorGeometryPanel: View {
    @Bindable var model: PhotoEditorModel
    let layout: PhotoEditPanelLayout
    @State private var control = 0
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    /// The phone layout's choices. The crop frame is dragged with a finger; with VoiceOver the
    /// crop edges are offered as sliders instead.
    static func compactControls(voiceOver: Bool) -> [String] {
        ["Straighten", "Vertical", "Horizontal", "Aspect"] + (voiceOver ? ["Edges"] : [])
    }

    private static let straightenSpec = PhotoEditParamSpec(param: "geometry.straighten", title: "Straighten", section: .geometry,
                                                           range: -45...45, defaultValue: 0, style: .decimal,
                                                           hint: "Turns the photo; it is enlarged so no empty corners show.")
    private static let verticalSpec = PhotoEditParamSpec(param: "geometry.vertical", title: "Vertical", section: .geometry,
                                                         range: -100...100, defaultValue: 0, style: .signed,
                                                         hint: "Positive widens the top, so lines that lean together towards the top become parallel.")
    private static let horizontalSpec = PhotoEditParamSpec(param: "geometry.horizontal", title: "Horizontal", section: .geometry,
                                                           range: -100...100, defaultValue: 0, style: .signed,
                                                           hint: "Positive widens the right side, so lines that meet towards the right become parallel.")

    private var geometry: PhotoEditGeometry { model.document.geometry }

    private func straighten() -> some View {
        PhotoEditSlider(spec: Self.straightenSpec, value: geometry.straighten,
                        formatted: String(format: "%+.1f\u{00B0}", geometry.straighten),
                        onChange: { v in model.setGeometryLive { $0.straighten = (v * 10).rounded() / 10 } },
                        onCommit: { model.commit(String(format: "Straighten %+.1f\u{00B0}", model.document.geometry.straighten)) })
    }

    private func vertical() -> some View {
        PhotoEditSlider(spec: Self.verticalSpec, value: geometry.perspectiveVertical,
                        onChange: { v in model.setGeometryLive { $0.perspectiveVertical = v.rounded() } },
                        onCommit: { model.commit("Vertical Perspective \(Int(model.document.geometry.perspectiveVertical))") })
    }

    private func horizontal() -> some View {
        PhotoEditSlider(spec: Self.horizontalSpec, value: geometry.perspectiveHorizontal,
                        onChange: { v in model.setGeometryLive { $0.perspectiveHorizontal = v.rounded() } },
                        onCommit: { model.commit("Horizontal Perspective \(Int(model.document.geometry.perspectiveHorizontal))") })
    }

    /// The phone panel scrolls sideways; the iPad inspector wraps, so no button is cut at its edge ("Flip Vertic").
    @ViewBuilder
    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if layout == .compact {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.s) { content() }
                    .padding(.horizontal, Spacing.l)
            }
        } else {
            StoryChipFlow(spacing: Spacing.s) { content() }
        }
    }

    private var actions: some View {
        row {
            actionButton("Rotate Left", "rotate.left") { model.rotate(clockwise: false) }
            actionButton("Rotate Right", "rotate.right") { model.rotate(clockwise: true) }
            actionButton("Flip Horizontal", "arrow.left.and.right.righttriangle.left.righttriangle.right") { model.flip(horizontal: true) }
            actionButton("Flip Vertical", "arrow.up.and.down.righttriangle.up.righttriangle.down") { model.flip(horizontal: false) }
            actionButton("Auto Straighten", "level") { Task { await model.autoStraighten() } }
                .disabled(model.isAnalysing)
            actionButton("Auto Perspective", "perspective") { Task { await model.autoPerspective() } }
                .disabled(model.isAnalysing)
            actionButton("Reset", "arrow.counterclockwise") { model.resetGeometry() }
                .disabled(geometry.isIdentity && geometry.aspect == .free)
        }
    }

    private func actionButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 18))
                Text(title).font(.caption2).lineLimit(2).multilineTextAlignment(.center).fixedSize()
            }
            .frame(minWidth: 64, minHeight: 48)
            .padding(.horizontal, 4)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private var aspects: some View {
        row {
            ForEach(PhotoEditAspect.allCases) { aspect in
                let isOn = geometry.aspect == aspect
                Button(aspect.title) { model.setAspect(aspect) }
                    .font(.footnote.weight(isOn ? .semibold : .regular))
                    .padding(.horizontal, Spacing.m)
                    .frame(minHeight: 36)
                    .foregroundStyle(isOn ? Color.black : Color.white)
                    .background(isOn ? Color.white : Color.white.opacity(0.12), in: Capsule())
                    .buttonStyle(.plain)
                    .frame(minHeight: HitTarget.minimum)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Aspect Ratio")
    }

    /// One crop edge moved by its slider. A fixed aspect ratio cannot hold when only one side moves,
    /// so the crop becomes Free instead of keeping a ratio chip selected that no longer matches.
    static func movingEdge(_ geometry: PhotoEditGeometry, _ change: (inout PhotoEditRect) -> Void) -> PhotoEditGeometry {
        var g = geometry
        var r = g.crop
        change(&r)
        g.crop = r.clampedToUnit(minimum: PhotoEditCropMath.minimumSize)
        if g.crop != geometry.crop { g.aspect = .free }
        return g
    }

    /// Crop edges as sliders (VoiceOver and the largest text sizes).
    private var cropSliders: some View {
        let c = geometry.crop
        func edge(_ id: String, _ title: String, _ value: Double, _ set: @escaping (inout PhotoEditRect, Double) -> Void) -> PhotoEditSlider {
            let spec = PhotoEditParamSpec(param: PhotoEditParam("geometry.crop.\(id)"), title: title, section: .geometry, range: 0...95,
                                          defaultValue: 0, style: .amount, hint: "Percent of the photo cut from this side.")
            return PhotoEditSlider(spec: spec, value: value, formatted: "\(Int(value.rounded()))%",
                                   onChange: { v in model.setGeometryLive(render: false) { g in
                                       g = Self.movingEdge(g) { set(&$0, v / 100) }
                                   } },
                                   onCommit: { model.commit("Crop") })
        }
        return VStack(alignment: .leading, spacing: Spacing.m) {
            edge("left", "Crop Left", c.x * 100) { r, v in let right = r.maxX; r.x = min(v, right - PhotoEditCropMath.minimumSize); r.width = right - r.x }
            edge("right", "Crop Right", (1 - c.maxX) * 100) { r, v in r.width = max(1 - v - r.x, PhotoEditCropMath.minimumSize) }
            edge("top", "Crop Top", c.y * 100) { r, v in let bottom = r.maxY; r.y = min(v, bottom - PhotoEditCropMath.minimumSize); r.height = bottom - r.y }
            edge("bottom", "Crop Bottom", (1 - c.maxY) * 100) { r, v in r.height = max(1 - v - r.y, PhotoEditCropMath.minimumSize) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            actions
            if layout == .list {
                Text("Aspect Ratio").font(.subheadline.weight(.semibold))
                aspects
                straighten()
                vertical()
                horizontal()
                cropSliders
            } else {
                Picker("Control", selection: $control) {
                    ForEach(Array(Self.compactControls(voiceOver: voiceOver).enumerated()), id: \.offset) { index, title in
                        Text(title).tag(index)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Spacing.l)
                Group {
                    switch control {
                    case 0: straighten()
                    case 1: vertical()
                    case 2: horizontal()
                    case 4 where voiceOver: cropSliders
                    default: aspects.padding(.horizontal, -Spacing.l)
                    }
                }
                .padding(.horizontal, Spacing.l)
            }
            Text("Drag the corners or edges of the frame on the photo; drag inside it to move it. Masks and retouching stay on the same spot when you re-crop.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, layout == .compact ? Spacing.l : 0)
        }
    }
}

/// The crop frame drawn over the whole (uncropped) photo, with handles.
struct PhotoEditorCropOverlay: View {
    @Bindable var model: PhotoEditorModel
    /// The displayed photo in the canvas's coordinates.
    let frame: CGRect
    /// True while a handle or the frame is dragged, false when the drag ends (the canvas holds its
    /// zoom during a drag and zooms to the new crop a moment after).
    var onDrag: (Bool) -> Void = { _ in }

    @State private var start: PhotoEditRect?
    @State private var dragging = false

    private var crop: PhotoEditRect { model.document.geometry.crop }

    private func viewRect(_ c: PhotoEditRect) -> CGRect {
        CGRect(x: frame.minX + CGFloat(c.x) * frame.width, y: frame.minY + CGFloat(c.y) * frame.height,
               width: CGFloat(c.width) * frame.width, height: CGFloat(c.height) * frame.height)
    }

    var body: some View {
        let rect = viewRect(crop)
        ZStack {
            // The dimmed outside as four bands (they move smoothly when the canvas zooms).
            ForEach(Array(dimBands(rect).enumerated()), id: \.offset) { _, band in
                Rectangle()
                    .fill(Color.black.opacity(0.55))
                    .frame(width: band.width, height: band.height)
                    .position(x: band.midX, y: band.midY)
                    .allowsHitTesting(false)
            }
            if dragging {
                Path { p in
                    for i in 1..<3 {
                        let t = CGFloat(i) / 3
                        p.move(to: CGPoint(x: rect.minX + rect.width * t, y: rect.minY))
                        p.addLine(to: CGPoint(x: rect.minX + rect.width * t, y: rect.maxY))
                        p.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * t))
                        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * t))
                    }
                }
                .stroke(Color.white.opacity(0.5), lineWidth: 0.5)
                .allowsHitTesting(false)
            }
            Rectangle()
                .stroke(Color.white, lineWidth: 1.5)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(false)
            // Move: the inside of the frame.
            Color.clear
                .contentShape(Rectangle())
                .frame(width: max(rect.width - 60, 1), height: max(rect.height - 60, 1))
                .position(x: rect.midX, y: rect.midY)
                .gesture(drag(.move))
            ForEach(PhotoEditCropHandle.allCases.filter { $0 != .move }, id: \.self) { handle in
                handleView(handle, rect: rect)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Crop frame")
        .accessibilityValue("\(Int((crop.width * 100).rounded())) percent wide, \(Int((crop.height * 100).rounded())) percent high")
        .accessibilityHint("To change it, use the Crop Left, Right, Top and Bottom sliders in the crop tool (under Edges on iPhone).")
    }

    private func dimBands(_ r: CGRect) -> [CGRect] {
        let f = frame
        func band(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect {
            CGRect(x: x0, y: y0, width: max(x1 - x0, 0), height: max(y1 - y0, 0))
        }
        return [band(f.minX, f.minY, f.maxX, r.minY), band(f.minX, r.maxY, f.maxX, f.maxY),
                band(f.minX, r.minY, r.minX, r.maxY), band(r.maxX, r.minY, f.maxX, r.maxY)]
    }

    private func point(for handle: PhotoEditCropHandle, in r: CGRect) -> CGPoint {
        let x = handle.movesLeft ? r.minX : (handle.movesRight ? r.maxX : r.midX)
        let y = handle.movesTop ? r.minY : (handle.movesBottom ? r.maxY : r.midY)
        return CGPoint(x: x, y: y)
    }

    private func handleView(_ handle: PhotoEditCropHandle, rect: CGRect) -> some View {
        let p = point(for: handle, in: rect)
        return ZStack {
            if handle.isCorner {
                Path { path in
                    let l: CGFloat = 18
                    let sx: CGFloat = handle.movesLeft ? 1 : -1
                    let sy: CGFloat = handle.movesTop ? 1 : -1
                    path.move(to: CGPoint(x: 22 + sx * l, y: 22))
                    path.addLine(to: CGPoint(x: 22, y: 22))
                    path.addLine(to: CGPoint(x: 22, y: 22 + sy * l))
                }
                .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
            } else {
                Capsule()
                    .fill(Color.white)
                    .frame(width: handle.movesLeft || handle.movesRight ? 4 : 22, height: handle.movesTop || handle.movesBottom ? 4 : 22)
            }
        }
        .frame(width: HitTarget.minimum, height: HitTarget.minimum)
        .contentShape(Rectangle())
        .position(p)
        .gesture(drag(handle))
    }

    private func drag(_ handle: PhotoEditCropHandle) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                let from = start ?? crop
                if start == nil { start = from }
                dragging = true
                onDrag(true)
                let ratio = model.document.geometry.aspect.ratio(frame: model.frameSize)
                let next = PhotoEditCropMath.drag(from, handle: handle,
                                                  dx: Double(value.translation.width / max(frame.width, 1)),
                                                  dy: Double(value.translation.height / max(frame.height, 1)),
                                                  ratio: ratio, frame: model.frameSize)
                model.setGeometryLive(render: false) { $0.crop = next }
            }
            .onEnded { _ in
                start = nil
                dragging = false
                model.commit("Crop")
                onDrag(false)
            }
    }
}
