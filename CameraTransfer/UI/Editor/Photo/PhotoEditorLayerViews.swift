import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Retouch

struct PhotoEditorRetouchPanel: View {
    @Bindable var model: PhotoEditorModel
    let layout: PhotoEditPanelLayout

    private static let sizeSpec = PhotoEditParamSpec(param: "retouch.size", title: "Size", section: .retouch, range: 0.3...10, defaultValue: 2,
                                                     style: .decimal, hint: "Circle radius as a percent of the photo's longer side.")
    private static let featherSpec = PhotoEditParamSpec(param: "retouch.feather", title: "Feather", section: .retouch, range: 0...100, defaultValue: 50,
                                                        style: .amount, hint: "How soft the circle's edge is.")
    private static let opacitySpec = PhotoEditParamSpec(param: "retouch.opacity", title: "Opacity", section: .retouch, range: 0...100, defaultValue: 100,
                                                        style: .amount, hint: "How strongly the repair covers the area.")

    private var toolHint: String {
        switch model.retouchTool {
        case .heal: return "Tap the spot to repair, then drag the dashed circle to a clean area. Heal copies that area's texture and keeps the spot's own colour and brightness. Works best on even areas; it does not invent new content."
        case .clone: return "Tap the area to cover, then drag the dashed circle to what should be copied there. An exact copy."
        case .spot: return "Tap a spot or dust mark; the app picks a matching area nearby to heal from. Check the result and drag the dashed circle if needed."
        case .redEye: return "Tap a red pupil, or let Vision find the eyes. Only red areas inside the circle change."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Picker("Tool", selection: $model.retouchTool) {
                ForEach(PhotoEditRetouchOperation.Kind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            Text(toolHint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if model.retouchTool == .redEye {
                Button {
                    Task { await model.autoRedEye() }
                } label: {
                    Label("Find Eyes with Vision", systemImage: "eye")
                }
                .buttonStyle(.bordered)
                .disabled(model.isAnalysing)
            }
            PhotoEditSlider(spec: Self.sizeSpec, value: (model.selectedRetouch?.radius ?? model.retouchRadius) * 100,
                            formatted: String(format: "%.1f%%", (model.selectedRetouch?.radius ?? model.retouchRadius) * 100),
                            onChange: { v in
                                model.retouchRadius = v / 100
                                if let id = model.selectedRetouchID { model.updateRetouch(id, live: true) { $0.radius = v / 100 } }
                            },
                            onCommit: { if model.selectedRetouchID != nil { model.commit("Retouch Size") } })
            if layout == .list || model.selectedRetouch != nil {
                PhotoEditSlider(spec: Self.featherSpec, value: (model.selectedRetouch?.feather ?? model.retouchFeather) * 100,
                                onChange: { v in
                                    model.retouchFeather = v / 100
                                    if let id = model.selectedRetouchID { model.updateRetouch(id, live: true) { $0.feather = v / 100 } }
                                },
                                onCommit: { if model.selectedRetouchID != nil { model.commit("Retouch Feather") } })
            }
            if let op = model.selectedRetouch {
                let number = (model.document.retouch.firstIndex(where: { $0.id == op.id }) ?? 0) + 1
                PhotoEditSlider(spec: Self.opacitySpec, value: op.opacity * 100,
                                onChange: { v in model.updateRetouch(op.id, live: true) { $0.opacity = v / 100 } },
                                onCommit: { model.commit("Retouch Opacity") })
                HStack {
                    Text("\(op.kind.title) \(number) of \(model.document.retouch.count)")
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("Done") { model.selectedRetouchID = nil }
                        .font(.footnote)
                    Button(role: .destructive) { model.deleteRetouch(op.id) } label: { Text("Delete") }
                        .font(.footnote)
                }
            }
            if !model.document.retouch.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.xs) {
                        ForEach(Array(model.document.retouch.enumerated()), id: \.element.id) { index, op in
                            Button {
                                model.selectedRetouchID = op.id
                            } label: {
                                Label("\(index + 1)", systemImage: op.kind.symbol)
                                    .font(.caption)
                                    .padding(.horizontal, Spacing.s)
                                    .frame(minHeight: 32)
                                    .background(op.id == model.selectedRetouchID ? Color.white.opacity(0.25) : Color.white.opacity(0.08), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .frame(minHeight: HitTarget.minimum)
                            .accessibilityLabel("\(op.kind.title) \(index + 1)")
                            .accessibilityAddTraits(op.id == model.selectedRetouchID ? .isSelected : [])
                        }
                    }
                }
            }
        }
        .padding(.horizontal, layout == .compact ? Spacing.l : 0)
    }
}

/// Retouch circles on the photo: tap to add, drag the target or the dashed source circle.
struct PhotoEditorRetouchOverlay: View {
    @Bindable var model: PhotoEditorModel
    let frame: CGRect

    private func viewPoint(_ source: PhotoEditPoint) -> CGPoint {
        let p = model.viewPoint(fromSource: source)
        return CGPoint(x: frame.minX + CGFloat(p.x) * frame.width, y: frame.minY + CGFloat(p.y) * frame.height)
    }

    private func normalised(_ location: CGPoint) -> PhotoEditPoint {
        PhotoEditPoint(x: Double((location.x - frame.minX) / max(frame.width, 1)), y: Double((location.y - frame.minY) / max(frame.height, 1)))
    }

    /// Radius on screen of a radius given as a fraction of the original's long side.
    private func viewRadius(_ r: Double) -> CGFloat {
        guard model.fullSize.width > 0 else { return 10 }
        let out = PhotoEditGeometryMath.outputSize(source: model.fullSize, geometry: model.document.geometry)
        let long = Double(max(model.fullSize.width, model.fullSize.height))
        return CGFloat(r * long / max(Double(out.width), 1)) * frame.width
    }

    var body: some View {
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    model.addRetouch(atView: normalised(tap.location))
                })
                .accessibilityLabel("Photo for retouching")
                .accessibilityHint("Tap a spot to repair it.")
                .accessibilityAddTraits(.allowsDirectInteraction)
            ForEach(model.document.retouch) { op in
                let selected = op.id == model.selectedRetouchID
                let r = viewRadius(op.radius)
                let target = viewPoint(op.target)
                if selected, let source = op.source {
                    let s = viewPoint(source)
                    Path { p in p.move(to: s); p.addLine(to: target) }
                        .stroke(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .allowsHitTesting(false)
                    circle(at: s, radius: r, dashed: true)
                        .gesture(drag(op.id, moveSource: true))
                        .accessibilityLabel("\(op.kind.title) source")
                }
                circle(at: target, radius: r, dashed: false, selected: selected)
                    .gesture(drag(op.id, moveSource: false))
                    .simultaneousGesture(TapGesture().onEnded { model.selectedRetouchID = op.id })
                    .accessibilityLabel("\(op.kind.title) area")
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func circle(at p: CGPoint, radius: CGFloat, dashed: Bool, selected: Bool = true) -> some View {
        Circle()
            .stroke(Color.white.opacity(selected ? 1 : 0.5), style: StrokeStyle(lineWidth: selected ? 2 : 1, dash: dashed ? [5, 4] : []))
            .frame(width: max(radius * 2, 8), height: max(radius * 2, 8))
            .frame(width: max(radius * 2, HitTarget.minimum), height: max(radius * 2, HitTarget.minimum))
            .contentShape(Circle())
            .position(p)
    }

    private func drag(_ id: UUID, moveSource: Bool) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(PhotoEditorCanvas.space))
            .onChanged { value in
                model.selectedRetouchID = id
                let s = model.sourcePoint(fromView: normalised(value.location))
                model.updateRetouch(id, live: true) { op in
                    if moveSource { op.source = s } else {
                        // Moving the target moves its source with it.
                        if let old = op.source {
                            op.source = PhotoEditPoint(x: old.x + s.x - op.target.x, y: old.y + s.y - op.target.y)
                        }
                        op.target = s
                    }
                }
            }
            .onEnded { _ in model.commit(moveSource ? "Move Retouch Source" : "Move Retouch") }
    }
}

// MARK: - Layers

struct PhotoEditorLayersPanel: View {
    @Bindable var model: PhotoEditorModel
    let layout: PhotoEditPanelLayout
    @State private var pickedItem: PhotosPickerItem?

    private static let fonts: [(String, String)] = [("System", "system"), ("Georgia", "Georgia"), ("Avenir Next", "AvenirNext-Regular"),
                                                    ("Futura", "Futura-Medium"), ("Baskerville", "Baskerville"), ("Didot", "Didot"),
                                                    ("Menlo", "Menlo-Regular"), ("Snell Roundhand", "SnellRoundhand")]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.s) {
                Button { model.addTextLayer() } label: { Label("Text", systemImage: "textformat") }
                Menu {
                    ForEach(PhotoEditShapeContent.Kind.allCases) { kind in
                        Button(kind.title) { model.addShapeLayer(kind) }
                    }
                } label: { Label("Shape", systemImage: "square.on.circle") }
                PhotosPicker(selection: $pickedItem, matching: .images, photoLibrary: .shared()) {
                    Label("Image", systemImage: "photo.badge.plus")
                }
            }
            .buttonStyle(.bordered)
            .font(.footnote)
            .onChange(of: pickedItem) { _, item in
                guard let item else { return }
                Task {
                    defer { pickedItem = nil }
                    if let id = item.itemIdentifier, PhotoAccess.canReadOwnAssets {
                        // Through PhotoKit, so the app's offline setting for iCloud originals applies.
                        if let picked = await PhotoEditOriginal.imageData(forAsset: id) {
                            model.addImageLayer(data: picked.0, fileExtension: picked.1)
                        } else {
                            model.show("The picked photo is not on this device (only in iCloud), and downloading from iCloud is off in this app's settings.", error: true)
                        }
                    } else if let data = try? await item.loadTransferable(type: Data.self) {
                        let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "heic"
                        model.addImageLayer(data: data, fileExtension: ext)
                    } else {
                        model.show("The picked image could not be loaded.", error: true)
                    }
                }
            }
            if model.document.layers.isEmpty {
                Text("Add text, a shape or another photo on top. Layers are drawn above the adjusted photo with their own opacity and blend mode.")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                layerList
            }
            if let layer = model.selectedLayer {
                PhotoEditorLayerEditor(model: model, layer: layer, fonts: Self.fonts)
            }
        }
        .padding(.horizontal, layout == .compact ? Spacing.l : 0)
    }

    private var layerList: some View {
        VStack(spacing: Spacing.xs) {
            ForEach(model.document.layers.reversed()) { layer in
                let isOn = layer.id == model.selectedLayerID
                HStack(spacing: Spacing.s) {
                    Button {
                        model.updateLayer(layer.id, live: false, label: layer.isVisible ? "Hide Layer" : "Show Layer") { $0.isVisible.toggle() }
                    } label: {
                        Image(systemName: layer.isVisible ? "eye" : "eye.slash").frame(width: HitTarget.minimum, height: HitTarget.minimum)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(layer.isVisible ? "Hide \(layer.name)" : "Show \(layer.name)")
                    Button {
                        model.selectedLayerID = layer.id
                    } label: {
                        HStack {
                            Image(systemName: layer.content.symbol)
                            Text(layer.name).lineLimit(1)
                            Text(layer.blendMode == .normal ? "" : layer.blendMode.title).font(.caption).foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    Button { model.moveLayer(layer.id, up: true) } label: { Image(systemName: "chevron.up") }
                        .frame(width: 36, height: HitTarget.minimum)
                        .accessibilityLabel("Bring Forward")
                    Button { model.moveLayer(layer.id, up: false) } label: { Image(systemName: "chevron.down") }
                        .frame(width: 36, height: HitTarget.minimum)
                        .accessibilityLabel("Send Backward")
                }
                .font(.subheadline)
                .padding(.horizontal, Spacing.xs)
                .background(isOn ? Color.white.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

struct PhotoEditorLayerEditor: View {
    @Bindable var model: PhotoEditorModel
    let layer: PhotoEditLayer
    let fonts: [(String, String)]

    private func spec(_ id: String, _ title: String, _ range: ClosedRange<Double>, _ def: Double, _ style: PhotoEditValueStyle = .amount) -> PhotoEditParamSpec {
        PhotoEditParamSpec(param: PhotoEditParam("layer.\(id)"), title: title, section: .layers, range: range, defaultValue: def, style: style, hint: "")
    }

    private func slider(_ s: PhotoEditParamSpec, _ value: Double, label: String, formatted: String? = nil, set: @escaping (inout PhotoEditLayer, Double) -> Void) -> some View {
        PhotoEditSlider(spec: s, value: value, formatted: formatted,
                        onChange: { v in model.updateLayer(layer.id, live: true) { set(&$0, v) } },
                        onCommit: { model.commit(label) })
    }

    private func colorBinding(_ get: @escaping (PhotoEditLayer) -> PhotoEditColor?, _ set: @escaping (inout PhotoEditLayer, PhotoEditColor) -> Void) -> Binding<Color> {
        Binding(get: {
            let c = get(layer) ?? .white
            return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
        }, set: { colour in
            let resolved = UIColor(colour)
            var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
            resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
            model.updateLayer(layer.id, live: false, label: "Layer Color") { set(&$0, PhotoEditColor(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))) }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            switch layer.content {
            case .text(let text):
                TextField("Text", text: Binding(get: { text.text }, set: { value in
                    model.updateLayer(layer.id, live: true) { if case .text(var t) = $0.content { t.text = value; $0.content = .text(t) } }
                }), axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .onSubmit { model.commit("Edit Text") }
                HStack {
                    Picker("Font", selection: Binding(get: { text.fontName }, set: { name in
                        model.updateLayer(layer.id, live: false, label: "Font") { if case .text(var t) = $0.content { t.fontName = name; $0.content = .text(t) } }
                    })) {
                        ForEach(fonts, id: \.1) { font in Text(font.0).tag(font.1) }
                    }
                    Toggle(isOn: Binding(get: { text.bold }, set: { on in
                        model.updateLayer(layer.id, live: false, label: "Bold") { if case .text(var t) = $0.content { t.bold = on; $0.content = .text(t) } }
                    })) { Image(systemName: "bold") }.toggleStyle(.button).accessibilityLabel("Bold")
                    Toggle(isOn: Binding(get: { text.italic }, set: { on in
                        model.updateLayer(layer.id, live: false, label: "Italic") { if case .text(var t) = $0.content { t.italic = on; $0.content = .text(t) } }
                    })) { Image(systemName: "italic") }.toggleStyle(.button).accessibilityLabel("Italic")
                    Toggle(isOn: Binding(get: { text.shadow }, set: { on in
                        model.updateLayer(layer.id, live: false, label: "Text Shadow") { if case .text(var t) = $0.content { t.shadow = on; $0.content = .text(t) } }
                    })) { Text("Shadow").font(.caption) }.toggleStyle(.button)
                }
                ColorPicker("Text Color", selection: colorBinding({ if case .text(let t) = $0.content { return t.color } else { return nil } }, { layer, c in
                    if case .text(var t) = layer.content { t.color = c; layer.content = .text(t) }
                }))
                slider(spec("textSize", "Text Size", 1...30, 6, .decimal), text.size * 100, label: "Text Size", formatted: String(format: "%.1f", text.size * 100)) { l, v in
                    if case .text(var t) = l.content { t.size = v / 100; l.content = .text(t) }
                }
            case .shape(let shape):
                Picker("Shape", selection: Binding(get: { shape.kind }, set: { kind in
                    model.updateLayer(layer.id, live: false, label: "Shape") { if case .shape(var s) = $0.content { s.kind = kind; $0.content = .shape(s) } }
                })) {
                    ForEach(PhotoEditShapeContent.Kind.allCases) { k in Text(k.title).tag(k) }
                }
                .pickerStyle(.segmented)
                ColorPicker("Line Color", selection: colorBinding({ if case .shape(let s) = $0.content { return s.stroke } else { return nil } }, { layer, c in
                    if case .shape(var s) = layer.content { s.stroke = c; layer.content = .shape(s) }
                }))
                Toggle("Fill", isOn: Binding(get: { shape.fill != nil }, set: { on in
                    model.updateLayer(layer.id, live: false, label: "Fill") { if case .shape(var s) = $0.content { s.fill = on ? PhotoEditColor(red: 1, green: 1, blue: 1, alpha: 0.4) : nil; $0.content = .shape(s) } }
                }))
                if shape.fill != nil {
                    ColorPicker("Fill Color", selection: colorBinding({ if case .shape(let s) = $0.content { return s.fill } else { return nil } }, { layer, c in
                        if case .shape(var s) = layer.content { s.fill = c; layer.content = .shape(s) }
                    }))
                }
                slider(spec("line", "Line Width", 0.1...5, 0.6, .decimal), shape.lineWidth * 100, label: "Line Width") { l, v in
                    if case .shape(var s) = l.content { s.lineWidth = v / 100; l.content = .shape(s) }
                }
            case .image(let content):
                Toggle("Remove Background", isOn: Binding(get: { content.removeBackground }, set: { on in
                    model.updateLayer(layer.id, live: false, label: on ? "Remove Layer Background" : "Keep Layer Background") {
                        if case .image(var c) = $0.content { c.removeBackground = on; $0.content = .image(c) }
                    }
                }))
                Text("Uses Vision's subject mask on this device; check the edges.").font(.caption).foregroundStyle(.secondary)
            }
            Picker("Blend Mode", selection: Binding(get: { layer.blendMode }, set: { mode in
                model.updateLayer(layer.id, live: false, label: "Blend \(mode.title)") { $0.blendMode = mode }
            })) {
                ForEach(PhotoEditBlendMode.allCases) { mode in Text(mode.title).tag(mode) }
            }
            slider(spec("opacity", "Opacity", 0...100, 100), layer.opacity * 100, label: "Layer Opacity") { l, v in l.opacity = v / 100 }
            slider(spec("width", "Width", 2...200, 50), layer.width * 100, label: "Layer Size") { l, v in
                let ratio = l.height / max(l.width, 0.0001)
                l.width = v / 100
                l.height = l.width * ratio
            }
            slider(spec("rotation", "Rotation", -180...180, 0, .hueDegrees), layer.rotation, label: "Layer Rotation") { l, v in l.rotation = v.rounded() }
            HStack {
                Text("Drag the layer on the photo to move it.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(role: .destructive) { model.deleteLayer(layer.id) } label: { Text("Delete Layer") }
                    .font(.footnote)
            }
        }
    }
}

/// The selected layer's frame on the photo: drag inside to move it, drag the corner to resize.
struct PhotoEditorLayerOverlay: View {
    @Bindable var model: PhotoEditorModel
    let frame: CGRect
    @State private var startCentre: PhotoEditPoint?
    @State private var startSize: (Double, Double)?

    private func viewPoint(_ source: PhotoEditPoint) -> CGPoint {
        let p = model.viewPoint(fromSource: source)
        return CGPoint(x: frame.minX + CGFloat(p.x) * frame.width, y: frame.minY + CGFloat(p.y) * frame.height)
    }

    private func normalised(_ location: CGPoint) -> PhotoEditPoint {
        PhotoEditPoint(x: Double((location.x - frame.minX) / max(frame.width, 1)), y: Double((location.y - frame.minY) / max(frame.height, 1)))
    }

    /// The layer's corners on the original (normalised).
    private func corners(_ layer: PhotoEditLayer) -> [PhotoEditPoint] {
        let w = Double(max(model.fullSize.width, 1)), h = Double(max(model.fullSize.height, 1))
        let a = layer.rotation * .pi / 180
        let hw = layer.width * w / 2, hh = layer.height * h / 2
        return [(-hw, -hh), (hw, -hh), (hw, hh), (-hw, hh)].map { (dx, dy) in
            let x = layer.centre.x * w + dx * cos(a) - dy * sin(a)
            let y = layer.centre.y * h + dx * sin(a) + dy * cos(a)
            return PhotoEditPoint(x: x / w, y: y / h)
        }
    }

    var body: some View {
        if let layer = model.selectedLayer {
            let pts = corners(layer).map(viewPoint)
            ZStack {
                Path { p in
                    p.addLines(pts)
                    p.closeSubpath()
                }
                .stroke(Color.white, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                Path { p in
                    p.addLines(pts)
                    p.closeSubpath()
                }
                .fill(Color.white.opacity(0.001))
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(PhotoEditorCanvas.space))
                    .onChanged { value in
                        let start = startCentre ?? layer.centre
                        if startCentre == nil { startCentre = start }
                        let a = model.sourcePoint(fromView: normalised(value.startLocation))
                        let b = model.sourcePoint(fromView: normalised(value.location))
                        model.updateLayer(layer.id, live: true) { $0.centre = PhotoEditPoint(x: start.x + b.x - a.x, y: start.y + b.y - a.y) }
                    }
                    .onEnded { _ in
                        startCentre = nil
                        model.commit("Move Layer")
                    })
                .accessibilityLabel("\(layer.name) layer")
                .accessibilityHint("Drag to move. Size and rotation are in the layer settings.")
                Circle()
                    .fill(Color.white)
                    .frame(width: 18, height: 18)
                    .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                    .contentShape(Rectangle())
                    .position(pts[2])
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(PhotoEditorCanvas.space))
                        .onChanged { value in
                            let size = startSize ?? (layer.width, layer.height)
                            if startSize == nil { startSize = size }
                            let c = viewPoint(layer.centre)
                            let startDistance = hypot(value.startLocation.x - c.x, value.startLocation.y - c.y)
                            let distance = hypot(value.location.x - c.x, value.location.y - c.y)
                            let factor = Double(distance / max(startDistance, 1))
                            model.updateLayer(layer.id, live: true) {
                                $0.width = min(max(size.0 * factor, 0.02), 3)
                                $0.height = min(max(size.1 * factor, 0.02), 3)
                            }
                        }
                        .onEnded { _ in
                            startSize = nil
                            model.commit("Resize Layer")
                        })
                    .accessibilityHidden(true)
            }
        }
    }
}
