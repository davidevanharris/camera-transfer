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
