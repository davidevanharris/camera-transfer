import Foundation

// Library Analysis: reads the whole Photos library on this device, in small chunks that are saved as they
// go, and turns what it finds into plain statistics (focal lengths, cameras, lenses, years), suggested
// favorites and slide backgrounds. This file holds the plain values every other part shares. Nothing here
// touches PhotoKit, Vision or the disk, so every rule is unit-tested (LibraryAnalysisTests).

/// One photo as PhotoKit lists it, before anything is read from its file or pixels.
struct LAAssetStub: Equatable, Hashable, Sendable {
    /// PHAsset local identifier.
    var id: String
    /// PHAsset modificationDate (seconds since 1970); a change means the photo is analysed again.
    var modified: Double
    /// PHAsset creationDate (seconds since 1970), nil when Photos has none.
    var created: Double?
    var favorite = false
    /// PHAsset burstIdentifier, when the photo is part of a burst taken on this iPhone or iPad.
    var burstID: String?
    /// PHAsset representsBurst (the burst's chosen frame).
    var burstRepresentative = false
    var subtypes: LASubtypes = []
    var pixelWidth = 0
    var pixelHeight = 0

    /// The calendar year the photo is filed under (0 for photos without a date).
    func year(calendar: Calendar = .current) -> Int {
        guard let created, created.isFinite else { return 0 }
        return calendar.component(.year, from: Date(timeIntervalSince1970: created))
    }
}

/// What kind of still image it is (PhotoKit media subtypes, as the analysis needs them).
struct LASubtypes: OptionSet, Hashable, Sendable {
    let rawValue: Int
    static let screenshot = LASubtypes(rawValue: 1 << 0)
    static let panorama = LASubtypes(rawValue: 1 << 1)
    static let livePhoto = LASubtypes(rawValue: 1 << 2)
    static let hdr = LASubtypes(rawValue: 1 << 3)
    static let depthEffect = LASubtypes(rawValue: 1 << 4)
    /// Saved from another app or the web rather than taken with a camera (no camera details).
    static let screenRecording = LASubtypes(rawValue: 1 << 5)
}

/// Camera details read from the file's header, from this device only.
struct LAExif: Equatable, Hashable, Sendable {
    var make: String?
    var model: String?
    var lens: String?
    /// Real focal length in millimetres.
    var focalLength: Double?
    /// 35 mm-equivalent focal length as the camera wrote it.
    var focalLength35: Double?
    var fNumber: Double?
    /// Seconds.
    var exposureTime: Double?
    var iso: Int?
    /// Hour of the day on the camera's clock (0...23).
    var hour: Int?
    /// How much smaller than full frame the sensor is (focal35 / focal, or from the focal plane resolution).
    var cropFactor: Double?

    var isEmpty: Bool {
        make == nil && model == nil && lens == nil && focalLength == nil && focalLength35 == nil && fNumber == nil
            && exposureTime == nil && iso == nil
    }
}

/// Whether the camera details could be read.
enum LAExifState: Int, Codable, Sendable {
    /// Read from the file on this device.
    case read = 0
    /// The original is only in iCloud: nothing is downloaded, so its details are not counted.
    case notOnDevice = 1
    /// The file is here but has no camera details (an image saved from an app, an edited export).
    case noDetails = 2
    /// Not read (a screenshot: there is nothing to read).
    case skipped = 3
}

/// How a photo's analysis ended.
enum LAStatus: Int, Codable, Sendable {
    /// Started but not finished: the app was stopped while it ran. Tried again once, then counted as failed.
    case pending = 0
    case done = 1
    /// Could not be analysed (an error, or it took too long twice). Not tried again until the photo changes.
    case failed = 2
}

/// Which side of the frame is calm enough for text.
enum LACalmSide: Int, Codable, Sendable, CaseIterable {
    case none = 0, left, right, top, bottom

    var words: String {
        switch self {
        case .none: return "none"
        case .left: return "left"
        case .right: return "right"
        case .top: return "top"
        case .bottom: return "bottom"
        }
    }
}

/// Which text colour reads on the calm area.
enum LATextTone: Int, Codable, Sendable {
    case light = 0
    case dark = 1
}

/// Where an aesthetics score came from.
enum LAScoreSource: Int, Codable, Sendable {
    case none = 0
    /// Vision's image aesthetics request (iOS 18 and later).
    case vision = 1
    /// The bundled NIMA aesthetic model (iOS 17).
    case nima = 2
}

/// What the pixels say, measured on a small copy of the photo.
struct LAPixelResult: Equatable, Hashable, Sendable {
    /// 0...1, higher is better; nil when not measured.
    var aesthetics: Double?
    var source: LAScoreSource = .none
    /// A document, receipt, screenshot-like image (Vision's "is utility"; never on iOS 17).
    var isUtility = false
    /// The slide background measure; nil when no calm side was found.
    var slide: LASlideMeasure?
    /// Vision found no local image at any size (only in iCloud).
    var notOnDevice = false
}

/// A calm area for text, as `NegativeSpace` measured it.
struct LASlideMeasure: Equatable, Hashable, Sendable {
    var side: LACalmSide
    /// Share of the frame the calm area covers (0...1).
    var calmFraction: Double
    var tone: LATextTone
    /// How clearly the subject sits on the other side (0...1).
    var subjectStrength: Double
}

/// Everything kept about one photo (one row of the store).
struct LARecord: Equatable, Hashable, Sendable {
    var stub: LAAssetStub
    var status: LAStatus = .done
    var attempts = 0
    var exifState: LAExifState = .read
    var exif = LAExif()
    var pixels = LAPixelResult()
    /// The slide background score (0...1), nil when it is not a candidate.
    var slideScore: Double?

    var id: String { stub.id }
    var isScreenshot: Bool { stub.subtypes.contains(.screenshot) || stub.subtypes.contains(.screenRecording) }
}

/// Why a run is not going on right now.
enum LAPauseReason: String, Codable, Equatable, Sendable {
    /// The person tapped Pause.
    case user
    /// iOS ended the background time; it goes on next time.
    case expired
    /// The device is hot (thermal state serious or critical).
    case hot
    /// Low Power Mode is on, and the app is in the background.
    case lowPower
    /// Photos access was taken away or is add-only.
    case noAccess
    /// The app left the screen without background time (it goes on when it is back, or overnight).
    case background
}

/// The state of the whole run, saved after every chunk (run.json).
struct LARunState: Codable, Equatable, Sendable {
    static let currentSchema = 1

    enum Phase: String, Codable, Sendable {
        /// Never started.
        case idle
        case running
        case paused
        /// Everything that could be analysed is analysed.
        case finished
    }

    var schema = LARunState.currentSchema
    var runID = UUID().uuidString
    var phase: Phase = .idle
    var pauseReason: LAPauseReason?
    /// Photos in the library at the last count (still images, all years).
    var total = 0
    /// Years finished in this run, newest first.
    var yearsDone: [Int] = []
    var currentYear: Int?
    var startedAt: Date?
    var lastUpdate: Date?
    var finishedAt: Date?
    /// The run whose completion was already told by a notification (one per run).
    var notifiedRunID: String?
    /// Photos analysed in this run (not counting those already done).
    var analysedThisRun = 0
    /// The results screen has not been opened since new results came.
    var hasUnseenResults = false
}

/// Counts for the progress line: "4,212 of 11,070 photos analysed".
struct LAProgress: Equatable, Sendable {
    var analysed = 0
    var total = 0
    var notOnDevice = 0
    var failed = 0
    var lastUpdate: Date?

    var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(analysed) / Double(total)))
    }

    var isComplete: Bool { total > 0 && analysed >= total }
}
