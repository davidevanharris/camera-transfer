import SwiftUI
import PDFKit
import UIKit

/// Reads a manual: continuous pages with pinch zoom, a page scrubber, contents (the PDF's own, or headings
/// found in it), instant search from the manual's index, named bookmarks, go to page, dark pages, and text
/// selection with Copy. Opens where you left off, at `startPage`, or with `search` ready ("Look it up in the
/// manual"). Links inside the manual work; links that would leave the app are ignored (this app never goes
/// online).
struct LearnManualReader: View {
    let manual: LearnManual
    let library: LearnManualLibrary
    var search: String?
    /// 0-based page to open at (instead of the last page read).
    var startPage: Int?

    @State private var document: PDFDocument?
    @State private var meta: LearnManualIndexMeta?
    @State private var page = 0
    @State private var target: Int?
    @State private var highlight: LearnPDFHighlight?
    @State private var current: LearnManual?
    @State private var sheet: Sheet?
    @State private var failed = false
    @State private var bookmarkPrompt: BookmarkPrompt?
    @State private var bookmarkName = ""
    @State private var showGoTo = false
    @State private var goToText = ""
    @State private var scrubbing: Double?
    @AppStorage("learn.manual.darkPages") private var darkPages = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isCompactHeight) private var compactHeight
    private let center = LearnManualIndexCenter.shared

    enum Sheet: String, Identifiable {
        case contents, search, pages, bookmarks
        var id: String { rawValue }
    }

    struct BookmarkPrompt: Identifiable {
        var page: Int
        var isRename: Bool
        var id: Int { page }
    }

    init(manual: LearnManual, library: LearnManualLibrary, search: String?, startPage: Int? = nil) {
        self.manual = manual
        self.library = library
        self.search = search
        self.startPage = startPage
    }

    private var live: LearnManual { current ?? manual }
    private var bookmarks: [Int] { live.bookmarks }
    private var isBookmarked: Bool { bookmarks.contains(page) }

    var body: some View {
        Group {
            if let document {
                LearnPDFView(document: document, page: $page, target: $target, highlight: $highlight,
                             darkPages: darkPages)
                    // Dark pages: white minus each colour (then hues turned back), so black text on white
                    // pages reads as light text on dark; photos keep roughly their hues.
                    .overlay {
                        if darkPages {
                            Color.white.blendMode(.difference).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .hueRotation(.degrees(darkPages ? 180 : 0))
                    .ignoresSafeArea(edges: .bottom)
                    .accessibilityLabel("Page \(page + 1) of \(document.pageCount)")
            } else if failed {
                EmptyStateView(symbol: "exclamationmark.triangle", title: "This manual can't be opened",
                               message: "The PDF may have been damaged. Remove it and add it again from Files.")
            } else {
                ProgressView("Opening the manual\u{2026}").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(manual.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) {
            if let document { scrubber(document) }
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
        .alert(bookmarkPrompt?.isRename == true ? "Rename Bookmark" : "Add Bookmark",
               isPresented: Binding(get: { bookmarkPrompt != nil }, set: { if !$0 { bookmarkPrompt = nil } }),
               presenting: bookmarkPrompt) { prompt in
            TextField("Name", text: $bookmarkName)
            Button(prompt.isRename ? "Rename" : "Add") {
                library.setBookmark(manual.id, page: prompt.page, title: bookmarkName)
                refresh()
            }
            Button("Cancel", role: .cancel) {}
        } message: { prompt in
            Text("Page \(prompt.page + 1). A name helps you find it again, such as the setting it explains.")
        }
        .alert("Go to Page", isPresented: $showGoTo) {
            TextField("Page number", text: $goToText)
                .keyboardType(.numberPad)
            Button("Go") { goToTyped() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("1 to \(document?.pageCount ?? 1). A page number printed in the manual works too.")
        }
        .task { await open() }
        .onChange(of: page) { _, newPage in
            library.setLastPage(manual.id, page: newPage)
        }
        .onChange(of: center.generation) { _, _ in
            meta = library.indexStore.meta(manual.id)
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { sheet = .search } label: { Label("Search", systemImage: "magnifyingglass") }
                .disabled(document == nil)
            Button { bookmarkTapped() } label: {
                Label(isBookmarked ? "Remove Bookmark" : "Add Bookmark", systemImage: isBookmarked ? "bookmark.fill" : "bookmark")
            }
            .disabled(document == nil)
            Menu {
                Button { sheet = .contents } label: { Label("Contents", systemImage: "list.bullet") }
                Button { sheet = .pages } label: { Label("Pages", systemImage: "square.grid.2x2") }
                Button { sheet = .bookmarks } label: { Label("Bookmarks", systemImage: "bookmark") }
                Button {
                    goToText = ""
                    showGoTo = true
                } label: { Label("Go to Page\u{2026}", systemImage: "arrow.right.doc.on.clipboard") }
                Divider()
                Toggle(isOn: $darkPages) { Label("Dark Pages", systemImage: "circle.lefthalf.filled") }
            } label: {
                Label("Go To", systemImage: "list.bullet.rectangle")
            }
            .disabled(document == nil)
        }
    }

    // MARK: Scrubber

    private func scrubber(_ document: PDFDocument) -> some View {
        let count = document.pageCount
        let shown = scrubbing.map { Int($0.rounded()) } ?? page
        // Phone landscape: the page line and the slider share one row, so the page keeps the height.
        let layout = compactHeight ? AnyLayout(HStackLayout(spacing: Spacing.m)) : AnyLayout(VStackLayout(spacing: Spacing.xxs))
        return layout {
            HStack {
                Text(pageText(shown, document: document))
                    .font(.footnote.monospaced().weight(.medium))
                if !compactHeight { Spacer() }
                if let bookmark = live.bookmarkTitle(shown) ?? (bookmarks.contains(shown) ? "Bookmarked" : nil) {
                    Label(bookmark, systemImage: "bookmark.fill")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .fixedSize(horizontal: compactHeight, vertical: false)
            if count > 1 {
                Slider(value: Binding(get: { scrubbing ?? Double(page) }, set: { scrubbing = $0 }),
                       in: 0...Double(count - 1), step: 1, onEditingChanged: { editing in
                    if !editing, let value = scrubbing {
                        target = Int(value.rounded())
                        scrubbing = nil
                    }
                })
                .frame(minHeight: HitTarget.minimum)
                .accessibilityLabel("Page")
                .accessibilityValue(pageText(shown, document: document))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: target = min(page + 1, count - 1)
                    case .decrement: target = max(page - 1, 0)
                    @unknown default: break
                    }
                }
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.xs)
        .background(.regularMaterial)
    }

    /// "Page 12 of 412" and, when the manual prints another number on it, "(printed 10)".
    private func pageText(_ index: Int, document: PDFDocument) -> String {
        var text = "Page \(index + 1) of \(document.pageCount)"
        if let label = document.page(at: index)?.label, !label.isEmpty, label != "\(index + 1)" {
            text += " (printed \(label))"
        }
        return text
    }

    // MARK: Actions

    private func open() async {
        guard document == nil else { return }
        let url = library.fileURL(of: manual)
        // Read, and web links taken out, off the main thread: a 400-page manual took seconds.
        let box = await Task.detached(priority: .userInitiated) { () -> LearnPDFBox? in
            guard let loaded = PDFDocument(url: url), loaded.pageCount > 0, !loaded.isLocked else { return nil }
            // Web links are taken out of the copy on screen (the file is not changed): nothing in a manual
            // can open a web page. Links to other pages of the manual stay.
            LearnPDFLinks.removeWebLinks(from: loaded)
            return LearnPDFBox(document: loaded)
        }.value
        guard document == nil else { return }
        guard let loaded = box?.document else {
            failed = true
            return
        }
        refresh()
        meta = library.indexStore.meta(manual.id)
        center.ensureIndexed([manual], library: library)
        let start = min(max(0, startPage ?? live.lastPage), loaded.pageCount - 1)
        document = loaded
        page = start
        target = start
        if let search, !search.isEmpty {
            if startPage != nil {
                highlight = LearnPDFHighlight(page: start, query: search)
            } else {
                sheet = .search
            }
        }
    }

    private func refresh() {
        current = library.manual(manual.id) ?? manual
    }

    private func bookmarkTapped() {
        if isBookmarked {
            library.removeBookmark(manual.id, page: page)
            refresh()
        } else {
            bookmarkName = suggestedBookmarkName(page)
            bookmarkPrompt = BookmarkPrompt(page: page, isRename: false)
        }
    }

    /// The contents entry the page is in, else the heading found on it.
    private func suggestedBookmarkName(_ index: Int) -> String {
        let outline = (meta?.outline.isEmpty == false ? meta?.outline : meta?.headings) ?? []
        return outline.last(where: { $0.page <= index })?.title ?? ""
    }

    private func goToTyped() {
        guard let document else { return }
        let typed = goToText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        // A printed page number (the page's label) first, then the page's position.
        if let labelled = (0..<document.pageCount).first(where: { document.page(at: $0)?.label == typed }) {
            target = labelled
        } else if let number = Int(typed) {
            target = min(max(number, 1), document.pageCount) - 1
        }
    }

    private func go(_ index: Int) {
        target = index
        sheet = nil
    }

    private func goToMatch(_ index: Int, query: String) {
        target = index
        highlight = LearnPDFHighlight(page: index, query: query)
        sheet = nil
    }

    @ViewBuilder
    private func sheetContent(_ which: Sheet) -> some View {
        switch which {
        case .contents:
            LearnManualContents(document: document, meta: meta, current: page, go: go)
        case .search:
            LearnManualIndexedSearchView(manual: manual, library: library, initial: search ?? "", go: goToMatch)
        case .pages:
            LearnManualPages(document: document, current: page, go: go)
        case .bookmarks:
            LearnManualBookmarks(manual: live, document: document, go: go, rename: { index in
                bookmarkName = live.bookmarkTitle(index) ?? ""
                sheet = nil
                presentAfterSheet { bookmarkPrompt = BookmarkPrompt(page: index, isRename: true) }
            }, remove: { index in
                library.removeBookmark(manual.id, page: index)
                refresh()
            })
        }
    }
}

/// A match to show on a page.
struct LearnPDFHighlight: Equatable {
    var page: Int
    var query: String
}

/// PDFKit's view. Reports the page on show; goes to `target` when it is set; marks `highlight`.
struct LearnPDFView: UIViewRepresentable {
    let document: PDFDocument
    @Binding var page: Int
    @Binding var target: Int?
    @Binding var highlight: LearnPDFHighlight?
    var darkPages = false

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PDFView {
        let view = LearnOfflinePDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.pageShadowsEnabled = true
        view.maxScaleFactor = 6
        view.delegate = context.coordinator
        view.document = document
        context.coordinator.observe(view)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.parent = self
        if view.document !== document { view.document = document }
        (view as? LearnOfflinePDFView)?.darkPages = darkPages
        if view.scaleFactorForSizeToFit > 0 { view.minScaleFactor = view.scaleFactorForSizeToFit * 0.9 }
        if let highlight, let pdfPage = document.page(at: highlight.page) {
            if let selection = LearnPDFFind.selection(of: highlight.query, on: pdfPage) {
                selection.color = UIColor.systemYellow.withAlphaComponent(0.6)
                view.highlightedSelections = [selection]
                view.go(to: selection)
            } else {
                view.highlightedSelections = nil
                view.go(to: pdfPage)
            }
            DispatchQueue.main.async {
                self.highlight = nil
                self.target = nil
            }
            return
        }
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

/// Finds a phrase on one page of the PDF, as PDFKit has its text, for marking it.
enum LearnPDFFind {
    /// The phrase on the page, ignoring case and accents; spaces in the phrase also match line breaks and
    /// a hyphen where a word was broken.
    static func selection(of query: String, on page: PDFPage) -> PDFSelection? {
        guard let text = page.string, !text.isEmpty else { return nil }
        let words = query.folding(options: [.diacriticInsensitive], locale: nil)
            .split(whereSeparator: { $0.isWhitespace || $0 == "-" }).map(String.init)
        guard !words.isEmpty else { return nil }
        let pattern = words.map { word in
            word.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "(?:-?\\s+|\u{00AD})?")
        }.joined(separator: "[\\s\\-\u{00AD}]+")
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let folded = text.folding(options: [.diacriticInsensitive], locale: nil)
        // Folding keeps lengths for the Latin letters of manuals; if it does not, use the text as it is.
        let haystack = (folded as NSString).length == (text as NSString).length ? folded : text
        guard let match = regex.firstMatch(in: haystack, range: NSRange(location: 0, length: (haystack as NSString).length)) else { return nil }
        return page.selection(for: match.range)
    }
}

/// PDFKit's view without the text-selection items that leave the app or go online (Look Up, Search Web,
/// Translate, Share, Speak): only Copy and Select All remain.
final class LearnOfflinePDFView: PDFView {
    static let allowedActions: Set<String> = ["copy:", "selectAll:"]

    /// Dark pages: the reader inverts the view's colours, so the margin around the pages is drawn light
    /// here to end up dark.
    var darkPages = false {
        didSet {
            guard darkPages != oldValue else { return }
            backgroundColor = darkPages ? UIColor(white: 0.88, alpha: 1) : .secondarySystemBackground
        }
    }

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

/// A document read off the main thread and handed over once (nothing else holds it).
struct LearnPDFBox: @unchecked Sendable {
    let document: PDFDocument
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
                                Text("\(index + 1)").font(.caption.monospaced()).foregroundStyle(.secondary)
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
