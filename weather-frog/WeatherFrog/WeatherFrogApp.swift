import SwiftUI

@main
struct WeatherFrogApp: App {
    @State private var model = AppModel()
    @State private var tab = 0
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
                    .tabItem { Label("Radar", systemImage: "dot.radiowaves.left.and.right") }
                    .tag(2)
                PlacesView(onSelect: { tab = 0 })
                    .tabItem { Label("Places", systemImage: "list.bullet") }
                    .tag(3)
                SettingsView()
                    .tabItem { Label("Settings", systemImage: "gearshape") }
                    .tag(4)
            }
            .environment(model)
            .task {
                location.onLocation = { latitude, longitude, name, region in
                    model.updateCurrentLocation(latitude: latitude, longitude: longitude, name: name, region: region)
                }
                location.start()
                await model.refresh(force: false)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    location.start()
                    Task { await model.refresh(force: false) }
                }
            }
        }
    }
}
