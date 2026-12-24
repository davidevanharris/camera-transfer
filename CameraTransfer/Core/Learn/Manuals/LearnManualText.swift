import Foundation

// Text of a manual page, made ready to search: words broken across lines joined again, ligatures
// spelled out, case and accents ignored. Pure functions, used by the index, its search and the tests.

enum LearnManualText {
    /// One page's text as PDFKit gives it, cleaned for showing in a snippet: compatibility forms spelled out
    /// ("ﬁ" -> "fi"), a word broken with a hyphen at a line end joined again ("Cap-" + "ture" -> "Capture"),
    /// and every run of white space one space. A hyphen before a capital or a digit is kept ("Wi-" + "Fi").
    static func clean(_ raw: String) -> String {
        let text = raw.precomposedStringWithCompatibilityMapping
        var lines: [Substring] = []
        text.enumerateSubstrings(in: text.startIndex..., options: [.byLines, .substringNotRequired]) { _, range, _, _ in
            lines.append(text[range])
        }
        var output = ""
        output.reserveCapacity(text.utf8.count)
        // The previous line ended in a hyphen (true) or a soft hyphen: join without a space.
        var hardJoin = false
        var softJoin = false
        for raw in lines {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if hardJoin, let first = line.first, first.isLetter, first.isLowercase {
                output.removeLast()
            } else if !output.isEmpty && !hardJoin && !softJoin {
                output.append(" ")
            }
            hardJoin = false
            softJoin = false
            if line.hasSuffix("\u{00AD}") {
                // A soft hyphen only marks where a word was broken.
                line.removeLast()
                output.append(line)
                softJoin = true
                continue
            }
            output.append(line)
            if let last = line.last, last == "-" || last == "\u{2010}", line.count >= 2,
               line[line.index(line.endIndex, offsetBy: -2)].isLetter {
                hardJoin = true
            }
        }
        // Every kind of white space (tabs, no-break spaces) one space.
        return output.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
    }

    /// The first line of a page when it reads like a heading (2 to 60 characters, not only digits or dots):
    /// used for a contents list when the PDF has none.
    static func headingGuess(_ raw: String) -> String? {
        var found: String?
        raw.enumerateLines { line, stop in
            let trimmed = line.precomposedStringWithCompatibilityMapping
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !trimmed.isEmpty else { return }
            found = trimmed
            stop = true
        }
        guard let line = found, (2...60).contains(line.count),
              line.contains(where: \.isLetter),
              !line.contains("\t") else { return nil }
        return line
    }

    /// The search key of a text: letters and digits in lower case without accents, every other run of
    /// characters one space. "Pro-Capture" and "PRO capture" both give "pro capture".
    static func key(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        fold(text) { scalar, _ in scalars.append(scalar) }
        return String(scalars)
    }

    /// The key as scalars, with the offset (in `Character`s of `text`) each key scalar came from.
    static func keyWithMap(_ text: String) -> (key: [Unicode.Scalar], map: [Int]) {
        var key: [Unicode.Scalar] = []
        var map: [Int] = []
        key.reserveCapacity(text.utf8.count)
        map.reserveCapacity(text.utf8.count)
        fold(text) { scalar, offset in
            key.append(scalar)
            map.append(offset)
        }
        return (key, map)
    }

    private static let space: Unicode.Scalar = " "

    /// Calls `emit` with each key scalar and the character offset it came from.
    private static func fold(_ text: String, emit: @escaping (Unicode.Scalar, Int) -> Void) {
        var lastWasSpace = true
        var offset = 0
        func separator(_ at: Int) {
            if !lastWasSpace { emit(space, at); lastWasSpace = true }
        }
        func scalarOut(_ scalar: Unicode.Scalar, _ at: Int) {
            emit(scalar, at)
            lastWasSpace = false
        }
        for character in text {
            defer { offset += 1 }
            if character.isASCII, let ascii = character.asciiValue {
                switch ascii {
                case 48...57, 97...122: scalarOut(Unicode.Scalar(ascii), offset)
                case 65...90: scalarOut(Unicode.Scalar(ascii + 32), offset)
                default: separator(offset)
                }
                continue
            }
            let folded = String(character).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            for scalar in folded.unicodeScalars {
                switch scalar.properties.generalCategory {
                case .nonspacingMark, .spacingMark, .enclosingMark:
                    continue
                default:
                    break
                }
                if scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
                    for lower in scalar.properties.lowercaseMapping.unicodeScalars { scalarOut(lower, offset) }
                } else {
                    separator(offset)
                }
            }
        }
    }

    /// The key without a leading or trailing space.
    static func queryKey(_ text: String) -> String {
        key(text).trimmingCharacters(in: .whitespaces)
    }

    /// Every start offset of `needle` in `haystack` (scalars), non-overlapping, at most `limit`.
    static func occurrences(of needle: [Unicode.Scalar], in haystack: [Unicode.Scalar], limit: Int = 500) -> [Int] {
        guard !needle.isEmpty, needle.count <= haystack.count else { return [] }
        var result: [Int] = []
        let first = needle[0]
        var index = 0
        let last = haystack.count - needle.count
        while index <= last {
            if haystack[index] == first {
                var match = true
                var k = 1
                while k < needle.count {
                    if haystack[index + k] != needle[k] { match = false; break }
                    k += 1
                }
                if match {
                    result.append(index)
                    if result.count >= limit { break }
                    index += needle.count
                    continue
                }
            }
            index += 1
        }
        return result
    }

    /// True when the match at `start` of length `length` begins and ends on word boundaries of the key.
    static func isWholeWord(_ key: [Unicode.Scalar], start: Int, length: Int) -> Bool {
        let before = start == 0 || key[start - 1] == space
        let end = start + length
        let after = end >= key.count || key[end] == space
        return before && after
    }

    /// True when a page reads like a contents or index page: many bare page numbers among few words.
    static func looksLikeList(_ display: String) -> Bool {
        let words = display.split(separator: " ")
        guard words.count >= 40 else { return false }
        let numbers = words.filter { word in word.allSatisfy { $0.isNumber || $0 == "." || $0 == "," || $0 == "-" } && word.contains(where: \.isNumber) }
        let leaders = display.components(separatedBy: "....").count - 1
        return Double(numbers.count) / Double(words.count) > 0.2 || leaders >= 8
    }
}

/// A line of text around a match, with the matched parts marked.
struct LearnManualSnippet: Equatable, Sendable {
    var text: String
    /// Ranges in `text`, counted in `Character`s.
    var highlights: [Range<Int>]

    /// The snippet around display characters `match` (more matches inside the window are marked too).
    static func make(display: [Character], match: Range<Int>, others: [Range<Int>] = [],
                     before: Int = 60, after: Int = 100) -> LearnManualSnippet {
        let count = display.count
        var start = max(0, match.lowerBound - before)
        var end = min(count, match.upperBound + after)
        // Whole words at both ends.
        if start > 0 {
            var probe = start
            while probe < match.lowerBound && display[probe] != " " { probe += 1 }
            start = probe < match.lowerBound ? probe + 1 : start
        }
        if end < count {
            var probe = end
            while probe > match.upperBound && display[probe - 1] != " " { probe -= 1 }
            end = probe > match.upperBound ? probe - 1 : end
        }
        let prefix = start > 0 ? "\u{2026}" : ""
        let suffix = end < count ? "\u{2026}" : ""
        let shift = prefix.count - start
        let text = prefix + String(display[start..<end]) + suffix
        let ranges = ([match] + others)
            .filter { $0.lowerBound >= start && $0.upperBound <= end }
            .map { ($0.lowerBound + shift)..<($0.upperBound + shift) }
            .sorted { $0.lowerBound < $1.lowerBound }
        var merged: [Range<Int>] = []
        for range in ranges {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return LearnManualSnippet(text: text, highlights: merged)
    }
}
