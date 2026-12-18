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
        var result: [CullContentID: Date] = [:]
        for item in best.session.items { if let date = item.captureDate { result[item.id] = date } }
        for video in best.videos { if let date = video.date { result[video.id] = date } }
        return result
    }

    var picks: [CullContentID] {
        BestPhotosPlan.choose(best.visible.map(\.id), dates: dates, amount: amount, minPerDay: 2)
    }

    var days: [BestPhotosPlan.Day] { BestPhotosPlan.days(picks, dates: dates) }

    var favorites: [CullContentID] { picks.filter { best.isFavorite($0) } }

    var summary: String {
        BestPhotosPlan.summary(picked: picks.count, photos: photoCount, videos: videoCount, days: days)
    }

    func suggestion(_ id: CullContentID) -> BestSuggestion? { best.visible.first { $0.id == id } }

    /// Counts the range, asks first when it is large, then starts.
    func start() {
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
    @State private var level = CullPhotosAccess.level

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
                            Text("Judged on this device from sharpness, light, faces and framing. Nothing is changed until you tap \u{2665}.")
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
                        Button { share = model.allItems } label: { Label("Add All to an Album\u{2026}", systemImage: "rectangle.stack.badge.plus") }
                            .disabled(model.allItems.isEmpty)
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
            .sheet(isPresented: Binding(get: { share != nil }, set: { if !$0 { share = nil } })) {
                if let share { ShareFlowView(items: share, captionFacts: captionFacts) }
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
            Label("About \(model.amount)", systemImage: "number").chipStyle()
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
        BestPhotosTile(model: model.best, id: id, side: side) {
            if let video = model.best.video(id) { highlights = video } else { viewer = BestViewerTarget(id: id) }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if model.started, !model.picks.isEmpty {
            VStack(spacing: Spacing.xs) {
                Text("A heart sets Favorite in Photos. Image files are not changed.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button(BestPhotosPlan.mainAction(favorites: model.favorites.count, picked: model.picks.count)) {
                    share = model.favorites.isEmpty ? model.allItems : model.shareItems
                }
                .buttonStyle(StoryButtonStyle(primary: true))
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
                        ForEach(BestPhotosPlan.amounts, id: \.self) { Text("About \($0)").tag($0) }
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
