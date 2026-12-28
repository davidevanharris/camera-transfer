import SwiftUI
import CoreImage
import Observation
import simd

/// Copied edits, shared by every editor while the app runs.
@MainActor
final class PhotoEditClipboard {
    static let shared = PhotoEditClipboard()
    private(set) var document: PhotoEditDocument?
    private(set) var sections: Set<PhotoEditSection> = []
    private(set) var fromRAW = false
    private(set) var sourceName = ""

    func copy(_ document: PhotoEditDocument, sections: Set<PhotoEditSection>, fromRAW: Bool, name: String) {
        self.document = document
        self.sections = sections
        self.fromRAW = fromRAW
        sourceName = name
    }

    var hasContent: Bool { document != nil && !sections.isEmpty }
}

/// The editor's state: the recipe, its history, the preview and what the user is doing.
@MainActor
@Observable
final class PhotoEditorModel {
    enum LoadState: Equatable {
        case loading
        case ready
        case failed(String)
    }

    /// A tool that takes taps on the photo instead of zooming and panning.
    enum CanvasTool: Equatable {
        case none
        case whiteBalancePicker
        /// Picks the hue of the selected colour-range mask.
        case maskColorPicker
    }

    let source: PhotoEditSource
    private(set) var original: PhotoEditOriginal?
    private(set) var loadState: LoadState = .loading

    /// The recipe on screen (includes a slider being dragged).
    /// Set only through the editing methods (they keep history and the preview in step).
    var document = PhotoEditDocument()
    private(set) var history = PhotoEditHistory(initial: PhotoEditDocument())
    private(set) var versions: [PhotoEditNamedVersion] = []
    private(set) var saves: [PhotoEditSaveEvent] = []
    /// False when a stored edit could not be read (or is from a newer version): nothing is written.
    private(set) var canPersist = true
    /// The stored edit belongs to an earlier file at the same place: it was not applied, and it is
    /// left alone unless this photo is edited.
    private(set) var storedEditIsForAnotherFile = false
    /// The recipe as last saved or kept (the opening state, then each save): closing with a
    /// different one asks first.
    private(set) var savedReference = PhotoEditDocument()

    // Tool state
    var section: PhotoEditSection = .light
    var selectedParam: [PhotoEditSection: PhotoEditParam] = [:]
    var groupIndex = 0
    var curveChannel: PhotoEditCurves.Channel = .rgb
    var hslBand: PhotoEditHueBand = .red
    var hslAttribute = 0
    var gradingRange: PhotoEditToneRange = .midtones
    var canvasTool: CanvasTool = .none

    // Preview
    private(set) var preview: CGImage?
    private(set) var originalPreview: CGImage?
    private(set) var previewSize: CGSize = .zero
    private(set) var histogram = PhotoEditHistogram.empty
    private(set) var clippingOverlay: CGImage?
    private(set) var detailTile: (image: CGImage, rect: PhotoEditRect)?
    var showingOriginal = false
    var splitCompare = false
    var splitPosition: CGFloat = 0.5
    private(set) var showClipping = false
    var showHistogram = true
    private(set) var isRendering = false
    /// Increases with every new preview (views watch it to refresh zoomed detail).
    private(set) var renderGeneration = 0

    // Masks
    var selectedComponentID: UUID?
    var showMaskOverlay = true
    private(set) var maskOverlay: CGImage?
    var brush = PhotoEditBrushSettings()
    /// Touches on the photo paint the selected brush component.
    var isPainting = false
    /// Masks Vision found (and the sky estimate), on the proxy.
    var aiMasks: [PhotoEditAIMaskKind: CIImage] = [:]
    /// What happened when looking for each AI mask ("Finding…", "Vision found no subject").
    var aiStatus: [PhotoEditAIMaskKind: String] = [:]
    @ObservationIgnored var aiTasks: Set<PhotoEditAIMaskKind> = []

    // Retouching and layers
    var retouchTool: PhotoEditRetouchOperation.Kind = .heal
    /// Fraction of the photo's longer side.
    var retouchRadius = 0.02
    var retouchFeather = 0.5
    var selectedRetouchID: UUID?
    var selectedLayerID: UUID?
    /// Image layers (and their cut-outs) by file name.
    var layerImages: [String: CIImage] = [:]
    @ObservationIgnored var aiTasksLayer: Set<String> = []

    // Presented from the editor's root (the tool panels re-render with every change)
    /// The rename question for the selected mask.
    var renamingMask = false
    var maskNameDraft = ""
    /// The photo picker for an image layer.
    var pickingLayerImage = false
    /// A text field of the editor has the keyboard (single-key shortcuts are off).
    var isTypingText = false

    // Messages and saving
    var message: String?
    var messageIsError = false
    /// The message reports a finished save (shown as success).
    var messageIsSaved = false
    private(set) var isSaving = false
    var presets: [PhotoEditPreset] = []

    /// Pixel size the canvas shows the photo at (set by the canvas).
    private(set) var displayLongEdge: CGFloat = 1600

    func setDisplayLongEdge(_ value: CGFloat) {
        guard abs(value - displayLongEdge) > 64 else { return }
        displayLongEdge = value
        if loadState == .ready { requestRender(interactive: false) }
    }

    func setShowClipping(_ on: Bool) {
        showClipping = on
        updateClippingOverlay()
    }

    let store: PhotoEditStore
    private let service = PhotoEditRenderService.shared
    @ObservationIgnored private(set) var base: CIImage?
    @ObservationIgnored private var baseDevelop: PhotoEditRAWDevelop?
    @ObservationIgnored private var baseIsDraft = false
    @ObservationIgnored private var lastBitmap: PhotoEditBitmap?
    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private var pendingInteractive: Bool?
    @ObservationIgnored private var persistTask: Task<Void, Never>?
    /// A change waits for `schedulePersist`'s short delay (closing writes it at once).
    @ObservationIgnored private var persistPending = false
    @ObservationIgnored private var tileTask: Task<Void, Never>?
    /// The full-resolution render of the zoomed tile (cancelled with `tileTask`).
    @ObservationIgnored private var tileRender: Task<CGImage?, Never>?
    @ObservationIgnored private var originalPreviewTask: Task<Void, Never>?
    /// The original as decoded with default RAW settings (for Compare).
    @ObservationIgnored private var originalBase: CIImage?
    @ObservationIgnored private var originalGeometry: PhotoEditGeometry?
    @ObservationIgnored private var originalLongEdge: CGFloat = 0
    @ObservationIgnored private var baseTask: Task<Void, Never>?
    @ObservationIgnored private var pendingBaseDraft: Bool?
    /// Increases with every open (and on close): work started for an earlier file is dropped when it ends.
    @ObservationIgnored private(set) var openGeneration = 0
    /// The opened file's first decode is still running (the RAW+JPEG switch waits for it).
    private(set) var isDecodingFile = false

    /// Longest side of the preview proxy of the original.
    static let proxyLongEdge: CGFloat = 2560

    init(source: PhotoEditSource, store: PhotoEditStore = .shared) {
        self.source = source
        self.store = store
    }

    var name: String { original?.name ?? "" }
    var isRAW: Bool { original?.isRAW ?? false }
    var fullSize: CGSize { original?.fullSize ?? .zero }
    var group: PhotoEditAdjustmentGroup { document.groups[min(groupIndex, document.groups.count - 1)] }
    var hasChanges: Bool { !document.isIdentity }

    /// Sections in the tool strip, in order.
    var toolSections: [PhotoEditSection] {
        var list: [PhotoEditSection] = []
        if isRAW { list.append(.rawDevelop) }
        list += [.light, .color, .curve, .hsl, .grading, .blackWhite, .levels, .local, .detail, .effects, .optics, .geometry, .retouch, .layers]
        return list
    }

    /// The section changes something in the selected group (or the photo's geometry or RAW develop).
    func isEdited(_ section: PhotoEditSection) -> Bool {
        switch section {
        case .rawDevelop: return !document.develop.isDefault
        case .geometry: return !document.geometry.isIdentity
        case .local: return document.groups.count > 1
        case .retouch: return !document.retouch.isEmpty
        case .layers: return !document.layers.isEmpty
        default: return !group.isIdentity(in: section)
        }
    }

    /// The crop tool is open: the preview shows the whole frame with the crop drawn on it.
    var isCropping: Bool { section == .geometry }

    func select(_ newSection: PhotoEditSection) {
        let wasCropping = isCropping
        let hadOverlay = wantsMaskOverlay
        section = newSection
        canvasTool = .none
        if newSection != .local { isPainting = false }
        // Lens corrections, vignette, grain, crop and RAW apply to the whole photo only.
        if groupIndex > 0 && newSection != .local && !PhotoEditSection.localSections.contains(newSection) {
            groupIndex = 0
            show("\(newSection.longTitle) applies to the whole photo, so the mask was left.", error: false)
        }
        if wasCropping != isCropping || hadOverlay != wantsMaskOverlay { requestRender(interactive: false) }
    }

    /// The last shown bitmap (for picking colours and choosing spot sources).
    var lastBitmapForAnalysis: PhotoEditBitmap? { lastBitmap }

    /// The proxy before adjustments, for Vision and the sky estimate (original's coordinates).
    var analysisSource: CIImage? { base.map { PhotoEditRenderService.fit($0, longEdge: 1536) } }

    /// The colour shown at a normalised point of the preview (gamma-encoded Display P3, 0...1).
    func previewColor(at p: PhotoEditPoint) -> SIMD3<Float>? {
        guard let bitmap = lastBitmap, (0...1).contains(p.x), (0...1).contains(p.y) else { return nil }
        let x = min(bitmap.width - 1, max(0, Int(p.x * Double(bitmap.width))))
        let y = min(bitmap.height - 1, max(0, Int(p.y * Double(bitmap.height))))
        let i = (y * bitmap.width + x) * 4
        let pixels = bitmap.pixels
        let start = pixels.startIndex
        let r = Float(pixels[start + i]) / 255
        let g = Float(pixels[start + i + 1]) / 255
        let b = Float(pixels[start + i + 2]) / 255
        return SIMD3<Float>(r, g, b)
    }

    /// Pixel size of the frame the crop is drawn in (after turns).
    var frameSize: CGSize { PhotoEditGeometryMath.turnedSize(fullSize, quarterTurns: document.geometry.quarterTurns) }

    // MARK: Opening

    func open() async {
        openGeneration += 1
        let generation = openGeneration
        loadState = .loading
        forgetOpenedFile()
        do {
            let original = try await PhotoEditOriginal.open(source)
            // A newer open (the RAW+JPEG switch) or closing replaced this one while it read the file.
            guard generation == openGeneration else { return }
            self.original = original
            savesOverLivePhoto = original.linkedAsset.map { LivePhotoLibrary.isLivePhoto($0) } ?? false
            var record: PhotoEditRecord?
            // Off the main thread: it waits for the last write (closing just before) and decodes a long history.
            let store = self.store, id = original.sourceID
            let loaded = await Task.detached(priority: .userInitiated) { Result { try store.load(id) } }.value
            guard generation == openGeneration else { return }
            do {
                record = try loaded.get()
            } catch {
                canPersist = false
                show((error as? LocalizedError)?.errorDescription ?? error.localizedDescription, error: true)
            }
            let opening = PhotoEditOpening.plan(record: record, fileSize: original.fileSize, otherAppEdit: original.otherAppEdit,
                                                recipeFromPhotos: original.recipeFromPhotos, recipeDate: original.recipeDate)
            let initial = opening.document
            history = opening.history
            versions = opening.versions
            saves = opening.saves
            storedEditIsForAnotherFile = opening.storedEditIsForAnotherFile
            savedReference = initial
            if let note = original.openNote { show(note, error: true) }
            if let note = opening.note, message == nil { show(note, error: false) }
            document = initial
            presets = store.allPresets()
            loadState = .ready
            isDecodingFile = true
            await rebuildBase(draft: false)
            guard generation == openGeneration else { return }
            isDecodingFile = false
            guard base != nil else {
                // Without a decoded photo there is nothing to show or save: say so instead of an endless spinner.
                loadState = .failed("The photo could not be decoded. Close the editor and try again.")
                return
            }
            if original.isRAW && !initial.develop.isDefault {
                let service = self.service
                let decoded = await Task.detached(priority: .utility) { () -> CIImage? in
                    original.image(develop: PhotoEditRAWDevelop(), maxLongEdge: PhotoEditorModel.proxyLongEdge).flatMap { service.materialize($0) }
                }.value
                guard generation == openGeneration else { return }
                originalBase = decoded
            } else {
                originalBase = base
            }
            loadLayerImages()
            requestRender(interactive: false)
            prepareAIMasks()
        } catch {
            guard generation == openGeneration else { return }
            loadState = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// The editor is closing: stops every render and decode still running for it, so a quick
    /// close and reopen never runs two full-size decodes at once.
    func close() {
        // A save just made (Save and close) is recorded only after a short delay: write it now.
        if persistPending { persistNow() }
        openGeneration += 1
        persistTask?.cancel()
        persistTask = nil
        renderTask?.cancel()
        baseTask?.cancel()
        originalPreviewTask?.cancel()
        clearDetail()
    }

    /// Everything that belonged to the file open before (a RAW+JPEG switch opens the other file in the same
    /// editor): its preview, masks found by Vision, layer pictures, and positions in its recipe.
    private func forgetOpenedFile() {
        groupIndex = 0
        selectedComponentID = nil
        selectedRetouchID = nil
        selectedLayerID = nil
        isPainting = false
        canvasTool = .none
        base = nil
        baseDevelop = nil
        baseIsDraft = false
        lastBitmap = nil
        originalBase = nil
        originalGeometry = nil
        aiMasks = [:]
        aiStatus = [:]
        aiTasks = []
        layerImages = [:]
        aiTasksLayer = []
        canPersist = true
        isDecodingFile = false
    }

    /// Opens the other file of a RAW+JPEG pair and remembers the choice for the next photo.
    /// Only without unsaved changes (the open edit belongs to the file it was made on).
    func switchPairFile(to file: PhotoEditPairFile) async {
        guard !hasUnsavedChanges, original?.pairChoiceOffered == true else { return }
        persistNow()
        PhotoEditPairChoice.save(file)
        message = nil
        await open()
    }

    // MARK: Editing

    func value(_ param: PhotoEditParam) -> Double { group[param] }

    /// A live change (slider moving): renders a fast preview, records nothing yet.
    func setLive(_ param: PhotoEditParam, _ value: Double) {
        document.groups[groupIndex][param] = value
        requestRender(interactive: true)
    }

    /// Sets a value and records it as one step.
    func set(_ param: PhotoEditParam, _ value: Double) {
        document.groups[groupIndex][param] = value
        commit(label(for: param))
    }

    func label(for param: PhotoEditParam) -> String {
        guard let spec = param.spec else { return "Change" }
        return "\(spec.title) \(spec.format(value(param)))"
    }

    func setCurveLive(_ curve: PhotoEditCurve) {
        document.groups[groupIndex].curves[curveChannel] = curve
        requestRender(interactive: true)
    }

    func setDevelopLive(_ change: (inout PhotoEditRAWDevelop) -> Void) {
        change(&document.develop)
        requestBase(draft: true)
    }

    func commitDevelop(_ label: String) {
        commit(label)
        requestBase(draft: false)
    }

    /// Re-develops the proxy; one decode at a time, only the newest request kept.
    func requestBase(draft: Bool) {
        if baseTask != nil {
            pendingBaseDraft = (pendingBaseDraft ?? true) && draft
            return
        }
        baseTask = Task { [weak self] in
            await self?.rebuildBase(draft: draft)
            guard let self else { return }
            self.baseTask = nil
            if let next = self.pendingBaseDraft {
                self.pendingBaseDraft = nil
                self.requestBase(draft: next)
            }
        }
    }

    /// Records the current recipe as one history step, saves it, renders at full quality.
    func commit(_ label: String) {
        document.modified = Date()
        if history.commit(document, label: label) {
            schedulePersist()
        }
        requestRender(interactive: false)
    }

    func resetSection(_ section: PhotoEditSection) {
        if section == .rawDevelop {
            document.develop = PhotoEditRAWDevelop()
            commitDevelop("Reset RAW")
            return
        }
        switch section {
        case .geometry:
            resetGeometry()
            return
        case .local:
            // Every mask (the whole-photo adjustments stay).
            document.groups = [document.groups[0]]
            groupIndex = 0
            selectedComponentID = nil
            isPainting = false
            canvasTool = .none
        case .retouch:
            document.retouch = []
            selectedRetouchID = nil
        case .layers:
            document.layers = []
            selectedLayerID = nil
        default:
            document.groups[groupIndex].reset(section)
        }
        commit("Reset \(section.title)")
    }

    // MARK: Closing

    /// Keyboard shortcuts that do something now: only Close while the photo is opening, could not
    /// be opened, or is being saved (Save there would report a save that never happened).
    func allowsShortcut(_ action: String) -> Bool {
        action == "close" || (loadState == .ready && !isSaving)
    }

    /// Closing now would lose changes not yet saved to Photos or Files (nor kept from before).
    var hasUnsavedChanges: Bool { loadState == .ready && original != nil && !document.sameEdit(as: savedReference) }

    /// Goes back to the last saved (or opening) state and stores that, for "Discard" on closing.
    func discardUnsavedChanges() {
        guard hasUnsavedChanges else { return }
        document = savedReference
        groupIndex = 0
        selectedComponentID = nil
        isPainting = false
        commit("Discard Changes")
        persistNow()
    }

    func resetAll() {
        let developChanged = !document.develop.isDefault
        document = PhotoEditDocument()
        groupIndex = 0
        if developChanged {
            commitDevelop("Reset All")
        } else {
            commit("Reset All")
        }
    }

    func undo() {
        guard let doc = history.undo() else { return }
        apply(doc)
    }

    func redo() {
        guard let doc = history.redo() else { return }
        apply(doc)
    }

    func jump(to entry: PhotoEditHistoryEntry) {
        guard let doc = history.jump(to: entry.id) else { return }
        apply(doc)
    }

    private func apply(_ doc: PhotoEditDocument) {
        let developChanged = doc.develop != document.develop
        document = doc
        groupIndex = min(groupIndex, doc.groups.count - 1)
        schedulePersist()
        requestRender(interactive: false)
        if developChanged { requestBase(draft: false) }
    }

    // MARK: Geometry

    /// A live geometry change; `render` false for crop moves (the crop tool draws the crop itself).
    func setGeometryLive(render: Bool = true, _ change: (inout PhotoEditGeometry) -> Void) {
        change(&document.geometry)
        if render { requestRender(interactive: true) }
    }

    func rotate(clockwise: Bool) {
        document.geometry = PhotoEditCropMath.turned(document.geometry, clockwise: clockwise)
        commit(clockwise ? "Rotate Right" : "Rotate Left")
    }

    func flip(horizontal: Bool) {
        document.geometry = PhotoEditCropMath.flipped(document.geometry, horizontal: horizontal)
        commit(horizontal ? "Flip Horizontal" : "Flip Vertical")
    }

    func setAspect(_ aspect: PhotoEditAspect) {
        document.geometry.aspect = aspect
        if let ratio = aspect.ratio(frame: frameSize) {
            document.geometry.crop = document.geometry.crop.isFull
                ? PhotoEditGeometryMath.centredCrop(ratio: ratio, frame: frameSize)
                : PhotoEditGeometryMath.fit(document.geometry.crop, ratio: ratio, frame: frameSize)
        }
        commit("Aspect \(aspect.title)")
    }

    func resetGeometry() {
        document.geometry = PhotoEditGeometry()
        commit("Reset Crop and Geometry")
    }

    var isAnalysing = false

    /// The base turned and flipped (and with perspective when asked), for analysis.
    private func orientedForAnalysis(includePerspective: Bool) -> CIImage? {
        guard let base else { return nil }
        var g = document.geometry
        g.straighten = 0
        g.crop = .full
        if !includePerspective {
            g.perspectiveVertical = 0
            g.perspectiveHorizontal = 0
        }
        return PhotoEditRenderer.applyGeometry(PhotoEditRenderService.fit(base, longEdge: 1024), geometry: g, includeCrop: false)
    }

    /// Levels the horizon Vision finds.
    func autoStraighten() async {
        guard let image = orientedForAnalysis(includePerspective: true) else { return }
        isAnalysing = true
        defer { isAnalysing = false }
        let service = self.service
        let degrees = await Task.detached(priority: .userInitiated) { () -> Double? in
            guard let cg = service.bitmap(image, measure: false)?.image else { return nil }
            return PhotoEditAutoGeometry.straightenDegrees(for: cg)
        }.value
        guard let degrees else {
            show("Vision found no horizon in this photo. Straighten by hand with the slider.", error: false)
            return
        }
        document.geometry.straighten = (degrees * 10).rounded() / 10
        commit("Auto Straighten")
        show(String(format: "Straightened by %.1f\u{00B0} to the horizon Vision found. Check it; the slider fine-tunes it.", degrees), error: false)
    }

    /// Corrects converging lines from the photo's straight edges (the app's own line analysis).
    func autoPerspective() async {
        guard let image = orientedForAnalysis(includePerspective: false) else { return }
        isAnalysing = true
        defer { isAnalysing = false }
        let service = self.service
        let result = await Task.detached(priority: .userInitiated) { () -> (vertical: PhotoEditAutoGeometry.Result?, horizontal: PhotoEditAutoGeometry.Result?) in
            // The context is chosen when the work starts (the CPU one if the app has just left).
            guard let grey = PhotoEditAutoGeometry.grey(image, context: service.context) else { return (nil, nil) }
            return PhotoEditAutoGeometry.perspective(grey: grey.values, width: grey.width, height: grey.height)
        }.value
        guard result.vertical != nil || result.horizontal != nil else {
            show("No clear straight lines were found, so nothing was changed. Use the Vertical and Horizontal sliders.", error: false)
            return
        }
        // Small estimates are noise: only clear convergence is corrected.
        if let v = result.vertical, abs(v.value) >= 3 { document.geometry.perspectiveVertical = v.value.rounded() }
        if let h = result.horizontal, abs(h.value) >= 3 { document.geometry.perspectiveHorizontal = h.value.rounded() }
        commit("Auto Perspective")
        show("Perspective estimated from straight edges in the photo (vertical \(Int(document.geometry.perspectiveVertical)), horizontal \(Int(document.geometry.perspectiveHorizontal))). It is an estimate: check the lines.", error: false)
    }

    // MARK: Versions, copy and paste, presets

    func saveVersion(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        versions.append(PhotoEditNamedVersion(name: trimmed.isEmpty ? "Version \(versions.count + 1)" : trimmed, document: document))
        schedulePersist()
        show("Saved version \u{201C}\(versions.last?.name ?? "")\u{201D}.", error: false)
    }

    func restore(_ version: PhotoEditNamedVersion) {
        let developChanged = version.document.develop != document.develop
        document = version.document
        groupIndex = 0
        if developChanged { commitDevelop("Restore Version \(version.name)") } else { commit("Restore Version \(version.name)") }
    }

    func deleteVersion(_ version: PhotoEditNamedVersion) {
        versions.removeAll { $0.id == version.id }
        schedulePersist()
    }

    func copyEdits(sections: Set<PhotoEditSection>) {
        PhotoEditClipboard.shared.copy(document, sections: sections, fromRAW: isRAW, name: name)
        show("Copied \(sections.count == 1 ? "1 part" : "\(sections.count) parts") of the edit.", error: false)
    }

    var canPaste: Bool { PhotoEditClipboard.shared.hasContent }

    func pasteEdits() {
        let clipboard = PhotoEditClipboard.shared
        guard let copied = clipboard.document else { return }
        let before = document.develop
        document = PhotoEditSync.apply(copied, to: document, sections: clipboard.sections, bothRAW: clipboard.fromRAW && isRAW, targetIsRAW: isRAW)
        groupIndex = 0
        if document.develop != before { commitDevelop("Paste Edits") } else { commit("Paste Edits") }
    }

    func applyPreset(_ preset: PhotoEditPreset) {
        let before = document.develop
        document = preset.apply(to: document, bothRAW: isRAW, targetIsRAW: isRAW)
        groupIndex = 0
        if document.develop != before { commitDevelop("Preset \(preset.name)") } else { commit("Preset \(preset.name)") }
    }

    func savePreset(named name: String, sections: Set<PhotoEditSection>) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let preset = PhotoEditPreset(name: trimmed.isEmpty ? "My Preset" : trimmed, document: document, sections: sections)
        let user = store.userPresets() + [preset]
        do {
            try store.saveUserPresets(user)
            presets = store.allPresets()
            show("Saved preset \u{201C}\(preset.name)\u{201D}.", error: false)
        } catch {
            show(PlainError.line("The preset couldn't be saved. Your edit is unchanged.", detail: error.localizedDescription), error: true)
        }
    }

    func deletePreset(_ preset: PhotoEditPreset) {
        guard !preset.isBuiltIn else { return }
        let user = store.userPresets().filter { $0.id != preset.id }
        do {
            try store.saveUserPresets(user)
        } catch {
            show(PlainError.line("The preset couldn't be deleted.", detail: error.localizedDescription), error: true)
        }
        presets = store.allPresets()
    }

    // MARK: White balance picker

    /// Makes the colour at a point of the shown photo neutral (temperature and tint of the group).
    func pickNeutral(atOutput point: PhotoEditPoint) {
        guard let base, let original else { return }
        let p = PhotoEditGeometryMath.sourcePoint(forOutput: point, source: original.fullSize, geometry: document.geometry)
        guard (0...1).contains(p.x), (0...1).contains(p.y) else { return }
        let e = base.extent
        let size = max(3, max(e.width, e.height) / 300)
        let centre = CGPoint(x: e.minX + CGFloat(p.x) * e.width, y: e.minY + CGFloat(1 - p.y) * e.height)
        let rect = CGRect(x: centre.x - size / 2, y: centre.y - size / 2, width: size, height: size)
        guard let colour = service.averageLinearColor(base, in: rect) else { return }
        let wb = PhotoEditWhiteBalance.neutralize(colour)
        document.groups[groupIndex][.temperature] = wb.temperature
        document.groups[groupIndex][.tint] = wb.tint
        canvasTool = .none
        commit("White Balance from Picker")
    }

    // MARK: Saving

    func renderOptions(quality: PhotoEditRenderOptions.Quality) -> PhotoEditRenderOptions {
        var options = PhotoEditRenderOptions(quality: quality, fullSize: fullSize)
        options.aiMasks = aiMasks
        options.layerImages = layerImages
        return options
    }

    /// Waits (up to 15 seconds) for the AI masks and layer cut-outs the edit uses. Returns the
    /// message refusing the save when some are still missing, so a save never leaves them out.
    func missingSaveParts() async -> String? {
        prepareAIMasks()
        for layer in document.layers {
            if case .image(let content) = layer.content, content.removeBackground { prepareCutout(content.fileName) }
        }
        var waited = 0
        while (!aiTasks.isEmpty || !aiTasksLayer.isEmpty) && waited < 150 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            waited += 1
        }
        let missing = PhotoEditSaveReadiness.missing(document, aiMasks: Set(aiMasks.keys), layerImages: Set(layerImages.keys))
        return missing.isEmpty ? nil : PhotoEditSaveReadiness.refusal(missing)
    }

    /// For Remove Background: `.some(mask)`; without it `.some(nil)`; nil (with `refusal` shown)
    /// when Vision finds no subject.
    private func cutoutForSave(_ removeBackground: Bool, refusal: String) async -> CIImage?? {
        guard removeBackground else { return .some(nil) }
        guard let mask = await subjectMask() else {
            show(refusal, error: true)
            return nil
        }
        return .some(mask)
    }

    func saveAsNewPhoto(export: PhotoEditExportOptions, removeBackground: Bool = false, favorite: Bool = false) async {
        // One save at a time: a second tap or key press before the button greys out adds nothing.
        guard let original, !isSaving else { return }
        isSaving = true
        // Leaving the app during a save: iOS gives it time to finish instead of suspending it half way.
        let grace = GraceTime.begin(Self.saveGraceName) {}
        defer {
            isSaving = false
            GraceTime.end(grace)
        }
        if let refusal = await missingSaveParts() {
            show(refusal, error: true)
            return
        }
        guard let cutout = await cutoutForSave(removeBackground,
                                               refusal: "Vision found no subject to keep, so nothing was saved. Save without removing the background, or try another photo.") else { return }
        // What is rendered and saved: edits made while Photos saves are not part of it and stay unsaved.
        let saving = document
        do {
            let result = try await PhotoEditSaver.saveAsNewPhoto(saving, original: original, renderOptions: renderOptions(quality: .final), export: export, cutout: cutout,
                                                                 favorite: favorite)
            let failed = !result.failures.isEmpty || result.added == 0
            showSaveResult(failed ? result.line + " " + result.failures.joined(separator: "; ") : (favorite ? "Saved as a new Favorite in Photos. " : "Saved as a new photo in Photos. ") + result.line + " The original is unchanged.", failed: failed)
            if !failed {
                savedReference = saving
                saves.append(PhotoEditSaveEvent(kind: .newPhoto, date: Date(), asset: result.assets.values.first, detail: export.summary))
                schedulePersist()
            }
        } catch {
            showSaveResult(PlainError.line("Not saved. The photo and its original are unchanged; try again.", detail: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription), failed: true)
        }
    }

    /// The background time asked for while a save or export runs.
    static let saveGraceName = "Save edited photo"

    var canSaveToOriginal: Bool { saveToOriginalProblem == nil }

    /// The Photos item Save to Original changes is a Live Photo (the save keeps only a still).
    private(set) var savesOverLivePhoto = false

    /// Why Save to Original in Photos is not offered, nil when it is.
    var saveToOriginalProblem: PhotoEditLinkCheck.Problem? {
        guard let original else { return .noRecord }
        if let problem = original.linkProblem { return problem }
        guard original.linkedAsset != nil else { return .noRecord }
        return PhotoAccess.canReadOwnAssets ? nil : .needsReadAccess
    }

    /// Save to Original in Photos. Returns false, having changed nothing, when the item has an edit
    /// made in Photos or another app: the caller asks the user and calls again with `replacingOtherEdit`.
    @discardableResult
    func saveToOriginal(replacingOtherEdit: Bool = false) async -> Bool {
        guard let original, !isSaving else { return true }
        isSaving = true
        let grace = GraceTime.begin(Self.saveGraceName) {}
        defer {
            isSaving = false
            GraceTime.end(grace)
        }
        if let refusal = await missingSaveParts() {
            show(refusal, error: true)
            return true
        }
        let saving = document
        do {
            try await PhotoEditSaver.saveToOriginal(saving, original: original, renderOptions: renderOptions(quality: .final),
                                                    replacingOtherEdit: replacingOtherEdit)
            showSaveResult("Saved to the Photos item. Photos keeps the original: Revert in Photos removes this edit. The file in this app is unchanged.", failed: false)
            savedReference = saving
            saves.append(PhotoEditSaveEvent(kind: .photosEdit, date: Date(), asset: original.linkedAsset, detail: "Edited version in Photos"))
            schedulePersist()
        } catch PhotoEditSaveError.otherEditWouldBeReplaced {
            return false
        } catch {
            showSaveResult(PlainError.line("Not saved to Photos. The photo and its original are unchanged; try again.", detail: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription), failed: true)
        }
        return true
    }

    /// Writes a new file for the Files app; returns its temporary URL.
    func exportFile(export: PhotoEditExportOptions, removeBackground: Bool = false) async -> URL? {
        guard let original, !isSaving else { return nil }
        isSaving = true
        let grace = GraceTime.begin(Self.saveGraceName) {}
        defer {
            isSaving = false
            GraceTime.end(grace)
        }
        if let refusal = await missingSaveParts() {
            show(refusal, error: true)
            return nil
        }
        guard let cutout = await cutoutForSave(removeBackground, refusal: "Vision found no subject to keep, so no file was written.") else { return nil }
        let document = self.document
        let options = renderOptions(quality: .final)
        do {
            let url = try await Task.detached(priority: .userInitiated) {
                try PhotoEditSaver.writeFile(document, original: original, renderOptions: options, export: export, cutout: cutout)
            }.value
            return url
        } catch {
            showSaveResult(PlainError.line("No file was written. The original is unchanged; try again.", detail: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription), failed: true)
            return nil
        }
    }

    func recordFileExport(_ export: PhotoEditExportOptions) {
        savedReference = document
        saves.append(PhotoEditSaveEvent(kind: .file, date: Date(), asset: nil, detail: export.summary))
        schedulePersist()
    }

    func show(_ text: String, error: Bool) {
        message = text
        messageIsError = error
        messageIsSaved = false
    }

    /// The result of a save (to Photos or Files): shown, and felt (success or error haptic), because it is the
    /// editor's main confirmation. The banner reads it aloud.
    func showSaveResult(_ text: String, failed: Bool) {
        show(text, error: failed)
        messageIsSaved = !failed
        UINotificationFeedbackGenerator().notificationOccurred(failed ? .error : .success)
    }

    // MARK: Persistence

    func schedulePersist() {
        guard canPersist, original != nil else { return }
        persistPending = true
        persistTask?.cancel()
        persistTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.persistNow()
        }
    }

    /// Writes the recipe, history and versions (also called when the editor closes).
    func persistNow() {
        persistPending = false
        guard canPersist, let original else { return }
        // A change still being made (text typed but not submitted) is recorded first.
        if !document.sameEdit(as: history.current) {
            history.commit(document, label: "Edit")
        }
        let record = PhotoEditRecord(source: original.sourceID, sourceName: original.name, sourceSize: original.fileSize,
                                     document: history.current, history: history, versions: versions, saves: saves)
        // Encoded and written off the main thread (a long brush history is large), in order.
        let failed: @MainActor @Sendable (String) -> Void = { [weak self] reason in
            self?.show("The edit could not be stored: \(reason)", error: true)
        }
        if record.document.isIdentity && versions.isEmpty && saves.isEmpty {
            // An earlier file's edit stays where it is until this photo is edited.
            if storedEditIsForAnotherFile { return }
            // Nothing worth keeping: no file for an unedited photo.
            store.storeLater(nil, source: original.sourceID, failed: failed)
        } else {
            store.storeLater(record, source: original.sourceID, failed: failed)
            storedEditIsForAnotherFile = false
        }
    }

    // MARK: Rendering

    /// Decodes (or re-develops) the proxy of the original.
    func rebuildBase(draft: Bool) async {
        guard let original else { return }
        let generation = openGeneration
        let develop = document.develop
        if !draft, baseDevelop == develop, !baseIsDraft, base != nil { return }
        let long = draft ? min(Self.proxyLongEdge, 1280) : Self.proxyLongEdge
        let service = self.service
        let made = await Task.detached(priority: .userInitiated) { () -> CIImage? in
            guard let image = original.image(develop: develop, maxLongEdge: long, draft: draft) else { return nil }
            return service.materialize(image)
        }.value
        // Decoded for a file that is no longer open (the RAW+JPEG switch, or closing): never shown.
        guard generation == openGeneration, self.original === original else { return }
        guard let made else {
            show("The photo could not be decoded.", error: true)
            return
        }
        base = made
        baseDevelop = develop
        baseIsDraft = draft
        requestRender(interactive: draft)
    }

    /// Asks for a render; renders run one at a time and only the newest request is kept.
    func requestRender(interactive: Bool) {
        // The zoomed tile shows the old edit: drop it and stop rendering it.
        clearDetail()
        if renderTask != nil {
            pendingInteractive = (pendingInteractive ?? true) && interactive
            return
        }
        startRender(interactive: interactive)
    }

    private func startRender(interactive: Bool) {
        guard let base, original != nil else { return }
        let document = self.document
        let target = min(max(displayLongEdge, 600), Self.proxyLongEdge) * (interactive ? 0.66 : 1)
        var options = renderOptions(quality: interactive ? .interactive : .final)
        options.includeCrop = !isCropping
        options.includeFinishing = !isCropping
        let overlayGroup = wantsMaskOverlay ? groupIndex : nil
        let clipping = showClipping
        let service = self.service
        isRendering = true
        renderTask = Task { [weak self] in
            let (bitmap, overlay, clip) = await Task.detached(priority: .userInitiated) { () -> (PhotoEditBitmap?, CGImage?, CGImage?) in
                let source = PhotoEditRenderService.fit(base, longEdge: target)
                let image = PhotoEditRenderer.render(document, source: source, options: options)
                var overlay: CGImage?
                if let overlayGroup, let mask = PhotoEditRenderer.maskOverlay(document, groupIndex: overlayGroup, source: source, options: options) {
                    overlay = service.bitmap(mask, measure: false)?.image
                }
                let bitmap = service.bitmap(image)
                // The clipping overlay walks every pixel: built here, not on the main thread.
                return (bitmap, overlay, clipping ? bitmap.flatMap { service.clippingOverlay($0) } : nil)
            }.value
            guard let self else { return }
            self.maskOverlay = overlay
            if let bitmap {
                self.preview = bitmap.image
                self.previewSize = CGSize(width: bitmap.width, height: bitmap.height)
                self.histogram = bitmap.histogram
                self.lastBitmap = bitmap
                self.renderGeneration += 1
                if self.showClipping == clipping { self.clippingOverlay = clip } else { self.updateClippingOverlay() }
                if !interactive, self.originalGeometry != document.geometry || self.originalLongEdge != target {
                    self.renderOriginalPreview(geometry: document.geometry, target: target)
                }
            }
            self.renderTask = nil
            self.isRendering = false
            if let next = self.pendingInteractive {
                self.pendingInteractive = nil
                self.startRender(interactive: next)
            }
        }
    }

    /// The unedited photo with the same crop and rotation, for Compare and the split view.
    private func renderOriginalPreview(geometry: PhotoEditGeometry, target: CGFloat) {
        guard let source = originalBase ?? base, let original else { return }
        originalGeometry = geometry
        originalLongEdge = target
        let service = self.service
        var document = PhotoEditDocument()
        document.geometry = geometry
        let options = PhotoEditRenderOptions(quality: .final, fullSize: original.fullSize)
        originalPreviewTask?.cancel()
        originalPreviewTask = Task { [weak self] in
            let image = await Task.detached(priority: .utility) { () -> CGImage? in
                let image = PhotoEditRenderer.render(document, source: PhotoEditRenderService.fit(source, longEdge: target), options: options)
                return service.bitmap(image, measure: false)?.image
            }.value
            // An older turn or crop finishing late never replaces a newer one.
            guard !Task.isCancelled, let self, self.originalGeometry == geometry, self.originalLongEdge == target else { return }
            self.originalPreview = image
        }
    }

    private func updateClippingOverlay() {
        guard showClipping, let bitmap = lastBitmap else {
            clippingOverlay = nil
            return
        }
        clippingOverlay = service.clippingOverlay(bitmap)
    }

    /// Renders the visible part of the photo from the full-resolution original (zoomed past the
    /// preview's own pixels). `rect` is normalised on the output; `pixels` the size to fill.
    func requestDetail(rect: PhotoEditRect, pixels: CGSize) {
        tileTask?.cancel()
        tileRender?.cancel()
        guard let original, pixels.width >= 1, pixels.height >= 1 else { return }
        let document = self.document
        let service = self.service
        let options = renderOptions(quality: .final)
        tileTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self else { return }
            let render = Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard !Task.isCancelled, let full = original.image(develop: document.develop), !Task.isCancelled else { return nil }
                let rendered = PhotoEditRenderer.render(document, source: full, options: options)
                let e = rendered.extent
                let region = CGRect(x: e.minX + CGFloat(rect.x) * e.width, y: e.minY + CGFloat(1 - rect.y - rect.height) * e.height,
                                    width: CGFloat(rect.width) * e.width, height: CGFloat(rect.height) * e.height).integral
                guard region.width >= 1, region.height >= 1 else { return nil }
                let s = min(pixels.width / region.width, pixels.height / region.height, 4)
                let tile = rendered.cropped(to: region)
                    .transformed(by: CGAffineTransform(translationX: -region.minX, y: -region.minY))
                    .transformed(by: CGAffineTransform(scaleX: s, y: s))
                guard !Task.isCancelled else { return nil }
                return service.bitmap(tile, measure: false)?.image
            }
            self.tileRender = render
            let image = await render.value
            guard !Task.isCancelled, let image else { return }
            self.detailTile = (image, rect)
        }
    }

    /// The zoom tile being rendered, so a caller (tests) can wait for it to end instead of watching the clock.
    var detailInProgress: Task<Void, Never>? { tileTask }

    func clearDetail() {
        tileTask?.cancel()
        tileRender?.cancel()
        detailTile = nil
    }
}
