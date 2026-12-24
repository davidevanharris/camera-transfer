import Foundation

// What an OM SYSTEM / Olympus file's own record says about how it was taken: MakerNote › CameraSettings
// (tag 0x2020, the same directory as SubjectDetectInfo). Two tags are read, with the layouts ExifTool's
// Olympus tag table gives (Olympus.pm 2.94, CameraSettings table):
//   0x0600 DriveMode     int16u[n]: 1. mode, 2. shot number, 3. mode bits, 5. shutter mode, 6. shooting mode.
//                        Mode 5 is bracketing; then bit 6 of the mode bits is "Focus" (bit 0 "AE").
//                        Shooting mode 0x30 is "HighRes Shot".
//   0x0804 StackedImage  int32u[2]: '9 n' focus-stacked (n images), '8 8' tripod high resolution,
//                        '11 12' / '11 16' hand-held high resolution, '3 n' ND n (Live ND), '13 n' GND n,
//                        '1 n' Live Composite, '4 n' Live Time/Bulb, '0 0' no.
// Anything else (other values, other types, other counts) is ignored. Every read goes through the bounds-checked
// `CameraSubjectTIFF`; a malformed file gives nil, never a crash. See docs/OM-CAPTURE-RECORD.md.

/// The raw values, as stored with the capture metadata (Codable, small).
struct OMCaptureRecord: Codable, Hashable, Sendable {
    /// DriveMode (0x0600) values, 2 to 8 of them, when present.
    var driveMode: [Int]?
    /// StackedImage (0x0804), exactly 2 values, when present.
    var stackedImage: [Int]?
    /// No tag said "High Res", but the pixel count of an OM SYSTEM / Olympus file is far above any of
    /// their sensors (`OMCaptureRecordReader.sizeSuggestsHighRes`).
    var sizeSuggestsHighRes: Bool?

    init(driveMode: [Int]? = nil, stackedImage: [Int]? = nil, sizeSuggestsHighRes: Bool? = nil) {
        self.driveMode = driveMode
        self.stackedImage = stackedImage
        self.sizeSuggestsHighRes = sizeSuggestsHighRes
    }

    enum HighRes: Hashable, Sendable {
        /// StackedImage '8 8'.
        case tripod
        /// StackedImage '11 12' or '11 16'.
        case handheld
        /// DriveMode shooting mode 0x30 without a StackedImage value saying which.
        case unspecified
        /// Only the pixel count says so.
        case bySize
    }

    enum Kind: Hashable, Sendable {
        /// One source frame of a focus bracket (or of an in-camera focus stack); `shot` counts from 1.
        case focusBracketFrame(shot: Int)
        /// The camera's own focus-stacked picture made from `images` frames.
        case focusStackResult(images: Int)
        case highRes(HighRes)
        /// Live ND; `factor` is 2, 4, 8, 16, 32 or 64 (ND8 = 3 EV).
        case liveND(factor: Int)
        /// Live GND; `factor` is 2, 4 or 8.
        case liveGND(factor: Int)
        case liveComposite(images: Int)
        case liveTime(images: Int)
    }

    /// DriveMode mode 5 (bracketing) with the "Focus" bit (bit 6) set: the shot number (1 when the camera wrote 0).
    var focusBracketShot: Int? {
        guard let drive = driveMode, drive.count >= 3, drive[0] == 5, drive[2] & 0x40 != 0 else { return nil }
        return max(1, drive[1])
    }

    /// How the file was taken, as far as the documented values say; nil for an ordinary picture.
    var kind: Kind? {
        if let stacked = stackedImage, stacked.count == 2 {
            let (a, n) = (stacked[0], stacked[1])
            switch a {
            case 9 where (2...999).contains(n): return .focusStackResult(images: n)
            case 8 where n == 8: return .highRes(.tripod)
            case 11 where n == 12 || n == 16: return .highRes(.handheld)
            case 3 where [2, 4, 8, 16, 32, 64].contains(n): return .liveND(factor: n)
            case 13 where [2, 4, 8].contains(n): return .liveGND(factor: n)
            case 1 where n >= 1: return .liveComposite(images: n)
            case 4 where n >= 1: return .liveTime(images: n)
            default: break
            }
        }
        if let shot = focusBracketShot { return .focusBracketFrame(shot: shot) }
        if let drive = driveMode, drive.count >= 6, drive[0] != 5, drive[5] == 0x30 { return .highRes(.unspecified) }
        if sizeSuggestsHighRes == true { return .highRes(.bySize) }
        return nil
    }

    var isFocusStackResult: Bool {
        if case .focusStackResult = kind { return true }
        return false
    }

    /// One line for the review screen ("Live ND 8 (3 EV), from the camera"); nil for an ordinary picture and for
    /// focus bracket frames (their set has its own label, `FocusStackSet.groupLabel`).
    var line: String? {
        switch kind {
        case nil, .focusBracketFrame?: return nil
        case .focusStackResult(let images)?: return "Stacked in camera from \(images) frames"
        case .highRes(.tripod)?: return "High Res Shot (tripod), from the camera"
        case .highRes(.handheld)?: return "High Res Shot (handheld), from the camera"
        case .highRes(.unspecified)?: return "High Res Shot, from the camera"
        case .highRes(.bySize)?: return "Looks like a High Res Shot (its size)"
        case .liveND(let factor)?: return "Live ND\(factor) (\(Self.stops(factor)) EV), from the camera"
        case .liveGND(let factor)?: return "Live GND\(factor) (\(Self.stops(factor)) EV), from the camera"
        case .liveComposite(let images)?: return "Live Composite · \(images) images, from the camera"
        case .liveTime(let images)?: return "Live Time · \(images) images, from the camera"
        }
    }

    /// log2 of a power of two (ND8 -> 3).
    static func stops(_ factor: Int) -> Int {
        guard factor > 1 else { return 0 }
        return Int.bitWidth - 1 - factor.leadingZeroBitCount
    }
}

enum OMCaptureRecordReader {
    enum Tag {
        static let driveMode: UInt16 = 0x0600
        static let stackedImage: UInt16 = 0x0804
    }

    /// The largest picture an OM SYSTEM / Olympus body records in one exposure: 5184 × 3888 (20 MP, OM-1, OM-3,
    /// OM-5 and the 20 MP Olympus bodies; every other aspect ratio is a crop of it). Their High Res Shot sizes, from
    /// the makers' specifications (OM-3, OM-5): tripod 10368 × 7776, 8160 × 6120, 5760 × 4320; handheld 8160 × 6120,
    /// 5760 × 4320. Even the smallest one, in any aspect ratio (3:2, 16:9, 1:1, portrait), has a side the 20 MP
    /// rectangle cannot hold, so "does not fit in 5184 × 3888, either way round" finds every one of them and no
    /// single exposure. A pixel count cannot do that (a 16:9 25 MP High Res picture is under 19 MP).
    static let singleShotLongSide = 5184
    static let singleShotShortSide = 3888

    static func read(url: URL) -> OMCaptureRecord? {
        guard let source = CameraSubjectFileBytes(url: url) else { return nil }
        return read(source)
    }

    static func read(data: Data) -> OMCaptureRecord? {
        read(CameraSubjectMemoryBytes(data: data))
    }

    /// DriveMode and StackedImage of a JPEG or ORF, or nil (another make, neither tag, malformed).
    static func read(_ source: CameraSubjectBytes) -> OMCaptureRecord? {
        guard let found = CameraSubjectBoxReader.cameraSettings(source) else { return nil }
        let maker = found.maker
        var drive: [Int]?
        if let entry = found.settings[Tag.driveMode], entry.type == 3, entry.count >= 2,
           let values = maker.integers(entry, max: 8), values.count >= 2 {
            drive = values
        }
        var stacked: [Int]?
        if let entry = found.settings[Tag.stackedImage], entry.type == 4, entry.count == 2,
           let values = maker.integers(entry, max: 2), values.count == 2 {
            stacked = values
        }
        guard drive != nil || stacked != nil else { return nil }
        return OMCaptureRecord(driveMode: drive, stackedImage: stacked)
    }

    /// "OM Digital Solutions", "OLYMPUS CORPORATION", "OLYMPUS IMAGING CORP." and the like.
    static func isOMMake(_ make: String?) -> Bool {
        guard let make = make?.lowercased() else { return false }
        return make.contains("olympus") || make.contains("om digital") || make.contains("om system")
    }

    static func sizeSuggestsHighRes(make: String?, width: Int?, height: Int?) -> Bool {
        guard isOMMake(make), let width, let height, width > 0, height > 0 else { return false }
        return max(width, height) > singleShotLongSide || min(width, height) > singleShotShortSide
    }

    /// The record to keep for a file: what the tags say, plus the size fallback when no tag says High Res.
    static func record(read: OMCaptureRecord?, make: String?, width: Int?, height: Int?) -> OMCaptureRecord? {
        var record = read
        // Only when the tags say nothing about how it was taken (a stacked or Live ND file is not re-labelled).
        if record?.kind == nil, sizeSuggestsHighRes(make: make, width: width, height: height) {
            record = record ?? OMCaptureRecord()
            record?.sizeSuggestsHighRes = true
        }
        return record
    }

    /// Fills `metadata.shot.omCapture` for an OM SYSTEM / Olympus file (reads the metadata bytes only).
    static func attach(to metadata: inout CullCaptureMetadata, url: URL) {
        guard metadata.shot != nil, isOMMake(metadata.cameraMake) else { return }
        let tags = CameraSubjectBoxProvider.extensions.contains(url.pathExtension.lowercased()) ? read(url: url) : nil
        let width = metadata.shot?.pixelWidth
        let height = metadata.shot?.pixelHeight
        let found = record(read: tags, make: metadata.cameraMake, width: width, height: height)
        metadata.shot?.omCapture = found
    }
}
