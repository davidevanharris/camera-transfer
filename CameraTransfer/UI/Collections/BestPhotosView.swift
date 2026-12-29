import SwiftUI
import Photos
import Observation

/// Best Photos (40): Best of the Day's ranking for any date range, an amount, a minimum per day, grouped
/// by day without rank numbers.
@MainActor
@Observable
final class BestPhotosModel {
    let best: BestOfDayModel
    var range: BestPhotosRange
    var amount = 40
    var started = false
    var paused = false
    var askCount: Int?
    private(set) var photoCount = 0
    private(set) var videoCount = 0
    /// Saved runs, newest first (read when the screen opens).
    private(set) var runs: [BestPhotosRun] = []
    /// The run on screen (saved at its start, when it finishes and when its picks or hearts change).
    private(set) var currentRun: BestPhotosRun?
    /// A finished run that was reopened: its saved picks are shown as they were, not ranked again.
    private(set) var pinned: [CullContentID]?
    /// The opt-in line "Show responsiveness while analysing".
    @ObservationIgnored let responsiveness = ResponsivenessMonitor()
    @ObservationIgnored private let store: BestPhotosRunStore
    @ObservationIgnored private let persistent: Bool
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var progressThrottle = Throttle(interval: 15)
    private static let saveQueue = DispatchQueue(label: "bestphotos.runs.save", qos: .utility)

    init(now: Date = Date(), opening preset: BestPhotosRange.Preset = BestPhotosRouting.openingPreset,
         store: BestPhotosRunStore = .shared, persistent: Bool = !SampleMode.isActive) {
        best = BestOfDayModel()
        range = BestPhotosRouting.openingRange(preset, now: now)
        self.store = store
        self.persistent = persistent
    }

    // MARK: Saved runs

    /// Reads the saved runs (an older unfinished request becomes one first).
    func loadRuns() async {
        guard persistent else { return }
        let store = self.store
        runs = await Task.detached(priority: .utility) { () -> [BestPhotosRun] in
            store.migrateUnfinished()
            return store.loadAll()
        }.value
    }

    /// Takes a run off the list. Only the app's own record goes; nothing in Photos is touched.
    func remove(_ id: UUID) {
        runs.removeAll { $0.id == id }
        guard persistent else { return }
        let store = self.store
        BestPhotosModel.saveQueue.async { store.remove(id: id) }
    }

    func rename(_ id: UUID, to text: String) {
        guard let index = runs.firstIndex(where: { $0.id == id }) else { return }
        runs[index].title = BestPhotosRun.cleanTitle(text)
        guard persistent else { return }
        let run = runs[index]
        let store = self.store
        BestPhotosModel.saveQueue.async { store.save(run) }
    }

    /// A row of Recent Runs was tapped: a finished run shows its picks from the saved analysis; an unfinished
    /// one continues the analysis. Either way it carries on the same new-favorites session.
    func open(_ run: BestPhotosRun) {
        guard !started else { return }
        resetFavoriteLog()
        range = BestPhotosRange(start: run.start, end: run.end)
        amount = run.amount
        baseline.value = run.baseline
        favoriteLog = run.log
        sessionAlbumName = run.albumName
        autoHandled = Set(run.albumHandled)
        currentRun = run
        pinned = run.isFinished ? run.picks : nil
        countRange { model in
            if run.isFinished || model.photoCount <= BestPhotosPlan.askAbove { model.run() } else { model.askCount = model.photoCount }
        }
    }

    /// What is saved for the run on screen, from what the screen knows now.
    private func snapshotRun() -> BestPhotosRun? {
        guard var run = currentRun else { return nil }
        run.start = range.start
        run.end = range.end
        run.amount = amount
        run.baseline = baseline.value
        run.log = favoriteLog
        run.albumName = sessionAlbumName
        run.albumHandled = autoHandled.map(\.rawValue).sorted().map { CullContentID(rawValue: $0) }
        let session = best.session
        if run.state == .analysing, started, session.progressTotal > 0, session.phase == .analysing || session.phase == .finished {
            run.total = session.progressTotal
            run.done = min(session.progressDone, run.total)
        }
        if run.isFinished {
            run.picks = pinned ?? picks
            run.newFavoriteCount = favoriteSplit.newFavorites.count
        }
        return run
    }

    /// Saves soon (about 1.5 s after the last change).
    private func scheduleSave() {
        guard persistent, currentRun != nil else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Saves now (in the background, in order).
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        guard persistent, let run = snapshotRun() else { return }
        currentRun = run
        let store = self.store
        BestPhotosModel.saveQueue.async { store.save(run) }
    }

    /// Called as photos are analysed: counts are saved at most every 15 seconds.
    func noteProgress() {
        guard persistent, started, currentRun?.state == .analysing, progressThrottle.allow() else { return }
        saveNow()
    }

    /// Everything is done (analysis, faces, videos, last ranking): the run is finished and its picks are saved.
    func updateFinishedState() {
        guard started, !paused, best.settled else { return }
        responsiveness.stop()
        guard var run = currentRun, run.state != .finished else { return }
        run.state = .finished
        if run.total > 0 { run.done = run.total }
        currentRun = run
        saveNow()
    }

    // MARK: The list

    private struct PicksKey: Equatable {
        var version: Int
        var amount: Int
        var items: Int
        var videos: Int
        var category: BestCategoryFilter
        var pinned: Int?
    }

    private struct PicksValue {
        var picks: [CullContentID] = []
        var days: [BestPhotosPlan.Day] = []
        var reasons: [CullContentID: String] = [:]
        var missing = 0
    }

    private final class PicksMemo {
        var key: PicksKey?
        var value = PicksValue()
    }

    @ObservationIgnored private let picksMemo = PicksMemo()

    /// The picks, ranked and grouped by day, worked out again only when the list, the amount or what is
    /// listed changed. (They were worked out from scratch on every read, about twenty times for each screen
    /// update, and the screen updated with every progress step.)
    private var current: PicksValue {
        let key = PicksKey(version: best.listVersion, amount: amount, items: best.session.items.count, videos: best.videos.count,
                           category: best.category, pinned: pinned?.count)
        if picksMemo.key == key { return picksMemo.value }
        var value = PicksValue()
        let dates = self.dates
        if let pinned {
            let resolved = BestPhotosRunPicks.resolve(pinned) { best.session.item($0) != nil || best.video($0) != nil }
            value.picks = resolved.shown
            value.missing = resolved.missing
        } else {
            let visible = best.visible
            let ranked = visible.map(\.id)
            baseline.value.observe(ranked) { best.isFavorite($0) }
            value.picks = BestPhotosPlan.choosePlusFavorites(ranked, dates: dates, amount: amount, minPerDay: 2,
                                                             existingFavorites: baseline.value.favorites)
            let wanted = Set(value.picks)
            for suggestion in visible where wanted.contains(suggestion.id) { value.reasons[suggestion.id] = suggestion.reason }
        }
        value.days = BestPhotosPlan.days(value.picks, dates: dates)
        picksMemo.key = key
        picksMemo.value = value
        return value
    }

    /// Capture dates of everything listed.
    var dates: [CullContentID: Date] {
        // Built once per listing: this is read many times for every screen update, and a library has
        // thousands of photos.
        let stamp = best.session.items.count * 1_000_000 + best.videos.count
        if datesCache.stamp == stamp, !datesCache.value.isEmpty { return datesCache.value }
        var result: [CullContentID: Date] = [:]
        for item in best.session.items { if let date = item.captureDate { result[item.id] = date } }
        for video in best.videos { if let date = video.date { result[video.id] = date } }
        datesCache.stamp = stamp
        datesCache.value = result
        return result
    }

    @ObservationIgnored private let datesCache = DatesCache()
    private final class DatesCache {
        var stamp = -1
        var value: [CullContentID: Date] = [:]
    }

    /// Favorites from before this run, fixed when each photo was first listed.
    @ObservationIgnored private let baseline = FavoriteBaselineBox()

    /// About `amount` new suggestions, plus the favorites you already had that the list surfaces.
    var picks: [CullContentID] { current.picks }

    /// How many shown photos were favorites before the run.
    var earlierFavoriteCount: Int { picks.filter { baseline.value.favorites.contains($0) }.count }

    var days: [BestPhotosPlan.Day] { current.days }

    /// Why the top photo of a day was chosen.
    func reason(for id: CullContentID?) -> String? {
        id.flatMap { current.reasons[$0] }
    }

    /// "3 photos are no longer in the library": saved picks of a reopened run that Photos no longer has.
    var missingLine: String? {
        guard pinned != nil, best.settled else { return nil }
        return BestPhotosRunWording.missing(current.missing)
    }

    var favorites: [CullContentID] { picks.filter { best.isFavorite($0) } }

    /// What was a favorite when each pick was first listed in this run (kept while the screen is open,
    /// through pause and resume; cleared when a run starts or the screen closes).
    private(set) var favoriteLog = FavoriteSessionLog()

    var favoriteSplit: NewFavoritesSplit {
        favoriteLog.split(picks: picks, current: Set(favorites))
    }

    /// Records each pick's favorite state (the first sight is its "before" state), then adds the newly
    /// hearted ones to the album when that option is on. Called whenever the picks or hearts change.
    func sync() {
        for id in picks { favoriteLog.observe(id, isFavorite: best.isFavorite(id)) }
        autoAddNewFavorites()
        scheduleSave()
    }

    // MARK: Automatic album (option, off by default). It runs when the heart is tapped.

    /// Picks already handed to the album step this run, so a heart is never added twice.
    private var autoHandled = Set<CullContentID>()
    private var autoQueue: [String] = []
    private var autoDraining = false
    /// Raised by `resetFavoriteLog`: a drain of an earlier run stops instead of adding the next run's photos to its album.
    @ObservationIgnored private var autoGeneration = 0
    /// The album name fixed by the first new favorite of this run (for "a new album for each session").
    private var sessionAlbumName: String?
    private var autoAdded = 0
    private var autoFailed = false
    /// Shown under the buttons: what was added, or why nothing could be.
    private(set) var autoNote: String?
    private(set) var autoProblem: String?

    private func autoAddNewFavorites() {
        guard !SampleMode.isActive, !autoFailed else { return }
        let settings = NewFavoritesAlbumSettings.load()
        guard settings.mode != .off else { return }
        let fresh = favoriteSplit.newFavorites.filter { !autoHandled.contains($0) }
        guard !fresh.isEmpty else { return }
        for id in fresh {
            autoHandled.insert(id)
            if let asset = assetIdentifier(id) { autoQueue.append(asset) }
        }
        if sessionAlbumName == nil, settings.mode == .perSession {
            sessionAlbumName = NewFavoritesAlbumSettings.sessionAlbumName(base: settings.name, firstFavorite: Date())
        }
        guard !autoDraining, !autoQueue.isEmpty else { return }
        autoDraining = true
        let title = settings.albumTitle(sessionName: sessionAlbumName, now: Date()) ?? NewFavoritesAlbumSettings.defaultName
        let generation = autoGeneration
        Task { await drainAutoQueue(title: title, generation: generation) }
    }

    private func drainAutoQueue(title: String, generation: Int) async {
        while !autoQueue.isEmpty && !autoFailed && generation == autoGeneration {
            let batch = autoQueue
            autoQueue = []
            let target = await CollectionAlbums.target(title)
            // A batch taken before the run changed still goes to its own run's album: its photos are already
            // saved as handled for that run, so dropping it here would leave them out of the album for good.
            // Only what is shown (and a failure) belongs to the run on screen.
            let current = generation == autoGeneration
            guard let album = target.album else {
                if current { failAuto(NewAlbumName.failureMessage(target.problem)) }
                break
            }
            do {
                let added = try await CollectionAlbums.add(batch, to: album)
                guard generation == autoGeneration else { break }
                autoAdded += added.count
                autoNote = autoAdded > 0 ? NewFavoritesAlbumSettings.addedNote(count: autoAdded, title: title) : nil
            } catch {
                if generation == autoGeneration { failAuto(NewAlbumName.failureMessage(error.localizedDescription)) }
            }
        }
        if generation == autoGeneration { autoDraining = false }
    }

    /// Stops adding for this run and says so once. The hearts stay; the manual button still works.
    private func failAuto(_ message: String) {
        autoFailed = true
        autoQueue = []
        autoProblem = message
    }

    private func resetFavoriteLog() {
        autoGeneration &+= 1
        autoDraining = false
        favoriteLog = FavoriteSessionLog()
        baseline.value = FavoriteBaseline()
        autoHandled = []
        autoQueue = []
        sessionAlbumName = nil
        autoAdded = 0
        autoFailed = false
        autoNote = nil
        autoProblem = nil
    }

    private func assetIdentifier(_ id: CullContentID) -> String? {
        if let video = best.video(id) { return video.assetIdentifier }
        guard id.isPhotosAsset else { return nil }
        return String(id.rawValue.dropFirst(2))
    }

    /// The new favorites, for the album chooser.
    var newFavoriteItems: [ShareItem] {
        favoriteSplit.newFavorites.compactMap { id in
            guard let asset = assetIdentifier(id) else { return nil }
            return .asset(asset, isVideo: best.video(id) != nil)
        }
    }

    var summary: String {
        BestPhotosPlan.summary(picked: picks.count, photos: photoCount, videos: videoCount, days: days,
                               earlierFavorites: earlierFavoriteCount)
    }

    @ObservationIgnored private var countTask: Task<Void, Never>?

    /// Counts the photos and videos of the range off the main thread (a long range of a large library held the
    /// screen on the tap), then goes on with `next`, unless the range changed or another count began meanwhile.
    private func countRange(then next: @escaping @MainActor (BestPhotosModel) -> Void) {
        countTask?.cancel()
        let range = self.range
        countTask = Task { [weak self] in
            let counts = await Task.detached(priority: .userInitiated) { () -> (photos: Int, videos: Int) in
                let options = PHFetchOptions()
                options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@",
                                                range.start as NSDate, range.end as NSDate)
                let assets = PHAsset.fetchAssets(with: options)
                return (assets.countOfAssets(with: .image), assets.countOfAssets(with: .video))
            }.value
            guard let self, !Task.isCancelled, self.range == range, !self.started else { return }
            self.photoCount = counts.photos
            self.videoCount = counts.videos
            next(self)
        }
    }

    /// Counts the range, asks first when it is large, then starts a new run.
    func start() {
        resetFavoriteLog()
        currentRun = nil
        pinned = nil
        countRange { model in
            if model.photoCount > BestPhotosPlan.askAbove {
                model.askCount = model.photoCount
            } else {
                model.run()
            }
        }
    }

    func run() {
        askCount = nil
        paused = false
        started = true
        if currentRun == nil { currentRun = BestPhotosRun(start: range.start, end: range.end, amount: amount) }
        best.category = .all
        best.settings.listLength = max(amount * 3, amount + 20)
        // Best Photos favours people who look at the camera (BestPeoplePreference.swift); Best of the Day does not.
        best.settings.peopleBonus = BestPhotosPeople.strength
        best.settings.peopleShareFloor = BestPhotosPeople.minimumShare
        // Photos analysed before head pose and pupils were recorded get a second look at their faces (GazeRefresh).
        best.refreshGaze = BestPhotosPeople.strength > 0
        let calendar = Calendar.current
        if range.days(calendar) == 1 {
            best.start(photos: .day(calendar.startOfDay(for: range.start)))
        } else {
            best.start(photos: .dateRange(range.start, range.end))
        }
        responsiveness.start()
        saveNow()
    }

    func pause() {
        paused = true
        best.stop()
        responsiveness.stop()
        saveNow()
    }

    /// Closes the screen. The run stays in Recent Runs with what was done so far; nothing is deleted.
    func close() {
        // A count still running must not start a run on a closed screen.
        countTask?.cancel()
        countTask = nil
        if started { saveNow() }
        saveTask?.cancel()
        saveTask = nil
        resetFavoriteLog()
        responsiveness.stop()
        best.close()
        started = false
        currentRun = nil
        pinned = nil
    }

    var shareItems: [ShareItem] {
        favorites.compactMap { id in
            if let video = best.video(id) { return video.assetIdentifier.map { ShareItem.asset($0, isVideo: true) } }
            guard id.isPhotosAsset else { return nil }
            return .asset(String(id.rawValue.dropFirst(2)), isVideo: false)
        }
    }

    var allItems: [ShareItem] {
        picks.compactMap { id in
            if let video = best.video(id) { return video.assetIdentifier.map { ShareItem.asset($0, isVideo: true) } }
            guard id.isPhotosAsset else { return nil }
            return .asset(String(id.rawValue.dropFirst(2)), isVideo: false)
        }
    }
}

struct BestPhotosView: View {
    var onClose: () -> Void
    @State private var model: BestPhotosModel
    /// Ranked Days and Cards (cards and overnight days, which this screen does not read).
    @State private var showDaysAndCards = false
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Every way in opens here on today's dates (`BestPhotosRouting`).
    init(onClose: @escaping () -> Void, opening preset: BestPhotosRange.Preset = BestPhotosRouting.openingPreset) {
        self.onClose = onClose
        _model = State(initialValue: BestPhotosModel(opening: preset))
    }

    /// Opens on the given dates (a day of a trip, from Trips).
    init(onClose: @escaping () -> Void, range: BestPhotosRange) {
        self.onClose = onClose
        let model = BestPhotosModel()
        model.range = range
        _model = State(initialValue: model)
    }
    @State private var dates = SheetGate()
    @State private var customStart = Calendar.current.startOfDay(for: Date())
    @State private var customEnd = Calendar.current.startOfDay(for: Date())
    @State private var viewer: BestViewerTarget?
    @State private var highlights: BestVideoItem?
    @State private var share: [ShareItem]?
    @State private var shareIsNew = false
    @State private var showAlbumOption = false
    @State private var level = CullPhotosAccess.level
    /// Recent Runs: the run to rename (a sheet from this screen) and the run to take off the list (a dialog
    /// from this screen). Neither is attached to a row, which is rebuilt as the list changes.
    @State private var renaming: RunRenameTarget?
    @State private var removing: BestPhotosRun?

    private var earlierFavorites: Set<CullContentID> { Set(model.favoriteSplit.earlierFavorites) }

    var body: some View {
        let _ = SampleTicker.watch()
        let earlierSet = earlierFavorites
        NavigationStack {
            List {
                Section {
                    chips
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: Spacing.xs, leading: Spacing.l, bottom: Spacing.xs, trailing: Spacing.l))
                if !level.canRead {
                    Section {
                        Text("Best Photos reads your library on this device. Allow access to Photos to use it.")
                        Button("Allow Access to Photos\u{2026}") { Task { level = await CullPhotosAccess.request() } }
                    }
                    BestPhotosDaysAndCardsRow { showDaysAndCards = true }
                } else if !model.started {
                    Section {
                        Button("Find Best Photos") { model.start() }
                            .buttonStyle(StoryButtonStyle(primary: true))
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    } footer: {
                        Text("Judged on this device from sharpness, light, faces and framing; people looking at the camera rank higher. The number is new suggestions: favorites you already have in these dates are shown too. Nothing is changed until you tap \u{2665}.")
                    }
                    recentRuns
                    BestPhotosDaysAndCardsRow { showDaysAndCards = true }
                } else {
                    BestPhotosStatusSection(model: model)
                    ForEach(model.days) { day in
                        daySection(day, earlier: earlierSet)
                    }
                }
            }
            .modifier(ScrollActivity())
            .confirmationDialog(BestPhotosRunWording.removeTitle, isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible, presenting: removing) { run in
                Button(BestPhotosRunWording.removeButton, role: .destructive) { model.remove(run.id) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text(BestPhotosRunWording.removeMessage)
            }
            .navigationTitle("Best Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.close(); onClose() } label: { Image(systemName: "xmark").frame(width: HitTarget.minimum, height: HitTarget.minimum) }
                        .accessibilityLabel("Close")
                }
                ToolbarItem(placement: .topBarLeading) {
                    // Rebuilt only when what it offers changes: this screen re-renders with progress.
                    let newCount = model.favoriteSplit.newFavorites.count
                    StableMenu(key: "\(model.allItems.isEmpty)|\(model.newFavoriteItems.isEmpty)|\(newCount)") {
                        Button { presentAfterMenu { shareIsNew = false; share = model.allItems } } label: {
                            Label("Add All to an Album\u{2026}", systemImage: "rectangle.stack.badge.plus")
                        }
                        .disabled(model.allItems.isEmpty)
                        Button { presentAfterMenu { shareIsNew = true; share = model.newFavoriteItems } } label: {
                            Label(NewFavorites.addButton(count: newCount), systemImage: "heart.rectangle")
                        }
                        .disabled(model.newFavoriteItems.isEmpty)
                        Button { presentAfterMenu { showAlbumOption = true } } label: { Label("Album for New Favorites\u{2026}", systemImage: "gearshape") }
                    } label: {
                        Image(systemName: "ellipsis.circle").frame(width: HitTarget.minimum, height: HitTarget.minimum)
                    }
                    .equatable()
                    .accessibilityLabel("Album options")
                }
            }
            .safeAreaInset(edge: .bottom) { footer }
            .confirmationDialog(BestPhotosPlan.question(photos: model.askCount ?? 0).title,
                                isPresented: Binding(get: { model.askCount != nil }, set: { if !$0 { model.askCount = nil } }),
                                titleVisibility: .visible) {
                Button("Start") { model.run() }
                Button("Cancel", role: .cancel) { model.askCount = nil }
            } message: {
                Text(BestPhotosPlan.question(photos: model.askCount ?? 0).message)
            }
            .sheet(item: dates.binding) { _ in datesSheet }
            .background(PresentationProbe(box: dates.probe).frame(width: 0, height: 0).accessibilityHidden(true))
            .task {
                await model.loadRuns()
                // Screenshot mode only (`best-photos-full`): find the best of the synthetic library.
                if SampleMode.screen == .bestPhotosFull, !model.started { model.start() }
            }
            .sheet(item: $renaming) { target in
                BestPhotosRenameSheet(initial: target.title) { text in
                    model.rename(target.id, to: text)
                    renaming = nil
                } onCancel: {
                    renaming = nil
                }
            }
            .fullScreenCover(item: $viewer) { target in
                BestOfDayViewer(model: model.best, start: target.id, onClose: { viewer = nil })
            }
            .sheet(item: $highlights) { video in
                NavigationStack {
                    ScrollView { ClipFinderPanel(model: model.best.clipFinder(for: video), player: nil).padding(Spacing.l) }
                        .navigationTitle("Find Highlights")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { CloseButton { highlights = nil } } }
                }
            }
            .onChange(of: model.picks) { model.sync() }
            .onChange(of: model.favorites) { model.sync() }
            .onChange(of: model.best.settled) { model.updateFinishedState() }
            .sheet(isPresented: $showAlbumOption) { NewFavoritesAlbumSheet() }
            .bestPhotosDaysAndCardsCover(isPresented: $showDaysAndCards)
            .sheet(isPresented: Binding(get: { share != nil }, set: { if !$0 { share = nil } })) {
                if let share { ShareFlowView(items: share, captionFacts: captionFacts, forNewFavorites: shareIsNew) }
            }
        }
    }

    private var captionFacts: CaptionFacts {
        var facts = CaptionFacts()
        facts.date = model.range.start
        let items = share ?? []
        facts.videos = items.filter(\.isVideo).count
        facts.photos = items.count - facts.videos
        return facts
    }

    /// Side by side when both fit; stacked at large text (a chip's words are never broken).
    @ViewBuilder
    private var chips: some View {
        if typeSize.isAccessibilitySize {
            // Side by side, both chips were cut to their icon and "…" at the largest sizes.
            VStack(alignment: .leading, spacing: Spacing.s) {
                chipMenus
            }
        } else {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.s) {
                chipMenus
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: Spacing.s) {
                chipMenus
            }
        }
        }
    }

    /// Plain buttons that open one sheet. They were menus inside the list: every progress update
    /// rebuilt the row and closed the menu as it opened, so a date could not be chosen.
    @ViewBuilder
    private var chipMenus: some View {
        Button { openOptions() } label: {
            Label(model.range.label(), systemImage: "calendar").chipStyle()
        }
        .buttonStyle(.plain)
        .accessibilityHint("Choose the dates")
        Button { openOptions() } label: {
            Label("About \(model.amount) new", systemImage: "number").chipStyle()
        }
        .buttonStyle(.plain)
        .accessibilityHint("Choose how many photos")
    }

    private func openOptions() {
        let calendar = Calendar.current
        customStart = calendar.startOfDay(for: model.range.start)
        customEnd = BestPhotosDates.lastDay(of: model.range, calendar: calendar)
        dates.open()
    }

    private func setRange(_ range: BestPhotosRange) {
        // The open run is saved with its own dates first: closing after the change saved the new dates into it.
        let restart = model.started
        if restart { model.close() }
        model.range = range
        if restart { model.start() }
    }

    /// "Recent Runs": newest first. A finished run opens its picks; an unfinished one continues.
    @ViewBuilder
    private var recentRuns: some View {
        if !model.runs.isEmpty {
            Section {
                ForEach(model.runs) { run in
                    BestPhotosRunRow(run: run) { model.open(run) }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) { removing = run } label: { Label("Remove", systemImage: "minus.circle") }
                            Button { renaming = RunRenameTarget(id: run.id, title: run.title ?? "") } label: { Label("Rename", systemImage: "pencil") }
                                .tint(Color.dsFill)
                        }
                }
            } header: {
                Text(BestPhotosRunWording.sectionTitle).sectionLabel()
            }
        }
    }

    private func daySection(_ day: BestPhotosPlan.Day, earlier: Set<CullContentID>) -> some View {
        Section {
            if !day.ids.isEmpty {
                BestPhotosDayContent(best: model.best, day: day, earlier: Set(day.ids.filter { earlier.contains($0) }),
                                     reason: model.reason(for: day.ids.first)) { id in
                    if let video = model.best.video(id) { highlights = video } else { viewer = BestViewerTarget(id: id) }
                }
                .equatable()
            }
        } header: {
            HStack(alignment: .firstTextBaseline) {
                Text(day.date == .distantPast ? "No date" : StorySuggester.dayName(day.date, now: Date(), calendar: .current))
                    .sectionLabel()
                Spacer()
                Text("\(day.ids.count) suggested").readout(.caption).textCase(nil).foregroundStyle(Color.dsSecondaryLabel)
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if model.started, !model.picks.isEmpty {
            VStack(spacing: Spacing.xs) {
                Text("A heart sets Favorite in Photos. Image files are not changed.")
                    .font(.footnote).foregroundStyle(.secondary)
                let split = model.favoriteSplit
                Text(NewFavorites.note(new: split.newFavorites.count, earlier: split.earlierFavorites.count))
                    .font(.footnote).foregroundStyle(.secondary)
                if let note = model.autoNote {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                }
                if let problem = model.autoProblem {
                    Label(problem, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(StatusStyle.red)
                }
                Button(BestPhotosPlan.mainAction(favorites: model.favorites.count, picked: model.picks.count)) {
                    shareIsNew = false
                    share = model.favorites.isEmpty ? model.allItems : model.shareItems
                }
                .buttonStyle(StoryButtonStyle(primary: true))
                if let note = NewFavorites.mainActionNote(new: split.newFavorites.count, earlier: split.earlierFavorites.count) {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                Button(NewFavorites.addButton(count: split.newFavorites.count)) { shareIsNew = true; share = model.newFavoriteItems }
                    .buttonStyle(.bordered)
                    .disabled(model.newFavoriteItems.isEmpty)
            }
            .padding(Spacing.l)
            .background(.bar)
        }
    }

    private var datesSheet: some View {
        NavigationStack {
            Form {
                Section(header: Text("Dates").sectionLabel()) {
                    ForEach(BestPhotosRange.Preset.allCases.filter { $0 != .lastTrip }) { preset in
                        Button(preset.label) {
                            if let range = BestPhotosRange.preset(preset, now: Date()) { setRange(range) }
                            dates.close()
                        }
                    }
                }
                Section(header: Text("Your Own Dates").sectionLabel()) {
                    DatePicker("From", selection: $customStart, in: ...Date(), displayedComponents: .date)
                    DatePicker("To", selection: $customEnd, in: ...Date(), displayedComponents: .date)
                    Button("Use These Dates") {
                        setRange(BestPhotosDates.range(from: customStart, to: customEnd, calendar: .current))
                        dates.close()
                    }
                }
                Section(header: Text("How Many").sectionLabel()) {
                    Picker("Photos", selection: Binding(get: { model.amount }, set: { model.amount = $0 })) {
                        ForEach(BestPhotosPlan.amounts, id: \.self) { Text("About \($0) new").tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
            .navigationTitle("Dates and Amount")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dates.close() } }
            }
        }
        .presentationDetents([.large])
    }
}

/// One day's picks: a large tile and four small ones, then the rest. It is redrawn only when its own inputs
/// change (the day's list, which of its photos were favorites before, the reason, the model), not on every
/// progress step of the analysis.
struct BestPhotosDayContent: View, Equatable {
    let best: BestOfDayModel
    let day: BestPhotosPlan.Day
    let earlier: Set<CullContentID>
    let reason: String?
    var onOpen: (CullContentID) -> Void

    static func == (lhs: BestPhotosDayContent, rhs: BestPhotosDayContent) -> Bool {
        lhs.best === rhs.best && lhs.key == rhs.key
    }

    var key: BestPhotosDayKey { BestPhotosDayKey(day: day, earlier: earlier, reason: reason) }

    var body: some View {
        if let first = day.ids.first {
            VStack(alignment: .leading, spacing: Spacing.s) {
                HStack(alignment: .top, spacing: Spacing.s) {
                    tile(first, side: 180)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: Spacing.s)], spacing: Spacing.s) {
                        ForEach(day.ids.dropFirst().prefix(4), id: \.self) { tile($0, side: 84) }
                    }
                }
                if let reason {
                    Text(reason).font(.footnote).foregroundStyle(.secondary)
                }
                if day.ids.count > 5 {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: Spacing.s)], spacing: Spacing.s) {
                        ForEach(day.ids.dropFirst(5), id: \.self) { tile($0, side: 84) }
                    }
                }
            }
            .padding(.vertical, Spacing.xs)
        }
    }

    private func tile(_ id: CullContentID, side: CGFloat) -> some View {
        BestPhotosTile(model: best, id: id, side: side, earlierFavorite: earlier.contains(id)) { onOpen(id) }
            .equatable()
    }
}

/// A tile: the photo (or video with its length), a heart; no numbers. Equal while its photo, size and caption
/// are the same, so a list update does not redraw every tile; the photo, the heart and the video badge still
/// update themselves when their own data change.
struct BestPhotosTile: View, Equatable {
    let model: BestOfDayModel
    let id: CullContentID
    let side: CGFloat
    /// A favorite before this run: a quiet caption, so the new hearts stand out.
    var earlierFavorite = false
    var onOpen: () -> Void
    @State private var image: UIImage?

    init(model: BestOfDayModel, id: CullContentID, side: CGFloat, earlierFavorite: Bool = false, onOpen: @escaping () -> Void) {
        self.model = model
        self.id = id
        self.side = side
        self.earlierFavorite = earlierFavorite
        self.onOpen = onOpen
        // A picture already held is there on the first frame (no grey square while scrolling back).
        _image = State(initialValue: model.cachedImage(id, grid: side < 300))
    }

    static func == (lhs: BestPhotosTile, rhs: BestPhotosTile) -> Bool {
        lhs.model === rhs.model && lhs.key == rhs.key
    }

    var key: BestPhotosTileKey { BestPhotosTileKey(id: id, side: side, earlierFavorite: earlierFavorite) }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Button(action: onOpen) {
                ZStack(alignment: .bottomLeading) {
                    Group {
                        if let image { Image(uiImage: image).resizable().scaledToFill() } else { Color.secondary.opacity(0.15) }
                    }
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
                    if earlierFavorite {
                        Text(NewFavorites.earlierCaption)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .overPhotoBackground(Capsule())
                            .foregroundStyle(.white)
                            .padding(Spacing.xs)
                            .frame(width: side, height: side, alignment: .topLeading)
                            .accessibilityLabel("Was a favorite before")
                            .allowsHitTesting(false)
                    }
                    if let video = model.video(id) {
                        Label(StoryText.clock(video.duration), systemImage: "video.fill")
                            .font(.caption2.weight(.semibold).monospaced())
                            .padding(Spacing.xs)
                            .background(.black.opacity(0.55), in: Capsule())
                            .foregroundStyle(.white)
                            .padding(Spacing.xs)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.video(id) != nil ? "Video. Find Highlights" : "Photo. Show its evidence")
            BestHeartButton(model: model, id: id, size: 48)
                .scaleEffect(side < 100 ? 0.75 : 1)
        }
        .frame(width: side, height: side)
        .task(id: id) {
            if image != nil { return }
            // Leaving the screen cancels this, and the request in Photos with it.
            let loaded = await model.image(id, grid: side < 300)
            if !Task.isCancelled, let loaded { image = loaded }
        }
    }
}

// MARK: - Progress (its own small views, so a progress step does not redraw the list)

/// The progress rows, the summary and the optional responsiveness line. They read the progress themselves.
private struct BestPhotosStatusSection: View {
    let model: BestPhotosModel

    var body: some View {
        Section {
            if model.best.isRefreshingFaces && !model.paused {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    let total = model.best.gazeTotal
                    StatusLabel(kind: .running, text: GazeRefresh.progressLine(photos: total),
                                progress: total > 0 ? Double(model.best.gazeDone) / Double(total) : nil)
                    TimeEstimateText(estimate: model.best.gazeEstimate)
                    Button("Pause") { model.pause() }
                        .buttonStyle(.bordered)
                }
            } else if model.best.isRunning && !model.paused {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    if let progress = model.best.photoProgress {
                        StatusLabel(kind: .running, text: CullProgressWording.line(loading: false, done: progress.done, total: progress.total),
                                    progress: CullProgressWording.fraction(loading: false, done: progress.done, total: progress.total))
                    } else {
                        StatusLabel(kind: .running, text: "Analyzing\u{2026}")
                    }
                    Button("Pause") { model.pause() }
                        .buttonStyle(.bordered)
                }
                .onChange(of: model.best.session.progressDone) { model.noteProgress() }
            } else if model.paused {
                HStack {
                    StatusLabel(kind: .paused)
                    Spacer()
                    Button("Resume") { model.run() }.buttonStyle(.bordered)
                }
            }
            if model.best.hasResults {
                if model.picks.isEmpty && !model.best.isRunning {
                    Text("No photos or videos in these dates.").foregroundStyle(.secondary)
                } else if !model.picks.isEmpty {
                    Text(model.summary).font(.subheadline)
                }
            }
            if let missing = model.missingLine {
                Text(missing).font(.footnote).foregroundStyle(.secondary)
            }
            if ResponsivenessSetting.isOn {
                ResponsivenessLine(monitor: model.responsiveness)
            }
        }
    }
}

private struct ResponsivenessLine: View {
    let monitor: ResponsivenessMonitor

    var body: some View {
        Text(monitor.line)
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("bestphotos.responsiveness")
    }
}

// MARK: - Recent Runs

private struct RunRenameTarget: Identifiable {
    let id: UUID
    let title: String
}

private struct BestPhotosRunRow: View {
    let run: BestPhotosRun
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                if let title = run.title {
                    Text(title).font(.headline)
                    Text(BestPhotosRunWording.line(run)).font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text(BestPhotosRunWording.line(run)).font(.subheadline)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(BestPhotosRunWording.accessibility(run))
        .accessibilityHint(run.isFinished ? "Shows these photos again" : "Continues the analysis")
    }
}

private struct BestPhotosRenameSheet: View {
    var onSave: (String) -> Void
    var onCancel: () -> Void
    @State private var text: String

    init(initial: String, onSave: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.onSave = onSave
        self.onCancel = onCancel
        _text = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(BestPhotosRunWording.renamePlaceholder, text: $text)
                        .submitLabel(.done)
                        .onSubmit { onSave(text) }
                } footer: {
                    Text(BestPhotosRunWording.renameFooter)
                }
            }
            .navigationTitle(BestPhotosRunWording.renameTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { onSave(text) } }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Gentle while scrolling

/// Tells `GentleScroll` when the list is scrolled (iOS 18 and later: the scroll phase; before that: a drag
/// that runs alongside the list's own gestures).
private struct ScrollActivity: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, newPhase in
                GentleScroll.shared.scrollChanged(active: newPhase != .idle)
            }
        } else {
            content.simultaneousGesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { _ in GentleScroll.shared.dragMoved() }
                    .onEnded { _ in GentleScroll.shared.scrollChanged(active: false) }
            )
        }
    }
}

private extension View {
    func chipStyle() -> some View {
        // Two lines at most: one line cut "About 40 new" to "About 4…" at the largest sizes.
        lineLimit(2)
            .minimumScaleFactor(0.7)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, Spacing.m)
            .frame(minHeight: 36)
            .background(Color.dsInset, in: Capsule())
            .contentShape(Capsule().inset(by: -4))
            .accessibilityIdentifier("bestphotos.chip")
    }
}
