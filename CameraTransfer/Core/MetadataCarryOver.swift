import Foundation

// Carrying the user's caption, keywords and star rating from a field JPEG to its RAW+JPEG replacement
// (iOS 27 and later). Pure: the PhotoKit reads/writes live in `PhotoMetadataIO` (RawPairingExecutor.swift).

/// Caption, keywords and rating of an asset, in a PhotoKit-independent form.
struct CarriedMetadata: Equatable, Sendable {
    var caption: String?
    var keywords: [String]
    /// 0 = no rating, 1...5 stars.
    var stars: Int

    init(caption: String? = nil, keywords: [String] = [], stars: Int = 0) {
        self.caption = caption
        self.keywords = keywords
        self.stars = min(5, max(0, stars))
    }

    /// Caption with surrounding whitespace removed; nil when empty.
    var normalizedCaption: String? {
        guard let caption else { return nil }
        let trimmed = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Nothing worth carrying over (and nothing to verify).
    var isEmpty: Bool {
        normalizedCaption == nil && keywords.isEmpty && stars == 0
    }
}

enum MetadataExtra: String, CaseIterable, Comparable, Sendable {
    case caption, keywords, rating

    static func < (lhs: MetadataExtra, rhs: MetadataExtra) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}

enum MetadataCarryOver {
    enum Decision: Equatable, Sendable {
        /// Delete the field JPEG as usual (everything carried over, or the user accepts the loss).
        case replace
        /// Keep the field JPEG, store the RAW in RAW Originals, remove the new copy.
        case keepFieldJPEG
    }

    /// Which of the expected extras did not arrive on the new asset. `actual` nil means the new asset
    /// could not be read back, so everything expected counts as missing.
    static func missing(expected: CarriedMetadata, actual: CarriedMetadata?) -> Set<MetadataExtra> {
        var result: Set<MetadataExtra> = []
        if let caption = expected.normalizedCaption, actual?.normalizedCaption != caption {
            result.insert(.caption)
        }
        if !expected.keywords.isEmpty {
            let have = Set(actual?.keywords ?? [])
            if !Set(expected.keywords).isSubset(of: have) {
                result.insert(.keywords)
            }
        }
        if expected.stars != 0 && actual?.stars != expected.stars {
            result.insert(.rating)
        }
        return result
    }

    /// The setting "Don't replace a photo if its caption, keywords or rating can't be carried over"
    /// is `keepWhenMissing`.
    static func decision(missing: Set<MetadataExtra>, keepWhenMissing: Bool) -> Decision {
        missing.isEmpty || !keepWhenMissing ? .replace : .keepFieldJPEG
    }

    /// "caption not copied for 2 photos", one line per extra that failed at least once.
    static func summaryLines(_ notCopied: [MetadataExtra: [String]]) -> [String] {
        notCopied.keys.sorted().compactMap { extra in
            let count = notCopied[extra]?.count ?? 0
            guard count > 0 else { return nil }
            return "\(extra.rawValue) not copied for \(count) photo\(count == 1 ? "" : "s")"
        }
    }
}
