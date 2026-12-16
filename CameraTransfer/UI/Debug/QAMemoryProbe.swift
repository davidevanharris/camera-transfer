#if DEBUG
import Foundation
import Darwin

/// QA only (tools/qa-deep, `-SampleScreen … -QAMemoryPhases 1`): logs the app's footprint (phys_footprint,
/// the number the system's memory limit uses) at labelled points of a sample Cull screen, to
/// Documents/qamem.txt. It runs only in sample mode with that launch argument; nothing in release builds
/// and nothing in normal use.
///   launch      before the sample session exists
///   analysis    while the session analyses the card (maximum)
///   settled     from 5 s after the analysis finished (maximum and last)
@MainActor
enum QAMemoryProbe {
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    static func run(app: AppModel, scene: String) async {
        guard ProcessInfo.processInfo.arguments.contains("-QAMemoryPhases") else { return }
        let started = Date()
        var launchMax = 0.0, analysisMax = 0.0, settledMax = 0.0, settledLast = 0.0, overall = 0.0
        var analysisStart: Date?, analysisEnd: Date?
        var sawAnalysis = false
        while Date().timeIntervalSince(started) < 40 {
            let mb = footprintMB()
            overall = max(overall, mb)
            if let session = app.sampleCullSession {
                let total = session.progressTotal, done = session.progressDone
                if total > 0 && done < total {
                    sawAnalysis = true
                    if analysisStart == nil { analysisStart = Date() }
                    analysisMax = max(analysisMax, mb)
                } else if total > 0 || sawAnalysis {
                    if analysisEnd == nil { analysisEnd = Date() }
                    if Date().timeIntervalSince(analysisEnd ?? Date()) >= 5 {
                        settledMax = max(settledMax, mb)
                        settledLast = mb
                    } else {
                        analysisMax = max(analysisMax, mb)
                    }
                } else {
                    launchMax = max(launchMax, mb)
                }
            } else {
                launchMax = max(launchMax, mb)
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        let seconds: Double = {
            guard let a = analysisStart else { return 0 }
            return (analysisEnd ?? Date()).timeIntervalSince(a)
        }()
        let line = String(format: "QAMEM|%@|launch=%.0f|analysisMax=%.0f|settledMax=%.0f|settledLast=%.0f|overall=%.0f|analysisSeconds=%.1f|sawAnalysis=%@\n",
                          scene, launchMax, analysisMax, settledMax, settledLast, overall, seconds, sawAnalysis ? "yes" : "no")
        if let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            try? Data(line.utf8).write(to: folder.appendingPathComponent("qamem.txt"), options: .atomic)
        }
        print(line)
    }
}
#endif
