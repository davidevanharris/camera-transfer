import SwiftUI
import UserNotifications

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Shown in a sheet, so it needs its own way out.
    var showsDone = false
    @State private var shownAnimal: Animal?
    /// True when the morning forecast is switched on but notifications are not allowed for the app.
    @State private var notificationsOff = false

    /// How many of today's library animals have been met (old ids from earlier versions are not counted).
    static func metCount(_ seen: Set<String>, library: [Animal] = AnimalLibrary.all) -> Int {
        library.filter { seen.contains($0.id) }.count
    }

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
                    Text("A message each morning with the weather for \(model.places.first?.name ?? "your first place"). It uses the last forecast the app got, so open the app now and then.\(notificationsOff ? " Notifications are turned off for Weather Frog. A grown-up can turn them on in the Settings app." : "")")
                }

                Section {
                    Picker("Art style", selection: Binding(get: { ArtStyle(rawValue: model.artStyle) ?? .storybook },
                                                           set: { model.setArtStyle($0.rawValue) })) {
                        ForEach(ArtStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.navigationLink)
                } footer: {
                    Text("\((ArtStyle(rawValue: model.artStyle) ?? .storybook).about) Changes the scene on Forecast. The animals and places stay the same.")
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
                    Text("The order of the cards under the scene.")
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
                    Text("The animals move like they do in the wild. Keeping the scene still also stops the rain and snow.")
                }

                Section {
                    ForEach(AnimalLibrary.landscapes) { land in
                        let members = AnimalLibrary.members(of: land)
                        if !members.isEmpty {
                            DisclosureGroup {
                                ForEach(members) { animal in
                                    Button { shownAnimal = animal } label: {
                                        HStack(spacing: 12) {
                                            AnimalPicture(animal: animal, cell: 0, size: 56)
                                                .accessibilityHidden(true)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(animal.common).foregroundStyle(.primary)
                                                Text(animal.latin).font(.subheadline).italic().foregroundStyle(.secondary)
                                                Text(animal.statusText).font(.footnote).foregroundStyle(.secondary)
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
                                    .accessibilityHint("Opens Learn more")
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(land.title)
                                    Text(land.place).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    Text("The animals")
                } footer: {
                    Text("Each day the app shows one place and one to three animals that live there, or once did. A check mark shows the animals you have met. You have met \(Self.metCount(model.seenAnimals)) of \(AnimalLibrary.all.count) animals.")
                }

                Section {
                    GrownUpLink("Forecast and air quality: Open-Meteo (CC BY 4.0)", address: "https://open-meteo.com/")
                    GrownUpLink("Radar: RainViewer", address: "https://www.rainviewer.com/")
                    GrownUpLink("Warnings: US National Weather Service", address: "https://www.weather.gov/")
                } header: {
                    Text("Weather data")
                } footer: {
                    Text("Weather Frog uses these free sources. Official warnings are only for places in the United States. A grown-up can open these pages.")
                }

                Section("Privacy") {
                    Text("Weather Frog has no accounts, ads or tracking. To get the weather, your location goes to the weather sources above, and to Apple to name the place and draw the map. Only places in or near the United States go to the US National Weather Service. Real photos of the animals come from Wikimedia Commons when you open Learn more.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            // Waits for the person's answer to the system question, and returns at once if it was already given.
            .task(id: model.morningBriefing) {
                guard model.morningBriefing else {
                    notificationsOff = false
                    return
                }
                let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
                notificationsOff = !granted
            }
            .sheet(item: $shownAnimal) { animal in
                LearnMoreView(animal: animal)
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
