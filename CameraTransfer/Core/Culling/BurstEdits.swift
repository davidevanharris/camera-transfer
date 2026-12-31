import Foundation

/// Manual burst corrections, applied on top of automatic grouping. Stored by frame identity, so they
/// survive regrouping as analysis arrives and re-opening the card.
struct BurstEdits: Codable, Equatable, Sendable {
    /// Frames whose burst must be joined to the burst before it (the frame starts a burst automatically).
    var joinBefore: Set<CullContentID> = []
    /// Frames that must start a new burst.
    var breakBefore: Set<CullContentID> = []
    /// Bursts (by first frame) the user marked as a focus stack / as a normal burst.
    var forceStack: Set<CullContentID> = []
    var forceNormal: Set<CullContentID> = []
    /// Per focus stack (by first frame): keep all, or result + best source.
    var stackOptions: [CullContentID: FocusStackOption] = [:]
    /// Frames whose blur the user marked as intentional (no blur-based rejection).
    var intentionalBlur: Set<CullContentID> = []
    /// "Treat as" per group (by first frame): the subject kind you chose instead of the detected one.
    var subjectKinds: [CullContentID: SubjectKind] = [:]
    /// Stack options and "Treat as" kinds this build does not know (written by a newer one): kept as written and
    /// written back untouched, so opening the file in an older build never drops them. A choice made here for the
    /// same group replaces them.
    var unknownStackOptions: [CullContentID: String] = [:]
    var unknownSubjectKinds: [CullContentID: String] = [:]
    /// The file format this build writes. A file of a later format is read but never written over
    /// (`CullBurstEditStore`): it may hold things this build cannot keep.
    static let formatVersion = 1
    /// The format of the file these edits were read from (1 for files written before it was recorded).
    var fileVersion = BurstEdits.formatVersion

    /// Grouping is untouched (stack choices do not change grouping).
    var isEmpty: Bool { joinBefore.isEmpty && breakBefore.isEmpty }

    init() {}

    private enum CodingKeys: String, CodingKey {
        case joinBefore, breakBefore, forceStack, forceNormal, stackOptions, intentionalBlur, subjectKinds, version
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        joinBefore = try container.decodeIfPresent(Set<CullContentID>.self, forKey: .joinBefore) ?? []
        breakBefore = try container.decodeIfPresent(Set<CullContentID>.self, forKey: .breakBefore) ?? []
        forceStack = try container.decodeIfPresent(Set<CullContentID>.self, forKey: .forceStack) ?? []
        forceNormal = try container.decodeIfPresent(Set<CullContentID>.self, forKey: .forceNormal) ?? []
        // Values are read as text, so one case a newer build added never fails the whole file (it used to: the
        // file then read as empty and the next save wiped every merge, split and stack mark).
        let options = try container.decodeIfPresent([CullContentID: String].self, forKey: .stackOptions) ?? [:]
        for (id, raw) in options {
            if let option = FocusStackOption(rawValue: raw) { stackOptions[id] = option } else { unknownStackOptions[id] = raw }
        }
        intentionalBlur = try container.decodeIfPresent(Set<CullContentID>.self, forKey: .intentionalBlur) ?? []
        let kinds = (try? container.decodeIfPresent([CullContentID: String].self, forKey: .subjectKinds)) ?? [:]
        for (id, raw) in kinds {
            if let kind = SubjectKind(rawValue: raw) { subjectKinds[id] = kind } else { unknownSubjectKinds[id] = raw }
        }
        fileVersion = (try? container.decodeIfPresent(Int.self, forKey: .version)) ?? 1
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(joinBefore, forKey: .joinBefore)
        try container.encode(breakBefore, forKey: .breakBefore)
        try container.encode(forceStack, forKey: .forceStack)
        try container.encode(forceNormal, forKey: .forceNormal)
        var options = unknownStackOptions
        for (id, option) in stackOptions { options[id] = option.rawValue }
        try container.encode(options, forKey: .stackOptions)
        try container.encode(intentionalBlur, forKey: .intentionalBlur)
        var kinds = unknownSubjectKinds
        for (id, kind) in subjectKinds { kinds[id] = kind.rawValue }
        try container.encode(kinds, forKey: .subjectKinds)
        try container.encode(max(fileVersion, Self.formatVersion), forKey: .version)
    }

    // Per-group choices (Treat as, stack or normal, stack option) are stored under the frame that was the
    // group's first when the choice was made. A regroup can move that frame inside a group: analysis arriving
    // joins an earlier frame to it, a merge puts it after another group's frames, the frame before it is
    // deleted. So a group's choice is the one stored under its earliest frame that has one, and setting a
    // choice clears what any of its frames carried.

    /// The earliest of `frames` that `has` a choice.
    private static func key(in frames: [CullContentID], where has: (CullContentID) -> Bool) -> CullContentID? {
        frames.first(where: has)
    }

    /// "Treat as" for the group made of `frames`.
    func subjectKind(for frames: [CullContentID]) -> SubjectKind? {
        Self.key(in: frames) { subjectKinds[$0] != nil }.flatMap { subjectKinds[$0] }
    }

    /// Focus stack (`true`), normal burst (`false`) or automatic (nil) for the group made of `frames`.
    func stackChoice(for frames: [CullContentID]) -> Bool? {
        guard let key = Self.key(in: frames, where: { forceStack.contains($0) || forceNormal.contains($0) }) else { return nil }
        return forceStack.contains(key)
    }

    /// The stack option chosen for the group made of `frames`.
    func stackOption(for frames: [CullContentID]) -> FocusStackOption? {
        Self.key(in: frames) { stackOptions[$0] != nil }.flatMap { stackOptions[$0] }
    }

    mutating func setSubjectKind(_ kind: SubjectKind?, for frames: [CullContentID]) {
        for id in frames {
            subjectKinds[id] = nil
            unknownSubjectKinds[id] = nil
        }
        if let first = frames.first { subjectKinds[first] = kind }
    }

    mutating func setStack(_ value: Bool?, for frames: [CullContentID]) {
        for id in frames.dropFirst() {
            forceStack.remove(id)
            forceNormal.remove(id)
        }
        if let first = frames.first { setStack(value, for: first) }
    }

    mutating func setStackOption(_ option: FocusStackOption?, for frames: [CullContentID]) {
        for id in frames {
            stackOptions[id] = nil
            unknownStackOptions[id] = nil
        }
        if let first = frames.first { stackOptions[first] = option }
    }

    /// Marks a burst as a focus stack (`true`), a normal burst (`false`) or automatic (nil).
    mutating func setStack(_ value: Bool?, for burst: CullContentID) {
        forceStack.remove(burst)
        forceNormal.remove(burst)
        switch value {
        case true?: forceStack.insert(burst)
        case false?: forceNormal.insert(burst)
        case nil: break
        }
    }
}

/// Pure merge / split logic.
enum BurstEditor {
    /// Applies `edits` to bursts in list order: joins first, then splits.
    static func apply(_ bursts: [Burst], edits: BurstEdits) -> [Burst] {
        guard !edits.isEmpty else { return bursts }
        var joined: [Burst] = []
        for burst in bursts {
            if var last = joined.last, edits.joinBefore.contains(burst.id), !edits.breakBefore.contains(burst.id) {
                last.frameIDs.append(contentsOf: burst.frameIDs)
                joined[joined.count - 1] = last
            } else {
                joined.append(burst)
            }
        }
        var result: [Burst] = []
        for burst in joined {
            var current: [CullContentID] = []
            var start = burst.startTime
            for (index, id) in burst.frameIDs.enumerated() {
                if index > 0, edits.breakBefore.contains(id), !current.isEmpty {
                    result.append(Burst(frameIDs: current, startTime: start, cameraKey: burst.cameraKey, kind: burst.kind))
                    current = []
                    start = nil
                }
                current.append(id)
            }
            if !current.isEmpty {
                result.append(Burst(frameIDs: current, startTime: start ?? burst.startTime, cameraKey: burst.cameraKey, kind: burst.kind))
            }
        }
        return result
    }

    /// Joins `burst` to the burst before it.
    static func mergeWithPrevious(_ burst: Burst, edits: BurstEdits) -> BurstEdits {
        var edits = edits
        edits.breakBefore.remove(burst.id)
        edits.joinBefore.insert(burst.id)
        return edits
    }

    /// Starts a new burst at `frame` (no effect on a burst's first frame).
    static func split(before frame: CullContentID, in burst: Burst, edits: BurstEdits) -> BurstEdits {
        guard burst.frameIDs.first != frame, burst.frameIDs.contains(frame) else { return edits }
        var edits = edits
        edits.joinBefore.remove(frame)
        edits.breakBefore.insert(frame)
        return edits
    }

    /// Removes every manual edit touching the frames of `burst` (back to automatic grouping).
    static func reset(_ burst: Burst, edits: BurstEdits) -> BurstEdits {
        var edits = edits
        for id in burst.frameIDs {
            edits.joinBefore.remove(id)
            edits.breakBefore.remove(id)
        }
        return edits
    }
}

/// Undo / redo history. Pure; `Entry` describes how to go both ways.
struct CullUndoStack<Entry> {
    private(set) var undoEntries: [Entry] = []
    private(set) var redoEntries: [Entry] = []
    /// A number per recorded change (same order as the entries), so an Undo offer can be bound to
    /// exactly one change.
    private(set) var undoIDs: [Int] = []
    private(set) var redoIDs: [Int] = []
    private var nextID = 1
    var limit = 200

    /// The change an Undo would reverse now.
    var topID: Int? { undoIDs.last }

    /// Whether the change is still done (not undone, not dropped).
    func isDone(_ id: Int) -> Bool { undoIDs.contains(id) }

    var canUndo: Bool { !undoEntries.isEmpty }
    var canRedo: Bool { !redoEntries.isEmpty }

    /// Records a new change (clears the redo history).
    @discardableResult
    mutating func record(_ entry: Entry) -> Int {
        let id = nextID
        nextID += 1
        undoEntries.append(entry)
        undoIDs.append(id)
        if undoEntries.count > limit {
            undoEntries.removeFirst(undoEntries.count - limit)
            undoIDs.removeFirst(undoIDs.count - limit)
        }
        redoEntries.removeAll()
        redoIDs.removeAll()
        return id
    }

    /// The change to undo; it moves to the redo history.
    mutating func undo() -> Entry? {
        guard let entry = undoEntries.popLast() else { return nil }
        redoEntries.append(entry)
        if let id = undoIDs.popLast() { redoIDs.append(id) }
        return entry
    }

    /// The change to redo; it moves back to the undo history.
    mutating func redo() -> Entry? {
        guard let entry = redoEntries.popLast() else { return nil }
        undoEntries.append(entry)
        if let id = redoIDs.popLast() { undoIDs.append(id) }
        return entry
    }

    mutating func clear() {
        undoEntries.removeAll()
        redoEntries.removeAll()
        undoIDs.removeAll()
        redoIDs.removeAll()
    }
}

/// One undoable culling change.
enum CullEdit: Equatable, Sendable {
    /// Decisions before and after (`.undecided` for none).
    case decisions(before: [CullContentID: CullDecision], after: [CullContentID: CullDecision])
    case bursts(before: BurstEdits, after: BurstEdits)
    /// Hearts (and the keeps they implied), undone together.
    case favorites(CullFavoritePlanner.Change)
    /// Star ratings before and after (0 for none).
    case ratings(before: [CullContentID: Int], after: [CullContentID: Int])

    var label: String {
        switch self {
        case .decisions(_, let after):
            return after.count == 1 ? "Decision" : "\(after.count) decisions"
        case .bursts:
            return "Burst change"
        case .favorites(let change):
            let count = change.favoritesAfter.count
            if count == 0 { return "Keep" }
            let on = change.favoritesAfter.values.allSatisfy { $0 }
            return (on ? "Favorite" : "Remove favorite") + (count == 1 ? "" : " (\(count))")
        case .ratings:
            return "Rating"
        }
    }
}

/// Manual burst edits on disk (Application Support/Culling/burst-edits.json).
final class CullBurstEditStore: @unchecked Sendable {
    static let shared = CullBurstEditStore()

    let fileURL: URL
    private let lock = NSLock()
    private var cached: BurstEdits?

    init(directory: URL? = nil) {
        let base = directory ?? CullStorage.directory
        fileURL = base.appendingPathComponent("burst-edits.json")
    }

    /// The file is never written: it is of a later format, or could not be read (the phone locked since it
    /// started, a read error). Edits made meanwhile stay in memory for this run.
    private(set) var writesHeld = false

    var edits: BurstEdits {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        var loaded = BurstEdits()
        writesHeld = false
        switch ChangeLog.readSnapshot(fileURL) {
        case .data(let data):
            if let decoded = try? JSONDecoder().decode(BurstEdits.self, from: data) {
                loaded = decoded
                // Written by a newer build: read, but never saved over (it may hold what this build drops).
                if decoded.fileVersion > BurstEdits.formatVersion { writesHeld = true }
            } else {
                // Damaged: set aside for inspection, never silently replaced by an empty list.
                let aside = fileURL.deletingLastPathComponent()
                    .appendingPathComponent("burst-edits.unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: fileURL, to: aside)
            }
        case .unreadable:
            // Left as it is and read again next time (nothing cached).
            writesHeld = true
            return loaded
        case .missing:
            break
        }
        cached = loaded
        return loaded
    }

    func save(_ edits: BurstEdits) {
        lock.lock()
        cached = edits
        let held = writesHeld
        lock.unlock()
        guard !held else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(edits).write(to: fileURL, options: .atomic)
        } catch {
            // Kept in memory; written with the next change.
        }
    }

    func clear() {
        save(BurstEdits())
    }
}
