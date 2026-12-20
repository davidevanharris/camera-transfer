import SwiftUI

// The Apple Watch companion of Photo Super App. It shows what the iPhone app is doing (an import, a
// download, analysis), lets you pause, resume or end an import, and lists camera batteries.
//
// It has no network code of any kind: everything arrives from the paired iPhone over WatchConnectivity
// (see WatchSessionClient.swift). The words and rules live in WatchShared/ and are unit-tested there.

@main
@MainActor
struct CameraTransferWatchApp: App {
    @State private var store = WatchStore()

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(store)
        }
    }
}
