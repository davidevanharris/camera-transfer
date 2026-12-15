import Foundation

// Earlier versions marked a Wi-Fi download "downloaded" before (and whether or not) it reached
// Photos. Two things put that right:
// - `DownloadReconciler`, on every camera listing: a camera file marked downloaded with no confirmed
//   delivery (not waiting for Photos, no record, no copy in this app, not found in Photos) is offered
//   again by "Download all new";
// - `DeliveryRepair`, once after updating: files kept in this app that were meant for Photos and
//   have no record of reaching it are offered ("Add them now?"), and files marked downloaded that
//   are neither in this app nor in Photos are explained (they are still on the camera).
// Nothing is ever deleted or added without the person's tap.

enum DownloadReconciler {
    /// Camera files marked downloaded whose delivery cannot be confirmed anywhere.
    static func unconfirmed(listed: [RemotePhoto], downloaded: Set<String>, pendingKeys: Set<String>,
                            delivered: (String) -> Bool, hasLocalCopy: (RemotePhoto) -> Bool,
                            inPhotos: (RemotePhoto) -> Bool) -> [RemotePhoto] {
        listed.filter { photo in
            let key = AutoTransferKeys.key(photo)
            guard downloaded.contains(photo.id) || downloaded.contains(key) else { return false }
            if pendingKeys.contains(photo.id) || pendingKeys.contains(key) { return false }
            if delivered(photo.id) || delivered(key) { return false }
            if hasLocalCopy(photo) { return false }
            if inPhotos(photo) { return false }
            return true
        }
    }
}

/// What the one-time check found for one camera.
struct DeliveryRepairFinding: Equatable, Sendable {
    var camera: CameraModel
    /// Files kept in this app that were meant for Photos and have no record of reaching it.
    var notAdded: [URL] = []
    /// Items those files make (a RAW+JPEG pair is one).
    var notAddedItems = 0
    /// Camera files marked downloaded that are neither in this app nor found in Photos.
    var neverConfirmed = 0
    /// Photos could be checked (Full or Limited access); otherwise "no record of being added".
    var photosChecked = true

    var isEmpty: Bool { notAdded.isEmpty && neverConfirmed == 0 }

    /// The words of the offer.
    var message: String {
        var parts: [String] = []
        if notAddedItems > 0 {
            parts.append(photosChecked
                ? "\(PhotosWording.items(notAddedItems)) downloaded from \(camera.displayName) were never added to Photos. They are kept in this app (\(AppTab.onDevice.title) › \(camera.shortName)). Add them now?"
                : "\(PhotosWording.items(notAddedItems)) downloaded from \(camera.displayName) have no record of being added to Photos (the app cannot check Photos with add-only access). They are kept in this app (\(AppTab.onDevice.title) › \(camera.shortName)). Add them now?")
        }
        if neverConfirmed > 0 {
            parts.append("\(PhotosWording.items(neverConfirmed)) from \(camera.displayName) were marked downloaded but were never confirmed in Photos or in this app. They should still be on the camera: connect it to get them again (they show as new).")
        }
        return parts.joined(separator: "\n\n")
    }
}

enum DeliveryRepair {
    static let doneKey = "deliveryRepair.v1.done"

    static func isDone(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: doneKey) }
    static func markDone(_ defaults: UserDefaults = .standard) { defaults.set(true, forKey: doneKey) }

    /// A path inside a camera folder that holds files deliberately saved to Files (card import to
    /// "Files", "Save to Files") rather than camera downloads.
    static func isFilesDestination(_ relativePath: String) -> Bool {
        relativePath.components(separatedBy: "/").contains("Imported")
    }

    /// Pure core, for tests.
    static func scan(camera: CameraModel, files: [LocalFile], facts: [String: AppFileFacts],
                     knowledge: PhotosKnowledge, deliveries: AppFileDeliveries,
                     destination: WirelessDestination, videosToPhotos: Bool,
                     downloadedIDs: Set<String>) -> DeliveryRepairFinding {
        var finding = DeliveryRepairFinding(camera: camera, photosChecked: knowledge.existingAssets != nil)
        // Waiting for Photos, or part of an item not downloaded whole yet: that item finishes them.
        let pendingFiles = Set(deliveries.pending().flatMap(\.files)).union(deliveries.partialPaths())
        if destination == .photos {
            var candidates: [URL] = []
            for file in files {
                guard let fact = facts[file.id] else { continue }
                if isFilesDestination(fact.relativePath) || pendingFiles.contains(fact.relativePath) { continue }
                let unit = WirelessUnit(primary: RemotePhoto(folder: "", filename: file.name), raw: nil)
                guard unit.photosCanTake else { continue }
                if file.kind == .video && !videosToPhotos { continue }
                // Ever sent (a record or a link, even if gone from Photos since): not "never added".
                if knowledge.everSent(fact) { continue }
                switch knowledge.status(fact) {
                case .inPhotos: continue
                case .onlyHere, .unknown: candidates.append(file.url)
                }
            }
            finding.notAdded = candidates
            finding.notAddedItems = PhotoExporter.makeItems(from: candidates).count
        }
        let localNames = Set(files.map { $0.name.uppercased() })
        let pendingKeys = deliveries.pendingKeys(camera: camera)
        for id in downloadedIDs where !id.contains("|") {
            let name = (id as NSString).lastPathComponent
            if pendingKeys.contains(id) || deliveries.delivered(id, camera: camera) != nil { continue }
            if localNames.contains(name.uppercased()) { continue }
            if knowledge.cameraFileInPhotos(name: name, camera: camera, date: nil) { continue }
            finding.neverConfirmed += 1
        }
        return finding
    }

    /// Scans every camera folder (off the main thread).
    static func scanAll(store: LibraryStore = .shared, deliveries: AppFileDeliveries = .shared) -> [DeliveryRepairFinding] {
        let knowledge = PhotosKnowledgeLoader.load(deliveries: deliveries)
        let destination = WirelessDestination.current().destination
        var findings: [DeliveryRepairFinding] = []
        for camera in CameraModel.displayOrder {
            let files = store.files(for: camera)
            let facts = PhotosKnowledgeLoader.facts(for: files, deliveries: deliveries)
            let finding = scan(camera: camera, files: files, facts: facts, knowledge: knowledge, deliveries: deliveries,
                               destination: destination, videosToPhotos: WirelessDestination.videosToPhotos(camera),
                               downloadedIDs: store.downloadedIDs(for: camera))
            if !finding.isEmpty { findings.append(finding) }
        }
        return findings
    }
}

extension PhotosKnowledge {
    /// The app has a record or link for this file (it was sent to Photos at some point).
    func everSent(_ file: AppFileFacts) -> Bool {
        if let record = records[file.relativePath], record.check.reachedPhotos { return true }
        return !(links[file.name.uppercased()] ?? []).filter { $0.camera == nil || file.camera == nil || $0.camera == file.camera }.isEmpty
    }
}
