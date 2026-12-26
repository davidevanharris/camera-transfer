import Foundation
import CoreGraphics

// Crop tool arithmetic (pure, for tests): dragging handles with or without a fixed ratio, and how
// the crop and perspective follow quarter turns and flips so the photo keeps what the user framed.

enum PhotoEditCropHandle: CaseIterable, Sendable {
    case move, top, bottom, left, right, topLeft, topRight, bottomLeft, bottomRight

    var movesLeft: Bool { self == .left || self == .topLeft || self == .bottomLeft }
    var movesRight: Bool { self == .right || self == .topRight || self == .bottomRight }
    var movesTop: Bool { self == .top || self == .topLeft || self == .topRight }
    var movesBottom: Bool { self == .bottom || self == .bottomLeft || self == .bottomRight }
    var isCorner: Bool { (movesLeft || movesRight) && (movesTop || movesBottom) }

    var accessibilityName: String {
        switch self {
        case .move: return "Crop area"
        case .top: return "Top edge"
        case .bottom: return "Bottom edge"
        case .left: return "Left edge"
        case .right: return "Right edge"
        case .topLeft: return "Top left corner"
        case .topRight: return "Top right corner"
        case .bottomLeft: return "Bottom left corner"
        case .bottomRight: return "Bottom right corner"
        }
    }
}

enum PhotoEditCropMath {
    static let minimumSize = 0.05

    /// `start` after dragging `handle` by (dx, dy) (normalised to the frame). `ratio` is a fixed
    /// width / height in pixels of a frame of `frame` size, or nil for freeform.
    static func drag(_ start: PhotoEditRect, handle: PhotoEditCropHandle, dx: Double, dy: Double, ratio: Double?, frame: CGSize) -> PhotoEditRect {
        if handle == .move {
            var r = start
            r.x = min(max(start.x + dx, 0), 1 - start.width)
            r.y = min(max(start.y + dy, 0), 1 - start.height)
            return r
        }
        var left = start.x, right = start.maxX, top = start.y, bottom = start.maxY
        if handle.movesLeft { left = min(start.x + dx, right - minimumSize) }
        if handle.movesRight { right = max(start.maxX + dx, left + minimumSize) }
        if handle.movesTop { top = min(start.y + dy, bottom - minimumSize) }
        if handle.movesBottom { bottom = max(start.maxY + dy, top + minimumSize) }
        left = max(left, 0); top = max(top, 0); right = min(right, 1); bottom = min(bottom, 1)
        var r = PhotoEditRect(x: left, y: top, width: right - left, height: bottom - top)
        guard let ratio, ratio > 0, frame.width > 0, frame.height > 0 else { return r }
        // Normalised height for a normalised width at this pixel ratio.
        let k = Double(frame.width / frame.height) / ratio
        if handle.isCorner {
            // The larger change wins; the opposite corner stays put.
            var w = r.width, h = r.height
            if w * k > h { h = w * k } else { w = h / k }
            let anchorX = handle.movesLeft ? start.maxX : start.x
            let anchorY = handle.movesTop ? start.maxY : start.y
            // Fit inside the frame from the anchor.
            let maxW = handle.movesLeft ? anchorX : 1 - anchorX
            let maxH = handle.movesTop ? anchorY : 1 - anchorY
            let s = min(1, maxW / max(w, 1e-9), maxH / max(h, 1e-9))
            w *= s; h *= s
            r = PhotoEditRect(x: handle.movesLeft ? anchorX - w : anchorX, y: handle.movesTop ? anchorY - h : anchorY, width: w, height: h)
        } else if handle.movesLeft || handle.movesRight {
            var w = r.width, h = w * k
            let cy = start.centre.y
            let maxH = 2 * min(cy, 1 - cy)
            if h > maxH { h = maxH; w = h / k }
            let anchorX = handle.movesLeft ? start.maxX : start.x
            r = PhotoEditRect(x: handle.movesLeft ? anchorX - w : anchorX, y: cy - h / 2, width: w, height: h)
        } else {
            var h = r.height, w = h / k
            let cx = start.centre.x
            let maxW = 2 * min(cx, 1 - cx)
            if w > maxW { w = maxW; h = w * k }
            let anchorY = handle.movesTop ? start.maxY : start.y
            r = PhotoEditRect(x: cx - w / 2, y: handle.movesTop ? anchorY - h : anchorY, width: w, height: h)
        }
        return r
    }

    /// The geometry after one quarter turn as seen on screen (clockwise or not). With exactly one
    /// flip active the stored turn goes the other way, so the photo still turns the way the button says.
    static func turned(_ g: PhotoEditGeometry, clockwise: Bool) -> PhotoEditGeometry {
        var out = g
        let mirrored = g.flipHorizontal != g.flipVertical
        let step = (clockwise != mirrored) ? 1 : -1
        out.quarterTurns = ((g.quarterTurns + step) % 4 + 4) % 4
        out.aspect = g.aspect.turned
        let c = g.crop
        if clockwise {
            out.crop = PhotoEditRect(x: 1 - c.y - c.height, y: c.x, width: c.height, height: c.width)
            out.perspectiveHorizontal = g.perspectiveVertical
            out.perspectiveVertical = -g.perspectiveHorizontal
        } else {
            out.crop = PhotoEditRect(x: c.y, y: 1 - c.x - c.width, width: c.height, height: c.width)
            out.perspectiveHorizontal = -g.perspectiveVertical
            out.perspectiveVertical = g.perspectiveHorizontal
        }
        return out
    }

    /// The geometry after a flip as seen on screen.
    static func flipped(_ g: PhotoEditGeometry, horizontal: Bool) -> PhotoEditGeometry {
        var out = g
        let c = g.crop
        if horizontal {
            out.flipHorizontal.toggle()
            out.crop.x = 1 - c.x - c.width
            out.perspectiveHorizontal = -g.perspectiveHorizontal
        } else {
            out.flipVertical.toggle()
            out.crop.y = 1 - c.y - c.height
            out.perspectiveVertical = -g.perspectiveVertical
        }
        out.straighten = -g.straighten
        return out
    }
}

/// Crop zoom (as in Photos): after a crop drag ends, the photo is scaled and moved so the crop frame
/// is shown as large as fits the canvas, with a margin of dimmed photo around it. Pure, for tests.
/// The crop is normalised to the displayed photo (already turned and flipped), as the crop overlay
/// draws it, so quarter turns and flips need no extra handling here.
enum PhotoEditCropZoom {
    /// Space kept around the zoomed crop frame, so its handles and some of the dimmed outside show.
    static let margin: CGFloat = 28
    /// Never enlarge the photo more than this over the fitted view (a 5% crop would otherwise be 20x).
    static let maximumScale: CGFloat = 8

    /// The photo's displayed frame that shows `crop` centred and as large as fits `canvas` less
    /// `margin` on each side. `photo`: the photo's size in any unit (only the aspect ratio counts).
    static func frame(photo: CGSize, crop: PhotoEditRect, canvas: CGSize, margin: CGFloat = margin) -> CGRect {
        guard photo.width > 0, photo.height > 0, canvas.width > 0, canvas.height > 0 else {
            return CGRect(origin: .zero, size: canvas)
        }
        // The photo fitted to the whole canvas (scale 1 of the zoom).
        let fitScale = min(canvas.width / photo.width, canvas.height / photo.height)
        let fitted = CGSize(width: photo.width * fitScale, height: photo.height * fitScale)
        let cw = max(CGFloat(crop.width), 1e-3) * fitted.width
        let ch = max(CGFloat(crop.height), 1e-3) * fitted.height
        let available = CGSize(width: max(canvas.width - 2 * margin, 1), height: max(canvas.height - 2 * margin, 1))
        let scale = min(min(available.width / cw, available.height / ch), maximumScale)
        let size = CGSize(width: fitted.width * scale, height: fitted.height * scale)
        let midX = (CGFloat(crop.x) + CGFloat(crop.width) / 2) * size.width
        let midY = (CGFloat(crop.y) + CGFloat(crop.height) / 2) * size.height
        return CGRect(x: canvas.width / 2 - midX, y: canvas.height / 2 - midY, width: size.width, height: size.height)
    }

    /// Where `crop` appears in the canvas for a displayed photo `frame`.
    static func cropRect(_ crop: PhotoEditRect, in frame: CGRect) -> CGRect {
        CGRect(x: frame.minX + CGFloat(crop.x) * frame.width, y: frame.minY + CGFloat(crop.y) * frame.height,
               width: CGFloat(crop.width) * frame.width, height: CGFloat(crop.height) * frame.height)
    }

    /// Seconds after a drag ends before the zoom (Photos waits a moment too).
    static let delay: Double = 0.5
}
