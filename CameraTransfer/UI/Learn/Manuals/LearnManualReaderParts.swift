import SwiftUI
import PDFKit

// The reader's sheets: contents, search from the index, bookmarks; and the marked-up search snippet.

/// A snippet with its matches in bold on a soft highlight.
struct LearnSnippetText: View {
    let snippet: LearnManualSnippet

    var body: some View {
        Text(Self.attributed(snippet))
    }

    static func attributed(_ snippet: LearnManualSnippet) -> AttributedString {
        var text = AttributedString(snippet.text)
        let count = text.characters.count
        for range in snippet.highlights where range.lowerBound >= 0 && range.upperBound <= count && !range.isEmpty {
            let lower = text.characters.index(text.startIndex, offsetBy: range.lowerBound)
            let upper = text.characters.index(text.startIndex, offsetBy: range.upperBound)
            text[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
            text[lower..<upper].backgroundColor = Color.yellow.opacity(0.35)
        }
        return text
    }
}

/// The manual's table of contents: its own outline; without one, the headings found on its pages; without
/// those, the pages in groups of 20.
struct LearnManualContents: View {
    let document: PDFDocument?
    let meta: LearnManualIndexMeta?
    let current: Int
    let go: (Int) -> Void

    private struct Entry: Identifiable {
        var id: Int
        var title: String
        var depth: Int
        var page: Int
    }

    private enum Source { case outline, headings, ranges }

    private var built: (source: Source, entries: [Entry]) {
        if let document {
            let outline = LearnManualIndexStore.outline(of: document)
            if !outline.isEmpty {
                return (.outline, outline.enumerated().map { Entry(id: $0.offset, title: $0.element.title, depth: $0.element.depth, page: $0.element.page) })
            }
        }
        if let headings = meta?.headings, !headings.isEmpty {
            return (.headings, headings.enumerated().map { Entry(id: $0.offset, title: $0.element.title, depth: 0, page: $0.element.page) })
        }
        let count = document?.pageCount ?? meta?.pageCount ?? 0
        let ranges = stride(from: 0, to: count, by: 20).map { start in
            Entry(id: start, title: "Pages \(start + 1) to \(min(start + 20, count))", depth: 0, page: start)
        }
        return (.ranges, ranges)
    }

    var body: some View {
        let (source, list) = built
        List {
            switch source {
            case .outline:
                EmptyView()
            case .headings:
                Text("This manual has no contents list of its own. These are the headings found on its pages.")
                    .font(.footnote).foregroundStyle(.secondary)
            case .ranges:
                Text("This manual has no contents list. Use Search to find a setting, or jump to a part below.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(list) { entry in
                Button {
                    go(entry.page)
                } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(entry.title)
                            .font(entry.depth == 0 ? .body.weight(.semibold) : .body)
                            .foregroundStyle(.primary)
                            .padding(.leading, CGFloat(min(entry.depth, 4)) * Spacing.l)
                        Spacer(minLength: Spacing.s)
                        Text("\(entry.page + 1)").font(.footnote.monospaced()).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: HitTarget.minimum)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("\(entry.title), page \(entry.page + 1)")
            }
        }
        .navigationTitle("Contents")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Named bookmarks: tap to go, swipe to rename or remove.
struct LearnManualBookmarks: View {
    let manual: LearnManual
    let document: PDFDocument?
    let go: (Int) -> Void
    let rename: (Int) -> Void
    let remove: (Int) -> Void

    var body: some View {
        List {
            if manual.bookmarks.isEmpty {
                Text("No bookmarks yet. Tap the bookmark button on a page to add one, with a name if you like.")
                    .foregroundStyle(.secondary)
            }
            ForEach(manual.bookmarks, id: \.self) { index in
                Button {
                    go(index)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(manual.bookmarkTitle(index) ?? "Page \(index + 1)")
                                .foregroundStyle(.primary)
                            if manual.bookmarkTitle(index) != nil {
                                Text("Page \(index + 1)").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if let label = document?.page(at: index)?.label, label != "\(index + 1)" {
                            Text("Printed \(label)").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .frame(minHeight: HitTarget.minimum)
                    .contentShape(Rectangle())
                }
                .swipeActions {
                    Button(role: .destructive) { remove(index) } label: { Label("Remove", systemImage: "trash") }
                    Button { rename(index) } label: { Label("Rename", systemImage: "pencil") }
                }
                .contextMenu {
                    Button { rename(index) } label: { Label("Rename\u{2026}", systemImage: "pencil") }
                    Button(role: .destructive) { remove(index) } label: { Label("Remove Bookmark", systemImage: "trash") }
                }
                .accessibilityAction(named: "Rename") { rename(index) }
                .accessibilityAction(named: "Remove") { remove(index) }
            }
        }
        .navigationTitle("Bookmarks")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Search in one manual from its index (instant); while the index is being made, PDFKit's slower search.
struct LearnManualIndexedSearchView: View {
    let manual: LearnManual
    let library: LearnManualLibrary
    let initial: String
    let go: (Int, String) -> Void
    @State private var query = ""
    @State private var hits: [LearnManualHit] = []
    @State private var truncated = false
    @State private var searched = ""
    private let center = LearnManualIndexCenter.shared

    var body: some View {
        let state = center.state(of: manual, library: library)
        Group {
            if state == .ready {
                list
            } else {
                LearnManualSearchView(url: library.fileURL(of: manual), initial: initial) { page in go(page, "") }
                    .safeAreaInset(edge: .top) {
                        if let fraction = state.fraction {
                            ProgressView(value: fraction) {
                                Text("Making this manual searchable: search gets instant when it's done.")
                                    .font(.footnote)
                            }
                            .padding(.horizontal, Spacing.l)
                            .padding(.vertical, Spacing.s)
                            .background(.regularMaterial)
                        }
                    }
            }
        }
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var list: some View {
        List {
            let trimmed = query.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty && hits.isEmpty && searched == query {
                Text("No matches for \u{201C}\(trimmed)\u{201D}. Try one word, or the name the camera's menu uses.")
                    .foregroundStyle(.secondary)
            }
            if !hits.isEmpty {
                Section {
                    ForEach(hits) { hit in
                        Button {
                            go(hit.page, query)
                        } label: {
                            LearnManualHitRow(hit: hit)
                        }
                    }
                } header: {
                    Text(truncated ? "First \(hits.count) pages" : (hits.count == 1 ? "1 page" : "\(hits.count) pages")).sectionLabel()
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Look it up in the manual")
        .onAppear { if query.isEmpty { query = initial } }
        .task(id: query) {
            let term = query
            guard !term.trimmingCharacters(in: .whitespaces).isEmpty else {
                hits = []
                searched = term
                return
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            let store = library.indexStore
            let id = manual.id
            let found = await Task.detached(priority: .userInitiated) {
                LearnManualIndexSearch.search(term, in: id, store: store, limit: 300)
            }.value
            guard !Task.isCancelled else { return }
            hits = found.hits
            truncated = found.truncated
            searched = term
        }
    }
}

/// "Page 112 · 3 times" over the snippet.
struct LearnManualHitRow: View {
    let hit: LearnManualHit

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.xs) {
                Text("Page \(hit.page + 1)").font(.footnote.weight(.semibold))
                if hit.count > 1 {
                    Text("\u{00B7} \(hit.count == 1 ? "once" : "\(hit.count.formatted()) times") on this page").font(.footnote)
                }
            }
            .foregroundStyle(.secondary)
            LearnSnippetText(snippet: hit.snippet)
                .foregroundStyle(.primary)
                .lineLimit(4)
        }
        .frame(minHeight: HitTarget.minimum, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the manual at this page")
    }
}
