import SwiftUI

// The Home tab: a few cards of what is going on now (each hidden with nothing to say), one row for each
// other place in the app with an "i" saying what you can do there, and the version line at the bottom.
// Words and the rules for which cards show are in Core/Shell/HomeWording.swift. Home only reads state the
// app already holds (the importer, the activity list, In This App's list) plus the cull and Library
// Analysis records, off the main thread; it never starts a scan, an analysis or a Photos request.

@MainActor
struct HomeView: View {
    @Bindable var app: AppModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    private var model: HomeDashboardModel { .shared }
    private var center: ActivityCenter { .shared }
    private var importer: ImporterModel { app.importer }

    var body: some View {
        NavigationStack {
            let imports = importRows
            let ready = readyRows(excluding: imports)
            let kept = keptCounts
            let state = HomeDashboardState(imports: imports.count,
                                           activityKinds: center.activities.map(\.kind),
                                           readyToImport: ready.map(\.name),
                                           needs: model.data.needs,
                                           libraryAnalysis: model.data.libraryAnalysis,
                                           keptInApp: kept.total,
                                           receiverCameraReady: ready.contains { $0.place == .camera(.sony) })
            let cards = HomeDashboardRule.cards(state)
            ScrollViewReader { proxy in
            List {
                if HomeDashboardRule.showsNothingRunning(cards) {
                    Section { nothingRunningRow }
                }
                ForEach(cards, id: \.self) { card in
                    switch card {
                    case .imports: importsSection(imports)
                    case .running: runningSection(HomeDashboardRule.runningKinds(state))
                    case .ready: readySection(ready)
                    case .cull: cullSection(state.needs)
                    case .libraryAnalysis: libraryAnalysisSection(state.libraryAnalysis)
                    case .keptInApp: keptSection(kept)
                    }
                }
                goToSection
                versionSection
            }
            .task {
                // Screenshot mode only: the end of the page (Go To rows and the version line).
                // home-info: the row whose "i" opens by itself is brought on screen first.
                guard SampleMode.screen == .homeScrolled || HomeSamples.openInfo != nil else { return }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if let row = HomeSamples.openInfo {
                    proxy.scrollTo(row, anchor: .center)
                } else {
                    proxy.scrollTo(HomeView.versionID, anchor: .bottom)
                }
            }
            }
            // The version line scrolls clear of the tab bar and the activity pill (as on Import's list).
            .contentMargins(.bottom, Spacing.xxl + Spacing.xl, for: .scrollContent)
            .navigationTitle(HomeWording.title)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { RootMoreMenu(app: app) }
            }
            .task(id: refreshKey) { await model.load(refreshKey) }
        }
        .onAppear {
            // The app opened on Import before Home was added, and Import's list starts the importer (the
            // import history, unfinished imports and, once allowed, cards on a cable). The same call here
            // keeps that at launch; it asks for nothing new.
            importer.start()
        }
    }

    // MARK: Dashboard

    private var nothingRunningRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            Image(systemName: "checkmark.circle")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 28)
                .accessibilityHidden(true)
            Text(HomeWording.nothingRunning)
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .combine)
    }

    private func importsSection(_ rows: [ImportInProgressRow]) -> some View {
        Section {
            ForEach(rows) { row in
                Button {
                    app.open(row.canOpen ? .importSource(row.sourceID) : .importList)
                } label: {
                    HStack(spacing: Spacing.s) {
                        ImportProgressRow(row: row)
                        Spacer(minLength: 0)
                        chevron
                    }
                    .frame(minHeight: HitTarget.minimum)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens Import")
            }
        } header: {
            Text(HomeWording.importsHeader).sectionLabel()
        }
    }

    private func runningSection(_ kinds: [ActivityKind]) -> some View {
        let shown = Set(kinds)
        return Section {
            ForEach(center.activities.filter { shown.contains($0.kind) }) { item in
                Button { app.open(item.place) } label: {
                    HStack(spacing: Spacing.m) {
                        Image(systemName: item.kind.symbol)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 28)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            StatusLabel(kind: item.status, text: item.title, progress: item.progress,
                                        font: .subheadline.weight(.semibold))
                            if let detail = item.detail, !detail.isEmpty {
                                Text(detail).font(.footnote).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if let progress = item.progress {
                                ProgressView(value: progress).accessibilityHidden(true)
                                if let estimate = center.estimate(for: item) {
                                    TimeEstimateText(estimate: estimate)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                        chevron
                    }
                    .frame(minHeight: HitTarget.minimum)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens its screen")
            }
        } header: {
            Text(HomeWording.runningHeader).sectionLabel()
        }
    }

    private func readySection(_ rows: [HomeReadyRow]) -> some View {
        Section {
            ForEach(rows) { row in
                Button { app.open(row.place) } label: {
                    HStack(spacing: Spacing.m) {
                        Image(systemName: row.symbol)
                            .font(.title3)
                            .foregroundStyle(.tint)
                            .frame(width: 28)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(row.name).font(.body.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(HomeWording.readyDetail).font(.footnote).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        chevron
                    }
                    .frame(minHeight: HitTarget.minimum)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens Import")
            }
        } header: {
            Text(HomeWording.readyHeader).sectionLabel()
        }
    }

    private func cullSection(_ needs: TodayNeeds) -> some View {
        Section {
            ForEach(TodayPageRule.rows(needs)) { row in
                TodayNeedRowView(row: row) { app.perform(row.action) }
            }
        } header: {
            Text(HomeWording.cullHeader).sectionLabel()
        }
    }

    @ViewBuilder
    private func libraryAnalysisSection(_ card: TodayLibraryAnalysis?) -> some View {
        if let card {
            Section {
                Button {
                    app.showSettings = false
                    app.selectedTab = .importer
                    app.importRoute = .libraryAnalysis
                } label: {
                    HStack(spacing: Spacing.s) {
                        TodayLibraryAnalysisRow(card: card)
                        Spacer(minLength: 0)
                        chevron
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func keptSection(_ kept: (total: Int, notInPhotos: Int)) -> some View {
        Section {
            Button { app.selectedTab = .onDevice } label: {
                HStack(spacing: Spacing.m) {
                    Image(systemName: AppTab.onDevice.symbol)
                        .font(.title3)
                        .foregroundStyle(.tint)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(HomeWording.kept(kept.total)).font(.body.weight(.semibold)).monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                        if let line = HomeWording.notInPhotos(kept.notInPhotos) {
                            Text(line).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    Spacer(minLength: 0)
                    chevron
                }
                .frame(minHeight: HitTarget.minimum)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens \(AppTab.onDevice.title)")
        } header: {
            Text(HomeWording.keptHeader).sectionLabel()
        }
    }

    // MARK: Go To

    private var goToSection: some View {
        Section {
            ForEach(HomeDestination.allCases) { destination in
                HomeGoToRow(destination: destination,
                            startsOpen: HomeSamples.openInfo == destination) { go(to: destination) }
                    .id(destination)
            }
        } header: {
            Text(HomeWording.goToHeader).sectionLabel()
        }
    }

    /// The version line, small and grey, as the page's last row (a row, so it can be scrolled to).
    @ViewBuilder
    private var versionSection: some View {
        if let line = versionLine {
            Section {
                Text(line)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.dsSecondaryLabel)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: Spacing.s, leading: 0, bottom: Spacing.s, trailing: 0))
                    .id(HomeView.versionID)
            }
        }
    }

    static let versionID = "homeVersionLine"

    private var versionLine: String? {
        HomeWording.versionLine(short: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                                build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
    }

    private func go(to destination: HomeDestination) {
        switch destination {
        case .importer: app.selectedTab = .importer
        case .cull: app.selectedTab = .cull
        case .bestPhotos: app.perform(.bestOfToday)
        case .onDevice: app.selectedTab = .onDevice
        case .learn: app.selectedTab = .learn
        case .trips:
            app.selectedTab = .importer
            app.importRoute = .trips
        case .history: app.showHistory = true
        case .settings: app.showSettings = true
        }
    }

    // MARK: State read from the app

    private var chevron: some View {
        Image(systemName: "chevron.forward").font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true)
    }

    /// Changes whenever the cull and Library Analysis records may have changed.
    private var refreshKey: TodayCardModel.Key {
        let history = importer.history
        let text = [history.first?.id ?? "-", String(history.count), String(history.first?.imported ?? 0),
                    app.selectedTab.rawValue].joined(separator: "|")
        return TodayCardModel.Key(text: text, active: scenePhase == .active)
    }

    /// The Import list's In Progress rows, in its own words: the import running now (count and time left),
    /// unfinished imports (Paused, Stopped, Needs You) and imports waiting their turn.
    private var importRows: [ImportInProgressRow] {
        _ = importer.marksVersion
        var rows: [ImportInProgressRow] = []
        var seen = Set<String>()
        if importer.isImporting, let state = importer.session {
            seen.insert(state.header.sessionID)
            let block = importer.runningBlock
            rows.append(ImportInProgressRow(id: state.header.sessionID, sourceID: state.header.sourceID,
                                            name: importer.displayName(for: state.header.sourceID) ?? state.header.sourceName,
                                            status: .running, word: "Importing",
                                            detail: [block?.count ?? "", importer.timeLeftText.hasPrefix("Estimating") ? "" : importer.timeLeftText]
                                                .filter { !$0.isEmpty }.joined(separator: " \u{00B7} "),
                                            canOpen: isConnected(state.header.sourceID)))
        }
        for state in importer.unfinishedSessions where !seen.contains(state.header.sessionID) {
            let added = ImporterModel.addedCount(state)
            let status = ImportInProgressWording.status(stopReason: importer.history.first { $0.id == state.header.sessionID }?.stopReason,
                                                        mark: importer.marks.mark(for: state.header.sessionID))
            rows.append(ImportInProgressRow(id: state.header.sessionID, sourceID: state.header.sourceID,
                                            name: importer.displayName(for: state.header.sourceID) ?? state.header.sourceName,
                                            status: status.status, word: status.word,
                                            detail: "\(added.formatted()) of \(ImportCountWording.photos(state.header.units.count))",
                                            canOpen: isConnected(state.header.sourceID)))
        }
        for queued in importer.queuedImports {
            rows.append(ImportInProgressRow(id: queued.id.uuidString, sourceID: queued.source.id, name: queued.sourceName,
                                            status: .waiting, word: "Waiting",
                                            detail: ImportCountWording.photos(queued.units.count),
                                            canOpen: isConnected(queued.source.id)))
        }
        return rows
    }

    private func isConnected(_ sourceID: String) -> Bool {
        importer.sources.contains { $0.id == sourceID }
    }

    /// Connected cards and folders with no import row, then cameras with a live connection.
    private func readyRows(excluding imports: [ImportInProgressRow]) -> [HomeReadyRow] {
        let busy = Set(imports.map(\.sourceID))
        var rows = importer.sources.filter { !busy.contains($0.id) }.map { entry in
            HomeReadyRow(id: "source:" + entry.id, name: importer.cardNames[entry.id] ?? entry.name,
                         symbol: "sdcard", place: .importSource(entry.id))
        }
        for camera in CameraModel.displayOrder {
            let live: Bool
            if let model = app.browsers[camera] {
                live = model.isConnected || model.autoTransfer.isRunning
            } else {
                live = camera.route == .ftpPush && app.ftpController.connectedClients > 0
            }
            if live {
                rows.append(HomeReadyRow(id: "camera:" + camera.rawValue, name: camera.displayName,
                                         symbol: "camera", place: .camera(camera)))
            }
        }
        return rows
    }

    /// Files kept in this app and how many are not in Photos, from In This App's list once it has read it
    /// (0 before: nothing is read for Home).
    private var keptCounts: (total: Int, notInPhotos: Int) {
        let snapshot = app.libraryModel.snapshot
        let files = snapshot.files.values.flatMap { $0 }
        guard snapshot.canCheckPhotos else { return (files.count, 0) }
        let onlyHere = files.filter { !(snapshot.statuses[$0.id] ?? .onlyHere).isInPhotos }.count
        return (files.count, onlyHere)
    }
}

/// A connected card, folder or camera with nothing being imported from it.
struct HomeReadyRow: Identifiable {
    let id: String
    let name: String
    let symbol: String
    let place: ActivityPlace
}

/// One Go To row: the place's symbol, name and what it is for (a tap opens it), and its "i".
struct HomeGoToRow: View {
    let destination: HomeDestination
    var startsOpen = false
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: Spacing.s) {
            Button(action: open) {
                HStack(spacing: Spacing.m) {
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: HomeGoToRow.symbol(destination))
                            .font(.title3)
                            .foregroundStyle(.tint)
                            .frame(width: 28)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(HomeWording.title(destination)).font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(HomeWording.line(destination)).font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: HitTarget.minimum)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(HomeWording.rowAccessibility(destination))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("home.go.\(destination.rawValue)")
            InfoPointsButton(title: HomeWording.title(destination),
                             points: HomeWording.bullets(destination),
                             accessibilityLabel: HomeWording.infoAccessibility(destination),
                             accessibilityID: "home.info.\(destination.rawValue)",
                             startsOpen: startsOpen)
        }
    }

    static func symbol(_ destination: HomeDestination) -> String {
        switch destination {
        case .importer: return AppTab.importer.symbol
        case .cull: return AppTab.cull.symbol
        case .bestPhotos: return "sparkles"
        case .onDevice: return AppTab.onDevice.symbol
        case .learn: return AppTab.learn.symbol
        case .trips: return "calendar"
        case .history: return "clock.arrow.circlepath"
        case .settings: return "gearshape"
        }
    }
}

/// The cull and Library Analysis records Home's cards read (the same as the Today page's), off the main
/// thread. Shared by every window.
@MainActor
@Observable
final class HomeDashboardModel {
    static let shared = HomeDashboardModel()

    struct Data: Equatable, Sendable {
        var needs = TodayNeeds()
        var libraryAnalysis: TodayLibraryAnalysis?
    }

    private(set) var data = Data()
    @ObservationIgnored private var loadedKey: String?
    @ObservationIgnored private var requestedKey: String?
    @ObservationIgnored private var isSample = false

    /// Sample mode: fixed data, nothing read.
    func useSample(_ sample: Data) {
        isSample = true
        data = sample
    }

    func load(_ key: TodayCardModel.Key) async {
        guard !isSample, !SampleMode.isActive else { return }
        guard key.active else {
            loadedKey = nil
            return
        }
        requestedKey = key.text
        guard key.text != loadedKey else { return }
        let loaded = await HomeDashboardModel.read()
        guard requestedKey == key.text else { return }
        loadedKey = key.text
        if data != loaded { data = loaded }
    }

    /// Reads the two stores; never writes to them. No Photos, no analysis.
    nonisolated static func read(now: Date = Date()) async -> Data {
        await Task.detached(priority: .utility) {
            var data = Data()
            data.needs = TodayPageRule.needs(culls: CullSessionIndexStore.shared.records(), now: now)
            let run = LibraryAnalysisRunStore.shared.load()
            if run.phase != .idle {
                data.libraryAnalysis = TodayLibraryAnalysis.card(state: run, analysed: LibraryAnalysisStore.shared.counts().analysed)
            }
            return data
        }.value
    }
}
