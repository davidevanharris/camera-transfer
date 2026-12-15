import Foundation
import CoreGraphics
import simd

// Geometry of an edit as plain matrices, shared by the renderer and by the canvas (to map a touch
// on the edited photo back to the original's pixels for masks and retouching).
//
// Coordinates here are Core Image's: pixels, origin bottom left, y up. Normalised recipe
// coordinates (origin top left) are converted at the edges with `ciPoint` / `normalised`.

enum PhotoEditGeometryMath {
    typealias Matrix = simd_double3x3

    static func matrix(_ t: CGAffineTransform) -> Matrix {
        // Column-vector convention: p' = M * p.
        Matrix(rows: [SIMD3(Double(t.a), Double(t.c), Double(t.tx)),
                      SIMD3(Double(t.b), Double(t.d), Double(t.ty)),
                      SIMD3(0, 0, 1)])
    }

    static func apply(_ m: Matrix, _ p: CGPoint) -> CGPoint {
        let v = m * SIMD3(Double(p.x), Double(p.y), 1)
        let w = abs(v.z) < 1e-12 ? 1e-12 : v.z
        return CGPoint(x: v.x / w, y: v.y / w)
    }

    /// Normalised (top-left origin) -> Core Image pixels in an extent of `size` at the origin.
    static func ciPoint(_ p: PhotoEditPoint, size: CGSize) -> CGPoint {
        CGPoint(x: p.x * Double(size.width), y: (1 - p.y) * Double(size.height))
    }

    static func normalised(_ p: CGPoint, size: CGSize) -> PhotoEditPoint {
        PhotoEditPoint(x: Double(p.x / max(size.width, 1)), y: 1 - Double(p.y / max(size.height, 1)))
    }

    // MARK: Quarter turns and flips

    /// Size after `quarterTurns` clockwise turns.
    static func turnedSize(_ size: CGSize, quarterTurns: Int) -> CGSize {
        ((quarterTurns % 4) + 4) % 2 == 1 ? CGSize(width: size.height, height: size.width) : size
    }

    /// Turns clockwise, then flips; maps the extent [0, W] x [0, H] onto [0, W'] x [0, H'].
    static func orientTransform(size: CGSize, geometry: PhotoEditGeometry) -> CGAffineTransform {
        var t = CGAffineTransform.identity
        var current = size
        let turns = ((geometry.quarterTurns % 4) + 4) % 4
        for _ in 0..<turns {
            // One clockwise quarter turn: (x, y) -> (y, W - x).
            let turn = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: current.width)
            t = t.concatenating(turn)
            current = CGSize(width: current.height, height: current.width)
        }
        if geometry.flipHorizontal {
            t = t.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: current.width, ty: 0))
        }
        if geometry.flipVertical {
            t = t.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: current.height))
        }
        return t
    }

    // MARK: Perspective

    /// Where the frame's corners go (top left, top right, bottom right, bottom left), widening one
    /// side so converging lines become parallel and the frame stays covered.
    static func perspectiveQuad(frame: CGSize, geometry: PhotoEditGeometry) -> [CGPoint] {
        let w = Double(frame.width), h = Double(frame.height)
        var tl = CGPoint(x: 0, y: h), tr = CGPoint(x: w, y: h), br = CGPoint(x: w, y: 0), bl = CGPoint(x: 0, y: 0)
        let v = min(max(geometry.perspectiveVertical / 100, -1), 1)
        let hz = min(max(geometry.perspectiveHorizontal / 100, -1), 1)
        let d = abs(v) * 0.3 * w
        if v > 0 {
            tl.x -= d; tr.x += d
        } else if v < 0 {
            bl.x -= d; br.x += d
        }
        let e = abs(hz) * 0.3 * h
        if hz > 0 {
            tr.y += e; br.y -= e
        } else if hz < 0 {
            tl.y += e; bl.y -= e
        }
        return [tl, tr, br, bl]
    }

    /// The projective transform taking four points to four points (nil if degenerate).
    static func homography(from src: [CGPoint], to dst: [CGPoint]) -> Matrix? {
        guard src.count == 4, dst.count == 4 else { return nil }
        // Solve A h = b for the 8 unknowns (h33 = 1).
        var a = [[Double]](repeating: [Double](repeating: 0, count: 9), count: 8)
        for i in 0..<4 {
            let x = Double(src[i].x), y = Double(src[i].y)
            let u = Double(dst[i].x), v = Double(dst[i].y)
            a[2 * i] = [x, y, 1, 0, 0, 0, -u * x, -u * y, u]
            a[2 * i + 1] = [0, 0, 0, x, y, 1, -v * x, -v * y, v]
        }
        // Gaussian elimination with partial pivoting.
        for col in 0..<8 {
            var pivot = col
            for row in (col + 1)..<8 where abs(a[row][col]) > abs(a[pivot][col]) { pivot = row }
            if abs(a[pivot][col]) < 1e-12 { return nil }
            a.swapAt(col, pivot)
            for row in 0..<8 where row != col {
                let factor = a[row][col] / a[col][col]
                if factor == 0 { continue }
                for k in col..<9 { a[row][k] -= factor * a[col][k] }
            }
        }
        var h = [Double](repeating: 0, count: 8)
        for i in 0..<8 { h[i] = a[i][8] / a[i][i] }
        return Matrix(rows: [SIMD3(h[0], h[1], h[2]), SIMD3(h[3], h[4], h[5]), SIMD3(h[6], h[7], 1)])
    }

    static func frameCorners(_ size: CGSize) -> [CGPoint] {
        [CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height), CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: 0)]
    }

    // MARK: Straighten

    /// Scale that keeps a frame of `size` filled after rotating by `degrees`.
    static func straightenScale(size: CGSize, degrees: Double) -> Double {
        let t = abs(degrees) * .pi / 180
        let w = Double(size.width), h = Double(size.height)
        guard w > 0, h > 0 else { return 1 }
        return max((w * cos(t) + h * sin(t)) / w, (w * sin(t) + h * cos(t)) / h)
    }

    /// Rotation about the frame's centre (positive degrees turn the picture clockwise), scaled to cover.
    static func straightenTransform(frame: CGSize, degrees: Double) -> CGAffineTransform {
        guard abs(degrees) > 1e-9 else { return .identity }
        let s = straightenScale(size: frame, degrees: degrees)
        let cx = frame.width / 2, cy = frame.height / 2
        let angle = -degrees * .pi / 180
        return CGAffineTransform(translationX: -cx, y: -cy)
            .concatenating(CGAffineTransform(scaleX: s, y: s))
            .concatenating(CGAffineTransform(rotationAngle: angle))
            .concatenating(CGAffineTransform(translationX: cx, y: cy))
    }

    // MARK: Crop

    /// The crop in Core Image pixels of the frame.
    static func cropRect(frame: CGSize, crop: PhotoEditRect) -> CGRect {
        let c = crop.clampedToUnit(minimum: 0.001)
        return CGRect(x: c.x * Double(frame.width), y: (1 - c.y - c.height) * Double(frame.height),
                      width: c.width * Double(frame.width), height: c.height * Double(frame.height))
    }

    /// Size of the output for a source of `size`.
    static func outputSize(source size: CGSize, geometry: PhotoEditGeometry) -> CGSize {
        let frame = turnedSize(size, quarterTurns: geometry.quarterTurns)
        let crop = cropRect(frame: frame, crop: geometry.crop)
        return crop.size
    }

    /// Source pixels -> output pixels (both Core Image coordinates at the origin), the whole chain.
    /// With `includeCrop` false, output means the uncropped frame (the crop tool's view).
    static func forward(source size: CGSize, geometry: PhotoEditGeometry, includeCrop: Bool = true) -> Matrix {
        let frame = turnedSize(size, quarterTurns: geometry.quarterTurns)
        var m = matrix(orientTransform(size: size, geometry: geometry))
        if geometry.perspectiveVertical != 0 || geometry.perspectiveHorizontal != 0,
           let hp = homography(from: frameCorners(frame), to: perspectiveQuad(frame: frame, geometry: geometry)) {
            m = hp * m
        }
        m = matrix(straightenTransform(frame: frame, degrees: geometry.straighten)) * m
        if includeCrop {
            let crop = cropRect(frame: frame, crop: geometry.crop)
            m = matrix(CGAffineTransform(translationX: -crop.minX, y: -crop.minY)) * m
        }
        return m
    }

    /// A normalised point on the output (or the uncropped frame) -> normalised point on the original.
    static func sourcePoint(forOutput p: PhotoEditPoint, source size: CGSize, geometry: PhotoEditGeometry, includeCrop: Bool = true) -> PhotoEditPoint {
        let frame = turnedSize(size, quarterTurns: geometry.quarterTurns)
        let outSize = includeCrop ? cropRect(frame: frame, crop: geometry.crop).size : frame
        let m = forward(source: size, geometry: geometry, includeCrop: includeCrop)
        let back = apply(m.inverse, ciPoint(p, size: outSize))
        return normalised(back, size: size)
    }

    /// A normalised point on the original -> normalised point on the output.
    static func outputPoint(forSource p: PhotoEditPoint, source size: CGSize, geometry: PhotoEditGeometry, includeCrop: Bool = true) -> PhotoEditPoint {
        let frame = turnedSize(size, quarterTurns: geometry.quarterTurns)
        let outSize = includeCrop ? cropRect(frame: frame, crop: geometry.crop).size : frame
        let m = forward(source: size, geometry: geometry, includeCrop: includeCrop)
        return normalised(apply(m, ciPoint(p, size: size)), size: outSize)
    }

    /// The largest crop of `ratio` (width / height, in pixels) centred in the frame.
    static func centredCrop(ratio: Double, frame: CGSize) -> PhotoEditRect {
        let fw = Double(frame.width), fh = Double(frame.height)
        guard ratio > 0, fw > 0, fh > 0 else { return .full }
        var w = fw, h = fw / ratio
        if h > fh { h = fh; w = fh * ratio }
        let nw = w / fw, nh = h / fh
        return PhotoEditRect(x: (1 - nw) / 2, y: (1 - nh) / 2, width: nw, height: nh)
    }

    /// `crop` changed to `ratio` around its centre, as large as fits.
    static func fit(_ crop: PhotoEditRect, ratio: Double, frame: CGSize) -> PhotoEditRect {
        let fw = Double(frame.width), fh = Double(frame.height)
        guard ratio > 0, fw > 0, fh > 0 else { return crop }
        let centre = crop.centre
        // Pixels of the current crop.
        let area = crop.width * fw * crop.height * fh
        var w = (area * ratio).squareRoot(), h = w / ratio
        // Fit inside the frame around the centre.
        let maxW = 2 * min(centre.x, 1 - centre.x) * fw
        let maxH = 2 * min(centre.y, 1 - centre.y) * fh
        let shrink = min(1, maxW / max(w, 1e-9), maxH / max(h, 1e-9))
        w *= shrink
        h *= shrink
        return PhotoEditRect(x: centre.x - w / fw / 2, y: centre.y - h / fh / 2, width: w / fw, height: h / fh).clampedToUnit(minimum: 0.001)
    }
}
