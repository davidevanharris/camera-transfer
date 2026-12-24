import SwiftUI
import UniformTypeIdentifiers

/// Learn's wording, in one place (tested).
enum LearnWording {
    static let title = "Learn"
    static let entrySubtitle = "Tips from your own photos, and your camera manuals"
    static let nextHeader = "3 Things to Try Next"
    static let readButton = "Read Photo Details"
    static let readMoreButton = "Read More Photos"
    static let addManual = "Add Manual…"
    static let noManualsTitle = "No manuals yet"
    static let noManualsMessage = "Add the PDF manual of each camera from Files: download it from the maker's website on your computer or in Safari first. This app never goes online, so it can't fetch manuals for you."
    static let emptyTitle = "Tips from your own photos"
    static let emptyMessage = "Learn reads the shooting details of your photos (shutter speed, aperture, ISO and more) on this device, adds what Cull found, and turns them into tips. Nothing leaves this device."
    /// The Practice group (quiz, skills, profile; Lessons joins it).
    static let practiceHeader = "Practice"
    static let quizFirstSubtitle = "5 short questions and 3 quick checks, so tips fit you"
    static let quizAgainSubtitle = "Take it again to change your tips"
    static let addOnlyNote = "With \"Add to Photos only\", Learn reads just the files kept in this app. Allow full access to Photos in Settings › Photos Access & Saving to include your library."
    /// The Photo Safety page's row.
    static let safetyTitle = "Read photo settings for Learn"
    static let safetyDetail = "Learn reads the settings saved with your photos (shutter speed, aperture, ISO and similar) on this device, with full access to Photos for your library. It stores only totals, never changes a photo, and never downloads from iCloud."
    /// Tips whose pattern is gone from your recent photos.
    static let improvedHeader = "Improved"
    static let improvedDetail = "Not seen in your recent photos"
    /// Tips held back so the screen shows only a few at a time.
    static let moreTipsTitle = "More Tips"
    static func moreTipsSubtitle(_ count: Int) -> String {
        count == 1 ? "1 more tip from your photos" : "\(count) more tips from your photos"
    }
    /// The row that opens Camera Manuals (under Camera Guides).
    static func manualsSubtitle(_ count: Int) -> String {
        switch count {
        case 0: return noManualsTitle
        case 1: return "1 manual · search it, add more"
        default: return "\(count) manuals · search them all, add more"
        }
    }
    static let lessonsTitle = "Lessons"
    static let lessonsSubtitle = "Short lessons with field drills"
    static let notVisible = "Focus mode, shutter type, subject detection and stabilisation are not in the standard photo details, so Learn can't see them. Tips about those features say so."

    /// "1,240 photos from 3 cameras".
    static func summary(photos: Int, cameras: Int) -> String {
        "\(LearnText.photos(photos)) from \(cameras == 1 ? "1 camera" : "\(cameras) cameras")"
    }

    /// "Reading photo details: 340 of 1,500".
    static func reading(_ progress: LearnScanProgress?) -> String {
        guard let progress, progress.total > 0 else { return "Reading photo details…" }
        return "Reading photo details: \(LearnText.of(progress.done, progress.total))"
    }

    /// What the last read found, plainly.
    static func result(_ result: LearnScanResult) -> String {
        var parts: [String] = []
        if result.photosAllowed {
            parts.append("Read \(LearnText.photos(result.photosRead)) from Photos")
        }
        if result.filesRead > 0 {
            parts.append("\(LearnText.photos(result.filesRead)) kept in this app")
        }
        if result.skippedInCloud > 0 {
            parts.append("\(LearnText.count(result.skippedInCloud)) only in iCloud left out (this app never downloads)")
        }
        if result.remaining > 0 {
            parts.append("\(LearnText.count(result.remaining)) still to read")
        }
        return parts.isEmpty ? "No photos with camera details found." : parts.joined(separator: " · ") + "."
    }
}

/// The row that opens Learn (In This App's row group): it switches to the Learn tab, so there is only
/// ever one Learn screen.
struct LearnEntryRow: View {
    let open: () -> Void

    var body: some View {
        Button {
            open()
        } label: {
            NavigationRowLabel(title: LearnWording.title, subtitle: LearnWording.entrySubtitle, symbol: "graduationcap")
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.s)
                .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// The Learn tab: its own navigation stack around the Learn home screen, with the root More menu.
/// The model is made the first time the tab is shown (sample data in screenshot mode) and kept while the
/// app runs, so coming back to the tab neither rebuilds the screen nor starts a second photo read.
struct LearnTabRoot: View {
    let app: AppModel
    @State private var model: LearnModel?

    /// Screenshot mode only: `-SampleLearnTab full` or `-SampleLearnTab empty` opens this tab on sample data.
    static var sampleVariant: String? {
        guard SampleMode.isActive, let value = UserDefaults.standard.string(forKey: "SampleLearnTab"),
              value == "full" || value == "empty" else { return nil }
        return value
    }

    var body: some View {
        NavigationStack {
            if let model {
                LearnHomeView(model: model, tabRoot: app)
            } else {
                // One frame at most: the model is made on appear.
                Color.clear.navigationTitle(LearnWording.title)
            }
        }
        .onAppear {
            guard model == nil else { return }
            if SampleMode.isActive {
                model = LearnSamples.makeModel(empty: LearnTabRoot.sampleVariant == "empty",
                                               coached: LearnTabRoot.sampleVariant != "empty").0
            } else {
                model = LearnModel()
            }
        }
    }
}

/// Learn: this week's focus and the next things to try (from your own photos), then the camera guides,
/// your manuals, and Practice (lessons, quiz, skills, shooting profile). It is the Learn tab's root, and is
/// also pushed from Cull's Finish sheet (Settings, In This App and Import switch to the tab instead).
struct LearnHomeView: View {
    @State private var model: LearnModel
    @State private var expanded: Set<String>
    @State private var openManual: LearnManualRoute?
    /// The Camera Manuals screen, when open.
    @State private var manualsScreen: LearnManualsScreen?
    @State private var guideRoute: CameraGuideRoute?
    /// The Learn tab (nil when pushed from Settings, Import or Cull): the root More menu, and no quiz or
    /// photo read that starts by itself the first time.
    private let tabRoot: AppModel?
    /// Tab root: whether this run has already read new photos once.
    @State private var readOnce = false

    init(model: LearnModel? = nil, expandedTip: String? = nil, tabRoot: AppModel? = nil) {
        _model = State(initialValue: model ?? LearnModel())
        _expanded = State(initialValue: expandedTip.map { [$0] } ?? [])
        self.tabRoot = tabRoot
        CameraGuideLibrary.installLearnHook()
    }

    /// Whether the screen reads new photos by itself when it appears. Pushed: each time it opens, as
    /// before. As the tab: once per run, and only once the person has read photos before (the first read
    /// is always their own tap), so tapping the tab never starts a scan of the library on its own.
    static func readsOnAppear(isTabRoot: Bool, isSample: Bool, hasPhotos: Bool, readThisRun: Bool) -> Bool {
        guard !isSample else { return false }
        guard isTabRoot else { return true }
        return hasPhotos && !readThisRun
    }

    /// Whether the "About You" quiz opens by itself. Pushed: the first time Learn opens. As the tab it
    /// never covers the screen by itself: the quiz is the first row of Practice instead.
    static func opensQuizOnAppear(isTabRoot: Bool, isSample: Bool, answers: LearnAnswers) -> Bool {
        !isTabRoot && !isSample && !answers.hasAnswers && !answers.skipped
    }

    var body: some View {
        CardScroll {
            if showsStatus { statusCard }
            if model.hasPhotos {
                LearnFocusCard(model: model)
                LearnPracticeCard(model: model)
                TomorrowSettingsSlot(source: .saved, surface: .dsSurface, openSetup: { guideRoute = $0 })
                nextSection
                improvedSection
                moreTipsRow
                if let recap = model.recap {
                    LearnRecapCard(recap: recap)
                }
            } else if !model.isReading {
                startCard
            }
            DSSectionHeader(title: CameraGuideWording.title)
            CameraGuidesRow()
            manualsRow
            practiceSection
        }
        .navigationTitle(LearnWording.title)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if let app = tabRoot {
                ToolbarItem(placement: .topBarTrailing) {
                    RootMoreMenu(app: app)
                }
            }
        }
        .task {
            // As the tab: let the tab switch draw first; the stored totals are read after.
            if tabRoot != nil { await Task.yield() }
            model.load()
            takeOpenedManuals()
            if LearnHomeView.opensQuizOnAppear(isTabRoot: tabRoot != nil, isSample: model.isSample, answers: model.answers) {
                model.showQuiz = true
            }
            // A bounded batch of new photos; nothing is downloaded. Off the main thread (LearnScanner).
            if LearnHomeView.readsOnAppear(isTabRoot: tabRoot != nil, isSample: model.isSample,
                                           hasPhotos: model.hasPhotos, readThisRun: readOnce) {
                readOnce = true
                model.read()
            }
        }
        .fullScreenCover(isPresented: $model.showQuiz) {
            LearnAboutYouView(initial: model.answers, finish: { answers in
                model.saveAnswers(answers)
                model.showQuiz = false
            }, skip: {
                if !model.answers.hasAnswers { model.skipQuiz() }
                model.showQuiz = false
            })
        }
        // Presentations hang on the screen root, never on a row.
        .sheet(item: $model.pendingManual) { pending in
            LearnManualCameraSheet(pending: pending, cameras: model.cameras.map(\.camera)) { camera in
                model.assign(pending.manual, to: camera)
                model.pendingManual = nil
            }
        }
        .alert("Couldn't Add the Manual", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.problem ?? "")
        }
        .navigationDestination(item: $guideRoute) { route in
            CameraGuideDestination(library: .shared, route: route)
        }
        .navigationDestination(item: $openManual) { route in
            LearnManualReader(manual: route.manual, library: model.library, search: route.search, startPage: route.page)
                .onDisappear { model.reloadManuals() }
        }
        .navigationDestination(item: $manualsScreen) { screen in
            LearnManualsView(model: screen.model)
                .onDisappear { model.reloadManuals() }
        }
        // A PDF opened in this app from Safari or Files (RootView adds it, then switches to this tab).
        .onChange(of: tabRoot?.openedManuals.map { ObjectIdentifier($0) }) { _, _ in
            takeOpenedManuals()
        }
    }

    /// Shows the Camera Manuals screen with a PDF the app was just asked to open, once.
    private func takeOpenedManuals() {
        guard let app = tabRoot, let opened = app.openedManuals else { return }
        app.openedManuals = nil
        opened.yourCameras = model.cameras.map(\.camera)
        manualsScreen = LearnManualsScreen(model: opened)
    }

    // MARK: Status

    /// The status line shows only once there is something to say (photos read, a read running or done).
    private var showsStatus: Bool {
        model.hasPhotos || model.isReading || model.lastResult != nil
    }

    /// First time (no photos read): what Learn does from your photos, and the button that starts it.
    private var startCard: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Label(LearnWording.emptyTitle, systemImage: "sparkles")
                .font(.headline)
            Text(LearnWording.emptyMessage)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !model.photosAllowed {
                Text(LearnWording.addOnlyNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(LearnWording.readButton) { model.read() }
                .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
                .disabled(model.isSample)
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if model.hasPhotos {
                Text(LearnWording.summary(photos: model.profile.photosRead, cameras: model.cameras.count))
                    .font(.headline)
            }
            if model.isReading {
                HStack(spacing: Spacing.s) {
                    ProgressView()
                    Text(LearnWording.reading(model.progress))
                        .font(.subheadline)
                        .monospacedDigit()
                }
                Button("Stop") { model.stopReading() }
                    .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
            } else {
                if let result = model.lastResult {
                    Text(LearnWording.result(result))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.hasPhotos, model.photosAllowed, model.unreadInLibrary > 0, !model.isSample {
                    Button(LearnWording.readMoreButton) { model.read() }
                        .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                }
            }
            if !model.photosAllowed, model.hasPhotos {
                Text(LearnWording.addOnlyNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Tips

    @ViewBuilder
    private var nextSection: some View {
        DSSectionHeader(title: LearnWording.nextHeader)
        let next = model.next
        if next.isEmpty {
            Text("No clear patterns to work on yet. Keep shooting: tips appear when enough photos show the same thing.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(next) { personal in
            LearnTipCard(tip: personal.tip, isExpanded: expansion(personal.tip), manual: model.manual(for: personal.tip.camera),
                         openManual: { manual, term in openManual = LearnManualRoute(manual: manual, search: term) },
                         feedback: { verdict in model.give(verdict, to: personal.tip) },
                         reason: personal.reason, explainer: personal.explainer, showsWhy: personal.showsWhy,
                         openSetup: { guideRoute = $0 },
                         advancedTip: personal.advancedTip,
                         openManualPage: { match, term in
                             openManual = LearnManualRoute(manual: match.manual, search: term, page: match.page)
                         })
        }
    }

    /// "Improved": tips whose pattern is gone from your recent photos.
    @ViewBuilder
    private var improvedSection: some View {
        let retired = model.tipSet.retired
        if !retired.isEmpty {
            DSSectionHeader(title: LearnWording.improvedHeader)
            VStack(alignment: .leading, spacing: Spacing.s) {
                ForEach(retired) { tip in
                    Label {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(tip.title)
                                .font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("\(tip.camera.name) · \(LearnWording.improvedDetail)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
    }

    /// "More Tips": the tips held back so only a few show at once.
    @ViewBuilder
    private var moreTipsRow: some View {
        let held = model.tipSet.held
        if !held.isEmpty {
            NavigationLink {
                LearnMoreTipsView(model: model)
            } label: {
                card(NavigationRowLabel(title: LearnWording.moreTipsTitle, subtitle: LearnWording.moreTipsSubtitle(held.count),
                                        symbol: "list.bullet.rectangle", tint: .blue))
            }
            .buttonStyle(.plain)
        }
    }

    private func expansion(_ tip: LearnTip) -> Binding<Bool> {
        Binding(get: { expanded.contains(tip.id) },
                set: { isOn in
                    if isOn { expanded.insert(tip.id) } else { expanded.remove(tip.id) }
                })
    }

    // MARK: Practice

    /// Practice: the quiz, then Skills and Your Shooting Profile (once photos are read).
    @ViewBuilder
    private var practiceSection: some View {
        DSSectionHeader(title: LearnWording.practiceHeader)
        VStack(spacing: Spacing.s) {
            NavigationLink {
                LearnLessonsView()
            } label: {
                card(NavigationRowLabel(title: LearnWording.lessonsTitle, subtitle: LearnWording.lessonsSubtitle,
                                        symbol: "book.pages", tint: .orange))
            }
            .buttonStyle(.plain)
            Button {
                model.showQuiz = true
            } label: {
                card(NavigationRowLabel(title: LearnCoachWording.quizRow,
                                        subtitle: model.answers.hasAnswers ? LearnWording.quizAgainSubtitle : LearnWording.quizFirstSubtitle,
                                        symbol: "person.crop.circle.badge.questionmark", tint: .purple))
            }
            .buttonStyle(.plain)
            .disabled(model.isSample)
            if model.hasPhotos {
                NavigationLink {
                    LearnSkillsView(model: model)
                } label: {
                    card(NavigationRowLabel(title: "Skills", subtitle: skillsSubtitle, symbol: "chart.bar.doc.horizontal", tint: .green))
                }
                .buttonStyle(.plain)
                LearnPhotographyReviewRow(model: model)
                NavigationLink {
                    LearnProfileView(model: model)
                } label: {
                    card(NavigationRowLabel(title: "Your Shooting Profile", subtitle: "Settings you use, camera by camera",
                                            symbol: "camera.metering.matrix", tint: .orange))
                }
                .buttonStyle(.plain)
                LearnSharpSpeedsEntryRow(profile: model.profile)
            }
        }
    }

    private var skillsSubtitle: String {
        let all = model.tipSet.tips
        let work = all.filter { $0.kind != .goingWell }.count
        let good = all.count - work
        return "\(work == 1 ? "1 thing" : "\(work) things") to try, \(good) going well"
    }

    private func card<Content: View>(_ content: Content) -> some View {
        content
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.s)
            .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    // MARK: Manuals

    /// One row, under the camera guides, that opens Camera Manuals (adding, searching, each camera's place).
    private var manualsRow: some View {
        Button {
            let manuals = model.isSample ? LearnManualSamples.makeModel()
                                         : LearnManualsModel(yourCameras: model.cameras.map(\.camera))
            manualsScreen = LearnManualsScreen(model: manuals)
        } label: {
            card(NavigationRowLabel(title: LearnManualWording.title, subtitle: LearnWording.manualsSubtitle(model.manuals.count),
                                    symbol: "book.closed", tint: .indigo))
        }
        .buttonStyle(.plain)
    }
}

/// The Camera Manuals screen pushed from Learn, with its model.
struct LearnManualsScreen: Hashable {
    let id = UUID()
    let model: LearnManualsModel

    static func == (lhs: LearnManualsScreen, rhs: LearnManualsScreen) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// "More Tips": every tip held back from the Learn screen, in the same cards.
struct LearnMoreTipsView: View {
    let model: LearnModel
    @State private var expanded: Set<String> = []
    @State private var openManual: LearnManualRoute?
    @State private var guideRoute: CameraGuideRoute?

    var body: some View {
        CardScroll {
            ForEach(LearnPersonalizer.personalize(model.tipSet.held, answers: model.answers)) { personal in
                LearnTipCard(tip: personal.tip,
                             isExpanded: Binding(get: { expanded.contains(personal.id) },
                                                 set: { if $0 { expanded.insert(personal.id) } else { expanded.remove(personal.id) } }),
                             manual: model.manual(for: personal.tip.camera),
                             openManual: { manual, term in openManual = LearnManualRoute(manual: manual, search: term) },
                             feedback: feedback(for: personal.tip),
                             reason: personal.reason, explainer: personal.explainer, showsWhy: personal.showsWhy,
                             openSetup: { guideRoute = $0 },
                             advancedTip: personal.advancedTip,
                             openManualPage: { match, term in
                                 openManual = LearnManualRoute(manual: match.manual, search: term, page: match.page)
                             })
            }
        }
        .navigationTitle(LearnWording.moreTipsTitle)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $guideRoute) { route in
            CameraGuideDestination(library: .shared, route: route)
        }
        .navigationDestination(item: $openManual) { route in
            LearnManualReader(manual: route.manual, library: model.library, search: route.search, startPage: route.page)
                .onDisappear { model.reloadManuals() }
        }
    }

    private func feedback(for tip: LearnTip) -> ((LearnFeedback.Verdict) -> Void)? {
        guard tip.kind != .goingWell else { return nil }
        return { verdict in model.give(verdict, to: tip) }
    }
}

/// A manual to open, optionally with words to search for.
struct LearnManualRoute: Hashable {
    var manual: LearnManual
    var search: String?
    /// The page to open at (0-based), from "Look it up in the manual".
    var page: Int? = nil

    static func == (lhs: LearnManualRoute, rhs: LearnManualRoute) -> Bool {
        lhs.manual.id == rhs.manual.id && lhs.search == rhs.search && lhs.page == rhs.page
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(manual.id)
        hasher.combine(search)
        hasher.combine(page)
    }
}

/// "Which camera is this manual for?" right after adding one.
struct LearnManualCameraSheet: View {
    let pending: LearnPendingManual
    let cameras: [LearnCamera]
    let choose: (LearnCamera?) -> Void
    @State private var selection: String?

    private var choices: [LearnCamera] {
        var list = cameras
        if let suggestion = pending.suggestion, !list.contains(where: { $0.key == suggestion.key || $0.name == suggestion.name }) {
            list.insert(suggestion, at: 0)
        }
        return list
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(pending.manual.title).font(.headline)
                    Text("\(pending.manual.pageCount) pages")
                        .foregroundStyle(.secondary)
                } footer: {
                    if let suggestion = pending.suggestion {
                        Text("It looks like the manual of the \(suggestion.name). Change it if that's wrong.")
                    } else {
                        Text("The camera could not be told from the manual's first pages. Choose it below.")
                    }
                }
                Section("Camera") {
                    ForEach(choices) { camera in
                        choiceRow(camera.name, key: camera.key)
                    }
                    choiceRow("Not for one of these cameras", key: "")
                }
            }
            .navigationTitle("Which Camera?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        let key = selection ?? ""
                        choose(choices.first { $0.key == key })
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                if selection == nil {
                    selection = pending.suggestion.flatMap { suggestion in
                        choices.first { $0.key == suggestion.key || $0.name == suggestion.name }?.key
                    } ?? ""
                }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled()
    }

    private func choiceRow(_ title: String, key: String) -> some View {
        Button {
            selection = key
        } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if selection == key {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor).fontWeight(.semibold)
                }
            }
            .frame(minHeight: HitTarget.minimum)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selection == key ? .isSelected : [])
    }
}
