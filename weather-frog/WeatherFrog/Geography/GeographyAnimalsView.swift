import SwiftUI

// Geography Animals: the root of the sub-app (docs/geography-animals-spec.md 1.1 and 2.1).
// The age card (first time only), the World, each Continent, the small fact card for a country that has no page
// yet, and the Passport. The NavigationStack belongs to LearnView; this view pushes onto it.
// Every fact on these screens comes from geo-world.json; the code holds none.

/// Where the hub can go.
enum GeoRoute: Hashable {
    case continent(String)
    case country(String)
    case passport
}

/// A big button that opens a Geography screen. It carries the screen itself, as the Language Animals links do:
/// links that only carry a value did nothing on a phone, because this view is itself opened by a screen link.
struct GeoLink<Label: View>: View {
    let route: GeoRoute
    let label: Label
    @EnvironmentObject private var store: GeoStore
    @Environment(\.palette) private var palette

    init(_ route: GeoRoute, @ViewBuilder label: () -> Label) {
        self.route = route
        self.label = label()
    }

    var body: some View {
        NavigationLink {
            GeoDestination(route: route)
                .environmentObject(store)
                .environment(\.palette, palette)
                .background(palette.sheet.ignoresSafeArea())
                .toolbarColorScheme(.dark, for: .navigationBar)
        } label: {
            label
        }
    }
}

/// The screen a Geography route opens.
struct GeoDestination: View {
    let route: GeoRoute

    var body: some View {
        switch route {
        case .continent(let id):
            GeoContinentScreen(continent: id)
        case .country(let iso2):
            if let country = GeoLibrary.country(iso2) {
                GeoCountryView(country: country)
                    .navigationTitle(country.name)
                    .navigationBarTitleDisplayMode(.inline)
            } else {
                GeoMissingView()
            }
        case .passport:
            GeoPassportView()
        }
    }
}

struct GeographyAnimalsView: View {
    @StateObject private var store = GeoStore()
    @Environment(AppModel.self) private var model
    @State private var changingAge = false

    init() {}

    var body: some View {
        let palette = GeoLook.palette(model)
        Group {
            if store.band == nil || changingAge {
                GeoAgeCard(onChosen: { changingAge = false })
            } else {
                GeoWorldScreen(changeAge: { changingAge = true })
            }
        }
        .environmentObject(store)
        .environment(\.palette, palette)
        .background(palette.sheet.ignoresSafeArea())
        .navigationTitle("Geography Animals")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

}

// MARK: - The age card (1.1)

/// "How old are you?" One tap chooses and goes straight on. Nothing to type, no "Next".
struct GeoAgeCard: View {
    var onChosen: () -> Void
    @EnvironmentObject private var store: GeoStore
    @Environment(\.palette) private var palette

    static let title = "How old are you?"
    static let gradeTitle = "Or, what grade are you in?"
    static let footnote = "This helps the app choose the right words and maps for you. You can change it any time. It stays on this device."

    init(onChosen: @escaping () -> Void) {
        self.onChosen = onChosen
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 18) {
                        ages
                        grades
                    }
                    VStack(alignment: .leading, spacing: 18) {
                        ages
                        grades
                    }
                }
                pickButton(.older, wide: true)
                GeoAdvancedAgeChoices(onChosen: onChosen)
                Text(GeoAgeCard.footnote)
                    .font(.subheadline)
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .foregroundStyle(.white)
            .padding(16)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
    }

    private var ages: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(GeoAgeCard.title)
                .font(.title.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            grid(GeoPick.ages.map { GeoPick.age($0) })
        }
        .frame(minWidth: 300, alignment: .leading)
    }

    private var grades: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(GeoAgeCard.gradeTitle)
                .font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            grid(GeoPick.grades.map { GeoPick.grade($0) })
        }
        .frame(minWidth: 300, alignment: .leading)
    }

    private func grid(_ picks: [GeoPick]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 10)], spacing: 10) {
            ForEach(picks, id: \.label) { pick in
                pickButton(pick, wide: false)
            }
        }
    }

    private func pickButton(_ pick: GeoPick, wide: Bool) -> some View {
        let isOn = store.pick == pick
        return Button {
            store.choose(pick)
            onChosen()
        } label: {
            HStack(spacing: 6) {
                if isOn { Image(systemName: "checkmark.circle.fill") }
                Text(pick.label).font(.title2.weight(.bold))
            }
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(isOn ? Color.white.opacity(0.34) : Color.white.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(isOn ? 0.9 : 0.25), lineWidth: isOn ? 3 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: wide ? .infinity : nil)
        .accessibilityLabel(pick.spoken)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - World (2.1)

struct GeoWorldScreen: View {
    var changeAge: () -> Void
    @EnvironmentObject private var store: GeoStore
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var openContinent: String?
    @State private var ocean: String?
    @State private var confirmingReset = false

    init(changeAge: @escaping () -> Void) {
        self.changeAge = changeAge
    }

    private var band: GeoBand { store.band ?? .b2 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let world = GeoLibrary.world {
                    startHere(world)
                    map(world)
                    continents(world)
                    oceans(world)
                    passportButton
                    grownUps(world)
                } else {
                    GeoPanel("Not ready", symbol: "globe") {
                        Text("The world maps are not in the app yet. Look again after the next update.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        // A tap on the map opens a continent. This is the one screen here opened from code rather than by a link;
        // the continent list below opens the same screens with GeoLink, so the map is never the only way in.
        .navigationDestination(item: $openContinent) { id in
            GeoDestination(route: .continent(id))
                .environmentObject(store)
                .environment(\.palette, palette)
                .background(palette.sheet.ignoresSafeArea())
                .toolbarColorScheme(.dark, for: .navigationBar)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("The world")
                .font(.largeTitle.bold())
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 10) {
                Button(action: changeAge) {
                    Label("Change my age", systemImage: "person.crop.circle")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(Color.white.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .accessibilityHint(band.wordsLine)
                Spacer(minLength: 0)
            }
        }
    }

    /// "Start here: Panama" while only one country is ready.
    @ViewBuilder
    private func startHere(_ world: GeoWorld) -> some View {
        if world.ready.count == 1, let code = world.ready.first, let country = GeoLibrary.country(code) {
            GeoLink(.country(code)) {
                HStack(spacing: 14) {
                    if let flag = country.parts.flag, !flag.shapes.isEmpty {
                        GeoFlagView(flag: flag)
                            .frame(width: 84, height: 56)
                            .accessibilityHidden(true)
                    } else if let pic = country.stamp?.pic {
                        GeoPic(pic, size: 56)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Start here: \(country.name)")
                            .font(.title3.bold())
                        Text("Explore")
                            .font(.subheadline)
                            .foregroundStyle(palette.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.headline)
                }
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 72)
                .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Start here: \(country.name)")
            .accessibilityHint("Opens \(country.name)")
        }
    }

    @ViewBuilder
    private func map(_ world: GeoWorld) -> some View {
        if let shapes = GeoLibrary.shapes {
            let home = model.selectedPlace.map { GeoLonLat(lon: $0.longitude, lat: $0.latitude) }
            GeoWorldMapView(world: world, shapes: shapes, band: band, lit: openContinent, home: home) { id in
                // Oceans answer taps too; only a continent opens a screen.
                guard world.continents.contains(where: { $0.id == id }) else { return }
                if openContinent == id {
                    // Some iOS 17 versions keep the item after a swipe back. Setting the same value again would
                    // change nothing (no push), so clear it first and open on the next turn of the run loop.
                    openContinent = nil
                    DispatchQueue.main.async { openContinent = id }
                } else {
                    openContinent = id
                }
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(2, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            if home != nil {
                Text("The pin shows your place. It stays on this device.")
                    .font(.footnote)
                    .foregroundStyle(palette.secondary)
            }
        }
    }

    /// The continents as big buttons, largest first: the same things as the map, for everyone.
    private func continents(_ world: GeoWorld) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Continents")
                .font(.title2.bold())
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            ForEach(world.continents.sorted { $0.area > $1.area }, id: \.id) { continent in
                let count = GeoLibrary.countryCount(continent.id, in: world)
                GeoLink(.continent(continent.id)) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(continent.name).font(.title3.bold())
                            Text(GeoWorldScreen.countLine(count))
                                .font(.subheadline)
                                .foregroundStyle(palette.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.headline)
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// "54 countries", "1 country", "No countries".
    static func countLine(_ count: Int) -> String {
        switch count {
        case 0: return "No countries"
        case 1: return "1 country"
        default: return "\(count) countries"
        }
    }

    /// The five oceans. A tap shows a one-line card; from band 3 it gives the size.
    private func oceans(_ world: GeoWorld) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Oceans")
                .font(.title2.bold())
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(world.oceans, id: \.id) { item in
                    Button {
                        ocean = ocean == item.id ? nil : item.id
                    } label: {
                        Text(item.name)
                            .font(.headline)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(Color(red: 0.12, green: 0.36, blue: 0.62).opacity(ocean == item.id ? 1 : 0.7),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(ocean == item.id ? .isSelected : [])
                }
            }
            if let id = ocean, let item = world.oceans.first(where: { $0.id == id }) {
                let line = GeoWorldScreen.oceanLine(item, band: band, units: model.units)
                HStack(alignment: .top) {
                    Text(line).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if band <= .b2 { GeoReadButton(id: "geo-ocean-\(item.id)", text: line) }
                }
                .padding(12)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .foregroundStyle(.white)
            }
        }
    }

    /// "The Pacific Ocean." or, from band 3, "The Pacific Ocean covers about 165 million km²."
    static func oceanLine(_ ocean: GeoOcean, band: GeoBand, units: Units) -> String {
        let name = ocean.name.hasPrefix("The ") ? ocean.name : "The " + ocean.name
        guard band >= .b3, ocean.area > 0 else { return name + "." }
        return "\(name) covers \(GeoLibrary.area(ocean.area, units: units))."
    }

    private var passportButton: some View {
        GeoLink(.passport) {
            Label("My passport", systemImage: "book.closed.fill")
                .font(.title3.bold())
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the stamps you have collected")
    }

    /// For grown-ups: where the figures come from, and "Start again" (two taps; clears only Geography Animals).
    private func grownUps(_ world: GeoWorld) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("For grown-ups")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if let note = world.srcNote, !note.isEmpty {
                Text(note).font(.footnote).fixedSize(horizontal: false, vertical: true)
            }
            if let src = world.src, !src.isEmpty {
                Text(src).font(.footnote).fixedSize(horizontal: false, vertical: true)
            }
            Text("Geography Animals keeps the age or grade chosen, the parts explored and the stamps collected on this device only.")
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
            if confirmingReset {
                HStack(spacing: 10) {
                    Button("Yes, start again") {
                        store.reset()
                        confirmingReset = false
                    }
                    .frame(minHeight: 44)
                    Button("Keep everything") { confirmingReset = false }
                        .frame(minHeight: 44)
                }
                .font(.subheadline.weight(.semibold))
                Text("This clears the age, the parts explored and the stamps in Geography Animals. Nothing else changes.")
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Button("Start again") { confirmingReset = true }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
        }
        .foregroundStyle(palette.secondary)
        .tint(.white)
        .padding(.top, 12)
    }
}

// MARK: - Continent (2.1)

struct GeoContinentScreen: View {
    let continent: String
    @EnvironmentObject private var store: GeoStore
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var shown: GeoWorldEntry?

    init(continent: String) {
        self.continent = continent
    }

    private var band: GeoBand { store.band ?? .b2 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let world = GeoLibrary.world {
                    content(world)
                }
            }
            .padding(16)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(GeoLibrary.world.flatMap { GeoLibrary.continent(continent, in: $0)?.name } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $shown) { entry in
            GeoEntryCard(entry: entry)
                .environmentObject(store)
                .environment(model)
                .environment(\.palette, palette)
        }
    }

    @ViewBuilder
    private func content(_ world: GeoWorld) -> some View {
        let name = GeoLibrary.continent(continent, in: world)?.name ?? continent
        let groups = GeoLibrary.grouped(continent, in: world)
        let count = GeoLibrary.countryCount(continent, in: world)
        VStack(alignment: .leading, spacing: 4) {
            Text(name)
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Text(GeoWorldScreen.countLine(count))
                .font(.headline)
                .foregroundStyle(palette.secondary)
        }
        .foregroundStyle(.white)

        ForEach(Array(groups.subregions.enumerated()), id: \.offset) { _, group in
            section(group.0.name) {
                ForEach(group.1) { entry in row(entry, world: world) }
            }
        }
        let also = GeoLibrary.alsoPartly(continent, in: world)
        if !also.isEmpty {
            section("Also partly in \(name)") {
                ForEach(also) { entry in row(entry, world: world) }
            }
        }
        if !groups.territories.isEmpty {
            section("Territories") {
                ForEach(groups.territories) { entry in row(entry, world: world) }
            }
        }
        if !groups.others.isEmpty {
            section("Other places") {
                ForEach(groups.others) { entry in row(entry, world: world) }
            }
        }
    }

    private func section<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.title3.bold())
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            rows()
        }
    }

    @ViewBuilder
    private func row(_ entry: GeoWorldEntry, world: GeoWorld) -> some View {
        if GeoLibrary.isReady(entry.a2, in: world), let country = GeoLibrary.country(entry.a2) {
            // A ready country: a big tile with its flag drawn in code.
            GeoLink(.country(country.iso2)) {
                HStack(spacing: 14) {
                    if let flag = country.parts.flag, !flag.shapes.isEmpty {
                        GeoFlagView(flag: flag)
                            .frame(width: 78, height: 52)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name).font(.title3.bold())
                        Text("Explore").font(.subheadline).foregroundStyle(palette.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.headline)
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 76)
                .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(entry.name). Explore")
        } else {
            // Not ready yet: a plain row that opens a small card from geo-world.json. Never hidden.
            Button { shown = entry } label: {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name).font(.body.weight(.semibold))
                        if let line = GeoContinentScreen.subLine(entry, world: world, band: band) {
                            Text(line)
                                .font(.footnote)
                                .foregroundStyle(palette.secondary)
                                .lineLimit(band == .b1 ? 2 : nil)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: band != .b1)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "info.circle").font(.subheadline).opacity(0.7)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .accessibilityHint("Shows a short card about \(entry.name)")
        }
    }

    /// Under a territory: "Belongs with France."; under another place: its note.
    static func subLine(_ entry: GeoWorldEntry, world: GeoWorld, band: GeoBand) -> String? {
        if entry.status == "territory", let of = entry.of, let owner = GeoLibrary.entry(of, in: world) {
            return "Belongs with \(owner.name)."
        }
        if entry.status == "other", let note = entry.note, !note.isEmpty { return note }
        return nil
    }
}

// MARK: - The fact card for a country with no page yet (2.1)

struct GeoEntryCard: View {
    let entry: GeoWorldEntry
    @EnvironmentObject private var store: GeoStore
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    init(entry: GeoWorldEntry) {
        self.entry = entry
    }

    private var band: GeoBand { store.band ?? .b2 }

    var body: some View {
        let lines = GeoEntryCard.lines(entry, world: GeoLibrary.world, band: band, units: model.units)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(entry.name)
                        .font(.largeTitle.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if band <= .b2 {
                        GeoReadButton(id: "geo-entry-\(entry.a2)",
                                      text: ([entry.name] + lines.map { "\($0.label): \($0.value)" }).joined(separator: ". "))
                    }
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.label)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.secondary)
                            Text(line.value)
                                .lineLimit(band == .b1 && line.isNote ? 3 : nil)
                                .fixedSize(horizontal: false, vertical: !(band == .b1 && line.isNote))
                        }
                        .accessibilityElement(children: .combine)
                    }
                    // Territories and other places are not called countries (some are disputed).
                    Text(entry.isCountry ? "More about this country is coming." : "More about this place is coming.")
                        .font(.headline)
                        .padding(.top, 6)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(.white)
            }
            .background(palette.sheet.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
    }

    struct Line: Equatable {
        var label: String
        var value: String
        /// A note (on the capital, the languages or the place): read aloud in full for band 1.
        var isNote = false
    }

    /// The lines of the card, all from geo-world.json: capital (with its note), continent, languages (with their
    /// note), currency, area, population with its year, belongs with, note. Band 1 gets no area figure.
    static func lines(_ entry: GeoWorldEntry, world: GeoWorld?, band: GeoBand, units: Units) -> [Line] {
        var lines: [Line] = []
        if let capital = entry.capital, !capital.isEmpty {
            lines.append(Line(label: "Capital", value: capital))
        }
        if let note = entry.capitalNote, !note.isEmpty {
            lines.append(Line(label: "About the capital", value: note, isNote: true))
        }
        if let world, let continent = GeoLibrary.continent(entry.continent, in: world) {
            var value = continent.name
            let others = (entry.spans ?? []).filter { $0 != entry.continent }
                .compactMap { GeoLibrary.continent($0, in: world)?.name }
            if !others.isEmpty { value += " (also partly in \(others.joined(separator: " and ")))" }
            lines.append(Line(label: "Continent", value: value))
        }
        if !entry.languages.isEmpty {
            lines.append(Line(label: entry.languages.count == 1 ? "Language" : "Languages",
                              value: entry.languages.joined(separator: ", ")))
        }
        if let note = entry.languageNote, !note.isEmpty {
            lines.append(Line(label: "About the languages", value: note, isNote: true))
        }
        if let currency = entry.currency, !currency.name.isEmpty {
            lines.append(Line(label: "Money", value: currency.name))
        }
        if band >= .b2, entry.area > 0 {
            var value = GeoLibrary.area(entry.area, units: units)
            if band == .b4 {
                let other: Units = units == .imperial ? .metric : .imperial
                value += " (\(GeoLibrary.area(entry.area, units: other)))"
            }
            lines.append(Line(label: "Size", value: value))
        }
        if entry.pop > 0 {
            var value = GeoLibrary.about(Double(entry.pop)) + " people"
            // Band 1: no year (spec 1.4, numbers for the youngest are "about four million" at most).
            if entry.popYear > 0, band >= .b2 { value += " (\(entry.popYear))" }
            lines.append(Line(label: "People", value: value))
        }
        if entry.status == "territory", let of = entry.of, let world, let owner = GeoLibrary.entry(of, in: world) {
            lines.append(Line(label: "Belongs with", value: owner.name))
        }
        if let note = entry.note, !note.isEmpty {
            lines.append(Line(label: "Good to know", value: note, isNote: true))
        }
        return lines
    }
}

// MARK: - Passport (2.1)

/// Every stamp collected, newest first. No empty slots and no count against a target.
struct GeoPassportView: View {
    @EnvironmentObject private var store: GeoStore
    @Environment(\.palette) private var palette

    init() {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("My passport")
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                let list = store.stampList
                if list.isEmpty {
                    Text("Your stamps will be kept here. Explore a country to collect its stamp.")
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 16)], spacing: 16) {
                        ForEach(list, id: \.iso2) { stamp in
                            stampView(iso2: stamp.iso2, day: stamp.day)
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("My passport")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func stampView(iso2: String, day: String) -> some View {
        if let country = GeoLibrary.country(iso2) {
            GeoStampView(country: country, day: day, size: 140)
        } else {
            // A stamp for a country whose file is not in this version of the app: its name and the day.
            let name = GeoLibrary.world.flatMap { GeoLibrary.entry(iso2, in: $0)?.name } ?? iso2.uppercased()
            VStack(spacing: 4) {
                Text(name).font(.headline).multilineTextAlignment(.center)
                Text(day).font(.footnote)
            }
            .padding(12)
            .frame(width: 140, height: 140)
            .overlay(Circle().stroke(Color.white.opacity(0.8), style: StrokeStyle(lineWidth: 3, dash: [6, 4])))
            .foregroundStyle(.white)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Stamp: \(name), \(day)")
        }
    }
}

/// Shown only if a ready country's file cannot be read.
private struct GeoMissingView: View {
    var body: some View {
        Text("This country's page is not in the app yet. Look again after the next update.")
            .foregroundStyle(.white)
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
