import SwiftUI
import UIKit

/// Masks: the list of masked adjustments, what each mask is made of, and the settings of the
/// selected part. Adjustments inside a mask are made with the usual tools (Light, Color, ...),
/// which edit the selected mask until "Whole Photo" is chosen again.
struct PhotoEditorMasksPanel: View {
    @Bindable var model: PhotoEditorModel
    let layout: PhotoEditPanelLayout

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            groupPicker
            if let group = model.localGroup {
                groupControls(group)
                components(group)
                if let component = model.selectedComponent {
                    PhotoEditorMaskComponentEditor(model: model, component: component)
                }
            } else {
                Text("Add a mask, then use Light, Color, Curve and the other tools: they change only the masked area. Masks stay on the same part of the photo when you crop or rotate.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, layout == .compact ? Spacing.l : 0)
    }

    private var groupPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.s) {
                chip(title: "Whole Photo", symbol: "photo", isOn: model.groupIndex == 0) { model.selectGroup(0) }
                ForEach(Array(model.document.groups.enumerated().dropFirst()), id: \.element.id) { index, group in
                    chip(title: group.name, symbol: group.mask?.components.first?.shape.symbol ?? "circle.dashed",
                         isOn: model.groupIndex == index, dimmed: !group.isEnabled) { model.selectGroup(index) }
                }
                newMaskMenu(title: "New Mask") { kind in model.addMaskedGroup(kind) }
            }
        }
    }

    private func chip(title: String, symbol: String, isOn: Bool, dimmed: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.footnote.weight(isOn ? .semibold : .regular))
                .lineLimit(1)
                .padding(.horizontal, Spacing.m)
                .frame(minHeight: 36)
                .foregroundStyle(isOn ? Color.black : Color.white.opacity(dimmed ? 0.5 : 1))
                .background(isOn ? Color.white : Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .frame(minHeight: HitTarget.minimum)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityValue(dimmed ? "Hidden" : "")
    }

    private func newMaskMenu(title: String, operation: PhotoEditMaskComponent.Operation? = nil, add: @escaping (PhotoEditMaskShapeKind) -> Void) -> some View {
        // The list never changes; the editor re-renders with every slider move and must not close it.
        StableMenu(key: title) {
            Section(header: Text("Found on this device").sectionLabel()) {
                ForEach(PhotoEditMaskShapeKind.all.filter { if case .ai = $0 { return true } else { return false } }) { kind in
                    Button { add(kind) } label: { Label(kind.title, systemImage: kind.symbol) }
                }
            }
            Section(header: Text("Draw").sectionLabel()) {
                ForEach(PhotoEditMaskShapeKind.all.filter { if case .ai = $0 { return false } else { return true } }) { kind in
                    Button { add(kind) } label: { Label(kind.title, systemImage: kind.symbol) }
                }
            }
        } label: {
            Label(title, systemImage: "plus")
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, Spacing.m)
                .frame(minHeight: 36)
                .background(Color.accentColor.opacity(0.85), in: Capsule())
                .foregroundStyle(.white)
        }
        .equatable()
        .frame(minHeight: HitTarget.minimum)
    }

    private func groupControls(_ group: PhotoEditAdjustmentGroup) -> some View {
        let opacity = PhotoEditParamSpec(param: "mask.opacity", title: "Amount", section: .local, range: 0...100, defaultValue: 100,
                                         style: .amount, hint: "How much of this mask's adjustments is used.")
        return VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .top, spacing: Spacing.s) {
                // Whole words only: the toggles wrap to a new line instead of breaking "Sh/ow".
                StoryChipFlow(spacing: Spacing.s) {
                    Toggle(isOn: Binding(get: { group.isEnabled }, set: { model.setGroupEnabled($0) })) {
                        Text("Show").font(.footnote).lineLimit(1).fixedSize()
                    }
                    .toggleStyle(.button)
                    Toggle(isOn: Binding(get: { group.mask?.inverted ?? false }, set: { model.setMaskInverted($0) })) {
                        Text("Invert").font(.footnote).lineLimit(1).fixedSize()
                    }
                    .toggleStyle(.button)
                    Toggle(isOn: $model.showMaskOverlay) {
                        Text("Overlay").font(.footnote).lineLimit(1).fixedSize()
                    }
                    .toggleStyle(.button)
                    .onChange(of: model.showMaskOverlay) { _, _ in model.requestRender(interactive: false) }
                }
                Spacer(minLength: 0)
                // Stable: an AI mask found while the menu is open re-renders the panel.
                StableMenu(key: "\(group.id)|\(group.name)") {
                    Button("Rename\u{2026}") {
                        model.maskNameDraft = group.name
                        presentAfterMenu { model.renamingMask = true }
                    }
                    Button("Duplicate") { model.duplicateGroup() }
                    Button(role: .destructive) { model.deleteGroup() } label: { Text("Delete Mask") }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: HitTarget.minimum, height: HitTarget.minimum)
                }
                .equatable()
                .accessibilityLabel("Mask Options")
            }
            PhotoEditSlider(spec: opacity, value: group.opacity * 100,
                            onChange: { model.setGroupOpacityLive($0 / 100) },
                            onCommit: { model.commit("Mask Amount \(Int((model.localGroup?.opacity ?? 1) * 100))") })
            // A wrapping row: chips keep whole words ("Color", never "Col-/or") and move to a new line.
            StoryChipFlow(spacing: Spacing.s) {
                Text("Adjust inside:").font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    .frame(minHeight: 34)
                ForEach([PhotoEditSection.light, .color, .curve, .detail], id: \.self) { s in
                    Button { model.select(s) } label: { Text(s.title).lineLimit(1).fixedSize() }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    private func components(_ group: PhotoEditAdjustmentGroup) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ForEach(group.mask?.components ?? []) { component in
                let isOn = component.id == model.selectedComponent?.id
                HStack(spacing: Spacing.s) {
                    Button {
                        model.selectedComponentID = component.id
                        model.isPainting = false
                    } label: {
                        HStack {
                            Image(systemName: component.shape.symbol).frame(width: 24)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(component.shape.title).font(.subheadline.weight(isOn ? .semibold : .regular))
                                Text(component.operation.title + (component.inverted ? ", inverted" : ""))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    StableMenu(key: "\(component.id)|\(component.operation.rawValue)|\(component.inverted)") {
                        Picker("Combine", selection: Binding(get: { component.operation }, set: { op in
                            model.updateComponent(component.id, live: false, label: "Mask \(op.title)") { $0.operation = op }
                        })) {
                            ForEach(PhotoEditMaskComponent.Operation.allCases) { op in Text(op.title).tag(op) }
                        }
                        Button(component.inverted ? "Don't Invert" : "Invert") {
                            model.updateComponent(component.id, live: false, label: "Invert Mask Part") { $0.inverted.toggle() }
                        }
                        Button(role: .destructive) { model.deleteComponent(component.id) } label: { Text("Delete") }
                    } label: {
                        Image(systemName: "slider.horizontal.3").frame(width: HitTarget.minimum, height: HitTarget.minimum)
                    }
                    .equatable()
                    .accessibilityLabel("\(component.shape.title) options")
                }
                .padding(.horizontal, Spacing.s)
                .background(isOn ? Color.white.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            }
            HStack {
                newMaskMenu(title: "Add") { kind in model.addComponent(kind, operation: .add) }
                newMaskMenu(title: "Subtract") { kind in model.addComponent(kind, operation: .subtract) }
                newMaskMenu(title: "Intersect") { kind in model.addComponent(kind, operation: .intersect) }
            }
        }
    }
}

/// Settings of one part of a mask.
struct PhotoEditorMaskComponentEditor: View {
    @Bindable var model: PhotoEditorModel
    let component: PhotoEditMaskComponent

    private func spec(_ id: String, _ title: String, _ range: ClosedRange<Double>, _ def: Double, _ style: PhotoEditValueStyle = .amount, _ hint: String = "") -> PhotoEditParamSpec {
        PhotoEditParamSpec(param: PhotoEditParam("mask.\(id)"), title: title, section: .local, range: range, defaultValue: def, style: style, hint: hint)
    }

    private func slider(_ s: PhotoEditParamSpec, _ value: Double, formatted: String? = nil, label: String, set: @escaping (Double, inout PhotoEditMaskComponent) -> Void) -> some View {
        PhotoEditSlider(spec: s, value: value, formatted: formatted,
                        onChange: { v in model.updateComponent(component.id, live: true) { set(v, &$0) } },
                        onCommit: { model.commit(label) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            switch component.shape {
            case .linear:
                hint("Drag the two handles on the photo: full effect at the solid line, none at the dashed one.")
            case .radial(let centre, let rx, let ry, let rotation, let feather):
                hint("Drag the centre to move the ellipse and the edge handles to size it.")
                slider(spec("feather", "Feather", 0...100, 50), feather * 100, label: "Mask Feather") { v, c in
                    c.shape = .radial(centre: centre, radiusX: rx, radiusY: ry, rotation: rotation, feather: v / 100)
                }
                slider(spec("rotation", "Rotation", -90...90, 0, .hueDegrees), rotation, label: "Mask Rotation") { v, c in
                    c.shape = .radial(centre: centre, radiusX: rx, radiusY: ry, rotation: v, feather: feather)
                }
            case .brush(let strokes):
                brushControls(strokes: strokes)
            case .luminance(let low, let high, let feather):
                slider(spec("low", "Darkest Tone", 0...100, 0), low * 100, label: "Luminance Range") { v, c in
                    c.shape = .luminance(low: min(v / 100, high - 0.01), high: high, feather: feather)
                }
                slider(spec("high", "Brightest Tone", 0...100, 100), high * 100, label: "Luminance Range") { v, c in
                    c.shape = .luminance(low: low, high: max(v / 100, low + 0.01), feather: feather)
                }
                slider(spec("lumFeather", "Smoothness", 0...50, 10), feather * 100, label: "Luminance Smoothness") { v, c in
                    c.shape = .luminance(low: low, high: high, feather: v / 100)
                }
            case .color(let hue, let width, let minSaturation, let feather):
                HStack {
                    Circle().fill(Color(hue: hue / 360, saturation: 0.8, brightness: 0.9)).frame(width: 22, height: 22)
                        .accessibilityHidden(true)
                    Button {
                        model.canvasTool = model.canvasTool == .maskColorPicker ? .none : .maskColorPicker
                    } label: {
                        Label(model.canvasTool == .maskColorPicker ? "Tap a Colour on the Photo" : "Pick Color", systemImage: "eyedropper")
                            .font(.footnote)
                    }
                    .buttonStyle(.bordered)
                }
                slider(spec("hue", "Hue", 0...360, 210, .hueDegrees), hue, label: "Mask Hue") { v, c in
                    c.shape = .color(hue: v, width: width, minSaturation: minSaturation, feather: feather)
                }
                slider(spec("width", "Hue Range", 5...180, 40, .hueDegrees), width, label: "Mask Hue Range") { v, c in
                    c.shape = .color(hue: hue, width: v, minSaturation: minSaturation, feather: feather)
                }
                slider(spec("minSat", "Minimum Saturation", 0...100, 12), minSaturation * 100, label: "Mask Saturation") { v, c in
                    c.shape = .color(hue: hue, width: width, minSaturation: v / 100, feather: feather)
                }
                slider(spec("colFeather", "Smoothness", 0...100, 40), feather * 100, label: "Mask Smoothness") { v, c in
                    c.shape = .color(hue: hue, width: width, minSaturation: minSaturation, feather: v / 100)
                }
            case .ai(let kind):
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(kind.explanation).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let status = model.aiStatusText(kind) {
                        Label(status, systemImage: model.aiMasks[kind == .background ? .subject : kind] == nil ? "exclamationmark.circle" : "checkmark.circle")
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button("Look Again") { model.retryAIMask(kind) }
                        .font(.footnote)
                        .buttonStyle(.bordered)
                }
            }
            slider(spec("partOpacity", "Strength of This Part", 0...100, 100), component.opacity * 100, label: "Mask Part Strength") { v, c in
                c.opacity = v / 100
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func brushControls(strokes: [PhotoEditBrushStroke]) -> some View {
        let size = spec("size", "Size", 0.5...20, 4, .decimal, "Brush radius as a percent of the photo's longer side.")
        let feather = spec("brushFeather", "Feather", 0...100, 50)
        let flow = spec("flow", "Flow", 5...100, 80)
        return VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.s) {
                Toggle(isOn: $model.isPainting) { Label("Paint", systemImage: "paintbrush.pointed") }
                    .toggleStyle(.button)
                Toggle(isOn: $model.brush.erase) { Label("Erase", systemImage: "eraser") }
                    .toggleStyle(.button)
                Spacer(minLength: 0)
                Button("Clear") { model.clearStrokes() }
                    .disabled(strokes.isEmpty)
            }
            .font(.footnote)
            PhotoEditSlider(spec: size, value: model.brush.radius * 100, formatted: String(format: "%.1f%%", model.brush.radius * 100),
                            onChange: { model.brush.radius = $0 / 100 }, onCommit: {})
            PhotoEditSlider(spec: feather, value: model.brush.feather * 100, onChange: { model.brush.feather = $0 / 100 }, onCommit: {})
            PhotoEditSlider(spec: flow, value: model.brush.flow * 100, onChange: { model.brush.flow = $0 / 100 }, onCommit: {})
            Toggle("Apple Pencil Pressure Changes Size", isOn: $model.brush.pressureSize).font(.footnote)
            hint(model.isPainting ? "Paint on the photo. Pinch and drag are off while painting." : "Turn on Paint, then paint on the photo. With VoiceOver, use Luminance, Color or AI masks instead.")
        }
    }
}

/// Handles of the selected mask part drawn on the photo, the brush, and the colour picker.
struct PhotoEditorMaskOverlay: View {
    @Bindable var model: PhotoEditorModel
    let frame: CGRect

    private func viewPoint(_ source: PhotoEditPoint) -> CGPoint {
        let p = model.viewPoint(fromSource: source)
        return CGPoint(x: frame.minX + CGFloat(p.x) * frame.width, y: frame.minY + CGFloat(p.y) * frame.height)
    }

    private func normalised(_ location: CGPoint) -> PhotoEditPoint {
        PhotoEditPoint(x: Double((location.x - frame.minX) / max(frame.width, 1)), y: Double((location.y - frame.minY) / max(frame.height, 1)))
    }

    /// A brush touch, kept just around the photo: a drag can carry on well past the canvas.
    private func brushPoint(_ location: CGPoint) -> PhotoEditPoint {
        let p = normalised(location)
        return PhotoEditPoint(x: min(max(p.x, -0.05), 1.05), y: min(max(p.y, -0.05), 1.05))
    }

    var body: some View {
        ZStack {
            if let component = model.selectedComponent {
                switch component.shape {
                case .linear(let start, let end):
                    linearHandles(component, start: start, end: end)
                case .radial(let centre, let rx, let ry, let rotation, let feather):
                    radialHandles(component, centre: centre, rx: rx, ry: ry, rotation: rotation, feather: feather)
                case .brush:
                    if model.isPainting {
                        PhotoEditBrushCapture { phase, location, pressure in
                            let p = brushPoint(location)
                            switch phase {
                            case .began: model.beginStroke(atView: p, pressure: pressure)
                            case .moved: model.continueStroke(atView: p, pressure: pressure)
                            case .ended: model.endStroke()
                            }
                        }
                        .accessibilityLabel("Brush canvas")
                        .accessibilityHint("Paints the mask. Not usable with VoiceOver; use a Luminance, Color or AI mask instead.")
                    }
                default:
                    EmptyView()
                }
            }
            if model.canvasTool == .maskColorPicker {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { tap in model.pickMaskColor(atView: normalised(tap.location)) })
                    .accessibilityLabel("Color picker")
                    .accessibilityHint("Tap the colour the mask should select.")
                    .accessibilityAddTraits(.allowsDirectInteraction)
            }
        }
    }

    // MARK: Linear

    /// Points `distance` either side of `p` across the direction a->b, in view coordinates.
    private func across(_ p: CGPoint, a: CGPoint, b: CGPoint, length: CGFloat) -> (CGPoint, CGPoint) {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = max(hypot(dx, dy), 1)
        let nx = -dy / len * length, ny = dx / len * length
        return (CGPoint(x: p.x + nx, y: p.y + ny), CGPoint(x: p.x - nx, y: p.y - ny))
    }

    private func linearHandles(_ component: PhotoEditMaskComponent, start: PhotoEditPoint, end: PhotoEditPoint) -> some View {
        let a = viewPoint(start), b = viewPoint(end)
        let span = max(frame.width, frame.height)
        let (a1, a2) = across(a, a: a, b: b, length: span)
        let (b1, b2) = across(b, a: a, b: b, length: span)
        return ZStack {
            Path { p in p.move(to: a1); p.addLine(to: a2) }
                .stroke(Color.white, lineWidth: 1.5)
            Path { p in p.move(to: b1); p.addLine(to: b2) }
                .stroke(Color.white, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            Path { p in p.move(to: a); p.addLine(to: b) }
                .stroke(Color.white.opacity(0.6), lineWidth: 1)
            handle(at: a, filled: true) { location in
                let s = model.sourcePoint(fromView: normalised(location))
                return { $0.shape = .linear(start: s, end: end) }
            }
            .accessibilityLabel("Gradient start")
            handle(at: b, filled: false) { location in
                let s = model.sourcePoint(fromView: normalised(location))
                return { $0.shape = .linear(start: start, end: s) }
            }
            .accessibilityLabel("Gradient end")
        }
        .clipped()
    }

    // MARK: Radial

    /// The ellipse's point at `angle` (radians) in the original's pixels, normalised.
    private func ellipsePoint(centre: PhotoEditPoint, rx: Double, ry: Double, rotation: Double, angle: Double, scale: Double = 1) -> PhotoEditPoint {
        PhotoEditMaskRenderer.ellipsePoint(centre: centre, radiusX: rx, radiusY: ry, rotation: rotation, angle: angle,
                                           size: model.fullSize, scale: scale)
    }

    private func radialHandles(_ component: PhotoEditMaskComponent, centre: PhotoEditPoint, rx: Double, ry: Double, rotation: Double, feather: Double) -> some View {
        let outline = Path { p in
            for i in 0...64 {
                let pt = viewPoint(ellipsePoint(centre: centre, rx: rx, ry: ry, rotation: rotation, angle: Double(i) / 64 * 2 * .pi))
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
        }
        let inner = Path { p in
            for i in 0...64 {
                let pt = viewPoint(ellipsePoint(centre: centre, rx: rx, ry: ry, rotation: rotation, angle: Double(i) / 64 * 2 * .pi, scale: max(0.001, 1 - feather)))
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
        }
        let w = Double(model.fullSize.width), h = Double(model.fullSize.height)
        return ZStack {
            outline.stroke(Color.white, lineWidth: 1.5)
            inner.stroke(Color.white.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            handle(at: viewPoint(centre), filled: true) { location in
                let s = model.sourcePoint(fromView: normalised(location))
                return { $0.shape = .radial(centre: s, radiusX: rx, radiusY: ry, rotation: rotation, feather: feather) }
            }
            .accessibilityLabel("Ellipse centre")
            handle(at: viewPoint(ellipsePoint(centre: centre, rx: rx, ry: ry, rotation: rotation, angle: 0)), filled: false) { location in
                let s = model.sourcePoint(fromView: normalised(location))
                let d = hypot((s.x - centre.x) * w, (s.y - centre.y) * h)
                return { $0.shape = .radial(centre: centre, radiusX: max(d / max(w, 1), 0.01), radiusY: ry, rotation: rotation, feather: feather) }
            }
            .accessibilityLabel("Ellipse width")
            handle(at: viewPoint(ellipsePoint(centre: centre, rx: rx, ry: ry, rotation: rotation, angle: .pi / 2)), filled: false) { location in
                let s = model.sourcePoint(fromView: normalised(location))
                let d = hypot((s.x - centre.x) * w, (s.y - centre.y) * h)
                return { $0.shape = .radial(centre: centre, radiusX: rx, radiusY: max(d / max(h, 1), 0.01), rotation: rotation, feather: feather) }
            }
            .accessibilityLabel("Ellipse height")
        }
    }

    // MARK: Handle

    /// A draggable handle; `change` turns a drag location into an edit of the selected part.
    private func handle(at point: CGPoint, filled: Bool, change: @escaping (CGPoint) -> (inout PhotoEditMaskComponent) -> Void) -> some View {
        Circle()
            .fill(filled ? Color.white : Color.black.opacity(0.4))
            .overlay(Circle().stroke(Color.white, lineWidth: 2))
            .frame(width: 18, height: 18)
            .frame(width: HitTarget.minimum, height: HitTarget.minimum)
            .contentShape(Rectangle())
            .position(point)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(PhotoEditorCanvas.space))
                .onChanged { drag in
                    guard let id = model.selectedComponent?.id else { return }
                    let edit = change(drag.location)
                    model.updateComponent(id, live: true) { edit(&$0) }
                }
                .onEnded { _ in model.commit("Move Mask") })
    }
}

/// Touch capture for painting, with Apple Pencil pressure and coalesced touches.
struct PhotoEditBrushCapture: UIViewRepresentable {
    enum Phase { case began, moved, ended }
    var onTouch: (Phase, CGPoint, Double) -> Void

    func makeUIView(context: Context) -> CaptureView {
        let view = CaptureView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = false
        view.handler = onTouch
        return view
    }

    func updateUIView(_ view: CaptureView, context: Context) {
        view.handler = onTouch
    }

    final class CaptureView: UIView {
        var handler: ((Phase, CGPoint, Double) -> Void)?
        private var active: UITouch?

        private func pressure(_ touch: UITouch) -> Double {
            guard touch.type == .pencil, touch.maximumPossibleForce > 0 else { return 1 }
            return Double(min(max(touch.force / touch.maximumPossibleForce, 0.05), 1))
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard active == nil, let touch = touches.first else { return }
            active = touch
            handler?(.began, touch.location(in: self), pressure(touch))
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = active, touches.contains(touch) else { return }
            for t in event?.coalescedTouches(for: touch) ?? [touch] {
                handler?(.moved, t.location(in: self), pressure(t))
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = active, touches.contains(touch) else { return }
            active = nil
            handler?(.ended, touch.location(in: self), pressure(touch))
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            touchesEnded(touches, with: event)
        }
    }
}
