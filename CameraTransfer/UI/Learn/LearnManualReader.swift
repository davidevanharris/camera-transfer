import SwiftUI
import PDFKit

/// Reads a manual: the PDF with contents, search, page thumbnails and bookmarks, opening where you left
/// off (or at the first match of `search`). Links inside the manual work; links that would leave the app
/// are ignored (this app never goes online).
struct LearnManualReader: View {
    let manual: LearnManual
    let library: LearnManualLibrary
    var search: String?

    @State private var document: PDFDocument?
    @State private var page = 0
    @State private var target: Int?
    @State private var bookmarks: [Int] = []
    @State private var sheet: Sheet?
    @State private var failed = false

    enum Sheet: String, Identifiable {
        case contents, search, pages, bookmarks
        var id: String { rawValue }
    }

    var body: some View {
        Group {
            if let document {
                LearnPDFView(document: document, page: $page, target: $target)
                    .ignoresSafeArea(edges: .bottom)
            } else if failed {
                EmptyStateView(symbol: "exclamationmark.triangle", title: "This manual can't be opened",
                               message: "The PDF may have been damaged. Remove it and add it again from Files.")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(manual.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { sheet = .search } label: { Label("Search", systemImage: "magnifyingglass") }
                Button { toggleBookmark() } label: {
                    Label(isBookmarked ? "Remove Bookmark" : "Add Bookmark", systemImage: isBookmarked ? "bookmark.fill" : "bookmark")
                }
                .disabled(document == nil)
                Menu {
                    Button { sheet = .contents } label: { Label("Contents", systemImage: "list.bullet") }
                        .disabled(document?.outlineRoot == nil)
                    Button { sheet = .pages } label: { Label("Pages", systemImage: "square.grid.2x2") }
                    Button { sheet = .bookmarks } label: { Label("Bookmarks", systemImage: "bookmark") }
                } label: {
                    Label("Go To", systemImage: "list.bullet.rectangle")
                }
                .disabled(document == nil)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let document {
                Text("Page \(page + 1) of \(document.pageCount)")
                    .font(.footnote.monospacedDigit())
                    .padding(.horizontal, Spacing.m)
                    .padding(.vertical, Spacing.xs)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, Spacing.s)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .sheet(item: $sheet) { which in
            NavigationStack {
                sheetContent(which)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { CloseButton { sheet = nil } }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .task {
            guard document == nil else { return }
            let url = library.fileURL(of: manual)
            guard let loaded = PDFDocument(url: url), loaded.pageCount > 0 else {
                failed = true
                return
            }
            // Web links are taken out of the copy on screen (the file is not changed): nothing in a manual
            // can open a web page. Links to other pages of the manual stay.
            LearnPDFLinks.removeWebLinks(from: loaded)
            bookmarks = library.manual(manual.id)?.bookmarks ?? manual.bookmarks
            let start = min(library.manual(manual.id)?.lastPage ?? manual.lastPage, loaded.pageCount - 1)
            document = loaded
            page = start
            target = start
            if search != nil { sheet = .search }
        }
        .onChange(of: page) { _, newPage in
            library.setLastPage(manual.id, page: newPage)
        }
    }

    private var isBookmarked: Bool { bookmarks.contains(page) }

    private func toggleBookmark() {
        library.toggleBookmark(manual.id, page: page)
        bookmarks = library.manual(manual.id)?.bookmarks ?? bookmarks
    }

    private func go(_ index: Int) {
        target = index
        sheet = nil
    }

    @ViewBuilder
    private func sheetContent(_ which: Sheet) -> some View {
        switch which {
        case .contents:
            LearnManualContents(document: document, go: go)
        case .search:
            LearnManualSearchView(url: library.fileURL(of: manual), initial: search ?? "", go: go)
        case .pages:
            LearnManualPages(document: document, current: page, go: go)
        case .bookmarks:
            List {
                if bookmarks.isEmpty {
                    Text("No bookmarks yet. Tap the bookmark button on a page to add one.")
                        .foregroundStyle(.secondary)
                }
                ForEach(bookmarks, id: \.self) { index in
                    Button {
                        go(index)
                    } label: {
                        HStack {
                            Text("Page \(index + 1)")
                            Spacer()
                            if let label = document?.page(at: index)?.label, label != "\(index + 1)" {
                                Text(label).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    for offset in offsets { library.toggleBookmark(manual.id, page: bookmarks[offset]) }
                    bookmarks = library.manual(manual.id)?.bookmarks ?? []
                }
            }
            .navigationTitle("Bookmarks")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// PDFKit's view. Reports the page on show; goes to `target` when it is set.
struct LearnPDFView: UIViewRepresentable {
    let document: PDFDocument
    @Binding var page: Int
    @Binding var target: Int?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PDFView {
        let view = LearnOfflinePDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.delegate = context.coordinator
        view.document = document
        context.coordinator.observe(view)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.parent = self
        if view.document !== document { view.document = document }
        if let target, let destination = document.page(at: target) {
            view.go(to: destination)
            DispatchQueue.main.async { self.target = nil }
        }
    }

    final class Coordinator: NSObject, PDFViewDelegate {
        var parent: LearnPDFView
        private var token: NSObjectProtocol?

        init(_ parent: LearnPDFView) {
            self.parent = parent
        }

        deinit {
            if let token { NotificationCenter.default.removeObserver(token) }
        }

        func observe(_ view: PDFView) {
            token = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self, weak view] _ in
                guard let self, let view, let current = view.currentPage, let document = view.document else { return }
                let index = document.index(for: current)
                MainActor.assumeIsolated {
                    if self.parent.page != index { self.parent.page = index }
                }
            }
        }

        /// Links to other pages of the manual work as usual (PDFKit handles them before asking); a link to
        /// a web address is ignored, so nothing opens outside the app.
        func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
            // Deliberately empty: PDFKit's default here opens the address outside the app.
        }
    }
}

/// PDFKit's view without the text-selection items that leave the app or go online (Look Up, Search Web,
/// Translate, Share, Speak): only Copy and Select All remain.
final class LearnOfflinePDFView: PDFView {
    static let allowedActions: Set<String> = ["copy:", "selectAll:"]

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        guard Self.allowedActions.contains(NSStringFromSelector(action)) else { return false }
        return super.canPerformAction(action, withSender: sender)
    }

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        for menu: UIMenu.Identifier in [.lookup, .learn, .share, .speech, .replace, .spelling] {
            builder.remove(menu: menu)
        }
    }
}

/// Web links in a manual on screen.
enum LearnPDFLinks {
    /// Removes every link annotation that points outside the document (a URL action or a URL), and returns how
    /// many were removed. Links to pages of the same document are kept.
    @discardableResult
    static func removeWebLinks(from document: PDFDocument) -> Int {
        var removed = 0
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for annotation in page.annotations where annotation.url != nil || annotation.action is PDFActionURL {
                page.removeAnnotation(annotation)
                removed += 1
            }
        }
        return removed
    }
}

/// The manual's table of contents (its outline), as one indented list.
struct LearnManualContents: View {
    let document: PDFDocument?
    let go: (Int) -> Void

    private struct Entry: Identifiable {
        var id: Int
        var title: String
        var depth: Int
        var page: Int?
    }

    private var entries: [Entry] {
        guard let document, let root = document.outlineRoot else { return [] }
        var result: [Entry] = []
        func walk(_ node: PDFOutline, depth: Int) {
            for index in 0..<node.numberOfChildren {
                guard let child = node.child(at: index) else { continue }
                let page = child.destination?.page.map { document.index(for: $0) }
                result.append(Entry(id: result.count, title: child.label ?? "Untitled", depth: depth, page: page))
                if result.count < 2000 { walk(child, depth: depth + 1) }
            }
        }
        walk(root, depth: 0)
        return result
    }

    var body: some View {
        let list = entries
        List {
            if list.isEmpty {
                Text("This manual has no table of contents. Use Search or Pages instead.")
                    .foregroundStyle(.secondary)
            }
            ForEach(list) { entry in
                Button {
                    if let page = entry.page { go(page) }
                } label: {
                    HStack {
                        Text(entry.title)
                            .font(entry.depth == 0 ? .body.weight(.semibold) : .body)
                            .foregroundStyle(.primary)
                            .padding(.leading, CGFloat(min(entry.depth, 4)) * Spacing.l)
                        Spacer()
                        if let page = entry.page {
                            Text("\(page + 1)").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(entry.page == nil)
            }
        }
        .navigationTitle("Contents")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Full-text search, run off the main thread on its own copy of the PDF.
struct LearnManualSearchView: View {
    let url: URL
    let initial: String
    let go: (Int) -> Void
    @State private var query = ""
    @State private var hits: [LearnManualSearch.Hit] = []
    @State private var searching = false

    var body: some View {
        List {
            if searching {
                HStack { ProgressView(); Text("Searching…").foregroundStyle(.secondary) }
            } else if !query.trimmingCharacters(in: .whitespaces).isEmpty && hits.isEmpty {
                Text("No matches for \u{201C}\(query)\u{201D}.").foregroundStyle(.secondary)
            }
            ForEach(hits) { hit in
                Button {
                    go(hit.page)
                } label: {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Page \(hit.page + 1)").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        Text(hit.snippet).foregroundStyle(.primary).lineLimit(3)
                    }
                }
            }
            if hits.count >= 200 {
                Text("Showing the first 200 matches.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search this manual")
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if query.isEmpty { query = initial } }
        .task(id: query) {
            let term = query
            guard !term.trimmingCharacters(in: .whitespaces).isEmpty else {
                hits = []
                return
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            searching = true
            let url = url
            let found = await Task.detached(priority: .userInitiated) { () -> [LearnManualSearch.Hit] in
                guard let document = PDFDocument(url: url) else { return [] }
                return LearnManualSearch.search(document, for: term)
            }.value
            guard !Task.isCancelled else { return }
            hits = found
            searching = false
        }
    }
}

/// Page thumbnails in a grid.
struct LearnManualPages: View {
    let document: PDFDocument?
    let current: Int
    let go: (Int) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: Spacing.m)], spacing: Spacing.m) {
                    ForEach(0..<(document?.pageCount ?? 0), id: \.self) { index in
                        Button {
                            go(index)
                        } label: {
                            VStack(spacing: Spacing.xxs) {
                                LearnPageThumbnail(document: document, index: index)
                                    .frame(height: 130)
                                    .overlay(RoundedRectangle(cornerRadius: Radius.thumbnail)
                                        .strokeBorder(index == current ? Color.accentColor : Color.dsSeparator, lineWidth: index == current ? 3 : 1))
                                Text("\(index + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Page \(index + 1)")
                        .id(index)
                    }
                }
                .padding(Spacing.l)
            }
            .onAppear { proxy.scrollTo(current, anchor: .center) }
        }
        .navigationTitle("Pages")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LearnPageThumbnail: View {
    let document: PDFDocument?
    let index: Int
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.white
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            }
        }
        .task(id: index) {
            guard image == nil, let page = document?.page(at: index) else { return }
            image = page.thumbnail(of: CGSize(width: 200, height: 260), for: .cropBox)
        }
    }
}
