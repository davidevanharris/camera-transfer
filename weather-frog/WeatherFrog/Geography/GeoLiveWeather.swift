import SwiftUI

/// Live weather on a country page (specification 3.9): "Right now in Panama City it is 31° and raining. It is day
/// there. Where you are it is 4° and cloudy."
///
/// One small Open-Meteo request for the point `parts.climate.liveAt`, through the app's existing code only
/// (`WeatherService.currentData` and `AnimalHomeWeather.reading(from:)`). The answer is kept for one hour in the
/// caches folder as `geo-wx-<iso2>-<units>.json`; one from the future is not used. No request is ever made for the
/// child's own place: "where you are" comes from the forecast already on screen. If no answer comes, the card is
/// simply not shown. Nothing is said about what today's weather means.
enum GeoLiveWeather {
    typealias Reading = AnimalHomeWeather.Reading

    /// The saved copy: the time it was fetched and what came back.
    struct Saved: Codable, Equatable {
        var at: Date
        var there: Reading
    }

    static let source = "Weather: Open-Meteo."
    /// A saved answer is used for one hour.
    static let timeToLive: TimeInterval = 3600

    // MARK: Words (pure)

    /// "Right now in Panama City it is 31° and raining. It is day there." and, when the child's place has a forecast
    /// loaded, " Where you are it is 4° and cloudy."
    static func sentence(name: String, there: Reading, here: Reading?) -> String {
        let place = name.trimmingCharacters(in: .whitespaces)
        let lead = place.isEmpty ? "Right now there" : "Right now in \(place)"
        var text = "\(lead) it is \(AnimalHomeWeather.degrees(there.temperature)) and \(AnimalHomeWeather.skyWord(code: there.code, isDay: there.isDay))."
        if there.isDay == true { text += " It is day there." } else if there.isDay == false { text += " It is night there." }
        if let here {
            text += " Where you are it is \(AnimalHomeWeather.degrees(here.temperature)) and \(AnimalHomeWeather.skyWord(code: here.code, isDay: here.isDay))."
        }
        return text
    }

    /// True while a saved answer may still be used: under an hour old, and not from the future (a changed clock).
    static func isFresh(_ saved: Saved?, now: Date) -> Bool {
        guard let saved else { return false }
        let age = now.timeIntervalSince(saved.at)
        return age >= 0 && age < timeToLive
    }

    /// The file name for one country and one choice of units: "geo-wx-pa-metric.json". Only letters and digits of
    /// the code are kept.
    static func fileName(iso2: String, units: Units) -> String {
        let safe = iso2.lowercased().filter { $0.isLetter || $0.isNumber }
        return "geo-wx-\(safe)-\(units.rawValue).json"
    }

    // MARK: Saved copy and request

    /// Where the saved copies live. Tests may point this at a folder of their own.
    static var folder: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]

    static func saved(iso2: String, units: Units) -> Saved? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(fileName(iso2: iso2, units: units))) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: data)
    }

    static func save(_ saved: Saved, iso2: String, units: Units) {
        guard let packed = try? JSONEncoder().encode(saved) else { return }
        try? packed.write(to: folder.appendingPathComponent(fileName(iso2: iso2, units: units)), options: .atomic)
    }

    /// The weather now at `point`: the saved copy if it is under an hour old, else (when `ask` is true) one request.
    /// Nil when there is no answer, or the point is not on the Earth.
    static func reading(iso2: String, point: GeoLivePoint, units: Units, ask: Bool = true, now: Date = Date()) async -> Reading? {
        guard (-90...90).contains(point.lat), (-180...180).contains(point.lon) else { return nil }
        if let kept = saved(iso2: iso2, units: units), isFresh(kept, now: now) { return kept.there }
        guard ask,
              let data = try? await WeatherService.currentData(latitude: point.lat, longitude: point.lon, units: units),
              let there = AnimalHomeWeather.reading(from: data) else { return nil }
        save(Saved(at: now, there: there), iso2: iso2, units: units)
        return there
    }
}

/// The small live-weather card in the "Weather and climate" part. Not shown at all until an answer is in hand.
struct GeoLiveWeatherCard: View {
    let country: GeoCountry
    @Environment(AppModel.self) private var model
    @State private var there: GeoLiveWeather.Reading?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(country: GeoCountry) {
        self.country = country
    }

    private var point: GeoLivePoint? { country.parts.climate?.liveAt }

    private var here: GeoLiveWeather.Reading? {
        model.selectedWeather.map(AnimalHomeWeather.here)
    }

    var body: some View {
        // A real container (not Group): `.task` on a Group with no content never runs, so the card would never load.
        VStack(spacing: 0) {
            if let there, let point {
                let words = GeoLiveWeather.sentence(name: point.name, there: there, here: here)
                VStack(alignment: .leading, spacing: 6) {
                    Label("Right now", systemImage: "cloud.sun.fill")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(words)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(GeoLiveWeather.source)
                        .font(.caption)
                        .opacity(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityElement(children: .combine)
                .transition(.opacity)
            }
        }
        .task(id: "\(country.iso2)-\(model.units.rawValue)") {
            guard let point else { return }
            let reading = await GeoLiveWeather.reading(iso2: country.iso2, point: point, units: model.units)
            // A task stopped part way (the units changed, or the card left the screen) must not write its old or
            // empty answer over a newer one.
            guard !Task.isCancelled else { return }
            // The card fades in when the answer arrives instead of pushing the page down all at once.
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35)) { there = reading }
        }
    }
}
