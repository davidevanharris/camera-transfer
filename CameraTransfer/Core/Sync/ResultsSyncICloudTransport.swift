import Foundation

/// Results sync through iCloud documents: the only file in the app that talks to iCloud. Each device keeps
/// its own documents ("<install id>-marks.photoresults", "<install id>-analysis-07.photoresults") in the app's
/// iCloud container's Documents folder; iCloud Drive copies them to the person's other devices. Only these
/// small results documents go there: never a photo, never a file name (see ResultsDocument.swift).
///
/// - The container is looked up off the main thread (Apple: the lookup can take a while and must not run on
///   the main thread); no container (iCloud off for the app, or signed out) is reported as unavailable in
///   words, never an error that stops the app. The iCloud account is checked again before every read and
///   write (`ubiquityIdentityToken`, which is quick): after signing out, or into another account, the folder
///   found earlier is not used again.
/// - Reads and writes are coordinated (NSFileCoordinator), so iCloud never sees half a file; writes are
///   atomic, so a write cut short (the app suspended, iCloud gone) leaves the earlier document whole.
/// - A metadata query notices other devices' documents and asks iCloud to download ones not here yet. It
///   starts on the main thread (it needs a run loop) and only after the container was looked up once (Apple:
///   on iOS that lookup must come before searching the container). It tells the coordinator only when
///   another device's document changed, not for this device's own uploads.
/// - Conflict versions of a document are read and handed on with the rest (the caller merges them, and the
///   merge is commutative, so nothing is lost), then cleared inside a coordinated write, as Apple requires.
///
/// Untested without two signed devices: the unit tests use InMemoryResultsTransport.
final class ResultsSyncICloudTransport: ResultsSyncTransport, @unchecked Sendable {
    static let containerIdentifier = "iCloud.com.davidharris.CameraTransfer"

    enum TransportError: Error {
        case unavailable
    }

    private let lock = NSLock()
    private var cachedFolder: URL?
    /// The iCloud account the cached folder belongs to.
    private var cachedAccount: NSObjectProtocol?
    private var onChange: (@Sendable () -> Void)?
    /// Names of this device's own documents (written here), left out of the change notice.
    private var ownNames: Set<String> = []
    /// Main thread only.
    private var query: NSMetadataQuery?
    private var queryObservers: [NSObjectProtocol] = []
    private var lastSignature: [String]?

    func availability() async -> ResultsSyncAvailability {
        await documentsFolder() == nil ? .unavailable(ResultsSyncWording.notAvailable) : .available
    }

    func readAll() async throws -> ResultsSyncReadResult {
        guard let folder = await documentsFolder() else { throw TransportError.unavailable }
        return await Task.detached(priority: .utility) { Self.readFolder(folder) }.value
    }

    func write(_ document: ResultsDocument, part: ResultsSyncPart) async throws {
        guard let folder = await documentsFolder() else { throw TransportError.unavailable }
        let data = try ResultsFileCodec.encode(document)
        let name = part.fileName(device: document.device)
        let url = folder.appendingPathComponent(name)
        lock.lock()
        ownNames.insert(name)
        lock.unlock()
        try await Task.detached(priority: .utility) {
            var coordinationError: NSError?
            var writeError: Error?
            NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
                do { try data.write(to: target, options: .atomic) } catch { writeError = error }
            }
            if let error = writeError ?? coordinationError { throw error }
        }.value
    }

    func removeOwn(named name: String) async throws {
        guard let folder = await documentsFolder() else { throw TransportError.unavailable }
        let url = folder.appendingPathComponent(name)
        try await Task.detached(priority: .utility) {
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            var coordinationError: NSError?
            var removeError: Error?
            NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { target in
                do { try FileManager.default.removeItem(at: target) } catch { removeError = error }
            }
            if let error = removeError ?? coordinationError { throw error }
        }.value
    }

    /// The signed-in iCloud account's identity token, archived (Apple: archive the token to compare it with
    /// the one at a later launch). Nil when signed out.
    func currentAccount() async -> Data? {
        guard let token = FileManager.default.ubiquityIdentityToken else { return nil }
        return try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: false)
    }

    /// Tokens are compared with `isEqual` once unarchived (Apple's way); the bytes when they cannot be.
    func isSameAccount(_ a: Data, _ b: Data) -> Bool {
        if a == b { return true }
        func token(_ data: Data) -> NSObject? {
            guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
            unarchiver.requiresSecureCoding = false
            defer { unarchiver.finishDecoding() }
            return unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? NSObject
        }
        guard let x = token(a), let y = token(b) else { return false }
        return x.isEqual(y)
    }

    func startObserving(_ onChange: @escaping @Sendable () -> Void) {
        lock.lock()
        self.onChange = onChange
        lock.unlock()
        // The container is looked up first (off the main thread); the query then starts on the main thread,
        // which has the run loop a metadata query needs. Not at all when iCloud is not available.
        Task.detached(priority: .utility) { [weak self] in
            guard let self, await self.documentsFolder() != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let wanted = self.onChange != nil
                self.lock.unlock()
                if wanted { self.startQuery() }
            }
        }
    }

    func stopObserving() {
        lock.lock()
        onChange = nil
        lock.unlock()
        // Held strongly until stopped: the coordinator lets go of this transport right after, and a query
        // left running would keep its observers.
        if Thread.isMainThread {
            stopQuery()
        } else {
            DispatchQueue.main.async { self.stopQuery() }
        }
    }

    // MARK: Container

    /// The container's Documents folder, or nil when iCloud is not available for the app. Looked up off the
    /// main thread (the first lookup can take a while); a found folder is remembered.
    private func documentsFolder() async -> URL? {
        // Signed out, or iCloud Drive turned off for the app: nothing is read or written, and the folder found
        // earlier is forgotten. Another account: looked up again.
        guard let account = FileManager.default.ubiquityIdentityToken else {
            lock.lock()
            cachedFolder = nil
            cachedAccount = nil
            lock.unlock()
            return nil
        }
        lock.lock()
        let cached = (cachedAccount?.isEqual(account) ?? false) ? cachedFolder : nil
        lock.unlock()
        if let cached { return cached }
        let found: URL? = await Task.detached(priority: .utility) {
            let fileManager = FileManager.default
            guard let container = fileManager.url(forUbiquityContainerIdentifier: ResultsSyncICloudTransport.containerIdentifier) else {
                return nil
            }
            let documents = container.appendingPathComponent("Documents", isDirectory: true)
            do {
                try fileManager.createDirectory(at: documents, withIntermediateDirectories: true)
            } catch {
                return nil
            }
            return documents
        }.value
        lock.lock()
        if let found {
            cachedFolder = found
            cachedAccount = account
        }
        lock.unlock()
        return found
    }

    // MARK: Reading

    private static func readFolder(_ folder: URL) -> ResultsSyncReadResult {
        let fileManager = FileManager.default
        let keys: [URLResourceKey] = [.ubiquitousItemDownloadingStatusKey, .isUbiquitousItemKey]
        let entries = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [])) ?? []
        var blobs: [Data] = []
        var present: Set<String> = []
        for url in entries {
            let name = url.lastPathComponent
            // An item not downloaded yet can show as ".<name>.icloud": ask for it; it is read next time.
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                let realName = String(name.dropFirst().dropLast(".icloud".count))
                if realName.hasSuffix("." + ResultsFileCodec.fileExtension) { present.insert(realName) }
                try? fileManager.startDownloadingUbiquitousItem(at: folder.appendingPathComponent(realName))
                continue
            }
            guard url.pathExtension == ResultsFileCodec.fileExtension else { continue }
            present.insert(name)
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isUbiquitousItem == true, let status = values?.ubiquitousItemDownloadingStatus, status != .current {
                // Read only once this device has the newest version: a coordinated read of an older copy can wait for
                // the download without end, and every later read and write of results sync waits behind it. The
                // metadata query says when it arrived.
                try? fileManager.startDownloadingUbiquitousItem(at: url)
                continue
            }
            if let data = coordinatedRead(url) { blobs.append(data) }
            // Conflict versions: their results are merged with the rest (nothing is lost), then cleared.
            if let conflicts = NSFileVersion.unresolvedConflictVersionsOfItem(at: url), !conflicts.isEmpty {
                var read = 0
                for version in conflicts {
                    if let data = coordinatedRead(version.url) {
                        blobs.append(data)
                        read += 1
                    }
                }
                // Cleared only when every version was read (none is lost); removed inside a coordinated write.
                if read == conflicts.count {
                    var coordinationError: NSError?
                    NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forMerging, error: &coordinationError) { target in
                        for version in NSFileVersion.unresolvedConflictVersionsOfItem(at: target) ?? [] { version.isResolved = true }
                        try? NSFileVersion.removeOtherVersionsOfItem(at: target)
                    }
                }
            }
        }
        var result = ResultsFolderTransport.decodeAll(blobs)
        result.present = present
        return result
    }

    private static func coordinatedRead(_ url: URL) -> Data? {
        var result: Data?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { target in
            let size = (try? target.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard size <= ResultsFileCodec.maxFileBytes else { return }
            result = try? Data(contentsOf: target)
        }
        return coordinationError == nil ? result : nil
    }

    // MARK: Noticing other devices' documents

    private func startQuery() {
        guard query == nil else { return }
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K LIKE %@", NSMetadataItemFSNameKey, "*.\(ResultsFileCodec.fileExtension)")
        let center = NotificationCenter.default
        let handler: (Notification) -> Void = { [weak self] _ in self?.queryChanged() }
        queryObservers = [
            center.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main, using: handler),
            center.addObserver(forName: .NSMetadataQueryDidUpdate, object: query, queue: .main, using: handler)
        ]
        self.query = query
        query.start()
    }

    private func stopQuery() {
        query?.stop()
        query = nil
        for observer in queryObservers { NotificationCenter.default.removeObserver(observer) }
        queryObservers = []
        lastSignature = nil
    }

    /// Asks for documents not downloaded yet, then tells the coordinator to merge.
    private func queryChanged() {
        guard let query else { return }
        lock.lock()
        let own = ownNames
        let onChange = self.onChange
        lock.unlock()
        query.disableUpdates()
        // What other devices' documents look like now: name, last change and whether it is here.
        var signature: [String] = []
        for index in 0..<query.resultCount {
            guard let item = query.result(at: index) as? NSMetadataItem,
                  let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL else { continue }
            let status = item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String
            if status != NSMetadataUbiquitousItemDownloadingStatusCurrent {
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            }
            let name = url.lastPathComponent
            guard !own.contains(name) else { continue }
            let changed = (item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date)?.timeIntervalSince1970 ?? 0
            signature.append("\(name)|\(changed)|\(status ?? "-")")
        }
        query.enableUpdates()
        signature.sort()
        // This device's own uploads (progress updates come often) and repeats change nothing: no merge.
        guard signature != lastSignature else { return }
        lastSignature = signature
        onChange?()
    }
}
