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
                    Toggle("Dress the frog for the weather",
                           isOn: Binding(get: { model.dressFrog }, set: { model.setDressFrog($0) }))
                } header: {
                    Text("The frog")
                } footer: {
                    Text("Sunglasses in the sun, a rain hat in the rain, a wool hat and scarf in the snow.")
                }

                Section {
                    frogRow(title: "A different frog each day", latin: nil, id: nil)
                    ForEach(FrogSpecies.all) { species in
                        frogRow(title: species.common, latin: species.latin, id: species.id)
                    }
                } header: {
                    Text("Which frog")
                } footer: {
                    Text("All eight are Central American species. Tap the frog on the forecast to see the next one.")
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

    private func frogRow(title: String, latin: String?, id: String?) -> some View {
        Button {
            model.setFrogChoice(id)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    if let latin {
                        Text(latin).font(.subheadline).italic().foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if model.frogChoice == id {
                    Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(model.frogChoice == id ? .isSelected : [])
    }
}
