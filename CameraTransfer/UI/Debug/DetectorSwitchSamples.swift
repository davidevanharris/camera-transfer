import SwiftUI

// Screenshot mode only (inert unless the app is launched with `-SampleScreen detector-switch`): Cull Options ›
// Subject detector in its three states, with Pretrained start shown as not in this build. Nothing is stored: each
// state has its own constant selection.

@MainActor
enum DetectorSwitchSamples {
    /// In the sample, In-house is "bundled" and Pretrained start is not.
    static func isAvailable(_ choice: SubjectDetectorChoice) -> Bool {
        choice != .pretrainedStart
    }

    static func view() -> some View {
        NavigationStack {
            Form {
                SubjectDetectorSection(selection: .constant(SubjectDetectorChoice.builtIn.rawValue),
                                       isAvailable: isAvailable, header: "Built-in chosen")
                SubjectDetectorSection(selection: .constant(SubjectDetectorChoice.inHouse.rawValue),
                                       isAvailable: isAvailable, header: "In-house chosen")
                SubjectDetectorSection(selection: .constant(SubjectDetectorChoice.inHouse.rawValue),
                                       isAvailable: isAvailable,
                                       note: SubjectDetectorCenter.Fallback.couldNotLoad.line(for: .inHouse),
                                       header: "In-house chosen, last run fell back")
            }
            .navigationTitle("Subject Detector")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
