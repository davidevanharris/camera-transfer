import SwiftUI
import UIKit

// Geography Animals: the animal-habitat matcher (spec 3.8, W8). The habitats in `map.habitats` across the top, each
// with its name and the app's landscape picture; the animals of `parts.animals.list` below as sprites. Tap an animal,
// then a habitat (or drag the animal onto it). The right home: the animal goes in and shows its special picture
// (sprite cell 4), with its band line. Another home: the animal peeks in, comes back, and its real home glows with a
// line naming it. Nothing is ever marked wrong and nothing is counted. Each animal's name opens its existing card.
// A marker on the map above shows where the habitat in focus is. When all are home: a group cheer on the stage.

/// The matcher's rules, free of views so they can be tested.
enum GeoHabitatMatch {
    static let allHomeLine = "Every animal is home."
    static let startLine = "Tap an animal, then tap its home."

    /// The habitats that can be shown.
    static func habitats(_ country: GeoCountry) -> [GeoHabitat] {
        country.map.habitats
    }

    /// The animals that take part: known to the app, with a habitat that is in the country file, each once.
    static func entries(_ country: GeoCountry, library: [Animal] = AnimalLibrary.all) -> [GeoAnimalEntry] {
        let homes = Set(country.map.habitats.map(\.id))
        var seen = Set<String>()
        var out: [GeoAnimalEntry] = []
        for entry in country.parts.animals?.list ?? [] {
            guard let habitat = entry.habitat, homes.contains(habitat), !seen.contains(entry.animal),
                  AnimalLibrary.animal(id: entry.animal, in: library) != nil else { continue }
            seen.insert(entry.animal)
            out.append(entry)
        }
        return out
    }

    static func isHome(_ entry: GeoAnimalEntry, _ habitatID: String) -> Bool {
        entry.habitat == habitatID
    }

    /// What is said when an animal peeked into another home: where it really lives. Never "wrong".
    static func peekLine(common: String, home: GeoHabitat) -> String {
        "The \(common) lives in this home: \(home.name)."
    }

    /// All the animals in `entries` are home.
    static func allHome(_ homed: Set<String>, of entries: [GeoAnimalEntry]) -> Bool {
        !entries.isEmpty && entries.allSatisfy { homed.contains($0.animal) }
    }
}

struct GeoHabitatView: View {
    let country: GeoCountry

    init(country: GeoCountry) {
        self.country = country
    }

    @EnvironmentObject private var store: GeoStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("calmScene") private var calm = false
    @AppStorage("animationSpeed") private var speed = 1.0

    @State private var selected: String?
    @State private var homed: Set<String> = []
    /// The habitat that glows (the real home after a peek, or the one tapped).
    @State private var glowing: String?
    /// The habitat shown on the map.
    @State private var focus: String?
    @State private var line: String = GeoHabitatMatch.startLine
    @State private var peeking: String?
    @State private var special: String?
    @State private var cardAnimal: Animal?
    @State private var cheer = 0
    @State private var finished = false

    private var band: GeoBand { store.band ?? .b2 }
    private var still: Bool { LangStageMotion.from(calm: calm, speed: speed, reduceMotion: reduceMotion) == .still }
    private var entries: [GeoAnimalEntry] { GeoHabitatMatch.entries(country) }
    private var habitats: [GeoHabitat] { GeoHabitatMatch.habitats(country) }
    private var partTitle: String { GeoQuiz.partTitle(country, "animals") }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if entries.isEmpty || habitats.isEmpty {
                    Text("The animals' homes are not ready yet.").font(.title3)
                } else {
                    map
                    habitatRow
                    message
                    animalGrid
                }
                Button("Back to \(partTitle)") { dismiss() }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
            }
            .padding()
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Animal homes")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            GeoRewardStage(animalIDs: entries.map(\.animal), cheer: cheer)
                .padding(.horizontal)
                .padding(.bottom, 6)
        }
        .sheet(item: $cardAnimal) { animal in
            LearnMoreView(animal: animal)
        }
    }

    // MARK: Pieces

    private var map: some View {
        let markers: [GeoMapMarker] = habitats.filter { $0.id == focus }.map {
            GeoMapMarker(id: "habitat-\($0.id)", at: $0.at, label: $0.name, pic: $0.landscape.map { "land:\($0)" })
        }
        return GeoMapView(country: country, band: band, markers: markers, interactive: false)
            .frame(height: 200)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityHidden(true)
    }

    private var habitatRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(habitats) { habitat in
                    habitatCard(habitat)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func habitatCard(_ habitat: GeoHabitat) -> some View {
        let lit = glowing == habitat.id
        let inside = entries.filter { homed.contains($0.animal) && $0.habitat == habitat.id }
        return Button { tapHabitat(habitat) } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .bottom) {
                    landscape(habitat.landscape)
                        .frame(width: 150, height: 100)
                        .clipped()
                    HStack(spacing: -10) {
                        ForEach(inside, id: \.animal) { entry in
                            if let animal = AnimalLibrary.animal(id: entry.animal) {
                                AnimalPicture(animal: animal, cell: special == entry.animal ? 4 : 0, size: 54)
                            }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(lit ? Color(hex: 0xE0A000) : Color.clear, lineWidth: 4))
                Text(habitat.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(width: 150)
            }
            .padding(6)
            .background(lit ? Color(hex: 0xFFE57A).opacity(0.45) : Color.secondary.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(habitatLabel(habitat, inside: inside))
        .accessibilityHint(selected != nil ? "Puts the animal here" : "Tells you about this home")
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first, entries.contains(where: { $0.animal == id }), !homed.contains(id) else { return false }
            selected = id
            tapHabitat(habitat)
            return true
        }
    }

    @ViewBuilder
    private func landscape(_ id: String?) -> some View {
        if let id, let image = SpriteStore.landscapeImage(id: id) {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            LinearGradient(colors: [Color(hex: 0x9FD8F5), Color(hex: 0x6FBF73)], startPoint: .top, endPoint: .bottom)
        }
    }

    private func habitatLabel(_ habitat: GeoHabitat, inside: [GeoAnimalEntry]) -> String {
        let names = inside.compactMap { AnimalLibrary.animal(id: $0.animal)?.common }
        var label = habitat.name
        if !names.isEmpty { label += ". Home to: " + names.joined(separator: ", ") }
        if glowing == habitat.id { label += ". This one is glowing." }
        return label
    }

    private var message: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(line).font(band <= .b2 ? .title3 : .body).fixedSize(horizontal: false, vertical: true)
            if band <= .b2 { GeoReadButton(id: "geo-habitat-line", text: line) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var animalGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 12)], spacing: 12) {
            ForEach(entries.filter { !homed.contains($0.animal) }, id: \.animal) { entry in
                if let animal = AnimalLibrary.animal(id: entry.animal) {
                    animalTile(entry, animal)
                }
            }
        }
    }

    private func animalTile(_ entry: GeoAnimalEntry, _ animal: Animal) -> some View {
        let picked = selected == entry.animal
        return VStack(spacing: 4) {
            Button { pick(entry, animal) } label: {
                AnimalPicture(animal: animal, cell: picked ? 1 : 0, size: 90)
                    .padding(6)
                    .background(picked ? Color(hex: 0xFFE57A).opacity(0.6) : Color.secondary.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(picked ? Color(hex: 0xE0A000) : Color.clear, lineWidth: 3))
                    .offset(y: peeking == entry.animal ? -40 : 0)
            }
            .buttonStyle(.plain)
            .draggable(entry.animal)
            .accessibilityLabel(animal.common)
            .accessibilityAddTraits(picked ? .isSelected : [])
            .accessibilityHint("Chooses this animal; then choose a home")
            // The name opens the animal's own card, as everywhere else in the app.
            Button { cardAnimal = animal } label: {
                Text(animal.common).font(.subheadline.weight(.semibold)).underline()
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the animal's card")
        }
    }

    // MARK: Taps

    private func pick(_ entry: GeoAnimalEntry, _ animal: Animal) {
        selected = entry.animal
        glowing = nil
        line = "Where does the \(animal.common) live? Tap its home."
        UIAccessibility.post(notification: .announcement, argument: line)
    }

    private func tapHabitat(_ habitat: GeoHabitat) {
        focus = habitat.id
        guard let id = selected, let entry = entries.first(where: { $0.animal == id }),
              let animal = AnimalLibrary.animal(id: id) else {
            // No animal chosen: tell the child about this home.
            glowing = habitat.id
            line = habitat.text?.text(band) ?? habitat.name
            if line.isEmpty { line = habitat.name }
            return
        }
        if GeoHabitatMatch.isHome(entry, habitat.id) {
            withAnimation(still ? nil : Animation.spring(duration: 0.5)) { _ = homed.insert(id) }
            selected = nil
            glowing = habitat.id
            special = id
            let said = entry.text?.text(band) ?? ""
            line = said.isEmpty ? "The \(animal.common) is home." : said
            if GeoHabitatMatch.allHome(homed, of: entries) && !finished {
                finished = true
                line += " " + GeoHabitatMatch.allHomeLine
                cheer = GeoReward.nextCheer(after: cheer, playing: .together)
                store.markSeen("animals", in: country.iso2, need: country.stamp?.need ?? 5)
            } else {
                cheer = GeoReward.nextCheer(after: cheer, playing: .special)
            }
            UIAccessibility.post(notification: .announcement, argument: line)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(GeoReward.specialSeconds))
                if special == id { special = nil }
            }
        } else {
            // A peek and back; then the real home glows.
            if !still {
                withAnimation(.easeOut(duration: 0.25)) { peeking = id }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(450))
                    withAnimation(.easeIn(duration: 0.25)) { peeking = nil }
                }
            }
            if let home = habitats.first(where: { $0.id == entry.habitat }) {
                glowing = home.id
                focus = home.id
                line = GeoHabitatMatch.peekLine(common: animal.common, home: home)
            }
            UIAccessibility.post(notification: .announcement, argument: line)
        }
    }
}
