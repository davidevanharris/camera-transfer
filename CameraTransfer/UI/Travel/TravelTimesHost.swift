import SwiftUI

/// Fix Times as a navigation destination: the model is made once, when the screen first shows. Making it reads
/// the stored runs (a file that grows with every run, with each photo's old and new date), and a destination
/// written in a parent's body was made again on the main thread at every redraw of the parent (Library Tools
/// while a job reports progress, the Import tab while an import runs).
struct TravelTimesHost: View {
    let makeModel: @MainActor () -> TravelTimesModel
    var autoPreview = false
    @State private var model: TravelTimesModel?

    var body: some View {
        Group {
            if let model {
                TravelTimesView(model: model, autoPreview: autoPreview)
            } else {
                Color.clear
            }
        }
        .onAppear {
            if model == nil { model = makeModel() }
        }
    }
}
