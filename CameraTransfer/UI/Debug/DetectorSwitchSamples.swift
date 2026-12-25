import SwiftUI

// Screenshot mode only (inert unless the app is launched with `-SampleScreen detector-switch`): Cull Settings ›
// Subject detector with the animal model chosen, Built-in chosen, a run that fell back, and a build without the
// model. Nothing is stored: each state has its own constant selection.

@MainActor
enum DetectorSwitchSamples {
    static func view() -> some View {
        NavigationStack {
            Form {
                SubjectDetectorSection(selection: .constant(SubjectDetectorChoice.animalModel.rawValue),
                                       isAvailable: { _ in true }, header: "Animal model chosen (the default)")
                SubjectDetectorSection(selection: .constant(SubjectDetectorChoice.builtIn.rawValue),
                                       isAvailable: { _ in true }, header: "Built-in chosen")
                SubjectDetectorSection(selection: .constant(SubjectDetectorChoice.animalModel.rawValue),
                                       isAvailable: { _ in true },
                                       note: SubjectDetectorCenter.Fallback.couldNotLoad.line(for: .animalModel),
                                       header: "Animal model chosen, last run fell back")
                SubjectDetectorSection(selection: .constant(SubjectDetectorChoice.builtIn.rawValue),
                                       isAvailable: { $0 == .builtIn }, header: "A build without the model")
            }
            .navigationTitle("Subject Detector")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
