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
        case "activities": return "Your activities"
        case "wear": return "What to wear"
        case "rain": return "Next 2 hours"
        case "hourly": return "Hourly"
        case "daily": return "14 days"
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
    /// The first-launch welcome has been seen (see FirstLaunch). Saved, so it shows once.
    var welcomed = false
    var units: Units = .imperial
    /// Activities pinned to the forecast screen.
    var favoriteActivities: [String] = ["walk", "run", "bike"]
    /// The order of the cards on the Forecast screen.
    var cardOrder: [String] = ForecastCards.defaultOrder
    /// Activities the person added themselves.
    var customActivities: [CustomActivity] = []
    /// Animals that have turned up so far.
    var seenAnimals: Set<String> = []
    /// Secret spots found so far, by landscape id, for the Animal album's map (see AnimalAlbum).
    var albumSpots: [String: [Int]] = [:]
    /// Stops the scene's movement (moving animals, falling rain).
    var calmScene = false
    /// "Animal sounds" in Settings: the animals' recorded calls in the scene. On unless switched off.
    var animalSounds = true
    /// How fast the animals move: 1 is the gentle default, 0.25 very slow, 3 lively.
    var animationSpeed: Double = 1
    /// The scene's art style (an ArtStyle raw value).
    var artStyle = "storybook"
    /// A notification each morning with the day's forecast for the first place in the list.
    var morningBriefing = false
    /// Look Outside diary: what the child saw out of the window on each of the last seven days, by day ("2026-12-16").
    var diary: [String: DiaryEntry] = [:]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "places"), let saved = Place.savedList(from: data) {
            places = saved
        }
        selectedID = defaults.string(forKey: "selectedID") ?? places.first?.id
        if FirstLaunch.welcomed(saved: defaults.bool(forKey: FirstLaunch.welcomedKey), hasPlaces: !places.isEmpty) { setWelcomed() }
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
        albumSpots = AnimalAlbum.load(from: defaults)
        calmScene = defaults.bool(forKey: "calmScene")
        animalSounds = defaults.object(forKey: AnimalSounds.defaultsKey) == nil ? true : defaults.bool(forKey: AnimalSounds.defaultsKey)
        artStyle = defaults.string(forKey: "artStyle") ?? "storybook"
        // "nature" was an earlier style; anyone who had picked it now gets the lifelike pictures.
        if artStyle == "nature" { artStyle = "photo" }
        if defaults.object(forKey: "animationSpeed") != nil {
            animationSpeed = Self.speed(defaults.double(forKey: "animationSpeed"))
        }
        morningBriefing = defaults.bool(forKey: "morningBriefing")
        diary = LookOutsideDiary.load(from: defaults)
        if let raw = defaults.string(forKey: "units"), let saved = Units(rawValue: raw) {
            units = saved
        } else {
            units = Locale.current.measurementSystem == .us ? .imperial : .metric
        }
        // The last saved forecast for the place on screen, asked for before anything else at launch and read off
        // the main thread, so it is there as the first screen appears and a fresh one then replaces it.
        if let place = selectedPlace {
            Task { [weak self] in await self?.showSavedCopy(of: place) }
        }
    }

    /// Shows the forecast saved on this device for `place` when it has none yet. The file is read and decoded off
    /// the main thread. Nothing is shown if the units changed, the place moved or left the list, or a forecast
    /// arrived while it was being read.
    private func showSavedCopy(of place: Place) async {
        guard weather[place.id] == nil else { return }
        let requested = units
        guard let saved = await WeatherService.savedWeather(for: place, units: requested),
              requested == units, weather[place.id] == nil,
              let still = places.first(where: { $0.id == place.id }),
              still.latitude == place.latitude, still.longitude == place.longitude else { return }
        weather[place.id] = saved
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
        errorMessage = nil   // an error belongs to the place that was on screen, not this one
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
        errorMessage = nil
        persist()
        rescheduleBriefing()
    }

    func move(from source: IndexSet, to destination: Int) {
        places.move(fromOffsets: source, toOffset: destination)
        persist()
        rescheduleBriefing()
    }

    /// The morning notification is for the first place in the list: queue it again from that place's latest
    /// forecast, or clear it when there is none yet (it is queued again once that place loads).
    private func rescheduleBriefing() {
        if let first = places.first, let latest = weather[first.id] {
            Briefing.schedule(for: latest, place: first, units: units, enabled: morningBriefing)
        } else {
            Briefing.cancelAll()
        }
    }

    func updateCurrentLocation(latitude: Double, longitude: Double, name: String, region: String) {
        // About a kilometre is plenty for a forecast: nothing more exact is kept or sent to the weather services.
        let latitude = WatchPlaceContext.rounded(latitude)
        let longitude = WatchPlaceContext.rounded(longitude)
        var here = Place(id: Place.currentLocationID, name: name, region: region,
                         latitude: latitude, longitude: longitude, isCurrentLocation: true)
        var refetch = false
        if let index = places.firstIndex(where: { $0.id == Place.currentLocationID }) {
            let old = places[index]
            let oldLatitude = WatchPlaceContext.rounded(old.latitude)
            let oldLongitude = WatchPlaceContext.rounded(old.longitude)
            let moved = abs(oldLatitude - latitude) > 0.025 || abs(oldLongitude - longitude) > 0.025
            if !moved {
                // Still the same spot: keep its coordinates, so a forecast that is loading right now stays valid.
                here.latitude = oldLatitude
                here.longitude = oldLongitude
                // The name lookup failed (no internet): keep the town name already saved.
                if name == LocationManager.fallbackName {
                    here.name = old.name
                    here.region = old.region
                }
                // A place saved by an earlier version was not rounded. Rounding it drops a forecast in flight, so ask again.
                refetch = oldLatitude != old.latitude || oldLongitude != old.longitude
            }
            places[index] = here
            if moved { weather[here.id] = nil }
        } else {
            places.insert(here, at: 0)
            if selectedID == nil { selectedID = here.id }
        }
        persist()
        if selectedPlace?.id == here.id, weather[here.id] == nil || refetch {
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
        animationSpeed = Self.speed(newValue)
        defaults.set(animationSpeed, forKey: "animationSpeed")
    }

    /// A speed the scene can use: 0.25 to 3. Not-a-number (a damaged setting) is the gentle default, because every
    /// animal position is multiplied by it and a position that is not a number stops the app.
    nonisolated static func speed(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0.25), 3) : 1
    }

    func setArtStyle(_ newValue: String) {
        artStyle = newValue
        defaults.set(newValue, forKey: "artStyle")
    }

    /// The welcome has been seen, or a place has been chosen: from now on, the plain "No place yet".
    func setWelcomed() {
        guard !welcomed else { return }
        welcomed = true
        defaults.set(true, forKey: FirstLaunch.welcomedKey)
    }

    func setCalmScene(_ newValue: Bool) {
        calmScene = newValue
        defaults.set(newValue, forKey: "calmScene")
    }

    func setAnimalSounds(_ newValue: Bool) {
        animalSounds = newValue
        defaults.set(newValue, forKey: AnimalSounds.defaultsKey)
        if !newValue { AnimalSoundPlayer.shared.stop() }   // switched off in the middle of a call: quiet at once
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

    /// Look Outside diary: keeps today's picture next to what the forecast for the place on screen says right now.
    func recordLookOutside(_ saw: SkyPicture, now: Date = Date()) {
        diary = LookOutsideDiary.recording(saw, in: diary, forecast: LookOutsideDiary.forecastSaid(selectedWeather, units: units), now: now)
        LookOutsideDiary.save(diary, to: defaults)
    }

    /// Settings: a grown-up empties the diary.
    func clearDiary() {
        diary = [:]
        LookOutsideDiary.save(diary, to: defaults)
    }

    func markSeen(_ animals: [Animal]) {
        let new = Set(animals.map(\.id)).subtracting(seenAnimals)
        guard !new.isEmpty else { return }
        seenAnimals.formUnion(new)
        defaults.set(Array(seenAnimals).sorted(), forKey: "seenAnimals")
    }

    /// Keeps the secret spots found in a landscape for the Animal album. Spots are only ever added.
    func noteSpots(_ found: Set<Int>, landscape: String) {
        let next = AnimalAlbum.adding(Array(found), landscape: landscape, to: albumSpots)
        guard next != albumSpots else { return }
        albumSpots = next
        AnimalAlbum.save(next, to: defaults)
    }

    // MARK: Loading

    func refresh(force: Bool = true) async {
        guard let place = selectedPlace else { return }
        // A copy that is marked "no internet", or was read from disk, is always worth another try.
        if !force, let cached = weather[place.id], !cached.isOffline, !cached.isCached,
           Date().timeIntervalSince(cached.fetchedAt) < 600 {
            return
        }
        // One request at a time for the same place and units: repeated "Try again" taps, pull to refresh, the app
        // coming back and the internet coming back all wait for the request already on its way instead of starting
        // another (and an older answer can then never land on top of a newer one).
        let key = Self.loadKey(place, units: units)
        if let running = loads[key] {
            await running.task.value
            return
        }
        let id = UUID()
        let task = Task { [weak self] in
            guard let self else { return }
            await self.fetch(place)
            if self.loads[key]?.id == id { self.loads[key] = nil }
        }
        loads[key] = (id, task)
        await task.value
    }

    /// Requests on their way, by place, where it is and units (see `refresh`).
    @ObservationIgnored private var loads: [String: (id: UUID, task: Task<Void, Never>)] = [:]

    nonisolated static func loadKey(_ place: Place, units: Units) -> String {
        "\(place.id)|\(place.latitude)|\(place.longitude)|\(units.rawValue)"
    }

    /// One forecast request for `place`, and what to do with the answer.
    private func fetch(_ place: Place) async {
        isLoading = true
        defer { isLoading = false }
        // Show the saved copy straight away while the fresh forecast loads.
        await showSavedCopy(of: place)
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
        } catch let error as URLError where error.code == .cancelled {
            // The same, as the network reports it: not a sign that the internet is down.
        } catch {
            if weather[place.id] == nil {
                // Only for the place on screen: an error for a place already left must not cover another one.
                if place.id == selectedPlace?.id {
                    errorMessage = "Check your internet connection, then try again."
                }
            } else {
                weather[place.id]?.isOffline = true
            }
        }
    }

    /// True when a place has no forecast, or only an old one: a saved copy, one marked "no internet",
    /// or one fetched more than half an hour ago.
    private func needsLoading(_ place: Place) -> Bool {
        guard let copy = weather[place.id] else { return true }
        return copy.isCached || copy.isOffline || Date().timeIntervalSince(copy.fetchedAt) > 1800
    }

    /// Fills in weather for places in the list that have none yet, or whose forecast has gone old.
    func loadMissing() async {
        // First the copies saved on this device, so the list has its numbers at once (and with no internet).
        for place in places where weather[place.id] == nil {
            await showSavedCopy(of: place)
        }
        // A place whose forecast is already on its way (`refresh`) is not asked for twice.
        for place in places where needsLoading(place) && loads[Self.loadKey(place, units: units)] == nil {
            let requested = units
            if let result = try? await WeatherService.weather(for: place, units: requested), requested == units,
               let still = places.first(where: { $0.id == place.id }),
               still.latitude == place.latitude, still.longitude == place.longitude {
                weather[place.id] = result
                if place.id == places.first?.id { rescheduleBriefing() }
            }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(places) {
            defaults.set(data, forKey: "places")
        }
        defaults.set(selectedID, forKey: "selectedID")
        if !places.isEmpty { setWelcomed() }
    }
}
