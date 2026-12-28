import Foundation

// MARK: - File sizes

/// The size of each camera file for estimates: the size the camera listed, else the average listed
/// size of that kind, else the average of that kind downloaded so far, else the average this camera
/// model's files had last time, else a typical size. Ricoh cameras list names only, so most sizes
/// there are learned from the files as they arrive.
struct WirelessSizeGuess: Equatable, Sendable {
    /// Typical sizes when nothing better is known (a 26 MP JPEG, its DNG, a minute of 4K video).
    static let typical: [FileKind: Double] = [.jpeg: 12_000_000, .raw: 35_000_000, .video: 300_000_000, .other: 2_000_000]

    /// Average listed size per kind (from the camera's list).
    var listedAverage: [FileKind: Double] = [:]
    /// Average size per kind remembered for this camera model.
    var remembered: [FileKind: Double] = [:]
    /// Sizes of files downloaded in this run, per kind (sum, count).
    private(set) var downloaded: [FileKind: (sum: Double, count: Int)] = [:]

    init(listed: [RemotePhoto] = [], remembered: [FileKind: Double] = [:]) {
        var sums: [FileKind: (Double, Int)] = [:]
        for photo in listed {
            guard let size = photo.size, size > 0 else { continue }
            let old = sums[photo.kind] ?? (0, 0)
            sums[photo.kind] = (old.0 + Double(size), old.1 + 1)
        }
        listedAverage = sums.mapValues { $0.0 / Double($0.1) }
        self.remembered = remembered.filter { $0.value > 0 }
    }

    static func == (lhs: WirelessSizeGuess, rhs: WirelessSizeGuess) -> Bool {
        lhs.listedAverage == rhs.listedAverage && lhs.remembered == rhs.remembered
            && lhs.downloaded.mapValues(\.sum) == rhs.downloaded.mapValues(\.sum)
    }

    mutating func learn(kind: FileKind, bytes: Double) {
        guard bytes > 0, bytes.isFinite else { return }
        let old = downloaded[kind] ?? (0, 0)
        downloaded[kind] = (old.sum + bytes, old.count + 1)
    }

    /// Average size per kind downloaded in this run.
    var downloadedAverage: [FileKind: Double] {
        downloaded.compactMapValues { $0.count > 0 ? $0.sum / Double($0.count) : nil }
    }

    /// Whether the size of `photo` is a guess (not listed by the camera).
    func isGuess(_ photo: RemotePhoto) -> Bool { (photo.size ?? 0) <= 0 }

    func size(of photo: RemotePhoto) -> Double {
        if let size = photo.size, size > 0 { return Double(size) }
        return listedAverage[photo.kind] ?? downloadedAverage[photo.kind] ?? remembered[photo.kind]
            ?? WirelessSizeGuess.typical[photo.kind] ?? 2_000_000
    }
}

// MARK: - Speed while it runs

/// Bytes per second over the recent stretch of a transfer. Time while the app is in the background
/// (or the transfer is paused) does not count, and neither do the bytes that arrived meanwhile.
struct WirelessThroughput: Equatable, Sendable {
    /// The recent stretch the speed is measured over (seconds of running time).
    var window: TimeInterval = 45

    /// Running time and running bytes (both only while not paused).
    private(set) var activeTime: TimeInterval = 0
    private(set) var activeBytes: Double = 0
    /// Running time when the last bytes arrived: a stall at the end (the camera slept or went out of
    /// range before the run gave up) is not part of the speed remembered for next time.
    private(set) var activeTimeAtLastBytes: TimeInterval = 0
    private(set) var isPaused = false
    private var last: (date: Date, bytes: Double)?
    private var samples: [(time: TimeInterval, bytes: Double)] = []

    init() {}

    static func == (lhs: WirelessThroughput, rhs: WirelessThroughput) -> Bool {
        lhs.activeTime == rhs.activeTime && lhs.activeBytes == rhs.activeBytes && lhs.isPaused == rhs.isPaused
    }

    /// Reports the bytes done so far (never less than before).
    mutating func record(bytesDone: Double, at now: Date) {
        guard bytesDone.isFinite else { return }
        guard let previous = last else {
            last = (now, bytesDone)
            samples = [(0, 0)]
            return
        }
        let delta = max(0, bytesDone - previous.bytes)
        if !isPaused {
            activeTime += max(0, now.timeIntervalSince(previous.date))
            activeBytes += delta
            if delta > 0 { activeTimeAtLastBytes = activeTime }
            samples.append((activeTime, activeBytes))
            // Keep one sample older than the window, so the window is always fully covered.
            while samples.count > 2, samples[1].time <= activeTime - window { samples.removeFirst() }
        }
        last = (now, max(previous.bytes, bytesDone))
    }

    /// The app went to the background (or the transfer paused): time stops counting.
    mutating func pause(bytesDone: Double, at now: Date) {
        guard !isPaused else { return }
        record(bytesDone: bytesDone, at: now)
        isPaused = true
    }

    mutating func resume(bytesDone: Double, at now: Date) {
        guard isPaused else { return }
        record(bytesDone: bytesDone, at: now)
        isPaused = false
    }

    /// Bytes per second over the recent window; nil before anything was measured.
    var recentRate: Double? {
        guard let first = samples.first, let latest = samples.last, latest.time > first.time else { return nil }
        let rate = (latest.bytes - first.bytes) / (latest.time - first.time)
        return rate.isFinite ? rate : nil
    }

    /// Bytes per second over the whole run up to the last bytes (what is remembered for next time).
    var overallRate: Double? {
        guard activeTimeAtLastBytes > 0, activeBytes > 0 else { return nil }
        return activeBytes / activeTimeAtLastBytes
    }
}

// MARK: - Time left while it runs

/// Time left of one Wi-Fi download, by bytes: the speed over the recent window times the bytes still
/// to come (listed sizes, or guesses learned as files arrive). "Estimating…" only for the first few
/// seconds of running time, then one rounded figure that counts down and changes only when the new
/// figure is clearly different (the wording is `TimeEstimate`'s).
struct WirelessDownloadEstimate: Equatable, Sendable {
    /// Running time before the first figure.
    var firstFigureAfter: TimeInterval = 8

    private(set) var throughput = WirelessThroughput()
    private(set) var sizes: WirelessSizeGuess
    /// The files still to finish, by id (kind and listed size).
    private var waiting: [String: RemotePhoto] = [:]
    /// Progress of files under way (0...1), by id.
    private var partial: [String: Double] = [:]
    /// Bytes of finished files (actual sizes).
    private(set) var finishedBytes: Double = 0
    private(set) var shownSeconds: TimeInterval?
    private var lastUpdate: Date?

    init(files: [RemotePhoto], listed: [RemotePhoto], remembered: [FileKind: Double] = [:]) {
        sizes = WirelessSizeGuess(listed: listed, remembered: remembered)
        for file in files { waiting[file.id] = file }
    }

    /// Bytes done so far (finished files plus the part of the files under way).
    var bytesDone: Double {
        finishedBytes + partial.reduce(0) { sum, entry in
            sum + (waiting[entry.key].map { sizes.size(of: $0) * min(1, max(0, entry.value)) } ?? 0)
        }
    }

    /// Bytes still to come.
    var bytesLeft: Double {
        waiting.values.reduce(0) { sum, file in
            sum + sizes.size(of: file) * (1 - min(1, max(0, partial[file.id] ?? 0)))
        }
    }

    mutating func progress(file id: String, fraction: Double, at now: Date) {
        guard waiting[id] != nil, fraction.isFinite else { return }
        partial[id] = max(partial[id] ?? 0, fraction)
        tick(at: now)
    }

    /// A file arrived whole (`bytes`: its size on disk).
    mutating func finished(file id: String, bytes: Double, at now: Date) {
        guard let file = waiting.removeValue(forKey: id) else { return }
        partial[id] = nil
        let actual = bytes > 0 ? bytes : sizes.size(of: file)
        finishedBytes += actual
        if bytes > 0 { sizes.learn(kind: file.kind, bytes: bytes) }
        tick(at: now)
    }

    /// Files that will not come in this run (failed or stopped): no longer counted as still to come.
    mutating func dropped(files ids: [String], at now: Date) {
        for id in ids where waiting[id] != nil {
            // The part already received was real traffic: it stays counted in the speed.
            if let file = waiting[id], let part = partial[id] { finishedBytes += sizes.size(of: file) * min(1, max(0, part)) }
            waiting[id] = nil
            partial[id] = nil
        }
        tick(at: now)
    }

    mutating func pause(at now: Date) {
        throughput.pause(bytesDone: bytesDone, at: now)
        lastUpdate = now
    }

    mutating func resume(at now: Date) {
        throughput.resume(bytesDone: bytesDone, at: now)
        lastUpdate = now
    }

    /// Recomputes the figure (also call it now and then without progress, so a stall shows).
    mutating func tick(at now: Date) {
        throughput.record(bytesDone: bytesDone, at: now)
        let elapsed = lastUpdate.map { max(0, now.timeIntervalSince($0)) } ?? 0
        lastUpdate = now
        if throughput.isPaused { return }
        guard throughput.activeTime >= firstFigureAfter, let rate = throughput.recentRate, rate > 0 else {
            // Nothing arrived over the whole window: keep the figure as it is (no false countdown).
            return
        }
        let fresh = bytesLeft / rate
        if let shown = shownSeconds {
            let counted = max(0, shown - elapsed)
            shownSeconds = abs(counted - fresh) > max(20, fresh * 0.15) ? fresh : counted
        } else {
            shownSeconds = fresh
        }
    }

    /// "Estimating…" or "About 12 min left".
    var text: String {
        guard let shownSeconds else { return "Estimating\u{2026}" }
        return TimeEstimate.text(seconds: shownSeconds)
    }

    /// The speed measured in this run, once there is enough to go on.
    var measuredRate: Double? {
        guard throughput.activeTimeAtLastBytes >= firstFigureAfter else { return nil }
        return throughput.overallRate
    }
}

// MARK: - Before it starts

/// What the bottom bar says before Import: size and rough time, and what JPEG only would take.
enum WirelessImportPlanText {
    /// Used before any speed was measured for this camera model: slow on purpose (a busy 2.4 GHz
    /// camera hotspot), so the first guess is on the long side.
    static let defaultBytesPerSecond: Double = 3_000_000

    struct Cost: Equatable, Sendable {
        var files: Int
        /// Photos as Import counts them (a RAW+JPEG pair is one photo; a video is one item).
        var photos: Int = 0
        var pairs: Int = 0
        var videos: Int = 0
        var bytes: Double
        /// Some sizes are guesses (the camera did not list them).
        var sizeIsGuess: Bool
        var seconds: TimeInterval
    }

    static func cost(of files: [RemotePhoto], sizes: WirelessSizeGuess, bytesPerSecond: Double) -> Cost {
        let bytes = files.reduce(0) { $0 + sizes.size(of: $1) }
        let rate = bytesPerSecond > 0 ? bytesPerSecond : defaultBytesPerSecond
        let units = WirelessUnit.group(files)
        return Cost(files: files.count, photos: units.count, pairs: units.filter { $0.raw != nil }.count,
                    videos: units.filter(\.isVideo).count,
                    bytes: bytes, sizeIsGuess: files.contains(where: sizes.isGuess), seconds: bytes / rate)
    }

    /// "218 photos (RAW + JPEG) · 9.8 GB · about 25 min" ("about 9.8 GB" when sizes are guessed).
    static func line(_ cost: Cost) -> String? {
        guard cost.files > 0 else { return nil }
        return "\(WirelessPhotoCount.phrase(photos: cost.photos, pairs: cost.pairs, videos: cost.videos)) \u{00B7} \(cost.sizeIsGuess ? "about " : "")\(size(cost.bytes)) \u{00B7} \(time(cost.seconds))"
    }

    /// "about 25 min", "under a minute".
    static func time(_ seconds: TimeInterval) -> String {
        seconds < 60 ? "under a minute" : "about \(TimeEstimate.duration(seconds: seconds))"
    }

    /// The JPEGs of `files` (what the JPEG filter would import), only when `files` holds at least one
    /// RAW+JPEG pair and JPEG only is really smaller.
    static func jpegOnly(of files: [RemotePhoto]) -> [RemotePhoto]? {
        let units = WirelessUnit.group(files)
        guard units.contains(where: { $0.raw != nil }) else { return nil }
        let jpegs = files.filter { $0.kind == .jpeg }
        return jpegs.count < files.count ? jpegs : nil
    }

    /// "JPEG only: 2.1 GB · about 5 min. RAWs stay on the camera." (nil when it would not be smaller).
    static func jpegOnlyLine(all: Cost, jpegOnly: Cost) -> String? {
        guard jpegOnly.files > 0, jpegOnly.bytes < all.bytes else { return nil }
        // Under the JPEG filter the videos stay on the camera too: say so, or the time saved looks like
        // the RAWs' alone.
        let staying = all.videos > 0 ? "RAWs and videos stay" : "RAWs stay"
        return "JPEG only: \(jpegOnly.sizeIsGuess ? "about " : "")\(size(jpegOnly.bytes)) \u{00B7} \(time(jpegOnly.seconds)). \(staying) on the camera."
    }

    /// While the filter limits what Import takes: "Only JPEG files are imported. 218 other new files
    /// stay on the camera."
    static func limitedLine(kind: FileKind, left: Int) -> String? {
        guard left > 0 else { return nil }
        let what: String
        switch kind {
        case .jpeg: what = "JPEG files"
        case .raw: what = "RAW files"
        case .video: what = "videos"
        case .other: what = "these files"
        }
        let others = left == 1 ? "1 other new file stays" : "\(left.formatted()) other new files stay"
        return "Only \(what) are imported. \(others) on the camera."
    }

    /// "9.8 GB", "640 MB", "12 MB" (decimal units, as Files and Settings show them).
    static func size(_ bytes: Double) -> String {
        let gb = bytes / 1_000_000_000
        if gb >= 100 { return "\(Int(gb.rounded())) GB" }
        if gb >= 1 { return String(format: "%.1f GB", locale: Locale(identifier: "en_US_POSIX"), gb) }
        let mb = max(1, (bytes / 1_000_000).rounded())
        return "\(Int(mb)) MB"
    }
}

// MARK: - Counting photos

/// The camera page counts photos, not files: a RAW+JPEG pair is one photo (as it goes to Photos).
enum WirelessPhotoCount {
    static func photos(_ files: [RemotePhoto]) -> Int { WirelessUnit.group(files).count }

    /// "218 photos (RAW + JPEG)", "218 photos (150 RAW + JPEG)", "12 photos"; "items" when videos
    /// are among them.
    static func phrase(photos: Int, pairs: Int, videos: Int) -> String {
        let head = videos > 0 ? PhotosWording.items(photos) : PhotosWording.photos(photos)
        if pairs == 0 { return head }
        return pairs == photos ? "\(head) (RAW + JPEG)" : "\(head) (\(pairs) RAW + JPEG)"
    }

    /// "Import 218", or under a kind filter "Import 218 JPEGs" ("Download" when the files stay in
    /// this app).
    static func buttonTitle(verb: String, count: Int, kind: FileKind?) -> String {
        guard count > 0 else { return verb }
        guard let kind else { return "\(verb) \(count)" }
        let noun: String
        switch kind {
        case .jpeg: noun = count == 1 ? "JPEG" : "JPEGs"
        case .raw: noun = count == 1 ? "RAW" : "RAWs"
        case .video: noun = count == 1 ? "Video" : "Videos"
        case .other: noun = count == 1 ? "File" : "Files"
        }
        return "\(verb) \(count) \(noun)"
    }

    /// The progress total of one Import: fixed for the whole import, also across a pause in the
    /// background (the continued run adds to the photos done, never restarts the count).
    struct Progress: Equatable, Sendable {
        private(set) var total = 0
        private(set) var done = 0

        /// A new Import of `photos`; `continuing` keeps the total and the photos done of the paused one.
        mutating func start(photos: Int, continuing: Bool) {
            if continuing && total > 0 {
                total = max(total, done + photos)
            } else {
                total = photos
                done = 0
            }
        }

        mutating func finishedOne() { done = min(total, done + 1) }
    }
}

// MARK: - Remembered speed

/// The last measured speed and file sizes per camera model (plain numbers only, nothing that
/// identifies a camera or a network), so the first estimate of a new session is not a blind guess.
struct WirelessSpeedMemory {
    var defaults: UserDefaults = .standard

    private func key(_ camera: CameraModel, _ what: String) -> String { "wirelessEstimate.\(camera.rawValue).\(what)" }

    func bytesPerSecond(_ camera: CameraModel) -> Double? {
        let value = defaults.double(forKey: key(camera, "bytesPerSecond"))
        return value > 0 ? value : nil
    }

    func sizes(_ camera: CameraModel) -> [FileKind: Double] {
        var result: [FileKind: Double] = [:]
        for kind in FileKind.allCases {
            let value = defaults.double(forKey: key(camera, "size.\(kind.rawValue)"))
            if value > 0 { result[kind] = value }
        }
        return result
    }

    func remember(_ camera: CameraModel, bytesPerSecond: Double?, sizes: [FileKind: Double]) {
        if let bytesPerSecond, bytesPerSecond > 0, bytesPerSecond.isFinite {
            defaults.set(bytesPerSecond, forKey: key(camera, "bytesPerSecond"))
        }
        for (kind, size) in sizes where size > 0 && size.isFinite {
            defaults.set(size, forKey: key(camera, "size.\(kind.rawValue)"))
        }
    }
}
