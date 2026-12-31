import Foundation
import Photos

// MARK: - XMP sidecars for card culling

/// Ratings for XMP sidecars next to the files on a card or folder, written with the app's existing
/// writer (`XMPSidecar`, Core/Features/RatingsExport.swift): the best kept frame of each burst 5 stars,
/// other keepers 4 stars (a shot you hearted: 5 stars; a shot you rated: your stars), rejects the writer's reject value (-1, Lightroom's convention). Undecided shots
/// get no sidecar. A RAW + JPEG pair shares one sidecar ("P1010001.xmp"); the writer uses the RAW's record.
enum CullSidecarPlanner {
    static func records(items: [CullItem],
                        bursts: [[CullContentID]],
                        scores: [CullContentID: Double],
                        decisions: [CullContentID: CullDecision],
                        favorites: Set<CullContentID> = [],
                        ratings: [CullContentID: Int] = [:]) -> [RatingRecord] {
        let marks = CullRatingPlanner.marks(bursts: bursts, scores: scores, decisions: decisions)
        var records: [RatingRecord] = []
        for item in items {
            let rating: Int
            switch decisions[item.id] {
            // The stars you gave a kept shot yourself win over the automatic ones.
            case .keep? where (ratings[item.id] ?? 0) > 0: rating = ratings[item.id] ?? 0
            // A heart is 5 stars whatever the burst ranking says.
            case .keep? where favorites.contains(item.id): rating = CullRatingPlanner.bestStars
            case .keep?: rating = marks[item.id]?.stars ?? CullRatingPlanner.otherStars
            case .reject?: rating = -1
            default: continue
            }
            for file in item.files {
                records.append(RatingRecord(relativePath: file.relativePath, rating: rating, captureDate: item.captureDate))
            }
        }
        return records
    }

    /// Sidecars to write (one per shot name and folder).
    static func plan(_ records: [RatingRecord]) -> [XMPSidecar.PlannedSidecar] {
        XMPSidecar.plan(records, naming: .replaceExtension)
    }

    /// How many of `planned` already have a sidecar file under `root` (these are replaced by
    /// "Write and replace", so the confirmation states the count; audit L3).
    static func existingCount(_ planned: [XMPSidecar.PlannedSidecar], root: URL) -> Int {
        planned.filter { FileManager.default.fileExists(atPath: root.appendingPathComponent($0.relativePath).path) }.count
    }

    /// The confirmation text for writing sidecars.
    static func confirmationMessage(overwrite: Bool, existing: Int) -> String {
        guard overwrite else { return "Sidecars already on the card are left as they are." }
        switch existing {
        case 0: return "No sidecar for these shots is on the card yet, so none is replaced."
        case 1: return "Replaces 1 existing sidecar on the card (its earlier ratings and keywords are lost)."
        default: return "Replaces \(existing) existing sidecars on the card (their earlier ratings and keywords are lost)."
        }
    }

    struct Outcome: Equatable, Sendable {
        var written = 0
        var skippedExisting = 0
        var failures: [String] = []

        var summary: String {
            // "1 sidecars written; 3 left …" had a forced plural and bare counts.
            var sentences = [written == 0 ? "No XMP sidecars were written." : "Wrote \(CountText.of(written, "XMP sidecar"))."]
            if skippedExisting > 0 {
                sentences.append("\(CountText.of(skippedExisting, "photo")) already had one and \(skippedExisting == 1 ? "was" : "were") left as \(skippedExisting == 1 ? "it was" : "they were").")
            }
            if !failures.isEmpty { sentences.append("\(CountText.of(failures.count, "sidecar")) could not be written.") }
            return sentences.joined(separator: " ")
        }
    }

    static func outcome(_ results: [String: XMPSidecar.WriteOutcome]) -> Outcome {
        var outcome = Outcome()
        for (path, result) in results.sorted(by: { $0.key < $1.key }) {
            switch result {
            case .written: outcome.written += 1
            case .skippedExisting: outcome.skippedExisting += 1
            case .failed(let reason): outcome.failures.append("\((path as NSString).lastPathComponent): \(reason)")
            }
        }
        return outcome
    }
}

extension SettingsKey {
    /// Card culling: offer "Write XMP sidecars" (off by default).
    static let cullWriteXMP = "cullWriteXMP"
    /// Experimental group composite ("everyone smiling"); off by default.
    static let cullExperimentalComposite = "cullExperimentalComposite"
}

// MARK: - What "Apply" in Photos needs

/// Whether culling's albums ("Cull – Keepers", "Cull – Rejects") can be used, and what is missing.
/// Albums follow the app-wide rule (`PhotoAccess`): iOS Full Access and the app's "Full library" mode.
enum CullAlbumReadiness: Equatable, Sendable {
    case ready
    /// iOS granted Full Access but the app is in "Add only" mode: one switch (offered on the Apply screen).
    case needsFullLibraryMode
    /// iOS Limited Access: apps cannot create or list albums; only the user can change it in Settings.
    case limitedAccess
    /// Never asked for read access.
    case notAsked
    /// Read access refused or restricted.
    case denied

    static func of(mode: PhotoAccessMode, status: PHAuthorizationStatus) -> CullAlbumReadiness {
        switch status {
        case .authorized: return mode == .fullLibrary ? .ready : .needsFullLibraryMode
        case .limited: return .limitedAccess
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    static var current: CullAlbumReadiness {
        of(mode: PhotoAccess.mode(), status: PhotoAccess.readWriteStatus())
    }

    /// One plain sentence about the albums for the Apply screen.
    var explanation: String {
        switch self {
        case .ready:
            return "Albums are available."
        case .needsFullLibraryMode:
            return "iOS already gives the app Full Access, but the app's Photos mode is \"Add to Photos only\", so it does not use albums. Turn on \"Full access to Photos\" to let Apply put keepers and rejects in albums. This also turns on import albums and \"already in Photos\" detection; everything stays on this device."
        case .limitedAccess:
            return "With Limited Access iOS does not let apps create or use albums. Apply can still rate picks and mark the best as Favorite. For albums, allow Full Access in Settings > Privacy & Security > Photos."
        case .notAsked:
            return "The app has not asked to read your photos yet, so it cannot use albums."
        case .denied:
            return "The app may not read your photos, so it cannot use albums. You can change this in Settings > Privacy & Security > Photos."
        }
    }
}
