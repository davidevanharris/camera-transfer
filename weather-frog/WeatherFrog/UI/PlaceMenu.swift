import SwiftUI

// One-tap place switch (the place name on Forecast), and sharing the forecast from Settings.
// The words and the choices are plain functions so the tests can check them without the screen.

// MARK: - Place menu

enum PlaceMenu {
    /// One line of the menu under the place name.
    struct Row: Identifiable, Equatable {
        var id: String
        var title: String
        /// The place on screen now: it gets the check mark.
        var isSelected: Bool
        var isCurrentLocation: Bool
    }

    static let addOrChange = "Add or change places…"
    static let hint = "Shows your places. Pick one to see its weather."

    /// The saved places in their saved order. Two places with the same name also show their region.
    /// With nothing chosen yet, the first place is the one on screen (as `AppModel.selectedPlace`).
    static func rows(places: [Place], selectedID: String?) -> [Row] {
        let shown = places.contains { $0.id == selectedID } ? selectedID : places.first?.id
        return places.map { place in
            let twins = places.filter { $0.name == place.name }.count > 1
            let title: String
            if twins, place.isCurrentLocation {
                title = "\(place.name), my location"
            } else if twins, !place.region.isEmpty {
                title = "\(place.name), \(place.region)"
            } else {
                title = place.name
            }
            return Row(id: place.id, title: title, isSelected: place.id == shown, isCurrentLocation: place.isCurrentLocation)
        }
    }

    /// The place to switch to for a tapped row, or nil when it is already on screen (nothing to load again).
    static func choice(_ id: String, places: [Place], selectedID: String?) -> Place? {
        guard let row = rows(places: places, selectedID: selectedID).first(where: { $0.id == id }), !row.isSelected else { return nil }
        return places.first { $0.id == id }
    }

    /// What VoiceOver says for the place name.
    static func label(for place: Place) -> String {
        place.isCurrentLocation ? "\(place.name), your location" : place.name
    }
}

/// The place name at the top of Forecast. A tap lists the saved places; picking one shows its weather.
struct PlaceMenuButton: View {
    @Environment(AppModel.self) private var model
    var place: Place
    var openPlaces: () -> Void

    var body: some View {
        Menu {
            ForEach(PlaceMenu.rows(places: model.places, selectedID: model.selectedID)) { row in
                Button {
                    if let next = PlaceMenu.choice(row.id, places: model.places, selectedID: model.selectedID) {
                        model.select(next)
                    }
                } label: {
                    if row.isSelected {
                        Label(row.title, systemImage: "checkmark")
                    } else {
                        Text(row.title)
                    }
                }
                .accessibilityAddTraits(row.isSelected ? .isSelected : [])
            }
            Divider()
            Button(action: openPlaces) {
                Label(PlaceMenu.addOrChange, systemImage: "mappin.and.ellipse")
            }
        } label: {
            HStack(spacing: 6) {
                if place.isCurrentLocation {
                    Image(systemName: "location.fill").font(.footnote)
                }
                Text(place.name).font(.headline)
                Image(systemName: "chevron.down").font(.footnote.weight(.bold))
            }
            .foregroundStyle(.white)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(PlaceMenu.label(for: place))
        .accessibilityHint(PlaceMenu.hint)
    }
}

// MARK: - Share the forecast (Settings, for grown-ups)

enum ForecastShare {
    static let rowTitle = "Share today's forecast"
    static let gateExplanation = "This button sends the forecast to someone outside the app. A grown-up can type the answer to share it."
    static let gateAction = "Share"
    static let footer = "Sends today's forecast as words, in Messages or Mail. A grown-up answers a question first."
    static let footerNoForecast = "There is no forecast to share yet. Open Forecast first."

    /// "Portland: 61°, cloudy. A cloudy day. (Weather Frog)"
    static func text(placeName: String, temperature: String, condition: String, line: String) -> String {
        "\(placeName): \(temperature), \(condition.lowercased()). \(line) (Weather Frog)"
    }

    static func text(place: Place, weather: Weather, units: Units) -> String {
        text(placeName: place.name, temperature: Fmt.temp(weather.current.temperature),
             condition: weather.current.condition.title, line: FrogBrain.line(for: weather, units: units))
    }
}

/// The Settings section that shares today's forecast. Sharing leaves the app, so a grown-up is asked first.
struct ShareForecastSettings: View {
    @Environment(AppModel.self) private var model
    @State private var askingToShare = false
    @State private var sharing = false
    /// The grown-up answered right: share once the check has closed.
    @State private var passed = false

    private var ready: Bool { model.selectedPlace != nil && model.selectedWeather != nil }

    var body: some View {
        Section {
            Button { askingToShare = true } label: {
                Label(ForecastShare.rowTitle, systemImage: "square.and.arrow.up")
            }
            .disabled(!ready)
            .accessibilityHint("Asks a grown-up first")
            // The share sheet opens once the check has fully closed (`onDismiss`), not after a guessed delay: a
            // sheet asked for while another is still closing never appears, and the button then did nothing.
            .sheet(isPresented: $askingToShare, onDismiss: {
                if passed {
                    passed = false
                    sharing = true
                }
            }) {
                GrownUpGateView(url: nil, explanation: ForecastShare.gateExplanation, action: ForecastShare.gateAction) {
                    passed = true
                }
            }
            .sheet(isPresented: $sharing) {
                if let place = model.selectedPlace, let weather = model.selectedWeather {
                    ShareSheet(text: ForecastShare.text(place: place, weather: weather, units: model.units))
                        .presentationDetents([.medium, .large])
                }
            }
        } header: {
            Text("Share")
        } footer: {
            Text(ready ? ForecastShare.footer : ForecastShare.footerNoForecast)
        }
    }
}
