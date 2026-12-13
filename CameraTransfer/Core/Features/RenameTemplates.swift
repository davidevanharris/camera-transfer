import Foundation

// Rename-on-import templates, e.g. "{yyyy}{mm}{dd}_{camera}_{original}" or "{date}-{counter:4}".
// The file extension is always kept (lowercased) and is not part of the template. Files of one shot
// (a RAW+JPEG pair, a sidecar) get the same new name so they stay together.

enum RenameToken: String, CaseIterable, Sendable {
    /// Capture date, "yyyy-MM-dd".
    case date
    /// Capture time, "HHmmss" (colons are not allowed in file names).
    case time
    /// Camera short name ("OM-3", "GR IV"), or the EXIF model for other cameras.
    case camera
    /// The original file name without extension.
    case original
    /// A running number per shot; "{counter:4}" pads to 4 digits (1...9 digits).
    case counter
    case yyyy
    case mm
    case dd

    var example: String {
        switch self {
        case .date: return "2026-05-01"
        case .time: return "143005"
        case .camera: return "OM-3"
        case .original: return "P5010001"
        case .counter: return "0001"
        case .yyyy: return "2026"
        case .mm: return "05"
        case .dd: return "01"
        }
    }

    var help: String {
        switch self {
        case .date: return "Capture date (2026-05-01)"
        case .time: return "Capture time (143005)"
        case .camera: return "Camera (OM-3)"
        case .original: return "Original name (P5010001)"
        case .counter: return "Number, {counter:4} for 0001"
        case .yyyy: return "Year"
        case .mm: return "Month"
        case .dd: return "Day"
        }
    }
}

enum RenameTemplateError: Error, Equatable, LocalizedError {
    case empty
    case unknownToken(String)
    case unclosedBrace
    case strayClosingBrace
    case badCounterWidth(String)

    var errorDescription: String? {
        switch self {
        case .empty: return "The template is empty."
        case .unknownToken(let name): return "Unknown token {\(name)}."
        case .unclosedBrace: return "A \"{\" has no matching \"}\"."
        case .strayClosingBrace: return "A \"}\" has no matching \"{\"."
        case .badCounterWidth(let text): return "Counter width \"\(text)\" must be 1 to 9."
        }
    }
}

enum RenameTemplateWarning: Equatable, Sendable {
    /// Without {original} or {counter}, several shots may get the same name ("-2", "-3" are added).
    case mayCollide
    /// Characters not allowed in file names were replaced with "_".
    case illegalCharactersReplaced
}

/// Values for one shot.
struct RenameContext: Equatable, Sendable {
    /// Naive camera-clock capture time (formatted in UTC, see `CaptureTime`).
    var captureDate: Date?
    var cameraName: String?
    /// Original file name (with or without extension).
    var originalFilename: String
    var counter: Int

    init(captureDate: Date?, cameraName: String?, originalFilename: String, counter: Int) {
        self.captureDate = captureDate
        self.cameraName = cameraName
        self.originalFilename = originalFilename
        self.counter = counter
    }

    /// Context for an importer item: camera from EXIF make/model when it is one of the app's cameras.
    init(item: ImportItem, counter: Int) {
        let camera = CameraModel.fromEXIF(make: nil, model: item.cameraModelName)
        self.init(captureDate: item.captureDate ?? item.modified.map { CaptureTimeReader.cameraClock(fromLocal: $0) },
                  cameraName: camera?.shortName ?? item.cameraModelName,
                  originalFilename: item.filename, counter: counter)
    }

    static let sample = RenameContext(captureDate: Date(timeIntervalSince1970: 1_777_645_805), // 2026-05-01 14:30:05
                                      cameraName: "OM-3", originalFilename: "P5010001.ORF", counter: 1)
}

struct RenameTemplate: Equatable, Sendable {
    enum Segment: Equatable, Sendable {
        case literal(String)
        case token(RenameToken, width: Int?)
    }

    let text: String
    let segments: [Segment]

    static let `default` = try! RenameTemplate("{yyyy}{mm}{dd}_{original}")

    /// Parses and validates. Literal text may contain anything; illegal characters are cleaned when a
    /// name is made (see `warnings`).
    init(_ text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw RenameTemplateError.empty }
        var segments: [Segment] = []
        var literal = ""
        var index = trimmed.startIndex
        while index < trimmed.endIndex {
            let character = trimmed[index]
            if character == "}" { throw RenameTemplateError.strayClosingBrace }
            if character != "{" {
                literal.append(character)
                index = trimmed.index(after: index)
                continue
            }
            guard let close = trimmed[index...].firstIndex(of: "}") else { throw RenameTemplateError.unclosedBrace }
            let inner = String(trimmed[trimmed.index(after: index)..<close])
            if inner.contains("{") { throw RenameTemplateError.unclosedBrace }
            let parts = inner.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let name = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            guard let token = RenameToken(rawValue: name) else { throw RenameTemplateError.unknownToken(inner) }
            var width: Int?
            if parts.count == 2 {
                guard token == .counter, let value = Int(parts[1]), (1...9).contains(value) else {
                    if token != .counter { throw RenameTemplateError.unknownToken(inner) }
                    throw RenameTemplateError.badCounterWidth(parts[1])
                }
                width = value
            }
            if !literal.isEmpty { segments.append(.literal(literal)); literal = "" }
            segments.append(.token(token, width: width))
            index = trimmed.index(after: close)
        }
        if !literal.isEmpty { segments.append(.literal(literal)) }
        self.text = trimmed
        self.segments = segments
    }

    var tokens: [RenameToken] {
        segments.compactMap { if case .token(let token, _) = $0 { return token } else { return nil } }
    }

    var warnings: [RenameTemplateWarning] {
        var result: [RenameTemplateWarning] = []
        if !tokens.contains(.original) && !tokens.contains(.counter) { result.append(.mayCollide) }
        for case .literal(let text) in segments where text.unicodeScalars.contains(where: { FileNameCleaner.illegal.contains($0) }) {
            result.append(.illegalCharactersReplaced)
            break
        }
        return result
    }

    /// New file stem (no extension), cleaned for file systems. Never empty.
    func stem(for context: RenameContext) -> String {
        var output = ""
        let calendar = RawPairing.utcCalendar
        let parts = context.captureDate.map { calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: $0) }
        func two(_ value: Int?) -> String { value.map { String(format: "%02d", $0) } ?? "00" }
        for segment in segments {
            switch segment {
            case .literal(let text):
                output += text
            case .token(let token, let width):
                switch token {
                case .date:
                    if let parts { output += String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0) } else { output += "nodate" }
                case .time:
                    if let parts { output += two(parts.hour) + two(parts.minute) + two(parts.second) } else { output += "notime" }
                case .yyyy:
                    output += parts.map { String(format: "%04d", $0.year ?? 0) } ?? "0000"
                case .mm:
                    output += two(parts?.month)
                case .dd:
                    output += two(parts?.day)
                case .camera:
                    let name = (context.cameraName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    output += name.isEmpty ? "camera" : name
                case .original:
                    output += (context.originalFilename as NSString).deletingPathExtension
                case .counter:
                    let digits = String(max(context.counter, 0))
                    let pad = max((width ?? 1) - digits.count, 0)
                    output += String(repeating: "0", count: pad) + digits
                }
            }
        }
        return FileNameCleaner.clean(output, fallback: "photo")
    }

    /// New file name with the original's extension (lowercased).
    func filename(for context: RenameContext) -> String {
        let ext = (context.originalFilename as NSString).pathExtension.lowercased()
        let stem = self.stem(for: context)
        return ext.isEmpty ? stem : stem + "." + ext
    }

    /// Example name for the settings screen.
    func preview(_ context: RenameContext = .sample) -> String { filename(for: context) }
}

/// Renaming for a set of files.
enum RenamePlanner {
    struct Rename: Equatable, Sendable {
        var itemID: String
        var originalFilename: String
        var newFilename: String
    }

    /// New names for `items`, in capture order. Files with the same folder and stem form one shot: they
    /// share one counter value and one new stem. Names never collide with each other or with
    /// `existingNames` (compared case-insensitively, as on exFAT and default APFS): "-2", "-3"... are
    /// added to the stem of the whole shot.
    static func plan(_ items: [ImportItem], template: RenameTemplate, existingNames: Set<String> = [],
                     startCounter: Int = 1) -> [Rename] {
        let ordered = ImportPlanner.ordered(items)
        var groupOrder: [String] = []
        var groups: [String: [ImportItem]] = [:]
        for item in ordered {
            // A second file with the same extension (only possible on case-sensitive sources) starts
            // its own shot so names within a shot never repeat.
            var key = item.directory + "|" + item.stem
            var extra = 1
            while let members = groups[key], members.contains(where: { $0.ext == item.ext }) {
                extra += 1
                key = item.directory + "|" + item.stem + "|\(extra)"
            }
            if groups[key] == nil { groupOrder.append(key) }
            groups[key, default: []].append(item)
        }
        var taken = Set(existingNames.map { $0.uppercased() })
        var result: [Rename] = []
        for (offset, key) in groupOrder.enumerated() {
            let members = groups[key] ?? []
            guard let first = members.first else { continue }
            // Prefer the JPEG's metadata (it usually has the camera model); any member's date works.
            let lead = members.first(where: { $0.cameraModelName != nil }) ?? first
            var context = RenameContext(item: lead, counter: startCounter + offset)
            if context.captureDate == nil {
                context.captureDate = members.compactMap(\.captureDate).first
            }
            let baseStem = template.stem(for: context)
            var stem = baseStem
            var n = 2
            func names(_ stem: String) -> [String] {
                members.map { item in
                    let ext = (item.filename as NSString).pathExtension.lowercased()
                    return ext.isEmpty ? stem : stem + "." + ext
                }
            }
            while true {
                let candidate = names(stem)
                let upper = candidate.map { $0.uppercased() }
                if Set(upper).count == upper.count && upper.allSatisfy({ !taken.contains($0) }) { break }
                stem = baseStem + "-\(n)"
                n += 1
            }
            for (item, name) in zip(members, names(stem)) {
                taken.insert(name.uppercased())
                result.append(Rename(itemID: item.id, originalFilename: item.filename, newFilename: name))
            }
        }
        return result
    }
}
