import Foundation
import Observation

/// Best Photos for several days: runs the queued days one at a time, oldest first, through the unchanged
/// single-day pipeline (`BestOfDayModel.start(photos: .day(...))`), remembers each finished day's picks and
/// keeps the queue saved after every change, so a closed app or a closed screen never loses a finished day.
/// The rules (queue, freshness, words) are pure and tested in BestDays.swift.
@MainActor
@Observable
final class BestDaysRunner {
    /// The app's one runner: its queue keeps going after Best Photos is closed (on any tab while the app is in
    /// front; paused in the background and resumed on return), and the overnight analysis runs days through it.
    static let shared = BestDaysRunner(model: BestOfDayModel())

    let model: BestOfDayModel
    private(set) var queue = BestDayQueue()
    private(set) var records: [BestDayKey: BestDayRecord] = [:]
    /// Photos per day in Apple Photos (images only), as far as counted.
    private(set) var counts: [BestDayKey: Int] = [:]
    /// The recent days looked at for photos.
    private(set) var windowDays = 30
    private(set) var isCounting = false
    var selection: Set<BestDayKey> = []
    /// Sample screens: progress shown for the running day instead of the model's.
    @ObservationIgnored var sampleProgress: (done: Int, total: Int)?
    /// Made-up data for a sample screen: shown without Photos access, never run or saved.
    private(set) var isSample = false

    @ObservationIgnored private let store: BestDayStore
    @ObservationIgnored private let persistent: Bool
    /// The loop working through the queue (observed, so Stop and Resume show the moment it ends).
    private var task: Task<Void, Never>?
    @ObservationIgnored private var runToken = UUID()
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private let calendar = Calendar.current
    /// Every save, in order (serial). Internal so tests can hold it back.
    static let writer = DispatchQueue(label: "bestdays.save", qos: .utility)

    // Seams for tests (defaults: Apple Photos and the single-day pipeline).
    /// Photos on a day in Apple Photos (images only).
    @ObservationIgnored var countPhotos: @Sendable (Date) -> Int = { CullPhotosLibrary.count(.day($0), excludeFavorites: false) }
    /// Test seams over the single-day pipeline (nil: the real `BestOfDayModel`).
    @ObservationIgnored var startDayOverride: ((Date) -> Void)?
    @ObservationIgnored var signalsOverride: (() -> BestDayRunCheck.Signals)?
    @ObservationIgnored var picksOverride: (() async -> [CullContentID])?
    @ObservationIgnored var stopDayOverride: (() -> Void)?
    /// Makes a day's Photos source off the main actor (tests hold it at a gate; nil: the real one, and none at all
    /// when `startDayOverride` stands in for the pipeline).
    @ObservationIgnored var prepareDayOverride: (@Sendable (Date, Bool) -> PhotosCullSource?)?

    private func startDay(_ date: Date, prepared: PhotosCullSource?) {
        if let startDayOverride { startDayOverride(date) } else { model.start(photos: .day(date), prepared: prepared) }
    }

    private func readSignals() -> BestDayRunCheck.Signals {
        if let signalsOverride { return signalsOverride() }
        let session = model.session
        return BestDayRunCheck.Signals(settled: model.settled, stoppedByUser: model.stoppedByUser,
                                       sessionRunning: session.isRunning, pausedInBackground: session.pausedInBackground,
                                       analysingVideos: model.isAnalysingVideos,
                                       lostSource: !session.hasSession && session.phase == .idle)
    }

    private func finalPicks() async -> [CullContentID] {
        if let picksOverride { return await picksOverride() }
        await model.rank()
        return model.shown.map(\.id)
    }

    private func stopDay() {
        if let stopDayOverride { stopDayOverride() } else { model.stop() }
    }

    @ObservationIgnored var pollNanoseconds: UInt64 = 500_000_000

    init(model: BestOfDayModel, store: BestDayStore = .shared, persistent: Bool = !SampleMode.isActive) {
        self.model = model
        self.store = store
        self.persistent = persistent
    }

    /// Sample screens: a made-up day list (no photo library, nothing saved).
    init(sample model: BestOfDayModel, queue: BestDayQueue, records: [BestDayRecord], counts: [BestDayKey: Int],
         selection: Set<BestDayKey>, progress: (done: Int, total: Int)?) {
        self.model = model
        self.store = BestDayStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("BestDaysSample"))
        self.persistent = false
        self.queue = queue
        self.records = Dictionary(records.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
        self.counts = counts
        self.selection = selection
        self.sampleProgress = progress
        self.loaded = true
        self.isSample = true
    }

    // MARK: State

    /// The queue is working through its days now.
    var isActive: Bool { task != nil || queue.running != nil }

    /// Returns once every save asked for so far is on disk (the saves run in order on `writer`). The night's
    /// Best Photos part waits for this before iOS is told the background task is done.
    func savesFinished() async {
        guard persistent else { return }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            BestDaysRunner.writer.async { done.resume() }
        }
    }

    /// Returns once the queue's loop has ended (finished, failed, stopped or waiting); by then what it
    /// finished is saved.
    func untilIdle() async {
        while let task { await task.value }
    }

    func state(of day: BestDayKey) -> BestDayRowState {
        BestDayRowState.of(status: queue.status(of: day), record: records[day], currentCount: counts[day],
                           currentVersion: FrameAnalysis.currentVersion)
    }

    /// Days with photos in the recent window, and every day already run or queued; newest first.
    var days: [BestDayKey] {
        let today = calendar.startOfDay(for: Date())
        var set = Set<BestDayKey>()
        for offset in 0..<windowDays {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let key = BestDayKey(date, calendar: calendar)
            if (counts[key] ?? 0) > 0 { set.insert(key) }
        }
        set.formUnion(records.keys)
        set.formUnion(queue.entries.map(\.day))
        return set.sorted(by: >)
    }

    /// Ticked days that can run, oldest first.
    var runnableSelection: [BestDayKey] {
        selection.filter { state(of: $0).canSelect }.sorted()
    }

    var selectableDays: [BestDayKey] { days.filter { state(of: $0).canSelect } }

    /// "120 of 400 analyzed" for the running day.
    var runningDetail: String {
        if let sampleProgress { return BestDaysWording.progress(done: sampleProgress.done, total: sampleProgress.total) }
        if let progress = model.photoProgress { return BestDaysWording.progress(done: progress.done, total: progress.total) }
        if model.isAnalysingVideos { return model.videos.isEmpty ? "Looking for videos\u{2026}" : "Videos: analyzed \(model.videoDone) of \(model.videos.count)" }
        return BestDaysWording.starting
    }

    /// 0...1 for the running day, when known.
    var runningFraction: Double? {
        if let sampleProgress { return sampleProgress.total > 0 ? Double(sampleProgress.done) / Double(sampleProgress.total) : nil }
        guard let progress = model.photoProgress, progress.total > 0 else { return nil }
        return Double(progress.done) / Double(progress.total)
    }

    // MARK: Loading

    /// Reads what was saved, and counts the photos of the days shown. A day that was running when the app
    /// closed comes back stopped (with Resume); finished days stay finished.
    func load() async {
        guard !loaded else { return }
        loaded = true
        if persistent {
            let store = self.store
            var contents = await Task.detached(priority: .userInitiated) { store.load() }.value
            // Read while the saved days could not be (a phone not unlocked since it started): nothing from that read
            // is saved; read again next time.
            if contents.fromUnreadableFile {
                loaded = false
                return
            }
            let before = contents.queue
            contents.queue.restoreAfterRelaunch()
            queue = contents.queue
            records = Dictionary(contents.records.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
            if contents.queue != before { saveQueue() }
        }
        await countDays()
    }

    func showEarlierDays() {
        windowDays += 30
        Task { await countDays() }
    }

    /// Counts photos for the recent window and for remembered days, off the main thread.
    /// `refresh`: count the days again (the overnight analysis, so photos added since are seen).
    func countDays(refresh: Bool = false) async {
        guard persistent, CullPhotosAccess.level.canRead else { return }
        let today = calendar.startOfDay(for: Date())
        var keys = Set((0..<windowDays).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }.map { BestDayKey($0, calendar: calendar) })
        keys.formUnion(records.keys)
        keys.formUnion(queue.entries.map(\.day))
        let wanted = refresh ? keys : keys.filter { counts[$0] == nil }
        guard !wanted.isEmpty else { return }
        isCounting = true
        defer { isCounting = false }
        let calendar = self.calendar
        let counter = countPhotos
        let found = await Task.detached(priority: .userInitiated) { () -> [BestDayKey: Int] in
            var result: [BestDayKey: Int] = [:]
            for key in wanted { result[key] = counter(key.date(calendar: calendar)) }
            return result
        }.value
        counts.merge(found) { _, new in new }
    }

    // MARK: Choosing

    func toggle(_ day: BestDayKey) {
        guard state(of: day).canSelect else { return }
        if selection.contains(day) { selection.remove(day) } else { selection.insert(day) }
    }

    func selectAll() { selection = Set(selectableDays) }

    func clearSelection() { selection = [] }

    // MARK: Running

    /// Queues the ticked days and starts when nothing is running.
    func runSelected() {
        let days = runnableSelection
        guard !days.isEmpty else { return }
        selection = []
        queue.add(days)
        saveQueue()
        startIfIdle()
    }

    /// Runs a finished day again (its saved picks stay until the new ones are ready).
    func runAgain(_ day: BestDayKey) {
        queue.add([day])
        saveQueue()
        startIfIdle()
    }

    func retry(_ day: BestDayKey) {
        queue.retry(day)
        saveQueue()
        startIfIdle()
    }

    /// Runs every stopped, failed or waiting day.
    func resume() {
        queue.resumeAll()
        saveQueue()
        startIfIdle()
    }

    func remove(_ day: BestDayKey) {
        guard queue.remove(day) else { return }
        saveQueue()
    }

    /// Stops the running day; the days after it wait for Resume.
    func stop(reason: String = BestDaysWording.stoppedByYou) {
        guard isActive else { return }
        task?.cancel()
        task = nil
        queue.stop(reason: reason)
        saveQueue()
        stopDay()
    }

    /// Queues days (the overnight analysis) and starts when nothing is running. Finished days that are up to
    /// date are not queued again.
    func enqueue(_ days: [BestDayKey]) {
        let runnable = days.filter { day in
            if case .done(.upToDate) = state(of: day) { return false }
            return true
        }
        guard !runnable.isEmpty else { return }
        queue.add(runnable)
        saveQueue()
        startIfIdle()
    }

    /// Best Photos is closing: the running day is stopped (its analysis so far is cached), the rest wait.
    func shutdown() {
        task?.cancel()
        task = nil
        if queue.running != nil {
            queue.stop(reason: BestDaysWording.stoppedOnClose)
            saveQueue()
        }
    }

    /// Forgets the finished days' picks and checkmarks. Nothing in Photos changes.
    func forgetFinished() {
        records = [:]
        guard persistent else { return }
        let store = self.store
        BestDaysRunner.writer.async { store.forgetRecords() }
    }

    private func startIfIdle() {
        guard task == nil, queue.nextWaiting != nil, persistent else { return }
        let token = UUID()
        runToken = token
        task = Task { [weak self] in
            await self?.runQueue()
            // Not idle until what the loop finished is on disk, so "not active" always means "saved".
            await self?.savesFinished()
            // A loop stopped and replaced by a new one must not clear the new one.
            if self?.runToken == token { self?.task = nil }
        }
    }

    private func runQueue() async {
        while !Task.isCancelled, let day = queue.nextWaiting {
            guard queue.begin(day) else { return }
            saveQueue()
            let date = day.date(calendar: calendar)
            let counter = countPhotos
            // The day's Photos fetch runs here too, off the main actor: overnight this loop runs in a background
            // launch, where a main thread held by Photos can get the app ended.
            let prepare: (@Sendable (Date, Bool) -> PhotosCullSource?)? = prepareDayOverride
                ?? (startDayOverride == nil ? { date, network in
                    PhotosCullSource(scope: .day(date), excludeFavorites: false, allowNetwork: network)
                } : nil)
            let allowNetwork = model.overnight ? false : CullPreferences.allowICloudDownload()
            let (count, prepared) = await Task.detached(priority: .userInitiated) { () -> (Int, PhotosCullSource?) in
                (counter(date), prepare?(date, allowNetwork))
            }.value
            guard !Task.isCancelled else { return }
            counts[day] = count
            startDay(date, prepared: prepared)
            let outcome = await waitForOutcome()
            // Stop and closing update the queue themselves.
            guard !Task.isCancelled else { return }
            switch outcome {
            case .done:
                // The last ranking, from everything analysed (a pause in the background can leave an older one).
                let picks = await finalPicks()
                let record = BestDayRecord(day: day, ranAt: Date(), analysisVersion: FrameAnalysis.currentVersion,
                                           photoCount: count, picks: BestDayRecord.photosPicks(picks))
                queue.finish(day)
                records[day] = record
                if persistent {
                    let store = self.store
                    let queue = self.queue
                    BestDaysRunner.writer.async { store.saveRecord(record, queue: queue) }
                    // The next day starts only once this one is on disk.
                    await savesFinished()
                }
            case .failed:
                queue.fail(day, reason: BestDaysWording.cannotRead)
                saveQueue()
                model.close()
            case .stopped:
                // Stop was tapped in the day's own results.
                queue.stop(reason: BestDaysWording.stoppedByYou)
                saveQueue()
                return
            case .keepWaiting:
                return
            }
        }
    }

    /// Waits for the single-day pipeline to finish, stop or fail.
    private func waitForOutcome() async -> BestDayRunCheck.Outcome {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: pollNanoseconds)
            let outcome = BestDayRunCheck.outcome(readSignals())
            if outcome != .keepWaiting { return outcome }
        }
        return .keepWaiting
    }

    private func saveQueue() {
        guard persistent else { return }
        let store = self.store
        let queue = self.queue
        BestDaysRunner.writer.async { store.saveQueue(queue) }
    }
}
