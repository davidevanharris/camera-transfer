import SwiftUI

struct PlacesView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var results: [Place] = []
    @State private var searching = false
    @State private var searchFailed = false
    @State private var searchActive = false
    @State private var showingSettings = false
    var onSelect: () -> Void

    var body: some View {
        NavigationStack {
            List {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    if model.places.isEmpty {
                        ContentUnavailableView("No places yet", systemImage: "mappin.and.ellipse",
                                               description: Text("Search for a city or town to add it."))
                    }
                    ForEach(model.places) { place in
                        Button {
                            model.select(place)
                            onSelect()
                        } label: {
                            PlaceRow(place: place, weather: model.weather[place.id],
                                     selected: place.id == model.selectedPlace?.id)
                        }
                        .buttonStyle(.plain)
                        .deleteDisabled(place.isCurrentLocation)
                    }
                    .onDelete { offsets in
                        for place in offsets.map({ model.places[$0] }) {
                            model.remove(place)
                        }
                    }
                    .onMove { model.move(from: $0, to: $1) }
                } else {
                    let typed = query.trimmingCharacters(in: .whitespaces)
                    if typed.count < 2 {
                        // One letter is not searched yet, so it cannot have "no matches".
                        Text("Type at least two letters.")
                            .foregroundStyle(.secondary)
                    } else if searching && results.isEmpty {
                        ProgressView().accessibilityLabel("Searching")
                    } else if results.isEmpty {
                        Text(searchFailed ? "Can't search right now. Check your internet connection." : "No places match \"\(typed)\". Check the spelling or try a nearby town.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(results) { place in
                        Button {
                            model.add(place)
                            query = ""
                            searchActive = false   // puts the keyboard away and brings the tab bar back
                            onSelect()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(place.name).font(.body.weight(.medium))
                                if !place.region.isEmpty {
                                    Text(place.region).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())   // the whole row answers a tap, not only the words
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("Places")
            // Always in view: a search field hidden until the list is pulled down is one nobody finds.
            .searchable(text: $query, isPresented: $searchActive, placement: .navigationBarDrawer(displayMode: .always), prompt: "City or town")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingSettings = true
                    } label: {
                        // The word, not a gear: a toolbar shows only the icon of a label, and people did not find it.
                        Text("Settings")
                    }
                }
                if !model.places.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) { EditButton() }
                }
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView(showsDone: true)
            }
            .task(id: query) {
                let text = query.trimmingCharacters(in: .whitespaces)
                guard text.count >= 2 else {
                    results = []
                    searching = false
                    searchFailed = false
                    return
                }
                searching = true
                try? await Task.sleep(nanoseconds: 350_000_000)
                if Task.isCancelled { return }
                let found = try? await WeatherService.searchPlaces(text)
                if Task.isCancelled { return }
                results = found ?? []
                searchFailed = found == nil
                searching = false
            }
            .task { await model.loadMissing() }
        }
    }
}

private struct PlaceRow: View {
    var place: Place
    var weather: Weather?
    var selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if place.isCurrentLocation {
                        Image(systemName: "location.fill").font(.footnote).foregroundStyle(.tint)
                    }
                    Text(place.name).font(.body.weight(.semibold))
                }
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if let weather {
                Image(systemName: weather.current.condition.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.title3)
                Text(Fmt.temp(weather.current.temperature))
                    .font(.title2.weight(.medium))
                    .monospacedDigit()
            }
            if selected {
                Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(.tint)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        // The region stays once the weather has loaded: two places can share a name.
        let location = place.isCurrentLocation ? "My location" : place.region
        guard let weather else { return location }
        return location.isEmpty ? weather.current.condition.title : "\(location) · \(weather.current.condition.title)"
    }
}
