import SwiftUI

/// The line under "Meet today's animals": the weather near the animals' home right now, then the weather here.
/// It takes no room until an answer has come, and stays away if none does (see AnimalHomeWeather.swift).
struct AnimalHomeWeatherLine: View {
    var landscape: Landscape?
    var animals: [Animal]
    var here: Weather
    var units: Units

    @State private var there: AnimalHomeWeather.Reading?
    @State private var shownKey = ""
    @Environment(\.palette) private var palette

    /// One landscape, one set of animals, one choice of units. A new key starts a new look-up.
    private var key: String {
        "\(landscape?.id ?? "")-\(units.rawValue)|\(animals.map(\.id).joined(separator: ","))"
    }

    /// Only a fresh forecast asks: when the forecast itself could not be fetched, a saved answer is used or none.
    private var mayAsk: Bool { !here.isCached && !here.isOffline }

    /// The look-up runs again when the key changes, when a fresh forecast arrives, and when a later hour's forecast does.
    private var taskKey: String {
        "\(key)|\(mayAsk)|\(Int(here.fetchedAt.timeIntervalSince1970 / AnimalHomeWeather.timeToLive))"
    }

    private var text: String? {
        guard let landscape, let there, shownKey == key, let point = AnimalHomeWeather.points[landscape.id] else { return nil }
        return AnimalHomeWeather.sentence(near: point.near, animals: animals.map(\.common), there: there,
                                          here: AnimalHomeWeather.here(here))
    }

    var body: some View {
        let line = text
        VStack(alignment: .leading, spacing: 4) {
            if let line {
                Divider().overlay(Color.white.opacity(0.2)).padding(.bottom, 4)
                Text(line)
                    .fixedSize(horizontal: false, vertical: true)
                Text(AnimalHomeWeather.source)
                    .font(.footnote)
                    .foregroundStyle(palette.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // While there is nothing to say, take back the card's gap between rows (10 points) so no space is left.
        .padding(.top, line == nil ? -10 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityHidden(line == nil)
        .task(id: taskKey) {
            guard let id = landscape?.id else { there = nil; return }
            let wanted = key
            let found = await AnimalHomeWeather.reading(for: id, units: units, ask: mayAsk)
            guard !Task.isCancelled else { return }
            there = found
            shownKey = wanted
        }
    }
}
