import Foundation

/// What culling needs to know about a Photos asset to pair it (no PhotoKit, so it can be tested).
struct CullPhotosAssetInfo: Hashable, Sendable {
    let identifier: String
    /// Original file name of the asset's main resource.
    let filename: String
    let creationDate: Date?
    /// The asset already holds a RAW next to its JPEG (one RAW+JPEG asset).
    let hasAlternateRAW: Bool
    /// Original file name of the asset's RAW resource, when it holds one (for the format badge).
    var alternateFilename: String? = nil

    var isRAWOnly: Bool { !hasAlternateRAW && RawPairing.role(of: filename) == .raw }
}

/// Groups a RAW and a JPEG of one shot that were added to Photos as two separate assets, so culling
/// treats them as one frame (one decision, one delete, one rating for both).
enum CullPhotosPairing {
    /// Groups of indices into `assets`, the JPEG (or other non-RAW) asset first, in the order of each
    /// group's first asset. Pairs need the same file stem and capture times at most `tolerance` apart.
    static func groups(_ assets: [CullPhotosAssetInfo], tolerance: TimeInterval = 1) -> [[Int]] {
        var byStem: [String: [Int]] = [:]
        for (index, asset) in assets.enumerated() where !asset.hasAlternateRAW {
            byStem[RawPairing.stem(of: asset.filename), default: []].append(index)
        }
        var partner: [Int: Int] = [:]
        for indices in byStem.values where indices.count >= 2 {
            let raws = indices.filter { assets[$0].isRAWOnly }
            var others = indices.filter { !assets[$0].isRAWOnly }
            for raw in raws {
                guard let rawDate = assets[raw].creationDate else { continue }
                let match = others.filter { other in
                    guard let date = assets[other].creationDate else { return false }
                    return abs(date.timeIntervalSince(rawDate)) <= tolerance
                }.min { lhs, rhs in
                    abs(assets[lhs].creationDate!.timeIntervalSince(rawDate)) < abs(assets[rhs].creationDate!.timeIntervalSince(rawDate))
                }
                if let match {
                    partner[raw] = match
                    partner[match] = raw
                    others.removeAll { $0 == match }
                }
            }
        }
        var result: [[Int]] = []
        var done: Set<Int> = []
        for index in assets.indices where !done.contains(index) {
            if let other = partner[index] {
                let primary = assets[index].isRAWOnly ? other : index
                let raw = primary == index ? other : index
                result.append([primary, raw])
                done.insert(index)
                done.insert(other)
            } else {
                result.append([index])
                done.insert(index)
            }
        }
        return result
    }

    /// Photos keeps sub-second capture times when the camera wrote them; a date on a whole second most
    /// likely has none (bursts then need the whole-second slack when grouping).
    static func hasSubsecond(_ date: Date?) -> Bool {
        guard let date else { return false }
        let fraction = date.timeIntervalSince1970 - date.timeIntervalSince1970.rounded(.down)
        return fraction > 0.0005 && fraction < 0.9995
    }
}
