import SwiftUI

@main
struct CameraTransferApp: App {
    init() {
        AppDefaults.registerAndPrepare()
        AutoTransferSettings.register()
        _ = PhoneBatteryMonitor.shared
        // Lets the Apple Watch app send remote-control commands through this iPhone.
        WatchRelay.shared.activate()
        // Recreate the Bluetooth central at launch only if a Ricoh was paired before, so that
        // CoreBluetooth state restoration works and new users are not asked for Bluetooth up front.
        if RicohBLE.shared.rememberedID != nil {
            RicohBLE.shared.activate()
        }
        // Make sure the camera folders exist so they show up in the Files app straight away.
        for camera in CameraModel.allCases {
            LibraryStore.shared.folder(for: camera)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}
