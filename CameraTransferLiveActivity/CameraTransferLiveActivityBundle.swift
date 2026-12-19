import SwiftUI
import WidgetKit

// The widget extension only draws the Live Activity the app starts. It has no timeline widgets, no
// network code and no app group: everything it shows arrives in the activity's ContentState.

@main
struct CameraTransferLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        if #available(iOS 18.0, *) {
            ImportLiveActivityWidgetWithWatch()
        } else {
            ImportLiveActivityWidget()
        }
    }
}
