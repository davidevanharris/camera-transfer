import Foundation

// Safety rules the importer applies before it claims something or destroys anything. Pure where
// possible so each rule has a regression test (findings refer to the safety review).

// MARK: - Off the card (finding 1)

enum ImportCardStage {
    /// Units of `unitIDs` that are not off the card: neither copied into staging (kept there even
    /// when Photos rejected them), nor in their destination, nor already imported. A unit that failed
    /// to copy (read error, two reads that disagree, size mismatch), was skipped for space or was
    /// never reached is still only on the card.
    static func notCopied(_ unitIDs: [String], state: ImportSessionState) -> Int {
        unitIDs.filter { !isOffTheCard($0, state: state) }.count
    }

    static func isOffTheCard(_ unitID: String, state: ImportSessionState) -> Bool {
        if state.stagedRecords[unitID] != nil { return true }
        switch state.status(of: unitID) {
        case .done, .alreadyImported, .staged, .delivering, .rawCheckPending, .inPhotosRAWUnconfirmed: return true
        case .pending, .failed, .skippedForSpace: return false
        }
    }

    /// What the running import says once card reading has ended.
    /// `cardNeeded`: photos only on the card over every session of it (`CardRemovalSafety`); while it
    /// is above 0 the run's own "all copied" never says the card can be removed.
    /// `notImported`: files on the card no import took; `incompleteListing`: the card's listing was
    /// cut short (its percentage). Either keeps "you can remove it" away.
    /// `destination`: where the import puts the photos (named in "Adding to … continues").
    static func message(notCopied: Int, keepForDelete: Bool, cardNeeded: Int = 0, notImported: Int = 0,
                        incompleteListing: Int? = nil, destination: ImportDestinationKind = .photos) -> String {
        let adding = "Adding to \(placeName(destination)) continues\u{2026}"
        if notCopied > 0 {
            let items = notCopied == 1 ? "1 item" : "\(notCopied) items"
            return "\(items) could not be copied off the card. Keep the card and don\u{2019}t format it; the summary lists what is missing."
        }
        if cardNeeded > 0 {
            return CardRemovalWording.keepLine(cardNeeded) + " " + adding
        }
        if keepForDelete {
            return "All files are copied off the card. " + adding + " Keep the card connected to delete the imported files from it afterwards."
        }
        if let incompleteListing {
            return CardRemovalWording.incompleteListingLine(incompleteListing) + " " + adding
        }
        if notImported > 0 {
            return CardRemovalWording.notImportedLine(notImported) + " " + adding
        }
        return "All files are copied off the card: you can remove it. " + adding
    }

    /// Where the import puts the photos, inside a sentence: "Adding to Files", "12 of 40 in Files".
    static func placeName(_ destination: ImportDestinationKind) -> String {
        switch destination {
        case .photos: return "Photos"
        case .appFolder: return "Files"
        case .share: return "the share list"
        }
    }
}

// MARK: - Units for a resume

enum ImportResumeUnits {
    /// The session's units for a run: from the card's listing when the open card is the session's
    /// and lists every file of the unit, else from the unit's staged copy (no card needed). `unlisted`
    /// are the units still to do that neither provides: the card is not open, or it listed nothing or
    /// only part of its files (as it can right after the phone was unlocked). The engine reports
    /// those as still on the card (`unlistedStayOnCard`) instead of dropping them.
    ///
    /// A file found under a recorded path counts only when it still looks like the file of this
    /// import (audit finding 3): the unit's files together have the size recorded when the session
    /// began, and a file with a staged copy has that copy's size. Another card with the same folder
    /// and file names is not taken for this one.
    static func build(state: ImportSessionState, listed: [String: ImportItem], cardIsOpen: Bool,
                      includeFailed: Bool = false) -> (units: [ImportUnit], unlisted: [String]) {
        let remaining = Set(state.remaining(includingFailed: includeFailed))
        var units: [ImportUnit] = []
        var unlisted: [String] = []
        let legacy = legacyIndex(listed)
        for (index, ids) in state.header.units.enumerated() {
            let unitID = ids.joined(separator: "+")
            // A camera's files are listed under ids that now keep the card slot folder; a record of an
            // older version names them by their path from DCIM (audit finding 7).
            let found = ids.compactMap { id in listed[id] ?? legacy[id]?.withID(id) }
            if cardIsOpen && found.count == ids.count && looksLikeTheSameFiles(found, index: index, unitID: unitID, state: state) {
                units.append(ImportUnit(items: found))
            } else if let staged = state.stagedRecords[unitID] {
                units.append(staged.unit)
            } else if remaining.contains(unitID) {
                unlisted.append(unitID)
            }
        }
        return (units, unlisted)
    }

    static let changedOnCardReason = "This file changed on the card after the import began. Import it again from the card."

    /// Units still to do whose files the open card lists, all of them, but not as this import recorded
    /// them (another size): a file rewritten by the camera, or another card's file at the same path.
    /// They are not imported from the card (`build` leaves them out) and fail with
    /// `changedOnCardReason`, instead of stopping the run as if the card were gone.
    static func changedOnCard(state: ImportSessionState, listed: [String: ImportItem], cardIsOpen: Bool,
                              includeFailed: Bool = false) -> Set<String> {
        guard cardIsOpen else { return [] }
        let remaining = Set(state.remaining(includingFailed: includeFailed))
        let legacy = legacyIndex(listed)
        var changed = Set<String>()
        for (index, ids) in state.header.units.enumerated() {
            let unitID = ids.joined(separator: "+")
            guard remaining.contains(unitID), state.stagedRecords[unitID] == nil else { continue }
            let found = ids.compactMap { id in listed[id] ?? legacy[id]?.withID(id) }
            if found.count == ids.count && !looksLikeTheSameFiles(found, index: index, unitID: unitID, state: state) {
                changed.insert(unitID)
            }
        }
        return changed
    }

    /// Listed files by their path from DCIM, for the ids of older records: only where exactly one
    /// listed file has that path and its id is not the path itself.
    static func legacyIndex(_ listed: [String: ImportItem]) -> [String: ImportItem] {
        var byPath: [String: [ImportItem]] = [:]
        for item in listed.values where item.id != item.relativePath {
            byPath[item.relativePath, default: []].append(item)
        }
        var result: [String: ImportItem] = [:]
        for (path, items) in byPath where items.count == 1 && listed[path] == nil {
            result[path] = items[0]
        }
        return result
    }

    /// The listed files of unit `index` have the size the session recorded for it (when it did) and
    /// the sizes of the unit's staged copy (when there is one).
    static func looksLikeTheSameFiles(_ found: [ImportItem], index: Int, unitID: String, state: ImportSessionState) -> Bool {
        if let sizes = state.header.unitBytes, sizes.indices.contains(index) {
            guard found.reduce(Int64(0), { $0 + $1.size }) == sizes[index] else { return false }
        }
        if let staged = state.stagedRecords[unitID] {
            for file in staged.files {
                guard let item = found.first(where: { $0.id == file.id }), file.size <= 0 || item.size == file.size else { return false }
            }
        }
        return true
    }

    /// The card connected now is known to be another card than the session's: both identities are
    /// known and differ. Unknown on either side is not a mismatch (cameras over USB report none).
    /// A card with no volume UUID is identified by name, capacity and DCIM folders, which change when
    /// the camera adds a folder: when the card registry recognised the current card from the recorded
    /// id (`CardRegistry.match`'s looser rule), it is the same card. Each file is still checked
    /// against its recorded size before it is read (`looksLikeTheSameFiles`).
    static func isDifferentCard(recorded: String?, current: String?, knownCards: [CardRecord] = []) -> Bool {
        guard let recorded, !recorded.isEmpty, let current, !current.isEmpty else { return false }
        return !CardRegistry.sameKnownCard(recorded: recorded, current: current, in: knownCards)
    }

    static func differentCardNote(_ sourceName: String) -> String {
        "This doesn\u{2019}t look like the card this import came from. Connect \(sourceName), then tap Resume."
    }
}

// MARK: - Unfinished sessions (findings 2 and 3)

enum ImportSessionWording {
    /// What an unfinished import still needs. `cardConnected`: its card is connected and open now
    /// (then Resume is all it takes; never "connect it" while it is connected).
    static func interruptedMessage(_ state: ImportSessionState, cardConnected: Bool = false) -> String {
        let remaining = state.remaining(includingFailed: false).count
        let awaiting = state.stagedAwaitingIDs.count
        let kept = state.stagedFailedIDs.count
        var parts: [String] = []
        if awaiting > 0 {
            parts.append(awaiting == 1
                         ? "1 of its items is already copied to this device and goes to Photos without the card: tap Resume."
                         : "\(awaiting.formatted()) of its items are already copied to this device and go to Photos without the card: tap Resume.")
        }
        let needCard = remaining - awaiting
        if needCard > 0 {
            let count = needCard == 1 ? "1 photo is" : "\(needCard.formatted()) photos are"
            parts.append(cardConnected
                         ? "\(count) still on the card. Tap Resume to import them."
                         : "\(count) still on the card. Connect the card, then tap Resume.")
        }
        if kept > 0 {
            parts.append(kept == 1
                         ? "1 that Photos did not take is kept in this app until you try again or save it to Files."
                         : "\(kept.formatted()) that Photos did not take are kept in this app until you try again or save them to Files.")
        }
        let head = "The import from \(state.header.sourceName) is unfinished."
        return ([head] + parts).joined(separator: " ")
    }

    /// The confirmation before discarding an unfinished import: says how many photos exist only
    /// in the app's staging folder.
    static func discardMessage(_ state: ImportSessionState) -> String {
        let remaining = state.remaining(includingFailed: false).count
        let onlyHere = state.filesOnlyInStaging
        let left = remaining == 1 ? " (1 item still to do)" : (remaining > 1 ? " (\(remaining.formatted()) items still to do)" : "")
        var text = "You won't be able to resume this import any more\(left). Items not copied yet stay on \(state.header.sourceName). Photos already imported stay in Photos."
        if onlyHere > 0 {
            let files = onlyHere == 1 ? "1 file exists" : "\(onlyHere.formatted()) files exist"
            text += " \(files) only in this app (copied off the card, not in Photos) and will be deleted from this device. If the card was erased, they are gone for good."
        }
        // Photos that exist only on the card: removing this record does not copy them anywhere.
        let onlyOnCard = CardRemovalSafety.photosOnlyOnCard(state)
        if onlyOnCard > 0 {
            let photos = onlyOnCard == 1 ? "1 photo is" : "\(onlyOnCard.formatted()) photos are"
            text += " \(photos) only on \(state.header.sourceName). If the card is formatted or erased, \(onlyOnCard == 1 ? "it is" : "they are") gone for good."
            text += " " + MissingPhotosWording.savedInFiles
        }
        let pending = state.rawHeldIDs.count
        if pending > 0 {
            let pairs = pending == 1 ? "1 pair is" : "\(pending.formatted()) pairs are"
            let files = state.filesHeldForRAW
            text += " \(pairs) already in Photos, but their RAW files are not checked yet: their copies (\(files == 1 ? "1 file" : "\(files.formatted()) files")) are saved to \(AppIdentity.filesPath(ImportStagingJanitor.recoveredFolderName)), not deleted."
        }
        return text
    }

    static func discardButtonTitle(_ state: ImportSessionState) -> String {
        let onlyHere = state.filesOnlyInStaging
        switch onlyHere {
        case 0: return "Discard Unfinished Import"
        case 1: return "Delete 1 Copy and Discard"
        default: return "Delete \(onlyHere.formatted()) Copies and Discard"
        }
    }
}

/// Staging folders no journal refers to (left by older versions, which cleared the journal while
/// a copy Photos had rejected was still kept) are never deleted: their files are moved to the
/// app's folder in Files, so nothing is lost silently.
enum ImportStagingJanitor {
    static let recoveredFolderName = "Recovered imports"

    /// Moves the files of unreferenced staging folders into `documents/Recovered imports/<folder>/`
    /// and removes the folders that held no complete file. Partial copies (".x.part", ".verify-x")
    /// are not photos and are discarded. Returns how many files were recovered.
    @discardableResult
    static func recoverOrphans(stagingRoot: URL, referencedSessionIDs: Set<String>, documents: URL) -> Int {
        let fileManager = FileManager.default
        let referenced = Set(referencedSessionIDs.map(ImportJournal.folderName))
        let folders = (try? fileManager.contentsOfDirectory(at: stagingRoot, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        var recovered = 0
        for folder in folders where !referenced.contains(folder.lastPathComponent) {
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            let files = completeFiles(in: folder)
            if files.isEmpty {
                try? fileManager.removeItem(at: folder)
                continue
            }
            let target = documents
                .appendingPathComponent(recoveredFolderName, isDirectory: true)
                .appendingPathComponent(folder.lastPathComponent, isDirectory: true)
            var moved = 0
            for file in files {
                do {
                    try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
                    try fileManager.moveItem(at: file, to: uniqueURL(for: file.lastPathComponent, in: target))
                    moved += 1
                } catch {
                    continue
                }
            }
            recovered += moved
            // The folder goes only once every complete file left it.
            if completeFiles(in: folder).isEmpty { try? fileManager.removeItem(at: folder) }
        }
        return recovered
    }

    static func completeFiles(in folder: URL) -> [URL] {
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        var result: [URL] = []
        while let url = enumerator?.nextObject() as? URL {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let name = url.lastPathComponent
            if name.hasPrefix(".") && (name.hasSuffix(".part") || name.hasPrefix(".verify-")) { continue }
            result.append(url)
        }
        return result.sorted { $0.path < $1.path }
    }

    /// `name` in `folder`, or `stem-2.ext`, `stem-3.ext`, ... when taken (never overwrites).
    static func uniqueURL(for name: String, in folder: URL) -> URL {
        let fileManager = FileManager.default
        var candidate = folder.appendingPathComponent(name)
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)")
            counter += 1
        }
        return candidate
    }
}

// MARK: - Identity before deleting from the card (finding 4)

enum ImportDeleteIdentity {
    enum CardMatch: Equatable { case same, different, unknown }

    static let notSameFileReason = "Not deleted: could not confirm it is the same file that was imported."
    static let differentCardReason = "Not deleted: this does not look like the card the files were imported from."

    /// Whether the card now connected is the one the session imported from. Unknown when the
    /// session did not record one (older sessions, cameras over USB); the per-file checks still apply.
    static func sameCard(recorded: String?, current: String?) -> CardMatch {
        guard let recorded, !recorded.isEmpty else { return .unknown }
        guard let current, !current.isEmpty else { return .different }
        return recorded == current ? .same : .different
    }

    /// Whether the card's current file still looks like the one copied: same name, same size, and
    /// the same modification or capture time where both are known. With no date to compare, only a
    /// stored checksum (checked by reading the file again) can confirm it.
    static func metadataMatches(record: StagedFileRecord, current: ImportItem) -> Bool {
        guard record.filename.uppercased() == current.filename.uppercased(),
              record.size > 0, record.size == current.size else { return false }
        var dateConfirmed = false
        if let then = record.modified, let now = current.modified {
            let lhs = Int64(then.timeIntervalSince1970.rounded(.down))
            let rhs = Int64(now.timeIntervalSince1970.rounded(.down))
            // FAT times have 2-second steps; a time-zone change shifts them by whole hours, which only
            // a checksum may then confirm.
            let agrees = record.sha256 != nil ? ContentIdentity.timesAgree(lhs, rhs, tolerance: 2) : abs(lhs - rhs) <= 2
            guard agrees else { return false }
            dateConfirmed = true
        }
        if let then = record.captureDate, let now = current.captureDate {
            guard abs(then.timeIntervalSince(now)) < 1.5 else { return false }
            dateConfirmed = true
        }
        return dateConfirmed || record.sha256 != nil
    }

    /// The files of a session that may be offered for deletion: verified in the session, and the
    /// card's current file still matches what was copied (a swapped or reused card offers nothing).
    static func deletable(_ items: [ImportItem], state: ImportSessionState, currentVolume: String?) -> [ImportItem] {
        if sameCard(recorded: state.header.sourceVolume, current: currentVolume) == .different { return [] }
        let eligible = ImportDeletePolicy.eligible(items, verifiedIDs: state.verifiedFileIDs,
                                                   destination: state.header.options.destination)
        return eligible.filter { item in
            guard let record = state.doneFileRecords[item.id] else { return false }
            return metadataMatches(record: record, current: item)
        }
    }

    /// A folder source's file right before it is removed: same size and modification time as listed.
    static func fileStillMatches(_ url: URL, item: ImportItem) -> Bool {
        fileStillMatches(url, size: item.size, modified: item.modified)
    }

    /// The file at `url` right now has this size and (when given) this modification time, read
    /// fresh from the disk (a card swapped at the same path is noticed).
    static func fileStillMatches(_ url: URL, size expected: Int64, modified listed: Date?) -> Bool {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        guard let values = try? fresh.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let size = values.fileSize, Int64(size) == expected else { return false }
        if let listed {
            guard let now = values.contentModificationDate,
                  abs(now.timeIntervalSince(listed)) <= 2 else { return false }
        }
        return true
    }
}

/// The identity of the card a folder source reads (`CardIdentity`: the volume UUID when there is one,
/// else a fingerprint), read fresh each time so a swapped card is noticed.
enum CardVolumeIdentity {
    static func current(of root: URL) -> String? {
        var fresh = root
        fresh.removeAllCachedResourceValues()
        guard (try? fresh.resourceValues(forKeys: [.volumeNameKey]))?.volumeName != nil else { return nil }
        let identity = CardIdentity(CardVolumeReader.read(fresh))
        return identity.kind.rawValue + ":" + identity.key
    }
}

// MARK: - Device delete outcome (finding 19)

/// What one file's deletion came to, from the camera's answer and its file list afterwards.
enum DeviceDeleteOutcome: Equatable {
    case deleted
    case notConfirmed

    /// `stillListed`: nil when the camera's list could not be read after the request (not proof of
    /// anything, so an error then is not called deleted).
    static func classify(error: Bool, stillListed: Bool?) -> DeviceDeleteOutcome {
        if !error { return .deleted }
        return stillListed ?? true ? .notConfirmed : .deleted
    }
}

// MARK: - Duplicates (finding 12)

enum ImportDuplicateGuard {
    /// The button the reason below names (on the Not Added list).
    static let addAnywayTitle = "Add Anyway"

    static func addAnywayQuestion(_ count: Int) -> String {
        "Add \(count == 1 ? "1 photo" : "\(count.formatted()) photos") anyway?"
    }

    static let addAnywayMessage = "This app can\u{2019}t check whether they are already in Photos. If they are, Photos will have them twice."

    static let notRetriedReason = "Not added again: it may already be in Photos (the import stopped or Photos reported an error while adding it, and this app can\u{2019}t read Photos to check). Look in Photos; if it is missing, use Add Anyway."
}
