import SwiftUI

/// Pretend Weather: a child picks sun, rain, snow, wind or a storm, by day or by night, and the picture plays along.
/// Only the picture changes (its sky, its weather, and what the animals wear and do). The temperature, the words
/// under it and every card keep showing the real forecast. Nothing is saved: putting the app away, leaving the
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

    /// What the child picked.
    struct Choice: Equatable {
        var kind: Kind
        var night: Bool

        /// The scene's mood. Pretend sun at night is a clear night, with the moon and stars.
        var mood: FrogMood { kind == .sun && night ? .clearNight : kind.mood }

        /// The words on the banner: "Pretend rain at night. The numbers still show the real weather."
        var words: String { "Pretend \(kind.rawValue)\(night ? " at night" : ""). \(PretendWeather.numbersLine)" }
    }

    static let button = "Pretend"
    static let help = "Pick some pretend weather for the picture. The real forecast stays the same."
    static let back = "Back to real weather"
    static let numbersLine = "The numbers still show the real weather."
    static let day = "Day"
    static let night = "Night"

    /// The mood the picture shows: the pretend one while pretending, else the real one.
    static func mood(_ choice: Choice?, real: FrogMood) -> FrogMood {
        choice?.mood ?? real
    }

    /// Whether the picture is in daylight: the switch decides while pretending, else the real sky does.
    static func isDay(_ choice: Choice?, real: Bool) -> Bool {
        choice.map { !$0.night } ?? real
    }

    /// A tap on a picture button keeps where the day/night switch stands.
    static func picking(_ kind: Kind, night: Bool) -> Choice {
        Choice(kind: kind, night: night)
    }

    /// A tap on the day/night switch. On its own it starts with pretend sun, so every tap shows something.
    static func switching(_ choice: Choice?, toNight night: Bool) -> Choice {
        Choice(kind: choice?.kind ?? .sun, night: night)
    }
}

/// The "Pretend" button at the top of the Forecast cards, with its five picture buttons and the day/night switch.
struct PretendWeatherControl: View {
    @Binding var choice: PretendWeather.Choice?
    /// The place on screen: pretending ends when it changes.
    var placeID: String
    @State private var open = false
    @State private var night = false
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 10) {
            Button { open.toggle() } label: {
                Label(PretendWeather.button, systemImage: "theatermasks.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 20)
                    .frame(minHeight: 44)
                    .foregroundStyle(open ? Color(red: 0.06, green: 0.24, blue: 0.21) : .white)
                    .background(open ? Color.white : Color.black.opacity(0.28), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.75), lineWidth: 2))
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "Open" : "Closed")
            .accessibilityHint("Shows pretend weather to pick for the picture")

            if open {
                VStack(spacing: 10) {
                    Text(PretendWeather.help)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        ForEach(PretendWeather.Kind.allCases) { kind in
                            let on = choice?.kind == kind
                            Button { choice = PretendWeather.picking(kind, night: night) } label: {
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

    private func timeButton(_ title: String, symbol: String, isNight: Bool) -> some View {
        let on = night == isNight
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
