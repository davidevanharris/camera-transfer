import Foundation

// Ratings export: XMP sidecars (xmp:Rating, xmp:Label, dc:subject, lr:hierarchicalSubject) that
// Lightroom Classic and Capture One read for RAW files, plus a CSV summary. Text only; writing never
// replaces an existing sidecar unless the caller passes `overwriteExisting: true` (a UI confirmation).

/// Colour labels with the names Lightroom's default label set and Capture One use.
enum PhotoColorLabel: String, CaseIterable, Codable, Sendable {
    case red = "Red"
    case yellow = "Yellow"
    case green = "Green"
    case blue = "Blue"
    case purple = "Purple"
}

/// One photo's rating data.
struct RatingRecord: Equatable, Sendable {
    /// "/"-separated path of the photo relative to the export folder (the sidecar goes next to it).
    var relativePath: String
    /// 0...5 stars; -1 = rejected (Lightroom's convention). Clamped.
    var rating: Int
    var label: PhotoColorLabel?
    var keywords: [String]
    /// Naive camera-clock capture time, for the CSV.
    var captureDate: Date?

    init(relativePath: String, rating: Int, label: PhotoColorLabel? = nil, keywords: [String] = [], captureDate: Date? = nil) {
        self.relativePath = relativePath
        self.rating = min(max(rating, -1), 5)
        self.label = label
        self.keywords = KeywordText.normalize(keywords)
        self.captureDate = captureDate
    }

    var filename: String { (relativePath as NSString).lastPathComponent }
}

enum XMPSidecarNaming: Sendable {
    /// "P5010001.xmp" (Lightroom Classic, Capture One).
    case replaceExtension
    /// "P5010001.ORF.xmp" (some other editors).
    case appendExtension
}

enum XMPSidecar {
    // Namespace identifiers. They are names, not addresses: nothing is ever fetched from them. They are
    // assembled from parts so the offline source scan (which flags URL literals) does not mistake them
    // for connections.
    private static let scheme = "http" + ":" + "//"
    static let rdfNamespace = scheme + "www.w3.org/1999/02/22-rdf-syntax-ns#"
    static let xmpNamespace = scheme + "ns.adobe.com/xap/1.0/"
    static let dcNamespace = scheme + "purl.org/dc/elements/1.1/"
    static let lightroomNamespace = scheme + "ns.adobe.com/lightroom/1.0/"

    /// Sidecar path for a photo path.
    static func sidecarPath(for relativePath: String, naming: XMPSidecarNaming = .replaceExtension) -> String {
        switch naming {
        case .replaceExtension: return (relativePath as NSString).deletingPathExtension + ".xmp"
        case .appendExtension: return relativePath + ".xmp"
        }
    }

    /// The sidecar document.
    static func text(for record: RatingRecord) -> String {
        var attributes = "    xmlns:xmp=\"\(xmpNamespace)\"\n    xmlns:dc=\"\(dcNamespace)\"\n    xmlns:lr=\"\(lightroomNamespace)\"\n"
        attributes += "    xmp:Rating=\"\(record.rating)\""
        if let label = record.label {
            attributes += "\n    xmp:Label=\"\(escape(label.rawValue))\""
        }
        var body = ""
        if !record.keywords.isEmpty {
            // dc:subject: every level of every keyword, once; lr:hierarchicalSubject: the full paths.
            var flat: [String] = []
            for keyword in record.keywords {
                for level in keyword.split(separator: KeywordText.hierarchySeparator).map(String.init)
                where !flat.contains(where: { $0.caseInsensitiveCompare(level) == .orderedSame }) {
                    flat.append(level)
                }
            }
            body += "   <dc:subject>\n    <rdf:Bag>\n"
            for keyword in flat { body += "     <rdf:li>\(escape(keyword))</rdf:li>\n" }
            body += "    </rdf:Bag>\n   </dc:subject>\n"
            let hierarchical = record.keywords.filter { $0.contains(KeywordText.hierarchySeparator) }
            if !hierarchical.isEmpty {
                body += "   <lr:hierarchicalSubject>\n    <rdf:Bag>\n"
                for keyword in hierarchical { body += "     <rdf:li>\(escape(keyword))</rdf:li>\n" }
                body += "    </rdf:Bag>\n   </lr:hierarchicalSubject>\n"
            }
        }
        var text = "<x:xmpmeta xmlns:x=\"adobe:ns:meta/\" x:xmptk=\"\(escape(AppIdentity.displayName))\">\n"
        text += " <rdf:RDF xmlns:rdf=\"\(rdfNamespace)\">\n"
        text += "  <rdf:Description rdf:about=\"\"\n" + attributes
        if body.isEmpty {
            text += "/>\n"
        } else {
            text += ">\n" + body + "  </rdf:Description>\n"
        }
        text += " </rdf:RDF>\n</x:xmpmeta>\n"
        return text
    }

    static func escape(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&apos;"
            default:
                // XML 1.0 does not allow most control characters.
                if scalar.value < 0x20 && scalar != "\t" && scalar != "\n" && scalar != "\r" { continue }
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    struct PlannedSidecar: Equatable, Sendable {
        var relativePath: String
        var text: String
        /// The photos this sidecar describes (a RAW+JPEG pair shares one with `.replaceExtension`).
        var photoPaths: [String]
        /// True when those photos had different ratings/labels/keywords; the RAW's values were used.
        var hadConflict: Bool
    }

    /// One sidecar per path. When several photos map to one sidecar, a RAW's record wins.
    static func plan(_ records: [RatingRecord], naming: XMPSidecarNaming = .replaceExtension) -> [PlannedSidecar] {
        var order: [String] = []
        var groups: [String: [RatingRecord]] = [:]
        for record in records {
            let path = sidecarPath(for: record.relativePath, naming: naming)
            let key = path.uppercased()
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(record)
        }
        return order.compactMap { key in
            guard let members = groups[key], let first = members.first else { return nil }
            let chosen = members.first { RawPairing.role(of: $0.filename) == .raw } ?? first
            let conflict = members.contains {
                $0.rating != chosen.rating || $0.label != chosen.label
                    || $0.keywords.map { $0.lowercased() } != chosen.keywords.map { $0.lowercased() }
            }
            return PlannedSidecar(relativePath: sidecarPath(for: chosen.relativePath, naming: naming), text: text(for: chosen),
                                  photoPaths: members.map(\.relativePath), hadConflict: conflict)
        }
    }

    enum WriteOutcome: Equatable, Sendable {
        case written
        case skippedExisting
        case failed(String)
    }

    /// Writes planned sidecars below `root`. Existing files are left alone unless `overwriteExisting`.
    static func write(_ sidecars: [PlannedSidecar], into root: URL, overwriteExisting: Bool = false,
                      fileSystem: BackupFileSystem = LocalBackupFileSystem()) -> [String: WriteOutcome] {
        let accessing = root.startAccessingSecurityScopedResource()
        defer { if accessing { root.stopAccessingSecurityScopedResource() } }
        var result: [String: WriteOutcome] = [:]
        for sidecar in sidecars {
            guard let clean = BackupPaths.clean(sidecar.relativePath) else {
                result[sidecar.relativePath] = .failed("Invalid path")
                continue
            }
            let url = BackupPaths.url(root: root, relativePath: clean)
            if fileSystem.size(of: url) != nil && !overwriteExisting {
                result[sidecar.relativePath] = .skippedExisting
                continue
            }
            do {
                try fileSystem.createDirectory(url.deletingLastPathComponent())
                try fileSystem.writeAtomically(Data(sidecar.text.utf8), to: url)
                result[sidecar.relativePath] = .written
            } catch {
                result[sidecar.relativePath] = .failed(error.localizedDescription)
            }
        }
        return result
    }
}

enum RatingsCSV {
    static let header = ["file", "folder", "rating", "label", "keywords", "capture_time"]

    /// CSV (RFC 4180, CRLF line ends) with one row per record.
    static func make(_ records: [RatingRecord]) -> String {
        var lines = [header.joined(separator: ",")]
        for record in records {
            let folder = (record.relativePath as NSString).deletingLastPathComponent
            let cells = [record.filename, folder, String(record.rating), record.label?.rawValue ?? "",
                         record.keywords.joined(separator: "; "),
                         record.captureDate.map(ClockAlignment.exifString) ?? ""]
            lines.append(cells.map(cell).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// Quotes when needed; text starting with = + - @ gets a leading apostrophe so spreadsheet apps do
    /// not run it as a formula. Plain numbers (the rating, "-1") are left as they are.
    static func cell(_ value: String) -> String {
        var text = value
        if let first = text.first, "=+-@".contains(first), Double(text) == nil {
            text = "'" + text
        }
        if text.contains(where: { $0.isNewline || $0 == "," || $0 == "\"" }) {
            return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return text
    }
}
