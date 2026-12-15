import Foundation

// F5 Near-duplicate finder (pure): exact duplicates (same pixel size, same capture second, and the same
// file size or the same picture) and look-alikes (Vision feature prints of photos taken within a short
// time of each other). The only action is adding the suggested items to an album; nothing is deleted.

struct LTDuplicateSettings: Equatable, Sendable {
    /// Look-alikes: only photos taken within this many seconds of each other are compared.
    var window: TimeInterval = 300
    /// Look-alikes: feature-print distance at or below this (0 identical ... 2 opposite).
    var maxDistance: Double = 0.3
    /// Exact duplicates without a known file size: prints this close count as the same picture.
    var exactMaxDistance: Double = 0.03
    /// Videos: durations within this many seconds count as the same.
    var durationTolerance: Double = 0.1
    /// Off by default: never compare photos from different calendar years.
    var acrossYears = false
    /// Calendar years are counted in this time zone.
    var timeZone: TimeZone = .current
    /// Bounds the work per photo in very dense bursts.
    var maxComparisonsPerItem = 300

    enum Strictness: String, CaseIterable, Identifiable, Sendable {
        case strict, normal, loose
        var id: String { rawValue }
        var title: String {
            switch self {
            case .strict: return "Nearly identical"
            case .normal: return "Very similar"
            case .loose: return "Similar"
            }
        }
        var distance: Double {
            switch self {
            case .strict: return 0.18
            case .normal: return 0.3
            case .loose: return 0.42
            }
        }
    }
}

struct LTDuplicateGroup: Identifiable, Hashable, Sendable {
    enum Kind: String, Hashable, Sendable {
        case exact
        case lookAlike

        var title: String {
            switch self {
            case .exact: return "Identical"
            case .lookAlike: return "Similar"
            }
        }
    }

    var id: String
    var kind: Kind
    /// Members in time order.
    /// Keeper first, then the others in time order.
    var members: [String]
    var keeper: String
    /// Why the keeper was suggested ("highest resolution, has the RAW").
    var keeperReason: String
    /// You picked the keeper yourself.
    var keeperChosen = false
    /// Members that would go into "Possible Duplicates".
    var suggested: [String]
    /// Members kept because they are edited, favorites, shared or hidden.
    var protected: [String: [LTProtection]]
    /// File sizes of the suggested items (0 when unknown).
    var suggestedBytes: [String: Int64]
    /// All members together.
    var totalBytes: Int64 = 0
    var created: Int64?

    /// "4 similar", "2 identical".
    var countLine: String {
        let word = kind == .exact ? "identical" : "similar"
        let size = totalBytes > 0 ? " \u{00B7} \(LTFormat.bytes(totalBytes))" : ""
        return "\(members.count) \(word)\(size)"
    }

    /// Bytes the suggested items take (0 when sizes are unknown).
    var bytesFreed: Int64 { bytes(excluding: []) }

    func bytes(excluding excluded: Set<String>) -> Int64 {
        suggested.reduce(0) { excluded.contains($1) ? $0 : $0 + (suggestedBytes[$1] ?? 0) }
    }
}

enum LTDuplicateFinder {
    // MARK: Keeper

    /// The item to keep: highest resolution, then has a RAW, then edited, then favorite; then the larger
    /// file, the earlier one, and finally the identifier (stable).
    static func keeper(_ items: [LTAsset]) -> LTAsset? {
        items.max(by: { isBetterKeeper($1, than: $0) })
    }

    /// True when `a` beats `b` as the keeper.
    static func isBetterKeeper(_ a: LTAsset, than b: LTAsset) -> Bool {
        if a.pixels != b.pixels { return a.pixels > b.pixels }
        if a.hasRAW != b.hasRAW { return a.hasRAW }
        if a.edited != b.edited { return a.edited }
        if a.favorite != b.favorite { return a.favorite }
        if a.bytes != b.bytes { return a.bytes > b.bytes }
        let ac = a.created ?? Int64.max
        let bc = b.created ?? Int64.max
        if ac != bc { return ac < bc }
        return a.id < b.id
    }

    /// Plain words, only from what was measured, for why the keeper was suggested ("highest resolution").
    static func keeperReason(_ keeper: LTAsset, others: [LTAsset]) -> String {
        guard !others.isEmpty else { return "the only one" }
        var reasons: [String] = []
        if others.allSatisfy({ keeper.pixels > $0.pixels }) {
            reasons.append("highest resolution")
        } else if others.allSatisfy({ keeper.pixels >= $0.pixels }) && others.contains(where: { keeper.pixels > $0.pixels }) {
            reasons.append("high resolution")
        }
        if keeper.hasRAW && others.contains(where: { !$0.hasRAW }) { reasons.append("has the RAW") }
        if keeper.edited && others.contains(where: { !$0.edited }) { reasons.append("edited") }
        if keeper.favorite && others.contains(where: { !$0.favorite }) { reasons.append("a favorite") }
        if reasons.isEmpty {
            if others.allSatisfy({ keeper.bytes > $0.bytes }) { reasons.append("largest file") } else { reasons.append("earliest copy") }
        }
        return reasons.prefix(2).joined(separator: ", ")
    }

    /// "Suggested keeper: highest resolution, has the RAW."
    static func keeperLine(_ group: LTDuplicateGroup) -> String {
        group.keeperChosen ? "You chose this keeper." : "Suggested keeper: \(group.keeperReason)."
    }

    /// One word under each of the others, measured against the keeper.
    static func otherWord(_ other: LTAsset, keeper: LTAsset, kind: LTDuplicateGroup.Kind) -> String {
        if !other.protections.isEmpty { return "Kept: " + other.protections.map(\.label).joined(separator: ", ") }
        if other.pixels < keeper.pixels { return "Lower resolution" }
        if keeper.hasRAW && !other.hasRAW { return "No RAW" }
        if other.bytes > 0 && other.bytes < keeper.bytes { return "Smaller file" }
        return kind == .exact ? "Same picture" : "Looks the same"
    }

    /// A group from its members (nil when fewer than two). Protected members and the keeper are never
    /// suggested. `keeperID`: your choice of keeper (when it is a member).
    static func makeGroup(_ kind: LTDuplicateGroup.Kind, members: [LTAsset], keeperID: String? = nil) -> LTDuplicateGroup? {
        var unique: [String: LTAsset] = [:]
        for member in members { unique[member.id] = member }
        guard unique.count >= 2 else { return nil }
        let sorted = unique.values.sorted {
            let a = $0.created ?? Int64.max, b = $1.created ?? Int64.max
            return a != b ? a < b : $0.id < $1.id
        }
        let chosen = keeperID.flatMap { id in sorted.first { $0.id == id } }
        guard let keeper = chosen ?? LTDuplicateFinder.keeper(sorted) else { return nil }
        let others = sorted.filter { $0.id != keeper.id }
        var protected: [String: [LTProtection]] = [:]
        var suggested: [String] = []
        var sizes: [String: Int64] = [:]
        for item in others {
            if item.isProtected {
                protected[item.id] = item.protections
            } else {
                suggested.append(item.id)
                sizes[item.id] = max(0, item.bytes)
            }
        }
        if keeper.isProtected { protected[keeper.id] = keeper.protections }
        // Keeper first, then the others in time order.
        return LTDuplicateGroup(id: kind.rawValue + ":" + sorted[0].id, kind: kind, members: [keeper.id] + others.map(\.id),
                                keeper: keeper.id, keeperReason: keeperReason(keeper, others: others),
                                keeperChosen: chosen != nil && chosen?.id != LTDuplicateFinder.keeper(sorted)?.id,
                                suggested: suggested, protected: protected, suggestedBytes: sizes,
                                totalBytes: sorted.reduce(0) { $0 + max(0, $1.bytes) },
                                created: sorted.first?.created)
    }

    // MARK: Exact duplicates

    /// Same kind, same pixel size and the same capture second, and also the same file size (when both are
    /// known), else the same picture (prints) or, for videos, the same length.
    static func isExactPair(_ a: LTAsset, _ b: LTAsset, prints: [String: Data], settings: LTDuplicateSettings) -> Bool {
        guard a.id != b.id, a.kind == b.kind, a.kind != .other,
              let ac = a.created, let bc = b.created, ac == bc,
              a.width == b.width, a.height == b.height, a.pixels > 0 else { return false }
        if a.kind == .video, abs(a.duration - b.duration) > settings.durationTolerance { return false }
        if a.bytes > 0 && b.bytes > 0 {
            guard a.bytes == b.bytes else { return false }
            // Same size, same second, same pixels: when prints exist they must agree too.
            if let pa = prints[a.id], let pb = prints[b.id], !pa.isEmpty, !pb.isEmpty,
               let distance = FeaturePrintMath.distance(pa, pb) {
                return distance <= settings.exactMaxDistance
            }
            return true
        }
        if a.kind == .video { return true }
        guard let pa = prints[a.id], let pb = prints[b.id], let distance = FeaturePrintMath.distance(pa, pb) else { return false }
        return distance <= settings.exactMaxDistance
    }

    /// Exact-duplicate groups among `assets` (one month of the index at a time is enough: duplicates share
    /// the capture second).
    static func exactGroups(_ assets: [LTAsset], prints: [String: Data], settings: LTDuplicateSettings) -> [LTDuplicateGroup] {
        struct Key: Hashable {
            var kind: LTAsset.Kind
            var created: Int64
            var width: Int
            var height: Int
        }
        var buckets: [Key: [LTAsset]] = [:]
        for asset in assets where asset.kind != .other {
            guard let created = asset.created, asset.pixels > 0 else { continue }
            buckets[Key(kind: asset.kind, created: created, width: asset.width, height: asset.height), default: []].append(asset)
        }
        var groups: [LTDuplicateGroup] = []
        for bucket in buckets.values where bucket.count >= 2 {
            var finder = LTUnionFind(count: bucket.count)
            for i in 0..<bucket.count {
                for j in (i + 1)..<bucket.count where isExactPair(bucket[i], bucket[j], prints: prints, settings: settings) {
                    finder.union(i, j)
                }
            }
            for indices in finder.groups() where indices.count >= 2 {
                if let group = makeGroup(.exact, members: indices.map { bucket[$0] }) { groups.append(group) }
            }
        }
        return groups.sorted { ($0.created ?? 0, $0.id) < ($1.created ?? 0, $1.id) }
    }

    // MARK: Look-alikes

    static func year(of created: Int64, timeZone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.component(.year, from: Date(timeIntervalSince1970: TimeInterval(created)))
    }

    /// Whole-library look-alike grouping, one item at a time in time order, keeping only the photos of the
    /// last `window` seconds in memory.
    struct LookAlikeStream {
        let settings: LTDuplicateSettings
        private struct Active {
            var asset: LTAsset
            var print: Data
            var year: Int
            var group: Int
        }
        private var active: [Active] = []
        private var groupMembers: [Int: [LTAsset]] = [:]
        /// Latest capture second of each open group.
        private var groupLast: [Int: Int64] = [:]
        private var parent: [Int: Int] = [:]
        private var nextGroup = 0
        private var lastCreated: Int64?
        private(set) var closed: [[LTAsset]] = []

        init(settings: LTDuplicateSettings) {
            self.settings = settings
        }

        private mutating func root(_ group: Int) -> Int {
            var current = group
            while let up = parent[current], up != current { current = up }
            var walk = group
            while let up = parent[walk], up != current {
                parent[walk] = current
                walk = up
            }
            return current
        }

        /// Adds the next photo (callers feed photos in time order; out-of-order items are ignored).
        mutating func add(_ asset: LTAsset, print: Data) {
            guard asset.kind == .photo, let created = asset.created, !print.isEmpty else { return }
            if let lastCreated, created < lastCreated { return }
            lastCreated = created
            let window = Int64(settings.window.rounded(.up))
            closeGroups(before: created - window)
            let year = LTDuplicateFinder.year(of: created, timeZone: settings.timeZone)
            var matched: Set<Int> = []
            var compared = 0
            for other in active.reversed() {
                guard compared < settings.maxComparisonsPerItem else { break }
                guard let otherCreated = other.asset.created, created - otherCreated <= window else { continue }
                if !settings.acrossYears && other.year != year { continue }
                compared += 1
                if let distance = FeaturePrintMath.distance(other.print, print), distance <= settings.maxDistance {
                    matched.insert(root(other.group))
                }
            }
            let group: Int
            if let first = matched.min() {
                group = first
                for other in matched where other != first {
                    parent[other] = first
                    groupMembers[first, default: []].append(contentsOf: groupMembers[other] ?? [])
                    groupMembers[other] = nil
                    groupLast[first] = max(groupLast[first] ?? 0, groupLast[other] ?? 0)
                    groupLast[other] = nil
                }
            } else {
                group = nextGroup
                nextGroup += 1
                parent[group] = group
            }
            groupMembers[group, default: []].append(asset)
            groupLast[group] = max(groupLast[group] ?? created, created)
            active.append(Active(asset: asset, print: print, year: year, group: group))
        }

        private mutating func closeGroups(before cutoff: Int64) {
            active.removeAll { ($0.asset.created ?? 0) < cutoff }
            for (group, last) in groupLast where last < cutoff {
                if let members = groupMembers[group], members.count >= 2 { closed.append(members) }
                groupMembers[group] = nil
                groupLast[group] = nil
            }
            // Forget merged groups that no longer have members.
            if parent.count > 4096 {
                let live = Set(active.map(\.group)).union(groupMembers.keys)
                var kept: [Int: Int] = [:]
                for group in live {
                    var top = group
                    while let up = parent[top], up != top { top = up }
                    kept[group] = top
                    kept[top] = top
                }
                parent = kept
            }
        }

        /// Closes every group; returns all groups found (two or more photos each).
        mutating func finish() -> [[LTAsset]] {
            closeGroups(before: Int64.max)
            let result = closed
            closed = []
            return result
        }

        /// Takes the groups closed so far (to keep memory small on large libraries).
        mutating func drainClosed() -> [[LTAsset]] {
            let result = closed
            closed = []
            return result
        }
    }

    /// Everything at once (tests and small sets): exact groups first; the copies in exact groups other than
    /// their keeper are left out of look-alike grouping.
    static func find(_ assets: [LTAsset], prints: [String: Data], scope: LTScope = .whole,
                     settings: LTDuplicateSettings) -> [LTDuplicateGroup] {
        let inScope = assets.filter { scope.contains($0.created) }
        let exact = exactGroups(inScope, prints: prints, settings: settings)
        var skip: Set<String> = []
        for group in exact { skip.formUnion(group.members.filter { $0 != group.keeper }) }
        var stream = LookAlikeStream(settings: settings)
        let photos = inScope.filter { $0.kind == .photo && $0.created != nil && !skip.contains($0.id) }
            .sorted { ($0.created ?? 0, $0.id) < ($1.created ?? 0, $1.id) }
        for photo in photos {
            if let print = prints[photo.id] { stream.add(photo, print: print) }
        }
        let alike = stream.finish().compactMap { makeGroup(.lookAlike, members: $0) }
        return exact + alike.sorted { ($0.created ?? 0, $0.id) < ($1.created ?? 0, $1.id) }
    }
}

/// Union-find over 0..<count.
struct LTUnionFind {
    private var parent: [Int]

    init(count: Int) {
        parent = Array(0..<count)
    }

    mutating func find(_ x: Int) -> Int {
        var root = x
        while parent[root] != root { root = parent[root] }
        var walk = x
        while parent[walk] != root {
            let next = parent[walk]
            parent[walk] = root
            walk = next
        }
        return root
    }

    mutating func union(_ a: Int, _ b: Int) {
        let ra = find(a), rb = find(b)
        if ra != rb { parent[max(ra, rb)] = min(ra, rb) }
    }

    mutating func groups() -> [[Int]] {
        var result: [Int: [Int]] = [:]
        for index in 0..<parent.count { result[find(index), default: []].append(index) }
        return result.keys.sorted().compactMap { result[$0] }
    }
}

/// Totals for the summary line.
struct LTDuplicateSummary: Equatable, Sendable {
    var groups = 0
    var exactGroups = 0
    var lookAlikeGroups = 0
    var suggested = 0
    var protectedCount = 0
    var bytes: Int64 = 0

    init(_ groups: [LTDuplicateGroup], excluded: Set<String> = []) {
        self.groups = groups.count
        for group in groups {
            if group.kind == .exact { exactGroups += 1 } else { lookAlikeGroups += 1 }
            protectedCount += group.protected.count
        }
        suggested = groups.reduce(0) { total, group in total + group.suggested.filter { !excluded.contains($0) }.count }
        bytes = groups.reduce(0) { $0 + $1.bytes(excluding: excluded) }
    }
}
