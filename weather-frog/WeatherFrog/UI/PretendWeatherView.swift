import SwiftUI

/// Testing mode (it began as Pretend Weather): pick sun, rain, snow, wind or a storm, by day or by night, a
/// temperature and an animal, and the Forecast screen plays along. Nothing is saved: putting the app away, leaving the
/// Forecast screen, changing place, or one tap on "Back to real weather" brings the real weather back.
/// The wording and the moods match web/js/pretend-weather.js.
enum PretendWeather {
    enum Kind: String, CaseIterable, Identifiable {
        case sun, rain, snow, wind, storm

        var id: String { rawValue }

        /// The name on the picture button.
        var name: String {
            switch self {
            case .sun: return "Sun"
            case .rain: return "Rain"
            case .snow: return "Snow"
            case .wind: return "Wind"
            case .storm: return "Storm"
            }
        }

        /// The picture on the button (an SF Symbol).
        var symbol: String {
            switch self {
            case .sun: return "sun.max.fill"
            case .rain: return "cloud.rain.fill"
            case .snow: return "cloud.snow.fill"
            case .wind: return "wind"
            case .storm: return "cloud.bolt.rain.fill"
            }
        }

        /// The scene's mood for this kind of weather in daylight.
        var mood: FrogMood {
            switch self {
            case .sun: return .sunny
            case .rain: return .rainy
            case .snow: return .snowy
            case .wind: return .windy
            case .storm: return .stormy
            }
        }
    }

    /// What was picked for testing. Any part can be left alone: it then stays real.
    struct Choice: Equatable {
        /// The weather in the picture, or nil for the real weather.
        var kind: Kind?
        var night: Bool
        /// The animal to show (its id), or nil for the day's own animals.
        var animal: String?
        /// The temperature to show, in the units on screen, or nil for the real one.
        var temperature: Double?

        init(kind: Kind? = nil, night: Bool = false, animal: String? = nil, temperature: Double? = nil) {
            self.kind = kind; self.night = night; self.animal = animal; self.temperature = temperature
        }

        /// The scene's mood, or nil for the real one. Test sun at night is a clear night, with the moon and stars.
        var mood: FrogMood? { kind.map { $0 == .sun && night ? .clearNight : $0.mood } }

        /// True when nothing is being tested any more.
        var isEmpty: Bool { kind == nil && animal == nil && temperature == nil }

        /// The words on the banner: "Testing: rain at night, 40°, Giant panda. This is not the real forecast."
        var words: String {
            var parts: [String] = []
            if let kind { parts.append(kind.rawValue + (night ? " at night" : "")) }
            if let temperature { parts.append("\(Int(temperature.rounded()))°") }
            if let animal { parts.append(AnimalLibrary.animal(id: animal)?.common ?? animal) }
            return "Testing: \(parts.joined(separator: ", ")). \(PretendWeather.numbersLine)"
        }
    }

    static let button = "Testing"
    static let help = "Try out any weather, temperature or animal. Nothing is saved."
    static let back = "Back to real weather"
    static let numbersLine = "This is not the real forecast."
    static let day = "Day"
    static let night = "Night"
    static let anyAnimal = "Today's animals"

    /// The mood the picture shows: the test one while testing weather, else the real one.
    static func mood(_ choice: Choice?, real: FrogMood) -> FrogMood {
        choice?.mood ?? real
    }

    /// Whether the picture is in daylight: the switch decides while testing weather, else the real sky does.
    static func isDay(_ choice: Choice?, real: Bool) -> Bool {
        if let choice, choice.kind != nil { return !choice.night }
        return real
    }

    /// A tap on a picture button keeps where the day/night switch stands, and the animal and temperature.
    static func picking(_ kind: Kind, night: Bool, from choice: Choice? = nil) -> Choice {
        var c = choice ?? Choice(); c.kind = kind; c.night = night; return c
    }

    /// A tap on the day/night switch. On its own it starts with test sun, so every tap shows something.
    static func switching(_ choice: Choice?, toNight night: Bool) -> Choice {
        var c = choice ?? Choice(); c.kind = c.kind ?? .sun; c.night = night; return c
    }

    /// Picks the animal to show (nil for the day's own), keeping the rest. Nil when nothing is left to test.
    static func showing(animal: String?, from choice: Choice?) -> Choice? {
        var c = choice ?? Choice(); c.animal = animal; return c.isEmpty ? nil : c
    }

    /// Picks the temperature to show (nil for the real one), keeping the rest. Nil when nothing is left to test.
    static func showing(temperature: Double?, from choice: Choice?) -> Choice? {
        var c = choice ?? Choice(); c.temperature = temperature; return c.isEmpty ? nil : c
    }

    /// The forecast with the test temperature in place of now's temperature and "feels like".
    static func applying(_ choice: Choice?, to weather: Weather) -> Weather {
        guard let t = choice?.temperature, t.isFinite else { return weather }
        var w = weather; w.current.temperature = t; w.current.feelsLike = t; return w
    }

    /// The temperatures the slider offers, in the units on screen.
    static func temperatureRange(_ units: Units) -> ClosedRange<Double> { units == .imperial ? -20...115 : -30...46 }

    /// Every animal that has a home, by name, for the animal list.
    static var animalChoices: [Animal] {
        let ids = Set(AnimalLibrary.landscapes.flatMap(\.animals))
        return AnimalLibrary.all.filter { ids.contains($0.id) }.sorted { $0.common < $1.common }
    }
}

/// The "Pretend" button at the top of the Forecast cards, with its five picture buttons and the day/night switch.
struct PretendWeatherControl: View {
    @Binding var choice: PretendWeather.Choice?
    /// The place on screen: pretending ends when it changes.
    var placeID: String
    /// The units on screen, and the real temperature now (where the slider starts).
    var units: Units = .imperial
    var realTemperature: Double = 20
    @State private var open = false
    @State private var night = false
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 10) {
            Button { open.toggle() } label: {
                Label(PretendWeather.button, systemImage: "wrench.and.screwdriver.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 20)
                    .frame(minHeight: 44)
                    .foregroundStyle(open ? Color(red: 0.06, green: 0.24, blue: 0.21) : .white)
                    .background(open ? Color.white : Color.black.opacity(0.28), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.75), lineWidth: 2))
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "Open" : "Closed")
            .accessibilityHint("Shows weather, temperature and animals to try out")

            if open {
                VStack(spacing: 10) {
                    Text(PretendWeather.help)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        ForEach(PretendWeather.Kind.allCases) { kind in
                            let on = choice?.kind == kind
                            Button { choice = PretendWeather.picking(kind, night: night, from: choice) } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: kind.symbol)
                                        .font(.title)
                                        .symbolRenderingMode(.hierarchical)
                                        .frame(height: 34)
                                    Text(kind.name)
                                        .font(.footnote.weight(.semibold))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.7)
                                }
                                .frame(maxWidth: .infinity, minHeight: 76)
                                .foregroundStyle(on ? Color(red: 0.06, green: 0.24, blue: 0.21) : .white)
                                .background(on ? Color.white : Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(kind.name)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    HStack(spacing: 8) {
                        timeButton(PretendWeather.day, symbol: "sun.max.fill", isNight: false)
                        timeButton(PretendWeather.night, symbol: "moon.fill", isNight: true)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Day or night")
                    temperatureRow
                    animalRow
                }
                .padding(14)
                .foregroundStyle(.white)
                .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        // Back to real weather from anywhere (the banner, another place) also closes the pictures.
        .onChange(of: choice) { _, now in
            if let now {
                night = now.night
                AccessibilityNotification.Announcement(now.words).post()
            } else {
                open = false
                night = false
            }
        }
        // Another place shows its own weather.
        .onChange(of: placeID) { _, _ in choice = nil }
        // Putting the app away, or leaving the Forecast screen, ends the pretending.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { choice = nil }
        }
        .onDisappear { choice = nil }
    }

    /// The temperature to test: a slider in the units on screen, and a button back to the real one.
    private var temperatureRow: some View {
        let range = PretendWeather.temperatureRange(units)
        let shown = choice?.temperature ?? min(max(realTemperature, range.lowerBound), range.upperBound)
        return VStack(spacing: 4) {
            HStack {
                Text("Temperature: \(Int(shown.rounded()))°\(choice?.temperature == nil ? " (real)" : "")")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                if choice?.temperature != nil {
                    Button("Real") { choice = PretendWeather.showing(temperature: nil, from: choice) }
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 60, minHeight: 44)
                }
            }
            Slider(value: Binding(get: { shown },
                                  set: { choice = PretendWeather.showing(temperature: $0.rounded(), from: choice) }),
                   in: range, step: 1)
                .tint(.white)
                .frame(minHeight: 44)
                .accessibilityLabel("Temperature to test")
                .accessibilityValue("\(Int(shown.rounded())) degrees")
        }
    }

    /// The animal to test: a list of every animal by name, with the day's own animals first.
    private var animalRow: some View {
        HStack {
            Text("Animal")
                .font(.subheadline.weight(.semibold))
            Spacer(minLength: 8)
            Picker("Animal", selection: Binding(get: { choice?.animal ?? "" },
                                                set: { choice = PretendWeather.showing(animal: $0.isEmpty ? nil : $0, from: choice) })) {
                Text(PretendWeather.anyAnimal).tag("")
                ForEach(PretendWeather.animalChoices) { animal in
                    Text(animal.common).tag(animal.id)
                }
            }
            .pickerStyle(.menu)
            .tint(.white)
            .frame(minHeight: 44)
        }
    }

    private func timeButton(_ title: String, symbol: String, isNight: Bool) -> some View {
        let on = choice?.kind != nil && night == isNight
        return Button {
            night = isNight
            choice = PretendWeather.switching(choice, toNight: isNight)
        } label: {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: 170, minHeight: 44)
                .foregroundStyle(on ? Color(red: 0.06, green: 0.24, blue: 0.21) : .white)
                .background(on ? Color.white : Color.black.opacity(0.28), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The banner in the Forecast header that stays up while the picture shows pretend weather.
struct PretendWeatherBanner: View {
    @Binding var choice: PretendWeather.Choice?

    var body: some View {
        if let now = choice {
            VStack(spacing: 6) {
                Text(now.words)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(Color(red: 0.03, green: 0.08, blue: 0.14).opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Button { choice = nil } label: {
                    Label(PretendWeather.back, systemImage: "arrow.uturn.backward")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(.black.opacity(0.4), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(.white)
            .padding(.top, 6)
        }
    }
}
