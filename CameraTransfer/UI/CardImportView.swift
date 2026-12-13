import SwiftUI

// The old "Import from card or USB" flow was replaced by the Import tab (UI/Import). Every camera
// screen's "Import from card or USB" entry opens that tab.

/// A camera with no wireless route (none at present: the DJI Osmo Action 6 has its own screen in
/// DJIViews.swift): the Import tab is the whole route.
struct CardOnlyCameraView: View {
    let camera: CameraModel
    /// Opens the Import tab.
    let openImporter: () -> Void

    var body: some View {
        EmptyStateView(symbol: "sdcard",
                       title: "Use the memory card",
                       message: "This camera has no wireless connection in the app. Put its card in a card reader, or connect the camera by cable in its USB storage mode. The Import tab finds it by itself.") {
            Button(action: openImporter) {
                Label("Import from a card or USB", systemImage: "sdcard")
            }
            .buttonStyle(.dsPrimary)
        }
        .navigationTitle(camera.displayName)
    }
}
