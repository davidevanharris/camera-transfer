import Foundation

/// Byte counts as people read them: "0 KB", never "Zero KB".
enum ByteText {
    static func string(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: bytes)
    }
}

/// "1 file", "2 files": a count with its noun in the right number.
enum CountText {
    static func of(_ count: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(count.formatted()) \(count == 1 ? singular : (plural ?? singular + "s"))"
    }
}

/// Headlines never break a count from its noun ("544 photos and 1 / video added" in landscape or at the
/// largest text): the space after a number, before a word, becomes a no-break space. One rule for every
/// headline that shows counts (`Text(headline:)`); the plain string stays as it was for VoiceOver and tests.
enum HeadlineText {
    static let noBreakSpace: Character = "\u{00A0}"

    static func keepingCounts(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            if character == " ", index > 0, index + 1 < characters.count,
               characters[index - 1].isNumber, characters[index + 1].isLetter {
                result.append(noBreakSpace)
            } else {
                result.append(character)
            }
        }
        return result
    }
}
