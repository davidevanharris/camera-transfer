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

    /// Deep tests of a Photos change committed late (`-DeepTestHideInFlight <seconds>`): on resume,
    /// the assets of the change the app ended in are reported as not there yet for that long after
    /// the first look. Changes nothing else; inert outside deep tests.
    static func inFlightVisible(_ found: Set<String>) -> Set<String> {
        #if DEBUG
        if let seconds = DeepTestFaults.hideInFlightSeconds {
            let first = DeepTestFaults.firstInFlightLook
            if Date().timeIntervalSince(first) < seconds {
                if !found.isEmpty { DeepTest.log("hiding \(found.count) in-flight assets (late commit)") }
                return []
            }
        }
        #endif
        return found
    }

    /// Deep-test comparison only: hash RAW copies after the copy, as before streaming.
    static var checksumAfterCopy: Bool {
        #if DEBUG
        return DeepTest.isActive && DeepTest.value("DeepTestChecksumAfterCopy") == "YES"
        #else
        return false
        #endif
    }

    /// Units per Photos change block (deep-test measurements of the block size only).
    static var batchUnitsOverride: Int? {
        #if DEBUG
        return DeepTestFaults.batchUnitsOverride
        #else
        return nil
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
