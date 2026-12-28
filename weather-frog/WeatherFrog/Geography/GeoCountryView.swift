import AVFoundation
import SwiftUI

/// What the country page needs to know about its ten parts (specification 2.1, 2.2). Pure, so it can be tested.
enum GeoPartInfo {
    /// The ten parts, in this order, for every country.
    static let ids = ["where", "map", "land", "climate", "animals", "people", "landuse", "history", "flag", "words"]

    static let defaultTitles: [String: String] = [
        "where": "Where is it?", "map": "Map", "land": "Land and water", "climate": "Weather and climate",
        "animals": "Animals", "people": "People and places", "landuse": "How people use the land",
        "history": "A little history", "flag": "Flag", "words": "Words",
    ]

    static let symbols: [String: String] = [
        "where": "globe.americas.fill", "map": "map.fill", "land": "mountain.2.fill", "climate": "cloud.sun.rain.fill",
        "animals": "pawprint.fill", "people": "person.2.fill", "landuse": "leaf.fill", "history": "hourglass",
        "flag": "flag.fill", "words": "character.bubble.fill",
    ]

    /// The part's title: the country file's own when it has one, else the usual one.
    static func title(_ country: GeoCountry, _ part: String) -> String {
        let p = country.parts
        let own: String?
        switch part {
        case "where": own = p.where_?.title
        case "land": own = p.land?.title
        case "climate": own = p.climate?.title
        case "animals": own = p.animals?.title
        case "people": own = p.people?.title
        case "landuse": own = p.landuse?.title
        case "history": own = p.history?.title
        case "flag": own = p.flag?.title
        case "words": own = p.words?.title
        default: own = nil
        }
        if let own, !own.trimmingCharacters(in: .whitespaces).isEmpty { return own }
        return defaultTitles[part] ?? part
    }

    /// The facts of a part that show at this band (empty for parts without facts).
    static func facts(_ country: GeoCountry, _ part: String, band: GeoBand) -> [GeoFact] {
        let p = country.parts
        let all: [GeoFact]
        switch part {
        case "where": all = p.where_?.facts ?? []
        case "land": all = p.land?.facts ?? []
        case "climate": all = p.climate?.facts ?? []
        case "people": all = p.people?.facts ?? []
        case "landuse": all = p.landuse?.facts ?? []
        case "flag": all = p.flag?.facts ?? []
        default: all = []
        }
        return all.filter { $0.shows(band) && !$0.text.b1.isEmpty }
    }

    /// False when the country has nothing to show for this part at this band.
    static func available(_ country: GeoCountry, _ part: String, band: GeoBand) -> Bool {
        let p = country.parts
        switch part {
        case "where": return p.where_ != nil || !country.map.outline.isEmpty
        case "map": return !country.map.outline.isEmpty
        case "land": return !facts(country, part, band: band).isEmpty || !(p.land?.words ?? []).filter { $0.shows(band) }.isEmpty
        case "climate": return p.climate != nil && (p.climate?.liveAt != nil || !facts(country, part, band: band).isEmpty
                                                    || GeoClimateMath.usable(p.climate?.months))
        case "animals": return !(p.animals?.list ?? []).isEmpty
        case "people", "landuse": return !facts(country, part, band: band).isEmpty
                                      || (part == "landuse" && !country.journeys.filter { $0.shows(band) }.isEmpty)
        case "history": return !(p.history?.steps ?? []).isEmpty
        case "flag": return !(p.flag?.shapes ?? []).isEmpty
        case "words": return !(p.words?.languages ?? []).flatMap(\.items).isEmpty
        default: return false
        }
    }

    /// The parts shown on this country's page at this band, in order.
    static func shown(_ country: GeoCountry, band: GeoBand) -> [String] {
        ids.filter { available(country, $0, band: band) }
    }

    /// History steps for a band: b1 sees at most three, spread from first to last.
    static func historySteps(_ steps: [GeoHistoryStep], band: GeoBand) -> [GeoHistoryStep] {
        guard band == .b1, steps.count > 3 else { return steps }
        return [steps[0], steps[steps.count / 2], steps[steps.count - 1]]
    }

    /// The date line of a history step. b1: none. b2: "long ago" style ("About 120 years ago", from `year`, else the
    /// data's own words when they have no digits, else "Long ago"). b3 and b4: the data's `when`.
    static func when(_ step: GeoHistoryStep, band: GeoBand, thisYear: Int) -> String? {
        switch band {
        case .b1: return nil
        case .b2:
            if let year = step.year, year <= thisYear {
                let ago = thisYear - year
                if ago < 10 { return "A few years ago" }
                let rounded: Int
                if ago < 200 { rounded = Int((Double(ago) / 10).rounded()) * 10 }
                else { rounded = Int((Double(ago) / 100).rounded()) * 100 }
                return "About \(GeoCompareMath.grouped(rounded)) years ago"
            }
            if let w = step.when, !w.isEmpty, !w.contains(where: \.isNumber) { return w }
            return "Long ago"
        case .b3, .b4:
            return step.when.flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    /// Text marked with its language, so VoiceOver reads "Panamá" with a Spanish voice.
    static func marked(_ text: String, language: String?) -> AttributedString {
        var out = AttributedString(text)
        if let language, !language.isEmpty { out.languageIdentifier = language }
        return out
    }

    /// The English name of a language code: "es" -> "Spanish". Nil when unknown.
    static func languageName(_ code: String?) -> String? {
        guard let code, !code.isEmpty else { return nil }
        return Locale(identifier: "en").localizedString(forLanguageCode: code)
    }
}

/// The country page (2.1): header with the flag, the name (and its own-language name), "Easier words / More detail",
/// then the parts. b1 and b2: one part at a time with a big "Next" card. b3 and b4: a contents strip at the top and
/// every part down the page. Shows the passport-stamp moment when a stamp is newly collected (5.5).
struct GeoCountryView: View {
    let country: GeoCountry
    @EnvironmentObject private var store: GeoStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    @State private var hadStamp: Bool?
    @State private var stampDay: String?

    init(country: GeoCountry) {
        self.country = country
    }

    private var band: GeoBand { store.band ?? .b2 }
    private var parts: [String] { GeoPartInfo.shown(country, band: band) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if band <= .b2 {
                        oneAtATime(proxy)
                    } else {
                        contents(proxy)
                        LazyVStack(alignment: .leading, spacing: 18) {
                            ForEach(parts, id: \.self) { part in
                                GeoPartView(country: country, part: part).id(part)
                            }
                        }
                    }
                    GeoAdvancedSections(country: country)
                }
                .padding()
            }
        }
        .navigationTitle(country.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if hadStamp == nil { hadStamp = store.hasStamp(country.iso2) }
        }
        .onChange(of: store.stamps) { _, stamps in
            let has = store.hasStamp(country.iso2)
            if hadStamp == false, has {
                // Inside an animation, so the card fades in; the stamp itself lands with its own spring.
                withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .easeOut(duration: 0.25)) {
                    stampDay = stamps[country.iso2.lowercased()] ?? ""
                }
            }
            hadStamp = has
        }
        .overlay {
            if let day = stampDay {
                stampMoment(day)
                    // On the card itself: a transition on a view inside it would not play, because only the
                    // outermost view that comes and goes is transitioned.
                    .transition(.opacity)
            }
        }
        .sensoryFeedback(.success, trigger: stampDay) { old, new in old == nil && new != nil }
    }

    private var pageMotion: Animation? { GeoMotion.animation(GeoMotion.page, reduceMotion: reduceMotion) }

    /// Shows part `next` (b1 and b2) and brings its top into view: after "Next" at the bottom of a long part the
    /// child would otherwise land in the middle of the new one.
    private func show(_ next: Int, _ proxy: ScrollViewProxy) {
        withAnimation(pageMotion) {
            index = next
            proxy.scrollTo("geo-current-part", anchor: .top)
        }
    }

    // MARK: Header

    @ViewBuilder private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            if let flag = country.parts.flag, !flag.shapes.isEmpty {
                GeoFlagView(flag: flag).frame(width: 84)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(country.name).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                if let local = country.nameLocal, !local.isEmpty, local != country.name {
                    let lang = GeoPartInfo.languageName(country.nameLocalLang)
                    (Text(GeoPartInfo.marked(local, language: country.nameLocalLang)) + Text(lang.map { " (in \($0))" } ?? ""))
                        .font(.title3)
                }
            }
            Spacer(minLength: 0)
        }
        GeoBandButtons()
    }

    // MARK: b1 and b2

    @ViewBuilder private func oneAtATime(_ proxy: ScrollViewProxy) -> some View {
        if parts.isEmpty {
            Text("More about \(country.name) is coming.")
        } else {
            let i = min(max(index, 0), parts.count - 1)
            // One part at a time; the new part slides in from the side it comes from (a fade with Reduce Motion).
            // The ZStack keeps the old and new part on top of each other while they change, so nothing below jumps.
            ZStack(alignment: .topLeading) {
                GeoPartView(country: country, part: parts[i])
                    .id("part-\(parts[i])")
                    .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.asymmetric(
                        insertion: AnyTransition.opacity.combined(with: .offset(x: 28)),
                        removal: .opacity))
            }
            .id("geo-current-part")
            HStack(spacing: 12) {
                if i > 0 {
                    Button {
                        show(i - 1, proxy)
                    } label: {
                        Label("Back", systemImage: "chevron.left").frame(maxWidth: .infinity, minHeight: 56)
                    }
                    .buttonStyle(.bordered)
                }
                if i + 1 < parts.count {
                    Button {
                        show(i + 1, proxy)
                    } label: {
                        VStack(spacing: 2) {
                            Text("Next").font(.headline)
                            Text(GeoPartInfo.title(country, parts[i + 1])).font(.subheadline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 56)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("Next: \(GeoPartInfo.title(country, parts[i + 1]))")
                } else {
                    Button {
                        show(0, proxy)
                    } label: {
                        Label("Start again from the top", systemImage: "arrow.up").frame(maxWidth: .infinity, minHeight: 56)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    // MARK: b3 and b4

    private func contents(_ proxy: ScrollViewProxy) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(parts, id: \.self) { part in
                    let seen = (store.seen[country.iso2] ?? []).contains(part)
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut) { proxy.scrollTo(part, anchor: .top) }
                    } label: {
                        Label(GeoPartInfo.title(country, part), systemImage: seen ? "checkmark.circle.fill" : (GeoPartInfo.symbols[part] ?? "circle"))
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(seen ? "explored" : "")
                }
            }
        }
        .accessibilityLabel("Parts of this page")
    }

    // MARK: Stamp moment

    private func stampMoment(_ day: String) -> some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
                .accessibilityHidden(true)
            VStack(spacing: 14) {
                if let pic = country.stamp?.pic {
                    GeoPic(pic, size: 72)
                        .accessibilityHidden(true)
                }
                GeoStampView(country: country, day: day, size: 180)
                    .modifier(GeoStampLanding())
                if let line = country.stamp?.line?.text(band), !line.isEmpty {
                    Text(line).font(.title3.bold()).multilineTextAlignment(.center)
                }
                Text("The stamp is in your passport.").font(.subheadline)
                Button {
                    withAnimation(reduceMotion ? nil : .easeIn(duration: 0.2)) { stampDay = nil }
                } label: {
                    Text("Lovely").frame(minWidth: 160, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding(24)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
    }
}

/// The stamp coming down onto the passport page: from big and tilted to its place with a small bounce, then a soft
/// ring once. Plays once when the card appears; with Reduce Motion the stamp is simply there.
private struct GeoStampLanding: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var landed = false

    private var settled: Bool { reduceMotion || landed }

    func body(content: Content) -> some View {
        content
            .scaleEffect(settled ? 1 : 1.7)
            .rotationEffect(.degrees(settled ? 0 : -14))
            .opacity(settled ? 1 : 0)
            .background {
                if landed && !reduceMotion { GeoBurst(color: Color(red: 0.55, green: 0.12, blue: 0.20), lineWidth: 5) }
            }
            .onAppear {
                guard !landed else { return }
                if reduceMotion {
                    landed = true
                } else {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.55).delay(0.08)) { landed = true }
                }
            }
    }
}

/// One part of the country page, with its activity buttons and quiz button. It counts as explored when its end has
/// been reached on screen (2.3).
struct GeoPartView: View {
    let country: GeoCountry
    let part: String
    @EnvironmentObject private var store: GeoStore
    @Environment(AppModel.self) private var model
    @State private var historyIndex = 0
    @State private var openWord: String?
    @StateObject private var speaker = GeoPartSpeaker()

    init(country: GeoCountry, part: String) {
        self.country = country
        self.part = part
    }

    private var band: GeoBand { store.band ?? .b2 }
    private var title: String { GeoPartInfo.title(country, part) }
    private var facts: [GeoFact] { GeoPartInfo.facts(country, part, band: band) }

    var body: some View {
        GeoPanel(title, symbol: GeoPartInfo.symbols[part] ?? "circle") {
            VStack(alignment: .leading, spacing: 12) {
                if band == .b3, !facts.isEmpty {
                    GeoReadButton(id: "geo-\(country.iso2)-\(part)", text: facts.map { $0.text.text(band) }.joined(separator: " "))
                }
                content
                activities
                if part != "history" { endMarker }
            }
        }
        // A word still being said stops when its part goes away (Next, Back, or leaving the country).
        .onDisappear { speaker.stop() }
    }

    private var endMarker: some View {
        Color.clear.frame(height: 1)
            .accessibilityHidden(true)
            .onAppear { store.markSeen(part, in: country.iso2, need: country.stamp?.need ?? 5) }
    }

    @ViewBuilder private var content: some View {
        switch part {
        case "where": wherePart
        case "map": mapPart
        case "land": landPart
        case "climate": climatePart
        case "animals": animalsPart
        case "history": historyPart
        case "flag": flagPart
        case "words": wordsPart
        default: factList
        }
    }

    private var factList: some View {
        ForEach(facts) { fact in
            GeoFactCard(fact: fact, band: band)
        }
    }

    // MARK: Where

    @ViewBuilder private var wherePart: some View {
        if let locator = country.parts.where_?.locator {
            GeoLocatorView(locator: locator, continent: country.continent ?? locator.zoom)
                .frame(minHeight: 180)
        }
        factList
        if band >= .b2, let place = model.selectedPlace,
           let world = GeoLibrary.world, let entry = GeoLibrary.entry(country.iso2.uppercased(), in: world),
           place.latitude.isFinite {
            let km = GeoCompareMath.distanceKm(lat1: place.latitude, lon1: place.longitude, lat2: entry.lat, lon2: entry.lon)
            let deg = GeoCompareMath.bearing(lat1: place.latitude, lon1: place.longitude, lat2: entry.lat, lon2: entry.lon)
            Text("\(entry.capital ?? country.name) is \(GeoCompareMath.distanceWords(km: km, units: model.units)) \(GeoCompareMath.direction(deg)) of you.")
                .font(.headline)
        }
    }

    // MARK: Map

    @ViewBuilder private var mapPart: some View {
        GeoMapView(country: country, band: band, interactive: false)
            .frame(height: 220)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .accessibilityLabel("Map of \(country.name)")
        link("Explore the map", symbol: "hand.tap.fill") { GeoMapExplorerView(country: country) }
    }

    // MARK: Land and water

    @ViewBuilder private var landPart: some View {
        if !country.map.outline.isEmpty {
            GeoMapView(country: country, band: band, layers: .physical, interactive: false)
                .frame(height: 200)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel("Map of the land and water of \(country.name)")
        }
        factList
        let words = (country.parts.land?.words ?? []).filter { $0.shows(band) && !$0.word.isEmpty }
        if band >= .b2, !words.isEmpty {
            Text("Words to know").font(.headline)
            ForEach(words, id: \.word) { w in
                Button {
                    openWord = openWord == w.word ? nil : w.word
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(w.word)
                            .underline(true, pattern: .dot)
                            .font(.body.weight(.semibold))
                        if openWord == w.word || band >= .b4 {
                            Text(w.means).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(w.word)
                .accessibilityValue(openWord == w.word || band >= .b4 ? w.means : "")
                .accessibilityHint("Tap to hear what it means")
            }
        }
    }

    // MARK: Weather and climate

    @ViewBuilder private var climatePart: some View {
        GeoLiveWeatherCard(country: country)
        factList
        let seasons = country.parts.climate?.seasons ?? []
        if !seasons.isEmpty {
            ForEach(seasons, id: \.id) { s in
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.name).font(.headline)
                    HStack(spacing: 3) {
                        ForEach(1...12, id: \.self) { m in
                            Text(GeoClimateMath.monthLetters[m - 1])
                                .font(.caption2.weight(s.months.contains(m) ? .bold : .regular))
                                .frame(maxWidth: .infinity, minHeight: 22)
                                .background(s.months.contains(m) ? Color.accentColor.opacity(0.45) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(s.months.filter { (1...12).contains($0) }.map(GeoClimateMath.name).joined(separator: ", "))
                    if let t = s.text?.text(band), !t.isEmpty { Text(t).font(.subheadline) }
                }
            }
        }
        if let months = country.parts.climate?.months, GeoClimateMath.usable(months) {
            Text("Through the year").font(.headline)
            if months.check { Text("These numbers are still being checked.").font(.footnote.italic()) }
            GeoClimateChart(months: months, units: model.units, both: band >= .b4)
                .frame(height: 150)
                .allowsHitTesting(false)
            if band >= .b3 {
                link("Read the climate graph", symbol: "chart.bar.fill") { GeoClimateGraphView(country: country) }
            }
        }
    }

    // MARK: Animals

    @ViewBuilder private var animalsPart: some View {
        if let intro = country.parts.animals?.intro?.text(band), !intro.isEmpty {
            Text(intro).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(Array((country.parts.animals?.list ?? []).enumerated()), id: \.offset) { _, entry in
            let habitat = country.map.habitats.first { $0.id == entry.habitat }
            HStack(alignment: .top, spacing: 12) {
                GeoPic("animal:\(entry.animal):0", size: band == .b1 ? 88 : 64)
                VStack(alignment: .leading, spacing: 6) {
                    GeoAnimalButton(animalID: entry.animal)
                    if let habitat {
                        HStack(spacing: 6) {
                            if let land = habitat.landscape { GeoPic("land:\(land)", size: 36) }
                            Text(habitat.name).font(.subheadline)
                        }
                    }
                    if let t = entry.text?.text(band), !t.isEmpty {
                        Text(t).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: History

    @ViewBuilder private var historyPart: some View {
        let steps = GeoPartInfo.historySteps(country.parts.history?.steps ?? [], band: band)
        if !steps.isEmpty {
            let i = min(historyIndex, steps.count - 1)
            let step = steps[i]
            // The stepping stones.
            HStack(spacing: 8) {
                ForEach(steps.indices, id: \.self) { n in
                    Circle()
                        .fill(n <= i ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: n == i ? 18 : 12, height: n == i ? 18 : 12)
                    if n < steps.count - 1 {
                        Rectangle().fill(Color.secondary.opacity(0.3)).frame(height: 2)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(i + 1) of \(steps.count)")
            VStack(alignment: .leading, spacing: 6) {
                if let when = GeoPartInfo.when(step, band: band, thisYear: Calendar.current.component(.year, from: Date())) {
                    Text(when).font(.headline)
                }
                Text(step.text.text(band)).fixedSize(horizontal: false, vertical: true)
                if band <= .b2 {
                    GeoReadButton(id: "geo-\(country.iso2)-history-\(step.id)", text: step.text.text(band))
                }
            }
            .accessibilityElement(children: .contain)
            HStack(spacing: 12) {
                if i > 0 {
                    Button { historyIndex = i - 1 } label: {
                        Label("Back", systemImage: "chevron.left").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
                if i + 1 < steps.count {
                    Button { historyIndex = i + 1 } label: {
                        Label("Next step", systemImage: "chevron.right").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            if i == steps.count - 1 { endMarker }
        }
    }

    // MARK: Flag

    @ViewBuilder private var flagPart: some View {
        if let flag = country.parts.flag {
            GeoFlagView(flag: flag).frame(maxWidth: 260).frame(maxWidth: .infinity)
        }
        factList
    }

    // MARK: Words

    @ViewBuilder private var wordsPart: some View {
        ForEach(country.parts.words?.languages ?? [], id: \.code) { lang in
            VStack(alignment: .leading, spacing: 8) {
                Text(lang.name).font(.headline)
                ForEach(lang.items) { item in
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(GeoPartInfo.marked(item.t, language: lang.code)).font(.title3.bold())
                            Text(item.en).font(.subheadline)
                            if let say = item.say, !say.isEmpty {
                                Text("Say it: \(say)").font(.caption)
                            }
                        }
                        Spacer(minLength: 0)
                        if GeoPartSpeaker.canSpeak(lang.code) {
                            Button {
                                speaker.say(item.t, code: lang.code)
                            } label: {
                                Image(systemName: "speaker.wave.2.fill")
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("Say \(item.en) in \(lang.name)")
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                if lang.inLanguageAnimals {
                    link("Learn more \(lang.name) in Language Animals", symbol: "character.bubble.fill") {
                        GeoPartLanguageDoor(code: lang.code)
                    }
                }
            }
        }
    }

    // MARK: Activities and quiz (2.2)

    @ViewBuilder private var activities: some View {
        switch part {
        case "where":
            link("Which way? Compass game", symbol: "safari.fill") { GeoCompassView(country: country) }
            if (country.compare?.with ?? []).isEmpty == false || model.selectedPlace != nil {
                link("Bigger or smaller?", symbol: "square.on.square") { GeoCompareView(country: country) }
            }
        case "map":
            link("Find it", symbol: "magnifyingglass") { GeoFindItView(country: country) }
        case "animals":
            if !country.map.habitats.isEmpty {
                link("Help the animals find home", symbol: "house.fill") { GeoHabitatView(country: country) }
            }
        case "landuse":
            ForEach(country.journeys.filter { $0.shows(band) }) { journey in
                link(journey.title.isEmpty ? "Journey" : journey.title, symbol: "ferry.fill") {
                    GeoJourneyView(country: country, journey: journey)
                }
            }
        case "flag":
            if !GeoFlagDraw.paintable(country.parts.flag ?? GeoFlag()).isEmpty {
                link(band == .b4 ? "The flag's meaning, and painting it" : "Paint the flag", symbol: "paintbrush.fill") {
                    GeoFlagPainterView(country: country)
                }
            }
        default:
            EmptyView()
        }
        if !GeoQuiz.items(country, part: part, band: band).isEmpty {
            link("A gentle quiz", symbol: "questionmark.bubble.fill") { GeoQuizView(country: country, part: part) }
        }
    }

    private func link<D: View>(_ title: String, symbol: String, @ViewBuilder destination: @escaping () -> D) -> some View {
        NavigationLink {
            destination()
        } label: {
            Label(title, systemImage: symbol)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .padding(.horizontal, 12)
                .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Opens Language Animals with this language chosen. The choice is saved only when this screen is actually shown
/// (its body runs on presentation, before Language Animals reads the choice), never just because the button was
/// drawn.
private struct GeoPartLanguageDoor: View {
    let code: String

    var body: some View {
        let _ = LanguageWordsStore().setChosenLanguage(code)
        LanguageAnimalsView()
    }
}

/// Says a word in its own language with the device's voice, when the device has one. Nothing is sent or recorded.
@MainActor
final class GeoPartSpeaker: NSObject, ObservableObject {
    private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Language Animals' own file for a language it teaches (one small file, read once per code).
    private static var packs: [String: LanguagePack] = [:]
    /// Codes Language Animals does not teach.
    private static var notTaught: Set<String> = []

    private static func pack(_ code: String) -> LanguagePack? {
        if let kept = packs[code] { return kept }
        guard !notTaught.contains(code) else { return nil }
        guard let url = Bundle.main.url(forResource: "lang-\(code)", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let pack = LanguagePack.decode(data, code: code) else {
            notTaught.insert(code)
            return nil
        }
        packs[code] = pack
        return pack
    }

    static func voice(_ code: String) -> AVSpeechSynthesisVoice? {
        guard !code.isEmpty else { return nil }
        // The same voice Language Animals uses for this language (its file's list, e.g. "es-MX" before "es"), so a
        // word sounds the same in both places: "es" alone could pick a voice from Spain here and Mexico there.
        // A language it teaches with no voice on this device gets no button, as there.
        if let pack = pack(code) { return LangPlusContext.systemVoice(pack) }
        return SpeechCoach.voice(for: [code])
    }

    /// The voice is chosen fresh each time (a voice downloaded meanwhile is picked up), so this is only for
    /// showing or hiding a button.

    static func canSpeak(_ code: String) -> Bool { voice(code) != nil }

    func say(_ text: String, code: String) {
        guard let voice = Self.voice(code), !text.isEmpty else { return }
        // One voice at a time: "Read it to me" stops first, so the two never talk over each other.
        ReadAloud.shared.stop()
        synthesizer.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 0.85
        synthesizer.speak(u)
    }

    /// Stops the voice (safe when it is quiet).
    func stop() {
        guard synthesizer.isSpeaking else { return }
        synthesizer.stopSpeaking(at: .immediate)
    }

    /// When the word is said (or stopped), other sound comes back up: the session asked other apps to get quieter.
    fileprivate func finished() {
        guard !synthesizer.isSpeaking, ReadAloud.shared.reading == nil else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

extension GeoPartSpeaker: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finished() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finished() }
    }
}

/// A passport stamp drawn in code (2.1): the country's name around the rim, its picture in the middle, the day it
/// was collected underneath.
struct GeoStampView: View {
    let country: GeoCountry
    let day: String
    var size: CGFloat

    init(country: GeoCountry, day: String, size: CGFloat = 120) {
        self.country = country
        self.day = day
        self.size = size
    }

    private var rim: [Character] {
        Array((country.stamp?.title ?? country.name).uppercased())
    }

    var body: some View {
        let ink = Color(red: 0.55, green: 0.12, blue: 0.20)
        ZStack {
            Circle().stroke(ink, lineWidth: size * 0.035)
            Circle().stroke(ink, style: StrokeStyle(lineWidth: size * 0.015, dash: [size * 0.03, size * 0.02]))
                .padding(size * 0.2)
            // The name around the top of the rim.
            let chars = rim
            let spread = min(300.0, Double(chars.count) * 18)
            ForEach(chars.indices, id: \.self) { i in
                let step = chars.count > 1 ? spread / Double(chars.count - 1) : 0
                let angle = -spread / 2 + Double(i) * step
                Text(String(chars[i]))
                    .font(.system(size: size * 0.1, weight: .heavy, design: .rounded))
                    .foregroundStyle(ink)
                    .offset(y: -size * 0.39)
                    .rotationEffect(.degrees(angle))
            }
            VStack(spacing: size * 0.02) {
                GeoPic(country.stamp?.pic, size: size * 0.36)
                Text(day)
                    .font(.system(size: size * 0.075, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ink)
            }
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(-6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Passport stamp: \(country.stamp?.title ?? country.name), \(day)")
    }
}
