import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Wrapper so a set of ids can drive `.sheet(item:)`.
struct CullShareTarget: Identifiable {
    let id = UUID()
    let ids: [CullContentID]
}

// MARK: - Entry

/// "Best of the day": pick a day (or a range, or one of the app's imports) in Apple Photos, or a card,
/// then favourite the day's best photos from a ranked list. Separate from culling: nothing is rejected.
struct BestOfDayView: View {
    var onClose: () -> Void
    /// Starts right away on this card or folder (screenshot mode).
    var startFolder: URL? = nil

    @State private var model = BestOfDayModel()
    @State private var started = false

    var body: some View {
        NavigationStack {
            Group {
                if started {
                    BestOfDayResultsView(model: model)
                } else {
                    BestOfDaySetupView(model: model) { started = true }
                }
            }
            .onAppear {
                if let startFolder, !started {
                    model.start(folder: startFolder, day: nil)
                    started = true
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(started ? "Close" : "Cancel") {
                        model.close()
                        onClose()
                    }
                }
                if started {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            model.close()
                            started = false
                        } label: {
                            Label("Another day", systemImage: "calendar")
                        }
                    }
                }
            }
        }
    }
}

struct BestOfDaySetupView: View {
    let model: BestOfDayModel
    var onStart: () -> Void

    enum SourceChoice: String, CaseIterable, Identifiable {
        case photos = "Apple Photos"
        case card = "Card or folder"
        var id: String { rawValue }
    }

    enum PhotosChoice: String, CaseIterable, Identifiable {
        case day = "One day"
        case range = "Date range"
        case importSession = "An import"
        var id: String { rawValue }
    }

    @State private var source = SourceChoice.photos
    @State private var photosChoice = PhotosChoice.day
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var rangeEnd = Calendar.current.startOfDay(for: Date())
    @State private var cardOneDay = false
    @State private var showFolderPicker = false
    @State private var importIndex = 0
    @State private var sessions: [CullPhotosLibrary.ImportSession] = []
    @State private var level = CullPhotosAccess.level

    var body: some View {
        Form {
            Section {
                Text("The day's best photos in ranked order, a few per scene and spread over the day, so you can mark them as Favorites with one tap. Nothing is rejected or deleted; everything is judged on this device.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Picker("From", selection: $source) {
                    ForEach(SourceChoice.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            switch source {
            case .photos: photosSection
            case .card: cardSection
            }
        }
        .navigationTitle("Best of the day")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                CullFolderBookmark.remember(url)
                model.start(folder: url, day: cardOneDay ? day : nil)
                onStart()
            }
        }
        .onAppear {
            level = CullPhotosAccess.level
            sessions = CullPhotosLibrary.appImportSessions()
        }
    }

    @ViewBuilder
    private var photosSection: some View {
        if level.canRead {
            Section {
                Picker("Photos", selection: $photosChoice) {
                    ForEach(PhotosChoice.allCases) { Text($0.rawValue).tag($0) }
                }
                switch photosChoice {
                case .day:
                    DatePicker("Day", selection: $day, in: ...Date(), displayedComponents: .date)
                case .range:
                    DatePicker("From", selection: $day, in: ...Date(), displayedComponents: .date)
                    DatePicker("To", selection: $rangeEnd, in: day...max(day, Date()), displayedComponents: .date)
                case .importSession:
                    if sessions.isEmpty {
                        Text("This app has not imported photos yet.").foregroundStyle(.secondary)
                    } else {
                        Picker("Import", selection: $importIndex) {
                            ForEach(Array(sessions.enumerated()), id: \.offset) { index, session in
                                Text("\(session.day.formatted(date: .abbreviated, time: .omitted)) · \(session.identifiers.count) photos").tag(index)
                            }
                        }
                    }
                }
                Button {
                    model.start(photos: scope)
                    onStart()
                } label: {
                    Label("Find the Best Photos", systemImage: "sparkles")
                }
                .disabled(photosChoice == .importSession && sessions.isEmpty)
            } footer: {
                Text(level == .limited ? "With Limited access only the photos you shared with the app are looked at." : "Only photos on this device are judged; iCloud-only originals are skipped unless you allowed downloads in Settings.")
            }
        } else {
            Section {
                Text("To find the best photos already in Apple Photos the app needs to see them (Limited or Full access). It stays offline either way.")
                    .font(.footnote)
                if level == .notDetermined {
                    Button("Allow Access to Photos\u{2026}") {
                        Task { level = await CullPhotosAccess.request() }
                    }
                    .frame(minHeight: 44)
                }
                PhotoSafetyLink()
            }
        }
    }

    private var cardSection: some View {
        Section {
            Toggle("Only one day", isOn: $cardOneDay)
            if cardOneDay {
                DatePicker("Day", selection: $day, in: ...Date(), displayedComponents: .date)
            }
            Button {
                showFolderPicker = true
            } label: {
                Label("Choose a Card or Folder\u{2026}", systemImage: "sdcard")
            }
        } footer: {
            Text("The day is the camera clock's day. Photos you mark as Favorite become Favorites when you import them to Photos, and get 5 stars in XMP sidecars.")
        }
    }

    private var scope: CullPhotosScope {
        let calendar = Calendar.current
        switch photosChoice {
        case .day:
            return .day(calendar.startOfDay(for: day))
        case .range:
            let start = calendar.startOfDay(for: min(day, rangeEnd))
            let last = calendar.startOfDay(for: max(day, rangeEnd))
            let end = calendar.date(byAdding: .day, value: 1, to: last) ?? last.addingTimeInterval(86400)
            return .dateRange(start, end)
        case .importSession:
            let session = sessions[min(importIndex, max(0, sessions.count - 1))]
            return .assets(session.identifiers, title: "Imported \(session.day.formatted(date: .abbreviated, time: .omitted))")
        }
    }
}

// MARK: - Results

struct BestOfDayResultsView: View {
    let model: BestOfDayModel

    @State private var viewerStart: CullContentID?
    @State private var shareTarget: CullShareTarget?
    @State private var showSettings = false
    @State private var confirmTop = false

    private var session: CullSessionModel { model.session }

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 700
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 300 : 280), spacing: 12)], spacing: 16) {
                        ForEach(model.visible) { suggestion in
                            BestOfDayCard(model: model, suggestion: suggestion) {
                                viewerStart = suggestion.id
                            }
                        }
                    }
                    if !model.dismissed.isEmpty {
                        Button("Show the \(model.dismissed.count) dismissed again") { model.restoreDismissed() }
                            .font(.footnote)
                    }
                }
                .padding(12)
            }
        }
        .navigationTitle(session.sourceTitle.isEmpty ? "Best of the day" : session.sourceTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    session.undo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .disabled(!session.canUndo)
                .accessibilityLabel("Undo")
                Menu {
                    Button {
                        confirmTop = true
                    } label: {
                        Label("Favorite the top \(min(5, model.notYetFavorite.count))", systemImage: "heart")
                    }
                    .disabled(model.notYetFavorite.isEmpty)
                    Button {
                        shareTarget = CullShareTarget(ids: model.favoritesInList)
                    } label: {
                        Label("Share Favorites to a Shared Album\u{2026}", systemImage: "rectangle.stack.badge.person.crop")
                    }
                    .disabled(model.favoritesInList.isEmpty)
                    Button {
                        showSettings = true
                    } label: {
                        Label("Ranking Weights\u{2026}", systemImage: "slider.horizontal.3")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More")
            }
        }
        .confirmationDialog("Favorite the top \(min(5, model.notYetFavorite.count))?", isPresented: $confirmTop, titleVisibility: .visible) {
            ForEach([3, 5, 10], id: \.self) { count in
                if model.notYetFavorite.count >= count || count == 3 {
                    Button("Favorite the top \(min(count, model.notYetFavorite.count))") { model.favoriteTop(count) }
                }
            }
        } message: {
            Text(session.sourceKind == .photos ? "They become Favorites in Apple Photos now (undo is in the toolbar)." : "They become Favorites when imported to Photos.")
        }
        .fullScreenCover(item: Binding(get: { viewerStart.map(BestViewerTarget.init) }, set: { viewerStart = $0?.id })) { target in
            BestOfDayViewer(model: model, start: target.id) { viewerStart = nil }
        }
        .sheet(item: $shareTarget) { target in
            CullSharedAlbumSheet(model: session, ids: target.ids)
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                BestOfDaySettingsForm(settings: model.settings) { model.updateSettings($0) }
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } }
                    }
            }
        }
        .task(id: session.phase) {
            if session.phase == .finished { await model.rank() }
        }
    }

    @ViewBuilder
    private var header: some View {
        switch session.phase {
        case .loading:
            HStack { ProgressView(); Text("Reading \(session.sourceTitle)... \(session.loadedCount)") }.font(.footnote)
        case .analysing, .choosingCameras:
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: Double(session.progressDone), total: Double(max(1, session.progressTotal)))
                HStack {
                    Text("Looking at \(session.progressDone) of \(session.progressTotal) photos").font(.footnote)
                    Spacer()
                    Button("Rank what's done") { Task { await model.rank() } }
                        .font(.footnote)
                        .disabled(session.analyses.isEmpty)
                }
            }
        case .finished, .idle:
            VStack(alignment: .leading, spacing: 4) {
                if model.hasResults {
                    Text("\(model.visible.count) picks from \(model.candidateCount) candidates (one per burst or similar-shot group, plus singles).")
                        .font(.footnote)
                    if let excluded = model.excludedSummary {
                        Text(excluded).font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Swipe a photo sideways for \"Not this one\" (it only leaves this list).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if session.items.isEmpty && session.phase == .finished {
                    Text("No photos for this day.").foregroundStyle(.secondary)
                }
            }
        }
        if let message = session.message {
            Text(message).font(.caption).foregroundStyle(.secondary)
        }
        if let notice = session.reviewNotice {
            Text(notice).font(.caption).foregroundStyle(.orange)
        }
        if model.hasResults && model.visible.isEmpty && session.phase == .finished {
            ContentUnavailableView("Nothing to suggest", systemImage: "sparkles",
                                   description: Text("No analysed photo of this selection could be suggested."))
        }
    }
}

private struct BestViewerTarget: Identifiable {
    let id: CullContentID
}

/// One suggestion: large image, position, heart, reason; swipe sideways to dismiss.
struct BestOfDayCard: View {
    let model: BestOfDayModel
    let suggestion: BestSuggestion
    var onOpen: () -> Void

    @State private var image: UIImage?
    @State private var offset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let session = model.session
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.secondary.opacity(0.12))
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Text("\(suggestion.position)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.55), in: Capsule())
                    .padding(8)
                CullHeartButton(model: session, id: suggestion.id, size: 48)
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            .aspectRatio(4.0 / 3.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            Text(suggestion.reason)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            if let item = session.item(suggestion.id), let date = item.captureDate {
                Text("\(item.name) · \(date.formatted(date: .omitted, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .offset(x: offset)
        .opacity(1 - min(0.6, abs(offset) / 300))
        .simultaneousGesture(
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
        )
        .contextMenu {
            CullFavoriteMenuButton(model: session, id: suggestion.id)
            Button {
                model.dismiss(suggestion.id)
            } label: {
                Label("Not this one", systemImage: "hand.thumbsdown")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Not this one") { model.dismiss(suggestion.id) }
        .task(id: suggestion.id) {
            image = model.cachedImage(suggestion.id)
            if image == nil { image = await model.image(suggestion.id) }
        }
    }
}

// MARK: - Full screen

/// Full screen with the persistent zoom of the review: moving to the next suggestion keeps the zoom
/// and the part of the image.
struct BestOfDayViewer: View {
    let model: BestOfDayModel
    let start: CullContentID
    var onClose: () -> Void

    @State private var current: CullContentID?
    @State private var image: CullDisplayImage?

    private var list: [BestSuggestion] { model.visible }
    private var session: CullSessionModel { model.session }

    var body: some View {
        let id = current ?? start
        let suggestion = list.first { $0.id == id }
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            ZoomableImageView(image: image?.image ?? model.cachedImage(id),
                              scale: session.zoom.scale,
                              centre: session.zoom.centre,
                              revision: session.zoom.revision,
                              anchor: session.anchor(for: id),
                              onSwipe: { swipe in
                                  switch swipe {
                                  case .left: step(1)
                                  case .right: step(-1)
                                  case .down: onClose()
                                  case .up: break
                                  }
                              },
                              onDoubleTap: { point in
                                  var zoom = session.zoom
                                  zoom.revision += 1
                                  if zoom.isZoomed { zoom.scale = nil } else { zoom.scale = 1; zoom.centre = point }
                                  session.zoom = zoom
                              },
                              onUserZoom: { scale, centre in
                                  session.zoom.scale = scale
                                  session.zoom.centre = centre
                              })
                .ignoresSafeArea()
            HStack {
                Button("Done", action: onClose)
                    .buttonStyle(.borderedProminent)
                Spacer()
                if let suggestion { Text("\(suggestion.position) of \(list.count)").foregroundStyle(.white).font(.footnote) }
                Spacer()
                CullHeartButton(model: session, id: id, size: 44)
            }
            .padding()
            VStack {
                Spacer()
                VStack(alignment: .leading, spacing: 8) {
                    if let suggestion {
                        Text(suggestion.reason).font(.footnote).foregroundStyle(.white)
                    }
                    HStack {
                        Button { step(-1) } label: { Label("Previous", systemImage: "chevron.left") }
                        Spacer()
                        Button {
                            let index = list.firstIndex { $0.id == id }
                            model.dismiss(id)
                            let rest = model.visible
                            if rest.isEmpty { onClose(); return }
                            current = rest[min(index ?? 0, rest.count - 1)].id
                        } label: { Label("Not this one", systemImage: "hand.thumbsdown") }
                        Spacer()
                        Button { step(1) } label: { Label("Next", systemImage: "chevron.right") }
                    }
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .foregroundStyle(.white)
                }
                .padding()
                .background(.black.opacity(0.5))
            }
        }
        .task(id: id) {
            image = nil
            guard let item = session.item(id), let source = session.source else { return }
            image = await session.images.display(for: item, source: source)
        }
    }

    private func step(_ offset: Int) {
        let id = current ?? start
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        if list.indices.contains(target) {
            current = list[target].id
        } else {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }
    }
}

// MARK: - Weights

/// The few named weights of "Best of the day" (also reachable from Tuning).
struct BestOfDaySettingsForm: View {
    @State var settings: BestOfDaySettings
    var onChange: (BestOfDaySettings) -> Void

    var body: some View {
        Form {
            Section {
                weight("Aesthetics (Vision, iOS 18+)", \.aestheticsWeight)
                weight("Sharpness on the eye / head / subject", \.sharpnessWeight)
                weight("Eyes open", \.eyesWeight)
                weight("People: smiles and face quality", \.peopleWeight)
                weight("Subject whole in the frame", \.subjectWeight)
                weight("Exposure (little clipping)", \.exposureWeight)
            } header: {
                Text("Weights")
            } footer: {
                Text("Each signal is ranked across the day first (best = 1, worst = 0), then these weights mix them. Favorites and photos rated 5 stars always come first; photos you edited get a small boost. These are first guesses, not learned values.")
            }
            Section {
                Stepper("Suggestions: \(settings.listLength)", value: $settings.listLength, in: 5...60, step: 5)
                Stepper("At most \(settings.perSceneCap) per scene", value: $settings.perSceneCap, in: 1...5)
                VStack(alignment: .leading) {
                    Text(String(format: "Same scene below distance %.2f", settings.sceneDistance))
                    Slider(value: $settings.sceneDistance, in: 0.15...0.6)
                }
                VStack(alignment: .leading) {
                    Text(String(format: "Spread over the day: %.2f", settings.spreadPenalty))
                    Slider(value: $settings.spreadPenalty, in: 0...0.3)
                }
            } header: {
                Text("List")
            }
            Section {
                Button("Restore defaults") { settings = BestOfDaySettings() }
            }
        }
        .navigationTitle("Best of the day")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: settings) { _, value in onChange(value) }
    }

    private func weight(_ title: String, _ path: WritableKeyPath<BestOfDaySettings, Double>) -> some View {
        VStack(alignment: .leading) {
            Text(String(format: "%@: %.1f", title, settings[keyPath: path]))
            Slider(value: Binding(get: { settings[keyPath: path] }, set: { settings[keyPath: path] = $0 }), in: 0...2, step: 0.1)
        }
    }
}
