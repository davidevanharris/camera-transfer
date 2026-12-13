import Foundation

/// Named points in the import pipeline where the deep-test harness can end the app abruptly or
/// make the card disappear, to test resume. Only in Debug builds, and only when the app was launched
/// with `-DeepTest` (see UI/Debug/DeepTestHarness.swift); compiled out of Release builds and inert
/// otherwise. Never changes what an import does.
enum ImportTestHooks {
    @inline(__always)
    static func checkpoint(_ name: String) {
        #if DEBUG
        DeepTestFaults.hit(name)
        #endif
    }

    /// Free space to report instead of the real figure (deep tests of the low-space path only).
    static var freeSpaceOverride: Int64? {
        #if DEBUG
        return DeepTestFaults.freeSpaceOverride
        #else
        return nil
        #endif
    }
}
