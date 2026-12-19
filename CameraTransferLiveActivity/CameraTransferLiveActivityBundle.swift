import SwiftUI
import WidgetKit

// The widget extension only draws the Live Activity the app starts. It has no timeline widgets, no
// network code and no app group: everything it shows arrives in the activity's ContentState.

// A widget bundle's body cannot choose by OS version, so there are two bundles and the entry point picks one.
@main
struct CameraTransferLiveActivityEntry {
    static func main() {
        if #available(iOS 18.0, *) {
            CameraTransferLiveActivityBundleWithWatch.main()
        } else {
            CameraTransferLiveActivityBundle.main()
        }
    }
}

struct CameraTransferLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        ImportLiveActivityWidget()
    }
}

@available(iOS 18.0, *)
struct CameraTransferLiveActivityBundleWithWatch: WidgetBundle {
    var body: some Widget {
        ImportLiveActivityWidgetWithWatch()
    }
}
