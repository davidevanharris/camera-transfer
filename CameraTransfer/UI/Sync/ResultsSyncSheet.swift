import SwiftUI

/// Share Results Between Devices as a sheet, from Cull's and Best Photos' More menus (the same page as in
/// Settings).
struct ResultsSyncSheet: View {
    let close: () -> Void

    var body: some View {
        NavigationStack {
            ResultsSyncPage()
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { CloseButton(action: close) }
                }
        }
    }
}
