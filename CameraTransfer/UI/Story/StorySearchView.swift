import SwiftUI
import AVKit
import Observation

/// Search Videos (20): what people say in the videos, from transcripts kept on this device.
@MainActor
@Observable
final class StorySearchModel {
    var query = ""
    private(set) var hits: [StorySearchHit] = []
    private(set) var itemsByKey: [String: BestVideoItem] = [:]
    private(set) var unlistened: [BestVideoItem] = []
    private(set) var totalVideos = 0
    private(set) var loaded = false
    var listenDone = 0
    var listenTotal = 0
    var listenMessage: String?
    var recent: [String] = UserDefaults.standard.stringArray(forKey: StorySearchModel.recentKey) ?? []

    static let recentKey = "storyRecentSearches"
    @ObservationIgnored private var transcripts: [StoryTranscript] = []
    @ObservationIgnored private var listenTask: Task<Void, Never>?
    private let work: BackgroundWork

    init() {
        work = BackgroundWork(kind: .storyEdit)
    }

    var isListening: Bool { listenTask != nil }
    var listenedCount: Int { totalVideos - unlistened.count }

    func load() async {
        let library = await StorySuggestionSource.load()
        var byKey: [String: BestVideoItem] = [:]
        for item in library.items.values { byKey[item.cacheKey] = item }
        itemsByKey = byKey
        totalVideos = byKey.count
        await reloadTranscripts()
        loaded = true
    }

    /// Reads every transcript from disk off the main thread (one file each).
    private func reloadTranscripts() async {
        let best = await Task.detached(priority: .userInitiated) { () -> [String: StoryTranscript] in
            var best: [String: StoryTranscript] = [:]
            for transcript in StoryTranscriptStore.shared.all() {
                if let existing = best[transcript.key], existing.words.count >= transcript.words.count { continue }
                best[transcript.key] = transcript
            }
            return best
        }.value
        transcripts = Array(best.values)
        unlistened = itemsByKey.filter { best[$0.key] == nil }.map(\.value).sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        search()
    }

    @ObservationIgnored private var searchTask: Task<Void, Never>?

    /// Searches off the main thread; a newer query replaces one still running (typing stays smooth).
    func search() {
        searchTask?.cancel()
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { hits = []; return }
        let transcripts = self.transcripts
        searchTask = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { StorySearch.search(text, transcripts: transcripts) }.value
            guard !Task.isCancelled, let self else { return }
            let items = self.itemsByKey
            self.hits = found
                .filter { items[$0.key] != nil }
                .sorted { (items[$0.key]?.date ?? .distantPast) > (items[$1.key]?.date ?? .distantPast) }
        }
    }

    func remember() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        recent.removeAll { $0.caseInsensitiveCompare(text) == .orderedSame }
        recent.insert(text, at: 0)
        recent = Array(recent.prefix(8))
        UserDefaults.standard.set(recent, forKey: Self.recentKey)
    }

    /// "Listen to the Other 38": transcribes the videos not listened to yet (like Story Edit's listening).
    func listenToOthers() {
        guard listenTask == nil, !unlistened.isEmpty else { return }
        // Two transcriptions at once would each run at half speed and compete for the recogniser.
        if StorySession.shared.model?.isTranscribing == true {
            listenMessage = "Story Edit is transcribing its videos now. Try again when it\u{2019}s done."
            return
        }
        let items = unlistened
        listenDone = 0
        listenTotal = items.count
        listenMessage = nil
        listenTask = Task { [weak self] in
            guard let self else { return }
            let awake = KeepAwake.jobOwner("story-search")
            KeepAwake.begin(.storyEdit, owner: awake)
            self.work.begin(title: "Transcribing videos", subtitle: CountText.of(items.count, "video"))
            var outcome = BackgroundWorkOutcome.success
            _ = await StorySpeechLanguages.authorize()
            let locales = await StoryLanguageChoice.locales()
            if locales.isEmpty {
                self.listenMessage = "No speech language is installed for on-device recognition. \(StorySpeechLanguages.installHelp)"
                outcome = .failure
            } else {
                let transcriber = StoryTranscriber(locales: locales)
                for item in items {
                    if Task.isCancelled { outcome = .cancelled; break }
                    if let asset = try? await BestVideoLibrary.asset(for: item, allowNetwork: false) {
                        let duration = (try? await asset.load(.duration).seconds) ?? item.duration
                        let video = StoryVideo(id: "v1", item: item, duration: duration, date: item.date)
                        do {
                            _ = try await transcriber.transcript(for: video, asset: asset, progress: { _ in })
                        } catch {
                            // Speech access off (and no iOS 26 language on the device): every video would
                            // fail the same way, silently. Say so, with the way to Settings, and stop.
                            if let message = Self.stopMessage(for: error) {
                                self.listenMessage = message
                                outcome = .failure
                                break
                            }
                        }
                    }
                    self.listenDone += 1
                    self.work.report(done: self.listenDone, of: items.count, verb: "Transcribing")
                }
            }
            KeepAwake.end(.storyEdit, owner: awake)
            self.work.finish(outcome)
            await self.reloadTranscripts()
            self.listenTask = nil
        }
    }

    func stopListening() {
        listenTask?.cancel()
    }

    /// The errors that would stop every other video too; nil for one video's own trouble.
    nonisolated static func stopMessage(for error: Error) -> String? {
        guard let speech = error as? StorySpeechError, speech == .notAuthorized else { return nil }
        return speech.localizedDescription
    }
}

struct StorySearchView: View {
    var onClose: () -> Void
    @State private var model = StorySearchModel()
    @State private var playing: StorySearchPlayback?

    var body: some View {
        NavigationStack {
            List {
                if model.query.trimmingCharacters(in: .whitespaces).isEmpty {
                    intro
                } else if model.hits.isEmpty {
                    Section {
                        Text("No Matches for \u{201C}\(model.query)\u{201D}." + (model.unlistened.isEmpty ? "" : (model.unlistened.count == 1 ? " 1 video is not transcribed yet." : " \(model.unlistened.count.formatted()) videos are not transcribed yet.")))
                            .foregroundStyle(.secondary)
                    }
                                    } else {
                    Section {
                        Text(StorySearch.summary(model.hits) + ". Transcripts can mishear words.").font(.footnote).foregroundStyle(.secondary)
                    }
                    .listRowBackground(Color.clear)
                    ForEach(model.hits) { hit in
                        if let item = model.itemsByKey[hit.key] { section(hit, item: item) }
                    }
                }
                coverage
            }
            .navigationTitle("Search Videos")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $model.query, prompt: "Words said in a video")
            .onSubmit(of: .search) { model.remember() }
            .onChange(of: model.query) { _, _ in model.search() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: close) { Image(systemName: "xmark").frame(width: HitTarget.minimum, height: HitTarget.minimum) }
                        .accessibilityLabel("Close")
                }
            }
            .task { await model.load() }
            .fullScreenCover(item: $playing) { playback in
                StorySearchPlayer(playback: playback, onClose: { playing = nil })
            }
        }
    }

    private func close() {
        model.stopListening()
        onClose()
    }

    @ViewBuilder
    private var intro: some View {
        Section {
            Text("Searches what was said in your videos, on this device.")
                .foregroundStyle(.secondary)
        }
                if !model.recent.isEmpty {
            Section(header: Text("Recent Searches").sectionLabel()) {
                ForEach(model.recent, id: \.self) { text in
                    Button(text) { model.query = text }
                }
            }
                    }
    }

    private func section(_ hit: StorySearchHit, item: BestVideoItem) -> some View {
        Section {
            ForEach(hit.matches) { match in
                Button {
                    playing = StorySearchPlayback(item: item, time: max(0, match.time - 2), sentence: match.sentence)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                        Text(StoryText.clock(match.time))
                            .font(.footnote.monospaced())
                            .padding(.horizontal, Spacing.s)
                            .padding(.vertical, 2)
                            .background(StoryStyle.raised, in: Capsule())
                        Text(Self.highlighted(match))
                            .font(.subheadline)
                        Spacer(minLength: 0)
                        Image(systemName: "play.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    .frame(minHeight: HitTarget.minimum)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Plays from two seconds before")
            }
        } header: {
            HStack(spacing: Spacing.m) {
                StoryThumbnailView(item: item, side: 44)
                VStack(alignment: .leading) {
                    Text(item.date?.formatted(date: .abbreviated, time: .shortened) ?? item.name).font(.subheadline.weight(.semibold))
                    Text(hit.matches.count == 1 ? "1 moment" : "\(hit.matches.count) moments").font(.caption)
                }
            }
            .textCase(nil)
            .foregroundStyle(.primary)
        }
            }

    /// The sentence in quotes with the matched words bold and underlined.
    static func highlighted(_ match: StorySearchMatch) -> AttributedString {
        let text = NSMutableAttributedString(string: match.sentence)
        for range in match.highlights where range.location + range.length <= text.length {
            text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            text.addAttribute(.font, value: UIFont.preferredFont(forTextStyle: .subheadline).storyBold(), range: range)
        }
        var result = (try? AttributedString(text, including: \.uiKit)) ?? AttributedString(match.sentence)
        result = AttributedString("\u{201C}") + result + AttributedString("\u{201D}")
        return result
    }

    @ViewBuilder
    private var coverage: some View {
        if model.loaded, model.totalVideos > 0 {
            Section {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Label("\(model.listenedCount) of \(model.totalVideos) videos are transcribed.", systemImage: "info.circle")
                        .font(.subheadline)
                    if model.isListening {
                        ProgressView(value: Double(model.listenDone), total: Double(max(1, model.listenTotal)))
                        HStack {
                            Text("Transcribing \(model.listenDone) of \(model.listenTotal) videos").font(.footnote.monospaced())
                            Spacer()
                            Button("Pause") { model.stopListening() }
                        }
                    } else if !model.unlistened.isEmpty {
                        Button("Transcribe the Other \(model.unlistened.count)") { model.listenToOthers() }
                            .buttonStyle(StoryButtonStyle(primary: false))
                    }
                    if let message = model.listenMessage {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, Spacing.xs)
            } footer: {
                Text("Speech is transcribed on this device. Finished transcripts are kept if you pause; the screen stays on while the app is open.")
            }
                    }
    }
}

private extension UIFont {
    func storyBold() -> UIFont {
        guard let descriptor = fontDescriptor.withSymbolicTraits(.traitBold) else { return self }
        return UIFont(descriptor: descriptor, size: 0)
    }
}

struct StorySearchPlayback: Identifiable {
    let id = UUID()
    let item: BestVideoItem
    let time: Double
    let sentence: String
}

/// Plays a search result from two seconds before the match, with the sentence as a subtitle; from
/// here the video can become a Story Edit.
struct StorySearchPlayer: View {
    let playback: StorySearchPlayback
    var onClose: () -> Void
    @State private var player = AVPlayer()
    @State private var message: String?
    @State private var story: StoryEditorBox?
    @State private var openEditor = false
    @State private var clips: ClipFinderModel?
    @State private var confirmReplace = false

    var body: some View {
        NavigationStack {
            VStack(spacing: Spacing.l) {
                ZStack(alignment: .bottom) {
                    Color.black
                    VideoPlayer(player: player)
                    Text("\u{201C}\(StoryText.shorten(playback.sentence, limit: 120))\u{201D}")
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .shadow(color: .black, radius: 3)
                        .padding(Spacing.m)
                        .allowsHitTesting(false)
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                if let clips {
                    ScrollView { ClipFinderPanel(model: clips, player: player).padding(.horizontal, Spacing.l) }
                } else {
                    Spacer()
                }
                StoryButtonPair {
                    Button("Find Highlights") {
                        if clips == nil { clips = ClipFinderModel(video: playback.item) }
                    }
                    .buttonStyle(StoryButtonStyle(primary: false))
                    .disabled(clips != nil)
                } primary: {
                    Button("Story Edit") {
                        player.pause()
                        // A story is open: starting this one deletes it and its versions, so ask first.
                        if StorySession.shared.model != nil {
                            confirmReplace = true
                        } else {
                            startStory()
                        }
                    }
                    .buttonStyle(StoryButtonStyle(primary: true))
                }
                .padding(Spacing.l)
            }
            .navigationTitle(playback.item.date?.formatted(date: .abbreviated, time: .shortened) ?? playback.item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        player.pause()
                        clips?.shutDown()
                        onClose()
                    } label: { Image(systemName: "xmark").frame(width: HitTarget.minimum, height: HitTarget.minimum) }
                        .accessibilityLabel("Close")
                }
            }
            .cullWorkspace()
            .task {
                do {
                    let asset = try await BestVideoLibrary.asset(for: playback.item, allowNetwork: false)
                    player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
                    await player.seek(to: CMTime(seconds: playback.time, preferredTimescale: 600))
                    player.play()
                } catch {
                    message = "This video could not be played on this device."
                }
            }
            .confirmationDialog("Start a new story?", isPresented: $confirmReplace, titleVisibility: .visible) {
                Button("Start New Story", role: .destructive) { startStory() }
            } message: {
                Text("The current story and its versions are deleted. Videos already saved stay in Photos; finished transcripts are kept.")
            }
            .sheet(item: $story) { box in
                NavigationStack {
                    StoryTranscribingView(model: box.model, onReady: { openEditor = true })
                        .toolbar { ToolbarItem(placement: .confirmationAction) { CloseButton { story = nil } } }
                }
                .fullScreenCover(isPresented: $openEditor) {
                    StoryEditorWorkspace(model: box.model, onClose: { openEditor = false; story = nil })
                }
            }
        }
    }
}

extension StorySearchPlayer {
    /// A new story from this video (replaces the open one, which the caller asked about).
    private func startStory() {
        let model = StoryEditorModel(title: playback.item.name, videos: [playback.item])
        StorySession.shared.replace(with: model)
        model.start()
        story = StoryEditorBox(model: model)
    }
}

/// Box so a model can drive `sheet(item:)`.
struct StoryEditorBox: Identifiable {
    let id = UUID()
    let model: StoryEditorModel
}
