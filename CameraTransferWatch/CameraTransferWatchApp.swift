import SwiftUI

@main
struct CameraTransferWatchApp: App {
    @State private var model = WatchRemoteModel()

    var body: some Scene {
        WindowGroup {
            WatchRemoteView(model: model)
        }
    }
}
