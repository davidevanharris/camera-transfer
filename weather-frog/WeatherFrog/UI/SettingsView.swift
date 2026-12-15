import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Shown in a sheet, so it needs its own way out.
    var showsDone = false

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
                    Toggle("Morning forecast at 7 AM",
                           isOn: Binding(get: { model.morningBriefing }, set: { model.setMorningBriefing($0) }))
                } footer: {
                    Text("A notification each morning for \(model.places.first?.name ?? "your first place"), written from the latest forecast the app has. Open the app now and then to keep it fresh.")
                }

                Section {
                    Toggle("Keep the scene still",
                           isOn: Binding(get: { model.calmScene }, set: { model.setCalmScene($0) }))
                } footer: {
                    Text("Stops the animals bobbing and the rain and snow falling.")
                }

                Section {
                    ForEach(AnimalLibrary.kinds + [AnimalLibrary.wildcardKind], id: \.self) { kind in
                        let members = AnimalLibrary.all.filter { $0.kind == kind }
                        if !members.isEmpty {
                            DisclosureGroup(AnimalLibrary.title(for: kind)) {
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
                    Text("These sources are free for personal, non-commercial use. Official alerts are shown for places in the United States only.")
                }

                Section("Privacy") {
                    Text("Weather Frog has no accounts, ads or tracking. Your location is sent only to the weather sources above to fetch a forecast.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                if showsDone {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
    }
}
