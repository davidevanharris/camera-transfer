import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import CameraTransfer

// A Wi-Fi download must survive the phone being locked: iOS suspends the app (the run is cancelled,
// as `CameraBrowserViewModel` cancels it when background time ends), kills it (fresh objects read
// the app's files, copied at the instant of the kill, at the next launch), or the camera goes away
// mid-file. These tests cut a run at every step of download -> check -> Photos -> read back ->
// marked delivered, five times in a row, resume, and check each time that nothing is lost, nothing
// is added twice, nothing is called saved that Photos does not have, and the counts tell the truth.
// The step cutter and the tree copy are the card import's (ImportLockSurvivalTests). Synthetic data
// only.

// MARK: - Fixtures

enum WiFiFixtures {
    /// A real (tiny) JPEG, then `tag` bytes after its end marker so every file differs.
    static func jpeg(_ tag: UInt8) -> Data {
        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: CGFloat(tag) / 255, green: 0.5, blue: 0.25, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let image = context.makeImage()!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        _ = CGImageDestinationFinalize(destination)
        return (data as Data) + Data(repeating: tag, count: 40)
    }

    static func orf(_ tag: UInt8) -> Data {
        Data([0x49, 0x49, 0x52, 0x4F]) + Data(repeating: tag, count: 300)
    }

    static func mp4(_ tag: UInt8) -> Data {
        Data([0, 0, 0, 0x20]) + Data("ftypisom".utf8) + Data(repeating: tag, count: 300)
    }
}

final class WiFiBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) {
        stored = value
    }

    var value: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            stored = newValue
            lock.unlock()
        }
    }
}

/// The camera over Wi-Fi: lists files and sends them the way the clients do (a hidden ".part" beside
/// the destination, renamed into place when complete; a cut-off download leaves no visible file).
final class WiFiTestCamera: @unchecked Sendable {
    enum Fault {
        /// The Wi-Fi drops halfway through the file.
        case dropMidFile
        /// The camera does not answer (asleep, out of range).
        case timeout
        case http(Int)
        /// Sends half the file and ends as if complete.
        case truncated
        case empty
        case errorPage
        /// Sends these bytes instead of the file.
        case replaced(Data)
        /// This device has no free space: the file cannot be written.
        case storageFull
    }

    private let lock = NSLock()
    private var files: [(RemotePhoto, Data)]
    private var faults: [String: [Fault]] = [:]
    private var completed: [String: Int] = [:]
    private var asleepNow = false
    private var cut: LockCutter?

    init(_ files: [(RemotePhoto, Data)]) {
        self.files = files
    }

    var cutter: LockCutter? {
        get { lock.lock(); defer { lock.unlock() }; return cut }
        set { lock.lock(); cut = newValue; lock.unlock() }
    }

    var asleep: Bool {
        get { lock.lock(); defer { lock.unlock() }; return asleepNow }
        set { lock.lock(); asleepNow = newValue; lock.unlock() }
    }

    var listing: [RemotePhoto] {
        lock.lock()
        defer { lock.unlock() }
        return files.map(\.0)
    }

    func data(_ id: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return files.first { $0.0.id == id }?.1
    }

    /// The camera now lists other files (a format and new shots, another card).
    func replace(_ newFiles: [(RemotePhoto, Data)]) {
        lock.lock()
        files = newFiles
        lock.unlock()
    }

    func addFault(_ fault: Fault, for id: String) {
        lock.lock()
        faults[id, default: []].append(fault)
        lock.unlock()
    }

    /// Complete downloads of a file.
    func downloads(_ id: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return completed[id] ?? 0
    }

    private func nextFault(_ id: String) -> Fault? {
        lock.lock()
        defer { lock.unlock() }
        guard var list = faults[id], !list.isEmpty else { return nil }
        let first = list.removeFirst()
        faults[id] = list
        return first
    }

    func download(_ photo: RemotePhoto, to destination: URL) async throws {
        let cut = cutter
        if cut?.tick("camera: start of \(photo.filename)") == true || Task.isCancelled { throw CancellationError() }
        if asleep { throw URLError(.timedOut) }
        let fault = nextFault(photo.id)
        if case .http(let code)? = fault { throw CameraError.httpStatus(code, photo.filename) }
        if case .timeout? = fault { throw URLError(.timedOut) }
        if case .storageFull? = fault { throw URLError(.cannotWriteToFile) }
        guard let data = data(photo.id) else { throw CameraError.httpStatus(404, photo.filename) }
        let fileManager = FileManager.default
        let folder = destination.deletingLastPathComponent()
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let part = folder.appendingPathComponent("." + destination.lastPathComponent + ".part")
        try data.prefix(data.count / 2).write(to: part)
        if case .dropMidFile? = fault {
            try? fileManager.removeItem(at: part)
            throw URLError(.networkConnectionLost)
        }
        if cut?.tick("camera: middle of \(photo.filename)") == true || Task.isCancelled {
            try? fileManager.removeItem(at: part)
            throw CancellationError()
        }
        var body = data
        switch fault {
        case .truncated?: body = data.prefix(data.count / 2)
        case .empty?: body = Data()
        case .errorPage?: body = Data("<!DOCTYPE html><html><body>busy</body></html>".utf8)
        case .replaced(let bytes)?: body = bytes
        default: break
        }
        try body.write(to: part)
        try fileManager.moveItem(at: part, to: destination)
        lock.lock()
        completed[photo.id, default: 0] += 1
        lock.unlock()
        _ = cut?.tick("camera: end of \(photo.filename)")
    }
}

/// Photos: assets survive the app being killed. The identifier is handed out inside the change
/// (before the commit). A suspension can let a change finish, or interrupt it before or after the
/// commit; a kill stops everything not committed yet and the app never hears the answer.
final class WiFiTestPhotos: WirelessPhotosSending, PhotosAssetReading, @unchecked Sendable {
    enum WhenSuspended {
        case finishes
        case interruptedBeforeCommit
        case interruptedAfterCommit
    }

    struct Asset: Equatable {
        var primary: Data
        var raw: Data?
        var isVideo: Bool
    }

    static let interrupted = NSError(domain: "PHPhotosErrorDomain", code: 3301,
                                     userInfo: [NSLocalizedDescriptionKey: "The operation was interrupted."])

    private let lock = NSLock()
    private var assets: [String: Asset] = [:]
    private var next = 0
    private var cut: LockCutter?
    private var suspended = WhenSuspended.finishes
    private var readable = true
    private var sends = 0

    var cutter: LockCutter? {
        get { lock.lock(); defer { lock.unlock() }; return cut }
        set { lock.lock(); cut = newValue; lock.unlock() }
    }

    var whenSuspended: WhenSuspended {
        get { lock.lock(); defer { lock.unlock() }; return suspended }
        set { lock.lock(); suspended = newValue; lock.unlock() }
    }

    var canRead: Bool {
        get { lock.lock(); defer { lock.unlock() }; return readable }
        set { lock.lock(); readable = newValue; lock.unlock() }
    }

    var sendCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return sends
    }

    var total: Int {
        lock.lock()
        defer { lock.unlock() }
        return assets.count
    }

    /// Assets holding exactly these bytes (more than one is a duplicate).
    func count(primary: Data, raw: Data?) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return assets.values.filter { $0.primary == primary && $0.raw == raw }.count
    }

    func holds(primary: Data) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return assets.values.contains { $0.primary == primary }
    }

    private func stopsBeforeCommit(_ cutter: LockCutter) -> Bool {
        cutter.kind == .kill || whenSuspended == .interruptedBeforeCommit
    }

    func send(_ item: PhotoExporter.ExportItem, camera: CameraModel) async throws -> PhotoExportResult {
        try await send(item, camera: camera, willCommit: { _ in })
    }

    func send(_ item: PhotoExporter.ExportItem, camera: CameraModel,
              willCommit: @escaping ([String: String]) -> Void) async throws -> PhotoExportResult {
        let name = item.primary.lastPathComponent
        let cutter = self.cutter
        lock.lock()
        sends += 1
        lock.unlock()
        if let cutter, cutter.tick("photos: start of \(name)"), stopsBeforeCommit(cutter) { throw WiFiTestPhotos.interrupted }
        lock.lock()
        next += 1
        let identifier = "wifi-asset-\(next)"
        lock.unlock()
        willCommit([item.primary.path: identifier])
        if let cutter, cutter.tick("photos: handed over \(name)"), stopsBeforeCommit(cutter) { throw WiFiTestPhotos.interrupted }
        let primary = try Data(contentsOf: item.primary)
        let raw = try item.alternateRAW.map { try Data(contentsOf: $0) }
        lock.lock()
        assets[identifier] = Asset(primary: primary, raw: raw, isVideo: item.kind == .video)
        lock.unlock()
        if let cutter, cutter.tick("photos: committed \(name)") {
            if cutter.kind == .kill || whenSuspended == .interruptedAfterCommit { throw WiFiTestPhotos.interrupted }
        }
        var result = PhotoExportResult()
        let check: PhotosCheck = canRead ? .confirmed : .unconfirmed
        for url in item.files {
            result.checks[url] = check
            result.assets[url] = identifier
        }
        if canRead { result.confirmed = 1 } else { result.unconfirmed = 1 }
        return result
    }

    func read(_ identifiers: [String], listResourcesOf: Set<String>) -> [String: PhotosAssetSnapshot] {
        guard canRead else { return [:] }
        lock.lock()
        defer { lock.unlock() }
        var result: [String: PhotosAssetSnapshot] = [:]
        for id in identifiers {
            guard let asset = assets[id] else { continue }
            var kinds: Set<PhotosResourceKind> = asset.isVideo ? [.video] : [.photo]
            if asset.raw != nil { kinds.insert(.alternatePhoto) }
            result[id] = PhotosAssetSnapshot(kind: asset.isVideo ? .video : .photo,
                                             resources: listResourcesOf.contains(id) ? kinds : nil)
        }
        return result
    }

    func members(ofAlbum albumID: String, among identifiers: [String]) -> Set<String> { [] }
}

/// The app's files (Documents and its stores) in one folder; a kill continues from a copy of it.
final class WiFiWorld {
    let camera: WiFiTestCamera
    let photos = WiFiTestPhotos()
    let model: CameraModel = .olympus
    private(set) var root: URL
    private(set) var store: LibraryStore
    private(set) var deliveries: AppFileDeliveries

    init(root: URL, camera: WiFiTestCamera) {
        self.camera = camera
        self.root = root
        store = WiFiWorld.makeStore(root)
        deliveries = WiFiWorld.makeDeliveries(root)
    }

    private static func makeStore(_ root: URL) -> LibraryStore {
        LibraryStore(documentsURL: root.appendingPathComponent("Documents"), indexDirectory: root.appendingPathComponent("idx"))
    }

    private static func makeDeliveries(_ root: URL,
                                       writer: ((Data, URL) throws -> Void)? = nil) -> AppFileDeliveries {
        let fileURL = root.appendingPathComponent("idx/app-file-deliveries.json")
        let documents = root.appendingPathComponent("Documents")
        guard let writer else { return AppFileDeliveries(fileURL: fileURL, documentsURL: documents) }
        return AppFileDeliveries(fileURL: fileURL, documentsURL: documents, writer: writer)
    }

    /// The delivery record now written by `writer` (nil: the normal one), read again from disk as the
    /// next launch would.
    func useDeliveriesWriter(_ writer: ((Data, URL) throws -> Void)?) {
        deliveries = WiFiWorld.makeDeliveries(root, writer: writer)
    }

    /// The next launch: fresh objects reading the files at `newRoot`.
    func relaunch(at newRoot: URL) {
        root = newRoot
        store = WiFiWorld.makeStore(newRoot)
        deliveries = WiFiWorld.makeDeliveries(newRoot)
    }

    func transfer() -> WirelessTransfer {
        WirelessTransfer(camera: model, store: store, deliveries: deliveries, sender: photos, reader: photos)
    }

    /// The units the camera lists now.
    var units: [WirelessUnit] { WirelessUnit.group(camera.listing) }

    /// Files a person sees in this app (no hidden ".part" files).
    var visibleFiles: [LocalFile] { store.files(for: model) }
}

final class WiFiRunHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<WirelessSession, Never>?
    private var cancelled = false

    func set(_ newTask: Task<WirelessSession, Never>) {
        lock.lock()
        task = newTask
        let cancel = cancelled
        lock.unlock()
        if cancel { newTask.cancel() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let current = task
        lock.unlock()
        current?.cancel()
    }
}

// MARK: - Tests

final class WirelessLockSurvivalTests: XCTestCase {
    private var directory: URL!
    private let plan = WirelessPlan(destination: .photos, videosToPhotos: true)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("wifi-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Harness

    private static let baseDate = Date(timeIntervalSince1970: 1_750_000_000)

    private func file(_ name: String, _ data: Data, folder: String = "/DCIM/100OLYMP", seconds: Double,
                      listsSize: Bool = true) -> (RemotePhoto, Data) {
        (RemotePhoto(folder: folder, filename: name, size: listsSize ? Int64(data.count) : nil,
                     date: WirelessLockSurvivalTests.baseDate.addingTimeInterval(seconds)), data)
    }

    /// Two JPEGs, a RAW+JPEG pair and a video: four units, five files.
    private func standardFiles() -> [(RemotePhoto, Data)] {
        [file("P1.JPG", WiFiFixtures.jpeg(11), seconds: 0),
         file("P2.JPG", WiFiFixtures.jpeg(22), seconds: 10),
         file("P2.ORF", WiFiFixtures.orf(22), seconds: 10),
         file("P3.MP4", WiFiFixtures.mp4(33), seconds: 20),
         file("P4.JPG", WiFiFixtures.jpeg(44), seconds: 30)]
    }

    private func makeWorld(_ files: [(RemotePhoto, Data)]? = nil) -> WiFiWorld {
        let root = directory.appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent("app-0", isDirectory: true)
        return WiFiWorld(root: root, camera: WiFiTestCamera(files ?? standardFiles()))
    }

    /// What "Download all new" would download now (the camera page's own rule).
    @MainActor
    private func newItems(_ world: WiFiWorld) -> [RemotePhoto] {
        let page = CameraBrowserViewModel(camera: world.model, store: world.store, deliveries: world.deliveries)
        page.photos = world.camera.listing
        page.refreshDeliveryState()
        return page.newPhotos
    }

    private struct Run {
        var session: WirelessSession
        /// The app was killed: nobody saw this session (it is not recorded).
        var killed: Bool
        var cutLabel: String?
    }

    /// One Download tap (earlier downloads waiting for Photos first), cut by `cutter`. A suspension
    /// cancels the run as background time ending does; a kill copies the app's files at the cut and
    /// the world continues from the copy (the next launch).
    private func run(_ world: WiFiWorld, cutter: LockCutter? = nil, items: [RemotePhoto]? = nil) async -> Run {
        let chosen: [RemotePhoto]
        if let items {
            chosen = items
        } else {
            chosen = await newItems(world)
        }
        let hasPending = !world.deliveries.pending(camera: world.model).isEmpty
        let transfer = world.transfer()
        let holder = WiFiRunHolder()
        let killRoot = world.root.deletingLastPathComponent().appendingPathComponent("app-\(UUID().uuidString)", isDirectory: true)
        let root = world.root
        if let cutter {
            let kind = cutter.kind
            cutter.onCut = {
                if kind == .kill { LockFiles.copyTree(root, to: killRoot) }
                holder.cancel()
            }
            transfer.onStep = { text in _ = cutter.tick(text) }
        }
        world.camera.cutter = cutter
        world.photos.cutter = cutter
        let camera = world.camera
        let model = world.model
        let plan = self.plan
        let units = WirelessUnit.group(chosen)
        let task = Task { () async -> WirelessSession in
            await WirelessRun.run(camera: model, units: units, plan: plan, transfer: transfer, finishPendingFirst: hasPending,
                                  download: { photo, destination in try await camera.download(photo, to: destination) })
        }
        holder.set(task)
        var session = await task.value
        session.endedAt = Date()
        world.camera.cutter = nil
        world.photos.cutter = nil
        if let cutter, cutter.kind == .kill, cutter.isCut {
            world.relaunch(at: killRoot)
            return Run(session: session, killed: true, cutLabel: cutter.cutLabel)
        }
        return Run(session: session, killed: false, cutLabel: cutter?.cutLabel)
    }

    /// The next launch finishes downloads that never reached Photos (AppModel.startUp).
    private func finishOnLaunch(_ world: WiFiWorld) async -> WirelessSession {
        var session = WirelessSession(camera: world.model, origin: .finishing)
        session.results = await world.transfer().finishPending()
        session.endedAt = Date()
        return session
    }

    /// Every step label of a clean run, in order.
    private func stepLabels() async -> [String] {
        let world = makeWorld()
        let labels = WiFiBox<[String]>([])
        let counter = LockCutter(kind: .suspend, where: { text in
            labels.value.append(text)
            return false
        })
        _ = await run(world, cutter: counter)
        var seen: Set<String> = []
        return labels.value.filter { seen.insert($0).inserted }
    }

    private func isInPhotos(_ result: WirelessUnitResult) -> Bool {
        if case .inPhotos = result.outcome { return true }
        return false
    }

    /// At any moment: nothing in Photos twice, nothing the app shows is incomplete, and every
    /// claim of "in Photos" is true.
    private func assertNeverWrong(_ world: WiFiWorld, sessions: [WirelessSession], _ context: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        for unit in world.units {
            let primary = world.camera.data(unit.primary.id) ?? Data()
            let raw = unit.raw.flatMap { world.camera.data($0.id) }
            XCTAssertLessThanOrEqual(world.photos.count(primary: primary, raw: raw), 1,
                                     "\(context): \(unit.primary.filename) is in Photos twice", file: file, line: line)
            if unit.raw != nil {
                XCTAssertEqual(world.photos.count(primary: primary, raw: nil), 0,
                               "\(context): \(unit.primary.filename) reached Photos without its RAW (pair split)", file: file, line: line)
            }
        }
        let cameraFiles = Set(world.camera.listing.compactMap { world.camera.data($0.id) })
        for local in world.visibleFiles {
            let data = (try? Data(contentsOf: local.url)) ?? Data()
            XCTAssertTrue(cameraFiles.contains(data), "\(context): \(local.name) in this app is not a complete camera file",
                          file: file, line: line)
        }
        for session in sessions {
            for result in session.results where isInPhotos(result) {
                let held = world.camera.listing.filter { $0.filename == result.name }.contains { photo in
                    world.photos.holds(primary: world.camera.data(photo.id) ?? Data())
                }
                XCTAssertTrue(held, "\(context): \(result.name) reported in Photos but is not there", file: file, line: line)
            }
            let entry = session.historyEntry()
            if session.cancelled || session.stopped > 0 {
                XCTAssertEqual(entry.outcome, .stopped, "\(context): a stopped run is shown as stopped", file: file, line: line)
            }
            let saved = session.inPhotos + session.results.filter {
                if case .keptInApp = $0.outcome { return true } else { return false }
            }.count
            if saved == 0 && session.hasAnything {
                XCTAssertNotEqual(entry.outcome, .finished, "\(context): a run that saved nothing is never a success",
                                  file: file, line: line)
            }
            XCTAssertEqual(entry.imported, saved, "\(context): history counts what was saved", file: file, line: line)
        }
    }

    /// At the end: every unit in Photos exactly once (pairs whole), marked downloaded and delivered,
    /// nothing pending, one complete copy of each camera file kept in this app, and (`exact`) each
    /// unit reported added exactly once across the sessions a person saw.
    private func assertAllDelivered(_ world: WiFiWorld, sessions: [WirelessSession], exact: Bool, _ context: String,
                                    file: StaticString = #filePath, line: UInt = #line) {
        assertNeverWrong(world, sessions: sessions, context, file: file, line: line)
        let units = world.units
        XCTAssertEqual(world.photos.total, units.count, "\(context): one Photos item per unit", file: file, line: line)
        let downloaded = world.store.downloadedIDs(for: world.model)
        for unit in units {
            let primary = world.camera.data(unit.primary.id) ?? Data()
            let raw = unit.raw.flatMap { world.camera.data($0.id) }
            XCTAssertEqual(world.photos.count(primary: primary, raw: raw), 1,
                           "\(context): \(unit.primary.filename) in Photos once", file: file, line: line)
            for photo in unit.files {
                XCTAssertTrue(downloaded.contains(photo.id), "\(context): \(photo.filename) marked downloaded", file: file, line: line)
                XCTAssertEqual(world.deliveries.delivered(photo.id, camera: world.model), .photosConfirmed,
                               "\(context): \(photo.filename) delivered", file: file, line: line)
            }
            // Units with the same file name (in two folders) are told apart by count.
            let sameName = units.filter { $0.primary.filename == unit.primary.filename }.count
            let reports = sessions.flatMap(\.results).filter { $0.name == unit.primary.filename && isInPhotos($0) }.count
            if exact {
                XCTAssertEqual(reports, sameName, "\(context): \(unit.primary.filename) reported added once", file: file, line: line)
            } else {
                XCTAssertLessThanOrEqual(reports, sameName, "\(context): \(unit.primary.filename) never reported twice", file: file, line: line)
            }
        }
        XCTAssertTrue(world.deliveries.pending().isEmpty, "\(context): nothing left pending", file: file, line: line)
        var copies: [Data: Int] = [:]
        for local in world.visibleFiles {
            copies[(try? Data(contentsOf: local.url)) ?? Data(), default: 0] += 1
        }
        for photo in world.camera.listing {
            let data = world.camera.data(photo.id) ?? Data()
            XCTAssertEqual(copies[data] ?? 0, 1, "\(context): \(photo.filename) kept once in this app (never deleted, no stray copy)",
                           file: file, line: line)
        }
    }

    private enum CutMode: CaseIterable {
        case suspendPhotosFinishes
        case suspendPhotosInterruptedBeforeCommit
        case suspendPhotosInterruptedAfterCommit
        case kill

        var kind: LockCutter.Kind { self == .kill ? .kill : .suspend }

        var whenSuspended: WiFiTestPhotos.WhenSuspended {
            switch self {
            case .suspendPhotosInterruptedBeforeCommit: return .interruptedBeforeCommit
            case .suspendPhotosInterruptedAfterCommit: return .interruptedAfterCommit
            default: return .finishes
            }
        }
    }

    /// Cuts the same step five times in a row (as long as the step comes again), then lets the app
    /// run normally (a launch finishing earlier downloads, then Download all new) until done.
    private func cutFiveTimesThenFinish(at label: String, mode: CutMode,
                                        file: StaticString = #filePath, line: UInt = #line) async {
        let world = makeWorld()
        world.photos.whenSuspended = mode.whenSuspended
        var seen: [WirelessSession] = []
        let context = "\(mode) at \"\(label)\""
        for round in 1...5 {
            let cutter = LockCutter(kind: mode.kind, where: { $0 == label })
            let outcome = await run(world, cutter: cutter)
            if !outcome.killed { seen.append(outcome.session) }
            assertNeverWrong(world, sessions: seen, "\(context), round \(round)", file: file, line: line)
            if !cutter.isCut { break }
        }
        world.photos.whenSuspended = .finishes
        for _ in 1...3 {
            let launch = await finishOnLaunch(world)
            if launch.hasAnything { seen.append(launch) }
            let outcome = await run(world)
            seen.append(outcome.session)
            let left = await newItems(world)
            if left.isEmpty && world.deliveries.pending().isEmpty { break }
        }
        assertAllDelivered(world, sessions: seen, exact: mode != .kill, context, file: file, line: line)
    }

    // MARK: Cut at every step

    func testCleanRunDeliversEverythingOnce() async {
        let world = makeWorld()
        let outcome = await run(world)
        XCTAssertEqual(outcome.session.historyEntry().outcome, .finished)
        XCTAssertEqual(outcome.session.line, "3 photos added to Photos \u{00B7} 1 video added to Photos")
        assertAllDelivered(world, sessions: [outcome.session], exact: true, "clean run")
        XCTAssertEqual(outcome.session.countsLine, "4 items (5 files: 1 RAW+JPEG pair, 1 video)")
    }

    func testSuspendOrKillAtEveryStepFiveTimesInARowThenResume() async {
        let labels = await stepLabels()
        // 5 files x 4 camera/transfer steps + 4 units x 7 Photos/delivery steps.
        XCTAssertGreaterThanOrEqual(labels.count, 40, "steps found: \(labels)")
        for label in labels {
            for mode in CutMode.allCases {
                await cutFiveTimesThenFinish(at: label, mode: mode)
            }
        }
    }

    // MARK: Photos cut off around its commit

    func testKillAfterPhotosKeptTheItemNeverAddsItTwice() async {
        let world = makeWorld()
        let cutter = LockCutter(kind: .kill, where: { $0 == "photos: committed P1.JPG" })
        let killed = await run(world, cutter: cutter)
        XCTAssertTrue(killed.killed)
        XCTAssertEqual(world.photos.total, 1, "Photos kept P1 before the app died")
        let pending = world.deliveries.pending()
        XCTAssertEqual(pending.count, 1)
        XCTAssertNotNil(pending.first?.asset, "the identifier Photos handed out was recorded before the commit")
        let sendsBefore = world.photos.sendCount
        let launch = await finishOnLaunch(world)
        XCTAssertEqual(launch.results.map(\.outcome), [.inPhotos(.confirmed)], "read back, not added again")
        XCTAssertEqual(world.photos.sendCount, sendsBefore, "no second Photos add")
        let rest = await run(world)
        assertAllDelivered(world, sessions: [launch, rest.session], exact: true, "kill after commit")
    }

    func testRepeatedSuspensionsInsidePhotosDoNotUseUpTheRetries() async {
        let world = makeWorld()
        world.photos.whenSuspended = .interruptedBeforeCommit
        for _ in 1...5 {
            let cutter = LockCutter(kind: .suspend, where: { $0 == "photos: start of P1.JPG" })
            let outcome = await run(world, cutter: cutter)
            XCTAssertTrue(cutter.isCut)
            XCTAssertEqual(outcome.session.historyEntry().outcome, .stopped)
        }
        let pending = world.deliveries.pending()
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending.first?.attempts, 0, "a suspension is not a failed attempt")
        XCTAssertEqual(world.photos.total, 0)
        world.photos.whenSuspended = .finishes
        let launch = await finishOnLaunch(world)
        XCTAssertEqual(launch.results.map(\.outcome), [.inPhotos(.confirmed)], "still finished automatically after 5 cuts")
        let rest = await run(world)
        assertAllDelivered(world, sessions: [launch, rest.session], exact: true, "five suspensions in Photos")
    }

    // MARK: RAW+JPEG pairs across an interruption

    func testSuspendBetweenJPEGAndRAWKeepsThePairWhole() async {
        let world = makeWorld()
        let cutter = LockCutter(kind: .suspend, where: { $0 == "camera: start of P2.ORF" })
        let first = await run(world, cutter: cutter)
        let p2 = first.session.results.first { $0.name == "P2.JPG" }
        XCTAssertEqual(p2?.outcome, .cancelled)
        XCTAssertTrue(world.deliveries.pending().isEmpty, "the JPEG alone is not queued for Photos")
        XCTAssertEqual(world.photos.total, 1, "only P1 reached Photos")
        let left = await newItems(world)
        XCTAssertEqual(Set(left.map(\.filename)), ["P2.JPG", "P2.ORF", "P3.MP4", "P4.JPG"], "the whole pair is still new")
        let second = await run(world)
        XCTAssertEqual(world.camera.downloads("/DCIM/100OLYMP/P2.JPG"), 1, "the JPEG already downloaded was used again")
        assertAllDelivered(world, sessions: [first.session, second.session], exact: true, "pair split by a suspension")
    }

    func testCameraAsleepBeforeTheRAWKeepsThePairWholeAndSaysSo() async {
        let world = makeWorld()
        world.camera.addFault(.timeout, for: "/DCIM/100OLYMP/P2.ORF")
        let first = await run(world)
        let p2 = first.session.results.first { $0.name == "P2.JPG" }
        guard case .downloadFailed(let reason)? = p2?.outcome else {
            return XCTFail("expected a download failure, got \(String(describing: p2?.outcome))")
        }
        XCTAssertTrue(reason.contains("downloaded together next time"), reason)
        XCTAssertEqual(first.session.historyEntry().outcome, .finishedWithProblems)
        XCTAssertEqual(world.photos.count(primary: world.camera.data("/DCIM/100OLYMP/P2.JPG") ?? Data(), raw: nil), 0)
        let left = await newItems(world)
        XCTAssertEqual(Set(left.map(\.filename)), ["P2.JPG", "P2.ORF"])
        let second = await run(world)
        XCTAssertEqual(world.camera.downloads("/DCIM/100OLYMP/P2.JPG"), 1, "the JPEG already downloaded was used again")
        assertAllDelivered(world, sessions: [first.session, second.session], exact: true, "camera asleep mid-pair")
    }

    /// The pattern seen once in the suspend sweep (P3 and P4 never arrived, nothing pending, nothing
    /// kept) while the Mac's disk was full: a full device. The files stay new on the camera, nothing is
    /// lost, the reason says the device is full, and once there is space everything arrives once.
    func testFullStorageLeavesFilesNewOnTheCameraAndSaysWhy() async {
        let world = makeWorld()
        world.photos.whenSuspended = .interruptedBeforeCommit
        let cutter = LockCutter(kind: .suspend, where: { $0 == "photos: handed over P2.JPG" })
        let cut = await run(world, cutter: cutter)
        XCTAssertTrue(cutter.isCut)
        world.photos.whenSuspended = .finishes
        for id in ["/DCIM/100OLYMP/P3.MP4", "/DCIM/100OLYMP/P4.JPG"] {
            world.camera.addFault(.storageFull, for: id)
        }
        let launch = await finishOnLaunch(world)
        let full = await run(world)
        let reasons = full.session.results.compactMap { result -> String? in
            if case .downloadFailed(let reason) = result.outcome { return reason } else { return nil }
        }
        XCTAssertEqual(reasons.count, 2, "\(full.session.results.map(\.outcome))")
        XCTAssertTrue(reasons.allSatisfy { $0.contains("is full") && !$0.contains("closer") }, "\(reasons)")
        let left = await newItems(world)
        XCTAssertEqual(left.map(\.filename).sorted(), ["P3.MP4", "P4.JPG"], "still new on the camera")
        XCTAssertTrue(world.deliveries.pending().isEmpty)
        XCTAssertFalse(world.visibleFiles.contains { ["P3.MP4", "P4.JPG"].contains($0.name) }, "no partial copy")
        let later = await run(world)
        assertAllDelivered(world, sessions: [cut.session, launch, full.session, later.session], exact: true, "full storage")
    }

    /// The delivery record cannot be written (a full device): Photos is never asked, so nothing reaches
    /// Photos unrecorded (a later launch would add it again). The files stay new on the camera.
    func testAnUnwritableDeliveryRecordNeverSendsToPhotos() async {
        let world = makeWorld()
        world.useDeliveriesWriter { _, _ in throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError) }
        let full = await run(world)
        XCTAssertEqual(world.photos.sendCount, 0, "Photos was not asked")
        XCTAssertEqual(world.photos.total, 0)
        let reasons = full.session.results.compactMap { result -> String? in
            if case .downloadFailed(let reason) = result.outcome { return reason } else { return nil }
        }
        XCTAssertEqual(reasons.count, 4, "\(full.session.results.map(\.outcome))")
        XCTAssertTrue(reasons.allSatisfy { $0.contains("is full") }, "\(reasons)")
        XCTAssertTrue(world.visibleFiles.isEmpty, "no unrecorded copies left in this app")
        XCTAssertTrue(world.store.downloadedIDs(for: world.model).isEmpty)
        // Space again (the next launch reads the record from disk).
        world.useDeliveriesWriter(nil)
        let stillNew = await newItems(world)
        XCTAssertEqual(stillNew.count, 5, "all five files still new on the camera")
        let later = await run(world)
        assertAllDelivered(world, sessions: [full.session, later.session], exact: true, "unwritable record")
    }

    /// The record fills up only after Photos has the item: said in the result, never silent.
    func testARecordThatFailsAfterThePhotosAddIsSaid() async {
        let world = makeWorld([file("P1.JPG", WiFiFixtures.jpeg(11), seconds: 0)])
        world.useDeliveriesWriter { data, url in
            if String(decoding: data, as: UTF8.self).contains("photosConfirmed") {
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
            }
            try data.write(to: url, options: .atomic)
        }
        let outcome = await run(world)
        let result = outcome.session.results.first
        XCTAssertEqual(result?.outcome, .inPhotos(.confirmed))
        XCTAssertEqual(result?.note, WirelessTransfer.unrecordedNote("P1.JPG"))
    }

    // MARK: The camera and its Wi-Fi

    func testWiFiDropMidFileSavesNothingOfItAndItStaysNew() async {
        let world = makeWorld()
        world.camera.addFault(.dropMidFile, for: "/DCIM/100OLYMP/P1.JPG")
        let first = await run(world)
        XCTAssertEqual(first.session.results.first?.outcome,
                       .downloadFailed(WirelessTransfer.downloadFailedPrefix + CameraError.userMessage(for: URLError(.networkConnectionLost), baseURL: nil)))
        XCTAssertFalse(world.store.downloadedIDs(for: world.model).contains("/DCIM/100OLYMP/P1.JPG"))
        XCTAssertFalse(world.visibleFiles.contains { $0.name == "P1.JPG" }, "no partial file in this app")
        XCTAssertEqual(first.session.historyEntry().outcome, .finishedWithProblems)
        XCTAssertTrue(first.session.line.contains("1 item not downloaded (still on the camera)"), first.session.line)
        let left = await newItems(world)
        XCTAssertEqual(left.map(\.filename), ["P1.JPG"])
        let second = await run(world)
        assertAllDelivered(world, sessions: [first.session, second.session], exact: true, "Wi-Fi drop")
    }

    func testCameraAsleepSavesNothingAndIsNeverASuccess() async {
        let world = makeWorld()
        world.camera.asleep = true
        let first = await run(world)
        XCTAssertEqual(first.session.downloadFailures.count, 4)
        XCTAssertEqual(first.session.inPhotos, 0)
        let entry = first.session.historyEntry()
        XCTAssertEqual(entry.outcome, .finishedWithProblems)
        XCTAssertEqual(entry.imported, 0)
        XCTAssertEqual(first.session.line, "4 items not downloaded (still on the camera)")
        XCTAssertTrue(world.visibleFiles.isEmpty)
        XCTAssertTrue(world.deliveries.pending().isEmpty)
        XCTAssertTrue(world.store.downloadedIDs(for: world.model).isEmpty)
        world.camera.asleep = false
        let second = await run(world)
        assertAllDelivered(world, sessions: [first.session, second.session], exact: true, "camera asleep")
    }

    func testShortEmptyAndErrorPageFilesAreNeverSaved() async {
        let world = makeWorld()
        world.camera.addFault(.truncated, for: "/DCIM/100OLYMP/P1.JPG")
        world.camera.addFault(.empty, for: "/DCIM/100OLYMP/P3.MP4")
        world.camera.addFault(.errorPage, for: "/DCIM/100OLYMP/P4.JPG")
        let first = await run(world)
        XCTAssertEqual(first.session.downloadFailures.map(\.name), ["P1.JPG", "P3.MP4", "P4.JPG"])
        XCTAssertEqual(world.photos.total, 1, "only the pair was whole")
        assertNeverWrong(world, sessions: [first.session], "bad files")
        for id in ["/DCIM/100OLYMP/P1.JPG", "/DCIM/100OLYMP/P3.MP4", "/DCIM/100OLYMP/P4.JPG"] {
            XCTAssertFalse(world.store.downloadedIDs(for: world.model).contains(id), id)
        }
        let second = await run(world)
        assertAllDelivered(world, sessions: [first.session, second.session], exact: true, "bad files")
    }

    func testCutOffJPEGIsCaughtWhenTheCameraListsNoSize() async throws {
        let full = WiFiFixtures.jpeg(55)
        let world = makeWorld([file("R1.JPG", full, seconds: 0, listsSize: false)])
        // The start of a JPEG (its header opens in ImageIO), cut off before the end marker.
        world.camera.addFault(.replaced(Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]) + Data(repeating: 0x21, count: 200)),
                              for: "/DCIM/100OLYMP/R1.JPG")
        let first = await run(world)
        XCTAssertEqual(first.session.results.first?.outcome,
                       .downloadFailed(WirelessTransfer.downloadFailedPrefix + DownloadValidator.jpegCutOffMessage))
        XCTAssertEqual(world.photos.total, 0)
        XCTAssertTrue(world.visibleFiles.isEmpty)
        let second = await run(world)
        assertAllDelivered(world, sessions: [first.session, second.session], exact: true, "no listed size")
        XCTAssertNil(DownloadValidator.jpegEndProblem(tail: [0x00, 0xFF, 0xD9, 0x00, 0x00]), "padding after the end marker")
        XCTAssertEqual(DownloadValidator.jpegEndProblem(tail: [0xFF, 0xD8, 0xFF, 0xE0, 0x12]), DownloadValidator.jpegCutOffMessage)
    }

    func testHTTPErrorsStayNewAndAreReported() async throws {
        let world = makeWorld()
        world.camera.addFault(.http(500), for: "/DCIM/100OLYMP/P1.JPG")
        world.camera.addFault(.http(404), for: "/DCIM/100OLYMP/P4.JPG")
        let first = await run(world)
        let entry = first.session.historyEntry()
        XCTAssertEqual(entry.outcome, .finishedWithProblems)
        XCTAssertEqual(entry.notImported, 2)
        XCTAssertEqual(entry.problems.count, 2)
        XCTAssertTrue(entry.problems.allSatisfy { $0.reason.hasSuffix("It is still on the camera.") })
        let left = await newItems(world)
        XCTAssertEqual(Set(left.map(\.filename)), ["P1.JPG", "P4.JPG"])
        let second = await run(world)
        assertAllDelivered(world, sessions: [first.session, second.session], exact: true, "HTTP errors")
    }

    func testSameNameInTwoFoldersBothArriveOnceAcrossAKill() async {
        let world = makeWorld([file("P1.JPG", WiFiFixtures.jpeg(61), folder: "/DCIM/100OLYMP", seconds: 0),
                               file("P1.JPG", WiFiFixtures.jpeg(62), folder: "/DCIM2/100OLYMP", seconds: 5)])
        let cutter = LockCutter(kind: .kill, where: { $0 == "camera: end of P1.JPG" })
        let killed = await run(world, cutter: cutter)
        XCTAssertTrue(killed.killed)
        let launch = await finishOnLaunch(world)
        let second = await run(world)
        assertAllDelivered(world, sessions: [launch, second.session], exact: false, "same name in two folders")
        XCTAssertEqual(world.visibleFiles.count, 2)
        XCTAssertEqual(world.camera.downloads("/DCIM/100OLYMP/P1.JPG"), 1, "the file that arrived before the kill was used")
    }

    func testCameraReturningWithADifferentListing() async {
        let world = makeWorld()
        // Stopped between the JPEG and the RAW of P2.
        let cutter = LockCutter(kind: .suspend, where: { $0 == "camera: start of P2.ORF" })
        let first = await run(world, cutter: cutter)
        let oldP1 = world.camera.data("/DCIM/100OLYMP/P1.JPG") ?? Data()
        let oldP2 = world.camera.data("/DCIM/100OLYMP/P2.JPG") ?? Data()
        // The card was formatted and the names came again with new shots (other sizes and dates).
        world.camera.replace([file("P1.JPG", WiFiFixtures.jpeg(71) + Data(repeating: 1, count: 9), seconds: 100),
                              file("P2.JPG", WiFiFixtures.jpeg(72) + Data(repeating: 2, count: 9), seconds: 110),
                              file("P2.ORF", WiFiFixtures.orf(72) + Data(repeating: 3, count: 9), seconds: 110),
                              file("P5.JPG", WiFiFixtures.jpeg(75), seconds: 120)])
        let left = await newItems(world)
        XCTAssertEqual(Set(left.map(\.filename)), ["P1.JPG", "P2.JPG", "P2.ORF", "P5.JPG"],
                       "a new shot at a path downloaded before is new")
        let second = await run(world)
        XCTAssertEqual(second.session.inPhotos, 3)
        XCTAssertEqual(world.photos.count(primary: oldP1, raw: nil), 1, "the earlier P1 is still there once")
        XCTAssertEqual(world.photos.total, 4)
        for unit in world.units {
            let raw = unit.raw.flatMap { world.camera.data($0.id) }
            XCTAssertEqual(world.photos.count(primary: world.camera.data(unit.primary.id) ?? Data(), raw: raw), 1, unit.primary.filename)
        }
        let localData = world.visibleFiles.map { (try? Data(contentsOf: $0.url)) ?? Data() }
        XCTAssertTrue(localData.contains(oldP2), "the earlier P2 JPEG stays in this app (never deleted)")
        XCTAssertTrue(localData.contains(oldP1))
        XCTAssertEqual(first.session.historyEntry().outcome, .stopped)
    }

    func testDownloadedIndexByPathAndSize() {
        let old = RemotePhoto(folder: "/DCIM/100OLYMP", filename: "P1.JPG", size: 100, date: WirelessLockSurvivalTests.baseDate)
        let ids = Set(WirelessTransfer.keys([old]))
        let index = AutoTransferKeys.DownloadedIndex(ids)
        XCTAssertTrue(index.contains(old, in: ids))
        let otherZone = RemotePhoto(folder: "/DCIM/100OLYMP", filename: "P1.JPG", size: 100,
                                    date: WirelessLockSurvivalTests.baseDate.addingTimeInterval(3600))
        XCTAssertTrue(index.contains(otherZone, in: ids), "a date moved by the phone's time zone is the same file")
        let reused = RemotePhoto(folder: "/DCIM/100OLYMP", filename: "P1.JPG", size: 101, date: WirelessLockSurvivalTests.baseDate)
        XCTAssertFalse(index.contains(reused, in: ids), "another size at the same path is a new shot")
        let legacy: Set<String> = [old.id]
        XCTAssertTrue(AutoTransferKeys.DownloadedIndex(legacy).contains(reused, in: legacy), "paths recorded without sizes stay known")
    }

    // MARK: Resumable ".part" files

    func testPartFileOfAnotherFileIsStartedAgain() throws {
        let folder = directory.appendingPathComponent("dji", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let part = folder.appendingPathComponent(".DJI_0001.MP4.part")
        try Data(repeating: 7, count: 50).write(to: part)
        XCTAssertTrue(PartFileIdentity.prepare(part: part, identity: "a|100|1"), "a .part with no recorded file is not resumed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: part.path))
        try Data(repeating: 7, count: 50).write(to: part)
        XCTAssertFalse(PartFileIdentity.prepare(part: part, identity: "a|100|1"), "the same file resumes")
        XCTAssertTrue(FileManager.default.fileExists(atPath: part.path))
        XCTAssertTrue(PartFileIdentity.prepare(part: part, identity: "a|120|2"), "another file at the same path starts again")
        XCTAssertFalse(FileManager.default.fileExists(atPath: part.path))
        let hidden = PartFileIdentity.url(for: part).lastPathComponent
        XCTAssertTrue(hidden.hasPrefix("."), "the identity file is hidden like the .part")
    }

    // MARK: History and pausing

    func testStoppedOrPausedSessionsAreNeverShownAsFinished() {
        var auto = WirelessSession(camera: .olympus, origin: .autoTransfer)
        auto.results = [WirelessUnitResult(name: "P1.JPG", isVideo: false, isPair: false, localFiles: [], outcome: .cancelled)]
        XCTAssertEqual(auto.historyEntry().outcome, .stopped, "stopped without a Stop tap is still stopped")
        auto.pausedForBackground = true
        let entry = auto.historyEntry()
        XCTAssertEqual(entry.stopReason, .systemPaused)
        XCTAssertEqual(auto.line, "Paused while the app was in the background: 1 item not done yet")

        var none = WirelessSession(camera: .olympus, origin: .download)
        none.requested = 3
        XCTAssertEqual(none.historyEntry().outcome, .stopped, "requested but never reached")
    }

    @MainActor
    func testBackgroundTimeEndingCallsThePauseAndResumeTakesWhatIsStillNew() {
        let box = BackgroundTaskBox()
        var paused = 0
        box.onExpire = { paused += 1 }
        box.expire()
        XCTAssertEqual(paused, 1)
        let a = RemotePhoto(folder: "/DCIM/100OLYMP", filename: "P1.JPG")
        let b = RemotePhoto(folder: "/DCIM/100OLYMP", filename: "P2.JPG")
        let c = RemotePhoto(folder: "/DCIM/100OLYMP", filename: "P3.JPG")
        XCTAssertEqual(WirelessResume.items(wanted: [a.id, c.id], new: [c, b, a]).map(\.filename), ["P3.JPG", "P1.JPG"])
    }

    func testPartialFilesAreNotOfferedAsNeverAddedToPhotos() async throws {
        let world = makeWorld()
        let cutter = LockCutter(kind: .suspend, where: { $0 == "camera: start of P2.ORF" })
        _ = await run(world, cutter: cutter)
        XCTAssertEqual(world.deliveries.partialPaths().count, 2, "the JPEG kept, and the RAW reserved")
        let files = world.visibleFiles
        let facts = PhotosKnowledgeLoader.facts(for: files, deliveries: world.deliveries)
        let knowledge = PhotosKnowledge(records: [:], links: [], existingAssets: [], library: nil)
        let finding = DeliveryRepair.scan(camera: world.model, files: files, facts: facts, knowledge: knowledge,
                                          deliveries: world.deliveries, destination: .photos, videosToPhotos: true,
                                          downloadedIDs: [])
        XCTAssertFalse(finding.notAdded.contains { $0.lastPathComponent == "P2.JPG" },
                       "the JPEG of an unfinished pair is finished by its pair, not offered alone")
    }
}
