import SwiftUI

struct ConnectionInstructionsView: View {
    let camera: CameraModel
    @Binding var isExpanded: Bool

    var body: some View {
        DisclosureCard(title: "How to connect", symbol: "wifi", isExpanded: $isExpanded) {
            StepList(steps: steps)
            if let note {
                Footnote(note)
            }
        }
    }

    static func steps(for camera: CameraModel) -> [String] {
        switch camera {
        case .ricoh:
            // The Ricoh tab uses RicohPairingView instead; kept for completeness.
            return RicohPairingView.steps
        case .olympus:
            return olympusSteps(name: "OM-3", folder: CameraModel.olympus.folderName)
        case .om5:
            return olympusSteps(name: "OM-5", folder: CameraModel.om5.folderName)
        case .sony, .djiAction6:
            return []
        }
    }

    static func olympusSteps(name: String, folder: String) -> [String] {
        [
                "On the \(name), open MENU › Setup (wrench) › Wi-Fi/Bluetooth settings and start the connection to a smartphone. The camera shows its network name and password (choose the private / Wi-Fi option if asked).",
                "Join that network in iOS Settings › Wi-Fi, or tap Scan the camera's QR code here. iOS may say \u{201C}No Internet Connection\u{201D}: that is expected, stay connected.",
                "Come back and tap Connect. If iOS asks to find devices on your local network, tap Allow.",
                "Choose photos and tap Download. They are saved in Files › On My iPhone › Camera Transfer › \(folder).",
                "Auto-transfer works too. The \(name) doesn't report its battery, so the setting \u{201C}Allow when camera battery is unknown\u{201D} decides."
        ]
    }

    private var steps: [String] { ConnectionInstructionsView.steps(for: camera) }

    private var note: String? {
        switch camera {
        case .ricoh:
            return "The app turns on the GR IV's Wi-Fi over Bluetooth."
        case .olympus:
            return nil
        case .om5:
            return "These steps are the OM-3's and haven't been tried on an OM-5 yet. The app checks which model answers, so OM-3 and OM-5 files never mix."
        case .sony, .djiAction6:
            return nil
        }
    }
}
