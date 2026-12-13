import SwiftUI
import Observation
#if canImport(ImageCaptureCore)
import ImageCaptureCore
#endif

/// Thread-safe flag read by the import engine off the main actor.
final class ImportCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
    func set(_ newValue: Bool) {
        lock.lock()
        value = newValue
        lock.unlock()
    }
}

struct ImportSourceEntry: Identifiable {
    let id: String
    let name: String
    let kindLabel: String
    let source: ImportSource
}

/// State of the Import tab. Lives in AppModel for the app's lifetime, so an import keeps running while
/// the user looks at other tabs.
@MainActor
@Observable
final class ImporterModel {
    enum Phase: Equatable {
        case noSource
        case listing(String)
        case browsing
        case importing
        case finished
    }

    // Sources
    var sources: [ImportSourceEntry] = []
    /// Cards and folders whose import options (with the destination) were shown once; after that,
    /// Import starts at once. A remembered "delete from the card" still asks after every import.
    var optionsShownFor: Set<String> = []

    /// Whether Import should show the options first (the first import of each card or folder).
    var needsOptionsFirst: Bool {
        guard let id = currentSourceID else { return true }
        return !optionsShownFor.contains(id)
    }
    var currentSourceID: String?
    var deviceAuthorization = ""
    var rememberedFolderName: String?

    // Items
    var phase: Phase = .noSource
    var items: [ImportItem] = [] { didSet { rebuildIndex() } }
    @ObservationIgnored private(set) var itemByID: [String: ImportItem] = [:]
    var importedReasons: [String: ImportedReason] = [:]
    var fieldJPEGIDs: Set<String> = []
    var enrichProgress: (done: Int, total: Int)?
    /// Items whose date is still being read (their duplicate check may change).
    var pendingEnrichIDs: Set<String> = []
    /// Running counts for the top of the grid, updated with every batch and check.
    var scanCounts = ImportScanCounts()
    /// Extra "already imported" sources (screenshot mode's sample data only).
    @ObservationIgnored var extraProviders: [ImportedItemProvider] = []
    @ObservationIgnored private var scanToken = UUID()
    @ObservationIgnored private var enrichDone = 0
    @ObservationIgnored private var cachedChecker: ImportedChecker? {
        didSet { if cachedChecker == nil { fieldJPEGProvider = nil } }
    }
    @ObservationIgnored private var fieldJPEGProvider: PhotoLinkProvider?

    // Browsing
    var filter = ImportFilter() { didSet { if filter != oldValue { applyFilter() } } }
    var visible: [ImportItem] = []
    @ObservationIgnored private(set) var visibleIndexByID: [String: Int] = [:]
    var sections: [ImportSection] = []
    var zoomLevel: Int = UserDefaults.standard.object(forKey: "importer.zoom") as? Int ?? 1 {
        didSet {
            UserDefaults.standard.set(zoomLevel, forKey: "importer.zoom")
            if ImportSections.grouping(forZoomLevel: zoomLevel) != ImportSections.grouping(forZoomLevel: oldValue) {
                regroup()
            }
        }
    }
    var isSelecting = false
    var selection: Set<String> = []
    var focusedID: String?
    /// Bumped whenever the grid's content (not just selection) changes.
    var contentVersion = 0
    var selectionVersion = 0

    // Options and running
    var options = ImportOptions.load() { didSet { if options != oldValue { options.save() } } }
    var progress = ImportProgressSnapshot()
    var summary: ImportRunSummary?
    var session: ImportSessionState?
    var pendingResume: ImportSessionState?
    var message: String?
    var deleteReport: ImportDeleteReport?
    /// Past imports, newest first (persisted).
    var history: [ImportHistoryEntry] = []
    /// The report sheet to show (an import stopped or had problems).
    var report: ImportHistoryEntry?

    // Whole-library index
    var libraryIndexStatus = ""
    var libraryIndexProgress: (done: Int, total: Int)?
    @ObservationIgnored private var libraryProvider = LibraryIndexProvider(records: [])

    @ObservationIgnored let thumbnails = ImportThumbnailLoader()
    @ObservationIgnored private var listTask: Task<Void, Never>?
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var indexTask: Task<Void, Never>?
    @ObservationIgnored private let cancelFlag = ImportCancelFlag()
    @ObservationIgnored private let indexCancel = ImportCancelFlag()
    @ObservationIgnored private let background = ImportBackgroundActivity()
    @ObservationIgnored private var interruptedByBackground = false
    @ObservationIgnored private var started = false
    @ObservationIgnored private var folderSource: FolderImportSource?
    @ObservationIgnored private var currentUnits: [ImportUnit] = []
    #if canImport(ImageCaptureCore)
    @ObservationIgnored private var deviceSources: [ICCameraDevice: DeviceImportSource] = [:]
    @ObservationIgnored private var observer: UUID?
    #endif

    init() {}

    var currentSource: ImportSource? { sources.first { $0.id == currentSourceID }?.source }
    var isImporting: Bool { phase == .importing }

    /// The source is still being read (the grid fills in meanwhile).
    var isScanning: Bool {
        if case .listing = phase { return true }
        return false
    }

    /// Duplicate status of one item, as shown on its thumbnail.
    func scanStatus(for id: String) -> ImportScanStatus {
        guard let item = itemByID[id] else { return .checking }
        return scanStatus(of: item)
    }

    private func scanStatus(of item: ImportItem) -> ImportScanStatus {
        let reason = importedReasons[item.id]
        let indexBuilding = libraryIndexProgress != nil && PhotoAccess.hasFullLibrary()
        let pending = pendingEnrichIDs.contains(item.id) || (indexBuilding && reason == nil)
        return ImportScanStatus(reason: reason, pending: pending)
    }

    var statusLine: String? {
        switch phase {
        case .importing: return "importing \(progress.unitsDone)/\(progress.unitsTotal)"
        case .listing: return "reading card"
        default: return summary.map { "last import: \($0.imported) imported" }
        }
    }

    // MARK: Lifecycle

    /// Whether iOS was asked before to let the app read connected cards and cameras (so browsing can
    /// start at launch without a permission prompt; a first-time user starts it from the Import list).
    static let deviceBrowsingKey = "importDeviceBrowsingStarted"
    var browsesDevices: Bool { UserDefaults.standard.bool(forKey: ImporterModel.deviceBrowsingKey) }

    /// Starts looking for cards and cameras on a cable (iOS asks the first time).
    func startDeviceBrowsing() {
        UserDefaults.standard.set(true, forKey: ImporterModel.deviceBrowsingKey)
        started = false
        start()
    }

    func start() {
        guard !started else { return }
        started = true
        pendingResume = ImportJournal.shared.load().flatMap { $0.isComplete ? nil : $0 }
        history = ImportHistoryStore.shared.entries()
        if let pending = pendingResume, !history.contains(where: { $0.id == pending.header.sessionID }) {
            // The app ended before this import did: record it so it shows at the top of the tab.
            recordInterrupted(pending)
        }
        rememberedFolderName = rememberedFolder()?.lastPathComponent
        #if canImport(ImageCaptureCore)
        // Screenshot mode never browses for devices (the Simulator has none to offer).
        guard !SampleMode.isActive else {
            loadLibraryIndex()
            return
        }
        guard browsesDevices else {
            loadLibraryIndex()
            return
        }
        let service = DeviceBrowserService.shared
        if observer == nil {
            observer = service.observe { [weak self] in
                MainActor.assumeIsolated { self?.refreshDevices() }
            }
        }
        service.start()
        #endif
        loadLibraryIndex()
    }

    func appBecameActive() {
        #if canImport(ImageCaptureCore)
        if !SampleMode.isActive {
            deviceAuthorization = DeviceBrowserService.shared.authorizationText
        }
        #endif
        if interruptedByBackground, !isImporting, let state = ImportJournal.shared.load(), !state.isComplete,
           state.header.sourceID == currentSourceID {
            interruptedByBackground = false
            message = "Resuming the import where it stopped."
            resume(state)
        }
    }

    // MARK: Sources

    #if canImport(ImageCaptureCore)
    private func refreshDevices() {
        let service: DeviceBrowserService? = SampleMode.isActive ? nil : DeviceBrowserService.shared
        deviceAuthorization = service?.authorizationText ?? ""
        var entries: [ImportSourceEntry] = []
        var kept: [ICCameraDevice: DeviceImportSource] = [:]
        for device in service?.cameras ?? [] {
            let source = deviceSources[device] ?? DeviceImportSource(device: device)
            kept[device] = source
            entries.append(ImportSourceEntry(id: source.id, name: source.displayName, kindLabel: source.kindLabel, source: source))
        }
        deviceSources = kept
        if let folderSource {
            entries.append(ImportSourceEntry(id: folderSource.id, name: folderSource.displayName, kindLabel: folderSource.kindLabel, source: folderSource))
        }
        if let extraSource {
            entries.insert(ImportSourceEntry(id: extraSource.id, name: extraSource.displayName, kindLabel: extraSource.kindLabel, source: extraSource), at: 0)
        }
        let previous = currentSourceID
        sources = entries
        if let previous, !entries.contains(where: { $0.id == previous }), !isImporting {
            // The card or camera went away.
            items = []
            currentSourceID = nil
            phase = .noSource
            message = "The card or camera was disconnected."
        }
        if currentSourceID == nil, !isImporting, let first = entries.first {
            select(first.id)
        } else if let previous, isImporting, !entries.contains(where: { $0.id == previous }) {
            message = "The card or camera was disconnected; the import stops after the current file and can be resumed when it is back."
        }
    }
    #endif

    /// A source that is neither a device nor a picked folder (screenshot mode's sample card).
    @ObservationIgnored private var extraSource: ImportSource?
    /// Screenshot mode: open the import options once the tab appears.
    @ObservationIgnored var opensOptionsOnAppear = false

    func useExtraSource(_ source: ImportSource) {
        extraSource = source
        rebuildSourceList()
        select(source.id)
    }

    private func rebuildSourceList() {
        #if canImport(ImageCaptureCore)
        refreshDevices()
        #else
        sources = folderSource.map { [ImportSourceEntry(id: $0.id, name: $0.displayName, kindLabel: $0.kindLabel, source: $0)] } ?? []
        if let extraSource {
            sources.insert(ImportSourceEntry(id: extraSource.id, name: extraSource.displayName, kindLabel: extraSource.kindLabel, source: extraSource), at: 0)
        }
        #endif
    }

    func select(_ sourceID: String) {
        guard !isImporting, let entry = sources.first(where: { $0.id == sourceID }) else { return }
        if currentSourceID != sourceID {
            options = options.forNewSource()
        }
        currentSourceID = sourceID
        list(entry.source)
    }

    func folderPicked(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            message = error.localizedDescription
        case .success(let url):
            rememberBookmark(url)
            useFolder(url)
        }
    }

    func useRememberedFolder() {
        guard let url = rememberedFolder() else {
            message = "The card or folder is not available any more. Connect it and choose it again."
            rememberedFolderName = nil
            return
        }
        useFolder(url)
    }

    private func useFolder(_ url: URL) {
        guard !isImporting else { return }
        let source = FolderImportSource(root: url)
        folderSource = source
        rebuildSourceList()
        currentSourceID = nil
        select(source.id)
    }

    func relist() {
        if let source = currentSource { list(source) }
    }

    private func list(_ source: ImportSource) {
        listTask?.cancel()
        items = []
        selection = []
        summary = nil
        deleteReport = nil
        enrichProgress = nil
        pendingEnrichIDs = []
        phase = .listing("Reading \(source.displayName)...")
        invalidateChecker()
        recomputeImported()
        thumbnails.reset(source: source)
        let token = UUID()
        scanToken = token
        listTask = Task { [weak self] in
            do {
                let listed = try await source.listItems(progress: { count in
                    Task { @MainActor in
                        guard let self, self.scanToken == token else { return }
                        if count < 0 {
                            self.phase = .listing("Reading \(source.displayName)... \(-count)%")
                        } else {
                            self.phase = .listing("Reading \(source.displayName)... \(count) files")
                        }
                    }
                }, found: { batch in
                    Task { @MainActor in
                        guard let self, self.scanToken == token, self.isScanning else { return }
                        self.addScanned(batch)
                    }
                })
                guard let self, !Task.isCancelled, self.scanToken == token else { return }
                self.items = ImportPlanner.ordered(listed)
                self.phase = .browsing
                if source.kindLabel == "Folder" {
                    self.pendingEnrichIDs = Set(listed.filter { $0.kind != .video }.map(\.id))
                }
                self.recomputeImported()
                if listed.isEmpty {
                    self.message = "No photos, RAW files or videos were found on \(source.displayName)."
                }
                ImportLog.shared.append("Listed \(listed.count) files on \(source.displayName)")
                if let resume = self.pendingResume, resume.header.sourceID == source.id {
                    self.message = "An import from \(source.displayName) was interrupted: \(resume.remaining(includingFailed: false).count) items still to do."
                }
                await self.enrich(source: source, items: listed)
                if self.scanToken == token {
                    self.pendingEnrichIDs = []
                    self.recomputeImported()
                }
            } catch {
                guard let self, !(error is CancellationError), self.scanToken == token else { return }
                self.phase = .noSource
                self.message = "Could not read \(source.displayName): \(CameraError.userMessage(for: error, baseURL: nil))"
            }
        }
    }

    /// Adds files found while the source is still being read, and checks them straight away.
    func addScanned(_ batch: [ImportItem]) {
        var accumulator = ImportScanAccumulator(existing: items)
        let fresh = accumulator.add(batch)
        guard !fresh.isEmpty else { return }
        items = ImportPlanner.ordered(accumulator.items)
        recomputeImported()
    }

    private func enrich(source: ImportSource, items listed: [ImportItem]) async {
        let total = listed.filter { $0.kind != .video }.count
        guard total > 0 else { return }
        enrichDone = 0
        enrichProgress = (0, total)
        await source.enrich(listed) { [weak self] batch in
            Task { @MainActor in
                guard let self, self.currentSourceID == source.id else { return }
                var updated = self.items
                var indexByID: [String: Int] = [:]
                for (index, item) in updated.enumerated() { indexByID[item.id] = index }
                for item in batch {
                    if let index = indexByID[item.id] { updated[index] = item }
                }
                self.enrichDone += batch.count
                self.pendingEnrichIDs.subtract(batch.map(\.id))
                self.enrichProgress = self.enrichDone >= total ? nil : (self.enrichDone, total)
                self.items = ImportPlanner.ordered(updated)
                self.recomputeImported()
            }
        }
        enrichProgress = nil
    }

    // MARK: Already imported

    /// Forgets cached "already imported" knowledge (after an import or an index update).
    func invalidateChecker() { cachedChecker = nil }

    func checker() -> ImportedChecker {
        if let cachedChecker { return cachedChecker }
        var providers: [ImportedItemProvider] = [
            LedgerProvider(identities: ImportLedger.shared.identities()),
            LegacyCardImportProvider.loadAll(),
            PhotoLinkProvider(links: PhotoLinkStore.shared.allLinks())
        ]
        if PhotoAccess.hasFullLibrary(), !libraryProvider.isEmpty {
            providers.append(libraryProvider)
        }
        providers.append(contentsOf: extraProviders)
        let checker = ImportedChecker(providers: providers)
        cachedChecker = checker
        return checker
    }

    func recomputeImported() {
        let checker = checker()
        let links = fieldJPEGProvider ?? PhotoLinkProvider(links: PhotoLinkStore.shared.allLinks())
        fieldJPEGProvider = links
        var reasons: [String: ImportedReason] = [:]
        var field: Set<String> = []
        for item in items {
            if let reason = checker.reason(for: item) {
                reasons[item.id] = reason
            } else if links.hasFieldJPEG(item) {
                field.insert(item.id)
            }
        }
        importedReasons = reasons
        fieldJPEGIDs = field
        scanCounts = ImportScanCounts.count(items) { self.scanStatus(of: $0) }
        applyFilter()
    }

    private func rebuildIndex() {
        var map: [String: ImportItem] = [:]
        for item in items { map[item.id] = item }
        itemByID = map
    }

    func item(_ id: String) -> ImportItem? { itemByID[id] }

    // MARK: Filtering and grouping

    func applyFilter() {
        visible = items.filter { filter.includes($0, alreadyImported: importedReasons[$0.id] != nil) }
        var map: [String: Int] = [:]
        for (index, item) in visible.enumerated() { map[item.id] = index }
        visibleIndexByID = map
        selection = selection.filter { map[$0] != nil }
        regroup()
    }

    private func regroup() {
        let reasons = importedReasons
        sections = ImportSections.groupByState(visible, by: ImportSections.grouping(forZoomLevel: zoomLevel)) {
            ImportSectionState(reason: reasons[$0.id])
        }
        contentVersion += 1
    }

    var availableExtensions: [String] { Array(Set(items.map(\.ext))).sorted() }
    var availableCameraModels: [String] { Array(Set(items.map { $0.cameraModelName ?? "" })).sorted() }

    // MARK: Selection

    func toggle(_ id: String) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
        selectionVersion += 1
    }

    func setSelection(_ ids: Set<String>) {
        selection = ids
        selectionVersion += 1
    }

    func selectSection(_ sectionID: String) {
        guard let section = sections.first(where: { $0.id == sectionID }) else { return }
        let ids = Set(section.itemIDs)
        if ids.isSubset(of: selection) {
            selection.subtract(ids)
        } else {
            selection.formUnion(ids)
        }
        isSelecting = true
        selectionVersion += 1
    }

    func selectAll() { setSelection(Set(visible.map(\.id))); isSelecting = true }
    func selectNone() { setSelection([]) }

    var selectedItems: [ImportItem] { visible.filter { selection.contains($0.id) } }
    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.size } }

    // MARK: Planning

    /// What "Import" would import: the selection, or everything shown when nothing is selected.
    var chosenItems: [ImportItem] {
        var chosen = selection.isEmpty ? visible : selectedItems
        if options.skipRAWsWithFieldJPEG {
            chosen.removeAll { fieldJPEGIDs.contains($0.id) }
        }
        return chosen
    }

    var plannedUnits: [ImportUnit] { ImportPlanner.units(for: chosenItems, options: options) }

    func makeDestination(for options: ImportOptions) -> ImportDestination {
        switch options.destination {
        case .photos: return PhotosImportDestination()
        case .appFolder: return FolderImportDestination(kind: .appFolder, root: LibraryStore.shared.documentsURL)
        case .share:
            let root = ImportPaths.shareStaging.appendingPathComponent(UUID().uuidString, isDirectory: true)
            return FolderImportDestination(kind: .share, root: root)
        }
    }

    private func makeEngine(source: ImportSource, options: ImportOptions) -> ImportEngine {
        ImportEngine(source: source, destination: makeDestination(for: options),
                     keepCopyRoot: options.alsoKeepCopy ? LibraryStore.shared.documentsURL : nil)
    }

    // MARK: Running

    func startImport() {
        guard !isImporting, let source = currentSource else { return }
        let units = plannedUnits
        guard !units.isEmpty else {
            message = "Nothing to import with the current selection and options."
            return
        }
        let options = self.options
        let engine = makeEngine(source: source, options: options)
        do {
            let state = try engine.begin(units: units, options: options)
            run(engine: engine, state: state, units: units, includeFailed: false)
        } catch {
            message = "Could not start: \(error.localizedDescription)"
        }
    }

    /// Resumes an interrupted session from the journal (only the units not finished yet).
    func resume(_ state: ImportSessionState? = nil) {
        guard !isImporting, let state = state ?? pendingResume ?? ImportJournal.shared.load(),
              let source = currentSource, state.header.sourceID == source.id else {
            message = "Connect the card or camera of the interrupted import first."
            return
        }
        let units = units(for: state)
        let engine = makeEngine(source: source, options: state.header.options)
        run(engine: engine, state: state, units: units, includeFailed: false)
    }

    func retryFailed() {
        guard !isImporting, let state = session ?? ImportJournal.shared.load(), let source = currentSource,
              state.header.sourceID == source.id else { return }
        let engine = makeEngine(source: source, options: state.header.options)
        run(engine: engine, state: state, units: units(for: state), includeFailed: true)
    }

    private func units(for state: ImportSessionState) -> [ImportUnit] {
        state.header.units.compactMap { ids in
            let found = ids.compactMap { itemByID[$0] }
            return found.count == ids.count ? ImportUnit(items: found) : nil
        }
    }

    private func run(engine: ImportEngine, state: ImportSessionState, units: [ImportUnit], includeFailed: Bool) {
        phase = .importing
        session = state
        pendingResume = nil
        summary = nil
        deleteReport = nil
        message = nil
        currentUnits = units
        cancelFlag.set(false)
        thumbnails.isPaused = source(isDevice: engine.source)
        let total = state.remaining(includingFailed: includeFailed).count
        let background = self.background
        let flag = cancelFlag
        background.onExpire = { [weak self] in
            self?.interruptedByBackground = true
            flag.set(true)
        }
        let remainingIDs = Set(state.remaining(includingFailed: includeFailed))
        let bytes = ImportPlanner.totalSize(units.filter { remainingIDs.contains($0.id) })
        background.start(title: "Importing from \(engine.source.displayName)", subtitle: "\(total) items", totalBytes: bytes)
        runTask = Task { [weak self] in
            let (summary, finalState) = await engine.run(
                state: state, units: units, includeFailed: includeFailed,
                isCancelled: { flag.isSet },
                onProgress: { snapshot, _ in
                    Task { @MainActor in
                        self?.progress = snapshot
                        background.update(bytesDone: snapshot.bytesDone,
                                          subtitle: "\(snapshot.unitsDone) of \(snapshot.unitsTotal) - \(snapshot.currentName)")
                    }
                },
                beforeUnit: { unit in Task { @MainActor in background.beginItem(unit.name) } },
                afterUnit: { _ in Task { @MainActor in background.endItem() } })
            guard let self else { return }
            self.recordOutcome(state: finalState, summary: summary)
            background.finish(success: !summary.cancelled && summary.failed.isEmpty)
            self.thumbnails.isPaused = false
            self.session = finalState
            self.summary = summary
            self.phase = .finished
            if finalState.isComplete { ImportJournal.shared.clear() } else { self.pendingResume = finalState }
            self.invalidateChecker()
            self.recomputeImported()
            if self.options.destination == .share && !summary.sharedFiles.isEmpty {
                self.shareURLs = summary.sharedFiles
            }
        }
    }

    /// Writes the run's outcome to the history and the log, and opens the report when something
    /// went wrong (not when you stopped it, and not when iOS paused it: that resumes by itself).
    private func recordOutcome(state: ImportSessionState, summary: ImportRunSummary) {
        let destination = ImportDestinationSummary.current(state.header.options)
        let entry = ImportHistoryEntry(state: state, summary: summary, destination: destination,
                                       suspendedBySystem: interruptedByBackground)
        ImportHistoryStore.shared.record(entry)
        history = ImportHistoryStore.shared.entries()
        var line = "Outcome \(entry.outcome.rawValue): \(entry.imported) imported to \(destination), \(entry.notImported) not imported, \(entry.remaining) still to do"
        if let cause = entry.cause { line += "; cause: \(cause.title)" }
        if let free = ImportSpace.availableBytes() { line += "; free space \(ImportFormat.bytes(free))" }
        ImportLog.shared.append(line)
        let userStopped = entry.cause == .cancelled || (summary.cancelled && summary.stopCause == nil && entry.notImported == 0)
        if !userStopped && !interruptedByBackground && entry.outcome != .finished {
            report = entry
        }
    }

    private func recordInterrupted(_ state: ImportSessionState) {
        let done = state.statuses.values.filter { (status: ImportUnitStatus) -> Bool in
            if case .done = status { return true }
            return false
        }.count
        let entry = ImportHistoryEntry(id: state.header.sessionID, sourceName: state.header.sourceName,
                                       startedAt: state.header.startedAt, endedAt: Date(), outcome: .interrupted,
                                       destination: ImportDestinationSummary.current(state.header.options),
                                       imported: done, alreadyImported: 0, notImported: 0,
                                       remaining: state.remaining(includingFailed: false).count,
                                       cause: .suspended, problems: [])
        ImportHistoryStore.shared.record(entry)
        history = ImportHistoryStore.shared.entries()
        ImportLog.shared.append("Found an interrupted import from \(state.header.sourceName): \(entry.remaining) items still to do")
    }

    /// Resumes the import of a history entry (the interrupted session in the journal).
    func resumeFromHistory(_ entry: ImportHistoryEntry) {
        report = nil
        guard let state = ImportJournal.shared.load(), state.header.sessionID == entry.id else {
            message = "That import can't be resumed any more. Start a new import; items already imported are skipped."
            return
        }
        resume(state)
    }

    private func source(isDevice source: ImportSource) -> Bool {
        source.kindLabel != "Folder"
    }

    var shareURLs: [URL] = []

    func cancel() {
        cancelFlag.set(true)
        runTask?.cancel()
    }

    func finishShare() {
        for url in shareURLs {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        shareURLs = []
    }

    func done() {
        guard !isImporting else { return }
        summary = nil
        deleteReport = nil
        phase = currentSource == nil ? .noSource : .browsing
        setSelection([])
    }

    /// Files eligible for "Delete from card": verified in this session only.
    var deletableItems: [ImportItem] {
        guard let session else { return [] }
        let all = session.header.units.flatMap { $0 }.compactMap { itemByID[$0] }
        return ImportDeletePolicy.eligible(all, verifiedIDs: session.verifiedFileIDs, destination: session.header.options.destination)
    }

    func deleteFromSource() {
        guard let session, let source = currentSource, !isImporting else { return }
        let engine = ImportEngine(source: source, destination: makeDestination(for: session.header.options))
        let items = deletableItems
        Task {
            let report = await engine.deleteVerified(state: session, items: items)
            self.deleteReport = report
            if var summary = self.summary {
                summary.deletedFromSource = report.deleted.count
                summary.deleteFailures = report.failed.map { "\($0.0): \($0.1)" }
                self.summary = summary
            }
            let deleted = Set(report.deleted)
            self.items.removeAll { deleted.contains($0.id) }
            self.recomputeImported()
        }
    }

    // MARK: Whole-library index

    func loadLibraryIndex() {
        guard PhotoAccess.hasFullLibrary() else {
            libraryIndexStatus = "Needs Full library access."
            libraryProvider = LibraryIndexProvider(records: [])
            return
        }
        let records = LibraryIndexStore.shared.records()
        libraryProvider = LibraryIndexProvider(records: records)
        libraryIndexStatus = records.isEmpty ? "Not built yet." : "\(records.count) Photos items indexed."
        updateLibraryIndex()
    }

    func updateLibraryIndex() {
        guard PhotoAccess.hasFullLibrary(), indexTask == nil else { return }
        indexCancel.set(false)
        let flag = indexCancel
        libraryIndexProgress = (0, 0)
        indexTask = Task { [weak self] in
            do {
                let records = try await LibraryIndexStore.shared.update(progress: { done, total in
                    Task { @MainActor in self?.libraryIndexProgress = (done, total) }
                }, isCancelled: { flag.isSet })
                guard let self else { return }
                self.libraryProvider = LibraryIndexProvider(records: records)
                self.libraryIndexStatus = "\(records.count) Photos items indexed."
                self.invalidateChecker()
                self.recomputeImported()
            } catch {
                self?.libraryIndexStatus = error is CancellationError ? "Indexing stopped." : "Indexing failed: \(error.localizedDescription)"
            }
            self?.libraryIndexProgress = nil
            self?.indexTask = nil
            // Items waiting for the index are decided now.
            self?.recomputeImported()
        }
    }

    func cancelLibraryIndex() {
        indexCancel.set(true)
    }

    // MARK: Folder bookmark

    private func rememberBookmark(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        if let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: SettingsKey.importFolderBookmark)
            rememberedFolderName = url.lastPathComponent
        }
    }

    private func rememberedFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: SettingsKey.importFolderBookmark) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            return nil
        }
        return url
    }
}
