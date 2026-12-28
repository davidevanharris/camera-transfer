import Foundation
import CoreImage
import CoreVideo
import UIKit

// Video editor: draws one output frame with Core Image. Used by the custom compositor for preview and export
// (the same code, so what plays is what exports). Everything is built from Apple's built-in Core Image
// filters; looks are procedural colour cubes, not downloaded LUTs.
//
// Coordinates: Core Image's origin is bottom left with y up. The project stores positions with y down (as
// the screen shows them) and converts here.

final class EditorFrameRenderer: @unchecked Sendable {
    let dynamicRange: EditorDynamicRange
    /// GPU in front; the CPU one while the app is in the background (an export goes on there under a
    /// continued task, and the GPU is not available to this app then).
    var context: CIContext { BackgroundCompute.cpuOnly ? cpuContext : gpuContext }
    private let gpuContext: CIContext
    private let cpuContext: CIContext
    private let lock = NSLock()
    /// Stills given as images (kept for the renderer's life; tests and small images).
    private var stills: [String: CIImage] = [:]
    /// Stills given as files (`EditorStillFiles`): decoded when a frame needs them.
    private var stillFiles: [String: EditorStillFiles.File] = [:]
    /// The most recently used decoded still files, newest last; never more than `stillCacheLimit`.
    private var decodedStills: [(key: String, image: CIImage)] = []
    /// Enough for a transition between two photos plus one overlay photo.
    static let stillCacheLimit = 3
    /// Stills whose file could not be read when a frame needed them (drawn black): an export says so.
    private var missingStills: Set<String> = []
    /// Decodes a still file (replaceable in tests to count loads).
    var decodeStill: (URL) -> CGImage? = EditorStillFiles.decode
    private var textCache: [String: (image: CIImage, origin: CGPoint)] = [:]
    private var cubeCache: [String: Data] = [:]

    init(dynamicRange: EditorDynamicRange = .sdr) {
        self.dynamicRange = dynamicRange
        let working = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? CGColorSpaceCreateDeviceRGB()
        gpuContext = CIContext(options: [.workingColorSpace: working, .workingFormat: NSNumber(value: CIFormat.RGBAh.rawValue), .cacheIntermediates: false])
        cpuContext = CIContext(options: [.workingColorSpace: working, .workingFormat: NSNumber(value: CIFormat.RGBAh.rawValue), .cacheIntermediates: false,
                                         .useSoftwareRenderer: true])

        // Decoded stills, drawn titles and colour tables are made again when a frame needs them: they go on a
        // memory warning, on memory pressure and in the background (an export there goes on, a little slower).
        ImageCacheRegistry.shared.register(owner: self, name: "Video editor frames") { [weak self] in
            self?.releaseRebuildable()
        }
    }

    /// Lets go of everything a frame can make again: decoded still files, drawn titles and captions, colour
    /// tables and the contexts' caches. Stills given as images (`setStill(_:for:)`) stay: they have no file.
    /// Never waits for a frame being built on the calling thread (it can be the main thread): then it is done
    /// on a background queue once that frame has its still.
    func releaseRebuildable() {
        if lock.try() {
            releaseRebuildableLocked()
            lock.unlock()
        } else {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let self else { return }
                self.lock.lock()
                self.releaseRebuildableLocked()
                self.lock.unlock()
            }
        }
    }

    private func releaseRebuildableLocked() {
        decodedStills.removeAll()
        textCache.removeAll()
        cubeCache.removeAll()
        gpuContext.clearCaches()
        cpuContext.clearCaches()
    }

    /// How many drawn titles and captions are kept (tests).
    var drawnTextCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return textCache.count
    }

    var outputColorSpace: CGColorSpace {
        if dynamicRange == .hdr, let hlg = CGColorSpace(name: CGColorSpace.itur_2100_HLG) { return hlg }
        return CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()
    }

    // MARK: Stills

    func setStill(_ image: CGImage, for ref: EditorMediaRef) {
        lock.lock()
        stills[ref.cacheKey] = CIImage(cgImage: image)
        lock.unlock()
    }

    /// A still kept in a file; nothing is decoded until a frame shows it.
    func setStill(file: EditorStillFiles.File, for ref: EditorMediaRef) {
        lock.lock()
        let replaced = stillFiles.updateValue(file, forKey: ref.cacheKey)
        decodedStills.removeAll { $0.key == ref.cacheKey }
        lock.unlock()
        if let replaced, replaced.owned, replaced.url != file.url { try? FileManager.default.removeItem(at: replaced.url) }
    }

    func hasStill(_ ref: EditorMediaRef) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return stills[ref.cacheKey] != nil || stillFiles[ref.cacheKey] != nil
    }

    /// How many photos could not be read from their files (gone from Caches) and were drawn black.
    var missingStillCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return missingStills.count
    }

    /// How many still files are decoded in memory now (at most `stillCacheLimit`).
    var decodedStillCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return decodedStills.count
    }

    func still(_ ref: EditorMediaRef) -> CIImage? {
        let key = ref.cacheKey
        lock.lock()
        defer { lock.unlock() }
        if let image = stills[key] { return image }
        guard let file = stillFiles[key] else { return nil }
        if let index = decodedStills.firstIndex(where: { $0.key == key }) {
            let hit = decodedStills.remove(at: index)
            decodedStills.append(hit)
            return hit.image
        }
        // Decoded under the lock so two frames never hold extra copies; the oldest is let go first.
        guard let cgImage = decodeStill(file.url) else {
            missingStills.insert(key)
            return nil
        }
        let image = CIImage(cgImage: cgImage)
        if decodedStills.count >= Self.stillCacheLimit { decodedStills.removeFirst(decodedStills.count - Self.stillCacheLimit + 1) }
        decodedStills.append((key, image))
        return image
    }

    deinit {
        for file in stillFiles.values where file.owned { try? FileManager.default.removeItem(at: file.url) }
    }

    // MARK: Frame

    /// The whole picture at `time`.
    func compose(_ segment: EditorRenderSegment, at time: EditorTime, sources: [EditorTrackSlot: CIImage], size: CGSize) -> CIImage {
        let frame = CGRect(origin: .zero, size: size)
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: frame)
        var picture: CIImage
        switch segment.primary {
        case .none:
            picture = black
        case .single(let layer):
            picture = (layerImage(layer, at: time, sources: sources, size: size) ?? black).composited(over: black)
        case .transition(let transition):
            let outgoing = (layerImage(transition.outgoing, at: time, sources: sources, size: size) ?? black).composited(over: black)
            let incoming = (layerImage(transition.incoming, at: time, sources: sources, size: size) ?? black).composited(over: black)
            picture = Self.transition(from: outgoing, to: incoming, kind: transition.kind, progress: transition.progress(at: time), size: size)
        }
        for layer in segment.overlays {
            guard let top = layerImage(layer, at: time, sources: sources, size: size) else { continue }
            let compositing = layer.compositing ?? EditorCompositing()
            let opacity = compositing.opacity(at: time - layer.start, duration: layer.duration)
            picture = Self.blend(top, over: picture, mode: compositing.blend, opacity: opacity)
        }
        for caption in segment.captions {
            if let drawn = captionImage(caption.text, placement: caption.placement, size: size) {
                picture = drawn.0.transformed(by: CGAffineTransform(translationX: drawn.1.x, y: drawn.1.y)).composited(over: picture)
            }
        }
        return picture.cropped(to: frame)
    }

    func render(_ image: CIImage, to buffer: CVPixelBuffer) {
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        context.render(image, to: buffer, bounds: CGRect(origin: .zero, size: size), colorSpace: outputColorSpace)
    }

    /// One layer, transformed and coloured, in output coordinates (nil when its source is missing).
    func layerImage(_ layer: EditorRenderLayer, at time: EditorTime, sources: [EditorTrackSlot: CIImage], size: CGSize) -> CIImage? {
        let local = time - layer.start
        switch layer.source {
        case .black:
            return CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(origin: .zero, size: size))
        case .title(let title):
            return titleImage(title, local: local, duration: layer.duration, size: size)
        case .still(let ref):
            guard let image = still(ref) else { return nil }
            return Self.place(image, clip: layer.clip, compositing: layer.compositing, local: local, size: size, cubes: self)
        case .track(let slot):
            guard var image = sources[slot] else { return nil }
            if let info = layer.info {
                image = image.oriented(EditorMediaProbe.orientation(info.affineTransform))
            }
            image = Self.toOrigin(image)
            if let stabilization = layer.clip.stabilization, stabilization.enabled, layer.clip.kind == .video {
                let source = layer.clip.sourceTime(atLocal: local).seconds
                image = Self.stabilized(image, correction: stabilization.correction(atSource: source), zoom: stabilization.zoom)
            }
            return Self.place(image, clip: layer.clip, compositing: layer.compositing, local: local, size: size, cubes: self)
        }
    }

    // MARK: Layer pipeline (static, testable)

    static func toOrigin(_ image: CIImage) -> CIImage {
        let origin = image.extent.origin
        guard origin != .zero, origin.x.isFinite, origin.y.isFinite else { return image }
        return image.transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
    }

    /// Moves the picture by the correction (fractions of the frame, y up) and zooms in so the edges stay covered.
    static func stabilized(_ image: CIImage, correction: (x: Double, y: Double), zoom: Double) -> CIImage {
        let extent = image.extent
        let w = extent.width, h = extent.height
        let z = CGFloat(max(1, zoom))
        let moved = image.transformed(by: CGAffineTransform(translationX: CGFloat(correction.x) * w, y: CGFloat(correction.y) * h))
        let zoomed = moved.transformed(by: CGAffineTransform(translationX: -w / 2, y: -h / 2)
            .concatenating(CGAffineTransform(scaleX: z, y: z))
            .concatenating(CGAffineTransform(translationX: w / 2, y: h / 2)))
        // Keep the frame's size even where the moved picture does not reach (transparent there), so the
        // fit into the output never changes from frame to frame.
        let clear = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0)).cropped(to: extent)
        return zoomed.cropped(to: extent).composited(over: clear)
    }

    /// Orientation fixes, crop, chroma key, colour, fit into the frame, then position, scale and rotation.
    static func place(_ input: CIImage, clip: EditorClip, compositing: EditorCompositing?, local: EditorTime, size: CGSize,
                      cubes: EditorFrameRenderer?) -> CIImage {
        var image = toOrigin(input)
        let transform = clip.transform
        for _ in 0..<(((transform.quarterTurns % 4) + 4) % 4) { image = toOrigin(image.oriented(.right)) }
        if transform.flipHorizontal { image = toOrigin(image.oriented(.upMirrored)) }
        if transform.flipVertical { image = toOrigin(image.oriented(.downMirrored)) }
        if !transform.crop.isFull {
            let crop = transform.crop.clamped
            let w = image.extent.width, h = image.extent.height
            let rect = CGRect(x: CGFloat(crop.x) * w, y: CGFloat(1 - crop.y - crop.height) * h,
                              width: CGFloat(crop.width) * w, height: CGFloat(crop.height) * h)
            image = toOrigin(image.cropped(to: rect))
        }
        if let key = compositing?.chromaKey, let cubes {
            image = cubes.chromaKeyed(image, key)
        }
        image = colorAdjusted(image, clip.color, cubes: cubes)
        // Fit (or fill) the frame, centred.
        let w = max(1, image.extent.width), h = max(1, image.extent.height)
        let fitScale = transform.fill ? max(size.width / w, size.height / h) : min(size.width / w, size.height / h)
        image = image.transformed(by: CGAffineTransform(scaleX: fitScale, y: fitScale))
        image = image.transformed(by: CGAffineTransform(translationX: (size.width - w * fitScale) / 2, y: (size.height - h * fitScale) / 2))
        // Position, scale and rotation (keyframed), about the centre of the frame.
        let state = transform.state(at: local)
        let isIdentity = abs(state.scale - 1) < 1e-9 && abs(state.positionX) < 1e-9 && abs(state.positionY) < 1e-9 && abs(state.rotation) < 1e-9
        if !isIdentity {
            let cx = size.width / 2, cy = size.height / 2
            let s = CGFloat(max(0.01, state.scale))
            let angle = -CGFloat(state.rotation) * .pi / 180
            let t = CGAffineTransform(translationX: -cx, y: -cy)
                .concatenating(CGAffineTransform(scaleX: s, y: s))
                .concatenating(CGAffineTransform(rotationAngle: angle))
                .concatenating(CGAffineTransform(translationX: cx + CGFloat(state.positionX) * size.width,
                                                 y: cy - CGFloat(state.positionY) * size.height))
            image = image.transformed(by: t)
        }
        if compositing == nil {
            // Storyline pictures never spill outside the frame.
            image = image.cropped(to: CGRect(origin: .zero, size: size))
        }
        return image
    }

    static func colorAdjusted(_ input: CIImage, _ color: EditorColor, cubes: EditorFrameRenderer?) -> CIImage {
        guard !color.isNeutral else { return input }
        var image = input
        if abs(color.exposure) > 1e-6 {
            image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: color.exposure])
        }
        if abs(color.temperature) > 1e-6 || abs(color.tint) > 1e-6 {
            // The picture is treated as lit at a different colour temperature and brought to 6500 K: a higher
            // assumed temperature warms it.
            image = image.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: CGFloat(6500 + color.temperature * 3000), y: CGFloat(color.tint * 60)),
                "inputTargetNeutral": CIVector(x: 6500, y: 0)
            ])
        }
        if abs(color.contrast - 1) > 1e-6 || abs(color.saturation - 1) > 1e-6 {
            image = image.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: color.saturation, kCIInputContrastKey: color.contrast, kCIInputBrightnessKey: 0
            ])
        }
        if color.curve != EditorColor.neutralCurve, color.curve.count == 5 {
            var parameters: [String: Any] = [:]
            for index in 0..<5 {
                parameters["inputPoint\(index)"] = CIVector(x: CGFloat(index) * 0.25, y: CGFloat(min(1, max(0, color.curve[index]))))
            }
            image = image.applyingFilter("CIToneCurve", parameters: parameters)
        }
        if color.look != .none, color.lookAmount > 0 {
            let looked = look(image, color.look, cubes: cubes)
            if color.lookAmount >= 0.999 {
                image = looked
            } else {
                image = image.applyingFilter("CIDissolveTransition", parameters: [
                    kCIInputTargetImageKey: looked, kCIInputTimeKey: color.lookAmount
                ])
            }
        }
        return image.cropped(to: input.extent)
    }

    static func look(_ image: CIImage, _ look: EditorLook, cubes: EditorFrameRenderer?) -> CIImage {
        switch look {
        case .none: return image
        case .vivid:
            return image.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.7])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.1, kCIInputContrastKey: 1.06, kCIInputBrightnessKey: 0])
        case .warm:
            return image.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 8200, y: 10), "inputTargetNeutral": CIVector(x: 6500, y: 0)])
        case .cool:
            return image.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 5200, y: -5), "inputTargetNeutral": CIVector(x: 6500, y: 0)])
        case .mono: return image.applyingFilter("CIPhotoEffectMono")
        case .noir: return image.applyingFilter("CIPhotoEffectNoir")
        case .faded: return image.applyingFilter("CIPhotoEffectFade")
        case .sepia: return image.applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: 0.85])
        case .tealOrange:
            let data = cubes?.cube("tealOrange") { EditorColorCubes.tealOrange(dimension: 32) } ?? EditorColorCubes.tealOrange(dimension: 32)
            return EditorColorCubes.apply(data, dimension: 32, to: image)
        }
    }

    func chromaKeyed(_ image: CIImage, _ key: EditorChromaKey) -> CIImage {
        let name = String(format: "key-%.1f-%.1f-%.1f-%.2f", key.hue, key.tolerance, key.softness, key.minimumSaturation)
        let data = cube(name) { EditorColorCubes.chromaKey(key, dimension: 32) }
        return EditorColorCubes.apply(data, dimension: 32, to: image)
    }

    fileprivate func cube(_ name: String, make: () -> Data) -> Data {
        lock.lock()
        if let data = cubeCache[name] {
            lock.unlock()
            return data
        }
        lock.unlock()
        let data = make()
        lock.lock()
        cubeCache[name] = data
        lock.unlock()
        return data
    }

    // MARK: Transitions and blending (static, testable)

    static func transition(from outgoing: CIImage, to incoming: CIImage, kind: EditorTransitionKind, progress: Double, size: CGSize) -> CIImage {
        let p = CGFloat(min(1, max(0, progress)))
        let frame = CGRect(origin: .zero, size: size)
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: frame)
        func dissolve(_ a: CIImage, _ b: CIImage, _ t: CGFloat) -> CIImage {
            a.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: b, kCIInputTimeKey: t]).cropped(to: frame)
        }
        switch kind {
        case .crossDissolve:
            return dissolve(outgoing, incoming, p)
        case .fadeThroughBlack:
            return p < 0.5 ? dissolve(outgoing, black, p * 2) : dissolve(black, incoming, p * 2 - 1)
        case .slideLeft, .slideRight:
            let direction: CGFloat = kind == .slideLeft ? 1 : -1
            let shiftIn = (1 - p) * size.width * direction
            let shiftOut = -p * size.width * direction
            let a = outgoing.transformed(by: CGAffineTransform(translationX: shiftOut, y: 0))
            let b = incoming.transformed(by: CGAffineTransform(translationX: shiftIn, y: 0))
            return b.composited(over: a).composited(over: black).cropped(to: frame)
        case .wipeLeft, .wipeRight, .wipeUp, .wipeDown:
            let rect: CGRect
            switch kind {
            case .wipeLeft: rect = CGRect(x: (1 - p) * size.width, y: 0, width: p * size.width, height: size.height)
            case .wipeRight: rect = CGRect(x: 0, y: 0, width: p * size.width, height: size.height)
            case .wipeUp: rect = CGRect(x: 0, y: 0, width: size.width, height: p * size.height)
            default: rect = CGRect(x: 0, y: (1 - p) * size.height, width: size.width, height: p * size.height)
            }
            return incoming.cropped(to: rect).composited(over: outgoing).cropped(to: frame)
        }
    }

    static func withOpacity(_ image: CIImage, _ opacity: Double) -> CIImage {
        guard opacity < 0.999 else { return image }
        return image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(0, opacity)))])
    }

    static func blend(_ top: CIImage, over bottom: CIImage, mode: EditorBlendMode, opacity: Double) -> CIImage {
        guard opacity > 0.001 else { return bottom }
        let filter: String
        switch mode {
        case .normal: return withOpacity(top, opacity).composited(over: bottom)
        case .multiply: filter = "CIMultiplyBlendMode"
        case .screen: filter = "CIScreenBlendMode"
        case .overlay: filter = "CIOverlayBlendMode"
        case .softLight: filter = "CISoftLightBlendMode"
        case .lighten: filter = "CILightenBlendMode"
        case .darken: filter = "CIDarkenBlendMode"
        case .add: filter = "CIAdditionCompositing"
        case .difference: filter = "CIDifferenceBlendMode"
        }
        let blended = top.applyingFilter(filter, parameters: [kCIInputBackgroundImageKey: bottom]).cropped(to: bottom.extent)
        if opacity >= 0.999 { return blended }
        return bottom.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: blended, kCIInputTimeKey: opacity])
            .cropped(to: bottom.extent)
    }

    // MARK: Titles and captions

    func titleImage(_ title: EditorTitle, local: EditorTime, duration: EditorTime, size: CGSize) -> CIImage? {
        let key = "title|\(title.hashValue)|\(Int(size.width))x\(Int(size.height))"
        let cached: (image: CIImage, origin: CGPoint)?
        lock.lock()
        cached = textCache[key]
        lock.unlock()
        let block: (image: CIImage, origin: CGPoint)
        if let cached {
            block = cached
        } else {
            guard let made = EditorTitleDrawing.block(for: title, size: size) else { return nil }
            block = made
            lock.lock()
            if textCache.count > 64 { textCache.removeAll() }
            textCache[key] = made
            lock.unlock()
        }
        return EditorTitleDrawing.animated(block.image, origin: block.origin, title: title, local: local, duration: duration, size: size)
    }

    func captionImage(_ text: String, placement: EditorCaptionPlacement, size: CGSize) -> (CIImage, CGPoint)? {
        let key = "caption|\(placement.rawValue)|\(text)|\(Int(size.width))x\(Int(size.height))"
        lock.lock()
        let cached = textCache[key]
        lock.unlock()
        if let cached { return (cached.image, cached.origin) }
        guard let made = EditorTitleDrawing.caption(text, placement: placement, size: size) else { return nil }
        lock.lock()
        if textCache.count > 256 { textCache.removeAll() }
        textCache[key] = made
        lock.unlock()
        return (made.image, made.origin)
    }
}

// MARK: - Colour cubes

enum EditorColorCubes {
    static func apply(_ data: Data, dimension: Int, to image: CIImage) -> CIImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": dimension, "inputCubeData": data, "inputColorSpace": space
        ])
    }

    static func hsv(_ r: Double, _ g: Double, _ b: Double) -> (h: Double, s: Double, v: Double) {
        let maxValue = max(r, g, b), minValue = min(r, g, b)
        let delta = maxValue - minValue
        var hue = 0.0
        if delta > 1e-9 {
            if maxValue == r { hue = 60 * (((g - b) / delta).truncatingRemainder(dividingBy: 6)) }
            else if maxValue == g { hue = 60 * ((b - r) / delta + 2) }
            else { hue = 60 * ((r - g) / delta + 4) }
        }
        if hue < 0 { hue += 360 }
        return (hue, maxValue > 0 ? delta / maxValue : 0, maxValue)
    }

    /// Alpha for one colour under a key (0 = removed).
    static func keyAlpha(r: Double, g: Double, b: Double, key: EditorChromaKey) -> Double {
        let (h, s, v) = hsv(r, g, b)
        guard s >= key.minimumSaturation, v > 0.12 else { return 1 }
        var distance = abs(h - key.hue).truncatingRemainder(dividingBy: 360)
        if distance > 180 { distance = 360 - distance }
        if distance <= key.tolerance { return 0 }
        if key.softness > 0, distance <= key.tolerance + key.softness { return (distance - key.tolerance) / key.softness }
        return 1
    }

    static func chromaKey(_ key: EditorChromaKey, dimension n: Int) -> Data {
        var cube = [Float](repeating: 0, count: n * n * n * 4)
        let scale = Double(n - 1)
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let rf = Double(r) / scale, gf = Double(g) / scale, bf = Double(b) / scale
                    let alpha = keyAlpha(r: rf, g: gf, b: bf, key: key)
                    let index = ((b * n + g) * n + r) * 4
                    cube[index] = Float(rf * alpha)
                    cube[index + 1] = Float(gf * alpha)
                    cube[index + 2] = Float(bf * alpha)
                    cube[index + 3] = Float(alpha)
                }
            }
        }
        return cube.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// Shadows towards teal, light tones towards orange; luminance kept.
    static func tealOrange(dimension n: Int) -> Data {
        var cube = [Float](repeating: 0, count: n * n * n * 4)
        let scale = Double(n - 1)
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let rf = Double(r) / scale, gf = Double(g) / scale, bf = Double(b) / scale
                    let luma = 0.2126 * rf + 0.7152 * gf + 0.0722 * bf
                    let teal = (0.0, 0.55, 0.6), orange = (1.0, 0.62, 0.35)
                    let w = luma
                    let tint = (teal.0 * (1 - w) + orange.0 * w, teal.1 * (1 - w) + orange.1 * w, teal.2 * (1 - w) + orange.2 * w)
                    let strength = 0.28
                    var nr = rf * (1 - strength) + tint.0 * luma * strength * 1.4
                    var ng = gf * (1 - strength) + tint.1 * luma * strength * 1.4
                    var nb = bf * (1 - strength) + tint.2 * luma * strength * 1.4
                    let newLuma = 0.2126 * nr + 0.7152 * ng + 0.0722 * nb
                    if newLuma > 1e-6 {
                        let k = luma / newLuma
                        nr *= k; ng *= k; nb *= k
                    }
                    let index = ((b * n + g) * n + r) * 4
                    cube[index] = Float(min(1, max(0, nr)))
                    cube[index + 1] = Float(min(1, max(0, ng)))
                    cube[index + 2] = Float(min(1, max(0, nb)))
                    cube[index + 3] = 1
                }
            }
        }
        return cube.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}

// MARK: - Title drawing

enum EditorTitleDrawing {
    /// Title-safe margin (each side) as a fraction of the frame.
    static let safeMargin: CGFloat = 0.05

    static func font(_ font: EditorTitleFont, size: CGFloat, bold: Bool) -> UIFont {
        let weight: UIFont.Weight = bold ? .bold : .regular
        switch font {
        case .condensed:
            return UIFont.systemFont(ofSize: size, weight: weight, width: .condensed)
        case .system:
            return UIFont.systemFont(ofSize: size, weight: weight)
        case .rounded, .serif, .monospaced:
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            let design: UIFontDescriptor.SystemDesign = font == .rounded ? .rounded : (font == .serif ? .serif : .monospaced)
            if let descriptor = base.fontDescriptor.withDesign(design) { return UIFont(descriptor: descriptor, size: size) }
            return base
        }
    }

    static func uiColor(_ c: EditorRGBA) -> UIColor {
        UIColor(red: CGFloat(c.red), green: CGFloat(c.green), blue: CGFloat(c.blue), alpha: CGFloat(c.alpha))
    }

    /// The text block as an image and where its bottom-left corner sits (Core Image coordinates).
    static func block(for title: EditorTitle, size: CGSize) -> (image: CIImage, origin: CGPoint)? {
        let text = title.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle = title.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !subtitle.isEmpty else { return nil }
        let fontSize = max(8, CGFloat(title.size) * size.height)
        let margin = title.keepInSafeArea ? safeMargin : 0.01
        let maxWidth = size.width * (1 - 2 * margin)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = (title.style == .lowerThird || title.style == .upperThird) ? .left : .center
        paragraph.lineBreakMode = .byWordWrapping
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.7)
        shadow.shadowBlurRadius = fontSize * 0.12
        shadow.shadowOffset = CGSize(width: 0, height: fontSize * 0.04)
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font(title.font, size: fontSize, bold: title.bold),
            .foregroundColor: uiColor(title.color),
            .paragraphStyle: paragraph
        ]
        if title.background == .shadow { attributes[.shadow] = shadow }
        let string = NSMutableAttributedString(string: text, attributes: attributes)
        if !subtitle.isEmpty {
            var secondary = attributes
            secondary[.font] = font(title.font, size: fontSize * 0.6, bold: false)
            string.append(NSAttributedString(string: (text.isEmpty ? "" : "\n") + subtitle, attributes: secondary))
        }
        let measured = string.boundingRect(with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                                           options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).integral
        let padX = title.background == .bar || title.background == .box ? fontSize * 0.45 : fontSize * 0.15
        let padY = title.background == .bar || title.background == .box ? fontSize * 0.25 : fontSize * 0.15
        let blockSize = CGSize(width: min(size.width, measured.width + padX * 2), height: measured.height + padY * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: blockSize, format: format).image { context in
            let rect = CGRect(origin: .zero, size: blockSize)
            switch title.background {
            case .bar:
                uiColor(title.backgroundColor).setFill()
                context.fill(rect)
            case .box:
                uiColor(title.backgroundColor).setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: fontSize * 0.3).fill()
            case .none, .shadow:
                break
            }
            string.draw(with: CGRect(x: padX, y: padY, width: blockSize.width - padX * 2, height: measured.height),
                        options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
        guard let cg = rendered.cgImage else { return nil }
        let image = CIImage(cgImage: cg)
        let safeX = size.width * margin, safeY = size.height * margin
        let origin: CGPoint
        switch title.style {
        case .centered, .credits:
            origin = CGPoint(x: (size.width - blockSize.width) / 2, y: (size.height - blockSize.height) / 2)
        case .lowerThird:
            origin = CGPoint(x: safeX, y: safeY + size.height * 0.06)
        case .upperThird:
            origin = CGPoint(x: safeX, y: size.height - safeY - size.height * 0.04 - blockSize.height)
        }
        return (image, origin)
    }

    /// Placement with the in and out animation at clip-local time `local`.
    static func animated(_ image: CIImage, origin: CGPoint, title: EditorTitle, local: EditorTime, duration: EditorTime, size: CGSize) -> CIImage {
        var x = origin.x, y = origin.y
        var opacity = 1.0
        var scale: CGFloat = 1
        if title.style == .credits {
            // Rolls from below the frame to above it over the clip.
            let f = duration.ticks > 0 ? CGFloat(local.ticks) / CGFloat(duration.ticks) : 0
            y = -image.extent.height + (size.height + image.extent.height) * min(1, max(0, f))
        } else {
            let length = max(1, title.animationDuration.ticks)
            func eased(_ t: Double) -> Double { let c = min(1, max(0, t)); return c * c * (3 - 2 * c) }
            let pIn = eased(Double(local.ticks) / Double(length))
            let pOut = eased(Double((duration - local).ticks) / Double(length))
            func apply(_ animation: EditorTitleAnimation, _ p: Double) {
                switch animation {
                case .none: break
                case .fade: opacity *= p
                case .rise:
                    opacity *= p
                    y -= CGFloat(1 - p) * size.height * 0.05
                case .pop:
                    opacity *= p
                    scale *= CGFloat(0.85 + 0.15 * p)
                case .slide:
                    opacity *= p
                    x -= CGFloat(1 - p) * size.width * 0.08
                }
            }
            apply(title.animationIn, pIn)
            apply(title.animationOut, pOut)
        }
        var transform = CGAffineTransform(translationX: x, y: y)
        if abs(scale - 1) > 0.001 {
            let w = image.extent.width, h = image.extent.height
            transform = CGAffineTransform(translationX: -w / 2, y: -h / 2)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: x + w / 2, y: y + h / 2))
        }
        return EditorFrameRenderer.withOpacity(image.transformed(by: transform), opacity)
    }

    static func caption(_ text: String, placement: EditorCaptionPlacement, size: CGSize) -> (image: CIImage, origin: CGPoint)? {
        var title = EditorTitle(text: text, style: .centered)
        title.size = 0.045
        title.bold = false
        title.background = .box
        title.backgroundColor = EditorRGBA(red: 0, green: 0, blue: 0, alpha: 0.65)
        title.keepInSafeArea = true
        guard let block = block(for: title, size: size) else { return nil }
        let w = block.image.extent.width, h = block.image.extent.height
        let margin = size.height * (safeMargin + 0.03)
        let y = placement == .bottom ? margin : size.height - margin - h
        return (block.image, CGPoint(x: (size.width - w) / 2, y: y))
    }
}
