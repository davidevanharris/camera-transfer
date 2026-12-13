import Foundation

/// A firmware version read from text such as "1.11", "Ver. 1.1", "v01.02.03", "ILCE-7CR v2.01",
/// "Digital Camera X-T5 Ver2.00" or "Firmware Version 1.8.1".
struct FirmwareVersion: Hashable, Sendable, CustomStringConvertible {
    /// Digit groups as written ("01", "02"), so a "decimal" comparison can see "1.1" vs "1.10".
    let parts: [String]

    var components: [Int] { parts.map { Int($0) ?? 0 } }

    /// "1.2.3" without leading zeros.
    var description: String { components.map(String.init).joined(separator: ".") }

    init?(parts: [String]) {
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCIIDigitCharacter) }) else { return nil }
        self.parts = parts
    }

    /// How two versions of one brand compare.
    enum Scheme: String, Sendable {
        /// Each group is a number: 1.2 < 1.10 (GoPro, DJI, Canon "1.8.1").
        case components
        /// Groups after the first are decimal fractions: 1.1 == 1.10 < 1.2 < 1.21 (Ricoh, Sony, OM System).
        case decimal
    }

    /// Version text the camera's maker writes after a marker ("Ver", "Version", "v") wins; otherwise
    /// the last dotted number. A bare number is accepted only after a marker ("Ver 2").
    static func parse(_ text: String) -> FirmwareVersion? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        guard !value.isEmpty else { return nil }
        let marked = #"(?i)(?:^|[^A-Za-z])(?:version|ver|v)\.?\s*(\d+(?:\.\d+)*)"#
        if let groups = lastMatch(marked, in: value) {
            return FirmwareVersion(parts: groups.components(separatedBy: "."))
        }
        let dotted = #"(?:^|[^0-9.])(\d+(?:\.\d+)+)(?![0-9])"#
        if let groups = lastMatch(dotted, in: value) {
            return FirmwareVersion(parts: groups.components(separatedBy: "."))
        }
        if value.allSatisfy(\.isASCIIDigitCharacter) {
            return FirmwareVersion(parts: [value])
        }
        return nil
    }

    private static func lastMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.matches(in: text, range: range).last,
              let groupRange = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[groupRange])
    }

    /// -1, 0 or 1.
    static func compare(_ lhs: FirmwareVersion, _ rhs: FirmwareVersion, scheme: Scheme) -> Int {
        let count = max(lhs.parts.count, rhs.parts.count)
        for index in 0..<count {
            let left = index < lhs.parts.count ? lhs.parts[index] : "0"
            let right = index < rhs.parts.count ? rhs.parts[index] : "0"
            let result: Int
            if scheme == .decimal && index > 0 {
                // Compare as fractions: pad on the right to the same width ("1" -> "10" against "10").
                let width = max(left.count, right.count)
                let l = Int(left.padding(toLength: width, withPad: "0", startingAt: 0)) ?? 0
                let r = Int(right.padding(toLength: width, withPad: "0", startingAt: 0)) ?? 0
                result = l == r ? 0 : (l < r ? -1 : 1)
            } else {
                let l = Int(left) ?? 0, r = Int(right) ?? 0
                result = l == r ? 0 : (l < r ? -1 : 1)
            }
            if result != 0 { return result }
        }
        return 0
    }
}

private extension Character {
    var isASCIIDigitCharacter: Bool { ("0"..."9").contains(self) }
}
