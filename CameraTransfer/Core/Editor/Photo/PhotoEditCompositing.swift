import Foundation
import CoreImage
import CoreGraphics
import UIKit

// Retouching and layers.
//
// Retouching works on the original's pixels, before the adjustments, one circle at a time:
// - Clone copies the source circle exactly.
// - Heal copies the source's texture and shifts its colour and brightness to match what surrounds
//   the target (a smoothed difference measured just outside the circle). Not Photoshop's
//   Content-Aware patch search: it works best on even areas (skin, sky, walls) and copies visible
//   structure when the source has it.
// - Spot removal is a heal whose source the app chooses (see `PhotoEditSpotSource`).
// - Red eye replaces red with the average of green and blue where red dominates inside the circle.
// Only the circle's bounding box is computed for each step.
//
// Layers are drawn above the adjusted photo with their opacity and blend mode: text and shapes are
// drawn with Core Graphics at the size they cover; image layers come from the edit store.

enum PhotoEditRetouchRenderer {
    static func apply(_ operations: [PhotoEditRetouchOperation], to input: CIImage, scale: Double, options: PhotoEditRenderOptions) -> CIImage {
        guard !operations.isEmpty else { return input }
        var image = input
        let e = image.extent
        let long = Double(max(e.width, e.height))
        for op in operations {
            let r = max(op.radius * long, 1.5)
            let target = PhotoEditRenderer.ciPoint(op.target, in: e).cgPointValue
            let reach = CGFloat(r * 1.1)
            let area = CGRect(x: target.x - reach, y: target.y - reach, width: reach * 2, height: reach * 2).integral.intersection(e)
            guard !area.isNull, area.width >= 1, area.height >= 1 else { continue }
            let mask = circle(at: target, radius: r, feather: op.feather).cropped(to: area)
            var patch: CIImage
            switch op.kind {
            case .clone, .heal, .spot:
                guard let sourcePoint = op.source else { continue }
                let s = PhotoEditRenderer.ciPoint(sourcePoint, in: e).cgPointValue
                let shift = CGAffineTransform(translationX: target.x - s.x, y: target.y - s.y)
                let shifted = image.clampedToExtent().transformed(by: shift)
                if op.kind == .clone {
                    patch = shifted.cropped(to: area)
                } else {
                    // The source's texture with the target's colour and brightness: the difference
                    // between the photo and the copied source, measured only outside the circle (so
                    // the spot itself never counts), is smoothed over the circle and added back.
                    // Gaussian weight outside a disc of radius R at its centre is exp(-R^2 / 2 sigma^2).
                    let sigma = r * 1.5
                    let pad = area.insetBy(dx: -sigma * 3, dy: -sigma * 3).intersection(e)
                    let difference = PhotoEditRenderer.add(image.cropped(to: pad), PhotoEditRenderer.multiply(shifted.cropped(to: pad), by: -1))
                    let outside = PhotoEditRenderer.invert(circle(at: target, radius: r, feather: 0.15).cropped(to: pad))
                    let zero = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: pad)
                    let ring = PhotoEditRenderer.blend(difference, over: zero, mask: outside)
                    let smooth = ring.clampedToExtent()
                        .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: sigma])
                        .cropped(to: area)
                    let weight = exp(-(r * r) / (2 * sigma * sigma))
                    patch = PhotoEditRenderer.add(shifted.cropped(to: area), PhotoEditRenderer.multiply(smooth, by: 1 / max(weight, 0.2)))
                }
            case .redEye:
                let local = image.cropped(to: area)
                let fixed = local.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 0, y: 0.45, z: 0.45, w: 0),
                    "inputGVector": CIVector(x: 0, y: 0.9, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: 0.9, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
                ])
                let redness = PhotoEditLUT.apply(redCube, dimension: 17, to: local).cropped(to: area)
                patch = PhotoEditRenderer.blend(fixed, over: local, mask: redness)
            }
            let strength = PhotoEditRenderer.scaled(mask, by: op.opacity)
            let local = PhotoEditRenderer.blend(patch.cropped(to: area), over: image.cropped(to: area), mask: strength)
            image = local.composited(over: image).cropped(to: e)
        }
        return image
    }

    /// White inside the circle, fading over `feather` of the radius.
    static func circle(at centre: CGPoint, radius: Double, feather: Double) -> CIImage {
        let inner = radius * max(0.01, 1 - min(max(feather, 0), 1))
        return CIFilter(name: "CIRadialGradient", parameters: [
            kCIInputCenterKey: CIVector(cgPoint: centre),
            "inputRadius0": inner,
            "inputRadius1": radius,
            "inputColor0": CIColor(red: 1, green: 1, blue: 1),
            "inputColor1": CIColor(red: 0, green: 0, blue: 0)
        ])?.outputImage ?? CIImage(color: CIColor(red: 0, green: 0, blue: 0))
    }

    /// How red a colour is compared with green and blue (red-eye mask).
    static func redness(_ c: SIMD3<Float>) -> Float {
        let excess = c.x - max(c.y, c.z)
        return PhotoEditColorMath.smoothstep((excess - 0.08) / 0.2)
    }

    static let redCube: Data = PhotoEditLUT.cubeData(dimension: 17) { SIMD3(repeating: PhotoEditRetouchRenderer.redness($0)) }
}

/// Choosing where spot removal copies from: around the spot, the patch whose surroundings match
/// the spot's surroundings best and that is itself smooth.
enum PhotoEditSpotSource {
    /// `pixels` RGBA8 (rows top to bottom) of the shown photo; `centre` and the result normalised
    /// on it; `radius` in pixels.
    static func choose(pixels: Data, width: Int, height: Int, centre: PhotoEditPoint, radius: Double) -> PhotoEditPoint {
        let bytes = [UInt8](pixels)
        func luma(_ x: Int, _ y: Int) -> Double {
            let cx = min(max(x, 0), width - 1), cy = min(max(y, 0), height - 1)
            let i = (cy * width + cx) * 4
            let r = Double(bytes[i]), g = Double(bytes[i + 1]), b = Double(bytes[i + 2])
            let weighted: Double = 0.2126 * r + 0.7152 * g + 0.0722 * b
            return weighted / 255
        }
        func stats(_ px: Double, _ py: Double, ring: Bool) -> (mean: Double, spread: Double) {
            var values: [Double] = []
            let steps = 10
            for i in 0..<steps {
                for j in 0..<steps {
                    let dx = (Double(i) / Double(steps - 1) * 2 - 1) * radius
                    let dy = (Double(j) / Double(steps - 1) * 2 - 1) * radius
                    let d = (dx * dx + dy * dy).squareRoot()
                    if ring ? (d < radius * 1.1 || d > radius * 1.6) : d > radius { continue }
                    values.append(luma(Int(saturating: px + dx), Int(saturating: py + dy)))
                }
            }
            if ring {
                // The ring just outside the spot.
                for k in 0..<24 {
                    let a = Double(k) / 24 * 2 * .pi
                    values.append(luma(Int(saturating: px + cos(a) * radius * 1.4), Int(saturating: py + sin(a) * radius * 1.4)))
                }
            }
            let mean = values.reduce(0, +) / Double(max(values.count, 1))
            let spread = (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(max(values.count, 1))).squareRoot()
            return (mean, spread)
        }
        let cx = centre.x * Double(width), cy = centre.y * Double(height)
        let surroundings = stats(cx, cy, ring: true)
        var best = (point: PhotoEditPoint(x: centre.x + 2.5 * radius / Double(width), y: centre.y), score: Double.infinity)
        for k in 0..<16 {
            let a = Double(k) / 16 * 2 * .pi
            let distance = radius * 2.4
            let px = cx + cos(a) * distance, py = cy + sin(a) * distance
            guard px - radius >= 0, py - radius >= 0, px + radius < Double(width), py + radius < Double(height) else { continue }
            let candidate = stats(px, py, ring: false)
            let score = abs(candidate.mean - surroundings.mean) * 2 + candidate.spread
            if score < best.score {
                best = (PhotoEditPoint(x: px / Double(width), y: py / Double(height)), score)
            }
        }
        return best.point
    }
}

enum PhotoEditLayerRenderer {
    static func apply(_ layers: [PhotoEditLayer], over input: CIImage, scale: Double, options: PhotoEditRenderOptions) -> CIImage {
        var image = input
        let e = image.extent
        for layer in layers where layer.isVisible && layer.opacity > 0.001 {
            guard let placed = placed(layer, in: e, options: options) else { continue }
            let faded = layer.opacity < 0.999 ? placed.applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(layer.opacity))
            ]) : placed
            image = faded.applyingFilter(layer.blendMode.filterName, parameters: [kCIInputBackgroundImageKey: image]).cropped(to: e)
        }
        return image
    }

    /// The layer's pixels positioned on the photo (transparent elsewhere).
    static func placed(_ layer: PhotoEditLayer, in e: CGRect, options: PhotoEditRenderOptions) -> CIImage? {
        let w = max(CGFloat(layer.width) * e.width, 1), h = max(CGFloat(layer.height) * e.height, 1)
        guard let content = image(for: layer, pixelSize: CGSize(width: w, height: h), photo: e.size, options: options) else { return nil }
        let c = PhotoEditRenderer.atOrigin(content)
        let centre = PhotoEditRenderer.ciPoint(layer.centre, in: e).cgPointValue
        let t = CGAffineTransform(translationX: -c.extent.width / 2, y: -c.extent.height / 2)
            .concatenating(CGAffineTransform(scaleX: w / max(c.extent.width, 1), y: h / max(c.extent.height, 1)))
            .concatenating(CGAffineTransform(rotationAngle: CGFloat(-layer.rotation * .pi / 180)))
            .concatenating(CGAffineTransform(translationX: centre.x, y: centre.y))
        return c.transformed(by: t)
    }

    /// The layer's own image at about `pixelSize` (text and shapes are drawn at that size).
    static func image(for layer: PhotoEditLayer, pixelSize: CGSize, photo: CGSize, options: PhotoEditRenderOptions) -> CIImage? {
        switch layer.content {
        case .image(let content):
            let key = content.removeBackground ? PhotoEditLayerImages.cutoutKey(content.fileName) : content.fileName
            return options.layerImages[key] ?? options.layerImages[content.fileName]
        case .text(let text):
            return PhotoEditLayerDrawing.text(text, size: pixelSize, photoShortSide: min(photo.width, photo.height))
        case .shape(let shape):
            return PhotoEditLayerDrawing.shape(shape, size: pixelSize, photoShortSide: min(photo.width, photo.height))
        }
    }
}

/// Keys for image layers in `PhotoEditRenderOptions.layerImages`.
enum PhotoEditLayerImages {
    static func cutoutKey(_ fileName: String) -> String { fileName + "#cutout" }
}

/// Text and shapes drawn with Core Graphics (thread-safe renderer), cached by content and size.
enum PhotoEditLayerDrawing {
    private final class Box {
        let image: CIImage
        init(_ image: CIImage) { self.image = image }
    }

    private static let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 32
        // A layer can be drawn at up to 4096 px (64 MB): 32 of them had no bound in bytes. Emptied on a memory
        // warning and in the background (drawn again from the layer when next needed).
        c.totalCostLimit = cacheCostLimit
        ImageCacheRegistry.shared.register(c, name: "Editor text and shapes")
        return c
    }()

    /// Bytes of drawn text and shape layers kept in memory.
    static let cacheCostLimit = 128 * 1024 * 1024

    /// Decoded bytes of a drawn layer (4 bytes per pixel).
    static func cost(_ image: CIImage) -> Int {
        let extent = image.extent
        guard extent.width.isFinite, extent.height.isFinite else { return 0 }
        return max(0, Int(extent.width) * Int(extent.height) * 4)
    }

    /// Drawing size, capped so a layer never asks for an enormous bitmap.
    static func capped(_ size: CGSize, max side: CGFloat = 4096) -> (size: CGSize, scale: CGFloat) {
        let s = min(1, side / max(size.width, size.height, 1))
        return (CGSize(width: max(1, (size.width * s).rounded()), height: max(1, (size.height * s).rounded())), s)
    }

    static func uiColor(_ c: PhotoEditColor) -> UIColor {
        UIColor(red: CGFloat(c.red), green: CGFloat(c.green), blue: CGFloat(c.blue), alpha: CGFloat(c.alpha))
    }

    static func font(_ text: PhotoEditTextContent, pointSize: CGFloat) -> UIFont {
        var font = text.fontName == "system" ? UIFont.systemFont(ofSize: pointSize, weight: text.bold ? .bold : .regular)
            : (UIFont(name: text.fontName, size: pointSize) ?? UIFont.systemFont(ofSize: pointSize))
        var traits = font.fontDescriptor.symbolicTraits
        if text.bold { traits.insert(.traitBold) }
        if text.italic { traits.insert(.traitItalic) }
        if let descriptor = font.fontDescriptor.withSymbolicTraits(traits) {
            font = UIFont(descriptor: descriptor, size: pointSize)
        }
        return font
    }

    private static func render(_ size: CGSize, _ draw: (CGContext, CGSize) -> Void) -> CIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            draw(ctx.cgContext, size)
        }
        return image.cgImage.map { CIImage(cgImage: $0) }
    }

    static func text(_ text: PhotoEditTextContent, size wanted: CGSize, photoShortSide: CGFloat) -> CIImage? {
        let (size, s) = capped(wanted)
        let key = "text|\(text.hashValue)|\(Int(size.width))x\(Int(size.height))|\(Int(photoShortSide))" as NSString
        if let box = cache.object(forKey: key) { return box.image }
        let pointSize = max(CGFloat(text.size) * photoShortSide * s, 4)
        let paragraph = NSMutableParagraphStyle()
        switch text.alignment {
        case .leading: paragraph.alignment = .left
        case .centre: paragraph.alignment = .center
        case .trailing: paragraph.alignment = .right
        }
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font(text, pointSize: pointSize),
            .foregroundColor: uiColor(text.color),
            .paragraphStyle: paragraph
        ]
        if text.shadow {
            let shadow = NSShadow()
            shadow.shadowColor = UIColor.black.withAlphaComponent(0.55)
            shadow.shadowBlurRadius = pointSize * 0.12
            shadow.shadowOffset = CGSize(width: 0, height: pointSize * 0.04)
            attributes[.shadow] = shadow
        }
        let string = NSAttributedString(string: text.text, attributes: attributes)
        let made = render(size) { _, size in
            let bounds = string.boundingRect(with: size, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            let y = max(0, (size.height - bounds.height) / 2)
            string.draw(with: CGRect(x: 0, y: y, width: size.width, height: size.height - y), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
        if let made { cache.setObject(Box(made), forKey: key, cost: cost(made)) }
        return made
    }

    static func shape(_ shape: PhotoEditShapeContent, size wanted: CGSize, photoShortSide: CGFloat) -> CIImage? {
        let (size, s) = capped(wanted)
        let key = "shape|\(shape.hashValue)|\(Int(size.width))x\(Int(size.height))|\(Int(photoShortSide))" as NSString
        if let box = cache.object(forKey: key) { return box.image }
        let line = max(CGFloat(shape.lineWidth) * photoShortSide * s, 1)
        let made = render(size) { cg, size in
            let inset = CGRect(origin: .zero, size: size).insetBy(dx: line / 2, dy: line / 2)
            cg.setLineWidth(line)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            cg.setStrokeColor(uiColor(shape.stroke).cgColor)
            if let fill = shape.fill { cg.setFillColor(uiColor(fill).cgColor) }
            switch shape.kind {
            case .rectangle:
                if shape.fill != nil { cg.fill(inset) }
                cg.stroke(inset)
            case .ellipse:
                if shape.fill != nil { cg.fillEllipse(in: inset) }
                cg.strokeEllipse(in: inset)
            case .line, .arrow:
                let a = CGPoint(x: inset.minX, y: inset.midY), b = CGPoint(x: inset.maxX, y: inset.midY)
                cg.move(to: a)
                cg.addLine(to: b)
                cg.strokePath()
                if shape.kind == .arrow {
                    let head = min(line * 4, size.width / 3)
                    cg.move(to: CGPoint(x: b.x - head, y: b.y - head * 0.6))
                    cg.addLine(to: b)
                    cg.addLine(to: CGPoint(x: b.x - head, y: b.y + head * 0.6))
                    cg.strokePath()
                }
            }
        }
        if let made { cache.setObject(Box(made), forKey: key, cost: cost(made)) }
        return made
    }
}
