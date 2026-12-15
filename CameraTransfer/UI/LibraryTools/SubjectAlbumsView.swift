import SwiftUI

/// F10: sorts photos into subject albums on the device, shows a preview with counts and confidence, and
/// on confirmation adds them to "Subjects – …" albums in a "Subjects" folder. Additive only.
struct SubjectAlbumsView: View {
    private var model: LibraryToolsModel { .shared }
    @State private var scopeChoice: LTScopeChoice = .thisYear
    @State private var from = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var to = Date()
    @State private var confirmAdd = false
    @State private var accessCheck = 0

    var body: some View {
        let _ = accessCheck
        let full = model.hasFullLibrary
        let plan = model.subjectPlan
        Form {
            if !full {
                Section { LTAccessCard(onChange: { accessCheck += 1 }) }
                    .listRowInsets(EdgeInsets())
            }
            LTScopeSection(choice: $scopeChoice, from: $from, to: $to,
                           footer: "Photos already looked at are not looked at again, so later runs are quick.")
            Section {
                Button {
                    let chosen = scopeChoice.scope(from: from, to: to)
                    model.classifySubjects(scope: chosen.scope, scopeText: chosen.text)
                } label: {
                    Label(plan == nil ? "Sort Photos by Subject" : "Sort Again", systemImage: "square.grid.2x2")
                }
                .disabled(!full || model.isRunning)
            } footer: {
                Text("Recognition runs on this device with Apple's Vision, the same as Cull's \u{201C}Looks like\u{201D}. Nothing is added to Photos until you confirm.")
            }

            LTProgressSection(model: model, jobs: [.subjects, .album])
            LTMessageSection(model: model)

            if let plan {
                Section {
                    Picker("Include", selection: Binding(get: { model.certainty }, set: { model.setCertainty($0) })) {
                        ForEach(LTSubjectCertainty.allCases) { Text($0.title).tag($0) }
                    }
                } footer: {
                    Text("How sure the recognition must be. Photos you moved yourself are always included.")
                }
                Section {
                    ForEach(LTSubject.allCases) { subject in
                        NavigationLink {
                            SubjectListView(subject: subject)
                        } label: {
                            LabeledContent {
                                Text(countText(plan, subject))
                                    .monospacedDigit()
                            } label: {
                                Label(subject.title, systemImage: subject.symbol)
                            }
                        }
                        .disabled(plan.count(subject) == 0)
                    }
                } header: {
                    Text("Preview: \(model.subjectsScopeText)")
                } footer: {
                    Text(footer(plan))
                }
                Section {
                    Button {
                        confirmAdd = true
                    } label: {
                        Label("Add \(LTFormat.photos(plan.total)) to Subject Albums\u{2026}", systemImage: "rectangle.stack.badge.plus")
                    }
                    .disabled(plan.total == 0 || model.isRunning)
                } footer: {
                    Text("Adds to albums named \u{201C}\(LTSubject.birds.albumTitle)\u{201D} and so on, in a folder called \u{201C}\(LTSubject.folderTitle)\u{201D}. Only adds: nothing is removed, and photos already in an album are not added again.")
                }
            }
        }
        .navigationTitle("Subject Albums")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Add to Subject Albums?", isPresented: $confirmAdd, titleVisibility: .visible) {
            Button("Add \(LTFormat.photos(plan?.total ?? 0))") { model.addSubjectAlbums() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Creates the albums that are missing in the \u{201C}\(LTSubject.folderTitle)\u{201D} folder and adds the photos. Nothing is deleted.")
        }
    }

    private func countText(_ plan: LTSubjectPlan, _ subject: LTSubject) -> String {
        let count = plan.count(subject)
        guard count > 0, let average = plan.averageConfidence(subject) else { return "0" }
        return "\(LTFormat.count(count)) \u{00B7} \(LTFormat.percent(average)) sure"
    }

    private func footer(_ plan: LTSubjectPlan) -> String {
        var parts = ["\(LTFormat.photos(plan.classified)) looked at."]
        if plan.unsorted > 0 { parts.append("\(LTFormat.count(plan.unsorted)) fit no album or are below the chosen certainty.") }
        if plan.unreadable > 0 { parts.append("\(LTFormat.count(plan.unreadable)) skipped: only in iCloud.") }
        return parts.joined(separator: " ")
    }
}

/// The photos of one subject, with how sure the recognition is and a way to move a photo.
struct SubjectListView: View {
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
                Text("Wrong? Use Move to put a photo in another album or none. Your choices are kept and, when Your taste is on, help the app learn.")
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
                ForEach(LTSubject.allCases.filter { $0 != subject }) { other in
                    Button {
                        model.correct(entry.id, to: other)
                    } label: {
                        Label(other.title, systemImage: other.symbol)
                    }
                }
                Divider()
                Button {
                    model.correct(entry.id, to: nil)
                } label: {
                    Label("No Subject Album", systemImage: "xmark")
                }
                if entry.corrected, let detected = model.detectedSubject(entry.id)?.subject, detected != subject {
                    Button {
                        model.correct(entry.id, to: detected)
                    } label: {
                        Label("Back to \(detected.title)", systemImage: "arrow.uturn.backward")
                    }
                }
            } label: {
                Text("Move")
                    .frame(minHeight: HitTarget.minimum)
            }
            .accessibilityLabel("Move this photo to another album")
        }
        .accessibilityElement(children: .contain)
    }
}
