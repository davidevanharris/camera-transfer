import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            Form {
                Section("Units") {
                    Picker("Units", selection: Binding(get: { model.units }, set: { model.setUnits($0) })) {
                        ForEach(Units.allCases) { unit in
                            Text(unit.title).tag(unit)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section {
                    ForEach(AnimalLibrary.kinds + [AnimalLibrary.wildcardKind], id: \.self) { kind in
                        let members = AnimalLibrary.all.filter { $0.kind == kind }
                        if !members.isEmpty {
                            DisclosureGroup(kind == AnimalLibrary.wildcardKind ? "Wildcard guests" : "\(kind)s") {
                                ForEach(members) { animal in
                                    HStack(spacing: 12) {
                                        if let image = SpriteStore.image(for: animal, mood: .sunny) {
                                            Image(uiImage: image).resizable().scaledToFit().frame(width: 56, height: 56)
                                                .accessibilityHidden(true)
                                        }
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(animal.common)
                                            Text(animal.latin).font(.subheadline).italic().foregroundStyle(.secondary)
                                        }
                                    }
                                    .accessibilityElement(children: .combine)
                                }
                            }
                        }
                    }
                } header: {
                    Text("The animals")
                } footer: {
                    Text("Two to four animals turn up each hour, dressed for the weather. Seven kinds take turns, plus a wildcard guest each day. \(AnimalLibrary.illustrationCount) illustrations so far. You have met \(model.seenAnimals.count) of \(AnimalLibrary.all.count) animals.")
                }

                Section {
                    Link("Forecast and air quality: Open-Meteo (CC BY 4.0)", destination: URL(string: "https://open-meteo.com/")!)
                    Link("Radar: RainViewer", destination: URL(string: "https://www.rainviewer.com/")!)
                    Link("Alerts: US National Weather Service", destination: URL(string: "https://www.weather.gov/")!)
                } header: {
                    Text("Weather data")
                } footer: {
                    Text("These sources are free for personal, non-commercial use. Official alerts cover the United States only.")
                }

                Section("Privacy") {
                    Text("Weather Frog has no accounts, ads or tracking. Your location is sent only to the weather sources above to fetch a forecast.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
        }
    }
}
