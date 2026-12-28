import SwiftUI
import Photos

/// F10 Subject Albums: analyses photos on the device, proposes one album per subject (People not selected
/// by default), and on confirmation adds the photos to those albums in a "Subjects" folder, reusing an
/// album of the same name instead of making a second one. Album membership only, with Undo.
struct SubjectAlbumsView: View {
    private var model: LibraryToolsModel { .shared }
    @State private var scopeChoice: LTScopeChoice = .thisYear
    @State private var confirm = false
    /// All Photos: how many photos the whole-library analysis would read, while it asks first.
    @State private var askWhole: Int?
    @State private var accessCheck = 0
    private static let chips: [LTScopeChoice] = [.last30Days, .thisYear, .whole]

    var body: some View {
        let _ = accessCheck
        let full = model.hasFullLibrary
        let plan = model.job == .subjects ? nil : model.subjectPlan
        let selected = model.subjectsToCreate
        let main = mainTitle(plan: plan, selected: selected)
        Form {
            if !full {
                Section { LTAccessCard(onChange: { accessCheck += 1 }) }
                    .listRowInsets(EdgeInsets())
            }
            Section {
                Picker("Photos to Analyze", selection: $scopeChoice) {
                    ForEach(Self.chips) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: scopeChoice) { _, _ in
                    // A new range clears the old proposal; Analyze Photos starts the new one.
                    if !model.isRunning { model.clearSubjectPlan() }
                }
            } footer: {
                Text("Photos are analyzed on this device from small previews, with Apple's Vision as in Cull. Photos already analyzed are not analyzed again.")
            }
            LTProgressSection(model: model, jobs: [.subjects, .index, .album])
            LTMessageSection(model: model)

            if let plan {
                Section {
                    Text(summary(plan))
                        .fixedSize(horizontal: false, vertical: true)
                    DisclosureGroup("How Sure") {
                        Picker("Include", selection: Binding(get: { model.certainty }, set: { model.setCertainty($0) })) {
                            ForEach(LTSubjectCertainty.allCases) { Text($0.title).tag($0) }
                        }
                    }
                }
                ForEach(LTSubject.allCases.filter { plan.count($0) > 0 }) { subject in
                    Section {
                        LTSubjectRow(subject: subject, plan: plan)
                    }
                }
                if selected.isEmpty {
                    Section { Text("Select at least one album.").foregroundStyle(.secondary) }
                }
            }
            LTInlinePrimary(model: model, title: main, enabled: full && !model.isRunning && (plan == nil || !selected.isEmpty)) {
                if plan == nil { start() } else { confirm = true }
            }
        }
        .navigationTitle("Subject Albums")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            LTBottomBar(model: model, primaryTitle: main,
                        primaryEnabled: full && !model.isRunning && (plan == nil || !selected.isEmpty)) {
                if plan == nil { start() } else { confirm = true }
            }
        }
        .confirmationDialog(BestPhotosPlan.question(photos: askWhole ?? 0).title,
                            isPresented: Binding(get: { askWhole != nil }, set: { if !$0 { askWhole = nil } }),
                            titleVisibility: .visible) {
            Button("Analyze") {
                askWhole = nil
                run()
            }
            Button("Cancel", role: .cancel) { askWhole = nil }
        } message: {
            Text(BestPhotosPlan.question(photos: askWhole ?? 0).message)
        }
        .sheet(isPresented: $confirm) {
            LTSubjectConfirmSheet(subjects: selected, plan: plan ?? LTSubjectPlan()) {
                confirm = false
                model.createSubjectAlbums()
            }
        }
    }

    private func mainTitle(plan: LTSubjectPlan?, selected: [LTSubject]) -> String? {
        guard plan != nil else { return "Analyze Photos" }
        return "Add to \(LTUndoWording.albums(selected.count).capitalized)\u{2026}"
    }

    private func summary(_ plan: LTSubjectPlan) -> String {
        var text = "Analyzed \(LTFormat.photos(plan.classified)). \(LTFormat.count(plan.total)) appear to fit a subject. The rest are left out because the app wasn't sure."
        if plan.unreadable > 0 { text += " \(LTFormat.count(plan.unreadable)) were skipped because no preview is on this device (only in iCloud)." }
        return text
    }

    /// The whole library asks first, with the number of photos it would read.
    private func start() {
        if scopeChoice == .whole {
            askWhole = PHAsset.fetchAssets(with: .image, options: LTPhotoKit.fetchOptions()).count
        } else {
            run()
        }
    }

    private func run() {
        let chosen = scopeChoice.scope(from: Date(), to: Date())
        model.classifySubjects(scope: chosen.scope, scopeText: chosen.text)
    }
}

/// One proposed album. The whole row selects; the chevron opens the album to rename it or leave photos out.
struct LTSubjectRow: View {
    let subject: LTSubject
    let plan: LTSubjectPlan
    private var model: LibraryToolsModel { .shared }
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 56

    var body: some View {
        let entries = plan.entries[subject] ?? []
        let selected = model.subjectSelection.contains(subject)
        let title = model.subjectTitle(subject)
        let destination = LTSubjectWording.destination(selected: selected, title: title, count: entries.count,
                                                       destination: model.subjectDestinations[subject])
        Button {
            model.toggleSubject(subject)
        } label: {
            VStack(alignment: .leading, spacing: Spacing.s) {
                HStack(alignment: .top, spacing: Spacing.m) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("\(title) \u{00B7} \(LTFormat.count(entries.count))")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(destination)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                ViewThatFits(in: .horizontal) {
                    strip(entries, count: 5)
                    strip(entries, count: 3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(LTFormat.photos(entries.count)). \(destination)")
        .accessibilityValue(selected ? "Selected" : "Not selected")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        NavigationLink {
            SubjectAlbumPage(subject: subject)
        } label: {
            Text("Rename or Leave Out Photos")
        }
    }

    private func strip(_ entries: [LTSubjectEntry], count: Int) -> some View {
        HStack(spacing: Spacing.xxs) {
            ForEach(entries.prefix(count)) { entry in
                LTThumbnail(id: entry.id, side: side)
            }
        }
        .accessibilityHidden(true)
    }
}

/// "Add 450 photos to 4 albums?": what changes (album membership only), and each album's destination.
struct LTSubjectConfirmSheet: View {
    let subjects: [LTSubject]
    let plan: LTSubjectPlan
    let add: () -> Void
    private var model: LibraryToolsModel { .shared }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let photos = subjects.reduce(0) { $0 + plan.count($1) }
        let albums = LTUndoWording.albums(subjects.count)
        NavigationStack {
            Form {
                Section {
                    Text(LTSubjectWording.confirmMessage(photos: photos, entries: photos))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    ForEach(subjects) { subject in
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("\(model.subjectTitle(subject)) \u{00B7} \(LTFormat.count(plan.count(subject)))")
                            Text(model.subjectDestinations[subject]?.exists == true ? "Your existing album" : "New album")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Section {
                    Button(action: add) {
                        Text("Add to \(albums.capitalized)")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.dsPrimary)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    Button("Cancel", role: .cancel) { dismiss() }
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle(LTSubjectWording.confirmTitle(photos: photos, albums: subjects.count))
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .task { await model.refreshSubjectDestinations() }
    }
}

/// One proposed album: its name, and its photos with how sure the analysis is; leave a photo out or
/// move it to another album.
struct SubjectAlbumPage: View {
    let subject: LTSubject
    private var model: LibraryToolsModel { .shared }
    @State private var shown = 200
    @State private var name = ""
    @State private var choosing: LTSubjectEntry?
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 64

    var body: some View {
        let entries = model.subjectPlan?.entries[subject] ?? []
        List {
            Section {
                TextField("Album Name", text: $name)
                    .onSubmit { model.renameSubjectAlbum(subject, to: name) }
                    .submitLabel(.done)
            } header: {
                Text("Album Name").sectionLabel()
            } footer: {
                Text("The album goes in the folder \u{201C}\(LTSubject.folderTitle)\u{201D}. If an album of this name is there already, the photos are added to it.")
            }
            Section {
                ForEach(entries.prefix(shown)) { entry in
                    row(entry)
                }
                LTShowMoreButton(shown: shown, total: entries.count) { shown += 200 }
            } footer: {
                Text("Leaving a photo out changes only this proposal; nothing in Photos changes until you add to the albums. Your choices are kept and, when Your taste is on, help the app learn.")
            }
        }
        .navigationTitle(subject.title)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("This photo", isPresented: Binding(get: { choosing != nil }, set: { if !$0 { choosing = nil } }),
                            titleVisibility: .visible, presenting: choosing) { entry in
            Button("Leave Out") { model.correct(entry.id, to: nil) }
            ForEach(LTSubject.allCases.filter { $0 != subject }) { other in
                Button("Move to \(model.subjectTitle(other))") { model.correct(entry.id, to: other) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear { name = model.subjectTitle(subject) }
        .onDisappear { model.renameSubjectAlbum(subject, to: name) }
    }

    private func row(_ entry: LTSubjectEntry) -> some View {
        HStack(spacing: Spacing.m) {
            LTThumbnail(id: entry.id, side: side)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(entry.corrected ? "You chose \(subject.title)" : "Possible \(subject.title.lowercased()) \u{00B7} \(LTFormat.percent(entry.confidence)) sure")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(LTDates.text(entry.created))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Spacing.s)
            // A button that opens a dialog owned by the page: a menu inside a row is closed again when the
            // list is rebuilt for progress.
            Button {
                choosing = entry
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Leave out or move this photo")
        }
        .accessibilityElement(children: .contain)
    }
}
