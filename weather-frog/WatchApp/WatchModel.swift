import Foundation
import Observation
import WatchConnectivity

/// Everything the watch shows: the place, its forecast and the day's animals.
/// The place comes from the iPhone app when it has shared one, otherwise from the watch's own location.
@MainActor
@Observable
final class WatchModel {
    enum PlaceState: Equatable {
        /// Waiting for the phone or the watch's location.
        case looking
        /// Neither the phone nor the watch's location gave a place.
        case none
        case ready
    }

    private(set) var place: Place?
    private(set) var units: Units
    private(set) var weather: Weather?
    private(set) var placeState: PlaceState = .looking
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    /// True when the units came from the phone's setting rather than the watch's region.
    private(set) var unitsFromPhone = false

    private let defaults: UserDefaults
    private let link = PhoneLink()
    private let location = LocationManager()
    private var started = false
    private static let contextKey = "phoneContext"
    /// The place the watch's own location last gave (name and rounded position), so the saved forecast shows at once.
    private static let ownPlaceKey = "ownPlace"
    /// Counts refreshes, so only the newest one ends the "loading" state.
    private var refreshCount = 0
    /// The place and units of the refresh that is running, so the same forecast is never fetched twice at once.
    private var loadingKey: String?
    /// The longest a refresh may take, so a stalled connection cannot leave the watch "loading" for ever.
    private static let refreshDeadline: Duration = .seconds(30)

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        units = Locale.current.measurementSystem == .us ? .imperial : .metric
        if let saved = defaults.dictionary(forKey: Self.contextKey), let context = WatchPlaceContext(dictionary: saved) {
            apply(context, save: false)
        } else if !location.isDenied, let saved = defaults.dictionary(forKey: Self.ownPlaceKey),
                  let own = WatchPlaceContext(dictionary: saved) {
            // No place from the phone: start from where the watch's own location last was, with its saved
            // forecast, while the location is looked up again.
            let here = Place(id: Place.currentLocationID, name: own.name, region: "",
                             latitude: own.latitude, longitude: own.longitude, isCurrentLocation: true)
            place = here
            placeState = .ready
            weather = WeatherService.cachedWeather(for: here, units: units)
        }
    }

    /// The day's animals, chosen exactly as the phone chooses them.
    func todayAnimals(at date: Date = Date()) -> [Animal] {
        DailyScene.scene(on: date).animals
    }

    func start() {
        guard !started else { return }
        started = true
        link.onContext = { [weak self] context in
            guard let self else { return }
            let changed = context.place.id != self.place?.id || context.units != self.units || self.weather == nil
            self.apply(context, save: true)
            if changed {
                Task { await self.refresh(force: true) }
            }
        }
        link.start()

        if place == nil || place?.isCurrentLocation == true {
            location.onLocation = { [weak self] latitude, longitude, name, _ in
                guard let self, self.place == nil || self.place?.isCurrentLocation == true else { return }
                let here = Place(id: Place.currentLocationID, name: name, region: "",
                                 latitude: WatchPlaceContext.rounded(latitude),
                                 longitude: WatchPlaceContext.rounded(longitude), isCurrentLocation: true)
                // The same spot again (the location can answer more than once): keep the forecast on screen.
                let moved = here.latitude != self.place?.latitude || here.longitude != self.place?.longitude
                self.place = here
                self.placeState = .ready
                if moved || self.weather == nil {
                    self.weather = WeatherService.cachedWeather(for: here, units: self.units)
                    self.errorMessage = nil
                }
                self.defaults.set(WatchPlaceContext(name: here.name, latitude: here.latitude, longitude: here.longitude,
                                                    units: self.units).dictionary, forKey: Self.ownPlaceKey)
                let force = moved || self.weather == nil
                Task { await self.refresh(force: force) }
            }
            location.start()
        }

        if place == nil {
            // Give the phone and the location a little while, then say plainly what to do. Keep asking the phone
            // for a minute, so a place chosen there shows up here without the watch app being opened again.
            Task { [weak self] in
                for second in 1...60 {
                    try? await Task.sleep(for: .seconds(1))
                    guard let self, self.place == nil else { return }
                    if second % 3 == 0 { self.link.check() }
                    if second == 12 { self.placeState = .none }
                }
            }
            if location.isDenied { placeState = .none }
        } else {
            Task { await refresh(force: false) }
        }
    }

    /// Looks again at what the phone last shared. Called whenever the watch app comes to the front.
    func checkPhone() {
        link.check()
    }

    private func apply(_ context: WatchPlaceContext, save: Bool) {
        // A new place or new units: never leave the old numbers under the new name.
        if context.place.id != place?.id || context.place.latitude != place?.latitude
            || context.place.longitude != place?.longitude || context.units != units {
            weather = WeatherService.cachedWeather(for: context.place, units: context.units)
            errorMessage = nil
        }
        place = context.place
        units = context.units
        unitsFromPhone = true
        placeState = .ready
        if save {
            defaults.set(context.dictionary, forKey: Self.contextKey)
        }
    }

    func refresh(force: Bool = true) async {
        guard let place else { return }
        if !force, let weather, Date().timeIntervalSince(weather.fetchedAt) < 600 { return }
        // A refresh nobody asked for never runs alongside another one.
        if !force, isLoading { return }
        if weather == nil, let saved = WeatherService.cachedWeather(for: place, units: units) {
            weather = saved
        }
        // The same forecast is already on its way (a second tap on "Try again", or the phone and the location
        // answering together): one request is enough.
        let key = "\(place.id)|\(place.latitude)|\(place.longitude)|\(units.rawValue)"
        if isLoading, loadingKey == key { return }
        refreshCount += 1
        let turn = refreshCount
        loadingKey = key
        isLoading = true
        // Only the newest refresh ends "loading": an older one finishing first must not hide that one is still running.
        defer {
            if turn == refreshCount {
                isLoading = false
                loadingKey = nil
            }
        }
        let requestedPlace = place
        let requestedUnits = units
        do {
            // The watch shows no air quality, so it does not ask for it. The fetch is stopped after a deadline,
            // which then counts as a failed try (the saved forecast stays, marked as not updated).
            let fetch = Task { try await WeatherService.weather(for: requestedPlace, units: requestedUnits, includeAir: false) }
            let deadline = Task {
                try? await Task.sleep(for: Self.refreshDeadline)
                if !Task.isCancelled { fetch.cancel() }
            }
            defer { deadline.cancel() }
            let result = try await fetch.value
            // The place or units changed while this loaded: a newer refresh will follow.
            guard requestedPlace.id == self.place?.id, requestedPlace.latitude == self.place?.latitude,
                  requestedPlace.longitude == self.place?.longitude, requestedUnits == units else { return }
            weather = result
            errorMessage = nil
        } catch {
            // The place or units changed while this loaded: this failure says nothing about the new forecast.
            guard requestedPlace.id == self.place?.id, requestedPlace.latitude == self.place?.latitude,
                  requestedPlace.longitude == self.place?.longitude, requestedUnits == units else { return }
            if weather == nil {
                errorMessage = "Could not get the weather. Check the connection and try again."
            } else if let saved = WeatherService.cachedWeather(for: requestedPlace, units: requestedUnits) {
                // Build the saved copy again, so "now" is the forecast hour that matches the clock,
                // and keep only the alerts that are still in force.
                var next = saved
                next.alerts = (weather?.alerts ?? []).filter { ($0.expires ?? .distantFuture) > Date() }
                next.isOffline = true
                weather = next
            } else {
                // No saved copy from the past two days: old numbers must not pass for today's.
                weather = nil
                errorMessage = "Could not get the weather. Check the connection and try again."
            }
        }
    }
}

/// Receives the place the iPhone app shows (see WatchLink.swift in the phone app).
final class PhoneLink: NSObject, WCSessionDelegate {
    var onContext: (@MainActor (WatchPlaceContext) -> Void)?

    func start() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    /// Reads what the phone last shared again, and asks a phone that is in reach to share its place now.
    func check() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let latest = session.receivedApplicationContext
        if !latest.isEmpty {
            deliver(latest)
        } else if session.isReachable {
            session.sendMessage(["wantPlace": true], replyHandler: { [weak self] reply in
                if !reply.isEmpty { self?.deliver(reply) }
            }, errorHandler: nil)
        }
    }

    private func deliver(_ dictionary: [String: Any]) {
        guard let context = WatchPlaceContext(dictionary: dictionary) else { return }
        Task { @MainActor in
            self.onContext?(context)
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let latest = session.receivedApplicationContext
        if !latest.isEmpty { deliver(latest) }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        deliver(applicationContext)
    }
}
