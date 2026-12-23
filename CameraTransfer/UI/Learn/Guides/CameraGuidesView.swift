import SwiftUI

/// Camera Guides' wording, in one place.
enum CameraGuideWording {
    static let title = "Camera Guides"
    static let rowSubtitle = "Setups, tips and looks for your cameras"
    static let searchPrompt = "Search all guides"
    static let setUpHeader = "Set Up for…"
    static let quickStartHeader = "Set These First"
    static let tipsHeader = "Tips"
    static let looksHeader = "Looks"
    static let transferHeader = "Save and Load Settings"
    static let checklistHeader = "Checklist"
    static let sourcesHeader = "Sources"
    static let checkOnCamera = "Check on your camera"
    static let stepByStep = "Set Up Step by Step"
    static let doneNext = "Done, Next"
    static let finished = "All set"
    static let sourcesNote = "Tap a source to open it in Safari. The app itself never goes online."
    static let noWriting = "This app does not change settings on the camera. You set them on the camera, with these steps."
    static let empty = "No guides found in this version of the app."
    /// Shown at the top of every guide: how it was made, honestly.
    static let notChecked = "Written from the maker's manuals and published guides, not checked on a real camera. If a setting name doesn't match yours, go by your camera."

    /// "14 setups · 32 tips".
    static func counts(_ guide: CameraGuide) -> String {
        let setups = guide.situations.count == 1 ? "1 setup" : "\(guide.situations.count) setups"
        let tips = guide.tips.count == 1 ? "1 tip" : "\(guide.tips.count) tips"
        return "\(setups) · \(tips)"
    }

    /// VoiceOver label of a source: "Video: Channel: “Title” (YouTube video). Opens in Safari." for a link,
    /// the same without the last sentence for plain text.
    static func sourceLabel(_ source: CameraGuideSource, kind: Bool = false) -> String {
        let text = kind ? "\(source.kindLabel): \(source.citation)" : source.citation
        return source.link == nil ? text : "\(text). Opens in Safari."
    }

    /// "No results for “xyz”".
    static func noResults(_ query: String) -> String { "No results for \u{201C}\(query)\u{201D}" }
}

/// The row in Learn's home that opens the guides.
struct CameraGuidesRow: View {
    var body: some View {
        NavigationLink {
            CameraGuidesView()
        } label: {
            NavigationRowLabel(title: CameraGuideWording.title, subtitle: CameraGuideWording.rowSubtitle,
                               symbol: "book.pages", tint: .teal)
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.s)
                .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Where a search hit or a Learn tip leads.
enum CameraGuideRoute: Hashable {
    case guide(String)
    case situation(guide: String, situation: String)
    case item(guide: String, item: String)
}

/// Every guide, and search across them.
struct CameraGuidesView: View {
    let library: CameraGuideLibrary
    @State private var query: String
    @State private var route: CameraGuideRoute?

    init(library: CameraGuideLibrary = .shared, query: String = "") {
        self.library = library
        _query = State(initialValue: query)
    }

    var body: some View {
        CardScroll {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                guideRows
            } else {
                results
            }
        }
        .navigationTitle(CameraGuideWording.title)
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, prompt: CameraGuideWording.searchPrompt)
        .navigationDestination(item: $route) { route in
            CameraGuideDestination(library: library, route: route)
        }
    }

    @ViewBuilder
    private var guideRows: some View {
        if library.guides.isEmpty {
            Text(CameraGuideWording.empty).foregroundStyle(.secondary)
        }
        ForEach(library.guides) { guide in
            Button {
                route = .guide(guide.id)
            } label: {
                NavigationRowLabel(title: guide.camera, subtitle: CameraGuideWording.counts(guide),
                                   symbol: CameraGuideStyle.symbol(guide), tint: CameraGuideStyle.tint(guide))
                    .padding(.horizontal, Spacing.l)
                    .padding(.vertical, Spacing.s)
                    .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        Text(CameraGuideWording.sourcesNote)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var results: some View {
        let hits = CameraGuideSearch.search(query, in: library.guides)
        if hits.isEmpty {
            Text(CameraGuideWording.noResults(query)).foregroundStyle(.secondary)
        }
        ForEach(hits) { hit in
            Button {
                route = hit.kind == .situation ? .situation(guide: hit.guideID, situation: hit.itemID)
                    : .item(guide: hit.guideID, item: hit.itemID)
            } label: {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("\(hit.camera) · \(hit.kind.label)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(hit.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(hit.snippet)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Spacing.l)
                .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// Resolves a route to its screen.
struct CameraGuideDestination: View {
    let library: CameraGuideLibrary
    let route: CameraGuideRoute

    var body: some View {
        switch route {
        case .guide(let id):
            if let guide = library.guide(id: id) { CameraGuideView(guide: guide) }
        case .situation(let id, let situationID):
            if let guide = library.guide(id: id), let situation = guide.situation(situationID) {
                CameraGuideSituationView(guide: guide, situation: situation)
            }
        case .item(let id, let itemID):
            if let guide = library.guide(id: id) { CameraGuideView(guide: guide, focus: itemID) }
        }
    }
}

enum CameraGuideStyle {
    static func symbol(_ guide: CameraGuide) -> String {
        switch guide.family {
        case .omSystem: return "camera.aperture"
        case .ricohGR: return "camera"
        case .dji: return "video"
        case .sony: return "camera.metering.center.weighted"
        }
    }

    static func tint(_ guide: CameraGuide) -> Color {
        switch guide.family {
        case .omSystem: return .blue
        case .ricohGR: return .gray
        case .dji: return .orange
        case .sony: return .indigo
        }
    }
}
