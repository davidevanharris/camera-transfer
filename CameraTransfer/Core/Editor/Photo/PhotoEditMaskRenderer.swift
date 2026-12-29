import Foundation
import CoreImage
import CoreGraphics
import simd

// Turns a mask description into a grey image the size of the (proxy of the) original: white =
// full effect. Gradients are Core Image generators, brushes are rasterised with Core Graphics,
// luminance and colour ranges are lookup tables over the photo, AI masks come from Vision.

enum PhotoEditMaskRenderer {
    /// The combined mask, or nil when it has no usable component (an AI mask still being found).
    static func render(_ mask: PhotoEditMask, size: CGSize, reference: CIImage, options: PhotoEditRenderOptions) -> CIImage? {
        let extent = CGRect(origin: .zero, size: size)
        var accumulated: CIImage?
        for component in mask.components {
            guard var m = componentImage(component.shape, extent: extent, reference: reference, options: options) else { continue }
            if component.inverted { m = PhotoEditRenderer.invert(m) }
            m = PhotoEditRenderer.scaled(m, by: component.opacity)
            switch component.operation {
            case .add:
                accumulated = accumulated.map { m.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: $0]) } ?? m
            case .subtract:
                if let acc = accumulated {
                    accumulated = PhotoEditRenderer.invert(m).applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: acc])
                }
            case .intersect:
                if let acc = accumulated {
                    accumulated = m.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: acc])
                }
            }
        }
        guard var result = accumulated else {
            // An inverted empty mask covers everything.
            return mask.inverted && mask.components.isEmpty ? CIImage(color: .white).cropped(to: extent) : nil
        }
        if mask.inverted { result = PhotoEditRenderer.invert(result) }
        return result.cropped(to: extent)
    }

    static let white = CIColor(red: 1, green: 1, blue: 1)
    static let black = CIColor(red: 0, green: 0, blue: 0)

    /// Places a circle of radius `unit` at the origin as the radial mask's ellipse (Core Image
    /// space, y up). Positive rotation turns it clockwise on screen.
    static func radialTransform(centre: PhotoEditPoint, radiusX: Double, radiusY: Double, rotation: Double, extent: CGRect, unit: CGFloat) -> CGAffineTransform {
        let c = PhotoEditRenderer.ciPoint(centre, in: extent)
        return CGAffineTransform(scaleX: max(CGFloat(radiusX) * extent.width, 1) / unit, y: max(CGFloat(radiusY) * extent.height, 1) / unit)
            .concatenating(CGAffineTransform(rotationAngle: CGFloat(-rotation * .pi / 180)))
            .concatenating(CGAffineTransform(translationX: c.x, y: c.y))
    }

    /// The radial mask's ellipse point at `angle` (radians), normalised on the original with y
    /// down, as the editor draws it. Matches `radialTransform`: y points down here, so the turn
    /// has the opposite sign.
    static func ellipsePoint(centre: PhotoEditPoint, radiusX: Double, radiusY: Double, rotation: Double, angle: Double,
                             size: CGSize, scale: Double = 1) -> PhotoEditPoint {
        let w = Double(size.width), h = Double(size.height)
        let r = rotation * .pi / 180
        let ex = cos(angle) * radiusX * w * scale
        let ey = sin(angle) * radiusY * h * scale
        let x = centre.x * w + ex * cos(r) - ey * sin(r)
        let y = centre.y * h + ex * sin(r) + ey * cos(r)
        return PhotoEditPoint(x: x / max(w, 1), y: y / max(h, 1))
    }

    static func componentImage(_ shape: PhotoEditMaskShape, extent: CGRect, reference: CIImage, options: PhotoEditRenderOptions) -> CIImage? {
        switch shape {
        case .linear(let start, let end):
            return CIFilter(name: "CISmoothLinearGradient", parameters: [
                "inputPoint0": PhotoEditRenderer.ciPoint(start, in: extent),
                "inputPoint1": PhotoEditRenderer.ciPoint(end, in: extent),
                "inputColor0": white,
                "inputColor1": black
            ])?.outputImage?.cropped(to: extent)
        case .radial(let centre, let radiusX, let radiusY, let rotation, let feather):
            // A unit circle, stretched into the ellipse and turned.
            let unit: CGFloat = 1000
            let inner = unit * CGFloat(max(0.001, 1 - min(max(feather, 0), 1)))
            guard let circle = CIFilter(name: "CIRadialGradient", parameters: [
                kCIInputCenterKey: CIVector(x: 0, y: 0),
                "inputRadius0": inner,
                "inputRadius1": unit,
                "inputColor0": white,
                "inputColor1": black
            ])?.outputImage else { return nil }
            let t = radialTransform(centre: centre, radiusX: radiusX, radiusY: radiusY, rotation: rotation, extent: extent, unit: unit)
            return circle.transformed(by: t).cropped(to: extent)
        case .brush(let strokes):
            guard let cg = PhotoEditBrushRaster.image(strokes: strokes, size: extent.size) else { return nil }
            let image = CIImage(cgImage: cg)
            return image.transformed(by: CGAffineTransform(scaleX: extent.width / image.extent.width, y: extent.height / image.extent.height))
                .cropped(to: extent)
        case .luminance(let low, let high, let feather):
            let cube = PhotoEditLUT.cached(key: "lum:\(low),\(high),\(feather)", dimension: 33) {
                PhotoEditLUT.cubeData(dimension: 33) { c in
                    SIMD3(repeating: luminanceWeight(PhotoEditColorMath.luma(c), low: low, high: high, feather: feather))
                }
            }
            return PhotoEditLUT.apply(cube, dimension: 33, to: reference).cropped(to: extent)
        case .color(let hue, let width, let minSaturation, let feather):
            let cube = PhotoEditLUT.cached(key: "col:\(hue),\(width),\(minSaturation),\(feather)", dimension: 33) {
                PhotoEditLUT.cubeData(dimension: 33) { c in
                    SIMD3(repeating: colorWeight(c, hue: hue, width: width, minSaturation: minSaturation, feather: feather))
                }
            }
            return PhotoEditLUT.apply(cube, dimension: 33, to: reference).cropped(to: extent)
        case .ai(let kind):
            let found: CIImage?
            switch kind {
            case .background:
                found = options.aiMasks[.background] ?? options.aiMasks[.subject].map { PhotoEditRenderer.invert($0) }
            default:
                found = options.aiMasks[kind]
            }
            guard let mask = found else { return nil }
            let e = mask.extent
            guard e.width > 0, e.height > 0, e.width.isFinite else { return nil }
            return PhotoEditRenderer.atOrigin(mask)
                .transformed(by: CGAffineTransform(scaleX: extent.width / e.width, y: extent.height / e.height))
                .cropped(to: extent)
        }
    }

    /// 1 inside [low, high], falling to 0 over `feather` outside.
    static func luminanceWeight(_ y: Float, low: Double, high: Double, feather: Double) -> Float {
        let lo = Float(min(low, high)), hi = Float(max(low, high)), f = Float(max(feather, 0.001))
        if y < lo { return max(0, 1 - (lo - y) / f) }
        if y > hi { return max(0, 1 - (y - hi) / f) }
        return 1
    }

    /// 1 for colours within `width` degrees of `hue` and at least `minSaturation` saturated.
    static func colorWeight(_ c: SIMD3<Float>, hue: Double, width: Double, minSaturation: Double, feather: Double) -> Float {
        let hsl = PhotoEditColorMath.rgbToHSL(c)
        let chroma = max(c.x, max(c.y, c.z)) - min(c.x, min(c.y, c.z))
        var distance = abs(Double(hsl.h) - hue).truncatingRemainder(dividingBy: 360)
        if distance > 180 { distance = 360 - distance }
        let half = max(width / 2, 1)
        let soft = max(feather, 0.001) * 60
        let hueWeight = distance <= half ? 1 : max(0, 1 - (distance - half) / soft)
        let satSoft = max(feather, 0.001) * 0.3
        let satWeight = Double(chroma) >= minSaturation ? 1 : max(0, 1 - (minSaturation - Double(chroma)) / satSoft)
        return Float(hueWeight * satWeight)
    }
}

/// Rasterises brush strokes into a grey bitmap (linear grey, so values map one to one onto mask
/// strength). Results are cached by strokes and size.
enum PhotoEditBrushRaster {
    /// Longest side of the raster (masks are smooth; the preview and exports scale it).
    static let maxSide: CGFloat = 2048

    private final class Box {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private static let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 8
        // A 2048 px mask is 4 MB: about 32 MB of masks; emptied on a memory warning and in the background
        // (drawn again from the strokes when next needed).
        c.totalCostLimit = cacheCostLimit
        ImageCacheRegistry.shared.register(c, name: "Editor brush masks")
        return c
    }()

    /// Bytes of brush masks kept in memory.
    static let cacheCostLimit = 32 * 1024 * 1024

    static func image(strokes: [PhotoEditBrushStroke], size: CGSize) -> CGImage? {
        let scale = min(1, maxSide / max(size.width, size.height, 1))
        let width = max(Int((size.width * scale).rounded()), 1)
        let height = max(Int((size.height * scale).rounded()), 1)
        let key = "\(width)x\(height)|\(strokes.hashValue)|\(strokes.count)|\(strokes.last?.points.count ?? 0)" as NSString
        if let box = cache.object(forKey: key) { return box.image }
        guard let space = CGColorSpace(name: CGColorSpace.linearGray),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let longSide = CGFloat(max(width, height))
        for stroke in strokes {
            let value: CGFloat = stroke.erase ? 0 : 1
            let flow = CGFloat(min(max(stroke.flow, 0.02), 1))
            guard let gradient = CGGradient(colorsSpace: space,
                                            colors: [CGColor(gray: value, alpha: flow), CGColor(gray: value, alpha: flow), CGColor(gray: value, alpha: 0)] as CFArray,
                                            locations: [0, CGFloat(max(0.001, 1 - min(max(stroke.feather, 0), 1))), 1]) else { continue }
            let points = interpolated(stroke, longSide: longSide, width: CGFloat(width), height: CGFloat(height))
            for (p, r) in points {
                context.drawRadialGradient(gradient, startCenter: p, startRadius: 0, endCenter: p, endRadius: r, options: [])
            }
        }
        guard let image = context.makeImage() else { return nil }
        cache.setObject(Box(image), forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    /// Dab centres (Core Graphics pixels, y up) and radii along a stroke, a quarter radius apart.
    static func interpolated(_ stroke: PhotoEditBrushStroke, longSide: CGFloat, width: CGFloat, height: CGFloat) -> [(CGPoint, CGFloat)] {
        func radius(_ pressure: Double) -> CGFloat {
            let p = stroke.pressureSize ? 0.3 + 0.7 * min(max(pressure, 0), 1) : 1
            let r = CGFloat(stroke.radius * p) * longSide
            return r.isFinite ? max(r, 0.5) : 0.5
        }
        // A point far off the photo (a stroke dragged past a strong perspective's horizon) is pulled
        // back to just outside it, so a segment never needs billions of dabs. Off-photo dabs paint nothing.
        let margin = longSide
        func point(_ b: PhotoEditBrushPoint) -> CGPoint {
            CGPoint(x: min(max(CGFloat(b.x) * width, -margin), width + margin),
                    y: min(max(CGFloat(1 - b.y) * height, -margin), height + margin))
        }
        let usable = stroke.points.filter { $0.x.isFinite && $0.y.isFinite && $0.pressure.isFinite }
        guard let first = usable.first else { return [] }
        var dabs: [(CGPoint, CGFloat)] = [(point(first), radius(first.pressure))]
        for i in 1..<max(usable.count, 1) where i < usable.count {
            let a = usable[i - 1], b = usable[i]
            let pa = point(a), pb = point(b)
            let ra = radius(a.pressure), rb = radius(b.pressure)
            let distance = hypot(pb.x - pa.x, pb.y - pa.y)
            let spacing = max(min(ra, rb) * 0.25, 0.5)
            let steps = max(Int(distance / spacing), 1)
            for s in 1...steps {
                let t = CGFloat(s) / CGFloat(steps)
                dabs.append((CGPoint(x: pa.x + (pb.x - pa.x) * t, y: pa.y + (pb.y - pa.y) * t), ra + (rb - ra) * t))
            }
        }
        return dabs
    }
}
