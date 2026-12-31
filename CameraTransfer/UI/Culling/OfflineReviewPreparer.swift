import Foundation
import Observation
import Photos
import UIKit
import ImageIO
import UniformTypeIdentifiers
import SwiftUI

/// What asking Photos for one photo's review copy came to.
enum OfflineCopyOutcome: Equatable, Sendable {
    /// The copy is written at the asked file.
    case written(bytes: Int, longEdge: Int)
    /// Photos gave nothing, or only a small picture (no connection, iCloud busy, the setting off): not ready.
    case notGiven
    /// The photo is no longer in the library.
    case gone
}

/// Makes one photo's copy for offline review (the real one asks Photos; tests inject their own).
protocol OfflineReviewPhotos: Sendable {
    func makeCopy(of photo: String, at url: URL) async -> OfflineCopyOutcome
}

/// Gets the photos of every cull waiting for review ready offline, one photo at a time, only while the app is on
/// screen and only while "Let Photos Download iCloud Originals" is on. It pauses when memory is short or there is no
/// connection, picks up where it stopped (a ready photo is never fetched again), and removes the copies of culls
/// that are finished or removed from the list.
@MainActor
@Observable
final class OfflineReviewPreparer {
    static let shared = OfflineReviewPreparer()

    /// Each waiting cull's status, by `CullSessionIdentity`.
    private(set) var statuses: [String: OfflineReviewStatus] = [:]
    private(set) var isRunning = false

    @ObservationIgnored private let store: OfflineReviewStore
    @ObservationIgnored private let photos: OfflineReviewPhotos
    @ObservationIgnored var sessions: @MainActor () async -> [OfflineReviewSession]
    @ObservationIgnored var openSessionID: @MainActor () -> String?
    @ObservationIgnored var switchOn: () -> Bool
    @ObservationIgnored var isForeground: @MainActor () -> Bool
    @ObservationIgnored var memoryShort: () -> Bool
    @ObservationIgnored var isOnline: () async -> Bool
    /// An analysis is running: it goes first (both decode large pictures), and the work waits.
    @ObservationIgnored var holdOff: @MainActor () -> Bool = { OfflineReviewLive.analysisRunning() }
    /// How long a pause (no connection, memory short) waits before trying again.
    @ObservationIgnored var retryDelay: Duration = .seconds(60)
    /// Size assumed for a copy not made yet, when making room for it.
    @ObservationIgnored var estimatedBytes = 3 * 1024 * 1024

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var replan = false
    /// The run is waiting out a pause (no connection, memory short, an analysis running).
    @ObservationIgnored private var sleeping = false
    @ObservationIgnored private var generation = 0
    /// Photos Photos did not give since the app came to the front (tried again next time, not counted ready).
    @ObservationIgnored private(set) var failed: Set<String> = []
    @ObservationIgnored private var gone: Set<String> = []
    @ObservationIgnored private var observers: NotificationObservers?

    init(store: OfflineReviewStore = .shared,
         photos: OfflineReviewPhotos = PhotosOfflineCopyMaker(),
         sessions: @escaping @MainActor () async -> [OfflineReviewSession] = { await OfflineReviewLive.sessions() },
         openSessionID: @escaping @MainActor () -> String? = { OfflineReviewLive.openSessionID() },
         switchOn: @escaping () -> Bool = { CullPreferences.allowICloudDownload() },
         isForeground: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState != .background },
         memoryShort: @escaping () -> Bool = { OfflineReviewLive.memoryShort() },
         isOnline: @escaping () async -> Bool = { await ShareInspector.isOnline() }) {
        self.store = store
        self.photos = photos
        self.sessions = sessions
        self.openSessionID = openSessionID
        self.switchOn = switchOn
        self.isForeground = isForeground
        self.memoryShort = memoryShort
        self.isOnline = isOnline
    }

    /// Starts watching the app's state (once); the first run starts now.
    func startWatching(center: NotificationCenter = .default) {
        guard observers == nil else { return }
        observers = NotificationObservers(center: center, [
            (UIApplication.didBecomeActiveNotification, { [weak self] in
                // Back in front: photos Photos could not give before are tried again.
                self?.failed = []
                self?.kick()
            }),
            (UIApplication.didEnterBackgroundNotification, { [weak self] in self?.pauseForBackground() })
        ])
        kick()
    }

    /// Something changed (an analysis finished, a mark, a review finished, the setting): look again. A run under
    /// way plans again after the photo it is on.
    func kick() {
        if let task {
            // Working: it plans again after this photo. Paused: it looks again now.
            guard sleeping else {
                replan = true
                return
            }
            task.cancel()
        }
        generation += 1
        let mine = generation
        sleeping = false
        isRunning = true
        task = Task { [weak self] in
            await self?.loop()
            guard let self, self.generation == mine else { return }
            self.task = nil
            self.isRunning = false
            self.sleeping = false
        }
    }

    /// The app left the screen: the photo being fetched is cancelled; the rest waits until the app is open.
    func pauseForBackground() {
        task?.cancel()
        for (id, status) in statuses where status.state != .ready {
            statuses[id]?.state = .inBackground
        }
    }

    /// Waits for the run under way (tests).
    func waitUntilIdle() async {
        while let running = task { await running.value }
    }

    /// One cull's status: ready when every wanted photo is; else the pause, if any; working while its photos are
    /// fetched; incomplete when only photos Photos could not give are left; else waiting its turn.
    nonisolated static func status(of session: OfflineReviewSession, ready: Set<String>, failed: Set<String>,
                                   working: String?, pause: OfflineReviewStatus.State?) -> OfflineReviewStatus {
        let photos = session.wanted
        let readyCount = photos.filter { ready.contains($0) }.count
        let failedCount = photos.filter { failed.contains($0) && !ready.contains($0) }.count
        let state: OfflineReviewStatus.State
        if readyCount == photos.count {
            state = .ready
        } else if let pause {
            state = pause
        } else if session.id == working {
            state = .working
        } else if readyCount + failedCount == photos.count {
            state = .incomplete
        } else {
            state = .waiting
        }
        return OfflineReviewStatus(state: state, ready: readyCount, total: photos.count, failed: failedCount)
    }

    private enum RunEnd {
        case done
        case replan
        case pause(OfflineReviewStatus.State)
        case stop
    }

    private func loop() async {
        while !Task.isCancelled {
            switch await runOnce() {
            case .replan:
                continue
            case .done:
                if replan { replan = false; continue }
                return
            case .stop:
                return
            case .pause:
                // Try again after a while, while the app is open (or at once when something changes: `kick`).
                sleeping = true
                try? await Task.sleep(for: retryDelay)
                if Task.isCancelled { return }
                sleeping = false
            }
        }
    }

    private func runOnce() async -> RunEnd {
        replan = false
        let waiting = await sessions().map { session -> OfflineReviewSession in
            var session = session
            session.photos.removeAll { gone.contains($0) }
            return session
        }
        let openID = openSessionID()
        var wanted: [String: Set<String>] = [:]
        for session in waiting {
            for photo in session.wanted { wanted[photo, default: []].insert(session.id) }
        }
        store.reconcile(wanted: wanted)
        var ready = store.readyPhotos()
        let ranked = OfflineReviewPlan.ranked(waiting, openID: openID)
        let rank = Dictionary(ranked.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        statuses = statuses.filter { rank[$0.key] != nil }

        func publish(working: String?, pause: OfflineReviewStatus.State?) {
            for session in ranked {
                statuses[session.id] = OfflineReviewPreparer.status(of: session, ready: ready, failed: failed,
                                                                    working: working, pause: pause)
            }
        }

        guard switchOn() else {
            publish(working: nil, pause: .needsSwitch)
            return .stop
        }
        guard isForeground() else {
            publish(working: nil, pause: .inBackground)
            return .stop
        }
        if holdOff() {
            publish(working: nil, pause: .waiting)
            return .pause(.waiting)
        }
        let steps = OfflineReviewPlan.steps(sessions: waiting, openID: openID, ready: ready, skip: failed)
        publish(working: steps.first?.session, pause: nil)
        for step in steps {
            if Task.isCancelled { return .stop }
            if replan { return .replan }
            guard switchOn() else {
                publish(working: nil, pause: .needsSwitch)
                return .stop
            }
            if holdOff() {
                publish(working: nil, pause: .waiting)
                return .pause(.waiting)
            }
            if memoryShort() {
                publish(working: nil, pause: .memoryShort)
                return .pause(.memoryShort)
            }
            let protected: Set<String> = openID.map { [$0] } ?? []
            let place = rank[step.session] ?? Int.max
            guard let room = OfflineReviewRoom.evictions(held: store.held(), incoming: estimatedBytes, cap: Int(store.cap),
                                                         rank: rank, forRank: place, protected: protected) else {
                publish(working: nil, pause: .storageFull)
                return .stop
            }
            if !room.isEmpty {
                store.remove(photos: room)
                ready.subtract(room)
            }
            publish(working: step.session, pause: nil)
            let outcome = await photos.makeCopy(of: step.photo, at: store.fileURL(for: step.photo))
            if Task.isCancelled {
                // Left the screen mid-photo: whatever was written is not counted.
                if case .written = outcome { try? FileManager.default.removeItem(at: store.fileURL(for: step.photo)) }
                return .stop
            }
            switch outcome {
            case .written(let bytes, let longEdge):
                store.add(photo: step.photo, bytes: bytes, longEdge: longEdge, session: step.session)
                ready.insert(step.photo)
                // Larger than assumed and over the limit: room is made again, or this copy goes.
                if store.usedBytes > store.cap {
                    let others = store.held().filter { $0.photo != step.photo }
                    if let more = OfflineReviewRoom.evictions(held: others, incoming: bytes, cap: Int(store.cap), rank: rank,
                                                              forRank: place, protected: protected) {
                        store.remove(photos: more)
                        ready.subtract(more)
                    } else {
                        store.remove(photos: [step.photo])
                        ready.remove(step.photo)
                        publish(working: nil, pause: .storageFull)
                        return .stop
                    }
                }
            case .gone:
                gone.insert(step.photo)
                return .replan
            case .notGiven:
                if await isOnline() {
                    failed.insert(step.photo)
                } else {
                    // Not Photos' fault: the same photo is tried first when the connection is back.
                    publish(working: nil, pause: .noConnection)
                    return .pause(.noConnection)
                }
            }
        }
        publish(working: nil, pause: nil)
        return .done
    }
}

/// The real copy: Photos is asked for the photo at review size (`OfflineReviewLive.longEdge`), with network access
/// only when the setting is on (then Photos, not this app, downloads the original), and the picture is written as
/// HEIC. One photo at a time, off the main thread; a picture smaller than the photo calls for is not kept.
struct PhotosOfflineCopyMaker: OfflineReviewPhotos {
    /// HEIC quality: sharp at 100% for a focus check, about 3 MB at 5,000 px.
    static let quality = 0.8

    func makeCopy(of photo: String, at url: URL) async -> OfflineCopyOutcome {
        let network = CullPreferences.allowICloudDownload()
        guard network else { return .notGiven }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [photo], options: nil).firstObject else { return .gone }
        let edge = OfflineReviewLive.longEdge
        let photoEdge = max(asset.pixelWidth, asset.pixelHeight)
        let result = await PhotosImageRequest.request(asset, targetSize: CGSize(width: edge, height: edge),
                                                      deliveryMode: .highQuality, network: network, timeout: 180)
        guard let image = result.image else { return .notGiven }
        let got = max(image.width, image.height)
        let needed = photoEdge > 0 ? min(edge, photoEdge) : edge
        guard got * 10 >= needed * 9 else { return .notGiven }
        let written = await Task.detached(priority: .utility) { () -> Int? in
            autoreleasepool { Self.write(image, to: url) }
        }.value
        guard let written else { return .notGiven }
        return .written(bytes: written, longEdge: got)
    }

    /// Writes HEIC (JPEG when HEIC cannot be written) through a temporary file; the bytes written, or nil.
    static func write(_ image: CGImage, to url: URL) -> Int? {
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let temporary = folder.appendingPathComponent(UUID().uuidString + ".part")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        var done = false
        for type in [UTType.heic, UTType.jpeg] where !done {
            guard let destination = CGImageDestinationCreateWithURL(temporary as CFURL, type.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(destination, image, options)
            done = CGImageDestinationFinalize(destination)
        }
        guard done else { return nil }
        do {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            try FileManager.default.moveItem(at: temporary, to: url)
            let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var target = url
            try? target.setResourceValues(values)
            return size?.intValue ?? 0
        } catch {
            return nil
        }
    }
}

/// The app's side of the preparer: which culls wait, which is open, the memory gate.
@MainActor
enum OfflineReviewLive {
    /// The review's full size (`CullImageCache.displaySize`): the copy is as sharp as the review ever shows.
    nonisolated static let longEdge = 5000
    /// Best Photos days run this recently are prepared (their picks only).
    nonisolated static let bestDaysWindow: TimeInterval = 14 * 24 * 3600
    /// A cull with more photos than this is not listed in the background (the cull open now always is).
    nonisolated static let largestListed = 20_000

    /// The Cull tab's session (set by the Cull tab).
    static weak var cullModel: CullSessionModel?

    /// Listings of culls that are not open, kept while their row is unchanged.
    private static var listings: [String: (key: String, items: [CullItem])] = [:]

    static func openSessionID() -> String? {
        guard let model = cullModel, model.source is PhotosCullSource else { return nil }
        return model.sessionIdentity()?.id
    }

    static func analysisRunning() -> Bool {
        cullModel?.phase == .analysing
    }

    nonisolated static func memoryShort() -> Bool {
        if AddressSpaceGate.shared.isNearlyFull() { return true }
        if let seconds = AnalysisMemoryPressure.shared.secondsSinceWarning(), seconds < 60 { return true }
        let available = os_proc_available_memory()
        return available > 0 && available < 400 * 1024 * 1024
    }

    static func sessions() async -> [OfflineReviewSession] {
        guard CullPhotosAccess.level.canRead else { return [] }
        var result: [OfflineReviewSession] = []
        let openID = openSessionID()
        if let model = cullModel, let open = model.offlineReviewSession() { result.append(open) }
        let records = await Task.detached(priority: .utility) { CullSessionIndexStore.shared.records() }.value
        for record in records where record.kind == .photos && record.id != openID {
            guard let scope = record.photosScope, record.photoCount <= largestListed else { continue }
            let key = "\(record.photoCount)|\(record.lastOpened.timeIntervalSince1970)"
            var items: [CullItem]
            if let listed = listings[record.id], listed.key == key {
                items = listed.items
            } else {
                let source = PhotosCullSource(scope: scope, excludeFavorites: record.excludeFavorites, allowNetwork: false)
                guard let loaded = try? await source.loadItems(progress: { _ in }) else {
                    // Not listed this time: the copies it has are kept, nothing new is fetched for it.
                    let kept = OfflineReviewStore.shared.photos(inSession: record.id)
                    result.append(OfflineReviewSession(id: record.id, recency: record.lastOpened, photos: kept))
                    continue
                }
                items = loaded
                listings[record.id] = (key, loaded)
            }
            let decisions = await Task.detached(priority: .utility) { CullDecisionStore.shared.decisions(forItems: items) }.value
            let sorted = items.sorted { ($0.captureDate ?? .distantPast) < ($1.captureDate ?? .distantPast) }
            let rejected = Set(sorted.filter { decisions[$0.id] == .reject }.compactMap(\.assetIdentifier))
            result.append(OfflineReviewSession(id: record.id, recency: record.lastOpened,
                                               photos: sorted.compactMap(\.assetIdentifier), rejected: rejected))
        }
        listings = listings.filter { entry in records.contains { $0.id == entry.key } }
        // Best Photos: the picks of days run lately.
        let days = await Task.detached(priority: .utility) { BestDayStore.shared.load().records }.value
        let now = Date()
        for day in days where now.timeIntervalSince(day.ranAt) < bestDaysWindow {
            let stills = day.assets.filter { !$0.isVideo }.map(\.identifier)
            guard !stills.isEmpty else { continue }
            result.append(OfflineReviewSession(id: OfflineReviewLive.bestDayID(day.day), recency: day.ranAt,
                                               photos: stills, picks: stills))
        }
        return result
    }

    nonisolated static func bestDayID(_ day: BestDayKey) -> String { "best|" + day.text }
}

extension CullSessionModel {
    /// This cull as the preparer sees it: Photos sources only, in burst order, picks and the open burst marked.
    func offlineReviewSession() -> OfflineReviewSession? {
        guard source is PhotosCullSource, let identity = sessionIdentity() else { return nil }
        var photos: [String] = []
        var seen = Set<CullContentID>()
        for burst in bursts {
            for frame in burst.frameIDs where seen.insert(frame).inserted {
                if let asset = item(frame)?.assetIdentifier { photos.append(asset) }
            }
        }
        for item in scopedItems where seen.insert(item.id).inserted {
            if let asset = item.assetIdentifier { photos.append(asset) }
        }
        let picks = bursts.flatMap(\.picks).compactMap { item($0)?.assetIdentifier }
        let focus = selectedBurstID.flatMap { id in bursts.first { $0.id == id } }?.frameIDs.compactMap { item($0)?.assetIdentifier } ?? []
        let rejected = Set(decisions.filter { $0.value == .reject }.compactMap { item($0.key)?.assetIdentifier })
        return OfflineReviewSession(id: identity.id, recency: Date(), photos: photos, picks: picks, focus: focus, rejected: rejected)
    }
}

/// One cull's offline status ("Ready offline", "Getting full-size photos: 412 of 1,903").
struct OfflineReviewStatusLine: View {
    let status: OfflineReviewStatus

    var body: some View {
        StatusLabel(kind: OfflineReviewWording.kind(status.state), text: OfflineReviewWording.line(status),
                    progress: status.state == .working && status.total > 0 ? Double(status.ready) / Double(status.total) : nil,
                    font: .caption.weight(.semibold))
    }
}
