import Foundation

/// Keeps the profile on disk (Application Support/Learn): the Photos part, which grows a batch at a
/// time, and the part from files kept in this app, which is read again in full each time (those files
/// come and go). Also a list of short fingerprints of the Photos items already read, so none is counted
/// twice. No file names, dates or settings of single photos are stored, only the counts.
final class LearnStore: @unchecked Sendable {
    static let shared = LearnStore()

    struct State: Codable, Equatable, Sendable {
        var photos = LearnProfile()
        var files = LearnProfile()
        /// Photos items in the library when last counted (for "1,200 of 8,000 read").
        var libraryPhotoCount = 0
        var lastScan: Date?
    }

    let directory: URL
    private let lock = NSLock()
    private var state: State?
    private var seen: Set<UInt64>?

    init(directory: URL? = nil) {
        self.directory = directory ?? LearnStorage.directory
    }

    private var stateURL: URL { directory.appendingPathComponent("profile.json") }
    private var seenURL: URL { directory.appendingPathComponent("read-photos.bin") }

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
        var data = Data(capacity: current.count * 8)
        for value in current {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: seenURL, options: .atomic)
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
        try? FileManager.default.removeItem(at: stateURL)
        try? FileManager.default.removeItem(at: seenURL)
    }

    private func loadStateLocked() -> State {
        if let state { return state }
        var loaded = (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
        if loaded.photos.version != LearnProfile.currentVersion {
            // A profile of another format: read everything again (fingerprints included).
            loaded = State()
            seen = []
            try? FileManager.default.removeItem(at: seenURL)
        }
        state = loaded
        return loaded
    }

    private func loadSeenLocked() -> Set<UInt64> {
        if let seen { return seen }
        var result = Set<UInt64>()
        if let data = try? Data(contentsOf: seenURL) {
            let count = data.count / 8
            result.reserveCapacity(count)
            data.withUnsafeBytes { raw in
                for index in 0..<count {
                    let value = raw.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self)
                    result.insert(UInt64(littleEndian: value))
                }
            }
        }
        seen = result
        return result
    }
}
