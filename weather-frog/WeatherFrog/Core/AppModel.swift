import Foundation
import CoreLocation
import Observation
import SwiftUI

/// The cards on the Forecast screen, by name.
enum ForecastCards {
    static let defaultOrder = ["animals", "activities", "wear", "rain", "hourly", "daily", "details"]

    static func title(_ id: String) -> String {
        switch id {
        case "animals": return "Meet today's animals"
        case "activities": return "Next good times"
        case "wear": return "What to wear"
        case "rain": return "Next 2 hours"
        case "hourly": return "Hourly"
        case "daily": return "14-day forecast"
        default: return "Details"
        }
    }

    /// A saved order with unknown names dropped, repeats removed and any new cards added at the end.
    static func normalized(_ saved: [String]) -> [String] {
        var result: [String] = []
        for id in saved where defaultOrder.contains(id) && !result.contains(id) {
            result.append(id)
        }
        for id in defaultOrder where !result.contains(id) {
            result.append(id)
        }
        return result
    }
}

@MainActor
@Observable
final class AppModel {
    var places: [Place] = []
    var selectedID: String?
    var weather: [String: Weather] = [:]
    var isLoading = false
    var errorMessage: String?
    /// True while the app is still waiting for the device's location on a first run with no saved place.
    var isFindingPlace = false
    var units: Units = .imperial
    /// Activities pinned to the forecast screen.
    var favoriteActivities: [String] = ["walk", "run", "bike"]
    /// The order of the cards on the Forecast screen.
    var cardOrder: [String] = ForecastCards.defaultOrder
    /// Activities the person added themselves.
    var customActivities: [CustomActivity] = []
    /// Animals that have turned up so far.
    var seenAnimals: Set<String> = []
    /// Stops the scene's movement (moving animals, falling rain).
    var calmScene = false
    /// How fast the animals move: 1 is the gentle default, 0.25 very slow, 3 lively.
    var animationSpeed: Double = 1
    /// The scene's art style (an ArtStyle raw value).
    var artStyle = "storybook"
    /// A notification each morning with the day's forecast for the first place in the list.
    var morningBriefing = false

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "places"),
           let saved = try? JSONDecoder().decode([Place].self, from: data) {
            places = saved
        }
        selectedID = defaults.string(forKey: "selectedID") ?? places.first?.id
        if let saved = defaults.stringArray(forKey: "favoriteActivities") {
            favoriteActivities = saved
        }
        if let saved = defaults.stringArray(forKey: "cardOrder") {
            cardOrder = ForecastCards.normalized(saved)
        }
        if let data = defaults.data(forKey: "customActivities"),
           let saved = try? JSONDecoder().decode([CustomActivity].self, from: data) {
            customActivities = saved
        }
        seenAnimals = Set(defaults.stringArray(forKey: "seenAnimals") ?? [])
        calmScene = defaults.bool(forKey: "calmScene")
        artStyle = defaults.string(forKey: "artStyle") ?? "storybook"
        if defaults.object(forKey: "animationSpeed") != nil {
            animationSpeed = min(max(defaults.double(forKey: "animationSpeed"), 0.25), 3)
        }
        morningBriefing = defaults.bool(forKey: "morningBriefing")
        if let raw = defaults.string(forKey: "units"), let saved = Units(rawValue: raw) {
            units = saved
        } else {
            units = Locale.current.measurementSystem == .us ? .imperial : .metric
        }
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
        Task { await refresh(); await loadMissing() }   // every place in the list, not only the one on screen
    }

    /// Moves a Forecast card one place up (-1) or down (+1).
    func moveCard(_ id: String, by offset: Int) {
        guard let index = cardOrder.firstIndex(of: id) else { return }
        let target = index + offset
        guard cardOrder.indices.contains(target) else { return }
        cardOrder.swapAt(index, target)
        defaults.set(cardOrder, forKey: "cardOrder")
    }

    /// The built-in activities followed by the person's own.
    var allActivities: [Activity] {
        Activity.all + customActivities.map(\.activity)
    }

    func isCustom(_ activity: Activity) -> Bool {
        customActivities.contains { $0.id == activity.id }
    }

    func addCustomActivity(name: String, low: Double, high: Double, rain: Double, daylightOnly: Bool) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        customActivities.append(CustomActivity(id: "custom-\(UUID().uuidString)", name: String(trimmed.prefix(40)),
                                               low: low, high: high, rain: rain, daylightOnly: daylightOnly))
        saveCustomActivities()
    }

    func removeCustomActivity(id: String) {
        customActivities.removeAll { $0.id == id }
        favoriteActivities.removeAll { $0 == id }
        defaults.set(favoriteActivities, forKey: "favoriteActivities")
        saveCustomActivities()
    }

    private func saveCustomActivities() {
        if let data = try? JSONEncoder().encode(customActivities) {
            defaults.set(data, forKey: "customActivities")
        }
    }

    func isFavorite(_ activity: Activity) -> Bool {
        favoriteActivities.contains(activity.id)
    }

    func toggleFavorite(_ activity: Activity) {
        if let index = favoriteActivities.firstIndex(of: activity.id) {
            favoriteActivities.remove(at: index)
        } else {
            favoriteActivities.append(activity.id)
        }
        defaults.set(favoriteActivities, forKey: "favoriteActivities")
    }

    func setAnimationSpeed(_ newValue: Double) {
        animationSpeed = min(max(newValue, 0.25), 3)
        defaults.set(animationSpeed, forKey: "animationSpeed")
    }

    func setArtStyle(_ newValue: String) {
        artStyle = newValue
        defaults.set(newValue, forKey: "artStyle")
    }

    func setCalmScene(_ newValue: Bool) {
        calmScene = newValue
        defaults.set(newValue, forKey: "calmScene")
    }

    func setMorningBriefing(_ newValue: Bool) {
        morningBriefing = newValue
        defaults.set(newValue, forKey: "morningBriefing")
        if newValue {
            Briefing.requestPermission()
            if let place = places.first, let latest = weather[place.id] {
                Briefing.schedule(for: latest, place: place, units: units, enabled: true)
            }
        } else {
            Briefing.cancelAll()
        }
    }

    func markSeen(_ animals: [Animal]) {
        let new = Set(animals.map(\.id)).subtracting(seenAnimals)
        guard !new.isEmpty else { return }
        seenAnimals.formUnion(new)
        defaults.set(Array(seenAnimals).sorted(), forKey: "seenAnimals")
    }

    // MARK: Loading

    func refresh(force: Bool = true) async {
        guard let place = selectedPlace else { return }
        if !force, let cached = weather[place.id], Date().timeIntervalSince(cached.fetchedAt) < 600 {
            return
        }
        isLoading = true
        defer { isLoading = false }
        // Show the saved copy straight away while the fresh forecast loads.
        if weather[place.id] == nil, let saved = WeatherService.cachedWeather(for: place, units: units) {
            weather[place.id] = saved
        }
        // If the units change while this loads, the numbers would be in the old units: drop them.
        let requested = units
        do {
            let result = try await WeatherService.weather(for: place, units: requested)
            // The units changed, or this place moved (my location in a new town) while it loaded: drop the answer.
            guard requested == units, let still = places.first(where: { $0.id == place.id }),
                  still.latitude == place.latitude, still.longitude == place.longitude else { return }
            weather[place.id] = result
            errorMessage = nil
            if place.id == places.first?.id {
                Briefing.schedule(for: result, place: place, units: units, enabled: morningBriefing)
            }
        } catch is CancellationError {
            // A newer refresh replaced this one.
        } catch {
            if weather[place.id] == nil {
                errorMessage = "Check your internet connection, then try again."
            } else {
                weather[place.id]?.isOffline = true
            }
        }
    }

    /// Fills in weather for places in the list that have none yet.
    func loadMissing() async {
        for place in places where weather[place.id] == nil {
            let requested = units
            if let result = try? await WeatherService.weather(for: place, units: requested), requested == units,
               let still = places.first(where: { $0.id == place.id }),
               still.latitude == place.latitude, still.longitude == place.longitude {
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
