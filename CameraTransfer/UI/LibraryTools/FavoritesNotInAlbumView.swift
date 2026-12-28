import SwiftUI
import UIKit

/// Favorites Not in an Album: pick an album (Shared Albums first), see the favorites that are not in it
/// yet, newest first by month, and send them on: the share sheet (where "Add to Shared Album" is Apple's
/// own step), or a plain album "To Add to …" with exactly those, to add from in Photos. Favorites that
/// may already be there are listed apart and never selected by default, so nothing is added twice.
struct FavoritesNotInAlbumView: View {
    @State private var model: FavAlbumModel
    /// False only in sample mode (synthetic data, no Photos access needed).
    private let checksAccess: Bool

    @AppStorage(SettingsKey.photoAccessMode) private var photoMode = PhotoAccessMode.addOnly.rawValue
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var accessCheck = 0
    @State private var showPicker = false
    @State private var showProbably = false
    @State private var shareBatch: ShareBatch?
    @State private var helperPlan: FavAlbumModel.HelperPlan?
    @State private var wentToBackground = false

    struct ShareBatch: Identifiable {
        let id = UUID()
        var items: [FavAlbumItem]
        var album: FavAlbumAlbum
    }

    init(library: FavAlbumLibrary = FavAlbumPhotoLibrary(), checksAccess: Bool = true) {
        _model = State(initialValue: FavAlbumModel(library: library))
        self.checksAccess = checksAccess
    }

    private var hasAccess: Bool { !checksAccess || PhotoAccess.hasFullLibrary() }

    /// Whether the bottom slot has something to show (the Undo message or the actions).
    private var hasActions: Bool {
        if model.undo != nil && model.working == nil { return true }
        return model.album != nil && model.phase == .ready && !(model.notIn.isEmpty && model.probably.isEmpty)
    }

    var body: some View {
        let _ = (photoMode, accessCheck)
        let full = hasAccess
        GeometryReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Spacing.l) {
                    if !full {
                        LTAccessCard(onChange: { accessCheck += 1 })
                    }
                    albumCard
                        .disabled(!full)
                    statusArea
                    if full, model.album != nil, model.phase == .ready {
                        results(width: proxy.size.width)
                    } else if full, model.albumsLoaded, model.albums.isEmpty {
                        EmptyStateView(symbol: "rectangle.stack", title: FavAlbumWording.noAlbumsTitle,
                                       message: FavAlbumWording.noAlbumsMessage)
                    }
                    BottomActionInline { actions }
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.vertical, Spacing.m)
                .frame(maxWidth: Spacing.readableWidth * 1.4)
                .frame(maxWidth: .infinity)
            }
            .refreshable {
                guard full, model.album != nil else { return }
                await model.refresh()
            }
        }
        .background(Color.dsBackground)
        .navigationTitle(FavAlbumWording.toolTitle)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if hasActions && BottomActionLayout.pins(typeSize) {
                BottomActionBar { actions }
            }
        }
        .task(id: full) {
            guard full, !model.albumsLoaded else { return }
            await model.loadAlbums()
            if model.album == nil, !model.albums.isEmpty { showPicker = true }
        }
        .onDisappear { model.cancel() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                wentToBackground = true
            case .active:
                accessCheck += 1
                // Back from Photos: the album or the favorites may have changed.
                if wentToBackground, hasAccess, model.album != nil, !model.isBusy {
                    Task { await model.loadAlbums() }
                    model.check()
                }
                wentToBackground = false
            default:
                break
            }
        }
        // Presentations hang on the screen root, never on a row.
        .sheet(isPresented: $showPicker) {
            FavAlbumPicker(albums: model.albums, current: model.album?.id) { album in
                showPicker = false
                model.choose(album)
            }
        }
        .sheet(item: $shareBatch) { batch in
            NavigationStack {
                ReviewBeforeSharingView(items: batch.items.map { ShareItem.asset($0.id, isVideo: $0.kind == .video) },
                                        destination: .sharedAlbum(id: batch.album.id, title: batch.album.title)) { message in
                    model.markSent(batch.items.map(\.id), message: message.map { $0 + ". It can take a while to appear in the album." })
                    shareBatch = nil
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { shareBatch = nil } }
                }
            }
        }
        .confirmationDialog(helperPlan.map { "Update \u{201C}\($0.title)\u{201D}?" } ?? "",
                            isPresented: Binding(get: { helperPlan != nil }, set: { if !$0 { helperPlan = nil } }),
                            titleVisibility: .visible, presenting: helperPlan) { plan in
            Button("Update Album") { Task { await model.applyHelper(plan) } }
            Button("Cancel", role: .cancel) {}
        } message: { plan in
            Text(FavAlbumWording.updateHelperMessage(adding: plan.adding.count, removingInAlbum: plan.removingInAlbum,
                                                     removingOther: plan.removing.count - plan.removingInAlbum,
                                                     album: model.album?.title ?? ""))
        }
    }

    // MARK: Album and filter

    private var albumCard: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Button { showPicker = true } label: {
                HStack(spacing: Spacing.m) {
                    Image(systemName: model.album?.shared == false ? "rectangle.stack" : "rectangle.stack.badge.person.crop")
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Album").font(.footnote).foregroundStyle(.secondary)
                        Text(model.album?.title ?? FavAlbumWording.chooseAlbumTitle)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: Spacing.s)
                    Text(model.album == nil ? "Choose" : "Change")
                        .foregroundStyle(Color.accentColor)
                }
                .frame(minHeight: HitTarget.minimum)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!model.albumsLoaded || model.albums.isEmpty)
            .accessibilityLabel(model.album.map { "Album, \($0.title)" } ?? FavAlbumWording.chooseAlbumTitle)
            .accessibilityHint("Chooses the album to compare your favorites with")

            if model.album != nil {
                Divider()
                Picker("Favorites Taken", selection: $model.since) {
                    ForEach(FavAlbumSince.allCases) { Text($0.title).tag($0) }
                }
                .frame(minHeight: HitTarget.minimum)
                .disabled(model.isChecking)
            }
        }
        .padding(Spacing.l)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    @ViewBuilder
    private var statusArea: some View {
        if model.isChecking {
            let progress = model.progress ?? LTProgress(title: "Reading")
            ProgressRow(title: progress.line, detail: progress.subline, value: progress.fraction,
                        cancelTitle: "Stop", onCancel: { model.cancel() })
                .padding(Spacing.l)
                .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityAction(named: "Stop") { model.cancel() }
        }
        if case .failed(let text) = model.phase {
            Banner(kind: .error, message: text, actionTitle: "Try Again", action: { model.check() })
        }
        if let message = model.message {
            Banner(kind: .info, message: message, onDismiss: { model.message = nil })
        }
        if let working = model.working {
            HStack(spacing: Spacing.s) {
                ProgressView()
                Text(working).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Results

    @ViewBuilder
    private func results(width: CGFloat) -> some View {
        if model.favorites.isEmpty {
            EmptyStateView(symbol: "heart", title: FavAlbumWording.noFavoritesTitle, message: FavAlbumWording.noFavoritesMessage)
        } else {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(headline: model.headline)
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if model.alreadyIn > 0 {
                    Text(FavAlbumWording.alreadyThere(model.alreadyIn))
                        .foregroundStyle(.secondary)
                }
                if !model.notIn.isEmpty || !model.selection.isEmpty {
                    Text(FavAlbumWording.selected(model.selection.count, of: model.notIn.count + model.probably.count))
                        .font(.footnote.weight(.semibold))
                        .padding(.top, Spacing.xs)
                }
            }
            .accessibilityElement(children: .combine)

            if !model.notIn.isEmpty {
                HStack(spacing: Spacing.l) {
                    Button("Select All") { model.selectAllMissing() }
                        .disabled(model.notIn.allSatisfy { model.isSelected($0.id) })
                    Button("Deselect All") { model.deselectAll() }
                        .disabled(model.selection.isEmpty)
                }
                .frame(minHeight: HitTarget.minimum)
            }

            ForEach(model.notInMonths) { month in
                monthGrid(month, width: width)
            }

            if !model.probably.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Button {
                        withAnimation { showProbably.toggle() }
                    } label: {
                        HStack {
                            Text(FavAlbumWording.probablyHeader(model.probably.count))
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .rotationEffect(.degrees(showProbably ? 90 : 0))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: HitTarget.minimum)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(showProbably ? "Expanded" : "Collapsed")
                    .accessibilityHint("Shows favorites that may already be in the album")
                    Text(FavAlbumWording.probablyFooter)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, Spacing.m)
                if showProbably {
                    ForEach(model.probablyMonths) { month in
                        monthGrid(month, width: width)
                    }
                }
            }
        }
    }

    private func columns(width: CGFloat) -> (count: Int, side: CGFloat) {
        let usable = min(width, Spacing.readableWidth * 1.4) - Spacing.screen * 2
        let count = typeSize.isAccessibilitySize ? 2 : max(3, Int(usable / 104))
        let side = max(HitTarget.minimum, ((usable - CGFloat(count - 1) * Spacing.xs) / CGFloat(count)).rounded(.down))
        return (count, side)
    }

    private func monthGrid(_ month: FavAlbumMonth, width: CGFloat) -> some View {
        let layout = columns(width: width)
        return VStack(alignment: .leading, spacing: Spacing.s) {
            Text(month.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(layout.side), spacing: Spacing.xs), count: layout.count),
                      alignment: .leading, spacing: Spacing.xs) {
                ForEach(month.ids, id: \.self) { id in
                    if let item = model.item(id) {
                        FavAlbumTile(item: item, side: layout.side, selected: model.isSelected(id),
                                     sent: model.sent.contains(id), outcome: model.outcome(id)) {
                            model.toggle(id)
                        }
                    }
                }
            }
        }
    }

    // MARK: Actions

    @ViewBuilder
    private var actions: some View {
        if let undo = model.undo, model.working == nil {
            let undoAction: (() -> Void)? = undo.canUndo ? { Task { await model.performUndo() } } : nil
            LTUndoBanner(text: undo.message, undo: undoAction)
                .task(id: undo.id) {
                    let seconds: UInt64 = UIAccessibility.isVoiceOverRunning ? 30 : 8
                    try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                    model.dismissUndo(undo.id)
                }
                .onAppear {
                    UIAccessibility.post(notification: .announcement, argument: undo.message + (undo.canUndo ? " Undo available." : ""))
                }
        } else if let album = model.album, model.phase == .ready, !(model.notIn.isEmpty && model.probably.isEmpty) {
            let count = model.selection.count
            let enabled = count > 0 && !model.isBusy
            if model.canAddDirectly {
                Button(FavAlbumWording.addDirectly(selected: count, album: album.title)) {
                    Task { await model.addDirectly() }
                }
                .buttonStyle(.dsPrimary)
                .disabled(!enabled)
            }
            if album.shared {
                Button(FavAlbumWording.shareButton(selected: count, batch: FavAlbumModel.shareBatch)) {
                    shareBatch = ShareBatch(items: model.shareBatchItems, album: album)
                }
                .buttonStyle(DSButtonStyle(kind: model.canAddDirectly ? .secondary : .primary))
                .disabled(!enabled)
                if count > FavAlbumModel.shareBatch {
                    Text(FavAlbumWording.shareFooter(album: album.title, selected: count, batch: FavAlbumModel.shareBatch))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !model.canAddDirectly {
                    Button(FavAlbumWording.putInAlbumButton) {
                        Task { await putInAlbum() }
                    }
                    .buttonStyle(.dsSecondary)
                    .disabled(!enabled)
                    Text(FavAlbumWording.putInAlbumFooter(album: album.title, selected: count))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func putInAlbum() async {
        guard let plan = await model.helperPlan() else { return }
        if plan.removing.isEmpty {
            await model.applyHelper(plan)
        } else {
            helperPlan = plan
        }
    }
}

// MARK: - Tile

/// One favorite in the grid: tap to select or leave out. Selected items carry a check mark; items left
/// out are dimmed.
struct FavAlbumTile: View {
    let item: FavAlbumItem
    let side: CGFloat
    let selected: Bool
    let sent: Bool
    let outcome: FavAlbumOutcome?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                LTThumbnail(id: item.id, side: side)
                    .opacity(selected ? 1 : 0.55)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, selected ? Color.accentColor : Color.black.opacity(0.25))
                    .padding(Spacing.xs)
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: Spacing.xs) {
                    if item.kind == .video {
                        Label(item.duration > 0 ? FavAlbumWording.duration(item.duration) : "Video", systemImage: "video.fill")
                    }
                    if sent {
                        Label("Sent", systemImage: "paperplane.fill")
                    }
                }
                .labelStyle(.titleAndIcon)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, Spacing.xs)
                .padding(.vertical, Spacing.xxs)
                .background(.black.opacity(item.kind == .video || sent ? 0.45 : 0), in: Capsule())
                .padding(Spacing.xs)
                .accessibilityHidden(true)
            }
            .frame(width: side, height: side)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FavAlbumWording.itemLabel(item, status: outcome?.status ?? .notInAlbum, selected: selected,
                                                      sent: sent, doubt: outcome?.doubt))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : [.isButton])
        .accessibilityHint(selected ? "Leaves it out" : "Includes it")
    }
}

// MARK: - Album picker

/// Shared Albums first, then your own albums. The last choice is remembered.
struct FavAlbumPicker: View {
    let albums: [FavAlbumAlbum]
    let current: String?
    let choose: (FavAlbumAlbum) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                let shared = albums.filter(\.shared)
                let own = albums.filter { !$0.shared }
                if albums.isEmpty {
                    EmptyStateView(symbol: "rectangle.stack", title: FavAlbumWording.noAlbumsTitle, message: FavAlbumWording.noAlbumsMessage)
                        .listRowBackground(Color.clear)
                }
                if !shared.isEmpty {
                    Section {
                        ForEach(shared) { row($0) }
                    } header: {
                        Text("Shared Albums").sectionLabel()
                    }
                }
                if !own.isEmpty {
                    Section {
                        ForEach(own) { row($0) }
                    } header: {
                        Text("Your Albums").sectionLabel()
                    }
                }
            }
            .navigationTitle(FavAlbumWording.chooseAlbumTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private func row(_ album: FavAlbumAlbum) -> some View {
        Button { choose(album) } label: {
            HStack {
                Label(album.title, systemImage: album.shared ? "rectangle.stack.badge.person.crop" : "rectangle.stack")
                    .foregroundStyle(.primary)
                Spacer()
                if let count = album.count {
                    Text(LTFormat.count(count)).foregroundStyle(.secondary)
                }
                if album.id == current {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                }
            }
            .frame(minHeight: HitTarget.minimum)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(album.count.map { "\(album.title), \(LTFormat.items($0))" } ?? album.title)
        .accessibilityAddTraits(album.id == current ? [.isSelected] : [])
    }
}
