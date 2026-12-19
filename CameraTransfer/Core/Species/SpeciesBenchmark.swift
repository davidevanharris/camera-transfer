import Foundation
import CoreGraphics
import Darwin

// The benchmark row in Tuning: how fast and how heavy the species model is on THIS device. Text only; the images
// are generated gradients, no photo is read. Blocking: run it with `CullBlockingWork.perform(.analysis)`.

struct SpeciesBenchmarkResult: Sendable, Equatable {
    var loadSeconds: Double?
    var computeUnits: String?
    var runs: [Double]
    var medianMillis: Double?
    var p95Millis: Double?
    var memoryBeforeMB: Double?
    var memoryAfterMB: Double?
    var memoryPeakMB: Double?
    var thermal: String
    var failure: String?

    /// The lines shown (and copied): no photo content.
    var lines: [String] {
        if let failure { return ["Benchmark could not run: \(failure)"] }
        func mb(_ value: Double?) -> String { value.map { String(format: "%.0f MB", $0) } ?? "unknown" }
        return [
            "Load: " + (loadSeconds.map { String(format: "%.1f s", $0) } ?? "unknown") + " (includes first-time preparation)",
            "Compute units: " + (computeUnits ?? "unknown"),
            "Images: \(runs.count) generated 224 x 224 images",
            "Median: " + (medianMillis.map { String(format: "%.0f ms", $0) } ?? "unknown"),
            "95th percentile: " + (p95Millis.map { String(format: "%.0f ms", $0) } ?? "unknown"),
            "Memory before / after / peak: \(mb(memoryBeforeMB)) / \(mb(memoryAfterMB)) / \(mb(memoryPeakMB))",
            "Thermal state: \(thermal)"
        ]
    }
}

enum SpeciesBenchmark {
    static let imageCount = 20

    /// Median and 95th percentile (nearest rank) of a list of times; nil for an empty list.
    static func summarize(_ millis: [Double]) -> (median: Double, p95: Double)? {
        guard !millis.isEmpty else { return nil }
        let sorted = millis.sorted()
        let median = sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
        let rank = (95 * sorted.count + 99) / 100
        return (median, sorted[min(sorted.count, max(1, rank)) - 1])
    }

    static func thermalName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    /// Physical memory footprint of this app in MB (the number Xcode's memory gauge shows), or nil.
    static func footprintMB() -> Double? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : nil
    }

    /// A smooth coloured gradient, different for each `seed`.
    static func syntheticImage(seed: Int, side: Int = 224) -> CGImage? {
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let phase = Double(seed) / Double(imageCount)
        let colors = [CGColor(red: phase, green: 0.4, blue: 1 - phase, alpha: 1), CGColor(red: 1 - phase, green: 0.7, blue: phase, alpha: 1)]
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1]) else { return nil }
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: side, y: side), options: [])
        return context.makeImage()
    }

    /// Runs the benchmark. Blocking and slow the first time (the model is prepared).
    static func run(identifier: SpeciesIdentifier = .shared) -> SpeciesBenchmarkResult {
        let thermalBefore = thermalName(ProcessInfo.processInfo.thermalState)
        let before = footprintMB()
        var result = SpeciesBenchmarkResult(loadSeconds: nil, computeUnits: nil, runs: [], medianMillis: nil, p95Millis: nil,
                                            memoryBeforeMB: before, memoryAfterMB: nil, memoryPeakMB: before, thermal: thermalBefore, failure: nil)
        guard identifier.isAvailable else {
            result.failure = SpeciesSettings.modelMissingLine
            return result
        }
        guard identifier.warmUp() else {
            result.failure = identifier.failure ?? "the model did not load"
            return result
        }
        result.loadSeconds = identifier.loadSeconds
        result.computeUnits = identifier.computeUnits
        var peak = max(before ?? 0, footprintMB() ?? 0)
        for number in 0..<imageCount {
            guard let image = syntheticImage(seed: number) else { continue }
            let started = Date()
            _ = identifier.embedding(for: image)
            result.runs.append(Date().timeIntervalSince(started) * 1000)
            peak = max(peak, footprintMB() ?? 0)
        }
        if let summary = summarize(result.runs) {
            result.medianMillis = summary.median
            result.p95Millis = summary.p95
        }
        result.memoryAfterMB = footprintMB()
        result.memoryPeakMB = peak > 0 ? peak : nil
        result.thermal = "\(thermalBefore) before, \(thermalName(ProcessInfo.processInfo.thermalState)) after"
        return result
    }
}
