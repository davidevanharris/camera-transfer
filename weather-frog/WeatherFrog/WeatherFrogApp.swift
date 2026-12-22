import SwiftUI

@main
struct WeatherFrogApp: App {
    @State private var model = AppModel()
    /// Screenshot runs can open on another tab with the launch argument "-startTab 1".
    @State private var tab = min(max(UserDefaults.standard.integer(forKey: "startTab"), 0), 3)
    @Environment(\.scenePhase) private var scenePhase
    private let location = LocationManager()

    var body: some Scene {
        WindowGroup {
            TabView(selection: $tab) {
                HomeView(openPlaces: { tab = 3 }, openPlan: { tab = 1 })
                    .tabItem { Label("Forecast", systemImage: "cloud.sun.fill") }
                    .tag(0)
                PlanView()
                    .tabItem { Label("Plan", systemImage: "figure.hiking") }
                    .tag(1)
                RadarView()
                    .tabItem { Label("Radar", systemImage: "map.fill") }
                    .tag(2)
                PlacesView(onSelect: { tab = 0 })
                    .tabItem { Label("Places", systemImage: "mappin.and.ellipse") }
                    .tag(3)
            }
            .environment(model)
            .task {
                location.onLocation = { latitude, longitude, name, region in
                    model.isFindingPlace = false
                    model.updateCurrentLocation(latitude: latitude, longitude: longitude, name: name, region: region)
                }
                location.onGaveUp = { model.isFindingPlace = false }
                // With no place yet, say the app is looking for one; only say "No place yet" once it has given up.
                if model.selectedPlace == nil && !location.isDenied {
                    model.isFindingPlace = true
                    Task {
                        try? await Task.sleep(for: .seconds(30))
                        model.isFindingPlace = false
                    }
                }
                location.start()
                WatchLink.shared.start()
                sendPlaceToWatch()
                await model.refresh(force: false)
                // Keep the forecast fresh while the app stays open.
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(600))
                    await model.refresh(force: false)
                }
            }
            .onChange(of: model.selectedPlace) { _, _ in sendPlaceToWatch() }
            .onChange(of: model.units) { _, _ in sendPlaceToWatch() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    location.start()
                    sendPlaceToWatch()
                    Task { await model.refresh(force: false) }
                }
            }
        }
    }

    /// The Apple Watch app shows the forecast for the place the phone last showed.
    private func sendPlaceToWatch() {
        guard let place = model.selectedPlace else { return }
        WatchLink.shared.send(WatchPlaceContext(name: place.name, latitude: place.latitude,
                                                longitude: place.longitude, units: model.units))
    }
}
