import Foundation

/// How the pill (and the Activity list) show the controls that ask first.
///
/// One control that asks first (End Import…) is a plain button: its confirmation is the alert, so a menu with
/// a single item only adds a step, and a menu inside a pill or list row that is rebuilt for every progress
/// update closes again a moment after it opens. Several would need a menu.
enum ActivityControlsLayout: Equatable {
    case none
    case button(ActivityControl)
    case menu([ActivityControl])

    static func make(askFirst: [ActivityControl]) -> ActivityControlsLayout {
        switch askFirst.count {
        case 0: return .none
        case 1: return .button(askFirst[0])
        default: return .menu(askFirst)
        }
    }
}
