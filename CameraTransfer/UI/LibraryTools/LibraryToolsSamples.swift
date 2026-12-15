import SwiftUI

/// Screenshot mode (`-SampleScreen library-…`): Library Tools as opened from Settings. They read the
/// simulator's Photos library (no sample data of their own).
@MainActor
enum LibraryToolsSamples {
    @ViewBuilder
    static func view(_ screen: SampleScreen) -> some View {
        NavigationStack {
            switch screen {
            case .librarySimilar:
                SimilarPhotosView()
            case .libraryCheck:
                LibraryCheckView()
            case .librarySubjects:
                SubjectAlbumsView()
            default:
                LibraryToolsView()
            }
        }
    }
}
