import SwiftUI

/// F10 Subject Albums: looks at photos on the device, proposes one album per subject (People unticked by
/// default), and on confirmation adds the photos to "Subjects – …" albums in a "Subjects" folder, with
/// Undo. Additive only: no photo is moved, changed or deleted.
struct SubjectAlbumsView: View {
    private var model: LibraryToolsModel { .shared }
    @State private var scopeChoice: LTScopeChoice = .thisYear
    @State private var confirm = false
    @State private var accessCheck = 0
    private static let chips: [LTScopeChoice] = [.last30Days, .thisYear, .whole]

    var body: some View {
        let _ = accessCheck
        let full = model.hasFullLibrary
        let plan = model.job == .subjects ? nil : model.subjectPlan
        let ticked = model.subjectsToCreate
        Form {
            if !full {
                Section { LTAccessCard(onChange: { accessCheck += 1 }) }
                    .listRowInsets(EdgeInsets())
            }
            Section {
                Picker("Photos to Look At", selection: $scopeChoice) {
                    ForEach(Self.chips) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: scopeChoice) { _, _ in
                    if model.subjectPlan != nil { start() }
                }
            } footer: {
                Text("Recognition runs on this device with Apple's Vision, as in Cull. Photos already looked at are not looked at again.")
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
                        LTSubjectCard(subject: subject, plan: plan, ticked: model.subjectSelection.contains(subject)) {
                            model.toggleSubject(subject)
                        }
                    }
                }
                if ticked.isEmpty {
                    Section { Text("Tick at least one album.").foregroundStyle(.secondary) }
                }
            }
        }
        .navigationTitle("Subject Albums")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            LTBottomBar(model: model, primaryTitle: primaryTitle(plan: plan, ticked: ticked),
                        primaryEnabled: full && !model.isRunning && (plan == nil || !ticked.isEmpty)) {
                if plan == nil { start() } else { confirm = true }
            }
        }
        .sheet(isPresented: $confirm) {
            LTSubjectConfirmSheet(subjects: ticked, plan: plan ?? LTSubjectPlan()) {
                confirm = false
                model.createSubjectAlbums()
            }
        }
    }

    private func primaryTitle(plan: LTSubjectPlan?, ticked: [LTSubject]) -> String? {
        guard plan != nil else { return "Look for Subjects" }
        return "Create \(LTUndoWording.albums(ticked.count).capitalized)\u{2026}"
    }

    private func summary(_ plan: LTSubjectPlan) -> String {
        var text = "Looked at \(LTFormat.photos(plan.classified)). \(LTFormat.count(plan.total)) clearly fit a subject. The rest are left out because the app wasn't sure."
        if plan.unreadable > 0 { text += " \(LTFormat.count(plan.unreadable)) were skipped because they are only in iCloud." }
        return text
    }

    private func start() {
        let chosen = scopeChoice.scope(from: Date(), to: Date())
        model.classifySubjects(scope: chosen.scope, scopeText: chosen.text)
    }
}

/// One proposed album: tick, name, count, five thumbnails, and a link to review it.
struct LTSubjectCard: View {
    let subject: LTSubject
    let plan: LTSubjectPlan
    let ticked: Bool
    let toggle: () -> Void
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 56

    var body: some View {
        let entries = plan.entries[subject] ?? []
        Button(action: toggle) {
            HStack(spacing: Spacing.m) {
                Image(systemName: ticked ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(ticked ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(subject.title).font(.headline).foregroundStyle(.primary)
                    Text(LTFormat.photos(entries.count)).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: HitTarget.minimum)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(subject.title), \(LTFormat.photos(entries.count))")
        .accessibilityValue(ticked ? "Ticked" : "Not ticked")
        .accessibilityAddTraits(.isButton)
        ViewThatFits(in: .horizontal) {
            strip(entries, count: 5)
            strip(entries, count: 3)
        }
        .accessibilityHidden(true)
        NavigationLink {
            SubjectReviewView(subject: subject)
        } label: {
            Text("Review Photos")
        }
    }

    private func strip(_ entries: [LTSubjectEntry], count: Int) -> some View {
        HStack(spacing: Spacing.xs) {
            ForEach(entries.prefix(count)) { entry in
                LTThumbnail(id: entry.id, side: side)
            }
        }
    }
}

/// "Create 4 albums?": what will happen, the names and counts, and existing albums that get added to.
struct LTSubjectConfirmSheet: View {
    let subjects: [LTSubject]
    let plan: LTSubjectPlan
    let create: () -> Void
    private var model: LibraryToolsModel { .shared }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let total = subjects.reduce(0) { $0 + plan.count($1) }
        let albums = LTUndoWording.albums(subjects.count)
        NavigationStack {
            Form {
                Section {
                    Text("This adds \(LTFormat.photos(total)) to \(albums) in Photos, in the folder \u{201C}\(LTSubject.folderTitle)\u{201D}. No photo is moved, changed or deleted. You can undo it.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    ForEach(subjects) { subject in
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            LabeledContent(subject.albumTitle, value: LTFormat.count(plan.count(subject)))
                            if model.existingSubjectAlbums.contains(subject) {
                                Text("Adds to your existing album \u{201C}\(subject.albumTitle)\u{201D}")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section {
                    Button(action: create) {
                        Text("Create \(albums.capitalized)")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.dsPrimary)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    Button("Cancel", role: .cancel) { dismiss() }
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Create \(albums.capitalized)?")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .task { await model.checkExistingSubjectAlbums() }
    }
}

/// The photos of one proposed album, with how sure the recognition is, Remove and Move.
struct SubjectReviewView: View {
    let subject: LTSubject
    private var model: LibraryToolsModel { .shared }
    @State private var shown = 200
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 64

    var body: some View {
        let entries = model.subjectPlan?.entries[subject] ?? []
        List {
            Section {
                ForEach(entries.prefix(shown)) { entry in
                    row(entry)
                }
                LTShowMoreButton(shown: shown, total: entries.count) { shown += 200 }
            } footer: {
                Text("Remove takes a photo out of this proposal only; nothing in Photos changes until you create the albums. Your choices are kept and, when Your taste is on, help the app learn.")
            }
        }
        .navigationTitle(subject.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ entry: LTSubjectEntry) -> some View {
        HStack(spacing: Spacing.m) {
            LTThumbnail(id: entry.id, side: side)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(entry.corrected ? "You chose \(subject.title)" : "\(LTFormat.percent(entry.confidence)) sure")
                    .font(.subheadline)
                Text(LTDates.text(entry.created))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Spacing.s)
            Menu {
                Button {
                    model.correct(entry.id, to: nil)
                } label: {
                    Label("Remove from \(subject.title)", systemImage: "minus.circle")
                }
                Divider()
                ForEach(LTSubject.allCases.filter { $0 != subject }) { other in
                    Button {
                        model.correct(entry.id, to: other)
                    } label: {
                        Label("Move to \(other.title)", systemImage: other.symbol)
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
            }
            .accessibilityLabel("More")
        }
        .accessibilityElement(children: .contain)
    }
}
