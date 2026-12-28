import Foundation

/// Keeps the profile on disk (Application Support/Learn): the Photos part, which grows a batch at a
/// time, and the part from files kept in this app, which is read again in full each time (those files
/// come and go). Also a list of short fingerprints of the Photos items already read, so none is counted
/// twice, and of the shots counted (a RAW and its JPEG read in different batches count once). No file
/// names, dates or settings of single photos are stored, only the counts and those fingerprints.
final class LearnStore: @unchecked Sendable {
    static let shared = LearnStore()

    struct State: Codable, Equatable, Sendable {
        var photos = LearnProfile()
        var files = LearnProfile()
        /// Photos items in the library when last counted (for "1,200 of 8,000 read").
        var libraryPhotoCount = 0
        var lastScan: Date?
        /// Photos items not read yet, as the last read counted them (nil: not counted yet). The read list keeps
        /// photos deleted since, so the library count less it is no measure.
        var unreadPhotos: Int?
    }

    let directory: URL
    private let lock = NSLock()
    private var state: State?
    private var seen: Set<UInt64>?
    private var counted: (order: [UInt64], set: Set<UInt64>)?

    init(directory: URL? = nil) {
        self.directory = directory ?? LearnStorage.directory
    }

    private var stateURL: URL { directory.appendingPathComponent("profile.json") }
    private var seenURL: URL { directory.appendingPathComponent("read-photos.bin") }
    private var countedURL: URL { directory.appendingPathComponent("counted-shots.bin") }

    func load() -> State {
        lock.lock()
        defer { lock.unlock() }
        return loadStateLocked()
    }

    /// The Photos part and the files part together.
    func profile() -> LearnProfile {
        let state = load()
        return state.photos.merged(with: state.files)
    }

    func update(_ change: (inout State) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var current = loadStateLocked()
        change(&current)
        state = current
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(current) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    // MARK: Read photos

    /// FNV-1a 64-bit of a Photos local identifier.
    static func fingerprint(_ identifier: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in identifier.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    func hasRead(_ identifier: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return loadSeenLocked().contains(Self.fingerprint(identifier))
    }

    func markRead(_ identifiers: [String]) {
        guard !identifiers.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var current = loadSeenLocked()
        for identifier in identifiers { current.insert(Self.fingerprint(identifier)) }
        seen = current
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? Self.encode(Array(current)).write(to: seenURL, options: .atomic)
    }

    /// One chunk of a read, kept as one step under one lock: the items are marked read and the shots counted
    /// before the profile is written. If the app stops between the writes, the chunk is never counted twice
    /// (at worst it is left out of the counts).
    func commit(read identifiers: [String], countedShots: [UInt64], change: (inout State) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var current = loadStateLocked()
        if !identifiers.isEmpty {
            var read = loadSeenLocked()
            for identifier in identifiers { read.insert(Self.fingerprint(identifier)) }
            seen = read
            try? Self.encode(Array(read)).write(to: seenURL, options: .atomic)
        }
        if !countedShots.isEmpty { markCountedShotsLocked(countedShots) }
        change(&current)
        state = current
        if let data = try? JSONEncoder().encode(current) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    // MARK: Counted shots

    /// The newest shot fingerprints kept; older ones are forgotten (their other half is long read).
    static let countedShotLimit = 20_000

    func hasCountedShot(_ key: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return loadCountedLocked().set.contains(key)
    }

    func markCountedShots(_ keys: [UInt64]) {
        guard !keys.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        markCountedShotsLocked(keys)
    }

    private func markCountedShotsLocked(_ keys: [UInt64]) {
        var current = loadCountedLocked()
        for key in keys where current.set.insert(key).inserted { current.order.append(key) }
        if current.order.count > Self.countedShotLimit {
            let dropped = current.order.prefix(current.order.count - Self.countedShotLimit)
            current.set.subtract(dropped)
            current.order.removeFirst(dropped.count)
        }
        counted = current
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? Self.encode(current.order).write(to: countedURL, options: .atomic)
    }

    var countedShotCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return loadCountedLocked().order.count
    }

    var readCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return loadSeenLocked().count
    }

    /// Forget everything Learn has read (the profile starts again from nothing). Manuals and tip feedback stay.
    func reset() {
        lock.lock()
        defer { lock.unlock() }
        state = State()
        seen = []
        counted = ([], [])
        try? FileManager.default.removeItem(at: stateURL)
        try? FileManager.default.removeItem(at: seenURL)
        try? FileManager.default.removeItem(at: countedURL)
    }

    private func loadStateLocked() -> State {
        if let state { return state }
        let data = try? Data(contentsOf: stateURL)
        let decoded = data.flatMap { try? JSONDecoder().decode(State.self, from: $0) }
        var loaded = decoded ?? State()
        // A profile that exists but cannot be read is started again too: keeping the "already read" list
        // with an empty profile would leave the profile empty for good.
        if loaded.photos.version != LearnProfile.currentVersion || (data != nil && decoded == nil) {
            // A profile of another format: read everything again (fingerprints included).
            loaded = State()
            seen = []
            counted = ([], [])
            try? FileManager.default.removeItem(at: seenURL)
            try? FileManager.default.removeItem(at: countedURL)
        }
        state = loaded
        return loaded
    }

    private func loadSeenLocked() -> Set<UInt64> {
        _ = loadStateLocked()   // a profile of another format clears these too
        if let seen { return seen }
        let result = Set(Self.decode(try? Data(contentsOf: seenURL)))
        seen = result
        return result
    }

    private func loadCountedLocked() -> (order: [UInt64], set: Set<UInt64>) {
        _ = loadStateLocked()   // a profile of another format clears these too
        if let counted { return counted }
        let order = Self.decode(try? Data(contentsOf: countedURL))
        let result = (order: order, set: Set(order))
        counted = result
        return result
    }

    private static func encode(_ values: [UInt64]) -> Data {
        var data = Data(capacity: values.count * 8)
        for value in values {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        return data
    }

    private static func decode(_ data: Data?) -> [UInt64] {
        guard let data else { return [] }
        let count = data.count / 8
        var result: [UInt64] = []
        result.reserveCapacity(count)
        data.withUnsafeBytes { raw in
            for index in 0..<count {
                result.append(UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self)))
            }
        }
        return result
    }
}
