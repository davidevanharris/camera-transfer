import Foundation

/// Keeps the open cull's Continue Reviewing row up to date: counts, dates and the analysis state, written a
/// moment after the last change (and at once when the cull is closed). Only for the Cull tab's own session
/// (`sessionIndex` set); Best Photos and sample sessions are not listed.
extension CullSessionModel {
    /// One writer, so the rows are written in the order they changed.
    nonisolated static let sessionWriter = DispatchQueue(label: "CullSessionIndex.write", qos: .utility)

    /// The open source's row identity, kind and how to reopen it; nil for a source that cannot be listed.
    func sessionIdentity() -> (id: String, kind: CullSessionRecord.Kind, scope: CullPhotosScope?, excludeFavorites: Bool, root: URL?)? {
        switch source {
        case let photos as PhotosCullSource:
            return (CullSessionIdentity.photos(photos.scope, excludeFavorites: photos.excludeFavorites), .photos,
                    photos.scope, photos.excludeFavorites, nil)
        case let files as FileCullSource:
            if files.kind == .library { return (CullSessionIdentity.library, .library, nil, false, nil) }
            let values = try? files.root.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeURLKey])
            let root = files.root.standardizedFileURL.path
            var onVolume = root
            if let volume = values?.volume?.standardizedFileURL.path, root.hasPrefix(volume) {
                onVolume = String(root.dropFirst(volume.count))
            }
            return (CullSessionIdentity.folder(volumeID: values?.volumeUUIDString, pathOnVolume: onVolume), .folder, nil, false, files.root)
        default:
            return nil
        }
    }

    /// The analysis of the shown photos is finished (not stopped, paused or still running).
    var sessionAnalysisComplete: Bool {
        phase == .finished && !analysisIsIncomplete && !pausedByYou && !pausedInBackground
    }

    /// The oldest analysis version still shown (photos waiting to be analysed again), else the current one.
    var sessionAnalysisVersion: Int {
        staleFrames.compactMap { analyses[$0]?.version }.min() ?? FrameAnalysis.currentVersion
    }

    /// "Updating analysis: 120 of 400" (CullProgressHeader).
    var updatingLine: String? {
        CullContinueWording.updating(stale: staleFrames.count, total: updatingTotal, running: phase == .analysing)
    }

    var burstsToReviewCount: Int {
        visibleBursts.filter { needsReview($0) }.count
    }

    /// Writes the row a moment after the last change (decisions and regroups come in bursts).
    func noteSessionProgress() {
        guard sessionIndex != nil, source != nil, phase != .loading else { return }
        sessionNoteTask?.cancel()
        sessionNoteTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.noteSessionProgressNow()
        }
    }

    /// Writes the row now (also when the cull is closed).
    func noteSessionProgressNow() {
        sessionNoteTask?.cancel()
        sessionNoteTask = nil
        guard let index = sessionIndex, source != nil, phase != .loading, !items.isEmpty,
              let identity = sessionIdentity(), identity.id != sessionLeftListID else { return }
        let scoped = scopedItems
        let dates = scoped.compactMap(\.captureDate)
        let visible = visibleBursts
        let firstToReview = visible.first { needsReview($0) }
        let thumbnailID = firstToReview?.bestID ?? visible.first?.bestID ?? scoped.first?.id
        let existing = index.record(id: identity.id)
        var bookmark = existing?.folderBookmark
        if identity.kind == .folder, bookmark == nil, let root = identity.root {
            bookmark = try? root.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        let record = CullSessionRecord(id: identity.id, kind: identity.kind, photosScope: identity.scope,
                                       excludeFavorites: identity.excludeFavorites, folderBookmark: bookmark,
                                       title: sourceTitle, firstDate: dates.min(), lastDate: dates.max(),
                                       photoCount: scoped.count, burstsToReview: burstsToReviewCount,
                                       analysisComplete: sessionAnalysisComplete,
                                       analysisVersion: sessionAnalysisVersion, lastOpened: Date(),
                                       thumbnailAssetID: thumbnailID.flatMap { item($0)?.assetIdentifier })
        // Opened from Continue Reviewing: say once how many photos are new (only they need analysing).
        if let baseline = resumeBaseline, phase != .choosingCameras {
            resumeBaseline = nil
            if let line = CullContinueWording.newPhotos(CullSessionIndex.newPhotos(now: record.photoCount, before: baseline)) {
                message = line
                appendLog(line)
            }
        }
        CullSessionModel.sessionWriter.async {
            index.upsert(record)
            // Its photos (fewer once some are rejected) are made ready offline; an analysis running goes first.
            Task { @MainActor in OfflineReviewPreparer.shared.kick() }
        }
    }

    /// Finish ran an action. The cull leaves Continue Reviewing when nothing is left to review; otherwise its
    /// row is updated and it stays.
    func noteFinishApplied() {
        guard let index = sessionIndex, source != nil, let identity = sessionIdentity() else { return }
        if CullSessionIndex.leavesList(finishApplied: true, burstsToReview: burstsToReviewCount,
                                       analysisComplete: sessionAnalysisComplete) {
            sessionNoteTask?.cancel()
            sessionNoteTask = nil
            sessionLeftListID = identity.id
            appendLog("Finished: \(sourceTitle) leaves Continue Reviewing")
            CullSessionModel.sessionWriter.async {
                index.finish(id: identity.id)
                // Its offline copies go.
                Task { @MainActor in OfflineReviewPreparer.shared.kick() }
            }
        } else {
            noteSessionProgressNow()
        }
    }
}
