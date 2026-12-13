import Foundation
import Photos

// Rules that keep the app from silently dropping provenance. Pure; the UI asks before it acts.
//
// What each operation does to the bytes (read from the app's code):
// - Import to Photos (ImportEngine -> PhotoExporter.addItem): the staged copies are size-checked
//   copies of the card files and are handed to PHAssetCreationRequest.addResource(with:fileURL:options:)
//   with shouldMoveFile = false. Nothing re-encodes them, so embedded Content Credentials arrive in
//   Photos unchanged (ProvenancePreservationScanTests keeps it that way).
// - RAW pairing (RawPairingExecutor.createPair, then deleteAssets): makes a NEW asset from the card's
//   JPEG and RAW files and deletes the old field JPEG. The card files keep their own credentials; but
//   anything only the old asset had (an Apple Reference Image) would be lost.
// - Cull Delete (CullPhotosSource.delete): deletes whole assets; iOS keeps them in Recently Deleted.
// - Group composite (GroupCompositeRenderer.jpeg) and Quick share (QuickShare, ImageIO
//   CGImageDestinationAddImage): write NEW files from pixels with only the properties the app passes.
//   ImageIO does not copy APP11/JUMBF segments, so the new files carry no Content Credentials and no
//   Apple Reference Image. The originals are untouched.

enum ProvenanceOperation: Equatable, Sendable {
    case importToPhotos
    case rawPairingReplace
    case cullDelete
    case groupComposite
    case quickShareResize
}

enum ProvenanceGuardDecision: Equatable, Sendable {
    case proceed
    /// Go ahead only after showing this.
    case warn(String)
    /// Leave this photo out of the operation.
    case skip(String)

    var message: String? {
        switch self {
        case .proceed: return nil
        case .warn(let text), .skip(let text): return text
        }
    }
}

enum ProvenanceGuard {
    static func decide(_ operation: ProvenanceOperation, _ facts: ProvenanceFacts) -> ProvenanceGuardDecision {
        switch operation {
        case .importToPhotos:
            // Original bytes go to Photos unchanged.
            return .proceed

        case .rawPairingReplace:
            switch facts.referenceImage {
            case .present:
                return .skip("This photo has an Apple Reference Image. Replacing it would create a new item without it and delete the original, so it is left as it is.")
            case .unknown where !facts.createdByThisApp:
                return .skip("This photo was not added by this app and this system cannot tell whether it has an Apple Reference Image, so it is left as it is.")
            default:
                // The new item is made from the card's original files, which keep their own credentials.
                return .proceed
            }

        case .cullDelete:
            switch facts.referenceImage {
            case .present:
                return .warn("This photo has an Apple Reference Image. Deleting the photo deletes it too, and it cannot be made again. It stays in Recently Deleted for 30 days.")
            default:
                // Deleting removes the whole file; nothing is separated from it.
                return .proceed
            }

        case .groupComposite:
            return newFileWarning(facts, what: "The composite is a new picture")

        case .quickShareResize:
            return newFileWarning(facts, what: "The smaller copy is a new file")
        }
    }

    private static func newFileWarning(_ facts: ProvenanceFacts, what: String) -> ProvenanceGuardDecision {
        var lost: [String] = []
        if facts.hasContentCredentials { lost.append("Content Credentials") }
        if facts.referenceImage == .present { lost.append("an Apple Reference Image") }
        guard !lost.isEmpty else { return .proceed }
        return .warn("\(what) without \(lost.joined(separator: " or ")). The original keeps them; share or keep the original to preserve them.")
    }

    /// One decision for a batch: skips and warnings are counted, so one message covers the batch.
    struct BatchDecision: Equatable, Sendable {
        /// Indexes of the items to leave out.
        var skipped: [Int] = []
        /// Indexes of the items that need the warning.
        var warned: [Int] = []
        var message: String?

        var canProceedSilently: Bool { skipped.isEmpty && warned.isEmpty }
    }

    static func decide(_ operation: ProvenanceOperation, batch: [ProvenanceFacts]) -> BatchDecision {
        var result = BatchDecision()
        var firstMessage: String?
        for (index, facts) in batch.enumerated() {
            let decision = decide(operation, facts)
            switch decision {
            case .proceed: continue
            case .warn: result.warned.append(index)
            case .skip: result.skipped.append(index)
            }
            if firstMessage == nil { firstMessage = decision.message }
        }
        guard let firstMessage else { return result }
        let affected = result.warned.count + result.skipped.count
        if affected == 1 || batch.count == 1 {
            result.message = firstMessage
        } else {
            var parts: [String] = []
            if !result.skipped.isEmpty { parts.append("\(result.skipped.count) of \(batch.count) photos will be left out") }
            if !result.warned.isEmpty { parts.append("\(result.warned.count) of \(batch.count) photos need attention") }
            result.message = "\(parts.joined(separator: "; ")). For example: \(firstMessage)"
        }
        return result
    }
}

/// Provenance facts for culled shots, read on this device, for the delete confirmations. Only what
/// the delete rule needs is read (whether an Apple Reference Image is attached).
enum CullProvenanceCheck {
    static func referenceFacts(for items: [CullItem]) async -> [ProvenanceFacts] {
        var result: [ProvenanceFacts] = []
        for item in items {
            if Task.isCancelled { break }
            var presence = ReferenceImagePresence.unknown
            if let file = item.primaryFile {
                presence = await AppleReferenceImageDetector.presence(ofFileAt: file.url)
            } else if !item.allAssetIdentifiers.isEmpty {
                let assets = PHAsset.fetchAssets(withLocalIdentifiers: item.allAssetIdentifiers, options: nil)
                var found: [PHAsset] = []
                assets.enumerateObjects { asset, _, _ in found.append(asset) }
                var seen: [ReferenceImagePresence] = []
                for asset in found { seen.append(await AppleReferenceImageDetector.presence(of: asset)) }
                if seen.contains(.present) { presence = .present } else if !seen.isEmpty && seen.allSatisfy({ $0 == .absent }) { presence = .absent }
            }
            result.append(ProvenanceFacts(referenceImage: presence))
        }
        return result
    }

    /// The extra sentence for a delete confirmation, or nil when nothing needs saying.
    static func deleteNote(for items: [CullItem]) async -> String? {
        ProvenanceGuard.decide(.cullDelete, batch: await referenceFacts(for: items)).message
    }
}
