import SwiftUI
import UniformTypeIdentifiers

/// The row in Best Photos (before a run) that opens Ranked Days and Cards. Best Photos reads Apple Photos
/// only; a card or folder, and the days ranked overnight, are read here (see `BestPhotosRouting`).
struct BestPhotosDaysAndCardsRow: View {
    var onOpen: () -> Void

    var body: some View {
        Section {
            Button(action: onOpen) {
                HStack(spacing: Spacing.m) {
                    Image(systemName: "calendar.badge.checkmark").font(.title3).foregroundStyle(.tint)
                        .frame(width: 28).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(BestPhotosDaysAndCardsWording.title).font(.body)
                        Text(BestPhotosDaysAndCardsWording.rowDetail).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.forward").foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                .frame(minHeight: HitTarget.minimum)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(BestPhotosDaysAndCardsWording.rowHint)
        }
    }
}

extension View {
    /// Presents Ranked Days and Cards from this view, which must be the screen's root and not a row (a cover
    /// attached to a row goes away when the list rebuilds it).
    func bestPhotosDaysAndCardsCover(isPresented: Binding<Bool>) -> some View {
        fullScreenCover(isPresented: isPresented) {
            BestPhotosDaysAndCardsView(onClose: { isPresented.wrappedValue = false })
        }
    }
}

/// Ranked Days and Cards: the days ranked overnight (and days queued by hand) with their saved picks, and
/// Best of the Day on a card or folder. Uses the app's one day runner, as the screen before it did, so days
/// queued here keep running after Close.
struct BestPhotosDaysAndCardsView: View {
    var onClose: () -> Void

    @State private var runner: BestDaysRunner
    @State private var started = false

    init(onClose: @escaping () -> Void, runner: BestDaysRunner? = nil) {
        self.onClose = onClose
        _runner = State(initialValue: runner ?? (SampleMode.isActive ? BestDaysRunner(model: BestOfDayModel()) : BestDaysRunner.shared))
    }

    var body: some View {
        NavigationStack {
            Group {
                if started {
                    BestOfDayResultsView(model: runner.model)
                } else {
                    BestPhotosDaysAndCardsSetup(runner: runner) { started = true }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        // Days being worked through keep going; otherwise what this screen opened is closed.
                        if !runner.isActive { runner.model.close() }
                        onClose()
                    }
                }
                if started {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            // Like Close: a day the queue is running keeps going (closing it failed the day).
                            if !runner.isActive { runner.model.close() }
                            started = false
                        } label: {
                            Label(BestPhotosDaysAndCardsWording.chooseAnother, systemImage: "chevron.backward")
                        }
                    }
                }
            }
        }
    }
}

private struct BestPhotosDaysAndCardsSetup: View {
    let runner: BestDaysRunner
    var onStart: () -> Void

    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var cardOneDay = false
    @State private var showFolderPicker = false
    @State private var level = CullPhotosAccess.level
    @State private var openDay: BestDayKey?
    @State private var confirmForget = false
    @State private var sessions: [CullPhotosLibrary.ImportSession] = []
    @State private var importIndex = 0

    var body: some View {
        Form {
            if level.canRead || runner.isSample {
                BestDaysListSection(runner: runner, onOpen: { openDay = $0 }, onForget: { confirmForget = true })
                Section {
                    BestOfDayImportPicker(sessions: sessions, index: $importIndex)
                    Button {
                        guard let scope = BestOfDayImportChoice.scope(sessions, index: importIndex) else { return }
                        runner.model.start(photos: scope)
                        onStart()
                    } label: {
                        Label(BestPhotosDaysAndCardsWording.findInImport, systemImage: "sparkles")
                            .frame(minHeight: HitTarget.minimum)
                    }
                    .disabled(sessions.isEmpty || runner.isActive)
                } header: {
                    Text(BestPhotosDaysAndCardsWording.importSectionTitle).sectionLabel()
                } footer: {
                    if runner.isActive { Text(BestDaysWording.busyFooter) }
                }
            } else {
                Section {
                    Text(BestPhotosDaysAndCardsWording.noAccess).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle(BestPhotosDaysAndCardsWording.oneDay, isOn: $cardOneDay)
                if cardOneDay {
                    DatePicker("Day", selection: $day, in: ...Date(), displayedComponents: .date)
                }
                Button {
                    showFolderPicker = true
                } label: {
                    Label(BestPhotosDaysAndCardsWording.chooseCard, systemImage: "sdcard")
                        .frame(minHeight: HitTarget.minimum)
                }
                .disabled(runner.isActive)
            } header: {
                Text(BestPhotosDaysAndCardsWording.cardSectionTitle).sectionLabel()
            } footer: {
                Text((runner.isActive ? BestDaysWording.busyFooter + " " : "") + BestPhotosDaysAndCardsWording.cardFooter)
            }
        }
        .navigationTitle(BestPhotosDaysAndCardsWording.title)
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                CullFolderBookmark.remember(url)
                runner.model.start(folder: url, day: cardOneDay ? day : nil)
                onStart()
            }
        }
        .onAppear {
            level = CullPhotosAccess.level
            sessions = CullPhotosLibrary.appImportSessions()
        }
        .task { await runner.load() }
        .navigationDestination(item: $openDay) { day in
            BestDayDestination(runner: runner, day: day)
        }
        .confirmationDialog(BestDaysWording.forgetTitle(runner.records.count), isPresented: $confirmForget,
                            titleVisibility: .visible) {
            Button(BestDaysWording.forgetButton, role: .destructive) { runner.forgetFinished() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(BestDaysWording.forgetMessage)
        }
    }
}
