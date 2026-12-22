import Foundation

// The three tools' passes over the stored index, one month at a time (no PhotoKit here, so they are
// tested with a temporary store).

enum LTDuplicateScan {
    struct Outcome: Sendable {
        var groups: [LTDuplicateGroup] = []
        /// Records of the group members only.
        var assets: [String: LTAsset] = [:]
        /// Photos in scope that were compared.
        var compared = 0
        /// Photos in scope that could not be compared (not on this device, or unreadable).
        var unreadable = 0
    }

    static func run(scope: LTScope, settings: LTDuplicateSettings, store: LTIndexStore,
                    isCancelled: () -> Bool = { false }, progress: (Int, Int) -> Void = { _, _ in }) throws -> Outcome {
        let months = LTShardKey.sortedDated(store.manifest().months).filter { LTShardKey.overlaps($0, range: scope.range) }
        var outcome = Outcome()
        var stream = LTDuplicateFinder.LookAlikeStream(settings: settings)
        func keep(_ group: LTDuplicateGroup, _ members: [LTAsset]) {
            outcome.groups.append(group)
            for member in members { outcome.assets[member.id] = member }
        }
        func drain(_ closed: [[LTAsset]]) {
            for members in closed {
                if let group = LTDuplicateFinder.makeGroup(.lookAlike, members: members) { keep(group, members) }
            }
        }
        for (index, month) in months.enumerated() {
            if isCancelled() { throw CancellationError() }
            // Hidden items indexed by an older version are left out (the index no longer adds them).
            let records = store.assets(month).filter { !$0.hidden && scope.contains($0.created) }
            let prints = store.prints(month)
            let exact = LTDuplicateFinder.exactGroups(records, prints: prints, settings: settings)
            let byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var skip: Set<String> = []
            for group in exact {
                keep(group, group.members.compactMap { byID[$0] })
                skip.formUnion(group.members.filter { $0 != group.keeper })
            }
            let photos = records.filter { $0.kind == .photo && $0.created != nil && !skip.contains($0.id) }
                .sorted { ($0.created ?? 0, $0.id) < ($1.created ?? 0, $1.id) }
            for photo in photos {
                if let print = prints[photo.id], !print.isEmpty {
                    outcome.compared += 1
                    stream.add(photo, print: print)
                } else {
                    outcome.unreadable += 1
                }
            }
            drain(stream.drainClosed())
            progress(index + 1, months.count)
        }
        drain(stream.finish())
        // Newest first, as in Photos' recent view.
        outcome.groups.sort { ($0.created ?? 0, $0.id) > ($1.created ?? 0, $1.id) }
        return outcome
    }
}

enum LTHealthScan {
    /// The accumulator after every month of the index (dated months in order, then "undated").
    static func accumulate(store: LTIndexStore, now: Int64, isCancelled: () -> Bool = { false }) throws -> LTHealthAccumulator {
        var accumulator = LTHealthAccumulator(now: now)
        let months = store.manifest().months
        for month in LTShardKey.sortedDated(months) + (months.contains(LTShardKey.undated) ? [LTShardKey.undated] : []) {
            if isCancelled() { throw CancellationError() }
            accumulator.add(month: store.assets(month))
        }
        return accumulator
    }
}

enum LTSubjectScan {
    struct Loaded: Sendable {
        var results: [String: LTSubjectResult] = [:]
        var created: [String: Int64?] = [:]
    }

    /// Stored results of the photos in scope (photos without a date only for the whole library).
    static func load(scope: LTScope, store: LTIndexStore) -> Loaded {
        var loaded = Loaded()
        for month in store.manifest().months {
            if month == LTShardKey.undated {
                guard scope.range == nil else { continue }
            } else if !LTShardKey.overlaps(month, range: scope.range) {
                continue
            }
            let results = store.subjects(month)
            guard !results.isEmpty else { continue }
            for asset in store.assets(month) where asset.kind == .photo && !asset.hidden && (month == LTShardKey.undated || scope.contains(asset.created)) {
                if let result = results[asset.id] {
                    loaded.results[asset.id] = result
                    loaded.created[asset.id] = asset.created
                }
            }
        }
        return loaded
    }
}
