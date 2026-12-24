import SwiftUI

/// The import-session picker of "An Import" (rules in BestOfDayImportChoice). Shared by BestOfDayView's setup
/// and Ranked Days and Cards.
struct BestOfDayImportPicker: View {
    let sessions: [CullPhotosLibrary.ImportSession]
    @Binding var index: Int

    var body: some View {
        if sessions.isEmpty {
            Text(BestOfDayImportChoice.emptyText).foregroundStyle(.secondary)
        } else {
            Picker("Import", selection: $index) {
                ForEach(Array(sessions.enumerated()), id: \.offset) { offset, session in
                    Text(BestOfDayImportChoice.label(session)).tag(offset)
                }
            }
        }
    }
}
