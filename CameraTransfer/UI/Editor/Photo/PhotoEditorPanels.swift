import SwiftUI

/// How a tool's controls are laid out: one slider at a time in thumb reach (phone), or every
/// control listed (iPad inspector, and on phones at the largest text sizes).
enum PhotoEditPanelLayout {
    case compact
    case list
}

/// The controls of one tool section.
struct PhotoEditorSectionPanel: View {
    @Bindable var model: PhotoEditorModel
    let section: PhotoEditSection
    let layout: PhotoEditPanelLayout

    var body: some View {
        switch section {
        case .rawDevelop: PhotoEditorRAWPanel(model: model, layout: layout)
        case .curve: curvePanel
        case .hsl: hslPanel
        case .grading: gradingPanel
        case .blackWhite: blackWhitePanel
        case .levels: levelsPanel
        case .color: colorPanel
        case .geometry: PhotoEditorGeometryPanel(model: model, layout: layout)
        case .local: PhotoEditorMasksPanel(model: model, layout: layout)
        case .retouch: PhotoEditorRetouchPanel(model: model, layout: layout)
        case .layers: PhotoEditorLayersPanel(model: model, layout: layout)
        case .detail: detailPanel
        case .optics: opticsPanel
        default: sliders(PhotoEditParams.specs(in: section))
        }
    }

    // MARK: Generic sliders

    private func slider(_ spec: PhotoEditParamSpec) -> some View {
        PhotoEditSlider(spec: spec, value: model.value(spec.param),
                        onChange: { model.setLive(spec.param, $0) },
                        onCommit: { model.commit(model.label(for: spec.param)) })
    }

    private func changed(_ param: PhotoEditParam) -> Bool {
        abs(model.value(param) - PhotoEditParams.defaultValue(param)) > 1e-9
    }

    @ViewBuilder
    private func sliders(_ specs: [PhotoEditParamSpec]) -> some View {
        if specs.isEmpty {
            EmptyView()
        } else if layout == .list {
            VStack(alignment: .leading, spacing: Spacing.m) {
                ForEach(specs) { spec in slider(spec) }
            }
        } else {
            let selected = selectedSpec(in: specs)
            VStack(spacing: Spacing.xs) {
                PhotoEditParamChips(specs: specs, selected: selected.param, isChanged: changed) { param in
                    model.selectedParam[section] = param
                }
                slider(selected)
                    .padding(.horizontal, Spacing.l)
            }
        }
    }

    private func selectedSpec(in specs: [PhotoEditParamSpec]) -> PhotoEditParamSpec {
        if let param = model.selectedParam[section], let spec = specs.first(where: { $0.param == param }) { return spec }
        return specs[0]
    }

    // MARK: Detail and optics

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, layout == .compact ? Spacing.l : 0)
    }

    private var detailPanel: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            sliders(PhotoEditParams.specs(in: .detail))
            note("The preview is reduced to the screen; pinch to 100% to judge sharpening and noise reduction on the full-resolution photo.")
        }
    }

    private var opticsPanel: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            sliders(PhotoEditParams.specs(in: .optics))
            note(model.isRAW
                 ? "Manual corrections. The RAW tool has the lens profile correction iOS offers for this camera."
                 : "Manual corrections: there are no lens profiles for JPEG and HEIC files. Distortion is an approximate radial correction.")
        }
    }

    // MARK: Color

    private var colorPanel: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            sliders(PhotoEditParams.specs(in: .color))
            Button {
                model.canvasTool = model.canvasTool == .whiteBalancePicker ? .none : .whiteBalancePicker
            } label: {
                Label(model.canvasTool == .whiteBalancePicker ? "Tap Something Neutral Grey or White" : "Pick Neutral Color",
                      systemImage: "eyedropper")
                    .font(.subheadline)
            }
            .buttonStyle(.ds(model.canvasTool == .whiteBalancePicker ? .primary : .secondary, fullWidth: false, compact: true))
            .padding(.horizontal, layout == .compact ? Spacing.l : 0)
            .accessibilityHint("Then tap a part of the photo that should be neutral grey or white; temperature and tint are set to make it neutral.")
        }
    }

    // MARK: Curve

    private var curvePanel: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Picker("Channel", selection: $model.curveChannel) {
                ForEach(PhotoEditCurves.Channel.allCases) { channel in
                    Text(channel.title).tag(channel)
                }
            }
            .pickerStyle(.segmented)
            let curve = model.group.curves[model.curveChannel]
            PhotoEditCurveEditor(curve: curve, channel: model.curveChannel, histogram: model.histogram,
                                 onChange: { model.setCurveLive($0) }, onCommit: { model.commit($0) })
                .frame(height: layout == .compact ? 180 : 280)
            if layout == .list {
                PhotoEditCurvePointList(curve: curve, onChange: { model.setCurveLive($0) }, onCommit: { model.commit($0) })
            }
            HStack {
                Text("Drag the line to add a point; double-tap a point to remove it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Reset \(model.curveChannel.title)") {
                    model.setCurveLive(.identity)
                    model.commit("Reset \(model.curveChannel.title) Curve")
                }
                .font(.footnote)
                .disabled(curve.isIdentity)
            }
        }
        .padding(.horizontal, layout == .compact ? Spacing.l : 0)
    }

    // MARK: HSL

    private var bandPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.s) {
                ForEach(PhotoEditHueBand.allCases) { band in
                    let isOn = model.hslBand == band
                    Button {
                        model.hslBand = band
                    } label: {
                        Circle()
                            .fill(Color(hue: band.centre / 360, saturation: 0.85, brightness: 0.9))
                            .frame(width: 26, height: 26)
                            .overlay(Circle().stroke(Color.white, lineWidth: isOn ? 3 : 0))
                            .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(band.title)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.horizontal, layout == .compact ? Spacing.l : 0)
        }
    }

    private var hslPanel: some View {
        let band = model.hslBand
        let specs = [PhotoEditParam.hslHue(band), .hslSaturation(band), .hslLuminance(band)].compactMap(\.spec)
        return VStack(alignment: .leading, spacing: Spacing.s) {
            bandPicker
            if layout == .list {
                ForEach(specs) { spec in slider(spec) }
            } else {
                Picker("Adjust", selection: $model.hslAttribute) {
                    Text("Hue").tag(0)
                    Text("Saturation").tag(1)
                    Text("Luminance").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Spacing.l)
                slider(specs[min(model.hslAttribute, 2)])
                    .padding(.horizontal, Spacing.l)
            }
        }
    }

    // MARK: Grading

    private var gradingPanel: some View {
        let range = model.gradingRange
        let hue = model.value(.gradeHue(range))
        let sat = model.value(.gradeSaturation(range))
        return VStack(alignment: .leading, spacing: Spacing.s) {
            Picker("Range", selection: $model.gradingRange) {
                ForEach(PhotoEditToneRange.allCases) { r in Text(r.title).tag(r) }
            }
            .pickerStyle(.segmented)
            HStack(alignment: .center, spacing: Spacing.l) {
                PhotoEditColorWheel(title: range.title, hue: hue, saturation: sat, onChange: { h, s in
                    model.setLive(.gradeHue(range), h)
                    model.setLive(.gradeSaturation(range), s)
                }, onCommit: {
                    model.commit("\(range.title) Color")
                })
                .frame(width: layout == .compact ? 110 : 180, height: layout == .compact ? 110 : 180)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if let spec = PhotoEditParam.gradeLuminance(range).spec { slider(spec) }
                    if layout == .list, let spec = PhotoEditParam.gradeSaturation(range).spec { slider(spec) }
                    if layout == .list, let spec = PhotoEditParam.gradeHue(range).spec { slider(spec) }
                }
            }
            if let blending = PhotoEditParam.gradeBlending.spec, let balance = PhotoEditParam.gradeBalance.spec {
                if layout == .list {
                    slider(blending)
                    slider(balance)
                } else {
                    HStack(spacing: Spacing.l) {
                        slider(blending)
                        slider(balance)
                    }
                }
            }
        }
        .padding(.horizontal, layout == .compact ? Spacing.l : 0)
    }

    // MARK: Black & White

    private var blackWhitePanel: some View {
        let isOn = model.value(.monochrome) >= 0.5
        return VStack(alignment: .leading, spacing: Spacing.s) {
            Toggle(isOn: Binding(get: { isOn }, set: { on in model.set(.monochrome, on ? 1 : 0) })) {
                Text("Black & White").font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, layout == .compact ? Spacing.l : 0)
            if isOn {
                sliders(PhotoEditHueBand.allCases.compactMap { PhotoEditParam.bwMix($0).spec })
            } else {
                Text("Turn on to mix the colours into grey tones; each colour's slider sets how bright it becomes.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, layout == .compact ? Spacing.l : 0)
            }
        }
    }

    // MARK: Levels

    private var levelsPanel: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .top, spacing: Spacing.m) {
                PhotoEditHistogramView(histogram: model.histogram)
                    .frame(height: layout == .compact ? 56 : 110)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                Toggle(isOn: Binding(get: { model.showClipping }, set: { model.setShowClipping($0) })) {
                    Text("Clipping").font(.footnote)
                }
                .toggleStyle(.button)
                .accessibilityHint("Shows pure white areas in red and pure black areas in blue on the photo.")
            }
            .padding(.horizontal, layout == .compact ? Spacing.l : 0)
            Text(PhotoEditHistogram.clippingSentence(highlights: model.histogram.highlightClipped, shadows: model.histogram.shadowClipped))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, layout == .compact ? Spacing.l : 0)
            sliders(PhotoEditParams.specs(in: .levels))
        }
    }
}

/// RAW develop: the system RAW decoder's own settings, applied when the file is decoded.
struct PhotoEditorRAWPanel: View {
    /// Points to the tool strip's own name for lens corrections.
    static let noLensProfileNote = "iOS has no lens profile for this camera\u{2019}s RAW files; use the \(PhotoEditSection.optics.title) tool (\(PhotoEditSection.optics.longTitle)) for a manual fix."
    @Bindable var model: PhotoEditorModel
    let layout: PhotoEditPanelLayout
    @State private var selected = 0

    private struct Item {
        let spec: PhotoEditParamSpec
        let value: Double
        let formatted: String?
        let set: (inout PhotoEditRAWDevelop, Double) -> Void
    }

    private var items: [Item] {
        guard let info = model.original?.rawInfo else { return [] }
        let d = model.document.develop
        func spec(_ id: String, _ title: String, _ range: ClosedRange<Double>, _ def: Double, _ style: PhotoEditValueStyle, _ hint: String) -> PhotoEditParamSpec {
            PhotoEditParamSpec(param: PhotoEditParam("raw.\(id)"), title: title, section: .rawDevelop, range: range, defaultValue: def, style: style, hint: hint)
        }
        var list: [Item] = []
        let kelvin = d.temperature ?? info.asShotTemperature
        list.append(Item(spec: spec("temperature", "Temperature", 2000...12000, info.asShotTemperature.rounded(), .decimal,
                                    "White balance in Kelvin. Double-tap to return to the camera's setting."),
                         value: kelvin, formatted: "\(Int(kelvin.rounded())) K" + (d.temperature == nil ? " (As Shot)" : ""),
                         set: { $0.temperature = abs($1 - info.asShotTemperature) < 1 ? nil : $1 }))
        let tint = d.tint ?? info.asShotTint
        list.append(Item(spec: spec("tint", "Tint", -150...150, info.asShotTint, .signed, "Green to magenta."),
                         value: tint, formatted: nil, set: { $0.tint = abs($1 - info.asShotTint) < 0.5 ? nil : $1 }))
        list.append(Item(spec: spec("exposure", "RAW Exposure", -2...2, 0, .ev, "Exposure during decoding; keeps highlights the file holds above white."),
                         value: d.exposure, formatted: nil, set: { $0.exposure = $1 }))
        list.append(Item(spec: spec("boost", "Tone Boost", 0...100, 100, .amount, "Strength of the camera-style tone curve; 0 is flat (linear)."),
                         value: d.boost * 100, formatted: nil, set: { $0.boost = $1 / 100 }))
        list.append(Item(spec: spec("boostShadows", "Shadow Boost", 0...100, 0, .amount, "Lifts the shadows during decoding."),
                         value: d.boostShadows * 100, formatted: nil, set: { $0.boostShadows = $1 / 100 }))
        if info.supportsLocalToneMap {
            list.append(Item(spec: spec("localToneMap", "Highlight & Shadow Recovery", 0...100, (info.defaultLocalToneMap * 100).rounded(), .amount,
                                        "The RAW decoder's local tone mapping."),
                             value: (d.localToneMap ?? info.defaultLocalToneMap) * 100, formatted: nil, set: { $0.localToneMap = $1 / 100 }))
        }
        if info.supportsLuminanceNoiseReduction {
            list.append(Item(spec: spec("lnr", "RAW Noise Reduction", 0...100, (info.defaultLuminanceNoiseReduction * 100).rounded(), .amount,
                                        "The decoder's luminance noise reduction."),
                             value: (d.luminanceNoiseReduction ?? info.defaultLuminanceNoiseReduction) * 100, formatted: nil,
                             set: { $0.luminanceNoiseReduction = $1 / 100 }))
        }
        if info.supportsColorNoiseReduction {
            list.append(Item(spec: spec("cnr", "RAW Color Noise Reduction", 0...100, (info.defaultColorNoiseReduction * 100).rounded(), .amount,
                                        "The decoder's colour noise reduction."),
                             value: (d.colorNoiseReduction ?? info.defaultColorNoiseReduction) * 100, formatted: nil,
                             set: { $0.colorNoiseReduction = $1 / 100 }))
        }
        return list
    }

    private func slider(_ item: Item) -> some View {
        PhotoEditSlider(spec: item.spec, value: item.value, formatted: item.formatted,
                        onChange: { v in model.setDevelopLive { item.set(&$0, v) } },
                        onCommit: { model.commitDevelop("\(item.spec.title) \(item.formatted ?? item.spec.format(item.value))") })
    }

    var body: some View {
        let list = items
        VStack(alignment: .leading, spacing: Spacing.s) {
            if list.isEmpty {
                Text("This photo is not a RAW file.").font(.footnote).foregroundStyle(.secondary)
            } else if layout == .list {
                ForEach(Array(list.enumerated()), id: \.offset) { _, item in slider(item) }
                lensToggle
            } else {
                PhotoEditParamChips(specs: list.map(\.spec), selected: list[min(selected, list.count - 1)].spec.param,
                                    isChanged: { _ in false }) { param in
                    selected = list.firstIndex { $0.spec.param == param } ?? 0
                }
                slider(list[min(selected, list.count - 1)])
                    .padding(.horizontal, Spacing.l)
                lensToggle
                    .padding(.horizontal, Spacing.l)
            }
        }
    }

    @ViewBuilder
    private var lensToggle: some View {
        if let info = model.original?.rawInfo {
            if info.supportsLensCorrection {
                Toggle(isOn: Binding(get: { model.document.develop.lensCorrection }, set: { on in
                    model.setDevelopLive { $0.lensCorrection = on }
                    model.commitDevelop(on ? "Lens Correction On" : "Lens Correction Off")
                })) {
                    Text("Lens Correction (from the file's lens profile)").font(.footnote)
                }
            } else {
                Text(Self.noLensProfileNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
