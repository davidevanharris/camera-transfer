import SwiftUI

@main
struct CameraTransferApp: App {
    init() {
        // Screenshot mode only (launch argument -SampleScreen): sample settings before anything reads them.
        SampleData.prepareDefaults()
        AppDefaults.registerAndPrepare()
        AutoTransferSettings.register()
        _ = PhoneBatteryMonitor.shared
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
            if let screen = SampleMode.screen {
                SampleScreenHost(screen: screen)
            } else {
                RootView()
            }
        }
    }
}
