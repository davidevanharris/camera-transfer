import SwiftUI

@main
struct WeatherFrogWatchApp: App {
    @State private var model = WatchModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(model)
                .task {
                    model.start()
                    // Keep the forecast fresh while the app stays open.
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(900))
                        await model.refresh(force: false)
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        model.checkPhone()
                        Task { await model.refresh(force: false) }
                    }
                }
        }
    }
}
