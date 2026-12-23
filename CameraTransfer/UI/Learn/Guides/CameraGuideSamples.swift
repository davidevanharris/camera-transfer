import SwiftUI

/// Screenshot mode (`-SampleScreen guides`, `guide`, `guide-setup`, `guide-flow`, `guide-search`, `guide-sources`):
/// the bundled guides as they ship. Step ticks go to a throwaway defaults suite, so nothing is saved.
@MainActor
enum CameraGuideSamples {
    @ViewBuilder
    static func view(_ screen: SampleScreen) -> some View {
        let library = CameraGuideLibrary.shared
        let guide = library.guide(id: "om-3") ?? library.guides.first
        let situation = guide?.situations.first
        NavigationStack {
            switch screen {
            case .guide:
                if let guide { CameraGuideView(guide: guide) }
            case .guideSetup:
                if let guide, let situation { CameraGuideSituationView(guide: guide, situation: situation) }
            case .guideFlow:
                if let guide, let situation {
                    CameraGuideSetupFlowView(guide: guide, situation: situation, store: sampleStore(guide: guide, situation: situation))
                }
            case .guideSearch:
                CameraGuidesView(library: library, query: "pro capture")
            case .guideSources:
                // The OM-5 guide: its sources include one without a link.
                if let sources = library.guide(id: "om-5") ?? guide {
                    ScrollView {
                        CameraGuideSourceList(guide: sources)
                            .padding(Spacing.l)
                    }
                    .navigationTitle(CameraGuideWording.sourcesHeader)
                }
            default:
                CameraGuidesView(library: library)
            }
        }
    }

    /// A throwaway store with the first three steps ticked.
    private static func sampleStore(guide: CameraGuide, situation: CameraGuideSituation) -> CameraGuideSetupStore {
        let defaults = UserDefaults(suiteName: "CameraGuideSamples") ?? .standard
        let store = CameraGuideSetupStore(defaults: defaults)
        var flow = CameraGuideSetupFlow(guide: guide, situation: situation)
        flow.reset()
        for _ in 0..<min(3, flow.count) { flow.completeCurrent() }
        store.save(flow)
        return store
    }
}
