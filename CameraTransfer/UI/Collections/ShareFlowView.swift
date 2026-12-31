import SwiftUI
import Photos

/// The one sharing flow: where to (50) → Review Before Sharing (51) [→ Caption Drafts (52)] → share.
/// System appearance. Present it with the items; it ends in the system share sheet or an album change.
struct ShareFlowView: View {
    let items: [ShareItem]
    /// Facts for Caption Drafts (nil: no caption step).
    var captionFacts: CaptionFacts?
    var thumbnails: [BestVideoItem] = []
    /// The new-favorites action: a new album starts with the dated session name.
    var forNewFavorites = false
    /// Cull: Photos may download originals from iCloud for the copies (Cull's setting).
    var allowICloudDownload = false
    var onDone: (String?) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var destination: ShareDestination?
    @State private var sharedAlbums: [(id: String, title: String, count: Int)] = []
    @State private var albums: [(id: String, title: String, count: Int)] = []
    @State private var showReview = false
    @State private var showAlbumPicker = false
    @State private var showNewAlbum = false
    @State private var lastUsed: ShareLastUsed?

    private var reviewButton: some View {
        Button(ShareFlowStart.reviewButtonTitle(chosen: destination != nil)) { showReview = true }
            .buttonStyle(StoryButtonStyle(primary: true))
            .disabled(destination == nil)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    let counts = ShareFlowText.items(items)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(counts.title).font(.headline)
                        Text(counts.detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if items.contains(where: \.isMedia) {
                    Section(header: Text("Shared Albums").sectionLabel()) {
                        ForEach(sharedAlbums, id: \.id) { album in
                            choice(.sharedAlbum(id: album.id, title: album.title), title: album.title,
                                   detail: (lastUsed == ShareLastUsed(id: album.id, shared: true) ? "Last used \u{00B7} " : "")
                                       + (album.count == 1 ? "1 item" : "\(album.count) items"), symbol: "rectangle.stack.badge.person.crop")
                        }
                        choice(.newSharedAlbum, title: "New Shared Album\u{2026}", detail: nil, symbol: "plus.rectangle.on.rectangle")
                    }
                }
                Section {
                    choice(.otherApps, title: "Messages, Mail, AirDrop, Other Apps\u{2026}", detail: nil, symbol: "square.and.arrow.up")
                    if items.contains(where: { if case .asset = $0 { return true } else { return false } }) {
                        Button { showAlbumPicker = true } label: {
                            HStack {
                                Label("An Album in Photos", systemImage: "rectangle.stack")
                                Spacer()
                                if case .photosAlbum(_, let title) = destination {
                                    Text(title).foregroundStyle(.secondary)
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                } else if case .newPhotosAlbum(let title) = destination {
                                    Text(title).foregroundStyle(.secondary).lineLimit(1)
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .accessibilityHint("Not shared with anyone")
                    }
                } header: {
                    Text("Or").sectionLabel()
                } footer: {
                    Label(ShareFlowText.sharedAlbumNote, systemImage: "info.circle")
                }
                BottomActionInlineSection { reviewButton }
            }
            .navigationTitle(ShareFlowText.sheetTitle(items.filter(\.isMedia).count))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .bottomActionBar { reviewButton }
            .navigationDestination(isPresented: $showReview) {
                if let destination {
                    ReviewBeforeSharingView(items: items, destination: destination, captionFacts: captionFacts,
                                            thumbnails: thumbnails, allowICloudDownload: allowICloudDownload) { message in
                        if message != nil { ShareLastUsed.save(destination) }
                        onDone(message)
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showAlbumPicker) {
                NavigationStack {
                    List {
                        Section {
                            Button { showNewAlbum = true } label: {
                                Label("New Album\u{2026}", systemImage: "plus.rectangle.on.rectangle")
                            }
                        }
                        Section {
                            ForEach(albums, id: \.id) { album in
                                Button {
                                    destination = .photosAlbum(id: album.id, title: album.title)
                                    showAlbumPicker = false
                                } label: {
                                    LabeledContent(album.title, value: "\(album.count)")
                                }
                            }
                        } footer: {
                            if albums.isEmpty { Text("No albums yet. Albums need Full Access to Photos.") }
                        }
                    }
                    .sheet(isPresented: $showNewAlbum) {
                        NewAlbumNameView(initial: NewAlbumName.initialText(forNewFavorites: forNewFavorites,
                                                                          base: NewFavoritesAlbumSettings.load().name,
                                                                          now: Date())) { title in
                            destination = .newPhotosAlbum(title: title)
                            showNewAlbum = false
                            showAlbumPicker = false
                        }
                    }
                    .navigationTitle("An Album in Photos")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showAlbumPicker = false } } }
                }
            }
            .task {
                if CullPhotosAccess.level.canRead {
                    sharedAlbums = CollectionAlbums.list(shared: true)
                    albums = CollectionAlbums.list(shared: false)
                }
                lastUsed = ShareLastUsed.load()
                if destination == nil {
                    destination = ShareFlowStart.initialDestination(hasMedia: items.contains(where: \.isMedia), lastUsed: lastUsed,
                                                                    sharedAlbums: sharedAlbums.map { ($0.id, $0.title) },
                                                                    albums: albums.map { ($0.id, $0.title) })
                }
            }
        }
    }

    private func choice(_ value: ShareDestination, title: String, detail: String?, symbol: String) -> some View {
        Button {
            destination = value
        } label: {
            HStack {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).foregroundStyle(.primary)
                        if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                    }
                } icon: {
                    Image(systemName: symbol)
                }
                Spacer()
                if destination == value {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(destination == value ? .isSelected : [])
    }
}

/// Review Before Sharing (51): location, possible other people, caption; one button.
struct ReviewBeforeSharingView: View {
    let items: [ShareItem]
    let destination: ShareDestination
    var captionFacts: CaptionFacts?
    var thumbnails: [BestVideoItem] = []
    var allowICloudDownload = false
    var onFinished: (String?) -> Void

    @State private var located: Set<String> = []
    @State private var unusual: [ShareItem] = []
    @State private var images: [String: UIImage] = [:]
    @State private var leftOut: Set<String> = []
    @State private var removeLocation = true
    @State private var caption: String?
    @State private var showCaption = false
    @State private var showWrite = false
    @State private var checking = true
    @State private var online = true
    @State private var working: String?
    @State private var problem: String?

    private var sharing: [ShareItem] { items.filter { !leftOut.contains($0.id) } }
    private var mediaCount: Int { sharing.filter(\.isMedia).count }

    var body: some View {
        List {
            Section {
                Text(intro)
            }
            if checking {
                Section { HStack(spacing: Spacing.s) { ProgressView(); Text("Checking on this device\u{2026}").foregroundStyle(.secondary) } }
            } else if destination.isShared && located.isEmpty && unusual.isEmpty {
                Section { Text(ShareFlowText.nothingToCheck).foregroundStyle(.secondary) }
            }
            if destination.isShared, !located.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Label(ShareFlowText.location(located.count), systemImage: "mappin.and.ellipse").font(.headline)
                        Text("People who receive them could see the place on a map.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Toggle(isOn: $removeLocation) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Remove location from shared copies")
                            Text("Your originals keep their location.").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if !unusual.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Label(ShareFlowText.people(unusual.count), systemImage: "person.2").font(.headline)
                        Text("People who do not appear in most of these photos. Nobody is identified or named.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ScrollView(.horizontal) {
                        HStack(spacing: Spacing.s) {
                            ForEach(unusual) { item in tile(item) }
                        }
                    }
                }
            }
            if destination.isShared {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Caption")
                            Text(caption ?? "None").font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer()
                        Button(caption == nil ? "Write\u{2026}" : "Change\u{2026}") { showWrite = true }
                            .buttonStyle(.borderless)
                    }
                    if captionFacts != nil {
                        Button("Suggest Drafts\u{2026}") { showCaption = true }
                            .buttonStyle(.borderless)
                    }
                    if let caption {
                        Button("Copy Caption") { UIPasteboard.general.string = caption }
                            .buttonStyle(.borderless)
                    }
                } footer: {
                    Text(ShareCaption.footer)
                }
            }
            if !online, destination.isShared, destination != .otherApps {
                Section {
                    Label(ShareFlowText.offline, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(StatusStyle.amber)
                }
            }
            if let problem {
                Section { Label(problem, systemImage: "xmark.circle").foregroundStyle(StatusStyle.red) }
            }
            Section {
            } footer: {
                Text(ShareFlowText.footer(destination, count: mediaCount))
            }
            BottomActionInlineSection { shareButton }
        }
        .dsInlineTitle("Review Before Sharing")
        .navigationBarTitleDisplayMode(.inline)
        .bottomActionBar { shareButton }
        // On the list itself, not on a row of the optional caption section.
        .sheet(isPresented: $showCaption) {
            if let captionFacts {
                CaptionDraftsView(facts: captionFacts, thumbnails: thumbnails) { chosen in caption = chosen }
            }
        }
        .sheet(isPresented: $showWrite) {
            CaptionWriteView(initial: caption ?? "") { chosen in caption = chosen }
        }
        .task { await check() }
    }

    private var shareButton: some View {
        Button {
            Task { await finish() }
        } label: {
            if let working { HStack(spacing: Spacing.s) { ProgressView(); Text(working) } } else { Text(buttonTitle) }
        }
        .buttonStyle(StoryButtonStyle(primary: true))
        .disabled(working != nil || sharing.isEmpty || checking)
    }

    private var buttonTitle: String {
        if !online, case .sharedAlbum(_, let title) = destination { return "Add to \(title) Anyway" }
        return ShareFlowText.button(count: max(mediaCount, sharing.isEmpty ? 0 : 1), destination: destination)
    }

    private var intro: String {
        let things = mediaCount == 1 ? "1 item" : "\(mediaCount) items"
        switch destination {
        case .sharedAlbum(_, let title): return "\(things) to \(NameInText.quoted(title))."
        case .newSharedAlbum: return "\(things) to a new Shared Album."
        case .otherApps: return "\(things) to an app you choose next."
        case .photosAlbum(_, let title), .newPhotosAlbum(let title): return "\(things) to the album \u{201C}\(title)\u{201D} in Photos."
        }
    }

    private func tile(_ item: ShareItem) -> some View {
        let out = leftOut.contains(item.id)
        return Button {
            if out { leftOut.remove(item.id) } else { leftOut.insert(item.id) }
        } label: {
            VStack(spacing: Spacing.xs) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let image = images[item.id] { Image(uiImage: image).resizable().scaledToFill() } else { Color.secondary.opacity(0.2) }
                    }
                    .frame(width: 88, height: 88)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
                    .opacity(out ? 0.4 : 1)
                    Image(systemName: out ? "circle" : "checkmark.circle.fill")
                        .foregroundStyle(out ? Color.secondary : Color.accentColor)
                        .background(Circle().fill(.background))
                        .padding(Spacing.xs)
                }
                Text(out ? "Left Out" : "Sharing").font(.caption)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(out ? "Photo, left out" : "Photo, sharing")
        .accessibilityHint(out ? "Shares it again" : "Leaves it out of this share")
    }

    private func check() async {
        checking = true
        located = ShareInspector.withLocation(items)
        online = destination.isShared ? await ShareInspector.isOnline() : true
        // People who appear only once matter before sharing with others; adding to an album in your own
        // library skips the face check.
        guard destination.isShared else {
            checking = false
            return
        }
        var prints: [String: [[Float]]] = [:]
        for item in items where item.isMedia && !item.isVideo {
            if Task.isCancelled { break }
            guard let image = await ShareInspector.image(item) else { continue }
            if items.count <= 60 { images[item.id] = UIImage(cgImage: image) }
            // Vision off the main thread, so the screen stays responsive while it checks.
            let faces = await Task.detached(priority: .userInitiated) { SharePeople.prints(image) }.value
            if !faces.isEmpty { prints[item.id] = faces }
        }
        let flagged = SharePeople.unusual(prints)
        unusual = items.filter { flagged.contains($0.id) }
        checking = false
    }

    private func finish() async {
        // A second quick tap does nothing while the first is adding or preparing.
        guard working == nil else { return }
        problem = nil
        switch destination {
        case .photosAlbum(let id, let title):
            guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject else {
                problem = "Couldn\u{2019}t find the album \u{201C}\(title)\u{201D}."
                return
            }
            working = "Adding\u{2026}"
            let ids = sharing.compactMap { item -> String? in if case .asset(let id, _) = item { return id } else { return nil } }
            do {
                let added = try await CollectionAlbums.add(ids, to: album)
                working = nil
                let message = "Added \(added.count == 1 ? "1 item" : "\(added.count) items") to \(NameInText.quoted(title))"
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                UndoCenter.shared.postAlbumAdd(message, added: added, album: album)
                onFinished(message)
            } catch {
                working = nil
                problem = NewAlbumName.failureMessage(error.localizedDescription)
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        case .newPhotosAlbum(let title):
            working = "Adding\u{2026}"
            let existed = CollectionAlbums.existing(title) != nil
            let target = await CollectionAlbums.target(title)
            guard let album = target.album else {
                working = nil
                problem = NewAlbumName.failureMessage(target.problem)
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                return
            }
            let ids = sharing.compactMap { item -> String? in if case .asset(let id, _) = item { return id } else { return nil } }
            do {
                let added = try await CollectionAlbums.add(ids, to: album)
                working = nil
                let message = existed ? NewAlbumName.existingMessage(title) : NewAlbumName.createdMessage(count: added.count, title: title)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                UndoCenter.shared.postAlbumAdd(message, added: added, album: album)
                onFinished(message)
            } catch {
                working = nil
                problem = NewAlbumName.failureMessage(error.localizedDescription)
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        case .sharedAlbum, .newSharedAlbum, .otherApps:
            working = "Preparing copies\u{2026}"
            let copies = await ShareCopies.copy(sharing, keepLocation: !removeLocation, allowICloud: allowICloudDownload)
            working = nil
            let texts = sharing.compactMap { item -> String? in if case .text(let text) = item { return text } else { return nil } }
            let shareItems = ShareCaption.activityItems(files: copies.files, texts: texts, caption: caption)
            guard !shareItems.isEmpty else {
                problem = copies.failures.first ?? "Nothing could be prepared."
                return
            }
            if !copies.failures.isEmpty { problem = copies.failures.prefix(3).joined(separator: " ") }
            let onlyAlbum = destination != .otherApps
            let count = copies.files.count
            let name: String
            if case .sharedAlbum(_, let title) = destination { name = title } else { name = "a Shared Album" }
            CullActivityPresenter.present(items: shareItems, excluded: CullSharePlanner.excludedActivities(onlySharedAlbum: onlyAlbum)) { _, completed in
                ShareCopies.removeTemporaryFiles()
                guard completed else { return }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onFinished(onlyAlbum ? "Handed \(count == 1 ? "1 item" : "\(count) items") to Photos for \(name)" : "Shared \(count == 1 ? "1 item" : "\(count) items")")
            }
        }
    }
}
