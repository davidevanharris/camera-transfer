import Foundation

// Where photo analysis was when the app last ended without finishing a photo.
//
// The crash reports of the overnight analysis cannot be symbolicated, so the app keeps its own trail: before each
// stage of a photo's analysis that allocates large buffers, it notes the stage, the pixel size, the bytes about to be
// asked for, whether the app is in the background, the memory left and the time, in a small fixed-size record. The
// record is cleared when the photo finishes. If the app ends in the middle, the record is still there at the next
// launch, which says in one plain line where the analysis stopped ("ended unexpectedly while measuring sharpness
// (2048 × 1536, 512 MB free)") and clears it.
//
// Cost: the records live in one 4 KB memory-mapped file, created once. Noting a stage is a few stores into that page
// (no system call, no file created or removed, no encoding); iOS writes the page back to disk on its own schedule,
// at most one 4 KB page per write-back however many stages are noted. Pages of a mapped file survive the process
// being killed. Nothing identifying is kept: no file names, asset identifiers, photo dates or places.

/// One stage of a photo's analysis (a stable raw value: it is stored).
enum AnalysisStage: UInt8, CaseIterable, Sendable {
    case decode = 1
    case featurePrint
    case animalPose
    case classify
    case foregroundMask
    case maskLabels
    case saliency
    case subjectModel
    case subjectFocus
    case greyCopy
    case weights
    case sharpness
    case faces
    case people
    case subjectKind
    case eye
    case regions
    case scene
    case horizon
    case aesthetics
    case learnedModels
    case gaze
    case humanProbe

    /// "while <phrase>".
    var phrase: String {
        switch self {
        case .decode: return "decoding a photo"
        case .featurePrint: return "comparing photos"
        case .animalPose: return "looking for an animal's pose"
        case .classify: return "classifying a photo"
        case .foregroundMask: return "outlining the subject"
        case .maskLabels: return "reading the subject outline"
        case .saliency: return "looking for the subject"
        case .subjectModel: return "running the subject detector"
        case .subjectFocus: return "checking the subject's focus"
        case .greyCopy: return "making a grey copy"
        case .weights: return "weighting the subject"
        case .sharpness: return "measuring sharpness"
        case .faces: return "finding faces"
        case .people: return "finding people"
        case .subjectKind: return "deciding what a photo shows"
        case .eye: return "finding the eye"
        case .regions: return "measuring the head and body"
        case .scene: return "measuring the scene"
        case .horizon: return "finding the horizon"
        case .aesthetics: return "rating the composition"
        case .learnedModels: return "running the learned models"
        case .gaze: return "checking where people look"
        case .humanProbe: return "checking for people"
        }
    }
}

/// One record: 64 bytes, little-endian. Pure encoding and decoding (tests).
struct AnalysisTrailRecord: Equatable, Sendable {
    static let size = 64
    static let magic: UInt32 = 0x4354_5442  // "CTTB"
    static let version: UInt8 = 1

    var stage: AnalysisStage
    var width: Int32
    var height: Int32
    /// Bytes about to be allocated (0 when unknown).
    var bytes: Int64
    var background: Bool
    /// Memory left in MB (-1 when unknown).
    var availableMB: Int32
    /// Seconds since 1970 when the stage began.
    var time: Int64

    /// Writes the record into `raw` (at least `size` bytes): the magic last, so a record cut short reads as none.
    func write(to raw: UnsafeMutableRawPointer) {
        raw.storeBytes(of: 0, toByteOffset: 0, as: UInt32.self)
        raw.storeBytes(of: Self.version, toByteOffset: 4, as: UInt8.self)
        raw.storeBytes(of: stage.rawValue, toByteOffset: 5, as: UInt8.self)
        raw.storeBytes(of: background ? 1 : 0, toByteOffset: 6, as: UInt8.self)
        raw.storeBytes(of: 0, toByteOffset: 7, as: UInt8.self)
        raw.storeBytes(of: width.littleEndian, toByteOffset: 8, as: Int32.self)
        raw.storeBytes(of: height.littleEndian, toByteOffset: 12, as: Int32.self)
        raw.storeBytes(of: bytes.littleEndian, toByteOffset: 16, as: Int64.self)
        raw.storeBytes(of: availableMB.littleEndian, toByteOffset: 24, as: Int32.self)
        raw.storeBytes(of: time.littleEndian, toByteOffset: 28, as: Int64.self)
        raw.storeBytes(of: checksum(raw).littleEndian, toByteOffset: 36, as: UInt32.self)
        raw.storeBytes(of: Self.magic.littleEndian, toByteOffset: 0, as: UInt32.self)
    }

    /// The record in `raw` (`size` bytes), or nil when there is none or it is damaged (any bytes are safe).
    static func read(from raw: UnsafeRawBufferPointer) -> AnalysisTrailRecord? {
        guard raw.count >= size, let base = raw.baseAddress else { return nil }
        func load<T: FixedWidthInteger>(_ offset: Int, _ type: T.Type) -> T {
            var value: T = 0
            withUnsafeMutableBytes(of: &value) { $0.copyMemory(from: UnsafeRawBufferPointer(start: base + offset, count: MemoryLayout<T>.size)) }
            return T(littleEndian: value)
        }
        guard load(0, UInt32.self) == magic, load(4, UInt8.self) == version,
              let stage = AnalysisStage(rawValue: load(5, UInt8.self)),
              load(36, UInt32.self) == checksum(base) else { return nil }
        return AnalysisTrailRecord(stage: stage, width: load(8, Int32.self), height: load(12, Int32.self),
                                   bytes: load(16, Int64.self), background: load(6, UInt8.self) == 1,
                                   availableMB: load(24, Int32.self), time: load(28, Int64.self))
    }

    /// FNV-1a over bytes 4..<36.
    private static func checksum(_ raw: UnsafeRawPointer) -> UInt32 {
        var hash: UInt32 = 2_166_136_261
        for offset in 4..<36 {
            hash = (hash ^ UInt32(raw.load(fromByteOffset: offset, as: UInt8.self))) &* 16_777_619
        }
        return hash
    }

    private func checksum(_ raw: UnsafeMutableRawPointer) -> UInt32 { Self.checksum(UnsafeRawPointer(raw)) }

    /// "ended unexpectedly while measuring sharpness (2048 × 1536, 512 MB free)"
    var reason: String {
        var details: [String] = []
        if width > 0, height > 0 { details.append("\(width) × \(height)") }
        if bytes >= 1_048_576 { details.append("asking for \(bytes / 1_048_576) MB") }
        if availableMB >= 0 { details.append("\(availableMB) MB free") }
        let tail = details.isEmpty ? "" : " (" + details.joined(separator: ", ") + ")"
        return "ended unexpectedly while " + stage.phrase + tail
    }

    /// "Overnight analysis ended unexpectedly while measuring sharpness (2048 × 1536, 512 MB free)."
    var line: String {
        (background ? "Overnight analysis " : "Photo analysis ") + reason + "."
    }
}

/// The trail: a few record slots in one memory-mapped file, one slot per photo being analysed at once.
final class AnalysisTrail: @unchecked Sendable {
    static let slotCount = 8
    static let shared = AnalysisTrail(url: AnalysisTrail.defaultURL)

    static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Diagnostics", isDirectory: true).appendingPathComponent("analysis-trail.bin")
    }

    private let lock = NSLock()
    private var inUse = [Bool](repeating: false, count: AnalysisTrail.slotCount)
    private let base: UnsafeMutableRawPointer?
    private let length = AnalysisTrail.slotCount * AnalysisTrailRecord.size
    /// Memory left in MB (tests replace it).
    var availableMB: @Sendable () -> Double? = { AnalysisLoad.availableMemoryMB() }
    /// Whether the overnight run is analysing now (the record's flag). It was the app's background state,
    /// so a Cull, Library Tools or Best Photos analysis that died in the background was reported as
    /// "Overnight analysis ended unexpectedly" and marked the overnight setting's last run.
    var isBackground: @Sendable () -> Bool = { AnalysisTrail.overnightRunning }

    private static let overnightLock = NSLock()
    nonisolated(unsafe) private static var overnightCount = 0

    /// The overnight run is analysing (NightAnalysisWorker.run brackets itself with this).
    static var overnightRunning: Bool {
        overnightLock.lock()
        defer { overnightLock.unlock() }
        return overnightCount > 0
    }

    static func setOvernightRunning(_ running: Bool) {
        overnightLock.lock()
        overnightCount = max(0, overnightCount + (running ? 1 : -1))
        overnightLock.unlock()
    }

    /// Maps the file (made once, at its fixed size). Without it nothing is noted and nothing breaks.
    init(url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(url.path, O_RDWR | O_CREAT, 0o600)
        guard fd >= 0 else { base = nil; return }
        defer { close(fd) }
        var info = stat()
        if fstat(fd, &info) != 0 || Int(info.st_size) != length {
            guard ftruncate(fd, off_t(length)) == 0 else { base = nil; return }
        }
        let mapped = mmap(nil, length, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0)
        base = mapped == MAP_FAILED ? nil : mapped
    }

    var isAvailable: Bool { base != nil }

    // MARK: Slots

    /// Claims a slot for one photo (nil when all are in use or there is no file: nothing is noted then).
    func begin() -> Int? {
        guard base != nil else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let slot = inUse.firstIndex(of: false) else { return nil }
        inUse[slot] = true
        return slot
    }

    /// Notes the stage about to run in `slot`.
    func note(_ stage: AnalysisStage, slot: Int, width: Int = 0, height: Int = 0, bytes: Int = 0) {
        guard let base, slot >= 0, slot < Self.slotCount else { return }
        let record = AnalysisTrailRecord(stage: stage, width: Int32(clamping: width), height: Int32(clamping: height),
                                         bytes: Int64(bytes), background: isBackground(),
                                         availableMB: Int32(clamping: availableMB().map { Int(saturating: $0.rounded()) } ?? -1),
                                         time: Int64(Date().timeIntervalSince1970))
        record.write(to: base + slot * AnalysisTrailRecord.size)
    }

    /// The photo in `slot` finished (well or with an error it reported): its record goes.
    func end(_ slot: Int) {
        guard let base, slot >= 0, slot < Self.slotCount else { return }
        base.storeBytes(of: 0, toByteOffset: slot * AnalysisTrailRecord.size, as: UInt32.self)
        lock.lock()
        inUse[slot] = false
        lock.unlock()
    }

    // MARK: The current thread's slot

    private static let threadKey: pthread_key_t = {
        var key = pthread_key_t()
        pthread_key_create(&key, nil)
        return key
    }()

    /// Runs `body` with a slot of its own on this thread (helpers note their stages into it with `note(_:...)`),
    /// and clears the record when `body` returns or throws. Nested calls use the outer slot.
    func run<T>(_ body: () throws -> T) rethrows -> T {
        if pthread_getspecific(Self.threadKey) != nil { return try body() }
        guard let slot = begin() else { return try body() }
        pthread_setspecific(Self.threadKey, UnsafeRawPointer(bitPattern: slot + 1))
        defer {
            pthread_setspecific(Self.threadKey, nil)
            end(slot)
        }
        return try body()
    }

    /// Notes `stage` in this thread's slot, if `run` gave it one (else nothing).
    func note(_ stage: AnalysisStage, width: Int = 0, height: Int = 0, bytes: Int = 0) {
        guard let pointer = pthread_getspecific(Self.threadKey) else { return }
        note(stage, slot: Int(bitPattern: pointer) - 1, width: width, height: height, bytes: bytes)
    }

    // MARK: After a launch

    /// Records left by photos that never finished (an earlier run of the app ended in the middle).
    func leftovers() -> [AnalysisTrailRecord] {
        guard let base else { return [] }
        return (0..<Self.slotCount).compactMap { slot in
            AnalysisTrailRecord.read(from: UnsafeRawBufferPointer(start: base + slot * AnalysisTrailRecord.size,
                                                                  count: AnalysisTrailRecord.size))
        }
    }

    /// Clears every slot that is not in use now.
    func clearLeftovers() {
        guard let base else { return }
        lock.lock()
        defer { lock.unlock() }
        for slot in 0..<Self.slotCount where !inUse[slot] {
            memset(base + slot * AnalysisTrailRecord.size, 0, AnalysisTrailRecord.size)
        }
    }

    /// At launch, before any analysis: one line for where the last unfinished analysis stopped (the most recent
    /// record when several photos were being analysed), handed to `log`; the records are then cleared, so it is
    /// reported once. Returns the record reported.
    @discardableResult
    func reportLeftovers(log: (String) -> Void) -> AnalysisTrailRecord? {
        let found = leftovers().max { $0.time < $1.time }
        clearLeftovers()
        if let found { log(found.line) }
        return found
    }
}

extension AnalysisTrail {
    /// At launch: a photo analysis the last run did not finish goes into the app's log in one line, and when it was
    /// running in the background (the overnight run) the Overnight analysis setting says so too. Once only.
    static func reportAtLaunch(trail: AnalysisTrail = .shared, night: NightAnalysisStateStore = .shared,
                               log: (String) -> Void) {
        guard let record = trail.reportLeftovers(log: log), record.background else { return }
        let ended = Date(timeIntervalSince1970: TimeInterval(record.time))
        night.update { state in
            // A run that finished after the record (and wrote its own summary) is the newer news.
            if let last = state.lastRun, last.finishedAt > ended { return }
            state.lastRun = NightRunSummary(finishedAt: ended, stopReason: .endedUnexpectedly, note: record.reason)
        }
    }
}
