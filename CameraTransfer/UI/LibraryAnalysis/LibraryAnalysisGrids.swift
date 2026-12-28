import SwiftUI

// The two grids of Library Analysis. Suggested Favorites: tap a photo to see it large; the heart marks it as a
// favorite in Photos; "Favorite These N" asks first and says how many. Slide Backgrounds: each photo shows a
// faint box where a title would go; tap for a preview with sample title text; Add to Album puts the chosen
// photos in "Slide Backgrounds" (made on first use). Nothing changes in Photos without a tap.

/// The year filter above both grids.
struct LAYearFilter: View {
    let years: [Int]
    @Binding var selection: Int?

    var body: some View {
        if years.count > 1 {
            Picker("Year", selection: $selection) {
                Text("All Years").tag(Int?.none)
                ForEach(years, id: \.self) { year in
                    Text(year == 0 ? "No Date" : String(year)).tag(Int?.some(year))
                }
            }
            .pickerStyle(.menu)
            .frame(minHeight: HitTarget.minimum)
        }
    }
}

private func gridColumns(width: CGFloat, minimum: CGFloat, accessibility: Bool) -> [GridItem] {
    let usable = max(1, min(width, Spacing.readableWidth * 1.4) - Spacing.screen * 2)
    let count = accessibility ? 1 : max(2, Int(usable / minimum))
    return Array(repeating: GridItem(.flexible(), spacing: Spacing.xs), count: count)
}

// MARK: - Suggested favorites

struct LASuggestedFavoritesView: View {
    @Bindable var model: LibraryAnalysisModel
    @State private var year: Int?
    @State private var preview: LASuggestion?
    @State private var confirmAll = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let items = model.visibleFavorites(year: year)
        let pending = items.filter { !model.favorited.contains($0.id) }
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Text(LASuggestionWording.favoritesHeadline(items.count, years: LASuggestions.years(items).count))
                        .font(.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Chosen by how well each photo scores, one per moment, spread across the years. Screenshots, documents and hidden photos are left out.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    LAYearFilter(years: LASuggestions.years(model.visibleFavorites(year: nil)), selection: $year)
                    if let message = model.message {
                        Banner(kind: .info, message: message, onDismiss: { model.message = nil })
                    }
                    LazyVGrid(columns: gridColumns(width: proxy.size.width, minimum: 110, accessibility: typeSize.isAccessibilitySize),
                              spacing: Spacing.xs) {
                        ForEach(items) { item in
                            favoriteTile(item)
                        }
                    }
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.vertical, Spacing.m)
                .dsReadableWidth()
            }
        }
        .background(Color.dsBackground)
        .navigationTitle(LASuggestionWording.favoritesTitle)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !pending.isEmpty {
                BottomActionBar {
                    Button(LASuggestionWording.favoriteThese(pending.count)) { confirmAll = true }
                        .buttonStyle(.dsPrimary)
                        .disabled(model.working != nil)
                }
            }
        }
        .confirmationDialog(LASuggestionWording.favoriteThese(pending.count) + "?", isPresented: $confirmAll, titleVisibility: .visible) {
            Button(LASuggestionWording.favoriteThese(pending.count)) {
                Task { await model.favorite(pending.map(\.id)) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Marks \(pending.count == 1 ? "this photo" : "these \(pending.count.formatted()) photos") as favorites in Photos. You can unfavorite them in Photos.")
        }
        .sheet(item: $preview) { item in
            LAPhotoPreview(item: item, model: model, kind: .favorite) { preview = nil }
        }
    }

    private func favoriteTile(_ item: LASuggestion) -> some View {
        let done = model.favorited.contains(item.id)
        return ZStack(alignment: .bottomTrailing) {
            Button { preview = item } label: {
                LAThumb(id: item.id, images: model.images, aspect: 1)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(LibraryAnalysisA11y.photo(item))
            .accessibilityHint("Shows it large")
            Button {
                Task { await model.favorite([item.id]) }
            } label: {
                Image(systemName: done ? "heart.fill" : "heart")
                    .font(.title3)
                    .foregroundStyle(done ? Color.dsAccent : .white)
                    .padding(Spacing.s)
                    .background(.black.opacity(0.45), in: Circle())
                    .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
            }
            .buttonStyle(.plain)
            .disabled(done || model.working != nil)
            .accessibilityLabel(done ? "Favorite" : "Mark as favorite")
        }
    }
}

// MARK: - Slide backgrounds

struct LASlideBackgroundsView: View {
    @Bindable var model: LibraryAnalysisModel
    @State private var year: Int?
    @State private var preview: LASuggestion?
    @State private var selection: Set<String> = []
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let items = model.visibleSlides(year: year)
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Text(LASuggestionWording.slidesHeadline(items.count))
                        .font(.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Landscape photos with a large calm area on one side for a title and the subject on the other. The box shows where text would go.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    LAYearFilter(years: LASuggestions.years(model.visibleSlides(year: nil)), selection: $year)
                    if let message = model.message {
                        Banner(kind: .info, message: message, onDismiss: { model.message = nil })
                    }
                    LazyVGrid(columns: gridColumns(width: proxy.size.width, minimum: 170, accessibility: typeSize.isAccessibilitySize),
                              spacing: Spacing.xs) {
                        ForEach(items) { item in
                            slideTile(item)
                        }
                    }
                }
                .padding(.horizontal, Spacing.screen)
                .padding(.vertical, Spacing.m)
                .dsReadableWidth()
            }
        }
        .background(Color.dsBackground)
        .navigationTitle(LASuggestionWording.slidesTitle)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            let chosen = selection.subtracting(model.addedToAlbum)
            if !chosen.isEmpty {
                BottomActionBar {
                    Button(LASuggestionWording.addToAlbum(chosen.count)) {
                        Task {
                            await model.addToSlideAlbum(Array(chosen))
                            selection = []
                        }
                    }
                    .buttonStyle(.dsPrimary)
                    .disabled(model.working != nil)
                }
            }
        }
        .sheet(item: $preview) { item in
            LAPhotoPreview(item: item, model: model, kind: .slide) { preview = nil }
        }
    }

    private func slideTile(_ item: LASuggestion) -> some View {
        let selected = selection.contains(item.id)
        let added = model.addedToAlbum.contains(item.id)
        return ZStack(alignment: .topTrailing) {
            Button { preview = item } label: {
                LAThumb(id: item.id, images: model.images, aspect: 16 / 10, side: 360)
                    .overlay { if let slide = item.slide { LATextAreaOverlay(measure: slide, faint: true) } }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.thumbnail, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(LibraryAnalysisA11y.slide(item))
            .accessibilityHint("Shows a preview with a sample title")
            Button {
                if selected { selection.remove(item.id) } else { selection.insert(item.id) }
            } label: {
                Image(systemName: added ? "checkmark.rectangle.stack.fill" : (selected ? "checkmark.circle.fill" : "circle"))
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, selected || added ? Color.dsAccent : Color.black.opacity(0.3))
                    .padding(Spacing.s)
                    .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
            }
            .buttonStyle(.plain)
            .disabled(added)
            .accessibilityLabel(added ? "In the album" : (selected ? "Selected" : "Select"))
            .accessibilityAddTraits(selected ? [.isSelected] : [])
        }
    }
}

/// The calm area: a faint box in the grid, sample title text in the preview.
struct LATextAreaOverlay: View {
    let measure: LASlideMeasure
    var faint = false
    var title = "Your Title Here"

    var body: some View {
        GeometryReader { proxy in
            let rect = area(in: proxy.size)
            let ink: Color = measure.tone == .dark ? .black : .white
            ZStack(alignment: .topLeading) {
                if faint {
                    RoundedRectangle(cornerRadius: Radius.inner, style: .continuous)
                        .strokeBorder(ink.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .background(ink.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.inner, style: .continuous))
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                } else {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(title)
                            .font(.system(size: max(14, rect.height * 0.16), weight: .bold))
                            .minimumScaleFactor(0.5)
                            .lineLimit(2)
                        Text("A subtitle goes here")
                            .font(.system(size: max(10, rect.height * 0.08)))
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                    }
                    .foregroundStyle(ink)
                    .padding(Spacing.m)
                    .frame(width: rect.width, height: rect.height, alignment: .leading)
                    .offset(x: rect.minX, y: rect.minY)
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// The calm band, inset a little from the edges.
    func area(in size: CGSize) -> CGRect {
        let fraction = CGFloat(min(0.7, max(0.3, measure.calmFraction)))
        let inset: CGFloat = 0.05
        switch measure.side {
        case .left:
            return CGRect(x: size.width * inset, y: size.height * 0.15, width: size.width * (fraction - inset * 1.5), height: size.height * 0.7)
        case .right:
            return CGRect(x: size.width * (1 - fraction + inset * 0.5), y: size.height * 0.15,
                          width: size.width * (fraction - inset * 1.5), height: size.height * 0.7)
        case .top:
            return CGRect(x: size.width * 0.1, y: size.height * inset, width: size.width * 0.8, height: size.height * (fraction - inset * 1.5))
        case .bottom:
            return CGRect(x: size.width * 0.1, y: size.height * (1 - fraction + inset * 0.5), width: size.width * 0.8,
                          height: size.height * (fraction - inset * 1.5))
        case .none:
            return .zero
        }
    }
}

/// One photo large: the favorite or album action and "Not This One".
struct LAPhotoPreview: View {
    let item: LASuggestion
    let model: LibraryAnalysisModel
    let kind: LASuggestionKind
    let close: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: Spacing.l) {
                Spacer(minLength: 0)
                let aspect = item.width > 0 && item.height > 0 ? CGFloat(item.width) / CGFloat(item.height) : 1.5
                LAThumb(id: item.id, images: model.images, aspect: aspect, side: 1200)
                    .overlay {
                        if kind == .slide, let slide = item.slide { LATextAreaOverlay(measure: slide) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.thumbnail, style: .continuous))
                if kind == .slide, let slide = item.slide {
                    Text(LASuggestionWording.textArea(slide))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                actions
            }
            .padding(Spacing.screen)
            .background(Color.dsPhotoBackdrop)
            .navigationTitle(item.year == 0 ? "Photo" : String(item.year))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) }
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: Spacing.s) {
            switch kind {
            case .favorite:
                let done = model.favorited.contains(item.id)
                Button {
                    Task { await model.favorite([item.id]) }
                } label: {
                    Label(done ? "Favorite" : "Mark as Favorite", systemImage: done ? "heart.fill" : "heart")
                }
                .buttonStyle(.dsPrimary)
                .disabled(done || model.working != nil)
            case .slide:
                let added = model.addedToAlbum.contains(item.id)
                Button {
                    Task { await model.addToSlideAlbum([item.id]) }
                } label: {
                    Label(added ? "In \u{201C}\(LASuggestionWording.albumTitle)\u{201D}" : "Add to \u{201C}\(LASuggestionWording.albumTitle)\u{201D}",
                          systemImage: added ? "checkmark" : "rectangle.stack.badge.plus")
                }
                .buttonStyle(.dsPrimary)
                .disabled(added || model.working != nil)
            }
            Button("Not This One") {
                model.dismiss(item.id, kind: kind)
                close()
            }
            .buttonStyle(.dsSecondary)
            .accessibilityHint("Hides this suggestion for good")
        }
    }
}

enum LibraryAnalysisA11y {
    static func photo(_ item: LASuggestion) -> String {
        item.year == 0 ? "Suggested photo" : "Suggested photo from \(item.year)"
    }

    static func slide(_ item: LASuggestion) -> String {
        var text = item.year == 0 ? "Slide background" : "Slide background from \(item.year)"
        if let slide = item.slide { text += ". " + LASuggestionWording.textArea(slide) }
        return text
    }
}
