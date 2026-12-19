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

    init(now: Date = Date()) {
        best = BestOfDayModel()
        range = BestPhotosRange.preset(.today, now: now) ?? BestPhotosRange(start: now, end: now)
        if !SampleMode.isActive, let saved = BestPhotosUnfinished.load() {
            range = BestPhotosRange(start: saved.start, end: saved.end)
            amount = saved.amount
            unfinished = saved
        }
    }

    /// The request that was still running when the app last stopped, until it is started or closed.
    private(set) var unfinished: BestPhotosUnfinished?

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
    var picks: [CullContentID] {
        let ranked = best.visible.map(\.id)
        baseline.value.observe(ranked) { best.isFavorite($0) }
        return BestPhotosPlan.choosePlusFavorites(ranked, dates: dates, amount: amount, minPerDay: 2,
                                                  existingFavorites: baseline.value.favorites)
    }

    /// How many shown photos were favorites before the run.
    var earlierFavoriteCount: Int { picks.filter { baseline.value.favorites.contains($0) }.count }

    var days: [BestPhotosPlan.Day] { BestPhotosPlan.days(picks, dates: dates) }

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
    }

    // MARK: Automatic album (option, off by default). It runs when the heart is tapped.

    /// Picks already handed to the album step this run, so a heart is never added twice.
    private var autoHandled = Set<CullContentID>()
    private var autoQueue: [String] = []
    private var autoDraining = false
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
        Task { await drainAutoQueue(title: title) }
    }

    private func drainAutoQueue(title: String) async {
        while !autoQueue.isEmpty && !autoFailed {
            let batch = autoQueue
            autoQueue = []
            let target = await CollectionAlbums.target(title)
            guard let album = target.album else {
                failAuto("Not added to the album: \(target.problem ?? "the album could not be used.")")
                break
            }
            do {
                let added = try await CollectionAlbums.add(batch, to: album)
                autoAdded += added.count
                autoNote = autoAdded > 0 ? NewFavoritesAlbumSettings.addedNote(count: autoAdded, title: title) : nil
            } catch {
                failAuto("Not added to the album: \(error.localizedDescription)")
            }
        }
        autoDraining = false
    }

    /// Stops adding for this run and says so once. The hearts stay; the manual button still works.
    private func failAuto(_ message: String) {
        autoFailed = true
        autoQueue = []
        autoProblem = message
    }

    private func resetFavoriteLog() {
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

    func suggestion(_ id: CullContentID) -> BestSuggestion? { best.visible.first { $0.id == id } }

    /// Counts the range, asks first when it is large, then starts.
    func start() {
        resetFavoriteLog()
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@", range.start as NSDate, range.end as NSDate)
        let assets = PHAsset.fetchAssets(with: options)
        photoCount = assets.countOfAssets(with: .image)
        videoCount = assets.countOfAssets(with: .video)
        if photoCount > BestPhotosPlan.askAbove {
            askCount = photoCount
        } else {
            run()
        }
    }

    func run() {
        askCount = nil
        paused = false
        started = true
        unfinished = nil
        if !SampleMode.isActive {
            BestPhotosUnfinished(start: range.start, end: range.end, amount: amount).save()
        }
        best.category = .all
        best.settings.listLength = max(amount * 3, amount + 20)
        // Best Photos favours people who look at the camera (BestPeoplePreference.swift); Best of the Day does not.
        best.settings.peopleBonus = BestPhotosPeople.strength
        best.settings.peopleShareFloor = BestPhotosPeople.minimumShare
        let calendar = Calendar.current
        if range.days(calendar) == 1 {
            best.start(photos: .day(calendar.startOfDay(for: range.start)))
        } else {
            best.start(photos: .dateRange(range.start, range.end))
        }
    }

    func pause() {
        paused = true
        best.stop()
    }

    func close() {
        resetFavoriteLog()
        best.close()
        started = false
        unfinished = nil
        if !SampleMode.isActive { BestPhotosUnfinished.clear() }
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
    @State private var model = BestPhotosModel()
    @State private var dates = SheetGate()
    @State private var customStart = Calendar.current.startOfDay(for: Date())
    @State private var customEnd = Calendar.current.startOfDay(for: Date())
    @State private var viewer: BestViewerTarget?
    @State private var highlights: BestVideoItem?
    @State private var share: [ShareItem]?
    @State private var shareIsNew = false
    @State private var showAlbumOption = false
    @State private var level = CullPhotosAccess.level

    private var earlierFavorites: Set<CullContentID> { Set(model.favoriteSplit.earlierFavorites) }

    var body: some View {
        let _ = SampleTicker.watch()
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
                } else if !model.started {
                    Section {
                        Button("Find Best Photos") { model.start() }
                            .buttonStyle(StoryButtonStyle(primary: true))
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            if let saved = model.unfinished {
                                Text(BestPhotosUnfinished.note(saved))
                                    .foregroundStyle(.primary)
                            }
                            Text("Judged on this device from sharpness, light, faces and framing; people looking at the camera rank higher. The number is new suggestions: favorites you already have in these dates are shown too. Nothing is changed until you tap \u{2665}.")
                        }
                    }
                } else {
                    status
                    ForEach(model.days) { day in
                        daySection(day)
                    }
                }
            }
            .navigationTitle("Best Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.close(); onClose() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                        .accessibilityLabel("Close")
                }
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button { shareIsNew = false; share = model.allItems } label: { Label("Add All to an Album\u{2026}", systemImage: "rectangle.stack.badge.plus") }
                            .disabled(model.allItems.isEmpty)
                        Button { shareIsNew = true; share = model.newFavoriteItems } label: {
                            Label(NewFavorites.addButton(count: model.favoriteSplit.newFavorites.count), systemImage: "heart.rectangle")
                        }
                        .disabled(model.newFavoriteItems.isEmpty)
                        Button { showAlbumOption = true } label: { Label("Album for New Favorites\u{2026}", systemImage: "gearshape") }
                    } label: {
                        Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("More")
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
                // Screenshot mode only (`best-photos-full`): find the best of the synthetic library.
                if SampleMode.screen == .bestPhotosFull, !model.started { model.start() }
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
            .sheet(isPresented: $showAlbumOption) { NewFavoritesAlbumSheet() }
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
    private var chips: some View {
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
        model.range = range
        if model.started {
            model.close()
            model.start()
        }
    }

    @ViewBuilder
    private var status: some View {
        Section {
            if model.best.isRunning && !model.paused {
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
        }
    }

    private func daySection(_ day: BestPhotosPlan.Day) -> some View {
        Section {
            if let first = day.ids.first {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    HStack(alignment: .top, spacing: Spacing.s) {
                        tile(first, side: 180)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: Spacing.s)], spacing: Spacing.s) {
                            ForEach(day.ids.dropFirst().prefix(4), id: \.self) { tile($0, side: 84) }
                        }
                    }
                    if let reason = model.suggestion(first)?.reason {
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
        } header: {
            HStack {
                Text(day.date == .distantPast ? "No date" : StorySuggester.dayName(day.date, now: Date(), calendar: .current))
                Spacer()
                Text("\(day.ids.count) suggested").textCase(nil)
            }
        }
    }

    private func tile(_ id: CullContentID, side: CGFloat) -> some View {
        BestPhotosTile(model: model.best, id: id, side: side, earlierFavorite: earlierFavorites.contains(id)) {
            if let video = model.best.video(id) { highlights = video } else { viewer = BestViewerTarget(id: id) }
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
                Section("Dates") {
                    ForEach(BestPhotosRange.Preset.allCases.filter { $0 != .lastTrip }) { preset in
                        Button(preset.label) {
                            if let range = BestPhotosRange.preset(preset, now: Date()) { setRange(range) }
                            dates.close()
                        }
                    }
                }
                Section("Your Own Dates") {
                    DatePicker("From", selection: $customStart, in: ...Date(), displayedComponents: .date)
                    DatePicker("To", selection: $customEnd, in: ...Date(), displayedComponents: .date)
                    Button("Use These Dates") {
                        setRange(BestPhotosDates.range(from: customStart, to: customEnd, calendar: .current))
                        dates.close()
                    }
                }
                Section("How Many") {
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

/// A tile: the photo (or video with its length), a heart; no numbers.
struct BestPhotosTile: View {
    let model: BestOfDayModel
    let id: CullContentID
    let side: CGFloat
    /// A favorite before this run: a quiet caption, so the new hearts stand out.
    var earlierFavorite = false
    var onOpen: () -> Void
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Button(action: onOpen) {
                ZStack(alignment: .bottomLeading) {
                    Group {
                        if let image { Image(uiImage: image).resizable().scaledToFill() } else { Color.secondary.opacity(0.15) }
                    }
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    if earlierFavorite {
                        Text(NewFavorites.earlierCaption)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .overPhotoBackground(Capsule())
                            .foregroundStyle(.white)
                            .padding(4)
                            .frame(width: side, height: side, alignment: .topLeading)
                            .accessibilityLabel("Was a favorite before")
                            .allowsHitTesting(false)
                    }
                    if let video = model.video(id) {
                        Label(StoryText.clock(video.duration), systemImage: "video.fill")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .padding(4)
                            .background(.black.opacity(0.55), in: Capsule())
                            .foregroundStyle(.white)
                            .padding(4)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.video(id) != nil ? "Video. Find Highlights" : "Photo. Show its evidence")
            BestHeartButton(model: model, id: id, size: 48)
                .scaleEffect(side < 100 ? 0.75 : 1)
        }
        .frame(width: side, height: side)
        .task(id: id) { image = await model.image(id, grid: side < 300) }
    }
}

private extension View {
    func chipStyle() -> some View {
        lineLimit(1)
            .minimumScaleFactor(0.7)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, Spacing.m)
            .frame(minHeight: 36)
            .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
            .contentShape(Capsule().inset(by: -4))
            .accessibilityIdentifier("bestphotos.chip")
    }
}
