import SwiftUI

// Geography Animals: small shared views (spec 5.5, GeoUI.swift). Pictures are only the app's own animal
// drawings and landscapes, or an emoji; nothing is downloaded.

/// A <pic>: "animal:<animal id>:<cell 0-9>", "land:<landscape id>" or "emoji:<one emoji>". Hidden from
/// VoiceOver (the words beside it say what it is). An unknown or missing spec draws nothing.
struct GeoPic: View {
    let spec: String?
    let size: CGFloat

    init(_ spec: String?, size: CGFloat = 64) {
        self.spec = spec
        self.size = size
    }

    /// The kind and the rest: "animal:golden:4" -> ("animal", "golden:4").
    static func parse(_ spec: String?) -> (kind: String, value: String)? {
        guard let spec, let colon = spec.firstIndex(of: ":") else { return nil }
        let kind = String(spec[..<colon]), value = String(spec[spec.index(after: colon)...])
        guard !value.isEmpty, ["animal", "land", "emoji"].contains(kind) else { return nil }
        return (kind, value)
    }

    /// "golden:4" -> ("golden", 4); "golden" -> ("golden", 0).
    static func animalCell(_ value: String) -> (id: String, cell: Int) {
        if let colon = value.lastIndex(of: ":"), let cell = Int(value[value.index(after: colon)...]) {
            return (String(value[..<colon]), min(max(cell, 0), 9))
        }
        return (value, 0)
    }

    var body: some View {
        Group {
            if let parsed = GeoPic.parse(spec) {
                let value = parsed.value
                switch parsed.kind {
                case "animal":
                    let id = GeoPic.animalCell(value).id
                    if let image = SpriteStore.image(id: id, cell: GeoPic.animalCell(value).cell) {
                        Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
                            .frame(width: size, height: size)
                    } else {
                        Circle()
                            .fill(Color(hue: SpriteStore.placeholderHue(for: id), saturation: 0.45, brightness: 0.85))
                            .frame(width: size * 0.8, height: size * 0.8)
                            .frame(width: size, height: size)
                    }
                case "land":
                    if let image = SpriteStore.landscapeImage(id: value) {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: size * 1.5, height: size)
                            .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: size * 0.18, style: .continuous)
                            .fill(Color.green.opacity(0.35))
                            .frame(width: size * 1.5, height: size)
                    }
                default:
                    Text(value)
                        .font(.system(size: size * 0.7))
                        .frame(width: size, height: size)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// "Read it to me" for one piece of text, with the app's own voice button (UI/ReadItToMe.swift).
/// Shows nothing when the device has no English voice.
struct GeoReadButton: View {
    let id: String
    let text: String

    init(id: String, text: String) {
        self.id = id
        self.text = text
    }

    var body: some View {
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ReadItButton(id: id, parts: { [text] })
        }
    }
}

/// The look of the app's cards (UI/HomeView.swift `Card`).
struct GeoPanel<Content: View>: View {
    let title: String
    let symbol: String
    let content: Content

    init(_ title: String, symbol: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.content = content()
    }

    var body: some View {
        Card(title: title, symbol: symbol) { content }
    }
}

/// One fact in the band's words, with its picture, and "Read it to me" for bands 1 and 2.
/// The source stays in the data (`src`); it is not printed for the child.
struct GeoFactCard: View {
    let fact: GeoFact
    let band: GeoBand

    init(fact: GeoFact, band: GeoBand) {
        self.fact = fact
        self.band = band
    }

    var body: some View {
        let words = fact.text.text(band)
        if !words.isEmpty {
            HStack(alignment: .top, spacing: 12) {
                if GeoPic.parse(fact.pic) != nil {
                    GeoPic(fact.pic, size: band == .b1 ? 72 : 52)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(words)
                        .font(band == .b1 ? .title3 : .body)
                        .fixedSize(horizontal: false, vertical: true)
                    if band <= .b2 {
                        GeoReadButton(id: "geo-fact-\(fact.id)", text: words)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .foregroundStyle(.white)
        }
    }
}

/// One of the app's animals: its drawing and common name. Opens the animal's own card (Learn more) in a sheet.
struct GeoAnimalButton: View {
    let animalID: String
    @State private var showing = false

    init(animalID: String) {
        self.animalID = animalID
    }

    var body: some View {
        let animal = AnimalLibrary.animal(id: animalID)
        Button {
            showing = true
        } label: {
            HStack(spacing: 10) {
                GeoPic("animal:\(animalID):0", size: 52)
                Text(animal?.common ?? animalID)
                    .font(.headline)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).opacity(0.7)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .disabled(animal == nil)
        .accessibilityLabel(animal?.common ?? animalID)
        .accessibilityHint("Opens this animal's card")
        .sheet(isPresented: $showing) {
            if let animal { LearnMoreView(animal: animal) }
        }
    }
}

/// "Easier words" / "More detail": moves the age band one step (kept). It changes the band, not the recorded age.
struct GeoBandButtons: View {
    @EnvironmentObject private var store: GeoStore

    init() {}

    var body: some View {
        let band = store.band ?? .b2
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { buttons(band) }
            VStack(alignment: .leading, spacing: 8) { buttons(band) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(band.wordsLine)
    }

    @ViewBuilder
    private func buttons(_ band: GeoBand) -> some View {
        button("Easier words", symbol: "minus.circle", enabled: band > .b1) { store.nudge(-1) }
        button("More detail", symbol: "plus.circle", enabled: band < .b4) { store.nudge(1) }
    }

    private func button(_ title: String, symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Color.white.opacity(enabled ? 0.14 : 0.05), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(enabled ? 1 : 0.45))
        .disabled(!enabled)
    }
}

/// The colours behind Geography Animals: the same weather mood as the rest of the app.
enum GeoLook {
    @MainActor
    static func palette(_ model: AppModel) -> MoodPalette {
        guard let weather = model.selectedWeather else { return MoodPalette.make(.sunny, isDay: true) }
        return MoodPalette.make(FrogBrain.mood(for: weather, units: model.units), isDay: weather.current.condition.isDay)
    }
}
