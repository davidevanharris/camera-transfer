import SwiftUI

@main
struct CameraTransferApp: App {
    /// Home Screen quick actions (UI/Shell).
    @UIApplicationDelegateAdaptor(ShellAppDelegate.self) private var shellDelegate

    init() {
        InstrumentTheme.applyUIKitAppearance()
        // Lock Screen activities no live work drives are removed now and each time the app returns.
        LiveActivityHub.reconcileAtLaunchAndForeground()
        // How the previous run ended (crash, freeze, closed by iOS), then this run's marker (Core/Diagnostics).
        // Before the breadcrumb report: it reads the previous run's open jobs.
        AppDiagnostics.launch()
        // What happened to the last long job, in the import log (ended by iOS, crashed, or fine).
        RunBreadcrumbStore.shared.reportPreviousRun { ImportLog.shared.append($0) }
        // Screenshot mode only (launch argument -SampleScreen): sample settings before anything reads them.
        SampleData.prepareDefaults()
        // First launch of a new install? Decided before any default is generated.
        WelcomeGate.prepare()
        // Files still held for Undo belong to deletions confirmed before the app last ended. Removed off
        // the main thread (several GB of video can take a while); holds made from now on are this run's.
        let launched = Date()
        Task.detached(priority: .utility) { HeldDeletion.purgeLeftovers(madeBefore: launched) }
        // Temporary files of saves, shares, renders and model preparation an earlier run never finished.
        Task.detached(priority: .utility) {
            let report = TemporaryFileSweeper.sweep(madeBefore: launched)
            if report.removedItems > 0 {
                ImportLog.shared.append("Removed \(report.removedItems) temporary items an earlier run left (\(ByteCountFormatter.string(fromByteCount: report.removedBytes, countStyle: .file)))")
            }
        }
        // Unfinished video exports of an earlier run (the app ended during an export); finished ones stay.
        EditorExportFiles.removeLeftoverPartials()
        AppDefaults.registerAndPrepare()
        // Overnight analysis (Cull and Best Photos): iOS requires the task to be registered before launch ends.
        NightAnalysis.registerAtLaunch()
        // Library Analysis continues in the background (Library Tools): registered before launch ends too.
        LibraryAnalysisBackground.registerAtLaunch()
        AutoTransferSettings.register()
        // Results sync: every Keep / Reject mark gets its time (for merging with another device), and the
        // optional sync starts when it is on (off by default). Not in screenshot mode.
        if !SampleMode.isActive {
            ResultsDecisionLedger.shared.observe(.shared)
            ResultsSyncCoordinator.shared.start()
            // Photos of culls waiting for review are made ready offline while the app is open (when allowed).
            OfflineReviewPreparer.shared.startWatching()
        }
        _ = PhoneBatteryMonitor.shared
        // Recreate the Bluetooth central at launch only if a Ricoh was paired before, so that
        // CoreBluetooth state restoration works and new users are not asked for Bluetooth up front.
        if RicohBLE.shared.rememberedID != nil {
            RicohBLE.shared.activate()
        }
        // Make sure the camera folders exist so they show up in the Files app straight away.
        for camera in CameraModel.allCases {
            LibraryStore.shared.folder(for: camera)
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let screen = SampleMode.screen {
                    SampleScreenHost(screen: screen)
                } else {
                    RootView()
                }
            }
            // Instrument look: dark only, one amber accent, whatever the system appearance.
            .preferredColorScheme(InstrumentTheme.colorScheme)
            .tint(Color.dsAccent)
        }
        .commands { ShellCommands() }
    }
}
