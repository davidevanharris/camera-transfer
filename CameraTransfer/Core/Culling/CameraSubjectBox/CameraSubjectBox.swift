import Foundation

// What an OM SYSTEM / Olympus camera itself detected in a frame (see CameraSubjectBoxReader.swift and
// docs/CAMERA-SUBJECT-BOX.md). Boxes are normalised 0...1 in the displayed (orientation-corrected) picture,
// origin top left, like every other `NormRect` in Cull.

struct CameraSubjectBox: Codable, Hashable, Sendable {
    /// What the status says the boxes are. Only the statuses seen on real files have a meaning; any other is
    /// `.unknown` and is never used as a prior.
    enum Kind: String, Codable, Sendable {
        /// 515: subject area = a person's face, detail = one eye (OM-1 samples).
        case humanFace
        /// 771: detail only = a person's eye (OM-1 samples).
        case humanEye
        /// 257: subject area = an animal's head or whole body, detail = near its eye (real bird bursts, subject
        /// tracking set to birds). The detail box lags a moving bird: on or touching the eye in 62 of 92 frames,
        /// within about one box width in 80 of 92.
        case animalEye
        /// 260: subject area only (head or body), no eye found (the same bird bursts).
        case animalNoEye
        /// 0 and 772: nothing detected.
        case none
        /// Any other status: kept raw, not trusted.
        case unknown

        init(status: Int) {
            switch status {
            case 515: self = .humanFace
            case 771: self = .humanEye
            case 257: self = .animalEye
            case 260: self = .animalNoEye
            case 0, 772: self = .none
            default: self = .unknown
            }
        }

        var isAnimal: Bool { self == .animalEye || self == .animalNoEye }
        var isHuman: Bool { self == .humanFace || self == .humanEye }
    }

    var status: Int
    var kind: Kind
    /// Subject area (face, head or body), when the camera gave one inside its frame.
    var subject: NormRect?
    /// Detail area (an eye), when the camera gave one inside its frame.
    var detail: NormRect?
    /// The frame the camera's values are in (640 × 480 on every file seen).
    var frameWidth: Int
    var frameHeight: Int
    var orientation: Int
    /// CameraSettings 0x0309 (AI subject tracking mode), raw, when present. 0x0401 on the bird bursts
    /// (birds, subject found).
    var trackingMode: Int?

    /// Interprets raw values. Nil when the frame is not 4:3, or the picture is not 4:3 landscape as stored:
    /// how the boxes map onto a cropped (16:9, 3:2, 1:1 ...) picture is not known.
    init?(raw: CameraSubjectRaw) {
        let v = raw.values
        guard v.count >= 11 else { return nil }
        let fw = v[0], fh = v[1]
        guard fw > 0, fh > 0, Self.isFourByThree(fw, fh) else { return nil }
        if let w = raw.storedWidth, let h = raw.storedHeight {
            guard Self.isFourByThree(w, h) else { return nil }
        } else {
            return nil
        }
        status = v[10]
        kind = Kind(status: v[10])
        frameWidth = fw
        frameHeight = fh
        orientation = (1...8).contains(raw.orientation) ? raw.orientation : 1
        trackingMode = raw.trackingMode
        subject = Self.rect(v[2], v[3], v[4], v[5], fw: fw, fh: fh, orientation: orientation)
        detail = Self.rect(v[6], v[7], v[8], v[9], fw: fw, fh: fh, orientation: orientation)
    }

    init(status: Int, subject: NormRect?, detail: NormRect?, frameWidth: Int = 640, frameHeight: Int = 480,
         orientation: Int = 1, trackingMode: Int? = nil) {
        self.status = status
        self.kind = Kind(status: status)
        self.subject = subject
        self.detail = detail
        self.frameWidth = frameWidth
        self.frameHeight = frameHeight
        self.orientation = orientation
        self.trackingMode = trackingMode
    }

    /// Landscape 4:3 within 1% (5184 × 3888, 640 × 480, a RAW's 5240 × 3912 sensor size).
    static func isFourByThree(_ w: Int, _ h: Int) -> Bool {
        guard w > 0, h > 0 else { return false }
        return abs(Double(w) / Double(h) - 4.0 / 3.0) <= 4.0 / 3.0 * 0.01
    }

    /// A camera box as a normalised rect in the displayed picture; nil when empty or not inside the frame.
    static func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, fw: Int, fh: Int, orientation: Int) -> NormRect? {
        guard w > 0, h > 0, x >= 0, y >= 0, x + w <= fw, y + h <= fh else { return nil }
        let stored = NormRect(x: Double(x) / Double(fw), y: Double(y) / Double(fh),
                              width: Double(w) / Double(fw), height: Double(h) / Double(fh))
        return displayed(stored, orientation: orientation)
    }

    /// Maps a rect in the stored picture to the picture as shown after EXIF orientation `orientation`.
    static func displayed(_ r: NormRect, orientation: Int) -> NormRect {
        func map(_ u: Double, _ v: Double) -> (Double, Double) {
            switch orientation {
            case 2: return (1 - u, v)        // mirrored
            case 3: return (1 - u, 1 - v)    // 180°
            case 4: return (u, 1 - v)        // mirrored vertically
            case 5: return (v, u)            // transposed
            case 6: return (1 - v, u)        // stored rotated: shown turned 90° clockwise
            case 7: return (1 - v, 1 - u)    // transverse
            case 8: return (v, 1 - u)        // shown turned 90° counter-clockwise
            default: return (u, v)
            }
        }
        let a = map(r.x, r.y), b = map(r.x + r.width, r.y + r.height)
        return NormRect(x: min(a.0, b.0), y: min(a.1, b.1), width: abs(a.0 - b.0), height: abs(a.1 - b.1))
    }
}

// MARK: - Prior for Cull

/// The camera's boxes reduced to what Cull may use, after plausibility checks.
struct CameraSubjectPrior: Equatable, Sendable {
    /// Where to look for the eye: the camera's detail box grown by one box size on every side (it lags a moving
    /// subject by about one box), clipped to the picture.
    var eyeRegion: NormRect?
    /// The camera's subject area (face, head or body).
    var subjectRegion: NormRect?
    var kind: CameraSubjectBox.Kind
}

extension CameraSubjectBox {
    /// Subject areas smaller than this share of the picture (or larger) are not used.
    static let minSubjectArea = 0.0005
    static let maxSubjectArea = 0.9
    /// Detail boxes wider or taller than this share of the picture are not an eye.
    static let maxDetailSide = 0.2

    /// What Cull may use, or nil. Conservative: unknown statuses give nothing, and every box must be inside the
    /// picture with a sensible size. The eye region is where to look, not proof of an eye: in the bird bursts
    /// 12 of 92 eye boxes were more than a box away from the eye, so the analyzer still measures there.
    var prior: CameraSubjectPrior? {
        let inside = { (r: NormRect) in r.x >= 0 && r.y >= 0 && r.x + r.width <= 1.000_001 && r.y + r.height <= 1.000_001 }
        var subjectRegion: NormRect?
        if let s = subject, kind == .humanFace || kind.isAnimal, inside(s),
           s.area >= Self.minSubjectArea, s.area <= Self.maxSubjectArea {
            subjectRegion = s
        }
        var eyeRegion: NormRect?
        if let d = detail, kind == .animalEye || kind.isHuman, inside(d),
           d.width <= Self.maxDetailSide, d.height <= Self.maxDetailSide {
            // No check against the subject area: in the bird bursts an eye box outside its area was as often
            // right as wrong (requiring it inside, or centred inside, dropped more good frames than bad ones).
            eyeRegion = Self.grown(d)
        }
        guard eyeRegion != nil || subjectRegion != nil else { return nil }
        return CameraSubjectPrior(eyeRegion: eyeRegion, subjectRegion: subjectRegion, kind: kind)
    }

    /// `r` grown by its own width and height on each side (three times the size), clipped to the picture.
    static func grown(_ r: NormRect) -> NormRect {
        let x0 = max(0, r.x - r.width), y0 = max(0, r.y - r.height)
        let x1 = min(1, r.x + 2 * r.width), y1 = min(1, r.y + 2 * r.height)
        return NormRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }
}
