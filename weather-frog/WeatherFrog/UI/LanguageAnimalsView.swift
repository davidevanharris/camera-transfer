import SwiftUI
import AVFoundation
import UIKit

/// Says a word out loud, slowly, with a voice of the language being learned. Nothing leaves the device.
final class LanguageSpeaker {
    private let synthesizer = AVSpeechSynthesizer()
    /// The voice for a language, or nil when the device has none (the speaker buttons are then hidden).
    /// It is the same voice the lessons, stories and speaking practice use.
    static func voice(for pack: LanguagePack) -> AVSpeechSynthesisVoice? {
        LangPlusContext.systemVoice(pack)
    }

    func say(_ text: String, voice: AVSpeechSynthesisVoice) {
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: LanguagePack.speakable(text))
        utterance.voice = voice
        // The same unhurried speed as the lessons.
        utterance.rate = LangVoice.normalRate
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}

/// Gets Language Animals ready before it is opened: reads the language files and finds the chosen language's
/// voice away from the main thread, once. Both are slow the first time, and used to make the screen wait.
/// Nothing here speaks, listens or leaves the device.
enum LanguageWarmUp {
    private static let lock = NSLock()
    private static var started = false

    static func start() {
        lock.lock()
        let first = !started
        started = true
        lock.unlock()
        guard first else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            // Read once and kept (LanguageLibrary); the screen waits for this same read if it opens first.
            let packs = LanguageLibrary.packs
            if let pack = LanguageLibrary.pack(code: LanguageWordsStore().chosenLanguage, in: packs) {
                _ = LanguageSpeaker.voice(for: pack)
            }
        }
    }
}

/// The four parts of Language Animals.
enum LanguageSection: String, CaseIterable, Identifiable {
    case today, words, match, mine

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Today"
        case .words: return "Word cards"
        case .match: return "Match it"
        case .mine: return "My words"
        }
    }

    var symbol: String {
        switch self {
        case .today: return "sun.max.fill"
        case .words: return "square.grid.2x2.fill"
        case .match: return "questionmark.circle.fill"
        case .mine: return "star.fill"
        }
    }
}

/// Language Animals: today's weather and animals in another language, word cards, a gentle matching game
/// and the child's own collection of words.
struct LanguageAnimalsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var code = ""
    /// The "which words do you know" game is up (LangLevel.swift).
    @State private var gameOnScreen = false
    @State private var section: LanguageSection = .today
    /// Saved ids of the words heard or turned over in the chosen language.
    @State private var learned: [String] = []
    @State private var voice: AVSpeechSynthesisVoice?
    @State private var speaker = LanguageSpeaker()
    /// Read once and kept. Asked for when the screen is drawn, not when it is made: the screen is made as soon
    /// as the Learn page shows its door to it, and reading 23 language files there held that page up.
    private var packs: [LanguagePack] { LanguageLibrary.packs }
    private let store = LanguageWordsStore()

    init() {
        LanguageWarmUp.start()
    }

    private var mood: FrogMood? {
        guard let weather = model.selectedWeather else { return nil }
        return FrogBrain.mood(for: weather, units: model.units)
    }

    private var palette: MoodPalette {
        guard let weather = model.selectedWeather else { return MoodPalette.make(.sunny, isDay: true) }
        return MoodPalette.make(FrogBrain.mood(for: weather, units: model.units), isDay: weather.current.condition.isDay)
    }

    private var wide: Bool { sizeClass == .regular }

    var body: some View {
        let palette = self.palette
        let pack = LanguageLibrary.pack(code: code.isEmpty ? store.chosenLanguage : code, in: packs)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // The starting game has the screen to itself: no title or language list above it.
                if !gameOnScreen {
                    Text("Language Animals")
                        .font(.largeTitle.bold())
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                if let pack = pack {
                    if !gameOnScreen {
                        chooser(selected: pack, palette: palette)
                    }
                    // "How much do you know?" (LangLevel.swift): asked once for each language, before anything else.
                    LangLevelGate(pack: pack) {
                    // Said plainly until speakers of the language have read the words (nothing once they have).
                    LanguageNotCheckedLine(pack: pack)
                    sectionButtons(palette: palette)
                    content(pack: pack)
                        // A new language starts each part afresh.
                        .id(pack.code)
                    // Language Animals "plus": the feature tiles (nothing is shown until features are registered).
                    LangPlusHubHost(pack: pack)
                    }
                } else {
                    Card(title: "Coming soon", symbol: "globe") {
                        Text("The words are not in the app yet. Look again after the next update.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .onPreferenceChange(LangLevelGameOnScreenKey.self) { gameOnScreen = $0 }
        .background(palette.sheet.ignoresSafeArea())
        .environment(\.palette, palette)
        .onAppear { load(pack) }
        .onDisappear { speaker.stop() }
    }

    @ViewBuilder
    private func content(pack: LanguagePack) -> some View {
        let canSpeak = voice != nil
        switch section {
        case .today:
            LanguageTodaySection(pack: pack, mood: mood, animals: todaysAnimals, learned: learned,
                                 canSpeak: canSpeak, hear: hear)
        case .words:
            LanguageWordsSection(pack: pack, canSpeak: canSpeak, wide: wide, hear: hear, learn: learn)
        case .match:
            LanguageMatchSection(pack: pack, canSpeak: canSpeak, hear: hear, mood: mood?.rawValue ?? "sunny", night: !(model.selectedWeather?.current.condition.isDay ?? true))
        case .mine:
            LanguageMyWordsSection(pack: pack, learned: learned, canSpeak: canSpeak, wide: wide, hear: hear)
        }
    }

    private var todaysAnimals: [Animal] {
        DailyScene.animals(day: DailyScene.dayNumber(for: Date()))
    }

    // MARK: Choosing

    /// The languages in the order of lang-index.json (by number of speakers). With many of them they stand in two
    /// rows that scroll sideways together, read top to bottom then left to right, and the chosen one is scrolled into view.
    private func chooser(selected: LanguagePack, palette: MoodPalette) -> some View {
        let perColumn = packs.count > 6 ? 2 : 1
        let columns: [[LanguagePack]] = stride(from: 0, to: packs.count, by: perColumn).map {
            Array(packs[$0..<min($0 + perColumn, packs.count)])
        }
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(columns, id: \.first!.code) { column in
                        VStack(spacing: 8) {
                            ForEach(column) { pack in
                                languageButton(pack, selected: selected, palette: palette)
                                    .id("lang-" + pack.code)
                            }
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .padding(.vertical, 2)
            }
            // The list opens at its start. Only a language that is further along is brought into view, and only
            // once the row has been laid out: scrolling before that left the list at its far end.
            .task {
                guard let index = packs.firstIndex(where: { $0.code == selected.code }), index >= perColumn * 2 else { return }
                try? await Task.sleep(nanoseconds: 150_000_000)
                proxy.scrollTo("lang-" + selected.code, anchor: .center)
            }
            .onChange(of: selected.code) { _, code in
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo("lang-" + code, anchor: .center) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Language")
    }

    private func languageButton(_ pack: LanguagePack, selected: LanguagePack, palette: MoodPalette) -> some View {
        let isOn = pack.code == selected.code
        return Button {
            choose(pack)
        } label: {
            VStack(spacing: 2) {
                Text(LanguagePack.attributed(pack.language.own, code: pack.code))
                    .font(.headline)
                    .lineLimit(1)
                    .padding(.vertical, 2) // room for marks above and below the letters (Arabic, Devanagari, Vietnamese)
                Text(pack.language.en)
                    .font(.subheadline)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minWidth: 96, maxWidth: .infinity, minHeight: 56)
            .background(isOn ? Color.white : palette.card.opacity(0.94),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .foregroundStyle(isOn ? palette.card : Color.white)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func sectionButtons(palette: MoodPalette) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 180 : 140), spacing: 10)], spacing: 10) {
            ForEach(LanguageSection.allCases) { item in
                let isOn = item == section
                Button {
                    speaker.stop()
                    section = item
                } label: {
                    Label(item.title, systemImage: item.symbol)
                        .font(.headline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(isOn ? Color.white : palette.card.opacity(0.94),
                                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .foregroundStyle(isOn ? palette.card : Color.white)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private func load(_ pack: LanguagePack?) {
        guard let pack = pack else { return }
        code = pack.code
        learned = store.words(for: pack.code)
        voice = LanguageSpeaker.voice(for: pack)
    }

    private func choose(_ pack: LanguagePack) {
        speaker.stop()
        store.setChosenLanguage(pack.code)
        load(pack)
    }

    /// Says the text, and remembers the word when it has an id. Does nothing when the device has no voice for the language.
    private func hear(_ text: String, _ id: String?) {
        guard let voice = voice else { return }
        speaker.say(text, voice: voice)
        if let id = id { learn(id) }
    }

    private func learn(_ id: String) {
        guard !code.isEmpty else { return }
        learned = store.add(id, for: code)
    }
}

// MARK: - Shared pieces

/// Words in the language being learned. VoiceOver reads them in that language, and a right-to-left
/// language such as Hebrew is set from the right, without turning the rest of the screen round.
struct LanguageTargetText: View {
    var text: String
    var pack: LanguagePack
    var font: Font = .title3.bold()
    var centered = false
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        let rightToLeft = pack.isRightToLeft
        Text(LanguagePack.attributed(text, code: pack.code))
            .font(font)
            .multilineTextAlignment(rightToLeft ? .leading : (centered ? .center : .leading))
            .fixedSize(horizontal: false, vertical: true)
            // In a right-to-left setting the leading edge is the right-hand one.
            .frame(maxWidth: .infinity, alignment: rightToLeft ? .leading : (centered ? .center : .leading))
            .environment(\.layoutDirection, rightToLeft ? .rightToLeft : direction)
    }
}

/// The lines under a word: its spelling in Latin letters, when the language uses another alphabet.
struct LanguageRomanised: View {
    var text: String
    var centered = false

    var body: some View {
        if !text.isEmpty {
            Text(text)
                .font(.subheadline)
                .italic()
                .opacity(0.9)
                .multilineTextAlignment(centered ? .center : .leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
                .accessibilityLabel("In our letters: \(text)")
        }
    }
}

/// How to say a word, for a grown-up or an older child to read out. Always shown when there is no voice.
struct LanguageSayGuide: View {
    var say: String
    var centered = false

    var body: some View {
        if !say.isEmpty {
            Text("Say: \(say)")
                .font(.footnote)
                .opacity(0.9)
                .multilineTextAlignment(centered ? .center : .leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
        }
    }
}

struct LanguageSpeakerButton: View {
    var languageName: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.title3)
                .frame(minWidth: 48, minHeight: 48)
                .background(Color.white.opacity(0.18), in: Circle())
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Hear it in \(languageName)")
    }
}

/// The picture on a word card: an existing animal or landscape picture, a weather sign, a colour, some dots,
/// or a coloured tile with the word's first letter.
struct LanguageWordTile: View {
    var word: LanguageWord
    var size: CGFloat

    static func letter(for word: LanguageWord) -> String {
        let last = word.t.split(separator: " ").last.map(String.init) ?? word.t
        // A whole letter as a reader sees it: with its vowel sign, or a consonant joined by a virama (LangScript).
        guard let first = LangScript.graphemes(last).first(where: { $0.first?.isLetter == true }) else { return "?" }
        return first.uppercased()
    }

    private var tileColor: Color {
        Color(hue: SpriteStore.placeholderHue(for: word.id), saturation: 0.55, brightness: 0.5)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        Group {
            switch LanguageIcon.parse(word.icon) {
            case .symbol(let name):
                ZStack {
                    shape.fill(tileColor)
                    Image(systemName: name)
                        .font(.system(size: size * 0.48))
                        .foregroundStyle(.white)
                }
            case .pic(let name):
                // Drawn in code on its own coloured plate (LanguagePics): weather signs and word pictures.
                LanguagePic(name: name)
            case .animal(let id, let cell):
                if let image = SpriteStore.image(id: id, cell: cell) {
                    Image(uiImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                } else {
                    letterTile(shape)
                }
            case .land(let id):
                if let image = SpriteStore.landscapeImage(id: id) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size, height: size)
                        .clipShape(shape)
                } else {
                    letterTile(shape)
                }
            case .swatch(let hex):
                shape.fill(Color(hex: hex))
                    .overlay(shape.stroke(Color.white.opacity(0.9), lineWidth: 2))
            case .dots(let count):
                ZStack {
                    shape.fill(tileColor)
                    dots(count)
                }
            case .letter:
                letterTile(shape)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// That many white dots, in rows, sized to fit the tile.
    private func dots(_ count: Int) -> some View {
        let perRow = count > 12 ? 5 : (count > 6 ? 4 : 3)
        let rows = (count + perRow - 1) / perRow
        let gap = size * 0.05
        let dot = (size * 0.76 - gap * CGFloat(max(perRow, rows) - 1)) / CGFloat(max(perRow, rows))
        return VStack(spacing: gap) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<min(perRow, count - row * perRow), id: \.self) { _ in
                        Circle()
                            .fill(Color.white)
                            .frame(width: dot, height: dot)
                    }
                }
            }
        }
    }

    private func letterTile(_ shape: RoundedRectangle) -> some View {
        ZStack {
            shape.fill(tileColor)
            Text(Self.letter(for: word))
                .font(.system(size: size * 0.5, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
    }
}

/// The rounded panel the word cards sit on: the same colour and corners as the Forecast cards.
private struct LanguagePanel: ViewModifier {
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .foregroundStyle(.white)
    }
}

// MARK: - Today

struct LanguageTodaySection: View {
    var pack: LanguagePack
    var mood: FrogMood?
    var animals: [Animal]
    var learned: [String]
    var canSpeak: Bool
    var hear: (String, String?) -> Void

    var body: some View {
        VStack(spacing: 14) {
            Card(title: "Today in \(pack.language.en)", symbol: "sun.max.fill") {
                if let mood = mood {
                    let line = pack.moodLine(mood.rawValue)
                    if let sentence = line.sentence {
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                LanguageTargetText(text: sentence.t, pack: pack, font: .title2.bold())
                                LanguageRomanised(text: sentence.tr)
                                if !canSpeak { LanguageSayGuide(say: sentence.say) }
                            }
                            if canSpeak {
                                LanguageSpeakerButton(languageName: pack.language.en) { hear(sentence.t, nil) }
                            }
                        }
                        // With English as the language, the line above already says it.
                        if pack.code != "en" {
                            Text(line.en)
                                .font(.headline)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Text(line.en)
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("This sentence is not in \(pack.language.en) yet.")
                            .font(.subheadline)
                            .opacity(0.85)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text("Once a forecast loads, today's weather sentence shows here.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Card(title: "Today's animals", symbol: "pawprint.fill") {
                if animals.isEmpty {
                    Text("The animals are hiding today. Look again tomorrow.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(animals) { animal in
                    animalRow(animal)
                    if animal.id != animals.last?.id {
                        Divider().overlay(Color.white.opacity(0.2))
                    }
                }
            }
        }
    }

    /// A sentence about the animal from the file's patterns: what it wears in this weather, else how it moves, else "is here".
    static func phrase(for animal: Animal, name: LanguageAnimalName, mood: FrogMood?, pack: LanguagePack) -> (t: String, en: String, tr: String)? {
        var tries: [(String, String, LanguageWord?)] = []
        if let accessory = mood?.accessory {
            let wordID: String
            switch accessory {
            case .sunHat: wordID = "sunhat"
            case .leaf: wordID = "leafumbrella"
            case .scarf: wordID = "scarf"
            case .nightcap: wordID = "nightcap"
            }
            tries.append(("wears", "clothes", pack.word(id: wordID)))
        }
        let moves = ["hop": "hops", "walk": "walks", "run": "runs", "climb": "climbs", "fly": "flies",
                     "slither": "slithers", "swim": "swims", "hang": "hangs"]
        if let wordID = moves[animal.move] {
            tries.append(("does", "action", pack.word(id: wordID)))
        }
        for (phraseID, gap, word) in tries {
            // An action word beside a feminine animal takes its feminine form, in the languages that have one.
            guard let form = word?.form(gender: gap == "action" ? name.g : ""), let word = word,
                  let pattern = pack.surePhrase(id: phraseID),
                  let target = LanguagePack.fill(pattern.t, values: ["animal": name.t, gap: form.t]),
                  let english = LanguagePack.fill(pattern.en, values: ["animal": name.en, gap: word.en]) else { continue }
            let latin = LanguagePack.fill(pattern.tr, values: ["animal": name.tr, gap: form.tr]) ?? ""
            return (target, english, latin)
        }
        if let pattern = pack.surePhrase(id: "here"),
           let target = LanguagePack.fill(pattern.t, values: ["animal": name.t]),
           let english = LanguagePack.fill(pattern.en, values: ["animal": name.en]) {
            return (target, english, LanguagePack.fill(pattern.tr, values: ["animal": name.tr]) ?? "")
        }
        return nil
    }

    @ViewBuilder
    private func animalRow(_ animal: Animal) -> some View {
        let name = pack.animals[animal.id]
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                AnimalPicture(animal: animal, cell: 0, size: 72)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    if let name = name {
                        LanguageTargetText(text: name.t, pack: pack, font: .title3.bold())
                        LanguageRomanised(text: name.tr)
                        if !canSpeak { LanguageSayGuide(say: name.say) }
                    }
                    Text(animal.common)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(animal.latin)
                        .font(.subheadline)
                        .italic()
                        .opacity(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                    if name == nil {
                        Text("No \(pack.language.en) name yet.")
                            .font(.footnote)
                            .opacity(0.85)
                    }
                }
                if let name = name, canSpeak {
                    LanguageSpeakerButton(languageName: pack.language.en) {
                        hear(name.t, LanguageWordsStore.animalKey(animal.id))
                    }
                }
            }
            if let name = name, !name.en.isEmpty,
               let sentence = Self.phrase(for: animal, name: name, mood: mood, pack: pack) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        LanguageTargetText(text: sentence.t, pack: pack, font: .body.weight(.semibold))
                        LanguageRomanised(text: sentence.tr)
                        if pack.code != "en" {
                            Text(sentence.en)
                                .font(.subheadline)
                                .opacity(0.9)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if canSpeak {
                        LanguageSpeakerButton(languageName: pack.language.en) { hear(sentence.t, nil) }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Word cards

struct LanguageWordsSection: View {
    var pack: LanguagePack
    var canSpeak: Bool
    var wide: Bool
    var hear: (String, String?) -> Void
    var learn: (String) -> Void
    /// The group whose words are showing; nil shows the groups.
    @State private var openGroup: LanguageGroup?
    /// Ids of the cards showing their English side.
    @State private var flipped: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: wide ? 230 : 150), spacing: 12)]
    }

    var body: some View {
        if let group = openGroup {
            words(in: group)
        } else {
            groups
        }
    }

    private var groups: some View {
        let list = pack.wordGroups
        return VStack(alignment: .leading, spacing: 12) {
            if list.isEmpty {
                Card(title: "Word cards", symbol: "square.grid.2x2.fill") {
                    Text("There are no \(pack.language.en) word cards yet.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(list) { group in
                    let count = pack.words(in: group).count
                    Button {
                        openGroup = group
                    } label: {
                        VStack(spacing: 6) {
                            if !group.t.isEmpty {
                                LanguageTargetText(text: group.t, pack: pack, font: .title2.bold(), centered: true)
                                LanguageRomanised(text: group.tr, centered: true)
                            }
                            if pack.code != "en" || group.t.isEmpty {
                                Text(group.en)
                                    .font(.headline)
                                    .multilineTextAlignment(.center)
                            }
                            Text(count == 1 ? "1 word" : "\(count) words")
                                .font(.subheadline)
                                .opacity(0.85)
                        }
                        .frame(maxWidth: .infinity, minHeight: 96)
                        .modifier(LanguagePanel())
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens these word cards")
                }
            }
        }
    }

    private func words(in group: LanguageGroup) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                openGroup = nil
            } label: {
                Label("All groups", systemImage: "chevron.backward")
                    .font(.headline)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .background(Color.white.opacity(0.18), in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 2) {
                if !group.t.isEmpty {
                    LanguageTargetText(text: group.t, pack: pack, font: .title2.bold())
                }
                if pack.code != "en" || group.t.isEmpty {
                    Text(group.en)
                        .font(.headline)
                }
                Text("Tap a card to turn it over.")
                    .font(.subheadline)
                    .opacity(0.9)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.white)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(pack.words(in: group)) { word in
                    LanguageWordCard(word: word, pack: pack, isFlipped: flipped.contains(word.id), canSpeak: canSpeak,
                                     spins: !reduceMotion,
                                     flip: { flip(word) },
                                     hear: { hear(word.t, LanguageWordsStore.wordKey(word.id)) })
                }
            }
        }
    }

    private func flip(_ word: LanguageWord) {
        let change = {
            if flipped.contains(word.id) {
                flipped.remove(word.id)
            } else {
                flipped.insert(word.id)
            }
        }
        // With Reduce Motion the card changes side at once, with no turning.
        if reduceMotion {
            change()
        } else {
            withAnimation(.easeInOut(duration: 0.4)) { change() }
        }
        learn(LanguageWordsStore.wordKey(word.id))
    }
}

/// One word card: the word in the language on the front, English on the back.
struct LanguageWordCard: View {
    var word: LanguageWord
    var pack: LanguagePack
    var isFlipped: Bool
    var canSpeak: Bool
    /// False with Reduce Motion: the card then changes side without turning.
    var spins: Bool
    var flip: () -> Void
    var hear: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Button(action: flip) {
                VStack(spacing: 8) {
                    LanguageWordTile(word: word, size: 72)
                    if isFlipped {
                        Text(pack.code == "en" && !word.say.isEmpty ? word.say : word.en)
                            .font(.title2.bold())
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(pack.code == "en" && !word.say.isEmpty ? "Say it like this" : "English")
                            .font(.footnote)
                            .opacity(0.85)
                    } else {
                        LanguageTargetText(text: word.t, pack: pack, font: .title2.bold(), centered: true)
                        LanguageRomanised(text: word.tr, centered: true)
                        Text(pack.language.en)
                            .font(.footnote)
                            .opacity(0.85)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 150)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .rotation3DEffect(.degrees(spins && isFlipped ? 360 : 0), axis: (x: 0, y: 1, z: 0))
            .accessibilityHint(isFlipped ? "Turns the card back to \(pack.language.en)" : "Turns the card over to English")
            if canSpeak {
                LanguageSpeakerButton(languageName: pack.language.en, action: hear)
            } else {
                LanguageSayGuide(say: word.say, centered: true)
            }
        }
        .modifier(LanguagePanel())
        // A word the translators were not sure of ("sure": false, Belize Kriol) carries a small dotted mark.
        .overlay(alignment: .topTrailing) {
            if word.isStillBeingChecked {
                LanguageStillBeingCheckedMark().padding(10)
            }
        }
    }
}

// MARK: - Match it

/// One word and three big choices. Every tap gets a kind answer; there is no score, clock or way to lose.
struct LanguageMatchSection: View {
    var pack: LanguagePack
    var canSpeak: Bool
    var hear: (String, String?) -> Void
    /// Today's weather, for the stage above the game (LangStage.swift).
    var mood: String = "sunny"
    var night: Bool = false
    @StateObject private var stage = LangStageModel()
    @Environment(\.accessibilityReduceMotion) private var stageReduceMotion
    @State private var seed = UInt64.random(in: 0..<UInt64.max)
    /// The word just asked, so it does not come twice in a row.
    @State private var lastAnswer: String?
    /// The choice tapped for this question, once one has been.
    @State private var picked: String?
    /// The space between two choices.
    private static let gap: CGFloat = 10

    /// The question on screen, kept so that it is worked out once for each new word and not again on every
    /// redraw (the stage above redraws this card many times a second while the animals move).
    private final class QuestionMemo {
        var key = ""
        var question: LanguageMatchQuestion?
    }
    @State private var memo = QuestionMemo()

    private func currentQuestion() -> LanguageMatchQuestion? {
        let key = "\(pack.code)|\(pack.words.count)|\(seed)|\(lastAnswer ?? "")"
        if memo.key == key { return memo.question }
        let made = LanguagePack.matchQuestion(from: pack.words, seed: seed, avoiding: lastAnswer, hasPicture: Self.canShow)
        memo.key = key
        memo.question = made
        return made
    }

    var body: some View {
        Card(title: "Match it", symbol: "questionmark.circle.fill") {
            LangStageView(stage: stage, mood: mood, night: night, reduceMotion: stageReduceMotion)   // right answers make the animals do things
            if let question = currentQuestion() {
                Text("Which picture is it?")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        LanguageTargetText(text: question.answer.t, pack: pack, font: .largeTitle.bold())
                        LanguageRomanised(text: question.answer.tr)
                        if !canSpeak { LanguageSayGuide(say: question.answer.say) }
                    }
                    if canSpeak {
                        LanguageSpeakerButton(languageName: pack.language.en) {
                            hear(question.answer.t, LanguageWordsStore.wordKey(question.answer.id))
                        }
                    }
                }
                // Three big pictures side by side and no words. The clear strip is three squares wide and one tall.
                VStack(spacing: 6) {
                    Color.clear
                        .aspectRatio(3, contentMode: .fit)
                        .overlay {
                            GeometryReader { proxy in
                                let side = max(44, min((proxy.size.width - 2 * Self.gap) / 3, proxy.size.height))
                                HStack(spacing: Self.gap) {
                                    ForEach(question.choices) { choice in
                                        choiceButton(choice, question: question, side: side)
                                    }
                                }
                                .frame(width: proxy.size.width, height: proxy.size.height)
                            }
                        }
                    if picked != nil {
                        // After the answer, what each picture is, in English (the buttons above already say it to VoiceOver).
                        HStack(alignment: .top, spacing: Self.gap) {
                            ForEach(question.choices) { choice in
                                Text(pack.code == "en" ? choice.t : choice.en)
                                    .font(.subheadline.weight(.semibold))
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                }
                .frame(maxWidth: 3 * 132 + 2 * Self.gap)
                .frame(maxWidth: .infinity)
                if let picked = picked {
                    reply(correct: picked == question.answer.id, question: question)
                    Button {
                        next(after: question)
                    } label: {
                        Label("Next word", systemImage: "arrow.right")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.10, green: 0.42, blue: 0.24))
                }
            } else {
                Text("There are not enough \(pack.language.en) pictures for this game yet.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A word plays only when its picture can really be shown: an animal or landscape picture must be in the app.
    private static func canShow(_ word: LanguageWord) -> Bool {
        switch LanguageIcon.parse(word.icon) {
        case .animal(let id, let cell): return SpriteStore.image(id: id, cell: cell) != nil
        case .land(let id): return SpriteStore.landscapeImage(id: id) != nil
        case .letter: return false
        default: return true
        }
    }

    /// One choice: its picture alone, `side` points square. Any English here would turn the game into reading
    /// English, so the English names come under the pictures only after the answer. Before it, VoiceOver says
    /// the word in the language being learned.
    private func choiceButton(_ choice: LanguageWord, question: LanguageMatchQuestion, side: CGFloat) -> some View {
        let isAnswer = choice.id == question.answer.id
        let showRight = picked != nil && isAnswer
        let frame = RoundedRectangle(cornerRadius: side * 0.24, style: .continuous)
        let word = Text(LanguagePack.attributed(choice.t, code: pack.code))
        let meaning = pack.code == "en" ? "" : ", \(choice.en)"
        return Button {
            pick(choice, question: question)
        } label: {
            LanguageWordTile(word: choice, size: side)
                .background(Color.white.opacity(0.14), in: frame)
                .opacity(picked != nil && !isAnswer ? 0.55 : 1)
                .overlay(frame.stroke(Color.white.opacity(showRight ? 1 : 0.35), lineWidth: showRight ? 4 : 1))
                .overlay(alignment: .bottomTrailing) {
                    if showRight {
                        Image(systemName: "checkmark")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(Color(red: 0.10, green: 0.42, blue: 0.24), in: Circle())
                            .padding(4)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(picked == nil ? word : word + Text(showRight ? meaning + ", the right picture" : meaning))
    }

    @ViewBuilder
    private func reply(correct: Bool, question: LanguageMatchQuestion) -> some View {
        let words = pack.matchReply(correct: correct, answer: question.answer)
        VStack(alignment: .leading, spacing: 4) {
            if let target = words.t {
                LanguageTargetText(text: target, pack: pack, font: .title3.bold())
            }
            if pack.code != "en" || words.t == nil {
                Text(words.en)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 4)
    }

    private func pick(_ choice: LanguageWord, question: LanguageMatchQuestion) {
        // One tap for each question; after it, the Next word button moves on.
        guard picked == nil else { return }
        picked = choice.id
        if choice.id == question.answer.id { stage.right() } else { stage.wrong() }   // wrong: the animals only look; the run starts again
        let words = pack.matchReply(correct: choice.id == question.answer.id, answer: question.answer)
        UIAccessibility.post(notification: .announcement, argument: words.en)
    }

    private func next(after question: LanguageMatchQuestion) {
        picked = nil
        lastAnswer = question.answer.id
        seed = seed &+ 1
    }
}

// MARK: - My words

/// The words and animal names the child has heard or turned over, for the chosen language.
struct LanguageMyWordsSection: View {
    var pack: LanguagePack
    var learned: [String]
    var canSpeak: Bool
    var wide: Bool
    var hear: (String, String?) -> Void

    private struct Item: Identifiable {
        var id: String
        var t: String
        var tr: String
        var en: String
        var word: LanguageWord?
        var animal: Animal?
    }

    private var items: [Item] {
        var result: [Item] = []
        for key in learned {
            if key.hasPrefix("w:"), let word = pack.word(id: String(key.dropFirst(2))) {
                result.append(Item(id: key, t: word.t, tr: word.tr, en: word.en, word: word, animal: nil))
            } else if key.hasPrefix("a:") {
                let animalID = String(key.dropFirst(2))
                if let name = pack.animals[animalID], let animal = AnimalLibrary.animal(id: animalID) {
                    result.append(Item(id: key, t: name.t, tr: name.tr, en: animal.common, word: nil, animal: animal))
                }
            }
        }
        return result
    }

    var body: some View {
        let list = items
        VStack(alignment: .leading, spacing: 12) {
            if list.isEmpty {
                Card(title: "My words", symbol: "star.fill") {
                    Text(canSpeak ? "Turn over a word card or tap a speaker. The word is then kept here."
                                  : "Turn over a word card. The word is then kept here.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("My \(pack.language.en) words")
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 300 : 260), spacing: 12)], spacing: 12) {
                    ForEach(list) { item in
                        HStack(alignment: .center, spacing: 12) {
                            if let animal = item.animal {
                                AnimalPicture(animal: animal, cell: 0, size: 56)
                                    .accessibilityHidden(true)
                            } else if let word = item.word {
                                LanguageWordTile(word: word, size: 56)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                LanguageTargetText(text: item.t, pack: pack, font: .title3.bold())
                                LanguageRomanised(text: item.tr)
                                if pack.code != "en" {
                                    Text(item.en)
                                        .font(.subheadline)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            if canSpeak {
                                LanguageSpeakerButton(languageName: pack.language.en) { hear(item.t, nil) }
                            }
                        }
                        .modifier(LanguagePanel())
                    }
                }
            }
        }
    }
}
