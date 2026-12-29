import Foundation
import UIKit
import Photos

// Wires the diagnostics together at launch: decides how the previous run
// ended (LastRunMarker), writes that into the import log, starts this run's marker and keeps it current on
// each change of scene, memory warning and every 30 s (the freeze watchdog). Everything stays on the device.

@MainActor
enum AppDiagnostics {
    private static var started = false
    private static var observers: [NSObjectProtocol] = []

    /// Call once from the app's init, before RunBreadcrumbStore.reportPreviousRun (it reads the open
    /// breadcrumbs of the previous run).
    static func launch(log: @escaping (String) -> Void = { ImportLog.shared.append($0) }) {
        guard !started else { return }
        started = true
        // Screenshot mode leaves no marker behind (and reads none).
        guard !SampleMode.isActive else { return }
        let now = Date()
        let store = LastRunMarkerStore.shared
        let previous = store.loadPrevious()
        let openJobs = RunBreadcrumbStore.shared.loadAll().values.filter(\.phase.isOpen).map(\.kind)
        let facts = LaunchFacts(appVersion: appVersion, osVersion: UIDevice.current.systemVersion,
                                bootTime: bootTime(), now: now)
        if let exit = PreviousExitDecision.decide(previous: previous, openJobs: openJobs, facts: facts) {
            store.record(exit)
            log(exit.line)
        }
        // Where a photo analysis that never finished had got to (before any analysis of this run starts).
        AnalysisTrail.reportAtLaunch(log: log)
        store.begin(LastRunMarker(launchedAt: now, updatedAt: now, appVersion: facts.appVersion, osVersion: facts.osVersion,
                                  bootTime: facts.bootTime, scene: .launching,
                                  availableMemoryMB: AnalysisLoad.availableMemoryMB().map { Int($0.rounded()) },
                                  thermal: thermalName(ProcessInfo.processInfo.thermalState),
                                  lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled))
        observe()
        let watchdog = FreezeWatchdog.shared
        watchdog.onRefresh = {
            DispatchQueue.main.async { AppDiagnostics.refresh() }
        }
        watchdog.onRecovered = { seconds in
            DispatchQueue.main.async {
                let jobs = PreviousExitDecision.jobPhrase(runningKinds())
                log("The screen did not respond for \(seconds) s" + (jobs.map { " while \($0) was running" } ?? "") + ".")
            }
        }
        watchdog.start()
    }

    /// A background task launched (or woke) the app: the marker says so, so a launch that never finished starting
    /// is reported as a background one, with the task's name ("overnight analysis").
    nonisolated static func noteBackgroundTask(_ name: String) {
        LastRunMarkerStore.shared.update { marker in
            if marker.scene == .launching { marker.launchedInBackground = true }
            if marker.launchTask == nil { marker.launchTask = name }
        }
    }

    /// Updates the marker with what is running now; `scene` when it changed.
    static func refresh(scene: AppScene? = nil, change: ((inout LastRunMarker) -> Void)? = nil) {
        let running = runningKinds()
        let screen = ShortcutCenter.shared.current.first?.title
        let memory = AnalysisLoad.availableMemoryMB().map { Int($0.rounded()) }
        let thermal = thermalName(ProcessInfo.processInfo.thermalState)
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        // First seen while still launching: in front or not.
        let launchedInBackground = UIApplication.shared.applicationState == .background
        LastRunMarkerStore.shared.update { marker in
            if let scene { marker.scene = scene }
            marker.updatedAt = Date()
            marker.running = running
            marker.screen = screen
            marker.availableMemoryMB = memory
            marker.thermal = thermal
            marker.lowPower = lowPower
            if let mapped = AddressSpaceGate.shared.lastSnapshot?.mappedMB { marker.mappedMB = mapped }
            // First seen while still launching: in front or not (read on the main thread only).
            if marker.launchedInBackground == nil, marker.scene == .launching {
                marker.launchedInBackground = launchedInBackground
            }
            change?(&marker)
        }
    }

    /// Long jobs with an open breadcrumb, plus "editor" while an editor is in front.
    static func runningKinds() -> [String] {
        var kinds = Set(RunBreadcrumbStore.shared.loadAll().values.filter(\.phase.isOpen).map(\.kind))
        let editors: Set<ShortcutContext> = [.photoEditor, .crop, .videoEditor, .storyEditor]
        if ShortcutCenter.shared.current.contains(where: editors.contains) { kinds.insert("editor") }
        return kinds.sorted()
    }

    private static func observe() {
        let center = NotificationCenter.default
        func on(_ name: Notification.Name, _ action: @escaping @MainActor () -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { action() }
            })
        }
        on(UIApplication.didBecomeActiveNotification) {
            FreezeWatchdog.shared.setOnScreen(true)
            refresh(scene: .active)
        }
        on(UIApplication.willResignActiveNotification) {
            refresh(scene: .inactive)
        }
        on(UIApplication.didEnterBackgroundNotification) {
            FreezeWatchdog.shared.setOnScreen(false)
            refresh(scene: .background)
        }
        on(UIApplication.willEnterForegroundNotification) {
            refresh(scene: .inactive)
        }
        on(UIApplication.willTerminateNotification) {
            refresh { $0.endedNormally = true }
        }
        on(UIApplication.didReceiveMemoryWarningNotification) {
            refresh { $0.lastMemoryWarning = Date() }
        }
        on(ProcessInfo.thermalStateDidChangeNotification) { refresh() }
        on(Notification.Name.NSProcessInfoPowerStateDidChange) { refresh() }
        // A screenshot of state right after launch, once the first scene decided where the app is.
        DispatchQueue.main.async {
            switch UIApplication.shared.applicationState {
            case .active: refresh(scene: .active)
            case .background:
                FreezeWatchdog.shared.setOnScreen(false)
                refresh(scene: .background)
            default: refresh()
            }
        }
    }

    // MARK: Facts

    static var appVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }

    static func thermalName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    /// When the device last started (kern.boottime), or nil.
    nonisolated static func bootTime() -> Date? {
        var time = timeval()
        var size = MemoryLayout<timeval>.stride
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &time, &size, nil, 0) == 0, time.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000)
    }

    static func deviceFacts() -> DiagnosticsDeviceFacts {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let free = (try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
        return DiagnosticsDeviceFacts(modelIdentifier: DiagnosticsInfo.deviceModelIdentifier,
                                      osVersion: UIDevice.current.systemVersion,
                                      appVersion: appVersion,
                                      freeDiskBytes: free,
                                      physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory,
                                      availableMemoryMB: AnalysisLoad.availableMemoryMB().map { Int($0.rounded()) },
                                      thermal: thermalName(ProcessInfo.processInfo.thermalState),
                                      lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }

    /// Names on this device that the shared file must not contain. The device's own name and the Wi-Fi
    /// names are read here; the journals and albums off the main thread.
    static func redactionContext() async -> RedactionContext {
        let name = UIDevice.current.name
        // Since iOS 16 the name is the generic "iPhone" or "iPad" unless the app has a special entitlement.
        let deviceNames = name != UIDevice.current.model ? [name] : []
        let wifiNames = CameraModel.allCases.compactMap { camera in
            UserDefaults.standard.string(forKey: CameraQRScannerSheet.storageKey(camera)).flatMap { CameraQRCode.parse($0)?.ssid }
        }
        return await Task.detached(priority: .userInitiated) {
            var context = AppDiagnostics.storedNamesContext()
            context.deviceNames = deviceNames
            context.wifiNames = wifiNames
            return context
        }.value
    }

    /// The most album titles read: each is a name to look for in every line.
    nonisolated static let maxAlbumNames = 500

    /// Card and album names: reads every import journal and the Photos albums, so never on the main
    /// thread (it froze the App Endings screen for seconds with hundreds of albums).
    nonisolated static func storedNamesContext() -> RedactionContext {
        var context = RedactionContext()
        context.cardNames = ImportJournal.shared.loadAll().map(\.header.sourceName)
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .authorized || status == .limited {
            let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
            var titles: [String] = []
            albums.enumerateObjects { collection, index, stop in
                if let title = collection.localizedTitle { titles.append(title) }
                if index + 1 >= maxAlbumNames { stop.pointee = true }
            }
            context.albumNames = titles
        }
        return context
    }

    /// Writes the shared file to a temporary folder and returns its address (nil when it could not be
    /// written). The text is built off the main thread.
    static func makeExportFile() async -> URL? {
        let facts = deviceFacts()
        let context = await redactionContext()
        let cullLog = CullLogCenter.tabSession?.log ?? []
        let now = Date()
        return await Task.detached(priority: .userInitiated) { () -> URL? in
            let text = DiagnosticsExport.text(facts: facts, sharedAt: now, endings: LastRunMarkerStore.shared.endings(),
                                              importLog: ImportLog.shared.lines(limit: DiagnosticsExport.maxLogLines),
                                              cullLog: cullLog, context: context)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DiagnosticsExport", isDirectory: true)
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(DiagnosticsExport.fileName(at: now))
            do {
                try Data(text.utf8).write(to: url, options: .atomic)
                return url
            } catch {
                return nil
            }
        }.value
    }
}
