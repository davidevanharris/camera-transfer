import SwiftUI

/// The Import done screen's words (pure, unit-tested).
enum ImportDoneWording {
    /// Where the photos are, right under the headline: "They are in Photos, in the album “Marsh Birds”."
    /// The album's name is set apart: "in the album 2025 Move to Lightroom later if upgrade storage." ran
    /// into the sentence. nil when nothing was added, or when nothing went to Photos.
    static func destination(added: Int, album: String?, toPhotos: Bool) -> String? {
        guard added > 0 else { return nil }
        let they = added == 1 ? "It is" : "They are"
        if let album, !album.trimmingCharacters(in: .whitespaces).isEmpty {
            return "\(they) in Photos, in the album \(NameInText.quoted(album))."
        }
        return toPhotos ? "\(they) in Photos." : nil
    }

    /// One summary line under the strip, in parts that wrap only between them: "544 RAW + JPEG pairs ·
    /// 1,089 files · took 4 min". The photo and video counts are in the headline and are not repeated.
    static func summaryParts(pairs: Int, files: Int, took: String?) -> [String] {
        var parts: [String] = []
        if pairs > 0 { parts.append("\(pairs.formatted()) RAW + JPEG \(pairs == 1 ? "pair" : "pairs")") }
        if files > 0 { parts.append(files == 1 ? "1 file" : "\(files.formatted()) files") }
        if let took, let first = took.first { parts.append(first.lowercased() + took.dropFirst()) }
        return parts
    }
}

/// What Delete from Card did, as one plain sentence (pure, unit-tested). "Deleted 0 files from the card. 5 could
/// not be deleted." said nothing happened in a footnote and left "5" without its noun.
enum DeleteFromCardWording {
    static func result(deleted: Int, failed: Int) -> String {
        let files = { (count: Int) in CountText.of(count, "file") }
        switch (deleted, failed) {
        case (0, 0): return "Nothing was deleted from the card."
        case (0, _): return "Nothing was deleted. \(files(failed).capitalizedFirst) \(failed == 1 ? "is" : "are") still on the card."
        case (_, 0): return "Deleted \(files(deleted)) from the card."
        default:
            return "Deleted \(files(deleted)) from the card. \(files(failed).capitalizedFirst) \(failed == 1 ? "is" : "are") still on it."
        }
    }
}

/// Parts joined by " · " on one line when they fit, otherwise one part per line: a line never breaks inside
/// a part, so no single word ("1 video") is left alone on the next line.
struct SeparatedLine: View {
    let parts: [String]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(parts.joined(separator: " \u{00B7} ")).lineLimit(1).fixedSize()
            // Two lines, broken at a separator, before one part per line.
            if parts.count > 2 {
                VStack(alignment: .leading, spacing: 2) {
                    Text(parts.dropLast().joined(separator: " \u{00B7} ")).lineLimit(1).fixedSize()
                    Text(parts.last ?? "")
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(parts, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(parts.joined(separator: ", "))
    }
}
