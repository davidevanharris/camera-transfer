import SwiftUI
import UIKit

// Best of the day: the ranked list (large feed or compact grid), the category chips, look-alikes,
// the full-screen viewer and the list options.

struct BestOfDayResultsView: View {
    let model: BestOfDayModel

    @State private var viewerStart: CullContentID?
    @State private var videoTarget: CullContentID?
    @State private var alternativesFor: BestSuggestion?
    @State private var shareTarget: CullShareTarget?
    @State private var showSettings = false
    @State private var showShareResults = false
    @State private var confirmTop = false
    @State private var trimPlans: [(id: CullContentID, plan: BestVideo.TrimPlan)] = []
    @State private var confirmTrimAll = false
    @State private var planningTrims = false
    @State private var trimAllFavorite = false

    private var session: CullSessionModel { model.session }

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 700
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Spacing.m) {
                    BestOfDayHeader(model: model, onStop: { model.stop() })
                    if model.hasResults && !model.suggestions.isEmpty {
                        BestCategoryChips(model: model)
                    }
                    list(wide: wide)
                    if !model.dismissed.isEmpty {
                        Button("Show the \(model.dismissed.count) Dismissed Again") { model.restoreDismissed() }
                            .font(.footnote)
                            .frame(minHeight: HitTarget.minimum)
                    }
                    if model.hasResults {
                        Text("These are suggestions from measurements made on this device: sharpness, eyes, smiles, exposure and look-alikes. Taste is yours: heart what you love and swipe away what you don't.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, Spacing.s)
                    }
                }
                .padding(Spacing.m)
            }
        }
        .navigationTitle(session.sourceTitle.isEmpty ? "Best Photos" : session.sourceTitle)
        .navigationBarTitleDisplayMode(.inline)
        // The same dark photo workspace as the burst review, so moving between them keeps one look.
        .cullWorkspace()
        .toolbar { toolbar }
        // G and ⌘Z: the toolbar's grid and Undo buttons (`KeyShortcuts.bestPhotos`).
        .background {
            ShortcutKeyButtons(KeyShortcuts.entries(in: .bestPhotos), isEnabled: { entry in
                entry.action != "undo" || session.canUndo
            }, perform: { entry in
                switch entry.action {
                case "grid": toggleGrid()
                case "undo": session.undo()
                default: break
                }
            })
        }
        .shortcutScreen([.bestPhotos])
        .confirmationDialog("Favorite the Top Suggestions?", isPresented: $confirmTop, titleVisibility: .visible) {
            ForEach(model.favoriteTopChoices, id: \.self) { count in
                Button(count == model.notYetFavorite.count && count > 5 ? "Favorite All \(count)" : "Favorite the Top \(count)") {
                    model.favoriteTop(count)
                }
            }
        } message: {
            Text(session.sourceKind == .photos
                 ? "They become Favorites in Apple Photos now. Undo is in the toolbar for photos."
                 : "Photos become Favorites when imported to Photos.")
        }
        .confirmationDialog(trimAllTitle, isPresented: $confirmTrimAll, titleVisibility: .visible) {
            Button("Save \(CountText.of(trimCopyCount, "Copy", "Copies"))") {
                let plans = trimPlans
                let favorite = trimAllFavorite
                Task { await model.trimAll(plans, favorite: favorite) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(trimAllMessage)
        }
        .fullScreenCover(item: Binding(get: { viewerStart.map(BestViewerTarget.init) }, set: { viewerStart = $0?.id })) { target in
            BestOfDayViewer(model: model, start: target.id) { viewerStart = nil }
        }
        // Screenshot mode only (`-SampleOpenViewer YES`): opens the first photo once the list has one.
        .task(id: model.visible.first { $0.kind == .photo }?.id) {
            guard SampleMode.isActive, UserDefaults.standard.bool(forKey: "SampleOpenViewer"), viewerStart == nil,
                  let first = model.visible.first(where: { $0.kind == .photo }) else { return }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if viewerStart == nil { viewerStart = first.id }
        }
        .sheet(item: Binding(get: { videoTarget.map(BestViewerTarget.init) }, set: { videoTarget = $0?.id })) { target in
            BestOfDayVideoDetail(model: model, id: target.id)
        }
        .sheet(item: $alternativesFor) { suggestion in
            BestOfDayAlternatives(model: model, suggestion: suggestion)
        }
        .sheet(item: $shareTarget) { target in
            CullSharedAlbumSheet(model: session, ids: target.ids)
        }
        .sheet(isPresented: $showShareResults) {
            ResultsSyncSheet { showShareResults = false }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                BestOfDaySettingsForm(settings: model.settings) { model.updateSettings($0) }
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) { CloseButton { showSettings = false } }
                    }
            }
        }
        .overlay {
            if planningTrims {
                ProgressView("Working out sizes\u{2026}")
                    .padding(Spacing.l)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.field))
            }
        }
    }

    // MARK: List

    @ViewBuilder
    private func list(wide: Bool) -> some View {
        let items = model.visible
        if model.settings.gridLayout {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 140 : 104), spacing: Spacing.xs)], spacing: Spacing.xs) {
                ForEach(items) { suggestion in
                    BestOfDayGridCell(model: model, suggestion: suggestion) { open(suggestion) }
                }
            }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 300 : 280), spacing: Spacing.m)], spacing: Spacing.l) {
                ForEach(items) { suggestion in
                    BestOfDayCard(model: model, suggestion: suggestion,
                                  onOpen: { open(suggestion) },
                                  onSimilar: { alternativesFor = suggestion })
                }
            }
        }
        if items.isEmpty && !model.hasResults && (model.isRunning || model.photoProgress != nil) {
            // Not blank while the photos are measured: grey tiles where the list will be.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 140 : 104), spacing: Spacing.xs)], spacing: Spacing.xs) {
                ForEach(0..<(wide ? 12 : 6), id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.dsFill)
                        .aspectRatio(1, contentMode: .fit)
                }
            }
            .accessibilityHidden(true)
        }
        if model.hasResults && items.isEmpty && !model.isRunning {
            EmptyStateView(symbol: "sparkles", title: model.suggestions.isEmpty ? "Nothing to Suggest" : "None in This Category",
                           message: model.suggestions.isEmpty ? "No analyzed photo or video of this selection could be suggested." : "Choose All to see the whole list.")
        }
    }

    private func toggleGrid() {
        var settings = model.settings
        settings.gridLayout.toggle()
        model.updateSettings(settings)
    }

    private func open(_ suggestion: BestSuggestion) {
        if suggestion.kind == .video {
            videoTarget = suggestion.id
        } else {
            viewerStart = suggestion.id
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                session.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(!session.canUndo)
            .accessibilityLabel("Undo")
            Button {
                toggleGrid()
            } label: {
                Image(systemName: model.settings.gridLayout ? "rectangle.grid.1x2" : "square.grid.3x3")
            }
            .accessibilityLabel(model.settings.gridLayout ? "Show Large Photos" : "Show Grid")
            // Rebuilt only when an item turns on or off, not while the list fills in.
            StableMenu(key: [model.notYetFavorite.isEmpty, model.trimmableVideos.isEmpty, model.favoritesInList.isEmpty]) {
                Button {
                    presentAfterMenu { confirmTop = true }
                } label: {
                    Label("Favorite the Top\u{2026}", systemImage: "heart")
                }
                .disabled(model.notYetFavorite.isEmpty)
                Button {
                    planTrimAll()
                } label: {
                    Label("Trim All Suggested Videos\u{2026}", systemImage: "scissors")
                }
                .disabled(model.trimmableVideos.isEmpty)
                Button {
                    let ids = model.favoritesInList
                    presentAfterMenu { shareTarget = CullShareTarget(ids: ids) }
                } label: {
                    Label("Share Favorites\u{2026}", systemImage: "square.and.arrow.up")
                }
                .disabled(model.favoritesInList.isEmpty)
                Button {
                    presentAfterMenu { showSettings = true }
                } label: {
                    Label("List Options\u{2026}", systemImage: "slider.horizontal.3")
                }
                Button {
                    presentAfterMenu { showShareResults = true }
                } label: {
                    Label(ResultsSyncWording.menuTitle, systemImage: "arrow.triangle.2.circlepath")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .equatable()
            .accessibilityLabel("More options for these picks")
        }
    }

    // MARK: Trim all

    private var trimCopyCount: Int { trimPlans.reduce(0) { $0 + $1.plan.pieces.count } }

    private var trimAllTitle: String {
        let videos = trimPlans.count
        return "Save Trimmed Copies of \(videos) \(videos == 1 ? "Video" : "Videos")?"
    }

    private var trimAllMessage: String {
        let bytes = trimPlans.reduce(Int64(0)) { $0 + $1.plan.estimatedBytes }
        let size = bytes > 0 ? ", about \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))" : ""
        let place = session.sourceKind == .photos ? "They are added to Photos next to the originals." : "They are saved in the app's Best Parts folder."
        return "This makes \(trimCopyCount) new \(trimCopyCount == 1 ? "video" : "videos")\(size), each the best part of its video. \(place) The originals stay as they are."
    }

    private func planTrimAll() {
        planningTrims = true
        Task {
            trimPlans = await model.planAll()
            planningTrims = false
            confirmTrimAll = !trimPlans.isEmpty
        }
    }
}

struct BestViewerTarget: Identifiable {
    let id: CullContentID
}

// MARK: - Header

/// Progress while measuring, then what the list holds and why some places went elsewhere.
struct BestOfDayHeader: View {
    let model: BestOfDayModel
    var onStop: () -> Void

    private var session: CullSessionModel { model.session }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if session.phase == .loading {
                ProgressRow(title: "Reading \(session.sourceTitle)\u{2026} \(CullProgressWording.readCount(session.loadedCount, of: session.loadedTotal))", value: nil)
            }
            if let progress = model.photoProgress {
                ProgressRow(title: "\(progress.done.formatted()) of \(progress.total.formatted()) analyzed",
                            detail: "The list fills in as photos are measured.",
                            value: progress.total > 0 ? Double(progress.done) / Double(progress.total) : nil,
                            cancelTitle: "Stop", onCancel: onStop)
            }
            if model.isAnalysingVideos {
                ProgressRow(title: model.videos.isEmpty ? "Looking for videos\u{2026}" : "Videos: analyzed \(model.videoDone) of \(model.videos.count)",
                            value: model.videos.isEmpty ? nil : Double(model.videoDone) / Double(max(1, model.videos.count)),
                            cancelTitle: "Stop", onCancel: { model.stopVideos() })
            }
            if model.hasResults {
                Text(summary)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(model.notes, id: \.self) { note in
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let excluded = model.excludedSummary {
                    Text(excluded)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if session.items.isEmpty && session.phase == .finished && !model.isAnalysingVideos && model.videos.isEmpty {
                Text("No photos or videos for this day.").foregroundStyle(.secondary)
            }
            if let message = session.message {
                Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let message = model.videoMessage {
                Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let notice = session.reviewNotice {
                Text(notice).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var summary: String {
        let list = model.shown
        let people = list.filter { $0.isPeople && $0.kind == .photo }.count
        let others = list.filter { !$0.isPeople && $0.kind == .photo }.count
        let videos = list.filter { $0.kind == .video }.count
        var parts = ["\(people.formatted()) with people", "\(others.formatted()) without people"]
        if videos > 0 { parts.append(CountText.of(videos, "video")) }
        let prefix = model.isRunning ? "Best so far" : CountText.of(list.count, "pick").capitalizedFirst
        return "\(prefix): \(parts.joined(separator: ", ")), from \(CountText.of(model.candidateCount, "candidate")) (one per burst or group of similar photos)."
    }
}

// MARK: - Chips

/// All / People / Not People / Videos. Scrolls sideways when it does not fit, never widens the screen.
struct BestCategoryChips: View {
    let model: BestOfDayModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.s) {
                ForEach(BestCategoryFilter.allCases) { filter in
                    let count = model.count(filter)
                    if filter != .videos || count > 0 {
                        chip(filter, count: count)
                    }
                }
            }
            .padding(.vertical, Spacing.xxs)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show these picks")
    }

    private func chip(_ filter: BestCategoryFilter, count: Int) -> some View {
        let selected = model.category == filter
        return Button {
            model.category = filter
        } label: {
            Text("\(filter.rawValue) \(count)")
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .lineLimit(1)
                .padding(.horizontal, Spacing.m)
                .frame(minHeight: HitTarget.minimum)
                .foregroundStyle(selected ? Color.dsOnAccent : Color.primary)
                .background(selected ? Color.accentColor : Color.dsFill, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(filter.rawValue), \(count)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Heart

/// Favorite for photos (through the culling session, undoable) and Photos videos (straight to Photos).
struct BestHeartButton: View {
    let model: BestOfDayModel
    let id: CullContentID
    var size: CGFloat = 44

    var body: some View {
        if model.canFavorite(id) {
            let on = model.isFavorite(id)
            Button {
                model.toggleFavorite(id)
                CullHeartFeedback.tapped(on: !on)
            } label: {
                Image(systemName: on ? "heart.fill" : "heart")
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(on ? Color.pink : Color.white)
                    .frame(width: size, height: size)
                    .background(.black.opacity(0.45), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(on ? "Remove Favorite" : "Favorite")
        }
    }
}

/// Share one photo: the system share sheet (Messages, AirDrop, Save to Files…) with a copy of the photo.
@MainActor
enum BestPhotoShare {
    static let title = "Share\u{2026}"
    static let symbol = "square.and.arrow.up"

    /// Photos only: a video suggestion is not a shot of the session.
    static func canShare(_ model: BestOfDayModel, _ suggestion: BestSuggestion) -> Bool {
        suggestion.kind == .photo && model.session.item(suggestion.id) != nil
    }

    static func share(_ model: BestOfDayModel, _ id: CullContentID) {
        let session = model.session
        guard let item = session.item(id) else { return }
        Task { @MainActor in
            let prepared = await CullShareExport.prepare([item], allowNetwork: CullPreferences.allowICloudDownload())
            let folder = prepared.folder
            guard !prepared.files.isEmpty else {
                try? FileManager.default.removeItem(at: folder)
                session.appendLog("Share: \(item.name) could not be prepared: \(prepared.failures.first ?? "no file")")
                notify(session, "This photo couldn't be shared: its file can't be read now. The photo is unchanged.")
                return
            }
            let shown = CullActivityPresenter.present(items: prepared.files, excluded: []) { activity, completed in
                try? FileManager.default.removeItem(at: folder)
                session.appendLog("Share sheet: \(completed ? "shared" : "closed")\(activity.map { " (\($0.rawValue))" } ?? "")")
            }
            if !shown {
                try? FileManager.default.removeItem(at: folder)
                notify(session, "The share sheet couldn't be shown. Try again.")
            }
        }
    }

    private static func notify(_ session: CullSessionModel, _ text: String) {
        session.reviewNotice = text
        AccessibilityNotification.Announcement(text).post()
    }
}

/// Rank number over a photo.
struct BestRankBadge: View {
    let position: Int
    var small = false

    var body: some View {
        Text("\(position)")
            .font((small ? Font.caption : Font.headline).weight(.semibold).monospaced())
            .foregroundStyle(.white)
            .padding(.horizontal, small ? 6 : 10)
            .padding(.vertical, small ? 2 : 4)
            .overPhotoBackground(Capsule())
            .accessibilityLabel("Number \(position)")
    }
}

/// Play symbol and duration over a video's frame.
struct BestVideoBadge: View {
    let duration: Double
    var small = false

    var body: some View {
        Label(BestVideoText.duration(duration), systemImage: "play.fill")
            .font((small ? Font.caption2 : Font.caption).weight(.semibold).monospaced())
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, small ? 5 : 8)
            .padding(.vertical, small ? 2 : 4)
            .overPhotoBackground(Capsule())
            .accessibilityLabel("Video, \(BestVideoText.duration(duration))")
    }
}

// MARK: - Feed card

/// One suggestion: large image, rank, heart, reason, "+N similar"; swipe sideways to dismiss.
struct BestOfDayCard: View {
    let model: BestOfDayModel
    let suggestion: BestSuggestion
    var onOpen: () -> Void
    var onSimilar: () -> Void

    @State private var image: UIImage?
    @State private var offset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            picture
            Text(suggestion.reason)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            if let caption {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            actions
        }
        .offset(x: offset)
        .opacity(1 - min(0.6, abs(offset) / 300))
        .simultaneousGesture(dismissGesture)
        .contextMenu {
            if model.canFavorite(suggestion.id) {
                Button {
                    model.toggleFavorite(suggestion.id)
                } label: {
                    Label(model.isFavorite(suggestion.id) ? "Remove Favorite" : "Favorite",
                          systemImage: model.isFavorite(suggestion.id) ? "heart.slash" : "heart")
                }
            }
            if BestPhotoShare.canShare(model, suggestion) {
                Button {
                    BestPhotoShare.share(model, suggestion.id)
                } label: {
                    Label(BestPhotoShare.title, systemImage: BestPhotoShare.symbol)
                }
            }
            Button {
                model.dismiss(suggestion.id)
            } label: {
                Label("Not This One", systemImage: "hand.thumbsdown")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: suggestion.kind == .video ? "Open Video" : "Open Photo", onOpen)
        .accessibilityAction(named: "Not This One") { model.dismiss(suggestion.id) }
        .task(id: suggestion.id) {
            image = model.cachedImage(suggestion.id)
            if image == nil {
                // A short wait so photos scrolled past quickly are never loaded.
                try? await Task.sleep(nanoseconds: 60_000_000)
                guard !Task.isCancelled else { return }
                image = await model.image(suggestion.id)
            }
        }
    }

    private var picture: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.secondary.opacity(0.12))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: Spacing.xs) {
                BestRankBadge(position: suggestion.position)
                if let duration = videoDuration { BestVideoBadge(duration: duration) }
            }
            .padding(Spacing.s)
            BestHeartButton(model: model, id: suggestion.id, size: 48)
                .padding(Spacing.s)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .aspectRatio(4.0 / 3.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: Radius.field))
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
    }

    @ViewBuilder
    private var actions: some View {
        let similar = suggestion.similar.count
        let trimmable = suggestion.kind == .video && (model.videoSummaries[suggestion.id]?.facts.best != nil)
        if similar > 0 || trimmable {
            // Wraps onto two lines rather than squeezing (large text sizes).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.s) { actionButtons(similar: similar, trimmable: trimmable) }
                VStack(alignment: .leading, spacing: Spacing.xs) { actionButtons(similar: similar, trimmable: trimmable) }
            }
        }
    }

    @ViewBuilder
    private func actionButtons(similar: Int, trimmable: Bool) -> some View {
        if similar > 0 {
            Button(action: onSimilar) {
                Label("+\(similar) Similar", systemImage: "square.stack")
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .frame(minHeight: HitTarget.minimum)
            .accessibilityLabel("\(similar) similar \(similar == 1 ? "shot" : "shots")")
            .accessibilityHint("Shows the look-alikes so you can choose a different one.")
        }
        if trimmable {
            Button(action: onOpen) {
                Label(trimLabel, systemImage: "scissors")
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .frame(minHeight: HitTarget.minimum)
        }
    }

    private var trimLabel: String {
        switch model.trimStates[suggestion.id] {
        case .working?: return "Saving Copy\u{2026}"
        case .done?: return "Trimmed Copy Saved"
        default: return "Best Part\u{2026}"
        }
    }

    private var videoDuration: Double? {
        guard suggestion.kind == .video else { return nil }
        return model.videoAnalyses[suggestion.id]?.duration ?? model.video(suggestion.id)?.duration
    }

    private var caption: String? {
        if let item = model.session.item(suggestion.id), let date = item.captureDate {
            return "\(item.name) · \(date.formatted(date: .omitted, time: .shortened))"
        }
        if let video = model.video(suggestion.id) {
            return [video.name, video.date?.formatted(date: .omitted, time: .shortened)].compactMap { $0 }.joined(separator: " · ")
        }
        return nil
    }

    private var dismissGesture: some Gesture {
        DragGesture(minimumDistance: 30)
            .onChanged { value in
                if abs(value.translation.width) > abs(value.translation.height) * 1.5 { offset = value.translation.width }
            }
            .onEnded { value in
                if abs(value.translation.width) > 120 && abs(value.translation.width) > abs(value.translation.height) * 1.5 {
                    if reduceMotion {
                        model.dismiss(suggestion.id)
                    } else {
                        withAnimation(.easeOut(duration: 0.2)) { offset = value.translation.width > 0 ? 600 : -600 }
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 200_000_000)
                            model.dismiss(suggestion.id)
                        }
                    }
                } else {
                    withAnimation(reduceMotion ? nil : .default) { offset = 0 }
                }
            }
    }
}

// MARK: - Grid cell

/// A compact square: rank, Favorite mark, video badge. Tap opens; long press for actions.
struct BestOfDayGridCell: View {
    let model: BestOfDayModel
    let suggestion: BestSuggestion
    var onOpen: () -> Void

    @State private var image: UIImage?

    var body: some View {
        Color.secondary.opacity(0.12)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .overlay(alignment: .topLeading) {
                BestRankBadge(position: suggestion.position, small: true).padding(Spacing.xs)
            }
            .overlay(alignment: .bottomLeading) {
                if suggestion.kind == .video, let duration = model.videoAnalyses[suggestion.id]?.duration ?? model.video(suggestion.id)?.duration {
                    BestVideoBadge(duration: duration, small: true).padding(Spacing.xs)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if model.isFavorite(suggestion.id) {
                    Image(systemName: "heart.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.pink)
                        .padding(5)
                        .overPhotoBackground(Circle())
                        .padding(Spacing.xs)
                        .accessibilityLabel("Favorite")
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.thumbnail))
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            .contextMenu {
                if model.canFavorite(suggestion.id) {
                    Button {
                        model.toggleFavorite(suggestion.id)
                    } label: {
                        Label(model.isFavorite(suggestion.id) ? "Remove Favorite" : "Favorite",
                              systemImage: model.isFavorite(suggestion.id) ? "heart.slash" : "heart")
                    }
                }
                if BestPhotoShare.canShare(model, suggestion) {
                    Button {
                        BestPhotoShare.share(model, suggestion.id)
                    } label: {
                        Label(BestPhotoShare.title, systemImage: BestPhotoShare.symbol)
                    }
                }
                Button {
                    model.dismiss(suggestion.id)
                } label: {
                    Label("Not This One", systemImage: "hand.thumbsdown")
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Number \(suggestion.position), \(suggestion.kind == .video ? "video" : (suggestion.isPeople ? "photo with people" : "photo"))"
                                + (model.isFavorite(suggestion.id) ? ", Favorite" : ""))
            .accessibilityHint(suggestion.reason)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Not This One") { model.dismiss(suggestion.id) }
            .task(id: suggestion.id) {
                image = model.cachedImage(suggestion.id, grid: true)
                if image == nil {
                    try? await Task.sleep(nanoseconds: 60_000_000)
                    guard !Task.isCancelled else { return }
                    image = await model.image(suggestion.id, grid: true)
                }
            }
    }
}

// MARK: - Look-alikes

/// The pick and the look-alikes held back because of it; choose which one the list shows.
struct BestOfDayAlternatives: View {
    let model: BestOfDayModel
    let suggestion: BestSuggestion
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Text("Choose the one to show in the list. Nothing else changes; hearts still work in the list.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Spacing.s)], spacing: Spacing.s) {
                        ForEach([suggestion.id] + suggestion.similar, id: \.self) { id in
                            BestAlternativeCell(model: model, id: id, isCurrent: id == suggestion.id) {
                                model.swap(suggestion.id, with: id)
                                dismiss()
                            }
                        }
                    }
                }
                .padding(Spacing.m)
            }
            .navigationTitle("Similar Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

struct BestAlternativeCell: View {
    let model: BestOfDayModel
    let id: CullContentID
    let isCurrent: Bool
    var onChoose: () -> Void
    @State private var image: UIImage?

    var body: some View {
        Button(action: onChoose) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Color.secondary.opacity(0.12)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let image {
                            Image(uiImage: image).resizable().scaledToFill()
                        }
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: Radius.thumbnail))
                    .overlay {
                        if isCurrent {
                            RoundedRectangle(cornerRadius: Radius.thumbnail).strokeBorder(Color.accentColor, lineWidth: 3)
                        }
                    }
                Text(isCurrent ? "In the list" : (model.session.item(id)?.name ?? ""))
                    .font(.caption.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isCurrent ? "In the list" : "Show this one instead")
        .task(id: id) {
            image = model.cachedImage(id, grid: true)
            if image == nil { image = await model.image(id, grid: true) }
        }
    }
}

// MARK: - Full screen

/// Full screen photos with the persistent zoom of the review: moving to the next suggestion keeps the
/// zoom and the part of the image. Videos open their own sheet instead. Swipe left / right pages, swipe
/// down closes; nothing here keeps or rejects, so no Keep / Reject animation plays.
struct BestOfDayViewer: View {
    let model: BestOfDayModel
    let start: CullContentID
    var onClose: () -> Void

    @State private var current: CullContentID?
    @State private var image: CullDisplayImage?
    @State private var failure: String?
    /// The list position of the last photo shown, so the viewer stays near it when re-ranking moves the
    /// photo out of the list.
    @State private var lastPosition: Int?
    @State private var editing: CullEditRequest?
    @State private var nearby: NearbyPhotosTarget?
    /// The thumbnail strip moving under a finger: its tick, and the full photo waits until it slows.
    @State private var scrubber = BurstScrubber()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isCompactHeight) private var compactHeight
    @Environment(\.dynamicTypeSize) private var typeSize

    private var list: [BestSuggestion] { model.visible.filter { $0.kind == .photo } }

    /// The counter, the photo's actions, Share and the heart. Compact folds Nearby, Crop and Edit into one
    /// Photo Actions menu, where the three buttons do not fit (as in Full Screen).
    private func topBarRow(id: CullContentID, index: Int?, compact: Bool) -> some View {
        HStack(spacing: 8) {
            if let counter = BestViewerPaging.counter(index: index, count: list.count) {
                Text(counter)
                    .font(.footnote)
                    .monospaced()
                    .lineLimit(1)
                    .fixedSize()
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .overPhotoBackground(Capsule())
                    .foregroundStyle(.white)
            }
            Spacer(minLength: 8)
            if compact {
                photoActionsMenu(id: id)
            } else {
                CullEditButtons(source: session.editSource(for: id), nearby: session.item(id)?.assetIdentifier,
                                showNearby: { nearby = $0 }) { editing = $0 }
            }
            if session.item(id) != nil {
                Button {
                    BestPhotoShare.share(model, id)
                } label: {
                    Image(systemName: BestPhotoShare.symbol)
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .overPhotoBackground(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .accessibilityLabel("Share")
            }
            BestHeartButton(model: model, id: id, size: 44)
        }
    }

    private struct PhotoActionsKey: Equatable {
        let id: CullContentID
        let canEdit: Bool
        let nearby: String?
    }

    /// Nearby, Crop and Edit in one menu.
    @ViewBuilder
    private func photoActionsMenu(id: CullContentID) -> some View {
        let source = session.editSource(for: id)
        let asset = session.item(id)?.assetIdentifier
        if source != nil || asset != nil {
            StableMenu(key: PhotoActionsKey(id: id, canEdit: source != nil, nearby: asset)) {
                if let asset {
                    Button {
                        presentAfterMenu { nearby = NearbyPhotosTarget(assetIdentifier: asset) }
                    } label: {
                        Label("Photos Near This One", systemImage: "photo.on.rectangle.angled")
                    }
                }
                if let source {
                    Button {
                        presentAfterMenu { editing = CullEditRequest(source: source, section: .geometry) }
                    } label: {
                        Label("Crop", systemImage: "crop")
                    }
                    Button {
                        presentAfterMenu { editing = CullEditRequest(source: source) }
                    } label: {
                        Label("Edit", systemImage: "slider.horizontal.3")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .overPhotoBackground(Circle())
                    .foregroundStyle(.white)
            }
            .equatable()
            .accessibilityLabel("More actions for this photo")
        }
    }
    private var session: CullSessionModel { model.session }

    /// The photo on screen: the one chosen, or (when it left the list) the one that took its place.
    private var shownID: CullContentID {
        let chosen = current ?? start
        let entries = list.map { BestViewerPaging.Entry(id: $0.id, position: $0.position) }
        return BestViewerPaging.resolve(chosen, in: entries, lastPosition: lastPosition) ?? chosen
    }

    var body: some View {
        let id = shownID
        let suggestion = list.first { $0.id == id }
        // The photos before and after this one, so a swipe slides the next photo in under the finger.
        let index = list.firstIndex { $0.id == id }
        let previousID = index.flatMap { $0 > 0 ? list[$0 - 1].id : nil }
        let nextID = index.flatMap { $0 + 1 < list.count ? list[$0 + 1].id : nil }
        // While the strip scrubs past photos whose list copy is not decoded, their thumbnail stands in.
        let preview = model.cachedImage(id) ?? session.images.cachedThumbnail(id)
        GeometryReader { outer in
        let sideRail = CompactHeightLayout.usesSideRail(compactHeight: compactHeight, width: outer.size.width,
                                                        height: outer.size.height)
        // Phone landscape: the reason, the strip and Previous / Not This One / Next in a rail beside the photo
        // instead of over its bottom half.
        HStack(spacing: 0) {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            // The 1000 px list copy is only a stand-in (shown at Fit): the shared zoom is applied to, and
            // read from, the full-size photo only.
            ZoomableImageView(image: image?.image,
                              scale: session.zoom.scale,
                              centre: session.zoom.centre,
                              revision: session.zoom.revision,
                              anchor: session.anchor(for: id),
                              onSwipe: { swipe in
                                  switch swipe {
                                  case .left: step(1, from: id)
                                  case .right: step(-1, from: id)
                                  case .down: onClose()
                                  case .up: break
                                  }
                              },
                              onDoubleTap: { point in
                                  guard image != nil else { return }
                                  var zoom = session.zoom
                                  zoom.revision += 1
                                  if zoom.isZoomed { zoom.scale = nil } else { zoom.scale = 1; zoom.centre = point }
                                  session.zoom = zoom
                              },
                              onUserZoom: { scale, centre in
                                  session.zoom.scale = scale
                                  session.zoom.centre = centre
                              },
                              previousImage: previousID.flatMap { model.cachedImage($0) },
                              nextImage: nextID.flatMap { model.cachedImage($0) },
                              neighboursAreReduced: true,
                              placeholder: image == nil ? preview : nil,
                              canGoPrevious: previousID != nil,
                              canGoNext: nextID != nil,
                              allowsDecisionSwipes: false,
                              frameKey: id.rawValue)
                .ignoresSafeArea()
            if image == nil {
                if let failure {
                    CullImageUnavailable(reason: failure)
                } else if preview == nil {
                    ProgressView().tint(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            // Close at the top right, as in Full Screen. Close stays outside the rows that fold, so it is
            // never pushed off a narrow phone at large text sizes.
            HStack(spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    topBarRow(id: id, index: index, compact: false)
                    topBarRow(id: id, index: index, compact: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .overPhotoBackground(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close")
                .layoutPriority(1)
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            if !sideRail {
                VStack {
                    Spacer()
                    bottomControls(id: id, suggestion: suggestion)
                        .padding()
                        .background(.black.opacity(0.5))
                }
            }
        }
        if sideRail {
            CullWorkspace.hairline.frame(width: 0.5).ignoresSafeArea(edges: .vertical)
            ScrollView(.vertical) {
                bottomControls(id: id, suggestion: suggestion)
                    .padding()
            }
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(.bottom)
            .frame(width: CGFloat(CompactHeightLayout.railWidth(containerWidth: Double(outer.size.width),
                                                                sizeIndex: typeSize.layoutIndex)))
            .background(CullWorkspace.panel.ignoresSafeArea(edges: [.vertical, .trailing]))
        }
        }
        }
        .background {
            ShortcutKeyButtons(KeyShortcuts.entries(in: .bestViewer), isEnabled: { entry in
                // Off under the photo editor and Photos Near This One opened from here.
                ShortcutCover.presenterKeysOn(covers: [editing != nil, nearby != nil]) && canPerform(entry.action, id: id)
            }, perform: { entry in
                perform(entry.action, id: id)
            })
        }
        .shortcutScreen([.bestViewer])
        .cullPhotoEditor($editing)
        .cullNearbyPhotos($nearby)
        .task(id: id) {
            image = nil
            failure = nil
            if let position = list.first(where: { $0.id == id })?.position { lastPosition = position }
            guard let item = session.item(id), let source = session.source else { return }
            // Scrubbing the strip: the list copy shows at once; the full photo only once the strip rests.
            if let delay = scrubber.fullImageDelay(playing: false), delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                if Task.isCancelled { return }
            }
            let loaded = await session.images.display(for: item, source: source)
            // Cancelled (the photo changed, the viewer closed): the next photo's task owns the screen, so this
            // photo's image is never shown under another photo's heart, Not This One or Edit.
            guard !Task.isCancelled else { return }
            image = loaded
            if loaded == nil { failure = session.images.failure(id) ?? "\(item.name) could not be loaded." }
        }
    }

    /// The reason, Photo Coach, the strip, and Previous / Not This One / Next: over the bottom of the photo, or in the
    /// rail beside it in phone landscape.
    private func bottomControls(id: CullContentID, suggestion: BestSuggestion?) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if let suggestion {
                Text(suggestion.reason).font(.footnote).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            PhotoCoachCullButton(session: session, id: id)   // Learn: Photo Coach
            if list.count > 1 {
                strip(shown: id)
            }
            HStack {
                Button { step(-1, from: id) } label: { Label("Previous Photo", systemImage: "chevron.left") }
                    .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
                Spacer()
                // Stars, as in Cull (keys 1 to 5, 0 clears; Undo in the list's toolbar).
                if session.item(id) != nil {
                    CullStarRatingView(stars: session.rating(id), onPhoto: true) { stars in rate(stars, id: id) }
                    Spacer()
                }
                Button {
                    notThisOne(id)
                } label: { Label("Not This One", systemImage: "hand.thumbsdown") }
                    .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
                Spacer()
                Button { step(1, from: id) } label: { Label("Next Photo", systemImage: "chevron.right") }
                    .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
            }
            .labelStyle(.iconOnly)
            .font(.title3)
            .foregroundStyle(.white)
        }
    }

    /// The list's photos in a strip that works like the scrubber in Photos (`PhotoStrip`).
    private func strip(shown: CullContentID) -> some View {
        let ids = list.map(\.id)
        return PhotoStrip(ids: ids, current: shown, metrics: PhotoStripMetrics(height: 44), animated: !reduceMotion,
                          onScrollSelect: { id in
                              guard id != shownID else { return }
                              current = id
                              scrubber.ticked()
                          },
                          onScrollingChanged: { scrubber.stripScrolling($0) },
                          accessibilityLabel: "Best photos",
                          accessibilityValue: { id in
                              let name = session.item(id)?.name ?? "Photo"
                              guard let index = ids.firstIndex(of: id) else { return name }
                              return "\(index + 1) of \(ids.count), \(name)"
                          },
                          onSelect: { id in current = id }) { id, cell in
            Button {
                current = id
            } label: {
                CullThumbnail(model: session, id: id, size: 44, showsFormat: false, width: cell.width)
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func notThisOne(_ id: CullContentID) {
        let index = list.firstIndex { $0.id == id }
        model.dismiss(id)
        let rest = list
        if rest.isEmpty { onClose(); return }
        current = rest[min(index ?? 0, rest.count - 1)].id
    }

    // MARK: Keyboard (`KeyShortcuts.bestPhotos`): the same code as the buttons on screen.

    private func canPerform(_ action: String, id: CullContentID) -> Bool {
        switch action {
        case "favorite": return model.canFavorite(id)
        case "toggleZoom": return image != nil
        case "edit", "crop": return session.editSource(for: id) != nil
        case "nearby": return session.item(id)?.assetIdentifier != nil
        case "rate0", "rate1", "rate2", "rate3", "rate4", "rate5": return session.item(id) != nil
        default: return true
        }
    }

    private func rate(_ stars: Int, id: CullContentID) {
        guard session.setRating(stars, for: id) != nil else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func perform(_ action: String, id: CullContentID) {
        switch action {
        case "close": onClose()
        case "previous": step(-1, from: id)
        case "next": step(1, from: id)
        case "favorite":
            guard model.canFavorite(id) else { return }
            let on = model.isFavorite(id)
            model.toggleFavorite(id)
            CullHeartFeedback.tapped(on: !on)
        case "toggleZoom":
            guard image != nil else { return }
            var zoom = session.zoom
            zoom.revision += 1
            if zoom.isZoomed { zoom.scale = nil } else { zoom.scale = 1; zoom.centre = CGPoint(x: 0.5, y: 0.5) }
            session.zoom = zoom
        case "notThisOne": notThisOne(id)
        case "edit":
            if let source = session.editSource(for: id) { editing = CullEditRequest(source: source) }
        case "crop":
            if let source = session.editSource(for: id) { editing = CullEditRequest(source: source, section: .geometry) }
        case "nearby":
            if let asset = session.item(id)?.assetIdentifier { nearby = NearbyPhotosTarget(assetIdentifier: asset) }
        case "rate0", "rate1", "rate2", "rate3", "rate4", "rate5":
            if let stars = CullKeyAction(rawValue: action).flatMap(CullStarRating.stars(for:)) { rate(stars, id: id) }
        default: break
        }
    }

    private func step(_ offset: Int, from id: CullContentID) {
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        if list.indices.contains(target) {
            current = list[target].id
        } else {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }
    }
}

// MARK: - Options

/// List options and the few named weights of "Best of the day" (also reachable from Tuning).
struct BestOfDaySettingsForm: View {
    @State var settings: BestOfDaySettings
    var onChange: (BestOfDaySettings) -> Void

    var body: some View {
        Form {
            Section {
                Picker("Length", selection: $settings.listLength) {
                    ForEach(BestOfDaySettings.listLengthChoices, id: \.self) { Text("\($0)").tag($0) }
                }
                Picker("People in the List", selection: $settings.peopleBalance) {
                    ForEach(BestPeopleBalance.allCases) { Text($0.title).tag($0) }
                }
                Picker("Variety", selection: Binding(get: { settings.variety }, set: { settings.apply($0) })) {
                    ForEach(BestVariety.allCases) { Text($0.title).tag($0) }
                }
                Picker("Videos", selection: $settings.videoShare) {
                    ForEach(BestVideoShare.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                Text("List").sectionLabel()
            } footer: {
                Text("People in the list: Balanced aims for half people photos, Fewer for about a third, More for about two thirds. If one side runs short, its places go to the other and the list says so. Variety: More holds back look-alikes harder (one per scene), Less allows up to three. Videos compete for places up to the share chosen.")
            }
            Section {
                weight("Aesthetics (Vision, iOS 18+)", \.aestheticsWeight)
                weight("Sharpness (eye or head for people and animals, else the subject or the whole frame)", \.sharpnessWeight)
                weight("Eyes open", \.eyesWeight)
                weight("People: smiles and face quality", \.peopleWeight)
                weight("People: everyone whole in the frame", \.framingWeight)
                weight("People: faces toward the camera", \.facingWeight)
                weight("Groups: everyone smiling, eyes open, looking", \.groupWeight)
                weight("Subject whole in the frame", \.subjectWeight)
                weight("Exposure (little clipping)", \.exposureWeight)
                weight("Videos: steadiness", \.steadinessWeight)
                weight("Videos: lively sound", \.livelinessWeight)
            } header: {
                Text("Weights").sectionLabel()
            } footer: {
                Text("Each signal is ranked across the day first (best = 1, worst = 0; photos and videos separately, and photos of people among photos of people when there are at least 4 of each), then these weights mix them. For photos of people the aesthetics score counts a quarter, and one person with closed eyes counts against the whole photo. Favorites and photos rated 5 stars always come first; photos you edited get a small boost. These are first guesses, not learned values.")
            }
            AssessmentModelsSection(settings: $settings)
            Section {
                Stepper("At most \(settings.perSceneCap) per scene", value: $settings.perSceneCap, in: 1...5)
                VStack(alignment: .leading) {
                    Text(String(format: "Same scene below distance %.2f", settings.sceneDistance))
                    Slider(value: $settings.sceneDistance, in: 0.15...0.6)
                }
                VStack(alignment: .leading) {
                    Text(String(format: "Look-alike penalty: %.2f", settings.redundancyWeight))
                    Slider(value: $settings.redundancyWeight, in: 0...0.6)
                }
                VStack(alignment: .leading) {
                    Text(String(format: "Spread over the day: %.2f", settings.spreadPenalty))
                    Slider(value: $settings.spreadPenalty, in: 0...0.3)
                }
            } header: {
                Text("Look-alikes in Detail").sectionLabel()
            } footer: {
                Text("Within a burst or a group of similar shots only the best frame is ever listed. These settings apply across groups; Variety sets them all at once.")
            }
            Section {
                Button("Restore Defaults") {
                    let grid = settings.gridLayout
                    settings = BestOfDaySettings()
                    settings.gridLayout = grid
                }
            }
        }
        .navigationTitle("List Options")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: settings) { _, value in onChange(value) }
    }

    private func weight(_ title: String, _ path: WritableKeyPath<BestOfDaySettings, Double>) -> some View {
        VStack(alignment: .leading) {
            Text(String(format: "%@: %.1f", title, settings[keyPath: path]))
                .fixedSize(horizontal: false, vertical: true)
            Slider(value: Binding(get: { settings[keyPath: path] }, set: { settings[keyPath: path] = $0 }), in: 0...2, step: 0.1)
        }
    }
}
