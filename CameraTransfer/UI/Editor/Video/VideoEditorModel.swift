import Foundation
import AVFoundation
import Observation
import UIKit

// Video editor: the screen model. Holds the project, the undo history, playback, selection and the jobs
// that run in the background (measuring media, playback copies, backwards copies, analysis, export).
// Every change goes through `edit` (one undo step) or a gesture (one undo step per drag).

enum EditorSelection: Hashable, Sendable {
    case none
    case clip(UUID)
    case connected(UUID)
    case audio(UUID)
    case transition(UUID)
    case marker(UUID)
    case caption(UUID)

    var id: UUID? {
        switch self {
        case .none: return nil
        case .clip(let id), .connected(let id), .audio(let id), .transition(let id), .marker(let id), .caption(let id): return id
        }
    }
}

struct EditorToast: Identifiable, Equatable {
    let id = UUID()
    var message: String
    var canUndo = false
    var isError = false
}

enum EditorExportState: Equatable {
    case idle
    case preparing
    case running(Double)
    case finishing(String)
    case done(url: URL, line: String, destination: EditorExportDestination)
    case failed(String)
}

enum EditorHaptics {
    @MainActor static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    @MainActor static func limit() { UIImpactFeedbackGenerator(style: .rigid).impactOccurred() }
    @MainActor static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    @MainActor static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    @MainActor static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

@MainActor
@Observable
final class VideoEditorModel {
    // MARK: State

    private(set) var project: EditorProject
    private(set) var history = EditorHistory()
    var selection: EditorSelection = .none
    /// A range on the timeline (Select Range, I/O with Shift, Export Range).
    var range: EditorTimeRange?
    var zoom = EditorTimelineZoom()
    var snapping = true
    var playhead: EditorTime = .zero
    private(set) var isPlaying = false
    private(set) var shuttleRate: Float = 0
    private(set) var isBuilding = false
    private(set) var warnings: [String] = []
    var toast: EditorToast?
    /// One line about background work ("Making a smoother playback copy 1 of 2").
    private(set) var activity: String?
    private(set) var activityProgress: Double?
    private(set) var exportState: EditorExportState = .idle {
        didSet { if case .done(let url, _, _) = exportState { lastExportFile = url } }
    }
    /// The file the last finished export left (kept after its sheet closes: it may be the only copy of a
    /// video Photos refused, or one not yet saved to Files). The next export keeps it.
    @ObservationIgnored private(set) var lastExportFile: URL?
    /// A frame shown in the viewer while a trim handle is dragged (the composition updates when it ends).
    private(set) var trimPreview: UIImage?
    var copiedAttributes: EditorClip?
    let recorder = EditorVoiceOverRecorder()
    /// Show the list editor instead of the timeline (automatic at accessibility text sizes).
    var preferList: Bool?

    @ObservationIgnored let store: EditorProjectStore
    @ObservationIgnored let resolver: EditorMediaResolver
    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private let autosaver: EditorAutosaver
    @ObservationIgnored private var built: EditorBuiltComposition?
    @ObservationIgnored private var buildTask: Task<Void, Never>?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var seekInFlight = false
    @ObservationIgnored private var pendingSeek: EditorTime?
    @ObservationIgnored private var gestureBase: EditorProject?
    @ObservationIgnored private var gestureName = ""
    @ObservationIgnored private var jobs: [Task<Void, Never>] = []
    @ObservationIgnored private var exporter: EditorExporter?
    @ObservationIgnored private var exportTask: Task<Void, Never>?
    /// iOS ended the running export's background time (set by its `BackgroundWork`).
    @ObservationIgnored private var exportPausedBySystem = false
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var lastSnap: EditorTime?
    @ObservationIgnored private var endObserver: NSObjectProtocol?

    init(project: EditorProject, store: EditorProjectStore = .shared) {
        self.project = project
        self.store = store
        self.resolver = EditorMediaResolver.forProject(project.id, store: store)
        self.autosaver = EditorAutosaver(store: store)
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.player.rate != 0, !self.seekInFlight else { return }
                self.playhead = Swift.min(EditorTime(time), self.project.duration)
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, (note.object as? AVPlayerItem) === self.player.currentItem else { return }
                self.isPlaying = false
                self.shuttleRate = 0
            }
        }
        autosaver.onFailed = { [weak self] text in self?.show(text, error: true) }
    }

    /// Saves before the editor closes. False the first time the save fails: the editor stays open and
    /// says so. Closing again then closes (the last saved version is kept).
    @ObservationIgnored private var closeRefused = false
    func saveBeforeClosing() -> Bool {
        autosaver.schedule(project)
        if autosaver.flush() { return true }
        guard !closeRefused else { return true }
        closeRefused = true
        show("Couldn't save the latest changes. Free some space and try again. Closing again keeps only the last saved version.",
             error: true)
        return false
    }

    /// Save (Command-S): saves now. "Saved." only when it worked; a failed save says why (`onFailed`).
    func saveNow() {
        autosaver.schedule(project)
        if autosaver.flush() { show("Saved. Every change is saved as you go.") }
    }

    func start() {
        rebuild(immediately: true)
        jobs.append(Task { await self.prepareMedia() })
    }

    func close() {
        player.pause()
        autosaver.schedule(project)
        autosaver.flush()
        for job in jobs { job.cancel() }
        buildTask?.cancel()
        previewTask?.cancel()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        if recorder.isRecording { recorder.cancel() }
    }

    // MARK: Derived

    var layout: EditorLayout { project.layout }
    var duration: EditorTime { project.duration }
    var frame: EditorTime { project.settings.frameRate.frameDuration }

    var selectedClip: EditorClip? {
        guard case .clip(let id) = selection else { return nil }
        return project.clips.first { $0.id == id }
    }

    var selectedConnected: EditorConnectedItem? {
        guard case .connected(let id) = selection else { return nil }
        return project.connected.first { $0.id == id }
    }

    var selectedAudio: EditorAudioItem? {
        guard case .audio(let id) = selection else { return nil }
        return project.audio.first { $0.id == id }
    }

    /// The selected storyline clip, else the one under the playhead.
    var targetClipID: UUID? {
        if let clip = selectedClip { return clip.id }
        return layout.index(at: playhead).map { project.clips[$0].id }
    }

    var timecode: String { EditorTimeText.timecode(playhead, rate: project.settings.frameRate) }

    // MARK: Editing

    /// One undoable change. Returns whether anything changed.
    @discardableResult
    func edit(_ name: String, rebuildAfter: Bool = true, _ change: (inout EditorProject) throws -> Void) -> Bool {
        // An edit that lands during a drag (a caption or stabilize job finishing, a key): the drag so far
        // is recorded first, so the drag's next step cannot overwrite this edit.
        if gestureBase != nil { endGesture() }
        let before = project
        var after = project
        do {
            try change(&after)
        } catch {
            show(error.localizedDescription, error: true)
            return false
        }
        guard !after.isSameContent(as: before) else { return false }
        history.record(before, name: name)
        project = after
        playhead = Swift.min(playhead, project.duration)
        validateSelection()
        autosaver.schedule(project)
        if rebuildAfter { rebuild() }
        return true
    }

    /// A change that is not an edit (measured media, analysis): no undo step, but saved. It also goes into
    /// the undo and redo steps and a drag's starting point, so neither Undo nor the drag's next step takes
    /// it back out (Undo of a trim made while media loaded turned a portrait project back to landscape).
    func update(_ change: (inout EditorProject) -> Void) {
        var after = project
        change(&after)
        guard after != project else { return }
        project = after
        history.applyToAll(change)
        if var base = gestureBase {
            change(&base)
            gestureBase = base
        }
        autosaver.schedule(project)
    }

    func beginGesture(_ name: String) {
        // A drag the system cancelled never ended: it is closed now, so this one starts from what is shown.
        if gestureBase != nil { endGesture() }
        gestureBase = project
        gestureName = name
        lastSnap = nil
        if isPlaying { pause() }
    }

    /// Applies a change to the project as it was when the gesture began.
    func updateGesture(_ change: (inout EditorProject) -> Void) {
        guard var working = gestureBase else { return }
        change(&working)
        project = working
    }

    func endGesture() {
        guard let base = gestureBase else { return }
        gestureBase = nil
        trimPreview = nil
        previewTask?.cancel()
        if !project.isSameContent(as: base) {
            history.record(base, name: gestureName)
            validateSelection()
            autosaver.schedule(project)
            rebuild()
        }
    }

    var isInGesture: Bool { gestureBase != nil }

    func undo() {
        guard let step = history.undo(current: project) else { return }
        project = step.project
        afterHistoryJump("Undid \(step.name)")
    }

    func redo() {
        guard let step = history.redo(current: project) else { return }
        project = step.project
        afterHistoryJump("Redid \(step.name)")
    }

    private func afterHistoryJump(_ message: String) {
        playhead = Swift.min(playhead, project.duration)
        validateSelection()
        autosaver.schedule(project)
        rebuild()
        show(message)
        EditorHaptics.light()
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    private func validateSelection() {
        switch selection {
        case .clip(let id), .transition(let id):
            if !project.clips.contains(where: { $0.id == id }) { selection = .none }
        case .connected(let id):
            if !project.connected.contains(where: { $0.id == id }) { selection = .none }
        case .audio(let id):
            if !project.audio.contains(where: { $0.id == id }) { selection = .none }
        case .marker(let id):
            if !project.markers.contains(where: { $0.id == id }) { selection = .none }
        case .caption(let id):
            if !project.captions.segments.contains(where: { $0.id == id }) { selection = .none }
        case .none:
            break
        }
    }

    func show(_ message: String, undo: Bool = false, error: Bool = false) {
        toast = EditorToast(message: message, canUndo: undo, isError: error)
        if error { EditorHaptics.error() }
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    func rename(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        edit("Rename", rebuildAfter: false) { $0.title = trimmed }
    }

    /// Projects… ▸ Rename on the open project: renamed here (the open editor would otherwise write the
    /// old title back on its next save) and saved at once so the list shows the new name.
    func renameAndSave(_ title: String) {
        rename(title)
        autosaver.schedule(project)
        autosaver.flush()
    }

    /// Projects… ▸ Duplicate on the open project: the copy is made from what is on screen now, including
    /// edits the autosave has not written yet. The open project stays as it is (and is saved at once, as
    /// the autosave would a moment later); the editor keeps editing it, not the copy.
    @discardableResult
    func duplicateProject(title: String) throws -> EditorProject {
        autosaver.schedule(project)
        autosaver.flush()
        return try store.duplicate(project, title: title)
    }

    // MARK: Playback

    func rebuild(immediately: Bool = false) {
        buildTask?.cancel()
        let snapshot = project
        let options = EditorRenderOptions(captions: snapshot.captions.showInViewer && !snapshot.captions.segments.isEmpty,
                                          reversedAvailable: Set(snapshot.clips.filter(\.reversed).map(\.media)
                                            .filter { EditorReversed.existing(for: $0) != nil }.map(\.cacheKey)))
        let provider = EditorAssetProvider(resolver: resolver, useProxies: snapshot.settings.useProxies)
        isBuilding = true
        buildTask = Task {
            if !immediately { try? await Task.sleep(nanoseconds: 120_000_000) }
            if Task.isCancelled { return }
            let plan = EditorRenderPlanner.plan(snapshot, options: options)
            guard plan.duration.ticks > 0 else {
                do {
                    self.built = nil
                    self.player.replaceCurrentItem(with: nil)
                    self.isBuilding = false
                    self.warnings = []
                }
                return
            }
            do {
                let built = try await EditorCompositionBuilder.build(plan, provider: provider, preview: true)
                if Task.isCancelled { return }
                do { self.install(built, pending: plan.reversedPending.count) }
            } catch {
                if Task.isCancelled { return }
                do {
                    self.isBuilding = false
                    self.warnings = [error.localizedDescription]
                }
            }
        }
    }

    private func install(_ built: EditorBuiltComposition, pending: Int) {
        let wasPlaying = isPlaying
        let rate = player.rate
        self.built = built
        player.replaceCurrentItem(with: built.playerItem())
        isBuilding = false
        warnings = built.warnings + (pending > 0 ? ["Backwards playback is still being prepared; those clips play forwards for now."] : [])
        let target = Swift.min(playhead, project.duration)
        player.seek(to: target.cmTime, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            Task { @MainActor in
                guard wasPlaying else { return }
                self.player.rate = rate == 0 ? 1 : rate
            }
        }
    }

    func togglePlay() {
        if isPlaying { pause() } else { play() }
    }

    func play(rate: Float = 1) {
        guard duration.ticks > 0 else { return }
        if playhead >= duration - frame { seek(to: .zero) }
        player.rate = rate
        isPlaying = true
        shuttleRate = rate
    }

    func pause() {
        player.pause()
        isPlaying = false
        shuttleRate = 0
        if player.currentItem != nil {
            playhead = Swift.min(EditorTime(player.currentTime()), duration).flooredToFrame(project.settings.frameRate)
        }
    }

    /// J / K / L: backwards, stop, forwards; pressing again goes faster (1x, 2x, 4x).
    func shuttle(_ direction: Int) {
        if direction == 0 { pause(); return }
        let current = shuttleRate
        var next: Float = direction > 0 ? 1 : -1
        if current != 0, (current > 0) == (direction > 0) { next = max(-8, min(8, current * 2)) }
        if next < 0, !(player.currentItem?.canPlayReverse ?? false) {
            pause()
            step(frames: -Int(abs(next)) * 5)
            show("Playing backwards is not available for this edit; stepped back instead.")
            return
        }
        play(rate: next)
    }

    /// Frame-accurate seek; while a seek is running only the newest target is kept.
    func seek(to time: EditorTime) {
        let target = time.clamped(.zero, Swift.max(.zero, duration - frame)).flooredToFrame(project.settings.frameRate)
        playhead = target
        if seekInFlight {
            pendingSeek = target
            return
        }
        seekInFlight = true
        player.seek(to: target.cmTime, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            Task { @MainActor in
                self.seekInFlight = false
                if let next = self.pendingSeek {
                    self.pendingSeek = nil
                    self.seek(to: next)
                }
            }
        }
    }

    func step(frames: Int) {
        if isPlaying { pause() }
        seek(to: playhead + EditorTime.frames(Int64(frames), at: project.settings.frameRate))
        EditorHaptics.selection()
    }

    func goToStart() { seek(to: .zero) }
    func goToEnd() { seek(to: duration) }

    /// Next or previous edit point (↓ / ↑ as in Final Cut Pro).
    func jumpEdit(forward: Bool) {
        let points = ([EditorTime.zero, duration] + layout.starts + project.sortedMarkers().map(\.time)).sorted()
        let target = forward ? points.first { $0 > playhead + EditorTime(ticks: 1) } : points.last { $0 < playhead - EditorTime(ticks: 1) }
        if let target { seek(to: target) }
    }

    // MARK: Snapping

    func snapPoints(excluding: Set<UUID>) -> [EditorTime] {
        project.snapPoints(excluding: excluding, extra: [playhead] + (range.map { [$0.start, $0.end] } ?? []))
    }

    /// Snaps a time while dragging; a selection haptic when it lands on a new point.
    func snapped(_ time: EditorTime, points: [EditorTime]) -> EditorTime {
        guard snapping else { return time }
        let result = EditorSnapping.snap(time, to: points, tolerance: zoom.snapTolerance)
        if result.snapped, result.time != lastSnap { EditorHaptics.selection() }
        lastSnap = result.snapped ? result.time : nil
        return result.time
    }

    // MARK: Trim with a preview frame

    /// Drag of a storyline clip's start or end handle: `delta` is the finger's move in timeline time.
    func dragTrim(clipID: UUID, start: Bool, delta: EditorTime) {
        guard let base = gestureBase, let index = base.clipIndex(clipID) else { return }
        let baseLayout = base.layout
        let edge = start ? baseLayout.starts[index] : baseLayout.starts[index] + baseLayout.durations[index]
        let snappedEdge = snapped(edge + delta, points: snapPoints(excluding: [clipID]))
        let wanted = snappedEdge - edge
        let clip = base.clips[index]
        let limits = start ? EditorProject.startTrimLimits(clip, minimum: base.minimumClipDuration)
                           : EditorProject.endTrimLimits(clip, minimum: base.minimumClipDuration)
        if wanted < limits.lowerBound || wanted > limits.upperBound { limitReached() }
        updateGesture { project in
            if start { project.rippleTrimStart(clipID, by: wanted) } else { project.rippleTrimEnd(clipID, by: wanted) }
        }
        // The viewer shows the frame at the handle (the playhead stays, so the timeline does not move under
        // the finger).
        guard let trimmed = project.clips.first(where: { $0.id == clipID }) else { return }
        let local = start ? EditorTime.zero : Swift.max(.zero, trimmed.timelineDuration - frame)
        requestPreview(media: trimmed.media, sourceTime: trimmed.sourceTime(atLocal: local), kind: trimmed.kind)
    }

    @ObservationIgnored private var limitHapticAt = Date.distantPast

    private func limitReached() {
        guard Date().timeIntervalSince(limitHapticAt) > 0.4 else { return }
        limitHapticAt = Date()
        EditorHaptics.limit()
    }

    func requestPreview(media: EditorMediaRef, sourceTime: EditorTime, kind: EditorClipKind) {
        guard kind == .video || kind == .freezeFrame else { trimPreview = nil; return }
        previewTask?.cancel()
        let resolver = self.resolver
        previewTask = Task {
            try? await Task.sleep(nanoseconds: 30_000_000)
            if Task.isCancelled { return }
            guard let asset = try? await resolver.asset(for: media) else { return }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 960, height: 960)
            let tolerance = CMTime(value: 1, timescale: 60)
            generator.requestedTimeToleranceBefore = tolerance
            generator.requestedTimeToleranceAfter = tolerance
            guard let image = try? await generator.image(at: sourceTime.cmTime).image, !Task.isCancelled else { return }
            do {
                guard self.isInGesture else { return }
                self.trimPreview = UIImage(cgImage: image)
            }
        }
    }

    // MARK: Timeline commands

    func select(_ newSelection: EditorSelection) {
        selection = newSelection
        EditorHaptics.selection()
    }

    func blade() {
        if case .connected(let id) = selection {
            edit("Blade") { _ = try $0.splitConnected(id, at: playhead) }
            return
        }
        if edit("Blade", { _ = try $0.split(at: playhead) }) {
            EditorHaptics.light()
            UIAccessibility.post(notification: .announcement, argument: "Split at \(EditorTimeText.spoken(playhead))")
        }
    }

    func trimStartToPlayhead() {
        if let id = selectedClip?.id, let start = layout.start(of: id) {
            edit("Trim Start") { $0.rippleTrimStart(id, by: playhead - start) }
            if let newStart = layout.start(of: id) { seek(to: newStart) }
        } else {
            edit("Trim Start") { _ = $0.trimStart(toTime: playhead) }
        }
    }

    func trimEndToPlayhead() {
        if let id = selectedClip?.id, let range = layout.range(of: id) {
            edit("Trim End") { $0.rippleTrimEnd(id, by: playhead - range.end) }
        } else {
            edit("Trim End") { _ = $0.trimEnd(toTime: playhead) }
        }
    }

    func deleteSelection(ripple: Bool = true) {
        switch selection {
        case .clip(let id):
            if ripple {
                var summary = EditorDeleteSummary()
                if edit("Delete", { summary = $0.deleteClips([id]) }) { show(summary.line, undo: true) }
            } else {
                edit("Replace with Gap") { $0.replaceWithGap(id) }
            }
        case .connected(let id):
            if edit("Delete", { $0.removeConnected([id]) }) { show("Deleted 1 connected item", undo: true) }
        case .audio(let id):
            if edit("Delete", { $0.removeAudio([id]) }) { show("Deleted 1 sound", undo: true) }
        case .transition(let id):
            edit("Delete Transition") { project in
                if let index = project.clipIndex(id) { project.clips[index].transitionToNext = nil }
            }
        case .marker(let id):
            edit("Delete Marker") { $0.removeMarker(id) }
        case .caption(let id):
            edit("Delete Caption") { $0.captions.segments.removeAll { $0.id == id } }
        case .none:
            if let range {
                var summary = EditorDeleteSummary()
                if edit("Delete Range", { summary = $0.rippleDelete(range: range) }) {
                    self.range = nil
                    show(summary.line, undo: true)
                }
            }
        }
    }

    func duplicateSelection() {
        guard let id = selectedClip?.id else { return }
        var newID: UUID?
        edit("Duplicate") { newID = $0.duplicateClip(id) }
        if let newID { selection = .clip(newID) }
    }

    func addMarker() {
        edit("Add Marker") { $0.addMarker(at: playhead) }
        show("Marker added at \(EditorTimeText.timecode(playhead, rate: project.settings.frameRate))")
    }

    func moveClip(_ id: UUID, to index: Int) {
        edit("Move Clip") { $0.moveClip(id, to: index) }
    }

    func moveEarlier(_ id: UUID) {
        edit("Move Clip") { $0.moveClipEarlier(id) }
        announcePosition(id)
    }

    func moveLater(_ id: UUID) {
        edit("Move Clip") { $0.moveClipLater(id) }
        announcePosition(id)
    }

    private func announcePosition(_ id: UUID) {
        guard let index = project.clipIndex(id) else { return }
        UIAccessibility.post(notification: .announcement, argument: "Clip \(index + 1) of \(project.clips.count)")
    }

    func nudgeTrim(_ id: UUID, start: Bool, by delta: EditorTime) {
        edit(start ? "Trim Start" : "Trim End") { project in
            if start { project.rippleTrimStart(id, by: delta) } else { project.rippleTrimEnd(id, by: delta) }
        }
        if let clip = project.clips.first(where: { $0.id == id }) {
            UIAccessibility.post(notification: .announcement, argument: "Clip is \(EditorTimeText.spoken(clip.timelineDuration)) long")
        }
    }

    func slip(_ id: UUID, by delta: EditorTime) {
        edit("Slip") { _ = try $0.slip(id, by: delta) }
    }

    func selectClipRange() {
        if let id = targetClipID, let clipRange = layout.range(of: id) { range = clipRange }
    }

    func setRangeStart() {
        let end = range?.end ?? duration
        range = EditorTimeRange(start: playhead, end: Swift.max(end, playhead + frame))
    }

    func setRangeEnd() {
        let start = range?.start ?? .zero
        range = EditorTimeRange(start: Swift.min(start, playhead), end: playhead)
    }

    func copyAttributes() {
        if let clip = selectedClip ?? selectedConnected?.clip {
            copiedAttributes = clip
            show("Copied the attributes of \(clip.displayName)")
        }
    }

    func pasteAttributes(_ attributes: EditorProject.AttributeSet = .all) {
        guard let source = copiedAttributes, let id = selectedClip?.id else { return }
        edit("Paste Attributes") { $0.pasteAttributes(from: source, to: [id], attributes) }
    }

    func zoomToFit(width: Double) {
        zoom = EditorTimelineZoom.fitting(duration, width: width * 0.9)
    }

    // MARK: Adding media

    /// Adds files from this app's On iPhone files (videos and photos) at the playhead or as connected clips.
    func addFiles(_ urls: [URL], connect: Bool = false) async {
        var clips: [EditorClip] = []
        for url in urls {
            let ref = EditorProjectImport.mediaRef(photosIdentifier: nil, fileURL: url, documents: resolver.documents)
            if let clip = await makeClip(ref, name: url.deletingPathExtension().lastPathComponent) { clips.append(clip) }
        }
        insert(clips, connect: connect)
    }

    func addPhotosAssets(_ identifiers: [String], connect: Bool = false) async {
        var clips: [EditorClip] = []
        for identifier in identifiers {
            if let clip = await makeClip(.photos(identifier), name: "") { clips.append(clip) }
        }
        insert(clips, connect: connect)
    }

    /// Media picked in Photos that this app may not read directly: a copy goes into the project's own folder.
    func addCopiedFile(_ url: URL, connect: Bool = false) async {
        do {
            let ref = try store.importMedia(from: url, into: project.id)
            if let clip = await makeClip(ref, name: url.deletingPathExtension().lastPathComponent) { insert([clip], connect: connect) }
        } catch {
            show(PlainError.line("Couldn't add this item. Your project is unchanged.", detail: error.localizedDescription), error: true)
        }
    }

    private func insert(_ clips: [EditorClip], connect: Bool) {
        guard !clips.isEmpty else { return }
        let name = clips.count == 1 ? "Add Clip" : "Add \(clips.count) Clips"
        if connect {
            edit(name) { project in
                var time = playhead
                for clip in clips {
                    project.connect(clip, at: time)
                    time += clip.timelineDuration
                }
            }
        } else if project.clips.isEmpty || playhead >= duration - frame {
            edit(name) { $0.appendClips(clips) }
        } else {
            edit(name) { $0.insertClips(clips, atTime: playhead) }
        }
        show(clips.count == 1 ? "Added 1 clip. The original is not changed." : "Added \(clips.count) clips. The originals are not changed.")
        jobs.append(Task { await self.prepareMedia() })
    }

    private func makeClip(_ ref: EditorMediaRef, name: String) async -> EditorClip? {
        do {
            if resolver.isStill(ref) {
                let image = try await resolver.image(for: ref, maxPixelSize: 256)
                update { $0.analysis.media[ref.cacheKey] = EditorMediaProbe.stillInfo(image) }
                return .photo(ref, duration: EditorTime(seconds: 4), name: name)
            }
            let asset = try await resolver.asset(for: ref)
            let info = try await EditorMediaProbe.info(asset)
            guard info.hasVideo else {
                show("\(name.isEmpty ? "That item" : name) has no picture. Add sound with Add ▸ Music or Sound.", error: true)
                return nil
            }
            update { $0.analysis.media[ref.cacheKey] = info }
            return .video(ref, range: EditorTimeRange(start: .zero, duration: info.duration), mediaDuration: info.duration,
                          name: name, hasAudio: info.hasAudio)
        } catch {
            show(error.localizedDescription, error: true)
            return nil
        }
    }

    func addTitle(_ style: EditorTitleStyle) {
        var title = EditorTitle(text: style == .credits ? "Directed by\nYou\n\nThanks for watching" : (style == .lowerThird ? "Name" : "Title"),
                                style: style)
        if style == .lowerThird { title.subtitle = "Place or role" }
        let length = EditorTime(seconds: style == .credits ? 8 : 4)
        var newID: UUID?
        if project.clips.isEmpty || style == .credits && playhead >= duration - frame {
            edit("Add Title") { project in
                var clip = EditorClip.titleClip(title, duration: length)
                clip.name = style.label
                project.appendClips([clip])
                newID = clip.id
            }
            if let newID { selection = .clip(newID) }
        } else {
            edit("Add Title") { project in
                var clip = EditorClip.titleClip(title, duration: length)
                clip.name = style.label
                newID = project.connect(clip, at: playhead, lane: 2)
            }
            if let newID { selection = .connected(newID) }
        }
    }

    func addGap() {
        edit("Add Gap") { $0.insertClips([.gap(duration: EditorTime(seconds: 2))], atTime: playhead) }
    }

    func addSound(from url: URL, role: EditorAudioRole) async {
        do {
            let ref = try store.importMedia(from: url, into: project.id)
            let asset = try await resolver.asset(for: ref)
            let info = try await EditorMediaProbe.info(asset)
            guard info.hasAudio else {
                show("That file has no sound.", error: true)
                return
            }
            update { $0.analysis.media[ref.cacheKey] = info }
            let length = role == .music ? Swift.min(info.duration, Swift.max(duration, EditorTime(seconds: 1))) : info.duration
            var item = EditorAudioItem(role: role, media: ref, sourceRange: EditorTimeRange(start: .zero, duration: length),
                                       mediaDuration: info.duration, anchor: .absolute(.zero))
            item.name = url.deletingPathExtension().lastPathComponent
            if role == .music {
                item.duckUnderSpeech = true
                item.audio.volume = 0.6
                item.audio.fadeIn = EditorTime(seconds: 1)
                item.audio.fadeOut = EditorTime(seconds: 2)
            }
            let at = role == .music ? EditorTime.zero : playhead
            var newID: UUID?
            edit(role == .music ? "Add Music" : "Add Sound") { newID = $0.addAudio(item, at: at, anchored: role != .music) }
            if let newID { selection = .audio(newID) }
            show("\(role.label) added. A copy is kept in this project; the file you chose is not changed.")
            if role == .music { ensureSpeechAnalysis() }
        } catch {
            show(PlainError.line("Couldn't add this sound. Your project is unchanged.", detail: error.localizedDescription), error: true)
        }
    }

    // MARK: Voice-over

    /// Where a voice-over recorded now starts: playback restarts from the beginning when the playhead is
    /// at the end, so the narration is placed there too (not past the end, where it would never play).
    var voiceOverStart: EditorTime { playhead >= duration - frame ? .zero : playhead }

    func startVoiceOver() async {
        // A second quick tap while the first is starting would record twice and orphan the first file.
        guard !recorder.isStarting, !recorder.isRecording else { return }
        do {
            pause()
            try await recorder.start(projectID: project.id, at: voiceOverStart, store: store)
            player.isMuted = true
            play()
        } catch {
            show(error.localizedDescription, error: true)
        }
    }

    func stopVoiceOver() async {
        pause()
        player.isMuted = false
        guard let item = await recorder.stop() else {
            show("Nothing was recorded.")
            return
        }
        let at = recorder.startTime
        var newID: UUID?
        edit("Record Voice-Over") { newID = $0.addAudio(item, at: at) }
        if let newID { selection = .audio(newID) }
        show("Voice-over added (\(EditorTimeText.duration(item.timelineDuration))). Music set to duck lowers under it.")
    }

    // MARK: Clip properties

    func updateClip(_ id: UUID, name: String = "Change", rebuildAfter: Bool = true, _ change: (inout EditorClip) -> Void) {
        edit(name, rebuildAfter: rebuildAfter) { project in
            if let index = project.clipIndex(id) {
                change(&project.clips[index])
            } else if let index = project.connected.firstIndex(where: { $0.id == id }) {
                change(&project.connected[index].clip)
            }
        }
    }

    func updateConnected(_ id: UUID, name: String = "Change", _ change: (inout EditorConnectedItem) -> Void) {
        edit(name) { project in
            if let index = project.connected.firstIndex(where: { $0.id == id }) { change(&project.connected[index]) }
        }
    }

    func updateAudio(_ id: UUID, name: String = "Change", _ change: (inout EditorAudioItem) -> Void) {
        edit(name) { project in
            if let index = project.audio.firstIndex(where: { $0.id == id }) { change(&project.audio[index]) }
        }
        if project.audio.contains(where: { $0.id == id && $0.duckUnderSpeech }) { ensureSpeechAnalysis() }
    }

    /// Applies a slider change live (one undo step for the whole drag): `change` sets the new value on the
    /// project as it was when the drag began; call with `ended` true when the finger lifts.
    func live(_ name: String, ended: Bool, _ change: (inout EditorProject) -> Void) {
        if ended {
            endGesture()
            return
        }
        if !isInGesture { beginGesture(name) }
        updateGesture(change)
        rebuild()
    }

    func setSpeed(_ id: UUID, _ speed: Double) {
        edit("Speed") { $0.setSpeed(id, speed) }
    }

    func setReversed(_ id: UUID, _ reversed: Bool) {
        guard let clip = project.clips.first(where: { $0.id == id }) ?? project.connected.first(where: { $0.id == id })?.clip else { return }
        updateClip(id, name: reversed ? "Play Backwards" : "Play Forwards") { $0.reversed = reversed }
        guard reversed, EditorReversed.existing(for: clip.media) == nil else { return }
        let media = clip.media
        let resolver = self.resolver
        activity = "Preparing backwards playback"
        activityProgress = 0
        jobs.append(Task {
            do {
                let asset = try await resolver.asset(for: media)
                _ = try await EditorReversed.make(for: media, asset: asset) { value in
                    Task { @MainActor in self.activityProgress = value }
                }
                do {
                    self.activity = nil
                    self.activityProgress = nil
                    self.rebuild()
                }
            } catch {
                do {
                    self.activity = nil
                    self.activityProgress = nil
                    if !(error is CancellationError) {
                        self.updateClip(id, name: "Play Forwards") { $0.reversed = false }
                        self.show(error.localizedDescription, error: true)
                    }
                }
            }
        })
    }

    func freezeFrame() {
        var newID: UUID?
        edit("Freeze Frame") { newID = try $0.insertFreezeFrame(at: playhead, duration: EditorTime(seconds: 2)) }
        if let newID { selection = .clip(newID) }
    }

    func detachAudio(_ id: UUID) {
        var newID: UUID?
        edit("Detach Audio") { newID = $0.detachAudio(id) }
        if let newID {
            selection = .audio(newID)
            show("The sound is now its own item below the clip.")
        }
    }

    /// Adds Ken Burns motion (start wide, end closer) to a clip.
    func kenBurns(_ id: UUID) {
        updateClip(id, name: "Ken Burns") { clip in
            let end = clip.timelineDuration
            clip.transform.keyframes = [
                EditorTransformKeyframe(time: .zero, scale: 1, positionX: -0.03, positionY: 0.02),
                EditorTransformKeyframe(time: end, scale: 1.18, positionX: 0.03, positionY: -0.02)
            ]
        }
    }

    /// Adds or replaces a keyframe at the playhead with the clip's current values.
    func setTransformKeyframe(_ id: UUID) {
        guard let pair = clipAndStart(id) else { return }
        let local = (playhead - pair.1).clamped(.zero, pair.0.timelineDuration)
        updateClip(id, name: "Add Keyframe") { clip in
            var key = clip.transform.state(at: local)
            key.time = local
            clip.transform.keyframes.removeAll { abs(($0.time - local).ticks) < self.frame.ticks }
            clip.transform.keyframes.append(key)
            clip.transform.keyframes.sort { $0.time < $1.time }
        }
    }

    func setVolumeKeyframe(_ id: UUID) {
        let local: EditorTime
        if let pair = clipAndStart(id) {
            local = (playhead - pair.1).clamped(.zero, pair.0.timelineDuration)
        } else if let item = project.audio.first(where: { $0.id == id }) {
            local = (playhead - project.time(of: item.anchor)).clamped(.zero, item.timelineDuration)
        } else { return }
        let apply: (inout EditorClipAudio) -> Void = { audio in
            let gain = audio.level(at: local)
            audio.keyframes.removeAll { abs(($0.time - local).ticks) < self.frame.ticks }
            audio.keyframes.append(EditorVolumeKeyframe(time: local, gain: gain))
            audio.keyframes.sort { $0.time < $1.time }
        }
        if project.audio.contains(where: { $0.id == id }) {
            updateAudio(id, name: "Add Volume Keyframe") { apply(&$0.audio) }
        } else {
            updateClip(id, name: "Add Volume Keyframe") { apply(&$0.audio) }
        }
    }

    func clipAndStart(_ id: UUID) -> (EditorClip, EditorTime)? {
        let current = layout
        if let index = current.indexByID[id] { return (project.clips[index], current.starts[index]) }
        if let item = project.connected.first(where: { $0.id == id }) { return (item.clip, project.time(of: item.anchor, in: current)) }
        return nil
    }

    // MARK: Background jobs

    /// Measures media the project has not measured yet, takes size and rate from the first video for new
    /// projects, and makes playback copies of heavy footage.
    func prepareMedia() async {
        for ref in project.referencedMedia where project.analysis.media[ref.cacheKey] == nil {
            if Task.isCancelled { return }
            if resolver.isStill(ref) {
                if let image = try? await resolver.image(for: ref, maxPixelSize: 256) {
                    update { $0.analysis.media[ref.cacheKey] = EditorMediaProbe.stillInfo(image) }
                }
            } else if let asset = try? await resolver.asset(for: ref), let info = try? await EditorMediaProbe.info(asset) {
                update { project in
                    project.analysis.media[ref.cacheKey] = info
                    for index in project.clips.indices where project.clips[index].media == ref && project.clips[index].mediaDuration == nil {
                        project.clips[index].mediaDuration = info.duration
                    }
                }
            }
        }
        if project.settings.matchFirstClip { matchFirstClip() }
        rebuild()
        await makeProxies()
    }

    private func matchFirstClip() {
        guard let first = project.clips.first(where: { $0.kind == .video }), let info = project.analysis.media[first.media.cacheKey] else { return }
        let shown = info.displaySize
        guard shown.width > 0, shown.height > 0 else { return }
        // At most 4K (3840 on the long side, 2160 on the short side).
        let scale = min(1, 3840 / max(shown.width, shown.height), 2160 / max(1, min(shown.width, shown.height)))
        // An infinite size (a damaged file's transform) gives a zero scale and NaN here, which `Int(_:)` traps on.
        let width = Int.clamped(Double(shown.width * scale / 2).rounded(), to: 0...1920) * 2
        let height = Int.clamped(Double(shown.height * scale / 2).rounded(), to: 0...1920) * 2
        update { project in
            project.settings.renderWidth = max(16, width)
            project.settings.renderHeight = max(16, height)
            project.settings.frameRate = EditorFrameRate.nearest(to: min(60, info.frameRate))
            project.settings.dynamicRange = info.isHDR ? .hdr : .sdr
            project.settings.matchFirstClip = false
        }
    }

    func makeProxies() async {
        guard project.settings.useProxies else { return }
        let needed = project.referencedMedia.filter { ref in
            guard let info = project.analysis.media[ref.cacheKey] else { return false }
            return EditorProxies.isWorthIt(info) && EditorProxies.existing(for: ref) == nil
        }
        guard !needed.isEmpty else { return }
        for (index, ref) in needed.enumerated() {
            if Task.isCancelled { break }
            activity = "Making a smoother playback copy \(index + 1) of \(needed.count). Export always uses the originals."
            activityProgress = nil
            if let asset = try? await resolver.asset(for: ref) { _ = try? await EditorProxies.make(for: ref, asset: asset) }
        }
        activity = nil
        rebuild()
    }

    func setUseProxies(_ on: Bool) {
        edit(on ? "Use Playback Copies" : "Play Originals") { $0.settings.useProxies = on }
        if on { jobs.append(Task { await self.makeProxies() }) }
    }

    /// Speech in the storyline's sound, for ducking.
    func ensureSpeechAnalysis() {
        let refs = Set(project.clips.filter(\.playsOwnAudio).map(\.media) + project.audio.filter { $0.role == .detached }.map(\.media))
            .filter { project.analysis.speech[$0.cacheKey] == nil }
        guard !refs.isEmpty else { return }
        let resolver = self.resolver
        activity = "Listening for speech so music can duck under it"
        jobs.append(Task {
            for ref in refs {
                if Task.isCancelled { break }
                guard let asset = try? await resolver.asset(for: ref) else { continue }
                let ranges = (try? await EditorSpeechDetection.analyze(asset)) ?? nil
                do { self.update { $0.analysis.speech[ref.cacheKey] = ranges ?? [] } }
            }
            do {
                self.activity = nil
                self.rebuild()
            }
        })
    }

    func stabilize(_ id: UUID) {
        guard let clip = clipAndStart(id)?.0, clip.kind == .video else { return }
        let resolver = self.resolver
        activity = "Analyzing shake on this device"
        activityProgress = 0
        jobs.append(Task {
            do {
                let asset = try await resolver.asset(for: clip.media)
                let result = try await EditorStabilizer.analyze(asset, range: clip.sourceRange) { value in
                    Task { @MainActor in self.activityProgress = value }
                }
                do {
                    self.activity = nil
                    self.activityProgress = nil
                    self.updateClip(id, name: "Stabilize") { $0.stabilization = result }
                    self.show(result.summary)
                }
            } catch {
                do {
                    self.activity = nil
                    self.activityProgress = nil
                    if !(error is CancellationError) { self.show(PlainError.line("Couldn't analyze the shake in this clip. The clip is unchanged; try again.", detail: error.localizedDescription), error: true) }
                }
            }
        })
    }

    /// Find Highlights in a storyline clip with the app's video analysis engine: markers at the suggested
    /// moments, or (keepOnly) the clip cut down to them. Either is one undo step.
    func findHighlights(_ id: UUID, keepOnly: Bool) {
        guard let index = project.clipIndex(id), project.clips[index].kind == .video else { return }
        let clip = project.clips[index]
        let resolver = self.resolver
        activity = "Finding the best moments on this device"
        activityProgress = 0
        jobs.append(Task {
            do {
                let asset = try await resolver.asset(for: clip.media)
                let found = try await EditorHighlights.find(asset, cacheKey: clip.media.cacheKey) { value in
                    Task { @MainActor in self.activityProgress = value }
                }
                self.activity = nil
                self.activityProgress = nil
                let parts = EditorHighlights.inside(clip, highlights: found)
                guard !parts.isEmpty else {
                    self.show("No highlight was suggested in this clip. It is short or about the same all the way through.")
                    return
                }
                if keepOnly {
                    // Cut from the clip as it is now (it may have been trimmed while the analysis ran).
                    var kept = 0
                    self.edit("Keep Highlights") { project in
                        kept = EditorHighlights.keep(&project, clipID: id, highlights: found)
                    }
                    guard kept > 0 else {
                        self.show("No highlight was suggested in the part of the clip that is in the edit now.")
                        return
                    }
                    self.show("Kept \(kept) suggested part\(kept == 1 ? "" : "s") of the clip; the rest is left out of the edit. Undo brings it back.", undo: true)
                } else {
                    self.edit("Mark Highlights", rebuildAfter: false) { project in
                        guard let i = project.clipIndex(id) else { return }
                        let parts = EditorHighlights.inside(project.clips[i], highlights: found)
                        for (number, part) in parts.enumerated() {
                            let local = project.clips[i].localTime(atSource: EditorTime(seconds: part.start))
                            project.markers.append(EditorMarker(anchor: EditorAnchor(clipID: id, offset: local),
                                                                name: "Suggested \(number + 1): \(part.reason)", kind: .standard))
                        }
                    }
                    self.show("Marked \(parts.count) suggested moment\(parts.count == 1 ? "" : "s"). Suggestions come from picture and sound measured on this device.")
                }
            } catch {
                self.activity = nil
                self.activityProgress = nil
                if !(error is CancellationError) { self.show(PlainError.line("Couldn't read this video. It is unchanged; try again.", detail: error.localizedDescription), error: true) }
            }
        })
    }

    /// Measures loudness (BS.1770, on a mono mix) and sets each clip's gain towards -16 LUFS.
    func normalizeLoudness() {
        let clips = project.clips.filter { $0.playsOwnAudio }
        guard !clips.isEmpty else { show("No clip plays sound."); return }
        let resolver = self.resolver
        activity = "Measuring loudness"
        jobs.append(Task {
            var gains: [UUID: Double] = [:]
            var limited = 0
            var silent = 0
            for clip in clips {
                if Task.isCancelled { return }
                guard let asset = try? await resolver.asset(for: clip.media),
                      let measured = try? await EditorLoudness.measure(asset, range: clip.sourceRange) else { silent += 1; continue }
                let result = EditorLoudness.normalizeGain(measured: measured)
                gains[clip.id] = result.gain
                if result.limited { limited += 1 }
            }
            do {
                self.activity = nil
                self.edit("Normalize Loudness") { project in
                    for index in project.clips.indices {
                        if let gain = gains[project.clips[index].id] { project.clips[index].audio.normalizeGain = gain }
                    }
                }
                var line = "Loudness evened out towards \(Int(EditorLoudness.target)) LUFS (estimated on this device)."
                if limited > 0 { line += " \(limited) quiet clip\(limited == 1 ? " stays" : "s stay") at full volume: sound can't be raised above how it was recorded." }
                if silent > 0 { line += " \(silent) clip\(silent == 1 ? " has" : "s have") no measurable sound." }
                self.show(line, undo: true)
            }
        })
    }

    func makeCaptions(language: String) {
        let snapshot = project
        let resolver = self.resolver
        activity = "Listening on this device for captions"
        activityProgress = 0
        jobs.append(Task {
            do {
                let (captions, failedParts) = try await EditorCaptioner.captions(for: snapshot, languageIdentifier: language, resolver: resolver) { value in
                    Task { @MainActor in self.activityProgress = value }
                }
                do {
                    self.activity = nil
                    self.activityProgress = nil
                    self.edit("Make Captions") { project in
                        project.setCaptions(captions)
                        project.captions.localeIdentifier = language
                        project.captions.showInViewer = true
                    }
                    self.show(EditorCaptioner.madeLine(count: captions.count, failedParts: failedParts))
                }
            } catch {
                do {
                    self.activity = nil
                    self.activityProgress = nil
                    if !(error is CancellationError) { self.show(error.localizedDescription, error: true) }
                }
            }
        })
    }

    func cancelJobs() {
        for job in jobs { job.cancel() }
        jobs.removeAll()
        activity = nil
        activityProgress = nil
    }

    // MARK: Versions

    func saveVersion(_ name: String) {
        do {
            let version = try store.saveVersion(project, name: name.isEmpty ? "Version \(store.versions(of: project.id).count + 1)" : name)
            show("Saved \(version.name).")
        } catch {
            show(PlainError.line("Couldn't save the version. Your project is unchanged; try again.", detail: error.localizedDescription), error: true)
        }
    }

    func restoreVersion(_ version: EditorProjectVersion) {
        do {
            let restored = try store.loadVersion(version.id, of: project.id)
            edit("Restore Version") { $0 = restored }
            show("Restored \(version.name). Undo goes back.", undo: true)
        } catch {
            show(PlainError.line("Couldn't open that version. Your project is unchanged.", detail: error.localizedDescription), error: true)
        }
    }

    // MARK: Export

    func exportEstimate(_ settings: EditorExportSettings) -> (bytes: Int64, seconds: Double) {
        (settings.estimatedBytes(projectSize: project.settings.renderSize, projectRate: project.settings.frameRate, duration: duration),
         settings.estimatedSeconds(projectSize: project.settings.renderSize, projectRate: project.settings.frameRate, duration: duration))
    }

    func startExport(_ settings: EditorExportSettings, destination: EditorExportDestination) {
        guard duration.ticks > 0 else { return }
        pause()
        autosaver.schedule(project)
        autosaver.flush()
        var snapshot = project
        snapshot.settings.dynamicRange = settings.dynamicRange
        if let rate = settings.frameRate { snapshot.settings.frameRate = rate }
        let size = settings.size(project: project.settings.renderSize)
        let estimate = exportEstimate(settings).bytes
        let exporter = EditorExporter()
        self.exporter = exporter
        // The last export's file stays until this one is done (it may be the only copy of a video Photos refused),
        // also when its sheet was closed in between.
        let previousExport = lastExportFile
        exportState = .preparing
        let work = BackgroundWork(kind: .videoExport)
        // iOS ended the background time: the export stops, and says so (not "stopped" as if by the person).
        exportPausedBySystem = false
        work.onPause = { [weak self] in
            self?.exportPausedBySystem = true
            exporter.cancel()
        }
        work.begin(title: "Exporting \(snapshot.title)", subtitle: "Preparing")
        KeepAwake.begin(.videoExport)
        let resolver = self.resolver
        exportTask = Task {
            defer {
                Task { @MainActor in KeepAwake.end(.videoExport) }
            }
            do {
                EditorExportFiles.clear(keeping: previousExport)
                let options = EditorRenderOptions(captions: snapshot.captions.burnIn && !snapshot.captions.segments.isEmpty,
                                                  reversedAvailable: Set(snapshot.clips.filter(\.reversed).map(\.media)
                                                    .filter { EditorReversed.existing(for: $0) != nil }.map(\.cacheKey)))
                let plan = EditorRenderPlanner.plan(snapshot, options: options)
                let built = try await EditorCompositionBuilder.build(plan, provider: EditorAssetProvider(resolver: resolver, useProxies: false),
                                                                     preview: false, renderSize: size)
                if !built.warnings.isEmpty {
                    do { self.warnings = built.warnings }
                }
                let url = EditorExportFiles.newURL(title: snapshot.title)
                do { self.exportState = .running(0) }
                try await exporter.export(built, settings: settings, frameRate: snapshot.settings.frameRate, estimatedBytes: estimate, to: url) { value in
                    Task { @MainActor in
                        guard case .running = self.exportState else { return }
                        self.exportState = .running(value)
                        work.report(fraction: value, title: "Exporting \(Int(value * 100))%", subtitle: "\(Int(value * 100))%")
                    }
                }
                let line: String
                if destination == .photos {
                    do { self.exportState = .finishing("Adding to Photos and checking it") }
                    do {
                        line = try await EditorPhotosDelivery.add(url).line
                    } catch {
                        // The video was made: keep it reachable (Files and Share) instead of losing it.
                        guard let kept = Self.stateAfterPhotosRefused(error, url: url) else { throw error }
                        do {
                            work.finish(.failure)
                            self.exportFinished(kept)
                            EditorHaptics.error()
                        }
                        return
                    }
                } else {
                    line = "The video is ready. Choose where to save it in Files."
                }
                do {
                    work.finish(.success)
                    let missing = built.renderer.missingStillCount
                    let note = missing == 0 ? "" : " \(missing == 1 ? "1 photo" : "\(missing) photos") couldn\u{2019}t be read and \(missing == 1 ? "shows" : "show") as black. Open the project again and export again."
                    self.exportFinished(.done(url: url, line: line + note, destination: destination))
                    EditorHaptics.success()
                }
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                let stopped = (error as? EditorExportError) == .cancelled || error is CancellationError
                do {
                    if stopped && self.exportPausedBySystem {
                        work.finish(.paused, pauseCause: .systemEnded)
                        self.exportState = Self.stateAfterStop(bySystem: true)
                        EditorHaptics.error()
                    } else {
                        work.finish(stopped ? .cancelled : .failure)
                        self.exportState = stopped ? Self.stateAfterStop(bySystem: false) : .failed(message)
                        if !stopped { EditorHaptics.error() }
                    }
                }
            }
        }
    }

    /// An export that stopped: by the person, or because iOS ended its time after the app left the screen.
    nonisolated static func stateAfterStop(bySystem: Bool) -> EditorExportState {
        bySystem ? .failed("iOS stopped the export after you left the app. Nothing was saved. Tap Export to start again.")
                 : .failed(EditorExportError.cancelled.localizedDescription)
    }

    /// Photos refused a finished export: the file is offered for Files and Share, saying why.
    /// Nil for any other error.
    nonisolated static func stateAfterPhotosRefused(_ error: Error, url: URL) -> EditorExportState? {
        guard let exportError = error as? EditorExportError, case .photos = exportError else { return nil }
        let reason = exportError.errorDescription ?? "The video was made but not added to Photos."
        return .done(url: url, line: reason + " You can save it to Files or share it.", destination: .files)
    }

    /// Shows a finished export (its file is then kept until a later export is done).
    func exportFinished(_ state: EditorExportState) {
        exportState = state
    }

    func cancelExport() {
        exporter?.cancel()
        exportTask?.cancel()
    }

    func resetExport() {
        if case .running = exportState { return }
        exportState = .idle
    }
}
