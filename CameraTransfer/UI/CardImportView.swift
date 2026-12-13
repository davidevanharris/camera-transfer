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
        Form {
            Section {
                Text("This camera has no wireless route in the app. Use its memory card in a card reader, or connect the camera with a USB cable in its USB / mass-storage mode. Either way the Import tab finds it automatically (or pick it there with Choose folder...).")
            }
            .font(.subheadline)
            Section {
                Button(action: openImporter) {
                    Label("Import from card or USB", systemImage: "externaldrive")
                }
            }
        }
        .navigationTitle(camera.displayName)
    }
}
