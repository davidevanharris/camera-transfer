import Foundation

// Choosing photos from specific cameras. The filter is applied to the loaded shots before anything is
// analysed, so excluded cameras cost no analysis time. Pure, except the small UserDefaults store.

/// A camera found in a source and how many shots it has there.
struct CullCameraCount: Identifiable, Hashable, Sendable {
    let name: String
    let count: Int
    var id: String { name }
}

/// The cameras the user chose. Empty = all cameras (the default).
struct CullCameraSelection: Codable, Hashable, Sendable {
    var cameras: Set<String> = []

    static let all = CullCameraSelection()

    init(cameras: Set<String> = []) {
        self.cameras = cameras
    }

    var isAll: Bool { cameras.isEmpty }

    func includes(_ name: String) -> Bool {
        cameras.isEmpty || cameras.contains(name)
    }

    /// Only cameras that are present; when none of the chosen ones is present (another card), all.
    func effective(available: [String]) -> CullCameraSelection {
        let present = cameras.intersection(available)
        return present.isEmpty || present.count == Set(available).count ? .all : CullCameraSelection(cameras: present)
    }

    /// Tapping a camera chip. From "all", a tap chooses only that camera; the last chosen camera cannot
    /// be removed (that would show nothing); choosing every camera becomes "all" again.
    func toggling(_ name: String, available: [String]) -> CullCameraSelection {
        let all = Set(available)
        guard all.contains(name) else { return self }
        if isAll { return all.count <= 1 ? .all : CullCameraSelection(cameras: [name]) }
        var next = cameras
        if next.contains(name) {
            guard next.count > 1 else { return self }
            next.remove(name)
        } else {
            next.insert(name)
        }
        return next == all ? .all : CullCameraSelection(cameras: next)
    }

    /// "All cameras", "OM-3", "OM-3 + 1 more".
    func label(available: [String]) -> String {
        let effective = effective(available: available)
        guard !effective.isAll else { return "All cameras" }
        let names = available.filter { effective.cameras.contains($0) }
        guard let first = names.first else { return "All cameras" }
        return names.count == 1 ? first : "\(first) + \(names.count - 1) more"
    }
}

enum CullCameraFilter {
    static let unknownCamera = "Unknown camera"

    static func name(of item: CullItem) -> String {
        item.cameraName ?? unknownCamera
    }

    /// Cameras with their shot counts, most shots first (then by name); "Unknown camera" last.
    static func counts(_ items: [CullItem]) -> [CullCameraCount] {
        var counts: [String: Int] = [:]
        for item in items { counts[name(of: item), default: 0] += 1 }
        return counts.map { CullCameraCount(name: $0.key, count: $0.value) }.sorted { lhs, rhs in
            if (lhs.name == unknownCamera) != (rhs.name == unknownCamera) { return rhs.name == unknownCamera }
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// The shots of the chosen cameras, in their original order.
    static func apply(_ selection: CullCameraSelection, to items: [CullItem]) -> [CullItem] {
        let effective = selection.effective(available: counts(items).map(\.name))
        guard !effective.isAll else { return items }
        return items.filter { effective.includes(name(of: $0)) }
    }

    /// Ask which cameras to analyse before starting: only when a source mixes cameras and the user has
    /// not chosen for this source before.
    static func shouldAsk(counts: [CullCameraCount], hasRememberedChoice: Bool) -> Bool {
        counts.count >= 2 && !hasRememberedChoice
    }
}

/// The camera choice per source (a card / folder path, the Library, a Photos scope), in UserDefaults.
final class CullCameraFilterStore: @unchecked Sendable {
    static let shared = CullCameraFilterStore()
    static let key = "cullCameraFilters"

    private let defaults: UserDefaults
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private var all: [String: [String]] {
        defaults.dictionary(forKey: CullCameraFilterStore.key) as? [String: [String]] ?? [:]
    }

    func hasChoice(for source: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return all[source] != nil
    }

    func selection(for source: String) -> CullCameraSelection {
        lock.lock()
        defer { lock.unlock() }
        return CullCameraSelection(cameras: Set(all[source] ?? []))
    }

    func save(_ selection: CullCameraSelection, for source: String) {
        lock.lock()
        defer { lock.unlock() }
        var dictionary = all
        dictionary[source] = selection.cameras.sorted()
        // Keep the store small: the 200 most recent sources are plenty.
        if dictionary.count > 200, let drop = dictionary.keys.first(where: { $0 != source }) {
            dictionary[drop] = nil
        }
        defaults.set(dictionary, forKey: CullCameraFilterStore.key)
    }
}
