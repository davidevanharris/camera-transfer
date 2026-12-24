import SwiftUI

/// Settings: the "Animal sounds" switch. On by default; the scene page is told when it changes (SceneScript.call).
struct AnimalSoundsSwitch: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            Toggle("Animal sounds", isOn: Binding(get: { model.animalSounds }, set: { model.setAnimalSounds($0) }))
        } header: {
            Text("Sounds")
        } footer: {
            Text("Real recordings of the animals. Tap an animal to hear it call. Some animals have no recording yet. They open their mouths and make no sound.")
        }
    }
}

/// Settings: who recorded each animal's call, its licence and where it came from. Plain text, no links.
/// Nothing is shown when the app has no recordings.
struct AnimalSoundsCredits: View {
    private let lines: [String] = AnimalSounds.credits(from: AnimalSounds.indexData())

    var body: some View {
        if !lines.isEmpty {
            Section {
                ForEach(lines, id: \.self) { line in
                    Text(line).font(.footnote)
                }
            } header: {
                Text("Animal sounds")
            } footer: {
                Text("These are real recordings, shared by the people named. \"A close relative\" means a recording of a similar animal, because none was found of this one.")
            }
        }
    }
}
