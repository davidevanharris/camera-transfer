import Foundation

/// Edits made by hand in the Story editor. They change the working version at once and are undoable.
/// (A story is also structured for a later hand-off to the app's general video editor: each moment is a
/// source video id plus a time range, in order.)
enum StoryHandEdit: Hashable, Sendable {
    /// New start and end of a moment, in its source video.
    case trim(id: Int, start: Double, end: Double)
    /// One place earlier (-1) or later (+1).
    case move(id: Int, by: Int)
    /// Drag in the list: from and to as in Array.move(fromOffsets:toOffset:).
    case moveTo(from: Int, to: Int)
    case remove(id: Int)
    case restore(id: Int)
}

enum StoryHandEditor {
    /// Shortest moment that can be trimmed to.
    static let minimum = 1.0

    /// Applies one hand edit. nil when it is not possible (a moment would overlap another from the same
    /// video, become shorter than 1 s, or move past the ends); the editor then gives an error haptic.
    /// Trims never end inside a word: they move to the nearest pause between words.
    static func apply(_ edit: StoryHandEdit, to plan: StoryPlan, words: [String: [StoryWord]],
                      durations: [String: Double]) -> StoryPlan? {
        var plan = plan
        switch edit {
        case .trim(let id, let start, let end):
            guard let index = plan.items.firstIndex(where: { $0.candidateID == id }) else { return nil }
            let item = plan.items[index]
            let duration = durations[item.videoID] ?? max(end, item.range.end)
            let spoken = words[item.videoID] ?? []
            var lo = max(0, min(start, duration))
            var hi = max(0, min(end, duration))
            lo = StorySentences.safeCut(lo, words: spoken, preferEarlier: lo <= item.range.start)
            hi = StorySentences.safeCut(hi, words: spoken, preferEarlier: hi < item.range.end)
            lo = max(0, lo)
            hi = min(duration, hi)
            guard hi - lo >= minimum - 1e-9 else { return nil }
            let others = plan.items.enumerated().filter { $0.offset != index && $0.element.videoID == item.videoID }.map(\.element)
            guard !others.contains(where: { lo < $0.range.end - 0.05 && $0.range.start < hi - 0.05 }) else { return nil }
            plan.items[index].range = VideoTimeRange(start: lo, end: hi)
            plan.items[index].text = text(of: spoken, in: plan.items[index].range)
        case .move(let id, let delta):
            guard let index = plan.items.firstIndex(where: { $0.candidateID == id }) else { return nil }
            let target = index + delta
            guard plan.items.indices.contains(target) else { return nil }
            plan.items.swapAt(index, target)
        case .moveTo(let from, let to):
            guard plan.items.indices.contains(from), to >= 0, to <= plan.items.count else { return nil }
            let item = plan.items.remove(at: from)
            plan.items.insert(item, at: to > from ? to - 1 : to)
        case .remove(let id):
            guard plan.items.count > 1, let index = plan.items.firstIndex(where: { $0.candidateID == id }) else { return nil }
            plan.removed.append(StoryRemovedMoment(item: plan.items.remove(at: index), index: index))
        case .restore(let id):
            guard let index = plan.removed.firstIndex(where: { $0.id == id }) else { return nil }
            let removed = plan.removed.remove(at: index)
            guard !plan.items.contains(where: { $0.videoID == removed.item.videoID
                && removed.item.range.start < $0.range.end - 0.05 && $0.range.start < removed.item.range.end - 0.05 }) else { return nil }
            plan.items.insert(removed.item, at: min(removed.index, plan.items.count))
        }
        plan.source = .yourEdit
        return plan
    }

    /// The words spoken inside a range (after a trim).
    static func text(of words: [StoryWord], in range: VideoTimeRange) -> String {
        words.filter { $0.start >= range.start - 0.01 && $0.end <= range.end + 0.01 }.map(\.text).joined(separator: " ")
    }
}

/// One output size offered in Save Video.
struct StorySaveOption: Hashable, Sendable, Identifiable {
    /// Short edge: 2160, 1080, 720 (or the source's own when smaller).
    var shortEdge: Int
    var bytes: Int64

    var id: Int { shortEdge }
    var label: String { shortEdge >= 2160 ? "4K" : "\(shortEdge)p" }
}

/// Pure: sizes and space for Save Video.
enum StorySaveEstimate {
    /// HEVC bits per second per pixel (about 15 Mbit/s at 4K, 4.5 at 1080p after a floor for small sizes).
    static func bitsPerSecond(shortEdge: Int) -> Double {
        let pixels = Double(shortEdge) * Double(shortEdge) * 16 / 9
        return max(1_500_000, 15_000_000 * pixels / (3840 * 2160) * (shortEdge >= 2160 ? 1 : 1.15))
    }

    /// The source's own size first, then the smaller standard sizes.
    static func options(renderSize: CGSize, duration: Double) -> [StorySaveOption] {
        let own = Int.clamped(Double(min(renderSize.width, renderSize.height)), to: 0...2160)
        var edges = [min(own, 2160)]
        for edge in [1080, 720] where edge < edges[0] { edges.append(edge) }
        return edges.map { StorySaveOption(shortEdge: $0, bytes: Int64(saturating: bitsPerSecond(shortEdge: $0) * max(0, duration) / 8)) }
    }

    /// "About 96 MB"
    static func about(_ bytes: Int64) -> String {
        "About " + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Room for the file plus a margin for the export's working space.
    static func fits(_ bytes: Int64, free: Int64?) -> Bool {
        guard let free else { return true }
        return Double(bytes) * 1.2 + 50_000_000 <= Double(free)
    }

    /// "About 40 s left"
    static func remaining(fraction: Double, elapsed: TimeInterval) -> String? {
        guard fraction > 0.02, elapsed >= 2, fraction < 1 else { return nil }
        let left = elapsed / fraction * (1 - fraction)
        return left < 60 ? "About \(max(1, Int(left.rounded()))) s left" : "About \(Int((left / 60).rounded())) min left"
    }

    static func freeSpace() -> Int64? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]) else { return nil }
        return values.volumeAvailableCapacityForImportantUsage
    }

    /// True when an export error means the device ran out of space.
    static func isOutOfSpace(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError { return true }
        if ns.domain == "AVFoundationErrorDomain" && ns.code == -11807 { return true } // AVError.diskFull
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error { return isOutOfSpace(underlying) }
        return false
    }
}
