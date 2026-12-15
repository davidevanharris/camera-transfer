import Foundation

/// Transcripts on disk: Application Support/StoryTranscripts, one small JSON file per video and
/// language, excluded from device backups so the text stays on this device. "Delete Transcripts"
/// removes the folder.
final class StoryTranscriptStore: @unchecked Sendable {
    static let shared = StoryTranscriptStore()
    let directory: URL
    private let lock = NSLock()

    init(directory: URL? = nil) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.directory = directory ?? base.appendingPathComponent("StoryTranscripts", isDirectory: true)
    }

    static func key(video: String, locale: String) -> String { video + "|" + locale }

    private func prepare() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    private func url(_ key: String) -> URL {
        directory.appendingPathComponent(BestVideoCache.fileName(key))
    }

    func transcript(video: String, locale: String) -> StoryTranscript? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: url(Self.key(video: video, locale: locale))),
              let transcript = try? JSONDecoder().decode(StoryTranscript.self, from: data),
              transcript.version == StoryTranscript.currentVersion else { return nil }
        return transcript
    }

    func store(_ transcript: StoryTranscript, locale: String) {
        lock.lock()
        defer { lock.unlock() }
        prepare()
        guard let data = try? JSONEncoder().encode(transcript) else { return }
        try? data.write(to: url(Self.key(video: transcript.key, locale: locale)), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Every cached transcript (for topic overlap in suggestions).
    func all() -> [StoryTranscript] {
        lock.lock()
        defer { lock.unlock() }
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { try? JSONDecoder().decode(StoryTranscript.self, from: Data(contentsOf: $0)) }
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0.hasSuffix(".json") }.count
    }

    /// Removes every transcript (never anything else).
    func deleteAll() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: directory)
    }
}
