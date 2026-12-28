import SwiftUI

/// Library Analysis: the run's progress and controls, then what it found so far (usable while it runs):
/// focal lengths, most used cameras and lenses (each counted three ways), suggested favorites, slide
/// backgrounds and a few other numbers. Opened from Library Tools and from the Today page.
struct LibraryAnalysisView: View {
    @State private var model: LibraryAnalysisModel
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(LibraryAnalysisSettings.backgroundKey) private var runsInBackground = true
    @AppStorage(LibraryAnalysisSettings.chargingKey) private var onlyWhenCharging = false
    @State private var confirmStartOver = false
    /// Sample mode: scroll to this card after appearing.
    private let scrollTarget: String?
    static let camerasAnchor = "cameras"

    @MainActor
    init(model: LibraryAnalysisModel = .shared, scrollTarget: String? = nil) {
        _model = State(initialValue: model)
        self.scrollTarget = scrollTarget
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.l) {
                statusCard
                if let message = model.message {
                    Banner(kind: .info, message: message, onDismiss: { model.message = nil })
                }
                if model.results.stats.isEmpty {
                    if model.access != .none {
                        EmptyStateView(symbol: "chart.bar.xaxis", title: "No results yet",
                                       message: model.isRunning ? "The first numbers appear after the first photos are analyzed."
                                                                : "Start the analysis to see your focal lengths, cameras, lenses and more.")
                    }
                } else {
                    results
                }
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.m)
            .dsReadableWidth()
        }
        .task {
            guard let scrollTarget else { return }
            try? await Task.sleep(nanoseconds: 800_000_000)
            proxy.scrollTo(scrollTarget, anchor: .top)
        }
        }
        .background(Color.dsBackground)
        .navigationTitle(LibraryAnalysisWording.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.appeared() }
        .onChange(of: scenePhase) { _, phase in model.sceneChanged(phase) }
        .confirmationDialog("Start over?", isPresented: $confirmStartOver, titleVisibility: .visible) {
            Button("Start Over", role: .destructive) { model.startOver() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This forgets the analysis kept by this app and reads every photo again. Your photos are not changed.")
        }
    }

    // MARK: Status and controls

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("Progress").sectionLabel()
            Text(LibraryAnalysisWording.progressLine(model.progress))
                .readout(.figure)
                .fixedSize(horizontal: false, vertical: true)
            if model.progress.total > 0 {
                ProgressView(value: model.progress.fraction)
                    .tint(.accentColor)
                    .accessibilityLabel("Photos analyzed")
                    .accessibilityValue(LibraryAnalysisWording.progressLine(model.progress))
            }
            Text(LibraryAnalysisWording.status(state: model.state, progress: model.progress, isRunning: model.isRunning,
                                               access: model.access))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            details
            switch model.access {
            case .none:
                Banner(kind: .warning, message: LibraryAnalysisWording.noAccess)
            case .limited:
                Text(LibraryAnalysisWording.limitedAccess)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .full:
                EmptyView()
            }
            controls
            Divider()
            Toggle("Continue in the Background", isOn: Binding(get: { runsInBackground }, set: {
                runsInBackground = $0
                model.setRunsInBackground($0)
            }))
            .frame(minHeight: HitTarget.minimum)
            if runsInBackground {
                Toggle("Only When Charging", isOn: Binding(get: { onlyWhenCharging }, set: {
                    onlyWhenCharging = $0
                    model.setOnlyWhenCharging($0)
                }))
                .frame(minHeight: HitTarget.minimum)
            }
            Text(runsInBackground
                 ? "iOS picks the time, usually while the device is idle. It never uses the network and never downloads from iCloud."
                 : "It runs only while the app is open.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Spacing.l)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    @ViewBuilder
    private var details: some View {
        let lines = detailLines
        if !lines.isEmpty {
            LAFactList(lines: lines)
                .font(.footnote)
        }
    }

    private var detailLines: [LAFactList.Line] {
        let progress = model.progress
        var lines: [LAFactList.Line] = []
        if progress.notOnDevice > 0 {
            lines.append(.init(id: "icloud", title: "Not on this device", value: LibraryAnalysisWording.notOnDevice(progress.notOnDevice)))
        }
        if progress.failed > 0 {
            lines.append(.init(id: "failed", title: "Could not read", value: LibraryAnalysisWording.failed(progress.failed)))
        }
        if let updated = progress.lastUpdate ?? model.state.lastUpdate {
            lines.append(.init(id: "updated", title: "Last update", value: updated.formatted(.relative(presentation: .named))))
        }
        return lines
    }

    @ViewBuilder
    private var controls: some View {
        if model.isRunning {
            Button { model.pause() } label: { Label("Pause", systemImage: "pause.fill") }
                .buttonStyle(.dsSecondary)
        } else {
            let title: String = {
                switch model.state.phase {
                case .idle: return "Start"
                case .paused, .running: return "Resume"
                case .finished: return "Look for New Photos"
                }
            }()
            Button { model.start() } label: { Label(title, systemImage: model.state.phase == .finished ? "arrow.clockwise" : "play.fill") }
                .buttonStyle(.dsPrimary)
                .disabled(!model.canStart)
        }
    }

    // MARK: Results

    @ViewBuilder
    private var results: some View {
        let stats = model.results.stats
        let current = stats.mode(model.mode)

        Picker("Count", selection: $model.mode) {
            ForEach(LAStatsMode.allCases) { mode in
                Text(mode.title).tag(mode).accessibilityLabel(mode.accessibilityTitle)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel("Count")

        LACard(label: "Focal Lengths", sentence: LAStatsWording.focalHeadline(current, mode: model.mode),
               note: LAStatsWording.basis(stats)) {
            LABarChart(bars: current.focalBars, accessibilityTitle: "Focal lengths, 35 mm equivalent, " + model.mode.accessibilityTitle)
            if let compare = LAStatsWording.favoritesCompared(all: stats.mode(.all), favorites: stats.mode(.favorites)) {
                Text(compare)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        LACard(label: "Most Used Cameras", sentence: LAStatsWording.camerasHeadline(current, mode: model.mode)) {
            LARankedList(items: current.cameras)
        }
        .id(Self.camerasAnchor)

        LACard(label: "Most Used Lenses", sentence: LAStatsWording.lensesHeadline(current, mode: model.mode),
               note: "Each built-in lens of a phone counts as its own lens.") {
            LARankedList(items: current.lenses)
        }

        suggestionCards

        if !stats.years.isEmpty {
            LACard(label: "Photos per Year", sentence: LAStatsWording.yearsHeadline(stats.years)) {
                LABarChart(bars: stats.yearBars, height: 90, accessibilityTitle: "Photos per year")
                LAFactList(lines: stats.years.prefix(12).map { line in
                    LAFactList.Line(id: "\(line.year)", title: line.year == 0 ? "No date" : String(line.year),
                                    value: [LAStatsWording.grouped(line.photos) + " photos", line.topCamera].compactMap { $0 }.joined(separator: " \u{00B7} "))
                })
            }
        }

        LACard(label: "When You Shoot", sentence: LAStatsWording.hoursHeadline(stats.hours), note: LAStatsWording.burstsHeadline(stats)) {
            LABarChart(bars: stats.hourBars, height: 70, accessibilityTitle: "Photos by hour of the day", labelEvery: 6)
        }

        let keepers = [LAStatsWording.keepersHeadline(stats), LAStatsWording.focalKeepersHeadline(stats)].compactMap { $0 }
        if !keepers.isEmpty || !stats.favoriteRateByCamera.isEmpty {
            LACard(label: "Where Your Favorites Come From", sentence: keepers.first,
                   note: keepers.count > 1 ? keepers[1] : nil) {
                LAFactList(lines: stats.favoriteRateByCamera.filter { $0.photos >= 20 }.prefix(5).map { line in
                    LAFactList.Line(id: line.name, title: line.name,
                                    value: "\(LAStatsWording.percent(line.rate)) favorites of \(LAStatsWording.grouped(line.photos))")
                })
            }
        }

        if !stats.apertures.isEmpty || !stats.isoRanges.isEmpty {
            LACard(label: "Settings", sentence: LAStatsWording.apertureHeadline(stats), note: LAStatsWording.isoHeadline(stats)) {
                LARankedList(items: Array(stats.apertures.prefix(4)))
                if !stats.isoRanges.isEmpty {
                    Divider()
                    LARankedList(items: stats.isoRanges)
                }
            }
        }

        Button(role: .destructive) { confirmStartOver = true } label: {
            Text("Start Over")
        }
        .buttonStyle(.dsSecondary)
        .disabled(model.isRunning || model.isSample)
        Text("Everything here is worked out on this device. Library Analysis only reads your photos; it changes Photos only when you tap Favorite or Add to Album.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var suggestionCards: some View {
        let favorites = model.visibleFavorites(year: nil)
        NavigationLink {
            LASuggestedFavoritesView(model: model)
        } label: {
            LASuggestionPreview(label: LASuggestionWording.favoritesTitle,
                                sentence: LASuggestionWording.favoritesHeadline(favorites.count, years: LASuggestions.years(favorites).count),
                                items: Array(favorites.prefix(4)), images: model.images)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the suggested favorites")

        let slides = model.visibleSlides(year: nil)
        NavigationLink {
            LASlideBackgroundsView(model: model)
        } label: {
            LASuggestionPreview(label: LASuggestionWording.slidesTitle, sentence: LASuggestionWording.slidesHeadline(slides.count),
                                items: Array(slides.prefix(4)), images: model.images)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the slide backgrounds")
    }
}

/// A card that opens a grid: label, sentence, four small pictures.
struct LASuggestionPreview: View {
    let label: String
    let sentence: String
    let items: [LASuggestion]
    let images: LAImageSource

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack {
                Text(label).sectionLabel()
                Spacer()
                Image(systemName: "chevron.forward").foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            Text(sentence)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
            if !items.isEmpty {
                HStack(spacing: Spacing.xs) {
                    ForEach(items) { item in
                        LAThumb(id: item.id, images: images, aspect: 1)
                    }
                    ForEach(items.count..<max(items.count, 4), id: \.self) { _ in Color.clear.aspectRatio(1, contentMode: .fit) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.l)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A picture from an `LAImageSource`, filling its frame.
struct LAThumb: View {
    let id: String
    let images: LAImageSource
    var aspect: CGFloat = 1
    var side: CGFloat = 240
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?

    var body: some View {
        Color.dsInset
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(.tertiary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.thumbnail, style: .continuous))
            .accessibilityHidden(true)
            .task(id: id) { image = await images.image(id, side: side * scale) }
    }
}
