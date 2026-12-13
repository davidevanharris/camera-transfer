import Foundation

/// Manual burst corrections, applied on top of automatic grouping. Stored by frame identity, so they
/// survive regrouping as analysis arrives and re-opening the card.
struct BurstEdits: Codable, Equatable, Sendable {
    /// Frames whose burst must be joined to the burst before it (the frame starts a burst automatically).
    var joinBefore: Set<CullContentID> = []
    /// Frames that must start a new burst.
    var breakBefore: Set<CullContentID> = []

    var isEmpty: Bool { joinBefore.isEmpty && breakBefore.isEmpty }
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
                    result.append(Burst(frameIDs: current, startTime: start, cameraKey: burst.cameraKey))
                    current = []
                    start = nil
                }
                current.append(id)
            }
            if !current.isEmpty {
                result.append(Burst(frameIDs: current, startTime: start ?? burst.startTime, cameraKey: burst.cameraKey))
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
    var limit = 200

    var canUndo: Bool { !undoEntries.isEmpty }
    var canRedo: Bool { !redoEntries.isEmpty }

    /// Records a new change (clears the redo history).
    mutating func record(_ entry: Entry) {
        undoEntries.append(entry)
        if undoEntries.count > limit { undoEntries.removeFirst(undoEntries.count - limit) }
        redoEntries.removeAll()
    }

    /// The change to undo; it moves to the redo history.
    mutating func undo() -> Entry? {
        guard let entry = undoEntries.popLast() else { return nil }
        redoEntries.append(entry)
        return entry
    }

    /// The change to redo; it moves back to the undo history.
    mutating func redo() -> Entry? {
        guard let entry = redoEntries.popLast() else { return nil }
        undoEntries.append(entry)
        return entry
    }

    mutating func clear() {
        undoEntries.removeAll()
        redoEntries.removeAll()
    }
}

/// One undoable culling change.
enum CullEdit: Equatable, Sendable {
    /// Decisions before and after (`.undecided` for none).
    case decisions(before: [CullContentID: CullDecision], after: [CullContentID: CullDecision])
    case bursts(before: BurstEdits, after: BurstEdits)

    var label: String {
        switch self {
        case .decisions(_, let after):
            return after.count == 1 ? "Decision" : "\(after.count) decisions"
        case .bursts:
            return "Burst change"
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

    var edits: BurstEdits {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let loaded = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode(BurstEdits.self, from: $0) } ?? BurstEdits()
        cached = loaded
        return loaded
    }

    func save(_ edits: BurstEdits) {
        lock.lock()
        cached = edits
        lock.unlock()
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
