import SwiftUI
import CoreImage

/// Brush settings for painting masks.
struct PhotoEditBrushSettings: Equatable {
    /// Fraction of the photo's longer side.
    var radius = 0.04
    var feather = 0.5
    var flow = 0.8
    var erase = false
    /// Apple Pencil pressure changes the size.
    var pressureSize = true
}

extension PhotoEditorModel {
    // MARK: Groups

    /// The masked group being edited, if any.
    var localGroup: PhotoEditAdjustmentGroup? { groupIndex > 0 && groupIndex < document.groups.count ? document.groups[groupIndex] : nil }

    var selectedComponent: PhotoEditMaskComponent? {
        guard let mask = localGroup?.mask else { return nil }
        return mask.components.first { $0.id == selectedComponentID } ?? mask.components.last
    }

    /// The red overlay of the edited mask is shown.
    var wantsMaskOverlay: Bool { showMaskOverlay && groupIndex > 0 && (section == .local || isPainting) }

    func selectGroup(_ index: Int) {
        groupIndex = min(max(index, 0), document.groups.count - 1)
        selectedComponentID = localGroup?.mask?.components.last?.id
        isPainting = false
        requestRender(interactive: false)
    }

    /// A default shape of each kind, placed on what is shown (so it appears where the user looks,
    /// whatever the crop and rotation).
    func defaultShape(_ kind: PhotoEditMaskShapeKind) -> PhotoEditMaskShape {
        switch kind {
        case .linear:
            return .linear(start: sourcePoint(fromView: PhotoEditPoint(0.5, 0.15)), end: sourcePoint(fromView: PhotoEditPoint(0.5, 0.55)))
        case .radial:
            let aspect = fullSize.height > 0 ? Double(fullSize.width / fullSize.height) : 1
            return .radial(centre: sourcePoint(fromView: .centre), radiusX: 0.22, radiusY: 0.22 * aspect, rotation: 0, feather: 0.5)
        case .brush:
            return .brush(strokes: [])
        case .luminance:
            return .luminance(low: 0.65, high: 1, feather: 0.12)
        case .color:
            return .color(hue: 210, width: 40, minSaturation: 0.12, feather: 0.4)
        case .ai(let ai):
            return .ai(ai)
        }
    }

    /// A new masked adjustment group; the tool strip then edits it.
    func addMaskedGroup(_ kind: PhotoEditMaskShapeKind) {
        let shape = defaultShape(kind)
        let count = document.groups.count
        var group = PhotoEditAdjustmentGroup(name: "\(shape.title) \(count)")
        let component = PhotoEditMaskComponent(shape: shape)
        group.mask = PhotoEditMask(components: [component])
        document.groups.append(group)
        groupIndex = document.groups.count - 1
        selectedComponentID = component.id
        isPainting = kind == .brush
        commit("New Mask: \(shape.title)")
        prepareAIMasks()
    }

    func addComponent(_ kind: PhotoEditMaskShapeKind, operation: PhotoEditMaskComponent.Operation) {
        guard groupIndex > 0 else { return addMaskedGroup(kind) }
        let shape = defaultShape(kind)
        let component = PhotoEditMaskComponent(operation: operation, shape: shape)
        var mask = document.groups[groupIndex].mask ?? PhotoEditMask()
        mask.components.append(component)
        document.groups[groupIndex].mask = mask
        selectedComponentID = component.id
        isPainting = kind == .brush
        commit("\(operation.title) \(shape.title)")
        prepareAIMasks()
    }

    /// Changes the selected group's component `id`; live changes render fast and record nothing.
    func updateComponent(_ id: UUID, live: Bool, label: String = "Change Mask", _ change: (inout PhotoEditMaskComponent) -> Void) {
        guard groupIndex > 0, var mask = document.groups[groupIndex].mask,
              let index = mask.components.firstIndex(where: { $0.id == id }) else { return }
        change(&mask.components[index])
        document.groups[groupIndex].mask = mask
        if live { requestRender(interactive: true) } else { commit(label) }
    }

    func deleteComponent(_ id: UUID) {
        guard groupIndex > 0, var mask = document.groups[groupIndex].mask else { return }
        mask.components.removeAll { $0.id == id }
        document.groups[groupIndex].mask = mask
        selectedComponentID = mask.components.last?.id
        isPainting = false
        commit("Delete Mask Part")
    }

    func setMaskInverted(_ on: Bool) {
        guard groupIndex > 0 else { return }
        var mask = document.groups[groupIndex].mask ?? PhotoEditMask()
        mask.inverted = on
        document.groups[groupIndex].mask = mask
        commit(on ? "Invert Mask" : "Mask Not Inverted")
    }

    func setGroupEnabled(_ on: Bool) {
        document.groups[groupIndex].isEnabled = on
        commit(on ? "Show Adjustment" : "Hide Adjustment")
    }

    func setGroupOpacityLive(_ value: Double) {
        document.groups[groupIndex].opacity = min(max(value, 0), 1)
        requestRender(interactive: true)
    }

    func renameGroup(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard groupIndex > 0, !trimmed.isEmpty else { return }
        document.groups[groupIndex].name = trimmed
        commit("Rename Mask")
    }

    func duplicateGroup() {
        guard var copy = localGroup else { return }
        copy.id = UUID()
        copy.name += " Copy"
        if var mask = copy.mask {
            mask.components = mask.components.map { var c = $0; c.id = UUID(); return c }
            copy.mask = mask
        }
        document.groups.insert(copy, at: groupIndex + 1)
        groupIndex += 1
        selectedComponentID = copy.mask?.components.last?.id
        commit("Duplicate Mask")
    }

    func deleteGroup() {
        guard groupIndex > 0 else { return }
        document.groups.remove(at: groupIndex)
        groupIndex = 0
        selectedComponentID = nil
        isPainting = false
        commit("Delete Mask")
    }

    // MARK: Coordinates

    /// A normalised point on the shown photo -> the original (masks live there).
    func sourcePoint(fromView p: PhotoEditPoint) -> PhotoEditPoint {
        guard fullSize.width > 0 else { return p }
        return PhotoEditGeometryMath.sourcePoint(forOutput: p, source: fullSize, geometry: document.geometry, includeCrop: !isCropping)
    }

    func viewPoint(fromSource p: PhotoEditPoint) -> PhotoEditPoint {
        guard fullSize.width > 0 else { return p }
        return PhotoEditGeometryMath.outputPoint(forSource: p, source: fullSize, geometry: document.geometry, includeCrop: !isCropping)
    }

    // MARK: Brush

    /// Where a brush touch lands on the original. A touch dragged past a strong perspective's
    /// horizon maps to a point at or near infinity: such points are dropped, and the rest are kept
    /// within a photo's width of the edge, so a stored stroke never needs billions of dabs.
    func brushSourcePoint(fromView p: PhotoEditPoint) -> PhotoEditPoint? {
        let s = sourcePoint(fromView: p)
        guard s.x.isFinite, s.y.isFinite else { return nil }
        return PhotoEditPoint(x: min(max(s.x, -1), 2), y: min(max(s.y, -1), 2))
    }

    func beginStroke(atView p: PhotoEditPoint, pressure: Double) {
        guard let component = selectedComponent, case .brush(var strokes) = component.shape,
              let s = brushSourcePoint(fromView: p) else { return }
        strokes.append(PhotoEditBrushStroke(points: [PhotoEditBrushPoint(x: s.x, y: s.y, pressure: pressure)], radius: brush.radius,
                                            feather: brush.feather, flow: brush.flow, erase: brush.erase, pressureSize: brush.pressureSize))
        updateComponent(component.id, live: true) { $0.shape = .brush(strokes: strokes) }
    }

    func continueStroke(atView p: PhotoEditPoint, pressure: Double) {
        guard let component = selectedComponent, case .brush(var strokes) = component.shape, !strokes.isEmpty,
              let s = brushSourcePoint(fromView: p) else { return }
        if let last = strokes[strokes.count - 1].points.last,
           PhotoEditPoint(x: last.x, y: last.y).distance(to: s) < brush.radius * 0.1 { return }
        strokes[strokes.count - 1].points.append(PhotoEditBrushPoint(x: s.x, y: s.y, pressure: pressure))
        updateComponent(component.id, live: true) { $0.shape = .brush(strokes: strokes) }
    }

    func endStroke() {
        commit(brush.erase ? "Erase Mask" : "Paint Mask")
    }

    func clearStrokes() {
        guard let component = selectedComponent, case .brush = component.shape else { return }
        updateComponent(component.id, live: false, label: "Clear Brush") { $0.shape = .brush(strokes: []) }
    }

    // MARK: Colour range picker

    /// Sets the selected colour range to the hue at a point of the shown photo.
    func pickMaskColor(atView p: PhotoEditPoint) {
        guard let component = selectedComponent, case .color(_, let width, let minSaturation, let feather) = component.shape,
              let colour = previewColor(at: p) else { return }
        let hsl = PhotoEditColorMath.rgbToHSL(colour)
        let chroma = Double(colour.max() - colour.min())
        let threshold = min(minSaturation, chroma * 0.6)
        canvasTool = .none
        updateComponent(component.id, live: false, label: "Pick Mask Color") {
            $0.shape = .color(hue: Double(hsl.h), width: width, minSaturation: threshold, feather: feather)
        }
    }

    // MARK: AI masks

    /// Finds the AI masks the recipe uses (subject, people, sky) that are not found yet.
    func prepareAIMasks() {
        var needed: Set<PhotoEditAIMaskKind> = []
        for group in document.groups.dropFirst() {
            needed.formUnion(group.mask?.aiKinds ?? [])
        }
        needed.remove(.background)
        for kind in needed where aiMasks[kind] == nil && !aiTasks.contains(kind) && aiStatus[kind] == nil {
            findAIMask(kind)
        }
    }

    /// The subject mask, found now if needed (for background removal on export).
    func subjectMask() async -> CIImage? {
        if let mask = aiMasks[.subject] { return mask }
        guard let source = analysisSource else { return nil }
        let service = PhotoEditRenderService.shared
        let found = await Task.detached(priority: .userInitiated) { () -> CIImage? in
            guard let cg = service.bitmap(source, measure: false)?.image,
                  case .found(let mask) = PhotoEditAIMaskFinder.subject(in: cg) else { return nil }
            return service.materialize(PhotoEditRenderer.atOrigin(mask))
        }.value
        if let found {
            aiMasks[.subject] = found
            aiStatus[.subject] = "Found by Vision on this device."
        }
        return found
    }

    /// Looks again (after "not found" or an error).
    func retryAIMask(_ kind: PhotoEditAIMaskKind) {
        let k = kind == .background ? .subject : kind
        aiStatus[k] = nil
        aiMasks[k] = nil
        findAIMask(k)
    }

    func aiStatusText(_ kind: PhotoEditAIMaskKind) -> String? {
        aiStatus[kind == .background ? .subject : kind]
    }

    private func findAIMask(_ kind: PhotoEditAIMaskKind) {
        guard let source = analysisSource else { return }
        if kind == .sky && aiMasks[.subject] == nil && !aiTasks.contains(.subject) {
            findAIMask(.subject)
        }
        aiTasks.insert(kind)
        aiStatus[kind] = kind == .sky ? "Estimating the sky\u{2026}" : "Vision is looking for \(kind == .people ? "people" : "a subject")\u{2026}"
        let service = PhotoEditRenderService.shared
        Task { [weak self] in
            // Found, rasterised and (for the sky) checked off the main thread; only the results are set on it.
            let (outcome, seesSky) = await Task.detached(priority: .userInitiated) { () -> (PhotoEditAIMaskFinder.Outcome, Bool?) in
                guard let cg = service.bitmap(source, measure: false)?.image else { return (.unavailable("The photo could not be prepared for Vision."), nil) }
                let found: PhotoEditAIMaskFinder.Outcome
                switch kind {
                case .subject, .background: found = PhotoEditAIMaskFinder.subject(in: cg)
                case .people: found = PhotoEditAIMaskFinder.people(in: cg)
                case .sky:
                    // Wait briefly for the subject so the sky estimate can leave it out.
                    let subject: CIImage?
                    if case .found(let s) = PhotoEditAIMaskFinder.subject(in: cg) { subject = s } else { subject = nil }
                    found = .found(PhotoEditAIMaskFinder.sky(in: source, subject: subject))
                }
                guard case .found(let image) = found else { return (found, nil) }
                let e = image.extent
                // Kept as rendered pixels so later renders do not run Vision's buffers again.
                let kept = service.materialize(PhotoEditRenderer.atOrigin(image).cropped(to: CGRect(origin: .zero, size: e.size))) ?? image
                return (.found(kept), kind == .sky ? PhotoEditAIMaskFinder.classifiesSky(cg) : nil)
            }.value
            guard let self else { return }
            self.aiTasks.remove(kind)
            switch outcome {
            case .found(let image):
                self.aiMasks[kind] = image
                self.aiStatus[kind] = kind == .sky ? "Estimated from brightness, colour and position. Check the edges." : "Found by Vision on this device."
                if kind == .sky, seesSky == false {
                    self.aiStatus[kind] = "Vision does not see sky in this photo; the estimate may have picked other bright areas."
                }
            case .nothingFound:
                self.aiStatus[kind] = kind == .people ? "Vision found no people in this photo." : "Vision found no subject in this photo."
            case .unavailable(let reason):
                self.aiStatus[kind] = reason
            }
            self.requestRender(interactive: false)
        }
    }
}

/// The kinds of mask the user can add.
enum PhotoEditMaskShapeKind: Hashable, Identifiable {
    case linear, radial, brush, luminance, color
    case ai(PhotoEditAIMaskKind)

    var id: String {
        switch self {
        case .linear: return "linear"
        case .radial: return "radial"
        case .brush: return "brush"
        case .luminance: return "luminance"
        case .color: return "color"
        case .ai(let k): return "ai." + k.rawValue
        }
    }

    static let all: [PhotoEditMaskShapeKind] = [.ai(.subject), .ai(.background), .ai(.people), .ai(.sky), .linear, .radial, .brush, .luminance, .color]

    var title: String {
        switch self {
        case .linear: return "Linear Gradient"
        case .radial: return "Radial Gradient"
        case .brush: return "Brush"
        case .luminance: return "Luminance Range"
        case .color: return "Color Range"
        case .ai(let k): return k.title
        }
    }

    var symbol: String { PhotoEditMaskShape.symbolFor(self) }
}

extension PhotoEditMaskShape {
    static func symbolFor(_ kind: PhotoEditMaskShapeKind) -> String {
        switch kind {
        case .linear: return PhotoEditMaskShape.linear(start: .centre, end: .centre).symbol
        case .radial: return PhotoEditMaskShape.radial(centre: .centre, radiusX: 0, radiusY: 0, rotation: 0, feather: 0).symbol
        case .brush: return PhotoEditMaskShape.brush(strokes: []).symbol
        case .luminance: return PhotoEditMaskShape.luminance(low: 0, high: 1, feather: 0).symbol
        case .color: return PhotoEditMaskShape.color(hue: 0, width: 0, minSaturation: 0, feather: 0).symbol
        case .ai(let k): return PhotoEditMaskShape.ai(k).symbol
        }
    }
}
