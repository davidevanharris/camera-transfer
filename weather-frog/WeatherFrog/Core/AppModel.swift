import Foundation
import CoreLocation
import Observation
import SwiftUI

@MainActor
@Observable
final class AppModel {
    var places: [Place] = []
    var selectedID: String?
    var weather: [String: Weather] = [:]
    var isLoading = false
    var errorMessage: String?
    var units: Units = .imperial
    var dressFrog = true
    /// A species id, or nil for a different frog each day.
    var frogChoice: String?

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "places"),
           let saved = try? JSONDecoder().decode([Place].self, from: data) {
            places = saved
        }
        selectedID = defaults.string(forKey: "selectedID") ?? places.first?.id
        if let raw = defaults.string(forKey: "units"), let saved = Units(rawValue: raw) {
            units = saved
        } else {
            units = Locale.current.measurementSystem == .us ? .imperial : .metric
        }
        if defaults.object(forKey: "dressFrog") != nil {
            dressFrog = defaults.bool(forKey: "dressFrog")
        }
        frogChoice = defaults.string(forKey: "frogChoice")
    }

    var selectedPlace: Place? {
        places.first { $0.id == selectedID } ?? places.first
    }

    var selectedWeather: Weather? {
        guard let place = selectedPlace else { return nil }
        return weather[place.id]
    }

    // MARK: Places

    func select(_ place: Place) {
        selectedID = place.id
        persist()
        Task { await refresh() }
    }

    func add(_ place: Place) {
        if !places.contains(where: { $0.id == place.id }) {
            places.append(place)
        }
        select(place)
    }

    func remove(_ place: Place) {
        places.removeAll { $0.id == place.id }
        weather[place.id] = nil
        if selectedID == place.id { selectedID = places.first?.id }
        persist()
    }

    func move(from source: IndexSet, to destination: Int) {
        places.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    func updateCurrentLocation(latitude: Double, longitude: Double, name: String, region: String) {
        let here = Place(id: Place.currentLocationID, name: name, region: region,
                         latitude: latitude, longitude: longitude, isCurrentLocation: true)
        if let index = places.firstIndex(where: { $0.id == Place.currentLocationID }) {
            let old = places[index]
            let moved = abs(old.latitude - latitude) > 0.02 || abs(old.longitude - longitude) > 0.02
            places[index] = here
            if moved { weather[here.id] = nil }
        } else {
            places.insert(here, at: 0)
            if selectedID == nil { selectedID = here.id }
        }
        persist()
        if selectedPlace?.id == here.id, weather[here.id] == nil {
            Task { await refresh() }
        }
    }

    // MARK: Settings

    func setUnits(_ newValue: Units) {
        guard newValue != units else { return }
        units = newValue
        defaults.set(newValue.rawValue, forKey: "units")
        weather = [:]
        Task { await refresh() }
    }

    func setDressFrog(_ newValue: Bool) {
        dressFrog = newValue
        defaults.set(newValue, forKey: "dressFrog")
    }

    var frog: FrogSpecies {
        frogChoice.flatMap { FrogSpecies.named($0) } ?? FrogSpecies.daily(on: Date())
    }

    func setFrogChoice(_ id: String?) {
        frogChoice = id
        if let id {
            defaults.set(id, forKey: "frogChoice")
        } else {
            defaults.removeObject(forKey: "frogChoice")
        }
    }

    func showNextFrog() {
        setFrogChoice(frog.next().id)
    }

    // MARK: Loading

    func refresh(force: Bool = true) async {
        guard let place = selectedPlace else { return }
        if !force, let cached = weather[place.id], Date().timeIntervalSince(cached.fetchedAt) < 600 {
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let result = try await WeatherService.weather(for: place, units: units)
            weather[place.id] = result
            errorMessage = nil
        } catch is CancellationError {
            // A newer refresh replaced this one.
        } catch {
            errorMessage = "Couldn't load the forecast. Check your connection and pull down to try again."
        }
    }

    /// Fills in weather for places in the list that have none yet.
    func loadMissing() async {
        for place in places where weather[place.id] == nil {
            if let result = try? await WeatherService.weather(for: place, units: units) {
                weather[place.id] = result
            }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(places) {
            defaults.set(data, forKey: "places")
        }
        defaults.set(selectedID, forKey: "selectedID")
    }
}
