import Foundation
import Photos

// Apple Reference Image (iPhone 18 Pro, iOS/iPadOS/macOS 27): Apple's own signed-capture format, not
// C2PA. What Apple documents for apps (Photos framework and SwiftUI, iOS 27.0+):
// - PHReferenceImageInfo(asset:) / PHReferenceImageInfo(fileURL:) (HEIC, JPEG or DNG)
// - PHReferenceImageInfo.imageContainsReferenceImageData: Bool (reads image metadata on first access)
// - SwiftUI View.photosReferenceImageViewer(asset:onProcessingCompletion:) and
//   photosReferenceImageViewer(fileURL:onProcessingCompletion:): Apple's viewer. When it processes a
//   reference image it creates a new asset and deletes the original, so the app must follow the new
//   identifier.
// Apple documents no verification result, no PHAssetResourceType and no ImageIO key for it, so this
// app can say "present" and nothing about whether it verifies: "verified by iOS: unknown".
// Documentation: developer.apple.com/documentation/photos/phreferenceimageinfo

struct AppleReferenceImageReport: ProvenanceReport, Equatable {
    var presence: ReferenceImagePresence

    var kind: ProvenanceKind { .appleReferenceImage }

    var badge: ProvenanceBadge { presence == .present ? .appleReferenceImage : .none }

    var facts: ProvenanceFacts { ProvenanceFacts(referenceImage: presence) }

    var summary: ProvenanceSummary {
        switch presence {
        case .present:
            return ProvenanceSummary(
                kind: .appleReferenceImage,
                title: "Apple Reference Image",
                headline: "Apple Reference Image present; verified by iOS: unknown",
                details: [
                    "iOS lets apps detect the reference image and open it in Apple's viewer, but gives apps no verification result.",
                    "Keep the original in Photos: copies, resized exports and composites made by apps do not carry it."
                ],
                verification: "Present; verified by iOS: unknown (Apple's own viewer does the checking).",
                tone: .neutral)
        case .absent:
            return ProvenanceSummary(kind: .appleReferenceImage, title: "Apple Reference Image",
                                     headline: "No Apple Reference Image", details: [],
                                     verification: "Not present.", tone: .neutral)
        case .unknown:
            return ProvenanceSummary(kind: .appleReferenceImage, title: "Apple Reference Image",
                                     headline: "Apple Reference Image: unknown",
                                     details: ["Detecting it needs iOS or iPadOS 27."],
                                     verification: "Not checked.", tone: .neutral)
        }
    }
}

enum AppleReferenceImageDetector {
    /// Whether this system has the PhotoKit API.
    static var isAvailable: Bool {
        if #available(iOS 27, *) { return true }
        return false
    }

    /// Reads the asset's metadata (on a background task; Apple notes the first access reads metadata).
    static func presence(of asset: PHAsset) async -> ReferenceImagePresence {
        guard #available(iOS 27, *) else { return .unknown }
        guard asset.mediaType == .image else { return .absent }
        return await Task.detached(priority: .utility) { () -> ReferenceImagePresence in
            PHReferenceImageInfo(asset: asset).imageContainsReferenceImageData ? .present : .absent
        }.value
    }

    /// For a file (HEIC, JPEG or DNG) the app can read.
    static func presence(ofFileAt url: URL) async -> ReferenceImagePresence {
        guard #available(iOS 27, *) else { return .unknown }
        return await Task.detached(priority: .utility) { () -> ReferenceImagePresence in
            PHReferenceImageInfo(fileURL: url).imageContainsReferenceImageData ? .present : .absent
        }.value
    }
}

/// Runs both readers for a photo. Reading is local: Photos is never asked to download from iCloud.
enum ProvenanceInspector {
    static func reports(forFileAt url: URL) async -> [any ProvenanceReport] {
        var reports: [any ProvenanceReport] = []
        let data = try? Data(contentsOf: url, options: .mappedIfSafe)
        if let data, let report = C2PAReport.inspect(data) {
            reports.append(report)
        }
        let presence = await AppleReferenceImageDetector.presence(ofFileAt: url)
        if presence == .present {
            reports.append(AppleReferenceImageReport(presence: presence))
        }
        return reports
    }

    static func reports(for asset: PHAsset) async -> [any ProvenanceReport] {
        var reports: [any ProvenanceReport] = []
        if let data = await originalPhotoData(for: asset), let report = C2PAReport.inspect(data) {
            reports.append(report)
        }
        let presence = await AppleReferenceImageDetector.presence(of: asset)
        if presence == .present {
            reports.append(AppleReferenceImageReport(presence: presence))
        }
        return reports
    }

    /// The original photo resource's bytes, if they are on this device (`isNetworkAccessAllowed` off).
    static func originalPhotoData(for asset: PHAsset) async -> Data? {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { $0.type == .photo }) ?? resources.first(where: { $0.type == .alternatePhoto }) else {
            return nil
        }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        let buffer = ProvenanceDataBuffer()
        return await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            _ = PHAssetResourceManager.default().requestData(for: resource, options: options, dataReceivedHandler: { chunk in
                buffer.append(chunk)
            }, completionHandler: { error in
                continuation.resume(returning: error == nil ? buffer.data : nil)
            })
        }
    }
}

final class ProvenanceDataBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()

    func append(_ chunk: Data) {
        lock.lock()
        storage.append(chunk)
        lock.unlock()
    }

    var data: Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
