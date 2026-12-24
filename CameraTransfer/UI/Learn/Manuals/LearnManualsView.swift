import SwiftUI
import UniformTypeIdentifiers

/// Wording of the Manuals screens.
enum LearnManualWording {
    static let title = "Camera Manuals"
    static let add = "Add Manuals"
    static let whyTitle = "Add your camera's manual"
    /// Why the app can't fetch a manual, and what to do instead (two plain sentences).
    static let why = "This app never goes online, and manuals belong to their makers, so it can't download one for you. Download the PDF from the maker's support site in Safari, then pick it here from Files."
    static let choose = "Choose PDFs in Files"
    static let several = "You can pick several PDFs at once. Each one is checked, matched to its camera and made searchable on this iPhone."
    static let searchPrompt = "Search all manuals"
}

/// Camera manuals: one place per camera with a guide, other manuals, adding several at once, search across
/// all of them, and the space they take.
struct LearnManualsView: View {
    @State private var model: LearnManualsModel
    @State private var showAddGuide = false
    @State private var showImporter = false
    @State private var query = ""
    @State private var groups: [LearnManualHitGroup] = []
    @State private var searchedQuery = ""
    @State private var route: LearnManualReaderRoute?
    @State private var manualToRemove: LearnManual?
    @State private var manualToRename: LearnManual?
    @State private var renameText = ""
    @State private var cameraFor: LearnManual?
    /// Prefills "Look it up in the manual".
    private let lookUpPhrase: String?

    init(model: LearnManualsModel? = nil, lookUpPhrase: String? = nil) {
        _model = State(initialValue: model ?? LearnManualsModel())
        self.lookUpPhrase = lookUpPhrase
    }

    var body: some View {
        List {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                shelfSection
                if model.manuals.contains(where: { LearnManualShelf.guideID(of: $0) != nil }) {
                    Section {
                        LearnManualLookUpField(model: model, initialPhrase: lookUpPhrase) { match, phrase in
                            route = LearnManualReaderRoute(manual: match.manual, page: match.page, search: phrase)
                        }
                    } header: {
                        Text("Look it up in the manual").sectionLabel()
                    }
                }
                otherSection
                storageSection
            } else {
                searchResults
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(LearnManualWording.title)
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, prompt: LearnManualWording.searchPrompt)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showAddGuide = true } label: { Label(LearnManualWording.add, systemImage: "plus") }
                    .disabled(model.isAdding || model.isSample)
            }
        }
        .task {
            model.load()
            model.tidy()
        }
        .task(id: "\(query)|\(model.center.generation)") {
            let term = query
            guard !term.trimmingCharacters(in: .whitespaces).isEmpty else { groups = []; return }
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            let found = await model.search(term)
            guard !Task.isCancelled else { return }
            groups = found
            searchedQuery = term
        }
        .onChange(of: model.center.generation) { _, _ in model.load() }
        .sheet(isPresented: $showAddGuide) {
            LearnManualAddGuide(shelf: model.shelf) {
                showAddGuide = false
                presentAfterSheet { showImporter = true }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.add(urls) }
        }
        .sheet(isPresented: Binding(get: { model.addResults != nil }, set: { if !$0 { model.addResults = nil } })) {
            LearnManualAddResults(model: model) { model.addResults = nil }
        }
        .sheet(item: $cameraFor) { manual in
            LearnManualCameraPicker(manual: manual, choices: model.cameraChoices(including: nil)) { camera in
                model.assign(manual, to: camera)
                cameraFor = nil
            }
        }
        .confirmationDialog("Remove this manual from this app?", isPresented: Binding(get: { manualToRemove != nil },
                                                                                     set: { if !$0 { manualToRemove = nil } }),
                            titleVisibility: .visible, presenting: manualToRemove) { manual in
            Button("Remove 1 Manual", role: .destructive) { model.remove(manual) }
            Button("Cancel", role: .cancel) {}
        } message: { manual in
            Text("\u{201C}\(manual.title)\u{201D} is removed from this app with its bookmarks and search index. The PDF in Files is not touched.")
        }
        .alert("Rename Manual", isPresented: Binding(get: { manualToRename != nil }, set: { if !$0 { manualToRename = nil } }),
               presenting: manualToRename) { manual in
            TextField("Name", text: $renameText)
            Button("Rename") { model.rename(manual, to: renameText) }
            Button("Cancel", role: .cancel) {}
        }
        .navigationDestination(item: $route) { route in
            LearnManualReader(manual: route.manual, library: model.library, search: route.search, startPage: route.page)
                .onDisappear { model.load() }
        }
        .overlay {
            if model.isAdding {
                ProgressView("Adding manuals\u{2026}")
                    .padding(Spacing.l)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            }
        }
    }

    // MARK: Sections

    private var shelfSection: some View {
        Section {
            ForEach(model.shelf) { item in
                if let manual = item.manual {
                    manualRow(manual, title: item.cameraName, subtitle: item.status)
                } else {
                    LearnManualMissingRow(item: item) { showAddGuide = true }
                        .disabled(model.isSample)
                }
            }
        } header: {
            Text("Your cameras").sectionLabel()
        } footer: {
            Text("Manuals stay on this iPhone. Search, look-ups and the guides' links to a page use your own copy.")
        }
    }

    @ViewBuilder
    private var otherSection: some View {
        let others = model.otherManuals
        if !others.isEmpty {
            Section(header: Text("Other manuals").sectionLabel()) {
                ForEach(others) { manual in
                    manualRow(manual, title: manual.title,
                              subtitle: "\(manual.displayCamera) \u{00B7} \(pagesText(manual.pageCount))")
                }
            }
        }
    }

    @ViewBuilder
    private var storageSection: some View {
        if !model.manuals.isEmpty {
            Section {
                LabeledContent("Space used", value: LearnManualsModel.sizeText(model.totalSize))
            } footer: {
                Text("\(model.manuals.count == 1 ? "1 manual" : "\(model.manuals.count) manuals") with their search indexes. The PDFs are in your device backup; the indexes are not, they are made again when needed.")
            }
        }
    }

    private func manualRow(_ manual: LearnManual, title: String, subtitle: String) -> some View {
        let state = model.center.state(of: manual, library: model.library)
        return Button {
            route = LearnManualReaderRoute(manual: manual, page: nil, search: nil)
        } label: {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                NavigationRowLabel(title: title, subtitle: subtitle, symbol: "book.closed.fill", tint: .indigo)
                LearnManualIndexStatus(state: state)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the manual")
        .contextMenu { manualActions(manual, state: state) }
        .swipeActions {
            Button(role: .destructive) { manualToRemove = manual } label: { Label("Remove", systemImage: "trash") }
                .disabled(model.isSample)
            Button { cameraFor = manual } label: { Label("Camera", systemImage: "camera") }
                .disabled(model.isSample)
        }
        .accessibilityActions { manualActions(manual, state: state) }
    }

    @ViewBuilder
    private func manualActions(_ manual: LearnManual, state: LearnManualIndexCenter.State) -> some View {
        Button { cameraFor = manual } label: { Label("Change Camera\u{2026}", systemImage: "camera") }
        Button {
            renameText = manual.title
            manualToRename = manual
        } label: { Label("Rename\u{2026}", systemImage: "pencil") }
        switch state {
        case .building, .waiting:
            Button { model.center.cancel(manual.id) } label: { Label("Stop Making Searchable", systemImage: "stop.circle") }
        case .stopped, .failed:
            Button { model.center.retry(manual, library: model.library) } label: { Label("Make Searchable", systemImage: "text.magnifyingglass") }
        case .ready:
            EmptyView()
        }
        Button(role: .destructive) { manualToRemove = manual } label: { Label("Remove Manual\u{2026}", systemImage: "trash") }
    }

    // MARK: Search

    @ViewBuilder
    private var searchResults: some View {
        let waiting = model.notYetSearchable
        if !waiting.isEmpty {
            Section {
                Text(waiting.count == 1
                     ? "\u{201C}\(waiting[0].title)\u{201D} is still being made searchable and is not in these results yet."
                     : "\(waiting.count) manuals are still being made searchable and are not in these results yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        if groups.isEmpty && searchedQuery == query {
            Section {
                Text(model.manuals.isEmpty
                     ? "Add a manual first: then you can search all of them at once."
                     : "No page has \u{201C}\(query.trimmingCharacters(in: .whitespaces))\u{201D}. Try one word, or the name the camera's menu uses.")
                    .foregroundStyle(.secondary)
            }
        }
        ForEach(groups) { group in
            Section {
                ForEach(group.hits) { hit in
                    Button {
                        route = LearnManualReaderRoute(manual: group.manual, page: hit.page, search: query)
                    } label: {
                        LearnManualHitRow(hit: hit)
                    }
                }
                if group.truncated {
                    Text("Showing the first \(group.hits.count) pages. Open the manual to search it alone.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("\(group.manual.title) \u{00B7} \(group.hits.count == 1 ? "1 page" : "\(group.hits.count) pages")").sectionLabel()
            }
        }
    }

    private func pagesText(_ count: Int) -> String { count == 1 ? "1 page" : "\(count.formatted()) pages" }
}

/// Where to open a manual.
struct LearnManualReaderRoute: Hashable {
    var manual: LearnManual
    var page: Int?
    var search: String?

    static func == (lhs: LearnManualReaderRoute, rhs: LearnManualReaderRoute) -> Bool {
        lhs.manual.id == rhs.manual.id && lhs.page == rhs.page && lhs.search == rhs.search
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(manual.id)
        hasher.combine(page)
        hasher.combine(search)
    }
}

/// "Making it searchable: 40%" under a manual, with nothing shown once it is ready.
struct LearnManualIndexStatus: View {
    let state: LearnManualIndexCenter.State

    var body: some View {
        switch state {
        case .ready:
            EmptyView()
        case .waiting:
            Label("Waiting to be made searchable", systemImage: "clock")
                .font(.footnote).foregroundStyle(.secondary)
        case .building(let done, let total):
            ProgressView(value: Double(done), total: Double(max(total, 1))) {
                Text("Making it searchable: page \(done) of \(total)")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .accessibilityValue("\(Int(Double(done) / Double(max(total, 1)) * 100)) percent")
        case .stopped:
            Label("Not searchable yet. Touch and hold to make it searchable.", systemImage: "pause.circle")
                .font(.footnote).foregroundStyle(.secondary)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.footnote).foregroundStyle(Color.dsWarning)
        }
    }
}

/// A camera without a manual: the title to search for and the Add button.
struct LearnManualMissingRow: View {
    let item: LearnManualShelfItem
    let add: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.m) {
                IconTile(symbol: "book.closed", tint: .secondary, size: 36)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(item.cameraName).font(.body.weight(.medium))
                    Text(item.status).font(.dsSecondary).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            Text("On the \(item.maker) support site, search for \u{201C}\(item.officialTitle)\u{201D}. \(item.hint)")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Spacing.s) {
                Button(action: add) {
                    Label("Add", systemImage: "plus")
                }
                .buttonStyle(.ds(.tinted, fullWidth: false, compact: true))
                .accessibilityLabel("Add the \(item.shortName) manual")
                Button {
                    UIPasteboard.general.string = item.officialTitle
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy Title", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                .accessibilityLabel(copied ? "Title copied" : "Copy the title \(item.officialTitle)")
            }
        }
        .padding(.vertical, Spacing.xs)
    }
}

/// Before Files opens: why the app can't fetch the manual, and what to do.
struct LearnManualAddGuide: View {
    let shelf: [LearnManualShelfItem]
    let choose: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(LearnManualWording.why)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(LearnManualWording.several)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let missing = shelf.filter { $0.manual == nil }
                if !missing.isEmpty {
                    Section(header: Text("Titles to search for").sectionLabel()) {
                        ForEach(missing) { item in
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(item.officialTitle).font(.body.weight(.medium))
                                Text("\(item.maker), for the \(item.shortName)").font(.footnote).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                Section {
                    Button(action: choose) {
                        Label(LearnManualWording.choose, systemImage: "folder")
                            .frame(maxWidth: .infinity, minHeight: HitTarget.minimum)
                    }
                    .buttonStyle(.ds(.primary))
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }
            .navigationTitle(LearnManualWording.whyTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { CloseButton { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }
}

/// After adding: each file, what happened, and the camera it was matched to (change it here).
struct LearnManualAddResults: View {
    let model: LearnManualsModel
    let done: () -> Void
    @State private var cameraFor: LearnManual?

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.addResults ?? []) { result in
                    switch result.outcome {
                    case .added(let manual, let suggestion):
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Label {
                                Text(manual.title).font(.body.weight(.medium))
                            } icon: {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.dsSuccess)
                            }
                            Text("\(manual.pageCount == 1 ? "1 page" : "\(manual.pageCount.formatted()) pages") \u{00B7} \(LearnManualsModel.sizeText(manual.size))")
                                .font(.footnote).foregroundStyle(.secondary)
                            Text(suggestion == nil
                                 ? "The camera could not be told from its first pages. Choose it."
                                 : "Found to be for the \(manual.displayCamera). Change it if that's wrong.")
                                .font(.footnote).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button {
                                cameraFor = manual
                            } label: {
                                Label(manual.cameraName ?? "Choose Camera", systemImage: "camera")
                            }
                            .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                            .accessibilityLabel("Camera: \(manual.displayCamera). Change")
                        }
                        .padding(.vertical, Spacing.xs)
                    case .failed(let message):
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Label {
                                Text(result.fileName).font(.body.weight(.medium))
                            } icon: {
                                Image(systemName: "xmark.octagon.fill").foregroundStyle(Color.dsDanger)
                            }
                            Text(message).font(.footnote).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                        .padding(.vertical, Spacing.xs)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: done).fontWeight(.semibold)
                }
            }
            .sheet(item: $cameraFor) { manual in
                LearnManualCameraPicker(manual: manual, choices: model.cameraChoices()) { camera in
                    model.assign(manual, to: camera)
                    cameraFor = nil
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private var title: String {
        let results = model.addResults ?? []
        let added = results.filter { if case .added = $0.outcome { return true } else { return false } }.count
        if added == results.count { return added == 1 ? "1 Manual Added" : "\(added) Manuals Added" }
        return "\(added) of \(results.count) Added"
    }
}

/// "Which camera is this manual for?"
struct LearnManualCameraPicker: View {
    let manual: LearnManual
    let choices: [LearnCamera]
    let choose: (LearnCamera?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(choices) { camera in
                        row(camera.name, selected: manual.cameraKey == camera.key) { choose(camera) }
                    }
                    row("Not for one of these cameras", selected: manual.cameraKey == nil) { choose(nil) }
                } footer: {
                    Text("\u{201C}\(manual.title)\u{201D}")
                }
            }
            .navigationTitle("Which Camera?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor).fontWeight(.semibold)
                }
            }
            .frame(minHeight: HitTarget.minimum)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// "Look it up in the manual": a camera, a phrase (prefilled), and the best page in your own copy.
struct LearnManualLookUpField: View {
    let model: LearnManualsModel
    var initialPhrase: String?
    let open: (LearnManualPageMatch, String) -> Void
    @State private var cameraID = ""
    @State private var phrase = ""
    @State private var match: LearnManualPageMatch?
    @State private var looked = false

    private var cameras: [LearnManualShelfItem] { model.shelf.filter { $0.manual != nil } }

    /// Setting names from the camera's guide, to try with one tap.
    private var suggestions: [String] {
        guard let guide = CameraGuideLibrary.shared.guide(id: cameraID) else { return [] }
        return Self.suggestions(for: guide)
    }

    /// The guide's setting names that are worth looking up (not "Mode" or "ISO"), the most used first.
    static func suggestions(for guide: CameraGuide, limit: Int = 6) -> [String] {
        let plain: Set<String> = ["mode", "shutter", "aperture", "iso", "drive", "focus", "colour", "color"]
        var counts: [String: Int] = [:]
        var order: [String] = []
        for name in guide.requiredSettings + guide.situations.flatMap({ $0.settings.map(\.name) }) {
            guard !plain.contains(name.lowercased()), name.count <= 28 else { continue }
            if counts[name] == nil { order.append(name) }
            counts[name, default: 0] += 1
        }
        let required = Set(guide.requiredSettings)
        return Array(order.sorted { lhs, rhs in
            let l = (required.contains(lhs) ? 1000 : 0) + (counts[lhs] ?? 0)
            let r = (required.contains(rhs) ? 1000 : 0) + (counts[rhs] ?? 0)
            return l == r ? (order.firstIndex(of: lhs) ?? 0) < (order.firstIndex(of: rhs) ?? 0) : l > r
        }.prefix(limit))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if cameras.count > 1 {
                Picker("Camera", selection: $cameraID) {
                    ForEach(cameras) { item in Text(item.shortName).tag(item.id) }
                }
                .frame(minHeight: HitTarget.minimum)
            }
            HStack {
                Image(systemName: "text.magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("A setting or feature, such as Pro Capture", text: $phrase)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .frame(minHeight: HitTarget.minimum)
                    .accessibilityLabel("Look it up in the \(cameras.first { $0.id == cameraID }?.shortName ?? "") manual")
            }
            if !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.s) {
                        ForEach(suggestions, id: \.self) { name in
                            Button(name) { phrase = name }
                                .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                                .accessibilityHint("Looks up \(name)")
                        }
                    }
                }
            }
            if let match {
                Button {
                    open(match, phrase)
                } label: {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        HStack {
                            Text(match.exact ? "Best page: \(match.page + 1)" : "Closest page: \(match.page + 1)")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        if let snippet = match.snippet {
                            LearnSnippetText(snippet: snippet).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                        }
                        if !match.exact {
                            Text("The words are on this page, though not side by side.").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .frame(minHeight: HitTarget.minimum)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens the manual at this page")
            } else if looked, !phrase.trimmingCharacters(in: .whitespaces).isEmpty {
                Text("Not found in this manual. Try the name the camera's menu uses.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            if cameraID.isEmpty { cameraID = cameras.first?.id ?? "" }
            if phrase.isEmpty { phrase = initialPhrase ?? suggestions.first ?? "" }
        }
        .task(id: "\(cameraID)|\(phrase)|\(model.center.generation)") {
            let key = cameraID
            let text = phrase
            guard !key.isEmpty, !text.trimmingCharacters(in: .whitespaces).isEmpty else { match = nil; looked = false; return }
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            let found = await LearnManualLookup.pageAsync(cameraKey: key, phrase: text, library: model.library)
            guard !Task.isCancelled else { return }
            match = found
            looked = true
        }
    }
}
