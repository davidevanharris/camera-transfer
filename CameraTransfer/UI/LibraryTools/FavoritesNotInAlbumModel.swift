import Foundation
import Observation

/// State of "Favorites Not in an Album": the chosen album, the check, the selection and the album
/// changes with Undo. Works on a `FavAlbumLibrary` (PhotoKit in the app, a fake in tests and sample mode).
@MainActor
@Observable
final class FavAlbumModel {
    enum Phase: Equatable {
        case idle
        case checking
        case ready
        case failed(String)
    }

    /// What Undo takes back.
    struct Undo: Identifiable, Equatable {
        enum Change: Equatable {
            /// The helper album ("To Add to …"): what was added and what was taken out.
            case helper(albumID: String, added: [String], removed: [String])
            /// Added straight to the chosen album.
            case direct(albumID: String, added: [String])
        }

        let id = UUID()
        var message: String
        var change: Change
        /// Photos lets the change be taken back.
        var canUndo: Bool
    }

    static let lastAlbumKey = "libraryTools.favoritesAlbum.lastAlbumID"
    /// Items per share sheet: each needs a full-size copy on this device first.
    static let shareBatch = 100

    @ObservationIgnored let library: FavAlbumLibrary
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var now: () -> Date = Date.init

    private(set) var albums: [FavAlbumAlbum] = []
    private(set) var albumsLoaded = false
    private(set) var album: FavAlbumAlbum?
    private(set) var phase: Phase = .idle
    private(set) var progress: LTProgress?

    /// Every favorite, newest first, and the answer for each.
    private(set) var favorites: [FavAlbumItem] = []
    private(set) var outcomes: [String: FavAlbumOutcome] = [:]
    private(set) var newestInAlbum: Date?
    private(set) var permissions: (add: Bool, remove: Bool) = (false, false)

    var since: FavAlbumSince = .allTime {
        didSet { if since != oldValue { rebuild(resetSelection: true) } }
    }

    // Derived from the above for the current filter (rebuilt, not recomputed on every read).
    private(set) var notIn: [FavAlbumItem] = []
    private(set) var probably: [FavAlbumItem] = []
    private(set) var alreadyIn = 0
    private(set) var notInMonths: [FavAlbumMonth] = []
    private(set) var probablyMonths: [FavAlbumMonth] = []

    private(set) var selection: Set<String> = []
    /// Handed to the share sheet in this session (the album may take a while to show them).
    private(set) var sent: Set<String> = []
    private(set) var working: String?
    var message: String?
    private(set) var undo: Undo?

    @ObservationIgnored private var items: [String: FavAlbumItem] = [:]
    @ObservationIgnored private var control: LTRunControl?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    init(library: FavAlbumLibrary, defaults: UserDefaults = .standard) {
        self.library = library
        self.defaults = defaults
    }

    var isChecking: Bool { phase == .checking }
    var isBusy: Bool { isChecking || working != nil }

    func item(_ id: String) -> FavAlbumItem? { items[id] }
    func outcome(_ id: String) -> FavAlbumOutcome? { outcomes[id] }

    /// A direct add is offered only where Photos allows it (your own albums; a Shared Album only if Photos
    /// says so on this device).
    var canAddDirectly: Bool { permissions.add }
    var isShared: Bool { album?.shared ?? false }

    /// Selected items, newest first (the order they are shared in).
    var selectedNewestFirst: [FavAlbumItem] {
        FavAlbumLayout.newestFirst(selection.compactMap { items[$0] })
    }

    /// The next share-sheet batch.
    var shareBatchItems: [FavAlbumItem] { Array(selectedNewestFirst.prefix(Self.shareBatch)) }

    // MARK: Albums

    func loadAlbums() async {
        albums = await library.albums()
        albumsLoaded = true
        if album == nil, let last = defaults.string(forKey: Self.lastAlbumKey), let found = albums.first(where: { $0.id == last }) {
            choose(found)
        } else if let album, !albums.contains(where: { $0.id == album.id }) {
            // The album is gone (deleted or unshared).
            cancel()
            self.album = nil
            clearResult()
        }
    }

    func choose(_ album: FavAlbumAlbum) {
        defaults.set(album.id, forKey: Self.lastAlbumKey)
        if self.album?.id != album.id {
            self.album = album
            clearResult()
            since = .allTime
        }
        check()
    }

    // MARK: Checking

    /// Reads the favorites and the album and matches them. A running check is replaced.
    func check() {
        guard let album else { return }
        cancel()
        generation += 1
        let run = generation
        phase = .checking
        message = nil
        progress = LTProgress(title: "Reading")
        let control = LTRunControl(report: { [weak self] update in
            Task { @MainActor in
                guard let self, self.generation == run, self.phase == .checking else { return }
                self.progress = update
            }
        })
        self.control = control
        let library = self.library
        task = Task { [weak self] in
            do {
                let favorites = try await library.favorites(control: control)
                let albumItems = try await library.albumItems(album.id, control: control)
                let seconds = FavAlbumMatcher.contestedSeconds(favorites: favorites, album: albumItems)
                let others = try await library.libraryItems(inSeconds: seconds, excluding: Set(favorites.map(\.id)), control: control)
                try control.check()
                let outcomes = await Task.detached(priority: .userInitiated) {
                    FavAlbumMatcher.match(library: favorites + others, album: albumItems)
                }.value
                let newest = albumItems.compactMap(\.created).max().map { Date(timeIntervalSince1970: $0) }
                let permissions = await library.permissions(for: album.id)
                try control.check()
                self?.finish(run, favorites: favorites, outcomes: outcomes, newest: newest, permissions: permissions)
            } catch is CancellationError {
                self?.stopped(run, problem: nil)
            } catch {
                self?.stopped(run, problem: error.localizedDescription)
            }
        }
    }

    /// Pull to refresh: checks again and returns when done.
    func refresh() async {
        check()
        await task?.value
    }

    func cancel() {
        control?.cancel()
        task?.cancel()
        control = nil
        task = nil
        if phase == .checking { phase = favorites.isEmpty && outcomes.isEmpty ? .idle : .ready }
        progress = nil
    }

    private func finish(_ run: Int, favorites: [FavAlbumItem], outcomes: [String: FavAlbumOutcome], newest: Date?,
                        permissions: (add: Bool, remove: Bool)) {
        guard run == generation else { return }
        // The same album checked again: the person's choices are kept (see FavAlbumSelection.afterRecheck).
        let previousOutcomes = self.outcomes
        let previousSelection = selection
        self.favorites = FavAlbumLayout.newestFirst(favorites)
        items = Dictionary(favorites.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.outcomes = outcomes
        newestInAlbum = newest
        self.permissions = permissions
        // What was sent before and is now clearly in the album needs no reminder.
        sent = sent.filter { outcomes[$0]?.status != .inAlbum }
        phase = .ready
        progress = nil
        control = nil
        task = nil
        rebuild(resetSelection: true)
        if !previousOutcomes.isEmpty {
            let shown = since.filter(self.favorites, now: now(), newestInAlbum: newestInAlbum)
            selection = FavAlbumSelection.afterRecheck(previous: previousSelection, previousOutcomes: previousOutcomes, shown: shown,
                                                       outcomes: outcomes, sent: sent)
        }
    }

    private func stopped(_ run: Int, problem: String?) {
        guard run == generation else { return }
        progress = nil
        control = nil
        task = nil
        if let problem {
            phase = .failed(PlainError.line("Couldn\u{2019}t check the album. Nothing was changed; your photos are safe. Try again.",
                                            detail: problem))
        } else {
            phase = favorites.isEmpty && outcomes.isEmpty ? .idle : .ready
        }
    }

    private func clearResult() {
        favorites = []
        items = [:]
        outcomes = [:]
        newestInAlbum = nil
        permissions = (false, false)
        sent = []
        undo = nil
        phase = .idle
        rebuild(resetSelection: true)
    }

    private func rebuild(resetSelection: Bool) {
        let shown = since.filter(favorites, now: now(), newestInAlbum: newestInAlbum)
        notIn = shown.filter { outcomes[$0.id]?.status == .notInAlbum }
        probably = shown.filter { outcomes[$0.id]?.status == .probably }
        alreadyIn = shown.filter { outcomes[$0.id]?.status == .inAlbum }.count
        notInMonths = FavAlbumLayout.months(notIn)
        probablyMonths = FavAlbumLayout.months(probably)
        if resetSelection {
            selection = FavAlbumSelection.defaults(shown: shown, outcomes: outcomes, sent: sent)
        } else {
            let visible = Set(shown.map(\.id))
            selection = selection.filter { visible.contains($0) }
        }
    }

    var isFiltered: Bool {
        since != .allTime && !(since == .sinceNewestInAlbum && newestInAlbum == nil)
    }

    var headline: String {
        FavAlbumWording.headline(notIn: notIn.count, probably: probably.count, album: album?.title ?? "", filtered: isFiltered)
    }

    // MARK: Selection

    func isSelected(_ id: String) -> Bool { selection.contains(id) }

    func toggle(_ id: String) {
        guard items[id] != nil else { return }
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    /// Selects every favorite not in the album (not the "Probably" ones).
    func selectAllMissing() {
        selection.formUnion(notIn.map(\.id))
    }

    func deselectAll() {
        selection.removeAll()
    }

    /// The share sheet finished with these: they are deselected and marked as sent.
    func markSent(_ ids: [String], message: String?) {
        sent.formUnion(ids)
        selection.subtract(ids)
        self.message = message
    }

    // MARK: Album changes

    struct HelperPlan: Equatable {
        var title: String
        var albumID: String?
        var adding: [String]
        var removing: [String]
        /// Of `removing`, how many are already in the chosen album (the rest are only not selected now:
        /// deselected, "Probably", hidden by the filter, or no longer a favorite).
        var removingInAlbum = 0
        /// Selected items already in the helper album, which stay.
        var keeping = 0
    }

    /// What "Put in an Album…" would change: the helper album ends up holding exactly the selection, so
    /// anything in it from an earlier run that is not selected now comes out (the photos stay in the
    /// library). The confirmation says how many of those are already in the album and how many are only
    /// not selected.
    func helperPlan() async -> HelperPlan? {
        guard let album, !selection.isEmpty else { return nil }
        let title = FavAlbumWording.helperAlbum(album.title)
        let wanted = selectedNewestFirst.map(\.id)
        guard let albumID = await library.findAlbum(title: title) else {
            return HelperPlan(title: title, albumID: nil, adding: wanted, removing: [])
        }
        let members = await library.members(of: albumID)
        let present = Set(members)
        let wantedSet = Set(wanted)
        let removing = members.filter { !wantedSet.contains($0) }
        return HelperPlan(title: title, albumID: albumID, adding: wanted.filter { !present.contains($0) },
                          removing: removing,
                          removingInAlbum: removing.filter { outcomes[$0]?.status == .inAlbum }.count,
                          keeping: members.count - removing.count)
    }

    func applyHelper(_ plan: HelperPlan) async {
        guard working == nil, let album else { return }
        working = "Updating the album\u{2026}"
        undo = nil
        defer { working = nil }
        var albumID = plan.albumID
        var added: [String] = []
        var removed: [String] = []
        do {
            if albumID == nil { albumID = try await library.createAlbum(title: plan.title) }
            guard let albumID else { return }
            if !plan.removing.isEmpty {
                try await library.remove(plan.removing, from: albumID)
                removed = plan.removing
            }
            if !plan.adding.isEmpty { added = try await library.add(plan.adding, to: albumID) }
            // What the album holds now: what stayed plus what Photos actually added.
            let count = plan.keeping + added.count
            undo = Undo(message: FavAlbumWording.helperDone(count: count, album: album.title),
                        change: .helper(albumID: albumID, added: added, removed: removed), canUndo: !added.isEmpty || !removed.isEmpty)
        } catch {
            if let albumID, !added.isEmpty || !removed.isEmpty {
                undo = Undo(message: "Stopped part-way.", change: .helper(albumID: albumID, added: added, removed: removed), canUndo: true)
            }
            message = PlainError.line("Couldn\u{2019}t update the album \u{201C}\(plan.title)\u{201D}. Your photos are safe; only album membership changes. Try again.",
                                      detail: error.localizedDescription)
        }
    }

    /// Adds the selection straight to the chosen album (only offered when Photos allows it).
    func addDirectly() async {
        guard working == nil, let album, permissions.add, !selection.isEmpty else { return }
        working = "Adding\u{2026}"
        undo = nil
        defer { working = nil }
        let ids = selectedNewestFirst.map(\.id)
        do {
            let added = try await library.add(ids, to: album.id)
            sent.formUnion(added)
            selection.subtract(added)
            undo = Undo(message: FavAlbumWording.directDone(count: added.count, album: album.title),
                        change: .direct(albumID: album.id, added: added), canUndo: permissions.remove && !added.isEmpty)
            if !album.shared { check() }
        } catch {
            message = PlainError.line("Couldn\u{2019}t add to \u{201C}\(album.title)\u{201D}. Nothing was changed; your photos are safe.",
                                      detail: error.localizedDescription)
        }
    }

    func dismissUndo(_ id: UUID) {
        if undo?.id == id { undo = nil }
    }

    /// Takes the last album change back (album membership only).
    func performUndo() async {
        guard working == nil, let action = undo, action.canUndo else { return }
        undo = nil
        working = "Undoing\u{2026}"
        defer { working = nil }
        do {
            switch action.change {
            case .helper(let albumID, let added, let removed):
                if !added.isEmpty { try await library.remove(added, from: albumID) }
                if !removed.isEmpty { _ = try await library.add(removed, to: albumID) }
            case .direct(let albumID, let added):
                try await library.remove(added, from: albumID)
                sent.subtract(added)
                selection.formUnion(added.filter { outcomes[$0]?.status == .notInAlbum })
                if album?.shared == false { check() }
            }
            message = "Undone."
        } catch {
            undo = action
            message = PlainError.line("Couldn\u{2019}t undo. Your photos are safe. Try again.", detail: error.localizedDescription)
        }
    }
}
