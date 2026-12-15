import SwiftUI
import Photos
import PhotosUI

/// Story Edit's first screen: suggested sets of videos, or a day, an album, a manual pick, or the videos
/// kept in this app.
struct StoryHomeView: View {
    var onClose: () -> Void

    @AppStorage("storyIntroSeen") private var introSeen = false
    @State private var library = StorySuggestionSource.Library()
    @State private var suggestions: [StorySuggestion] = []
    @State private var loading = true
    @State private var editor: StoryEditorModel?
    @State private var showDay = false
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var showAlbums = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var message: String?
    @State private var transcriptCount = StoryTranscriptStore.shared.count
    @State private var confirmDelete = false
    @State private var photosLevel = CullPhotosAccess.level

    var body: some View {
        NavigationStack {
            List {
                suggestionsSection
                chooseSection
                if let message {
                    Section { Text(message).font(.footnote) }
                }
                transcriptsSection
            }
            .navigationTitle("Story Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        editor?.close()
                        onClose()
                    }
                }
            }
            .navigationDestination(isPresented: Binding(get: { editor != nil }, set: { if !$0 { editor?.close(); editor = nil } })) {
                if let editor { StoryEditorScreen(model: editor) }
            }
            .sheet(isPresented: $showDay) { daySheet }
            .sheet(isPresented: $showAlbums) {
                StoryAlbumPicker { identifier, title in
                    showAlbums = false
                    open(title: title, items: BestVideoLibrary.photosVideos(.album(localIdentifier: identifier, title: title)))
                }
            }
            .fullScreenCover(isPresented: Binding(get: { !introSeen }, set: { if !$0 { introSeen = true } })) {
                StoryIntroView { introSeen = true }
            }
            .task { await reload() }
            .onChange(of: picked) { _, items in
                let identifiers = items.compactMap(\.itemIdentifier)
                picked = []
                guard !identifiers.isEmpty else {
                    if !items.isEmpty { message = "The picked videos can be used only with access to Photos." }
                    return
                }
                open(title: "Picked videos", items: BestVideoLibrary.photosVideos(.assets(identifiers, title: "Picked videos")))
            }
        }
    }

    private func reload() async {
        loading = true
        photosLevel = CullPhotosAccess.level
        let loaded = await StorySuggestionSource.load()
        library = loaded
        suggestions = StorySuggester.suggest(loaded.metas, now: Date())
        transcriptCount = StoryTranscriptStore.shared.count
        loading = false
    }

    private func open(title: String, items: [BestVideoItem]) {
        guard !items.isEmpty else {
            message = "No videos were found there."
            return
        }
        message = nil
        editor = StoryEditorModel(title: title, videos: items)
    }

    // MARK: Sections

    @ViewBuilder
    private var suggestionsSection: some View {
        Section {
            if loading {
                HStack(spacing: Spacing.s) {
                    ProgressView()
                    Text("Looking through your videos\u{2026}").foregroundStyle(.secondary)
                }
            } else if suggestions.isEmpty {
                Text("No suggestions yet. Sets need at least two videos and 20 seconds of footage.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(suggestions) { suggestion in
                    Button {
                        open(title: suggestion.title, items: suggestion.videoIDs.compactMap { library.items[$0] })
                    } label: {
                        StorySuggestionRow(suggestion: suggestion, items: suggestion.videoIDs.compactMap { library.items[$0] })
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("Suggested Stories")
        } footer: {
            if let note = library.note {
                Text(note)
            } else {
                Text("Grouped by time, place, camera and what is said, on this device. Places are never looked up online.")
            }
        }
    }

    @ViewBuilder
    private var chooseSection: some View {
        Section {
            if photosLevel.canRead {
                Button { showDay = true } label: {
                    Label("A Day\u{2026}", systemImage: "calendar")
                }
                if photosLevel == .full {
                    Button { showAlbums = true } label: {
                        Label("An Album\u{2026}", systemImage: "rectangle.stack")
                    }
                }
                PhotosPicker(selection: $picked, matching: .videos, photoLibrary: .shared()) {
                    Label("Choose Videos\u{2026}", systemImage: "video.badge.plus")
                }
            } else {
                Button {
                    Task {
                        photosLevel = await CullPhotosAccess.request()
                        await reload()
                    }
                } label: {
                    Label("Allow Access to Photos\u{2026}", systemImage: "photo.on.rectangle")
                }
            }
            Button {
                open(title: "Videos in This App", items: BestVideoLibrary.folderVideos(root: LibraryStore.shared.documentsURL, day: nil))
            } label: {
                Label("Videos Kept in This App", systemImage: "folder")
            }
        } header: {
            Text("Or Choose Videos")
        }
    }

    private var transcriptsSection: some View {
        Section {
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Label("Delete Transcripts", systemImage: "trash")
            }
            .disabled(transcriptCount == 0)
            .confirmationDialog("Delete all \(transcriptCount) transcripts?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete Transcripts", role: .destructive) {
                    StoryTranscriptStore.shared.deleteAll()
                    transcriptCount = StoryTranscriptStore.shared.count
                }
            } message: {
                Text("Only the text kept by this app is deleted. Your videos are not touched. Videos are listened to again the next time.")
            }
        } header: {
            Text("Transcripts")
        } footer: {
            Text(transcriptCount == 1 ? "1 transcript is kept in this app, on this device only."
                 : "\(transcriptCount) transcripts are kept in this app, on this device only.")
        }
    }

    private var daySheet: some View {
        NavigationStack {
            Form {
                DatePicker("Day", selection: $day, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
            }
            .navigationTitle("Choose a Day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showDay = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use Day") {
                        showDay = false
                        let start = Calendar.current.startOfDay(for: day)
                        open(title: start.formatted(date: .complete, time: .omitted), items: BestVideoLibrary.photosVideos(.day(start)))
                    }
                }
            }
        }
        .presentationDetents([.large])
    }
}

struct StorySuggestionRow: View {
    let suggestion: StorySuggestion
    let items: [BestVideoItem]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(suggestion.title)
                .font(.headline)
            Text(suggestion.reason)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: Spacing.xs) {
                ForEach(items.prefix(5)) { item in
                    StoryThumbnailView(item: item, side: 52)
                }
                if items.count > 5 {
                    Text("+\(items.count - 5)")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.leading, Spacing.xs)
                }
            }
        }
        .padding(.vertical, Spacing.xs)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens these videos to make a story edit")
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
                        HStack {
                            Text(album.title)
                            Spacer()
                            Text("\(album.count)").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Albums")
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
