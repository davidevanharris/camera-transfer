import SwiftUI

/// Screenshot mode (`-SampleScreen photo-coach`, `learn-photography`): the coach card for a made-up photo
/// and "Your Photography" on Learn's sample profile. The app's own rules write the advice (never the
/// on-device model), so the screens are the same on every device. Every number is invented.
@MainActor
enum PhotoCoachSamples {
    /// A blurred heron at 1/250 s and 600 mm equivalent (made up).
    static func facts() -> PhotoCoachFacts {
        var facts = PhotoCoachFacts()
        facts.cameraName = "Sample camera"
        facts.focalLength = 300
        facts.focalLength35 = 600
        facts.exposureTime = 1.0 / 250
        facts.fNumber = 6.3
        facts.iso = 800
        facts.program = .aperturePriority
        facts.format = .raw
        facts.analysed = true
        facts.subjectKind = .animal
        facts.subjectNoun = "heron"
        facts.subjectFound = true
        facts.subjectArea = 0.12
        facts.subjectCentreX = 0.4
        facts.subjectCentreY = 0.5
        facts.motionBlurred = true
        facts.eyes = .open
        facts.clippedHighlights = 0.01
        facts.clippedShadows = 0
        facts.horizonTilt = 2.4
        return facts
    }

    @ViewBuilder
    static func photoCoach() -> some View {
        NavigationStack {
            ScrollView {
                PhotoCoachCard(facts: facts(), coach: RuleBasedPhotoCoach())
                    .padding(Spacing.screen)
            }
            .navigationTitle(PhotoCoachWording.cardTitle)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder
    static func review() -> some View {
        NavigationStack {
            LearnPhotographyReviewView(model: LearnSamples.makeModel(empty: false).0, coach: RuleBasedPhotoCoach())
        }
    }
}
