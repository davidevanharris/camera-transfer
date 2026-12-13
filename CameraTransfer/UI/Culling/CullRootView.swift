import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The Cull tab: choose a source, watch analysis progress, review bursts as soon as they are analysed.
/// Split view: burst list beside the review on iPad; a push on iPhone.
struct CullRootView: View {
    @State private var model = CullSessionModel()
    @State private var columns: NavigationSplitViewVisibility = .all
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Group {
                if model.hasSession {
                    CullBurstListView(model: model)
                } else {
                    CullSourceChooserView(model: model)
                }
            }
            .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 440)
        } detail: {
            if model.hasSession, let id = model.selectedBurstID {
                BurstReviewView(model: model, burstID: id)
            } else if model.hasSession {
                ContentUnavailableView("Pick a burst", systemImage: "photo.stack",
                                       description: Text("Bursts appear in the list as soon as they are analysed."))
            } else {
                ContentUnavailableView("Cull bursts", systemImage: "camera.aperture",
                                       description: Text("Choose a card, folder, the app's Library or Apple Photos."))
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                model.decisionStore.flush()
                CullAnalysisCache.shared.flush()
            } else if phase == .active {
                model.resumeIfPaused()
            }
        }
    }
}

// MARK: - Source chooser

struct CullSourceChooserView: View {
    let model: CullSessionModel

    @State private var showFolderPicker = false
    @State private var rememberedFolder: URL?
    @State private var showTuning = false
    @State private var photosLevel = CullPhotosAccess.level
    @State private var limitedPicked: [String] = []
    @State private var photosMessage: String?
    @State private var showCullImport = false
    @State private var showBestOfDay = false
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            Section {
                Text("Finds the sharpest frames of each burst on this device, with Apple's frameworks only. Nothing is uploaded, and nothing is rejected or deleted unless you decide so.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section {
                Button {
                    showBestOfDay = true
                } label: {
                    Label("Best of the day", systemImage: "sparkles")
                }
            } footer: {
                Text("Not culling: the day's best photos in ranked order, to favourite them with one tap.")
            }
            Section {
                Button {
                    showFolderPicker = true
                } label: {
                    Label("Choose card or folder...", systemImage: "sdcard")
                }
                if let rememberedFolder {
                    Button {
                        model.start(FileCullSource(folder: rememberedFolder))
                    } label: {
                        Label("Open again: \(rememberedFolder.lastPathComponent)", systemImage: "arrow.clockwise")
                    }
                }
            } header: {
                Text("Card, USB drive or folder")
            } footer: {
                Text("Subfolders are searched. A RAW and a JPEG with the same name are one shot, judged by the JPEG (or the RAW's embedded preview).")
            }
            Section {
                Button {
                    showCullImport = true
                } label: {
                    Label("Cull and import from a card...", systemImage: "sdcard.fill")
                }
            } header: {
                Text("Import only the keepers")
            } footer: {
                Text("Review a card's bursts before importing and import only the keepers, or start the import and cull while it runs.")
            }
            Section {
                Button {
                    model.start(FileCullSource())
                } label: {
                    Label("Cull the app's Library", systemImage: "folder")
                }
            } header: {
                Text("This app's Library")
            }
            photosSection
            Section {
                Button {
                    showTuning = true
                } label: {
                    Label("Tuning...", systemImage: "slider.horizontal.3")
                }
            }
            if let message = model.message {
                Section {
                    Text(message).font(.footnote)
                }
            }
            Section {
                DebugLogView(lines: model.log, title: "Culling log", onClear: { model.clearLog() })
            }
        }
        .navigationTitle("Cull")
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                CullFolderBookmark.remember(url)
                rememberedFolder = url
                model.start(FileCullSource(folder: url))
            case .failure(let error):
                model.message = error.localizedDescription
            }
        }
        .sheet(isPresented: $showTuning) {
            CullTuningView(model: model)
        }
        .fullScreenCover(isPresented: $showCullImport) {
            CullImportEntryView(onClose: { showCullImport = false })
        }
        .fullScreenCover(isPresented: $showBestOfDay) {
            BestOfDayView(onClose: { showBestOfDay = false })
        }
        .onAppear {
            rememberedFolder = CullFolderBookmark.resolve()
            photosLevel = CullPhotosAccess.level
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { photosLevel = CullPhotosAccess.level }
        }
    }

    @ViewBuilder
    private var photosSection: some View {
        Section {
            switch photosLevel {
            case .full:
                NavigationLink {
                    CullPhotosBrowserView(model: model)
                } label: {
                    Label("Choose photos to cull...", systemImage: "photo.on.rectangle.angled")
                }
            case .limited:
                Button {
                    Task {
                        let picked = await CullPhotosAccess.presentLimitedPicker()
                        if !picked.isEmpty { limitedPicked = picked }
                        photosMessage = picked.isEmpty ? "No new photos were picked." : "\(picked.count) photos picked."
                    }
                } label: {
                    Label("Pick photos to cull...", systemImage: "photo.badge.plus")
                }
                if !limitedPicked.isEmpty {
                    Button {
                        model.start(PhotosCullSource(scope: .assets(limitedPicked, title: "Picked photos"), excludeFavorites: false))
                    } label: {
                        Label("Cull the \(limitedPicked.count) photos just picked", systemImage: "play")
                    }
                }
                Button {
                    model.start(PhotosCullSource(scope: .allVisible, excludeFavorites: false))
                } label: {
                    Label("Cull all photos the app can see", systemImage: "photo.stack")
                }
            case .notDetermined, .denied:
                Text("The app now has add-only access: it can add photos but not see them. To cull photos already in Apple Photos it needs Limited access (only the photos you pick) or Full access. Either way it stays offline: it never uploads or downloads anything itself.")
                    .font(.footnote)
                if photosLevel == .notDetermined {
                    Button {
                        Task { photosLevel = await CullPhotosAccess.request() }
                    } label: {
                        Label("Allow Access to Photos\u{2026}", systemImage: "lock.open")
                    }
                    PhotoSafetyLink()
                } else {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: {
                        Label("Open Settings (Photos access)", systemImage: "gear")
                    }
                }
            case .restricted:
                Text("Photos access is restricted on this device.").font(.footnote)
            }
            if let photosMessage {
                Text(photosMessage).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Apple Photos (\(photosLevel.label))")
        } footer: {
            Text("Photos are read at working size from this device only. Originals stored only in iCloud are skipped or judged from a smaller local copy, unless you allow Photos to download them in Settings.")
        }
    }
}

/// The remembered card/folder (security-scoped bookmark).
enum CullFolderBookmark {
    static func remember(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        if let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: SettingsKey.cullFolderBookmark)
        }
    }

    static func resolve() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: SettingsKey.cullFolderBookmark) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            return nil
        }
        if stale { remember(url) }
        return url
    }
}

// MARK: - Burst list

struct CullBurstListView: View {
    @Bindable var model: CullSessionModel
    @State private var showTuning = false
    @State private var showActions = false
    @State private var confirmClose = false
    @State private var quickReview = false

    var body: some View {
        List(selection: $model.selectedBurstID) {
            if model.phase == .choosingCameras {
                Section {
                    CullCameraChooserCard(model: model)
                }
            }
            Section {
                CullProgressHeader(model: model)
                if model.cameraCounts.count > 1 && model.phase != .choosingCameras {
                    CullCameraChips(model: model)
                }
                Picker("Show", selection: $model.filter) {
                    ForEach(model.availableFilters) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
            }
            Section {
                ForEach(model.filteredBursts) { burst in
                    CullBurstRow(model: model, burst: burst)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if burst.count > 1 && !model.isFullyRejected(burst) {
                                Button {
                                    model.rejectWholeBurst(burst)
                                } label: {
                                    Label("Reject burst", systemImage: "xmark.square")
                                }
                                .tint(.red)
                            }
                        }
                        .contextMenu {
                            if burst.count > 1 {
                                Button(role: .destructive) {
                                    model.rejectWholeBurst(burst)
                                } label: {
                                    Label("Reject whole burst (\(burst.count) frames)", systemImage: "xmark.square")
                                }
                                .disabled(model.isFullyRejected(burst))
                            }
                            Button {
                                model.acceptSuggestions(burst)
                            } label: {
                                Label("Accept suggestions", systemImage: "wand.and.stars")
                            }
                            .disabled(!burst.isReady)
                        }
                }
            } header: {
                Text("\(model.filteredBursts.count) of \(model.visibleBursts.count) bursts" + (model.showSingles ? "" : " (single photos hidden)"))
            }
            Section {
                DebugLogView(lines: model.log, title: "Culling log", onClear: { model.clearLog() })
            }
        }
        .listStyle(.sidebar)
        .navigationTitle(model.sourceTitle)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Close") { confirmClose = true }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    quickReview = true
                } label: {
                    Image(systemName: "hand.draw")
                }
                .accessibilityLabel("Quick review (one-handed)")
                .disabled(model.visibleBursts.isEmpty)
                Button {
                    showTuning = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .accessibilityLabel("Tuning")
                Button {
                    showActions = true
                } label: {
                    Image(systemName: "square.and.arrow.down.on.square")
                }
                .accessibilityLabel("Act on decisions")
            }
        }
        .confirmationDialog("Close \(model.sourceTitle)?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Close") { model.close() }
        } message: {
            Text("Your keep / reject decisions and the analysis stay saved; opening it again continues where you left off.")
        }
        .sheet(isPresented: $showTuning) {
            CullTuningView(model: model)
        }
        .sheet(isPresented: $showActions) {
            CullActionsView(model: model)
        }
        .fullScreenCover(isPresented: $quickReview) {
            NavigationStack {
                CullQuickReviewView(model: model, onClose: { quickReview = false })
            }
        }
    }
}

struct CullProgressHeader: View {
    let model: CullSessionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch model.phase {
            case .loading:
                ProgressView()
                Text("Reading \(model.sourceTitle)... \(model.loadedCount) files").font(.footnote)
            case .choosingCameras:
                Text("\(model.items.count) photos found. Choose the cameras to analyse.").font(.footnote)
            case .analysing:
                ProgressView(value: Double(model.progressDone), total: Double(max(1, model.progressTotal)))
                HStack {
                    Text("Analysed \(model.progressDone) of \(model.progressTotal)" + (model.rate.map { String(format: " (%.1f/s)", $0) } ?? ""))
                    Spacer()
                    Button("Stop") { model.cancelAnalysis() }
                        .buttonStyle(.borderless)
                }
                .font(.footnote)
            case .finished, .idle:
                let totals = model.visibleTotals
                Text("\(totals.frames) photos in \(model.visibleBursts.count) bursts: \(totals.keep) kept, \(totals.reject) rejected, \(totals.undecided) undecided")
                    .font(.footnote)
                if let whole = CullWholeBurst.summary(model.fullyRejectedBurstCount) {
                    Text(whole)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                if !model.failures.isEmpty {
                    Text("\(model.failures.count) could not be analysed (see the log).")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            if let message = model.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct CullBurstRow: View {
    let model: CullSessionModel
    let burst: CullBurstState

    var body: some View {
        let counts = model.counts(burst)
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(Array(thumbIDs.enumerated()), id: \.offset) { _, id in
                    CullThumbnail(model: model, id: id, size: 52)
                        .overlay(CullDecisionBorder(decision: model.decision(id), lineWidth: 2))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(timeText).font(.subheadline.weight(.semibold))
                Text(burst.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let stack = burst.stack {
                    Label(stack.evidence == .heuristic ? "Looks like a focus stack · \(stack.count)" : "Focus stack · \(stack.count)",
                          systemImage: "square.stack.3d.down.right")
                        .font(.caption)
                        .foregroundStyle(.purple)
                }
                statusLine(counts: counts)
                if burst.isReady, let caption = model.caption(for: burst.bestID) {
                    Text(caption)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(.vertical, 2)
        .opacity(burst.count > 1 && model.isFullyRejected(burst) ? 0.6 : 1)
        .accessibilityElement(children: .combine)
    }

    private var thumbIDs: [CullContentID] {
        let picks = burst.picks
        return picks.isEmpty ? [burst.frameIDs[0]] : Array(picks.prefix(3))
    }

    private var timeText: String {
        guard let date = model.item(burst.id)?.captureDate else { return model.item(burst.id)?.name ?? "" }
        return date.formatted(date: .abbreviated, time: .standard)
    }

    @ViewBuilder
    private func statusLine(counts: (kept: Int, rejected: Int)) -> some View {
        if burst.count > 1 && model.isFullyRejected(burst) {
            Label("Whole burst rejected", systemImage: "xmark.square.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.red)
        } else if !burst.isReady {
            Label("Analysing", systemImage: "hourglass").font(.caption).foregroundStyle(.secondary)
        } else if model.needsReview(burst) {
            Label("Needs review" + (counts.kept + counts.rejected > 0 ? " \u{00B7} \(counts.kept) kept \u{00B7} \(counts.rejected) rejected" : ""),
                  systemImage: "circle.dashed")
                .font(.caption)
                .foregroundStyle(.orange)
        } else {
            Label("Reviewed \u{00B7} \(counts.kept) kept \u{00B7} \(counts.rejected) rejected", systemImage: "checkmark.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
