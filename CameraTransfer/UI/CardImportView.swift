import SwiftUI

// The old "Import from card or USB" flow was replaced by the Import tab (UI/Import). The DJI screen
// stays here and points at the importer.

/// DJI Osmo Action 6: no wireless route yet, so the import flow is the whole screen.
struct DJICameraView: View {
    /// Opens the Import tab.
    let openImporter: () -> Void

    var body: some View {
        Form {
            Section {
                Text("Wireless transfer from the Osmo Action 6 works only through DJI's Mimo app, so it is not supported here yet.")
                Text("Use the microSD card in a card reader, or connect the camera with a USB-C cable and turn on USB Mode on the camera (swipe down > Settings > USB Mode). Either way the Import tab finds it automatically (or pick it there with Choose folder...).")
                Text("The camera must have been activated once in the DJI Mimo app; that is a one-time step the camera requires.")
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            Section {
                Button(action: openImporter) {
                    Label("Import from card or USB", systemImage: "externaldrive")
                }
            }
        }
        .navigationTitle(CameraModel.djiAction6.displayName)
    }
}
