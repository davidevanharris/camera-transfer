import Foundation

// The single diagnostics file the user can share (Settings › Logs and Troubleshooting › App Endings and
// Log › Share diagnostics). Built here from plain values; every line goes through DiagnosticsRedactor.
// The app never sends it anywhere: only the system share sheet does, when the user chooses to.

/// Figures about this device and app that are fine to share.
struct DiagnosticsDeviceFacts: Equatable, Sendable {
    var modelIdentifier: String
    var osVersion: String
    var appVersion: String
    var freeDiskBytes: Int64?
    var physicalMemoryBytes: UInt64
    var availableMemoryMB: Int?
    var thermal: String
    var lowPower: Bool

    var lines: [String] {
        var storage: [String] = []
        if let freeDiskBytes { storage.append("free storage \(DiagnosticsExport.gigabytes(freeDiskBytes))") }
        storage.append("memory \(DiagnosticsExport.gigabytes(Int64(clamping: physicalMemoryBytes)))")
        if let availableMemoryMB { storage.append("\(availableMemoryMB) MB free for the app") }
        storage.append("thermal state \(thermal)")
        storage.append("Low Power Mode \(lowPower ? "on" : "off")")
        return [
            "App \(appVersion), iOS \(osVersion), \(modelIdentifier)",
            storage.joined(separator: ", ")
        ]
    }
}

/// One line of the log, with its time when the line has one.
struct DiagnosticsTimelineEntry: Equatable, Identifiable, Sendable {
    var id: Int
    var date: Date?
    var text: String
}

enum DiagnosticsExport {
    static let maxLogLines = 1500

    static let privacyNote = "No photos, places, file names, or card, album, Wi-Fi, people or device names are in this file. Photo file names are cut to their last four characters."

    /// Import log lines ("2026-12-26T09:12:00Z  text") newest first; lines without a time keep their place.
    static func timeline(_ lines: [String], limit: Int = maxLogLines) -> [DiagnosticsTimelineEntry] {
        let recent = lines.suffix(max(0, limit))
        return recent.reversed().enumerated().map { index, line in
            let (date, text) = splitTime(line)
            return DiagnosticsTimelineEntry(id: index, date: date, text: text)
        }
    }

    static func splitTime(_ line: String) -> (Date?, String) {
        guard let space = line.range(of: "  ") else { return (nil, line) }
        let stamp = String(line[..<space.lowerBound])
        guard let date = isoFormatter.date(from: stamp) else { return (nil, line) }
        return (date, String(line[space.upperBound...]))
    }

    /// The whole shared file. `cullLog`: oldest first, as kept.
    static func text(facts: DiagnosticsDeviceFacts, sharedAt: Date, endings: [PreviousExit],
                     importLog: [String], cullLog: [String],
                     context: RedactionContext) -> String {
        var out: [String] = []
        out.append("Photo Super App diagnostics")
        out.append(contentsOf: facts.lines)
        out.append("Shared \(isoFormatter.string(from: sharedAt))")
        out.append(privacyNote)
        out.append("")

        let unexpected = endings.filter(\.isUnexpected).count
        out.append("== How the app ended (newest first; \(unexpected) unexpected) ==")
        if endings.isEmpty { out.append("Nothing recorded yet.") }
        for ending in endings {
            out.append(isoFormatter.string(from: ending.endedAround) + "  " + ending.line)
        }
        out.append("")

        let entries = timeline(importLog)
        out.append("== App and import log (newest first, \(entries.count) lines) ==")
        for entry in entries {
            out.append((entry.date.map { isoFormatter.string(from: $0) + "  " } ?? "") + entry.text)
        }
        out.append("")

        out.append("== Cull log since the app was opened (newest first, \(cullLog.count) lines) ==")
        if cullLog.isEmpty { out.append("Empty.") }
        out.append(contentsOf: cullLog.suffix(maxLogLines).reversed())

        return out.map { DiagnosticsRedactor.redact($0, context: context) }.joined(separator: "\n") + "\n"
    }

    /// "41.2 GB".
    static func gigabytes(_ bytes: Int64) -> String {
        String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
    }

    /// "Photo-Super-App-diagnostics-20261226-0912.txt".
    static func fileName(at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "Photo-Super-App-diagnostics-\(formatter.string(from: date)).txt"
    }

    static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}
