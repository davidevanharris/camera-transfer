import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Shown in a sheet, so it needs its own way out.
    var showsDone = false
    @State private var shownAnimal: Animal?

    /// The speed setting in words.
    static func speedName(_ speed: Double) -> String {
        switch speed {
        case ..<0.75: return "Very slow"
        case ..<1.25: return speed == 1 ? "Gentle (the usual speed)" : "Slow"
        case ..<2: return "Moderate"
        case ..<2.75: return "Lively"
        default: return "Fast"
        }
    }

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
                    ForEach(model.cardOrder, id: \.self) { id in
                        HStack {
                            Text(ForecastCards.title(id))
                            Spacer()
                            Button {
                                model.moveCard(id, by: -1)
                            } label: {
                                Image(systemName: "arrow.up").frame(width: 44, height: 44)
                            }
                            .disabled(model.cardOrder.first == id)
                            .accessibilityLabel("Move \(ForecastCards.title(id)) up")
                            Button {
                                model.moveCard(id, by: 1)
                            } label: {
                                Image(systemName: "arrow.down").frame(width: 44, height: 44)
                            }
                            .disabled(model.cardOrder.last == id)
                            .accessibilityLabel("Move \(ForecastCards.title(id)) down")
                        }
                        .buttonStyle(.borderless)
                    }
                } header: {
                    Text("Forecast order")
                } footer: {
                    Text("The order of the cards under the animals.")
                }

                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Animal movement speed")
                        Slider(value: Binding(get: { model.animationSpeed }, set: { model.setAnimationSpeed($0) }),
                               in: 0.25...3, step: 0.25) {
                            Text("Animal movement speed")
                        } minimumValueLabel: {
                            Image(systemName: "tortoise").accessibilityHidden(true)
                        } maximumValueLabel: {
                            Image(systemName: "hare").accessibilityHidden(true)
                        }
                        .accessibilityValue(Self.speedName(model.animationSpeed))
                        Text(Self.speedName(model.animationSpeed))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .disabled(model.calmScene)
                    Toggle("Keep the scene still",
                           isOn: Binding(get: { model.calmScene }, set: { model.setCalmScene($0) }))
                } header: {
                    Text("Movement")
                } footer: {
                    Text("Each animal moves in its own way, and differently in each kind of weather. Keeping the scene still also stops the rain and snow falling.")
                }

                Section {
                    ForEach(AnimalLibrary.kinds + [AnimalLibrary.wildcardKind], id: \.self) { kind in
                        let members = AnimalLibrary.all.filter { $0.kind == kind }
                        if !members.isEmpty {
                            DisclosureGroup(AnimalLibrary.title(for: kind)) {
                                ForEach(members) { animal in
                                    Button { shownAnimal = animal } label: {
                                        HStack(spacing: 12) {
                                            if let image = SpriteStore.image(for: animal, mood: .sunny) {
                                                Image(uiImage: image).resizable().scaledToFit().frame(width: 56, height: 56)
                                                    .accessibilityHidden(true)
                                            }
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(animal.common).foregroundStyle(.primary)
                                                Text(animal.latin).font(.subheadline).italic().foregroundStyle(.secondary)
                                            }
                                            Spacer(minLength: 0)
                                            if model.seenAnimals.contains(animal.id) {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .foregroundStyle(.green)
                                                    .accessibilityLabel("Met")
                                            }
                                        }
                                    }
                                    .accessibilityElement(children: .combine)
                                    .accessibilityHint("Shows this animal's outfits")
                                }
                            }
                        }
                    }
                } header: {
                    Text("The animals")
                } footer: {
                    Text("Two to four animals turn up each hour, dressed for the weather. Seven kinds take turns, plus a guest each day. A tick marks the ones you have met. \(AnimalLibrary.illustrationCount) illustrations so far. You have met \(model.seenAnimals.count) of \(AnimalLibrary.all.count) animals.")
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
                    Text("Weather Frog has no accounts, ads or tracking. Your location is sent to the weather sources above to fetch a forecast, and to Apple to name the place and draw the radar map. Only places in or near the United States are sent to the US National Weather Service.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .sheet(item: $shownAnimal) { animal in
                AnimalCardView(animal: animal, mood: .sunny)
            }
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
