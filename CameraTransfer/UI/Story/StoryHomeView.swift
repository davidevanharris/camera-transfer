import SwiftUI
import Photos
import PhotosUI

/// The story being made or edited. Kept while Story Edit is closed, so leaving the screen never stops
/// transcription; versions stay until the story is deleted or the app is closed (memory only).
@MainActor
@Observable
final class StorySession {
    static let shared = StorySession()
    var model: StoryEditorModel?

    func replace(with model: StoryEditorModel) {
        self.model?.close()
        self.model = model
    }

    func delete() {
        model?.close()
        model = nil
    }
}

/// Story Edit (70): suggested stories, or a day, an album or videos chosen by hand. System appearance.
struct StoryHomeView: View {
    var onClose: () -> Void

    @AppStorage("storyIntroSeen") private var introSeen = false
    @State private var session = StorySession.shared
    @State private var library = StorySuggestionSource.Library()
    @State private var suggestions: [StorySuggestion] = []
    @State private var loading = true
    @State private var showProgress = false
    @State private var showEditor = false
    @State private var pendingTitle = ""
    @State private var pendingItems: [BestVideoItem] = []
    @State private var confirmReplace = false
    @State private var confirmDelete = false
    @State private var showDay = false
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var showAlbums = false
    @State private var showPicker = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var message: String?
    @State private var showTranscripts = false
    @State private var showLanguage = false
    @State private var showSearch = false
    @State private var photosLevel = CullPhotosAccess.level
    /// Videos chosen in the day or album sheet: opened once the sheet is gone, so "Start a new story?"
    /// is not asked while the sheet is still closing (it would be dropped).
    @State private var afterSheet: PendingOpen?
    /// Photos access was refused or is not enough for what was tapped: the footer offers iOS Settings.
    @State private var offerSettings = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            List {
                if let model = session.model { inProgress(model) }
                suggestionsSection
                chooseSection
            }
            .navigationTitle("Story Edit")
            .shortcutScreen([.storyHome])
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button { presentAfterMenu { showSearch = true } } label: { Label("Search Videos", systemImage: "magnifyingglass") }
                            .appShortcut(KeyShortcuts.storySearch)
                        Button { presentAfterMenu { showTranscripts = true } } label: { Label("Transcripts\u{2026}", systemImage: "text.quote") }
                        Button { presentAfterMenu { showLanguage = true } } label: { Label("Speech Languages\u{2026}", systemImage: "globe") }
                    } label: {
                        Image(systemName: "ellipsis.circle").frame(width: HitTarget.minimum, height: HitTarget.minimum)
                    }
                    .accessibilityLabel("More")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onClose) { Image(systemName: "xmark").frame(width: HitTarget.minimum, height: HitTarget.minimum) }
                        .accessibilityLabel("Close")
                }
            }
            .navigationDestination(isPresented: $showProgress) {
                if let model = session.model {
                    StoryTranscribingView(model: model, onReady: openEditor)
                }
            }
            .sheet(isPresented: $showDay, onDismiss: openAfterSheet) { daySheet }
            .sheet(isPresented: $showAlbums, onDismiss: openAfterSheet) {
                StoryAlbumPicker { identifier, title in
                    afterSheet = PendingOpen(title: title) {
                        BestVideoLibrary.photosVideos(.album(localIdentifier: identifier, title: title))
                    }
                    showAlbums = false
                }
            }
            .sheet(isPresented: $showTranscripts) { StoryTranscriptsSheet() }
            .sheet(isPresented: $showLanguage) { StoryLanguageSheet() }
            .fullScreenCover(isPresented: $showSearch) {
                StorySearchView(onClose: { showSearch = false })
            }
            .fullScreenCover(isPresented: $showEditor, onDismiss: { Task { await reload() } }) {
                if let model = session.model {
                    StoryEditorWorkspace(model: model, onClose: { showEditor = false })
                }
            }
            .fullScreenCover(isPresented: Binding(get: { !introSeen }, set: { if !$0 { introSeen = true } })) {
                StoryIntroView { introSeen = true }
            }
            .confirmationDialog("Start a new story?", isPresented: $confirmReplace, titleVisibility: .visible) {
                Button("Start New Story", role: .destructive) { start(title: pendingTitle, items: pendingItems) }
            } message: {
                Text("The current story and its versions are deleted. Videos already saved stay in Photos; finished transcripts are kept.")
            }
            .confirmationDialog("Delete this story?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete Story", role: .destructive) { session.delete() }
            } message: {
                Text("Its versions are deleted. Videos already saved stay in Photos; transcripts are kept.")
            }
            .photosPicker(isPresented: $showPicker, selection: $picked, matching: .videos, photoLibrary: .shared())
            .task { await reload() }
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                let identifiers = items.compactMap(\.itemIdentifier)
                picked = []
                guard !identifiers.isEmpty else {
                    message = "Videos chosen here can be used only with access to Photos."
                    return
                }
                open(title: "Chosen Videos") { BestVideoLibrary.photosVideos(.assets(identifiers, title: "Chosen Videos")) }
            }
        }
    }

    private func reload() async {
        loading = true
        photosLevel = CullPhotosAccess.level
        let loaded = await StorySuggestionSource.load()
        library = loaded
        suggestions = StorySuggester.suggest(loaded.metas, now: Date())
        loading = false
    }

    /// Reads the videos off the main thread (a Photos fetch or a folder scan), then opens them.
    private func open(title: String, load: @escaping @Sendable () -> [BestVideoItem]) {
        message = nil
        offerSettings = false
        Task {
            let items = await Task.detached(priority: .userInitiated) { load() }.value
            open(title: title, items: items)
        }
    }

    private func openAfterSheet() {
        guard let pending = afterSheet else { return }
        afterSheet = nil
        open(title: pending.title, load: pending.load)
    }

    private func open(title: String, items: [BestVideoItem]) {
        guard !items.isEmpty else {
            message = "No videos were found there."
            return
        }
        message = nil
        offerSettings = false
        if session.model != nil {
            pendingTitle = title
            pendingItems = items
            confirmReplace = true
        } else {
            start(title: title, items: items)
        }
    }

    private func start(title: String, items: [BestVideoItem]) {
        session.replace(with: StoryEditorModel(title: title, videos: items))
        session.model?.start()
        showProgress = true
    }

    private func openEditor() {
        showProgress = false
        showEditor = true
    }

    // MARK: Sections

    private func inProgress(_ model: StoryEditorModel) -> some View {
        Section(header: Text("In Progress").sectionLabel()) {
            Button {
                if model.phase == .ready { showEditor = true } else { showProgress = true }
            } label: {
                HStack(spacing: Spacing.m) {
                    if let first = model.videos.first { StoryThumbnailView(item: first, side: 52) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.title).font(.headline)
                        Label(StoryStatusText.line(model), systemImage: StoryStatusText.symbol(model))
                            .font(.subheadline)
                            .foregroundStyle(StoryStatusText.color(model))
                    }
                    Spacer()
                    Image(systemName: "chevron.forward").foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .swipeActions {
                if !model.isWorking {
                    Button("Delete Story", role: .destructive) { confirmDelete = true }
                }
            }
        }
    }

    @ViewBuilder
    private var suggestionsSection: some View {
        Section {
            if loading {
                HStack(spacing: Spacing.s) {
                    ProgressView()
                    Text("Looking through your videos\u{2026}").foregroundStyle(.secondary)
                }
            } else if suggestions.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Text(library.note ?? "No suggestions yet. A story needs at least two videos and 20 seconds of footage.")
                        .foregroundStyle(.secondary)
                    // Without access the text asks for access: the button does that (Choose Videos is below).
                    if photosLevel.canRead {
                        Button("Choose Videos\u{2026}") { chooseVideos() }
                            .buttonStyle(StoryButtonStyle(primary: true))
                    } else {
                        Button("Allow Access to Photos\u{2026}") { allowAccess() }
                            .buttonStyle(StoryButtonStyle(primary: true))
                    }
                }
                .padding(.vertical, Spacing.xs)
            } else {
                ForEach(suggestions) { suggestion in
                    let items = suggestion.videoIDs.compactMap { library.items[$0] }
                    Button {
                        open(title: suggestion.title, items: items)
                    } label: {
                        StorySuggestionRow(suggestion: suggestion, items: items)
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("Suggested Stories").sectionLabel()
        }
    }

    private func allowAccess() {
        Task {
            photosLevel = await CullPhotosAccess.request()
            if !photosLevel.canRead {
                // iOS does not ask again after a refusal: say so instead of doing nothing.
                message = "Story Edit can\u{2019}t see your videos: access to Photos is off. You can turn it on in iOS Settings."
                offerSettings = true
            }
            await reload()
        }
    }

    private func chooseVideos() {
        if photosLevel.canRead {
            showPicker = true
        } else {
            Task {
                photosLevel = await CullPhotosAccess.request()
                if photosLevel.canRead {
                    showPicker = true
                } else {
                    // iOS does not ask again after a refusal: say so instead of doing nothing.
                    message = "Story Edit can\u{2019}t see your videos: access to Photos is off. You can turn it on in iOS Settings."
                    offerSettings = true
                }
                await reload()
            }
        }
    }

    private var chooseSection: some View {
        Section {
            Button { if photosLevel.canRead { showDay = true } else { chooseVideos() } } label: {
                Label("A Day\u{2026}", systemImage: "calendar")
            }
            Button {
                if photosLevel == .full {
                    showAlbums = true
                } else {
                    message = "Albums need Full Access to Photos. You can turn it on in iOS Settings."
                    offerSettings = true
                }
            } label: {
                Label("An Album\u{2026}", systemImage: "rectangle.stack")
            }
            Button { chooseVideos() } label: {
                Label("Choose Videos\u{2026}", systemImage: "video")
            }
            Button {
                let root = LibraryStore.shared.documentsURL
                open(title: "Stored in This App") { BestVideoLibrary.folderVideos(root: root, day: nil) }
            } label: {
                Label("Stored in This App", systemImage: "folder")
            }
        } header: {
            Text("Or Choose Videos").sectionLabel()
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.s) {
                if let message { Text(message) }
                if offerSettings {
                    Button("Open iOS Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .font(.footnote.weight(.semibold))
                }
                Text("Grouped on this device by time, camera and what is said. Places are not looked up online.")
            }
        }
    }

    private var daySheet: some View {
        NavigationStack {
            Form {
                DatePicker("Day", selection: $day, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
            }
            .navigationTitle("A Day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showDay = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use Day") {
                        let start = Calendar.current.startOfDay(for: day)
                        afterSheet = PendingOpen(title: StorySuggester.dayName(start, now: Date(), calendar: .current)) {
                            BestVideoLibrary.photosVideos(.day(start))
                        }
                        showDay = false
                    }
                }
            }
        }
        .presentationDetents([.large])
    }
}

/// Videos to open once a sheet has closed: a title and how to read them.
struct PendingOpen {
    let title: String
    let load: @Sendable () -> [BestVideoItem]
}

/// Status words for a story (icon + word; never colour alone).
@MainActor
enum StoryStatusText {
    static func line(_ model: StoryEditorModel) -> String {
        switch model.phase {
        case .transcribing: return "Transcribing \(min(model.currentIndex + 1, model.videos.count).formatted()) of \(CountText.of(model.videos.count, "video"))"
        case .paused: return "Paused \u{00B7} \(model.finishedTranscripts) of \(model.videos.count) transcribed"
        case .needsYou(let count): return count == 1 ? "Needs You: 1 video could not be transcribed" : "Needs You: \(count) videos could not be transcribed"
        case .making: return "Building the edit\u{2026}"
        case .ready: return "Version \(model.current?.id ?? 1) \u{00B7} \(StoryText.clock(model.plan?.duration ?? 0))"
        case .stopped: return "Stopped \u{00B7} \(model.finishedTranscripts) of \(model.videos.count) transcribed"
        case .failed: return "Couldn\u{2019}t make the edit"
        }
    }

    static func symbol(_ model: StoryEditorModel) -> String {
        switch model.phase {
        case .transcribing, .making: return "waveform"
        case .paused: return "pause.circle"
        case .needsYou: return "exclamationmark.triangle"
        case .ready: return "film.stack"
        case .stopped: return "stop.circle"
        case .failed: return "xmark.circle"
        }
    }

    static func color(_ model: StoryEditorModel) -> Color {
        switch model.phase {
        case .needsYou: return StoryStyle.needsYou
        case .failed: return StoryStyle.failure
        default: return .secondary
        }
    }
}

/// A suggestion: stacked thumbnails, title, meta, and one heard line.
struct StorySuggestionRow: View {
    let suggestion: StorySuggestion
    let items: [BestVideoItem]

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.m) {
            ZStack(alignment: .bottomLeading) {
                ForEach(Array(items.prefix(3).enumerated().reversed()), id: \.element.id) { index, item in
                    StoryThumbnailView(item: item, side: 64)
                        .offset(x: CGFloat(index) * 8, y: CGFloat(-index) * 5)
                }
            }
            .frame(width: 84, height: 76, alignment: .bottomLeading)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.title).font(.headline)
                Text(suggestion.meta).font(.subheadline).foregroundStyle(.secondary)
                Text(suggestion.heardLine ?? suggestion.reason)
                    .font(.footnote.italic())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward").foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .padding(.vertical, Spacing.xs)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(suggestion.reason)
    }
}

// MARK: - 71, 72 Transcribing

struct StoryTranscribingView: View {
    @Bindable var model: StoryEditorModel
    var onReady: () -> Void
    @State private var confirmStop = false
    @State private var installedNames = ""

    var body: some View {
        List {
            Section {
                header
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: Spacing.s, leading: Spacing.l, bottom: Spacing.s, trailing: Spacing.l))
            if case .needsYou(let count) = model.phase { needsYou(count) }
            if model.noLanguage { noLanguage }
            Section {
                ForEach(model.videos) { item in row(item) }
            } footer: {
                Text("Speech is transcribed on this device. Leaving this screen does not stop it; the screen stays on while the app is open.")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text("Story Edit").font(.headline)
                    Text(model.title).font(.caption).foregroundStyle(.secondary)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                // Rebuilt only when what it offers changes: this screen updates with every transcript.
                StableMenu(key: "\(model.phase)|\(model.finishedTranscripts)") {
                    if model.phase == .transcribing || model.phase == .paused {
                        Button("Stop Transcribing\u{2026}", role: .destructive) { presentAfterMenu { confirmStop = true } }
                    }
                    if model.phase == .stopped || model.phase == .paused, model.finishedTranscripts > 0 {
                        Button("Build the Edit from \(model.finishedTranscripts) Videos") { model.makeFromWhatIsDone() }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: HitTarget.minimum, height: HitTarget.minimum)
                }
                .equatable()
                .accessibilityLabel("More")
            }
        }
        .confirmationDialog("Stop transcribing?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Stop", role: .destructive) { model.stop() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(model.finishedTranscripts == 1 ? "The finished transcript is kept." : "The \(model.finishedTranscripts.formatted()) finished transcripts are kept.")
        }
        // Pause / Resume: one short secondary button, pinned at every size on a solid bar.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if hasBottom { BottomActionBar { bottom } }
        }
        .onChange(of: model.phase) { _, phase in if phase == .ready { onReady() } }
        .onAppear { if model.phase == .ready { onReady() } }
        .task { installedNames = await StorySpeechLanguages.installed().prefix(3).map(\.name).joined(separator: ", ") }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            // Capped so its longest word ("Transcribing") fits a small iPhone's width: never hyphenated.
            Text(title).font(.title2.bold()).monospaced()
                .fixedSize(horizontal: false, vertical: true)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            if model.phase == .transcribing || model.phase == .paused {
                ProgressView(value: model.secondsTotal > 0 ? min(1, model.secondsDone / model.secondsTotal) : 0)
                HStack {
                    Text(StoryProgressText.amount(done: model.secondsDone, total: model.secondsTotal))
                    Spacer()
                    if model.phase == .transcribing, let left = model.remainingText { Text(left) }
                }
                .font(.footnote.monospaced())
                .foregroundStyle(.secondary)
            } else if model.phase == .making {
                ProgressView()
            }
            if !model.justHeard.isEmpty {
                Label("Just heard", systemImage: "text.bubble").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.top, Spacing.s)
                Text("\u{201C}\(StoryText.shorten(model.justHeard, limit: 140))\u{201D}").font(.body.italic())
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        switch model.phase {
        case .transcribing: return "Transcribing \(min(model.currentIndex + 1, model.videos.count).formatted()) of \(CountText.of(model.videos.count, "video"))"
        case .paused: return "Paused"
        case .needsYou: return "Transcribed \(model.finishedTranscripts.formatted()) of \(CountText.of(model.videos.count, "video"))"
        case .making: return "Building the edit\u{2026}"
        case .ready: return "Ready"
        case .stopped: return "Stopped"
        case .failed(let reason): return reason
        }
    }

    private func needsYou(_ count: Int) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Label(count == 1 ? "1 video could not be transcribed" : "\(count) videos could not be transcribed", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                    .foregroundStyle(StoryStyle.needsYou)
                Text("Speech was heard but not recognized. It may be in a language this \(DeviceWords.word) can\u{2019}t transcribe on the device" + (installedNames.isEmpty ? "." : " (it can transcribe \(installedNames))."))
                Text("The other \(model.finishedTranscripts) videos are transcribed and saved. Nothing was sent anywhere.")
                    .foregroundStyle(.secondary)
                Button("Continue with Picture and Sound") { model.makeFromWhatIsDone() }
                    .buttonStyle(StoryButtonStyle(primary: true))
                Text("Those videos can still be used for their action. To add a language, turn it on in iOS Settings, then start the story again.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, Spacing.xs)
        }
    }

    private var noLanguage: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Label("Speech can\u{2019}t be transcribed on this \(DeviceWords.word) yet", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                    .foregroundStyle(StoryStyle.needsYou)
                Text("No speech language is installed for on-device recognition. The edit will use picture and sound only.")
                Text(StorySpeechLanguages.installHelp).font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.vertical, Spacing.xs)
        }
    }

    private func row(_ item: BestVideoItem) -> some View {
        HStack(spacing: Spacing.m) {
            StoryThumbnailView(item: item, side: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text([item.date.map { $0.formatted(date: .omitted, time: .shortened) }, item.duration > 0 ? StoryText.clock(item.duration) : nil]
                        .compactMap { $0 }.joined(separator: " \u{00B7} "))
                    .font(.headline.monospaced())
                if let detail = detail(item) {
                    Text(detail).font(.subheadline.monospaced()).foregroundStyle(.secondary)
                }
            }
            Spacer()
            // One line, never broken inside a word ("Transcrib-ing"); the time column wraps instead.
            state(item)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        // The separator runs under the whole row: List lined it up with the status label's text, leaving
        // only a short stub under the status column.
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        .accessibilityElement(children: .combine)
    }

    private func detail(_ item: BestVideoItem) -> String? {
        switch model.status[item.id] ?? .waiting {
        case .waiting: return nil
        case .transcribing(let fraction): return "\(StoryText.clock(fraction * item.duration)) of \(StoryText.clock(item.duration))"
        case .done(let spoken): return spoken == 1 ? "1 spoken moment" : "\(spoken) spoken moments"
        case .unrecognized: return "No speech \u{00B7} not recognized"
        case .skipped(let reason): return reason
        }
    }

    @ViewBuilder
    private func state(_ item: BestVideoItem) -> some View {
        switch model.status[item.id] ?? .waiting {
        case .waiting:
            Label("Waiting", systemImage: "clock").font(.subheadline).foregroundStyle(.secondary)
        case .transcribing:
            Label(model.phase == .paused ? "Paused" : "Transcribing", systemImage: model.phase == .paused ? "pause.circle" : "waveform")
                .font(.subheadline).foregroundStyle(.secondary)
        case .done:
            Label("Done", systemImage: "checkmark").font(.subheadline).foregroundStyle(StoryStyle.done)
        case .unrecognized:
            Label("Needs You", systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(StoryStyle.needsYou)
        case .skipped:
            Label("Left Out", systemImage: "minus.circle").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var hasBottom: Bool {
        switch model.phase {
        case .transcribing, .paused, .stopped: return true
        default: return false
        }
    }

    @ViewBuilder
    private var bottom: some View {
        switch model.phase {
        case .transcribing:
            Button("Pause") { model.pause() }
                .buttonStyle(StoryButtonStyle(primary: false))
        case .paused, .stopped:
            Button("Resume") { model.resume() }
                .buttonStyle(StoryButtonStyle(primary: false))
        default:
            EmptyView()
        }
    }
}

/// More ▸ Transcripts.
struct StoryTranscriptsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var count = StoryTranscriptStore.shared.count
    @State private var confirm = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Delete Transcripts", role: .destructive) { confirm = true }
                        .disabled(count == 0)
                } footer: {
                    Text(count == 1 ? "1 transcript is kept in this app, on this device only. Deleting it does not change any video."
                         : "\(count) transcripts are kept in this app, on this device only. Deleting them does not change any video.")
                }
            }
            .navigationTitle("Transcripts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { CloseButton { dismiss() } } }
            .confirmationDialog(count == 1 ? "Delete the 1 transcript?" : "Delete all \(count.formatted()) transcripts?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Delete Transcripts", role: .destructive) {
                    StoryTranscriptStore.shared.deleteAll()
                    count = StoryTranscriptStore.shared.count
                }
            } message: {
                Text("Videos are transcribed again the next time they are used.")
            }
        }
        .presentationDetents([.medium])
    }
}

/// More ▸ Speech Languages: only languages already on this device.
struct StoryLanguageSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(StoryLanguageChoice.primaryKey) private var primary = ""
    @AppStorage(StoryLanguageChoice.secondKey) private var second = ""
    @State private var languages: [StorySpeechLanguages.Language] = []
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                if !loaded {
                    ProgressView()
                } else if languages.isEmpty {
                    Section {
                        Text("No speech language is installed for on-device recognition.")
                        Text(StorySpeechLanguages.installHelp).font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        Picker("Spoken Language", selection: $primary) {
                            ForEach(languages) { Text($0.name).tag($0.id) }
                        }
                        Picker("Second Language", selection: $second) {
                            Text("None").tag("")
                            ForEach(languages.filter { $0.id != primary }) { Text($0.name).tag($0.id) }
                        }
                    } footer: {
                        Text("Only languages already on this device are listed. The second is tried for videos where the first recognized little.")
                    }
                }
            }
            .navigationTitle("Speech Languages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { CloseButton { dismiss() } } }
            .task {
                languages = await StorySpeechLanguages.installed()
                if !languages.contains(where: { $0.id == primary }) { primary = languages.first?.id ?? "" }
                loaded = true
            }
        }
    }
}

/// The user's albums that hold videos.
struct StoryAlbumPicker: View {
    struct Album: Identifiable, Hashable {
        var id: String
        var title: String
        var count: Int
    }

    var onPick: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var albums: [Album] = []

    var body: some View {
        NavigationStack {
            List {
                if albums.isEmpty {
                    Text("No albums with videos.").foregroundStyle(.secondary)
                }
                ForEach(albums) { album in
                    Button {
                        onPick(album.id, album.title)
                    } label: {
                        LabeledContent(album.title, value: "\(album.count)")
                    }
                }
            }
            .navigationTitle("An Album")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { albums = Self.load() }
        }
    }

    static func load() -> [Album] {
        var result: [Album] = []
        let videos = PHFetchOptions()
        videos.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil).enumerateObjects { collection, _, _ in
            let count = PHAsset.fetchAssets(in: collection, options: videos).count
            if count > 0 { result.append(Album(id: collection.localIdentifier, title: collection.localizedTitle ?? "Album", count: count)) }
        }
        return result.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
}
