import SwiftUI
import AVKit

/// One story: choose clips and settings, watch the sample edit, say what to change, save.
struct StoryEditorScreen: View {
    @Bindable var model: StoryEditorModel

    var body: some View {
        Group {
            switch model.phase {
            case .setup:
                StorySetupView(model: model)
            case .working:
                StoryWorkingView(model: model)
            case .ready:
                StoryResultView(model: model)
            case .failed(let message):
                ContentUnavailableView {
                    Label("No Story Edit", systemImage: "film.stack")
                } description: {
                    Text(message)
                } actions: {
                    Button("Back to the Clips") { model.phase = .setup }
                }
            }
        }
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Setup

struct StorySetupView: View {
    @Bindable var model: StoryEditorModel

    var body: some View {
        List {
            Section {
                ForEach(model.videos) { item in
                    Button {
                        model.toggle(item.id)
                    } label: {
                        HStack(spacing: Spacing.m) {
                            StoryThumbnailView(item: item, side: 48)
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(item.name).lineLimit(1)
                                Text(detail(item)).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: model.included.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(model.included.contains(item.id) ? Color.accentColor : .secondary)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(model.included.contains(item.id) ? .isSelected : [])
                }
            } header: {
                Text("Clips (\(model.included.count) of \(model.videos.count))")
            } footer: {
                Text("Tap a clip to leave it out or put it back.")
            }

            subjectsSection

            Section {
                if !model.languagesLoaded {
                    ProgressView()
                } else if model.languages.isEmpty {
                    Text("No speech language is installed for on-device recognition. The edit will use pictures and sound only.")
                        .font(.subheadline)
                    Text(StorySpeechLanguages.installHelp)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Spoken language", selection: $model.languageID) {
                        ForEach(model.languages) { Text($0.name).tag(Optional($0.id)) }
                    }
                    Picker("Second language", selection: $model.secondLanguageID) {
                        Text("None").tag(String?.none)
                        ForEach(model.languages.filter { $0.id != model.languageID }) { Text($0.name).tag(Optional($0.id)) }
                    }
                }
            } header: {
                Text("Speech")
            } footer: {
                Text("Only languages already on this device are listed. A second language is tried for clips where the first understood little.")
            }

            Section {
                Picker("Length", selection: $model.length) {
                    ForEach(StoryLength.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Transitions", selection: $model.transition) {
                    ForEach(StoryTransition.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Fill Quiet Moments", isOn: $model.includeBRoll)
            } header: {
                Text("Edit")
            } footer: {
                Text("Fill Quiet Moments adds strong shots without talking between the spoken parts.")
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                model.start()
            } label: {
                Text(model.included.isEmpty ? "Choose at Least One Clip" : "Make Story Edit")
                    .frame(maxWidth: .infinity, minHeight: HitTarget.minimum)
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.included.isEmpty)
            .padding(Spacing.l)
            .background(.bar)
        }
        .task { await model.loadLanguages() }
    }

    @ViewBuilder
    private var subjectsSection: some View {
        Section {
            if model.subjectCounts.isEmpty {
                Button {
                    model.findSubjects()
                } label: {
                    HStack {
                        Label("Find People and Animals", systemImage: "person.2.crop.square.stack")
                        if model.isTagging { Spacer(); ProgressView() }
                    }
                }
                .disabled(model.isTagging)
            } else {
                ForEach(model.subjectCounts.sorted { $0.key < $1.key }, id: \.key) { entry in
                    Button {
                        model.keepOnly(entry.key)
                    } label: {
                        HStack {
                            Text("Only clips with \(StorySuggester.subjectWording(entry.key).0.lowercased())")
                            Spacer()
                            Text("\(entry.value)").foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } footer: {
            Text("Looks at a few frames of each clip on this device. Nobody is identified or named.")
        }
    }

    private func detail(_ item: BestVideoItem) -> String {
        var parts: [String] = []
        if let date = item.date { parts.append(date.formatted(date: .abbreviated, time: .shortened)) }
        if item.duration > 0 { parts.append(StoryText.length(item.duration)) }
        return parts.joined(separator: " \u{00B7} ")
    }
}

// MARK: - Working

struct StoryWorkingView: View {
    @Bindable var model: StoryEditorModel

    var body: some View {
        VStack(spacing: Spacing.l) {
            Spacer()
            ProgressView(value: model.progress)
                .progressViewStyle(.linear)
                .padding(.horizontal, Spacing.xxl)
            Text(model.stage)
                .font(.headline)
            Text("Listening and looking on this device. Nothing is uploaded.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Spacing.xl)
            Button("Stop", role: .cancel) { model.cancel() }
                .buttonStyle(.bordered)
            if !model.notes.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        ForEach(model.notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                    }
                    .padding(.horizontal, Spacing.xl)
                }
                .frame(maxHeight: 160)
            }
            Spacer()
        }
    }
}

// MARK: - Result

struct StoryResultView: View {
    @Bindable var model: StoryEditorModel
    @State private var editMode: EditMode = .inactive
    @FocusState private var typing: Bool

    var body: some View {
        List {
            Section {
                VideoPlayer(player: model.player)
                    .aspectRatio(aspect, contentMode: .fit)
                    .frame(maxHeight: 420)
                    .listRowInsets(EdgeInsets())
                if let plan = model.plan {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(plan.summary).font(.headline)
                        Text("\(StoryText.length(model.composition?.duration ?? plan.duration)) \u{00B7} \(plan.items.count) moments \u{00B7} version \(model.current?.id ?? 1)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text(plan.source.label)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if let note = model.planNote {
                            Text(note).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, Spacing.xs)
                }
            }

            feedbackSection
            timelineSection
            versionsSection
            saveSection
            if !model.notes.isEmpty {
                Section("Notes") {
                    ForEach(model.notes, id: \.self) { Text($0).font(.footnote) }
                }
            }
        }
        .environment(\.editMode, $editMode)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.undo()
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                }
                .disabled(!model.history.canUndo || model.isApplying)
            }
        }
        .onDisappear { model.player.pause() }
    }

    private var aspect: CGFloat {
        guard let size = model.composition?.renderSize, size.height > 0 else { return 16 / 9 }
        return size.width / size.height
    }

    private var feedbackSection: some View {
        Section {
            let columns = [GridItem(.adaptive(minimum: 140), spacing: Spacing.s)]
            LazyVGrid(columns: columns, alignment: .leading, spacing: Spacing.s) {
                feedbackButton("Shorter", "minus.circle", .shorter)
                feedbackButton("Longer", "plus.circle", .longer)
                feedbackButton("More Talking", "text.bubble", .moreTalking)
                feedbackButton("More Action", "figure.run", .moreAction)
                feedbackButton("Different Opening", "arrow.triangle.2.circlepath", .differentOpening)
            }
            .padding(.vertical, Spacing.xs)
            HStack {
                TextField("Or say what to change", text: $model.feedbackText, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($typing)
                    .submitLabel(.done)
                    .onSubmit { model.applyText() }
                Button("Apply") {
                    typing = false
                    model.applyText()
                }
                .disabled(model.feedbackText.trimmingCharacters(in: .whitespaces).isEmpty || model.isApplying)
            }
            if model.isApplying {
                HStack(spacing: Spacing.s) { ProgressView(); Text("Making a new version\u{2026}").foregroundStyle(.secondary) }
            }
            if let message = model.feedbackMessage {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("What Should Change?")
        } footer: {
            Text(model.modelStatus.isAvailable
                 ? "Your words are understood by Apple Intelligence on this device. Each change makes a new version."
                 : "Try \u{201C}shorter\u{201D}, \u{201C}more talking\u{201D}, \u{201C}start with the waterfall\u{201D} or \u{201C}remove the part about the car\u{201D}. Each change makes a new version.")
        }
    }

    private func feedbackButton(_ title: String, _ symbol: String, _ change: StoryChange) -> some View {
        Button {
            model.apply(change)
        } label: {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, minHeight: HitTarget.minimum, alignment: .leading)
        }
        .buttonStyle(.bordered)
        .disabled(model.isApplying)
    }

    @ViewBuilder
    private var timelineSection: some View {
        if let plan = model.plan {
            Section {
                StoryTimelineBar(items: plan.items, entries: model.composition?.entries ?? [])
                    .frame(height: 28)
                    .listRowInsets(EdgeInsets(top: Spacing.s, leading: Spacing.l, bottom: Spacing.s, trailing: Spacing.l))
                ForEach(plan.items) { item in
                    StoryMomentRow(item: item, name: model.names()[item.videoID] ?? item.videoID,
                                   start: model.composition?.entries.first { $0.itemID == item.candidateID }?.start)
                        .contentShape(Rectangle())
                        .onTapGesture { model.seek(to: item.candidateID) }
                        .swipeActions {
                            Button(role: .destructive) {
                                model.apply(.remove(candidateID: item.candidateID))
                            } label: {
                                Label("Remove This Clip", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                model.apply(.remove(candidateID: item.candidateID))
                            } label: {
                                Label("Remove This Clip", systemImage: "trash")
                            }
                        }
                }
                .onMove { from, to in
                    guard let first = from.first else { return }
                    model.apply(.move(from: first, to: to))
                }
            } header: {
                HStack {
                    Text("Timeline")
                    Spacer()
                    Button(editMode.isEditing ? "Done" : "Reorder") {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                    }
                    .font(.subheadline)
                    .textCase(nil)
                }
            } footer: {
                Text("Tap a moment to play it. Swipe left to remove it. Tap Reorder, then drag to change the order.")
            }
        }
    }

    private var versionsSection: some View {
        Section {
            ForEach(model.history.versions.reversed()) { version in
                Button {
                    model.select(version)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("Version \(version.id): \(version.note)")
                            Text("\(StoryText.length(version.plan.duration)), \(version.plan.items.count) moments")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if version.id == model.current?.id {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                                .accessibilityLabel("Showing")
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("Versions")
        }
    }

    private var saveSection: some View {
        Section {
            switch model.saveState {
            case .idle:
                Button {
                    model.save()
                } label: {
                    Label("Save to Photos", systemImage: "square.and.arrow.down")
                }
            case .saving(let fraction):
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Saving a new video\u{2026}")
                    ProgressView(value: fraction)
                }
            case .saved(let line):
                Text(line).font(.subheadline)
                Button {
                    model.share(includeCutList: false)
                } label: {
                    Label("Share\u{2026}", systemImage: "square.and.arrow.up")
                }
            case .failed(let message):
                Text("Not saved: \(message)").font(.subheadline)
                Button("Try Again") { model.save() }
            }
            Button {
                model.share(includeCutList: true)
            } label: {
                Label("Share the Cut List as Text\u{2026}", systemImage: "list.bullet.rectangle")
            }
        } header: {
            Text("Save")
        } footer: {
            Text("Saves a new HEVC video at your clips\u{2019} resolution (up to 4K) to the album \u{201C}\(StoryAlbum.title)\u{201D}. Your original videos are never changed.")
        }
    }
}

struct StoryMomentRow: View {
    let item: StoryItem
    let name: String
    let start: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: item.kind == .speech ? "text.bubble" : "film")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(start.map { StoryText.clock($0) } ?? "")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text("\(name) \u{00B7} \(StoryText.clock(item.range.start))\u{2013}\(StoryText.clock(item.range.end))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if !item.text.isEmpty {
                Text("\u{201C}\(item.text)\u{201D}")
                    .font(.subheadline)
                    .lineLimit(4)
            }
            Text(item.reason)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }
}

/// Proportional bar of the moments (speech and quiet moments in two tones).
struct StoryTimelineBar: View {
    let items: [StoryItem]
    let entries: [StoryTimelineEntry]

    var body: some View {
        GeometryReader { proxy in
            let total = max(0.1, entries.map(\.end).max() ?? items.reduce(0) { $0 + $1.duration })
            HStack(spacing: 2) {
                ForEach(items) { item in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(item.kind == .speech ? Color.accentColor : Color.accentColor.opacity(0.4))
                        .frame(width: max(3, proxy.size.width * item.duration / total - 2))
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Timeline: \(items.filter { $0.kind == .speech }.count) spoken moments, \(items.filter { $0.kind == .action }.count) quiet moments")
    }
}
