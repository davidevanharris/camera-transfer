import SwiftUI
import PhotosUI
import CoreImage
import Vision

extension PhotoEditorModel {
    // MARK: Retouching

    var selectedRetouch: PhotoEditRetouchOperation? {
        document.retouch.first { $0.id == selectedRetouchID }
    }

    /// Places a retouch of the chosen kind where the user tapped on the shown photo.
    func addRetouch(atView p: PhotoEditPoint) {
        let target = sourcePoint(fromView: p)
        guard (0...1).contains(target.x), (0...1).contains(target.y) else { return }
        var op = PhotoEditRetouchOperation(kind: retouchTool, target: target, radius: retouchRadius, feather: retouchFeather)
        let long = max(Double(fullSize.width), Double(fullSize.height), 1)
        let w = Double(max(fullSize.width, 1))
        switch retouchTool {
        case .heal, .clone:
            // Start from a spot beside the target; the user drags the source where it fits.
            let dx = 2.5 * retouchRadius * long / w
            let room: Double = 1 - retouchRadius * long / w
            let x: Double = target.x + dx <= room ? target.x + dx : target.x - dx
            op.source = PhotoEditPoint(x: x, y: target.y)
        case .spot:
            if let bitmap = lastBitmapForAnalysis {
                let viewRadius = retouchRadius * long * Double(bitmap.width) / max(Double(PhotoEditGeometryMath.outputSize(source: fullSize, geometry: document.geometry).width), 1)
                let chosen = PhotoEditSpotSource.choose(pixels: bitmap.pixels, width: bitmap.width, height: bitmap.height, centre: p, radius: max(viewRadius, 2))
                op.source = sourcePoint(fromView: chosen)
            } else {
                op.source = PhotoEditPoint(x: min(target.x + 2.5 * retouchRadius * long / w, 1), y: target.y)
            }
        case .redEye:
            break
        }
        document.retouch.append(op)
        selectedRetouchID = op.id
        commit(op.kind.title)
    }

    func updateRetouch(_ id: UUID, live: Bool, label: String = "Move Retouch", _ change: (inout PhotoEditRetouchOperation) -> Void) {
        guard let index = document.retouch.firstIndex(where: { $0.id == id }) else { return }
        change(&document.retouch[index])
        if live { requestRender(interactive: true) } else { commit(label) }
    }

    func deleteRetouch(_ id: UUID) {
        document.retouch.removeAll { $0.id == id }
        selectedRetouchID = document.retouch.last?.id
        commit("Delete Retouch")
    }

    /// Red-eye circles on the pupils of faces Vision finds.
    func autoRedEye() async {
        guard let source = analysisSource else { return }
        isAnalysing = true
        defer { isAnalysing = false }
        let service = PhotoEditRenderService.shared
        let pupils = await Task.detached(priority: .userInitiated) { () -> [(PhotoEditPoint, Double)] in
            guard let cg = service.bitmap(source, measure: false)?.image else { return [] }
            return PhotoEditFaces.pupils(in: cg)
        }.value
        guard !pupils.isEmpty else {
            show("Vision found no eyes in this photo. Tap an eye with Red Eye chosen to fix it by hand.", error: false)
            return
        }
        for (point, radius) in pupils {
            document.retouch.append(PhotoEditRetouchOperation(kind: .redEye, target: point, radius: radius, feather: 0.4))
        }
        selectedRetouchID = document.retouch.last?.id
        commit("Auto Red Eye")
        show("Added red-eye correction to \(pupils.count) eye\(pupils.count == 1 ? "" : "s") Vision found. Only red areas inside each circle change.", error: false)
    }

    // MARK: Layers

    var selectedLayer: PhotoEditLayer? {
        document.layers.first { $0.id == selectedLayerID }
    }

    private func addLayer(_ layer: PhotoEditLayer, label: String) {
        document.layers.append(layer)
        selectedLayerID = layer.id
        commit(label)
    }

    /// A layer placed in the middle of what is shown.
    private func centreOfView() -> PhotoEditPoint { sourcePoint(fromView: .centre) }

    func addTextLayer() {
        addLayer(PhotoEditLayer(name: "Text", content: .text(PhotoEditTextContent(text: "Text")), centre: centreOfView(), width: 0.6, height: 0.15), label: "Add Text")
    }

    func addShapeLayer(_ kind: PhotoEditShapeContent.Kind) {
        let aspect = fullSize.height > 0 ? Double(fullSize.width / fullSize.height) : 1
        let height = kind == .line || kind == .arrow ? 0.06 : 0.3 * aspect
        addLayer(PhotoEditLayer(name: kind.title, content: .shape(PhotoEditShapeContent(kind: kind)), centre: centreOfView(), width: 0.3, height: min(height, 0.9)),
                 label: "Add \(kind.title)")
    }

    /// An image layer from picked data (copied into the edit store; the picked original is not changed).
    func addImageLayer(data: Data, fileExtension: String) async {
        do {
            // Written and read off the main thread: a large picture takes a while to write.
            let store = self.store
            let (name, read) = try await Task.detached(priority: .userInitiated) { () throws -> (String, CIImage?) in
                let name = try store.importLayerImage(data: data, fileExtension: fileExtension)
                return (name, CIImage(contentsOf: store.layerImageURL(name), options: [.applyOrientationProperty: true]))
            }.value
            guard let image = read else {
                show("The picked image could not be read.", error: true)
                return
            }
            layerImages[name] = PhotoEditRenderer.atOrigin(image)
            let e = image.extent
            let photoAspect = fullSize.height > 0 ? Double(fullSize.width / fullSize.height) : 1
            let width = 0.5
            let height = min(0.9, width * photoAspect * Double(e.height / max(e.width, 1)))
            addLayer(PhotoEditLayer(name: "Image", content: .image(PhotoEditImageContent(fileName: name)), centre: centreOfView(), width: width, height: height),
                     label: "Add Image Layer")
        } catch {
            show(PlainError.line("The picked image couldn't be added. Your edit is unchanged; try again.", detail: error.localizedDescription), error: true)
        }
    }

    func updateLayer(_ id: UUID, live: Bool, label: String = "Change Layer", _ change: (inout PhotoEditLayer) -> Void) {
        guard let index = document.layers.firstIndex(where: { $0.id == id }) else { return }
        change(&document.layers[index])
        if live { requestRender(interactive: true) } else { commit(label) }
        if case .image(let content) = document.layers[index].content, content.removeBackground {
            prepareCutout(content.fileName)
        }
    }

    func deleteLayer(_ id: UUID) {
        document.layers.removeAll { $0.id == id }
        selectedLayerID = document.layers.last?.id
        commit("Delete Layer")
    }

    /// Moves a layer up (towards the top) or down in the stack.
    func moveLayer(_ id: UUID, up: Bool) {
        guard let index = document.layers.firstIndex(where: { $0.id == id }) else { return }
        let target = up ? index + 1 : index - 1
        guard target >= 0, target < document.layers.count else { return }
        document.layers.swapAt(index, target)
        commit(up ? "Bring Layer Forward" : "Send Layer Backward")
    }

    /// Adds the photo picked for an image layer (from the picker on the editor's root).
    func addImageLayer(picked item: PhotosPickerItem) async {
        if let id = item.itemIdentifier, PhotoAccess.canReadOwnAssets {
            // Through PhotoKit, so the app's offline setting for iCloud originals applies.
            switch await PhotoEditOriginal.imageData(forAsset: id) {
            case .success(let picked):
                await addImageLayer(data: picked.0, fileExtension: picked.1)
            case .failure(let reason):
                show(reason.message, error: true)
            }
        } else if let data = try? await item.loadTransferable(type: Data.self) {
            let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "heic"
            await addImageLayer(data: data, fileExtension: ext)
        } else {
            show("The picked image could not be loaded.", error: true)
        }
    }

    /// Loads image layers of the recipe from the edit store (and their cut-outs).
    func loadLayerImages() {
        for layer in document.layers {
            guard case .image(let content) = layer.content else { continue }
            if layerImages[content.fileName] == nil,
               let image = CIImage(contentsOf: store.layerImageURL(content.fileName), options: [.applyOrientationProperty: true]) {
                layerImages[content.fileName] = PhotoEditRenderer.atOrigin(image)
            }
            if content.removeBackground { prepareCutout(content.fileName) }
        }
    }

    /// The layer image without its background (Vision's foreground mask as transparency).
    func prepareCutout(_ fileName: String) {
        let key = PhotoEditLayerImages.cutoutKey(fileName)
        guard layerImages[key] == nil, let image = layerImages[fileName], !aiTasksLayer.contains(fileName) else { return }
        aiTasksLayer.insert(fileName)
        let service = PhotoEditRenderService.shared
        Task { [weak self] in
            let cutout = await Task.detached(priority: .userInitiated) { () -> CIImage? in
                let small = PhotoEditRenderService.fit(image, longEdge: 2048)
                guard let cg = service.bitmap(small, measure: false)?.image,
                      case .found(let mask) = PhotoEditAIMaskFinder.subject(in: cg) else { return nil }
                return PhotoEditCutout.apply(mask: mask, to: image)
            }.value
            guard let self else { return }
            self.aiTasksLayer.remove(fileName)
            if let cutout {
                self.layerImages[key] = cutout
                self.requestRender(interactive: false)
            } else {
                self.show("Vision found no subject in the layer image, so its background stays.", error: false)
            }
        }
    }
}

/// Transparency from a grey mask.
enum PhotoEditCutout {
    /// `image` where the mask is white, transparent where it is black (mask stretched over it).
    static func apply(mask: CIImage, to input: CIImage) -> CIImage {
        let image = PhotoEditRenderer.atOrigin(input)
        let e = image.extent
        let m = PhotoEditRenderer.atOrigin(mask)
        let stretched = m.transformed(by: CGAffineTransform(scaleX: e.width / max(m.extent.width, 1), y: e.height / max(m.extent.height, 1)))
        return image.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0)).cropped(to: e),
            kCIInputMaskImageKey: stretched
        ]).cropped(to: e)
    }
}

/// Eyes found by Vision, for red-eye correction.
enum PhotoEditFaces {
    /// Pupil centres (normalised, origin top left) and a radius (fraction of the long side).
    static func pupils(in image: CGImage) -> [(PhotoEditPoint, Double)] {
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.performBackgroundSafe([request])) != nil, let faces = request.results else { return [] }
        let w = Double(image.width), h = Double(image.height)
        let long = max(w, h)
        var found: [(PhotoEditPoint, Double)] = []
        for face in faces {
            guard let landmarks = face.landmarks else { continue }
            let box = face.boundingBox
            func imagePoint(_ p: CGPoint) -> PhotoEditPoint {
                // Landmark points are relative to the face box; Vision's origin is bottom left.
                let x = Double(box.minX + p.x * box.width)
                let y = Double(box.minY + p.y * box.height)
                return PhotoEditPoint(x: x, y: 1 - y)
            }
            for (pupil, eye) in [(landmarks.leftPupil, landmarks.leftEye), (landmarks.rightPupil, landmarks.rightEye)] {
                guard let pupilPoint = pupil?.normalizedPoints.first else { continue }
                let centre = imagePoint(pupilPoint)
                var radius = 0.01
                if let eyePoints = eye?.normalizedPoints, !eyePoints.isEmpty {
                    let xs = eyePoints.map { Double(box.minX + $0.x * box.width) * w }
                    let width = (xs.max() ?? 0) - (xs.min() ?? 0)
                    radius = max(width * 0.3 / long, 0.003)
                }
                found.append((centre, radius))
            }
        }
        return found
    }
}
