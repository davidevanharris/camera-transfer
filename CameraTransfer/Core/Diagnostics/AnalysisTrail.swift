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
    /// Waiting for Photos to hand over a photo (`PHImageManager`), before any decode of the app's own.
    case photosRead
    /// Loading a Core ML model (its first use in this process, or after a memory warning let it go).
    case loadingModel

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
        case .photosRead: return "reading a photo from Photos"
        case .loadingModel: return "loading a model"
        }
    }
}

/// Which job a slot belongs to (stored).
enum AnalysisTrailJob: UInt8, Sendable {
    case unknown = 0
    case cull
    case overnight
    case gaze
    case peopleCheck

    var name: String {
        switch self {
        case .unknown: return "photo analysis"
        case .cull: return "Cull analysis"
        case .overnight: return "Overnight analysis"
        case .gaze: return "the gaze check"
        case .peopleCheck: return "the people check"
        }
    }
}

/// One record: 64 bytes, little-endian. Pure encoding and decoding (tests).
///
/// Version 1 used bytes 0..<40. Version 2 adds, at bytes 40..<64, what the crash reports showed was running out:
/// the address space mapped (MB), all threads and the Neural Engine's, Core ML loads so far in this process, the
/// job, and a hash of the photo's analysis key (no file name: it only lets a photo that keeps ending the app be
/// recognised, see `AnalysisCrashLoop`). Version 1 records are still read.
struct AnalysisTrailRecord: Equatable, Sendable {
    static let size = 64
    static let magic: UInt32 = 0x4354_5442  // "CTTB"
    static let version: UInt8 = 2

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
    // Version 2 (0 in a version 1 record):
    /// Address space mapped, MB (`AddressSpace`), when the photo began.
    var mappedMB: UInt32 = 0
    var threads: UInt16 = 0
    var neuralEngineThreads: UInt16 = 0
    /// Core ML models loaded so far in this process (`CoreMLLoadCounter`).
    var modelLoads: UInt16 = 0
    var job: AnalysisTrailJob = .unknown
    /// `AnalysisCrashLoop.hash` of the photo's analysis key (0: unknown).
    var photoHash: UInt64 = 0

    /// Writes the record into `raw` (at least `size` bytes): the magic last, so a record cut short reads as none.
    func write(to raw: UnsafeMutableRawPointer) {
        raw.storeBytes(of: 0, toByteOffset: 0, as: UInt32.self)
        raw.storeBytes(of: mappedMB.littleEndian, toByteOffset: 40, as: UInt32.self)
        raw.storeBytes(of: threads.littleEndian, toByteOffset: 44, as: UInt16.self)
        raw.storeBytes(of: neuralEngineThreads.littleEndian, toByteOffset: 46, as: UInt16.self)
        raw.storeBytes(of: modelLoads.littleEndian, toByteOffset: 48, as: UInt16.self)
        raw.storeBytes(of: job.rawValue, toByteOffset: 50, as: UInt8.self)
        raw.storeBytes(of: 0, toByteOffset: 51, as: UInt8.self)
        raw.storeBytes(of: photoHash.littleEndian, toByteOffset: 52, as: UInt64.self)
        raw.storeBytes(of: 0, toByteOffset: 60, as: UInt32.self)
        raw.storeBytes(of: Self.version, toByteOffset: 4, as: UInt8.self)
        raw.storeBytes(of: stage.rawValue, toByteOffset: 5, as: UInt8.self)
        raw.storeBytes(of: background ? 1 : 0, toByteOffset: 6, as: UInt8.self)
        raw.storeBytes(of: 0, toByteOffset: 7, as: UInt8.self)
        raw.storeBytes(of: width.littleEndian, toByteOffset: 8, as: Int32.self)
        raw.storeBytes(of: height.littleEndian, toByteOffset: 12, as: Int32.self)
        raw.storeBytes(of: bytes.littleEndian, toByteOffset: 16, as: Int64.self)
        raw.storeBytes(of: availableMB.littleEndian, toByteOffset: 24, as: Int32.self)
        raw.storeBytes(of: time.littleEndian, toByteOffset: 28, as: Int64.self)
        raw.storeBytes(of: Self.checksum(UnsafeRawPointer(raw), version: Self.version).littleEndian, toByteOffset: 36, as: UInt32.self)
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
        let recordVersion = load(4, UInt8.self)
        guard load(0, UInt32.self) == magic, recordVersion == 1 || recordVersion == 2,
              let stage = AnalysisStage(rawValue: load(5, UInt8.self)),
              load(36, UInt32.self) == checksum(base, version: recordVersion) else { return nil }
        var record = AnalysisTrailRecord(stage: stage, width: load(8, Int32.self), height: load(12, Int32.self),
                                         bytes: load(16, Int64.self), background: load(6, UInt8.self) == 1,
                                         availableMB: load(24, Int32.self), time: load(28, Int64.self))
        if recordVersion >= 2 {
            record.mappedMB = load(40, UInt32.self)
            record.threads = load(44, UInt16.self)
            record.neuralEngineThreads = load(46, UInt16.self)
            record.modelLoads = load(48, UInt16.self)
            record.job = AnalysisTrailJob(rawValue: load(50, UInt8.self)) ?? .unknown
            record.photoHash = load(52, UInt64.self)
        }
        return record
    }

    /// FNV-1a over bytes 4..<36 (version 1), and 40..<64 too (version 2).
    private static func checksum(_ raw: UnsafeRawPointer, version: UInt8) -> UInt32 {
        var hash: UInt32 = 2_166_136_261
        let ranges: [Range<Int>] = version >= 2 ? [4..<36, 40..<64] : [4..<36]
        for range in ranges {
            for offset in range {
                hash = (hash ^ UInt32(raw.load(fromByteOffset: offset, as: UInt8.self))) &* 16_777_619
            }
        }
        return hash
    }

    /// "ended unexpectedly while measuring sharpness (2048 × 1536, 512 MB free)"
    var reason: String {
        var details: [String] = []
        if width > 0, height > 0 { details.append("\(width) × \(height)") }
        if bytes >= 1_048_576 { details.append("asking for \(bytes / 1_048_576) MB") }
        if availableMB >= 0 { details.append("\(availableMB) MB free") }
        // The address space is what ran out in the crash reports (the memory figure above cannot see it).
        if mappedMB > 0 { details.append("\(Int(mappedMB).formatted()) MB of address space used") }
        if neuralEngineThreads > 0 { details.append("\(neuralEngineThreads) of \(threads) threads on the Neural Engine") }
        if modelLoads > 0 { details.append("\(modelLoads) model loads") }
        let tail = details.isEmpty ? "" : " (" + details.joined(separator: ", ") + ")"
        return "ended unexpectedly while " + stage.phrase + tail
    }

    /// "Overnight analysis ended unexpectedly while measuring sharpness (2048 × 1536, 512 MB free)."
    var line: String {
        let what = background ? "Overnight analysis" : (job == .unknown || job == .overnight ? "Photo analysis" : job.name.prefix(1).uppercased() + job.name.dropFirst())
        return what + " " + reason + "."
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
    /// What a slot's records carry besides the stage: taken once when the photo begins.
    private struct SlotFacts {
        var mappedMB: UInt32 = 0
        var threads: UInt16 = 0
        var neuralEngineThreads: UInt16 = 0
        var modelLoads: UInt16 = 0
        var job: AnalysisTrailJob = .unknown
        var photoHash: UInt64 = 0
        var lastStage: AnalysisStage?
    }
    private var facts = [SlotFacts](repeating: SlotFacts(), count: AnalysisTrail.slotCount)
    /// The address space and threads when a photo begins (tests replace it; about a millisecond, once per photo).
    var addressSpace: @Sendable () -> AddressSpaceSnapshot? = { AddressSpace.snapshot() }
    /// Core ML loads so far (tests replace it).
    var modelLoads: @Sendable () -> Int = { CoreMLLoadCounter.shared.count }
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

    /// Claims a slot for one photo (nil when all are in use or there is no file: nothing is noted then). `job`:
    /// whose photo it is (by default the overnight run while it runs, else Cull); `photoHash`: the photo's
    /// `AnalysisCrashLoop.hash`, when known.
    func begin(job: AnalysisTrailJob? = nil, photoHash: UInt64 = 0) -> Int? {
        guard base != nil else { return nil }
        let snapshot = addressSpace()
        var slotFacts = SlotFacts(mappedMB: UInt32(clamping: snapshot?.mappedMB ?? 0),
                                  threads: UInt16(clamping: snapshot?.threads ?? 0),
                                  neuralEngineThreads: UInt16(clamping: snapshot?.neuralEngineThreads ?? 0),
                                  modelLoads: UInt16(clamping: modelLoads()),
                                  job: job ?? (AnalysisTrail.overnightRunning ? .overnight : .cull), photoHash: photoHash)
        slotFacts.lastStage = nil
        lock.lock()
        defer { lock.unlock() }
        guard let slot = inUse.firstIndex(of: false) else { return nil }
        inUse[slot] = true
        facts[slot] = slotFacts
        return slot
    }

    /// Notes the stage about to run in `slot`.
    func note(_ stage: AnalysisStage, slot: Int, width: Int = 0, height: Int = 0, bytes: Int = 0) {
        guard let base, slot >= 0, slot < Self.slotCount else { return }
        lock.lock()
        facts[slot].lastStage = stage
        let slotFacts = facts[slot]
        lock.unlock()
        var record = AnalysisTrailRecord(stage: stage, width: Int32(clamping: width), height: Int32(clamping: height),
                                         bytes: Int64(bytes), background: isBackground(),
                                         availableMB: Int32(clamping: availableMB().map { Int(saturating: $0.rounded()) } ?? -1),
                                         time: Int64(Date().timeIntervalSince1970))
        record.mappedMB = slotFacts.mappedMB
        record.threads = slotFacts.threads
        record.neuralEngineThreads = slotFacts.neuralEngineThreads
        record.modelLoads = slotFacts.modelLoads
        record.job = slotFacts.job
        record.photoHash = slotFacts.photoHash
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
    func run<T>(job: AnalysisTrailJob? = nil, photoHash: UInt64 = 0, _ body: () throws -> T) rethrows -> T {
        if pthread_getspecific(Self.threadKey) != nil { return try body() }
        guard let slot = begin(job: job, photoHash: photoHash) else { return try body() }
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

    /// Runs `load` (a model's lazy load) noted as `.loadingModel` in this thread's slot, then notes the stage
    /// that was running before again, so a death during the load reads "loading a model", not the stage's own work.
    func whileLoadingModel<T>(_ load: () throws -> T) rethrows -> T {
        guard let pointer = pthread_getspecific(Self.threadKey) else { return try load() }
        let slot = Int(bitPattern: pointer) - 1
        guard slot >= 0, slot < Self.slotCount else { return try load() }
        lock.lock()
        let previous = facts[slot].lastStage
        lock.unlock()
        note(.loadingModel, slot: slot)
        defer { if let previous { note(previous, slot: slot) } }
        return try load()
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
                               crashLoop: AnalysisCrashLoop = .shared, log: (String) -> Void) {
        // Every photo in progress counts one attempt (several were analysed at once).
        crashLoop.recordEnded(trail.leftovers().map(\.photoHash))
        guard let record = trail.reportLeftovers(log: log), record.background else { return }
        let ended = Date(timeIntervalSince1970: TimeInterval(record.time))
        night.update { state in
            // A run that finished after the record (and wrote its own summary) is the newer news.
            if let last = state.lastRun, last.finishedAt > ended { return }
            state.lastRun = NightRunSummary(finishedAt: ended, stopReason: .endedUnexpectedly, note: record.reason)
        }
    }
}

/// A photo that keeps ending the app is not tried for ever. The overnight run and Cull analyse photos in the same
/// order each time, so a photo whose analysis ends the app (it gets no result and no failure) would be tried first
/// again every night. The trail keeps a hash of the photo's analysis key (no file name, no identifier); at launch a
/// record left behind counts one attempt for that photo, and after `limit` such ends the photo is marked as not
/// analysable for this app version (the cache's own failure mark, so a new version tries again) and the rest goes on.
final class AnalysisCrashLoop: @unchecked Sendable {
    static let shared = AnalysisCrashLoop(defaults: .standard)

    /// Ends of the app with the photo in progress before it is given up on.
    static let limit = 2
    /// The most photos remembered (the oldest attempts go first).
    static let maxEntries = 64
    static let failureReason = "Its analysis stopped the app twice, so it is skipped in this version of the app."

    private let defaults: UserDefaults
    private let key = "analysis.crashLoop.attempts"
    private let lock = NSLock()

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// FNV-1a 64 of the analysis key (never 0: 0 means unknown in the trail).
    static func hash(_ analysisKey: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in analysisKey.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return hash == 0 ? 1 : hash
    }

    private func load() -> [String: Int] {
        (defaults.dictionary(forKey: key) as? [String: Int]) ?? [:]
    }

    private func save(_ attempts: [String: Int]) {
        defaults.set(attempts.isEmpty ? nil : attempts, forKey: key)
    }

    /// At launch: the photos whose analysis was in progress when the app ended (from the trail's leftovers).
    func recordEnded(_ hashes: [UInt64]) {
        let known = Set(hashes.filter { $0 != 0 })
        guard !known.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var attempts = load()
        for hash in known { attempts[String(hash, radix: 16), default: 0] += 1 }
        if attempts.count > Self.maxEntries {
            for old in attempts.sorted(by: { $0.value < $1.value }).prefix(attempts.count - Self.maxEntries) { attempts[old.key] = nil }
        }
        save(attempts)
    }

    /// Ends of the app counted for this photo.
    func attempts(analysisKey: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return load()[String(Self.hash(analysisKey), radix: 16)] ?? 0
    }

    /// True when the photo has ended the app `limit` times: the caller marks it failed (`markGivenUp`) and skips it.
    func shouldGiveUp(analysisKey: String) -> Bool {
        attempts(analysisKey: analysisKey) >= Self.limit
    }

    /// The photo's failure is stored: its count goes (the stored failure now keeps it from being tried).
    func markGivenUp(analysisKey: String) {
        lock.lock()
        defer { lock.unlock() }
        var attempts = load()
        attempts[String(Self.hash(analysisKey), radix: 16)] = nil
        save(attempts)
    }
}
