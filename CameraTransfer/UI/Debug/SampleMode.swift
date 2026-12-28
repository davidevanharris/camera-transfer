import SwiftUI
import UIKit
import ImageIO
import UniformTypeIdentifiers

// Screenshot mode: renders one screen with made-up sample data. Inert unless the app is launched
// with `-SampleScreen <name>` (only the screenshots workflow does that). Every value below is
// invented: placeholder camera names, generated gradient images, documentation-range addresses.

/// The screens the screenshots workflow captures.
enum SampleScreen: String, CaseIterable {
    case cameras
    case ricoh
    case om3
    case dji
    case sony
    case manualJoin = "manual-join"
    case autoTransfer = "auto-transfer"
    case importer = "import"
    case importEmpty = "import-empty"
    case importScan = "import-scan"
    case importOptions = "import-options"
    /// An import running: compact progress pinned, details in the one scrolling screen.
    case importRunning = "import-running"
    /// A resumed import that added nothing (the card did not show the files still to do).
    case importNothingAdded = "import-nothing-added"
    /// The open card has an unfinished import.
    case importUnfinished = "import-unfinished"
    /// The card is connected but could not be read.
    case importUnreadable = "import-unreadable"
    /// The start sheet over the Import root (a checked card with new photos).
    case importStart = "import-start"
    /// Step 2: every original is off the card, Photos is finishing.
    case importStep2 = "import-step2"
    case importPaused = "import-paused"
    case importStopped = "import-stopped"
    case importDone = "import-done"
    /// Done with a long album name, RAW + JPEG pairs and one video, while wildlife is identified in Cull
    /// (the activity pill must not cover Done).
    case importDoneBusy = "import-done-busy"
    /// Import done after Delete from Card, with 3 files left on the card (pass 4).
    case importDeleted = "import-deleted"
    case library
    case rawPairing = "raw-pairing"
    case cull
    case cullBursts = "cull-bursts"
    case cullReview = "cull-review"
    /// The full review on a phone (the "Inspect" choice), as the owner used it.
    case cullInspect = "cull-inspect"
    case cullBest = "cull-best"
    /// Best Photos' day list with several days ticked and every state: waiting, running, done (with and without
    /// a "new photos" note), stopped and failed. Synthetic days; nothing is read from Photos or saved.
    case cullBestDays = "cull-best-days"
    /// The Cull full-screen viewer: one photo, and Compare 2 zoomed in (linked zoom).
    case cullFull = "cull-full"
    case cullFullCompare = "cull-full-compare"
    /// Burst Review inside a fixed-size box (`-SampleBoxSize 1000x690`, default 1000 x 690; `-SampleBoxAspect 4x3`
    /// for 4:3 photos, else 3:2), scaled down to fit the screen: what a landscape iPad column shows, on a portrait
    /// simulator (UI/Debug/SampleReviewBox.swift).
    case cullReviewBox = "cull-review-box"
    /// Debug: the camera's own subject and eye boxes read from a synthetic OM SYSTEM file and drawn on a generated
    /// picture, in two orientations (UI/Debug/CameraSubjectBoxSamples.swift).
    case cameraSubjectBox = "camera-subject-box"
    case settings
    case privacy
    case diagnostics
    /// The photo editor on a generated photo: light tools, masks, crop (see PhotoEditorSampleHost).
    case photoEditor = "photo-editor"
    case photoEditorMasks = "photo-editor-masks"
    case photoEditorCrop = "photo-editor-crop"
    /// The editor's Save sheet with the 10-bit explanation open.
    case photoEditorSaveInfo = "photo-editor-save-info"
    // App shell (UI/Shell/ShellSamples.swift).
    case welcome
    case activityPill = "activity-pill"
    case historyTimeline = "history-timeline"
    case settingsSearch = "settings-search"
    case whatsNew = "whats-new"
    case undoBanner = "undo-banner"
    /// The video editor with a generated sample project.
    case videoEditor = "video-editor"

    // QA sweep: every other screen, sheet and state (sample data only).
    // Import results and states (UI/Import/ImportSamples.swift).
    case importNeedsReconnect = "import-needs-reconnect"
    case importStorage = "import-storage"
    case importPhotosAccess = "import-photos-access"
    case importPartlyDone = "import-partly-done"
    case importDifferentCard = "import-different-card"
    case importNothingNew = "import-nothing-new"
    // Import sheets and pushed screens.
    case importCardStatus = "import-card-status"
    case importCheckFormat = "import-check-format"
    case importBackup = "import-backup"
    case importAdjustTime = "import-adjust-time"
    case importMatchLocations = "import-match-locations"
    case importFilter = "import-filter"
    case importRename = "import-rename"
    case importPreview = "import-preview"
    case importReport = "import-report"
    case importNoCard = "import-no-card"
    // Cull sheets (UI/Culling/CullSamples.swift).
    case cullFinish = "cull-finish"
    /// Finish after an action: the result, with Learn's outing recap under it.
    case cullFinishDone = "cull-finish-done"
    case cullLastLook = "cull-last-look"
    case cullBurstVideo = "cull-burst-video"
    /// Make Live Photo: the suggested key photo, waiting for "Use This Photo".
    case cullLivePhoto = "cull-live-photo"
    case cullFamilyPicks = "cull-family-picks"
    case cullSharedAlbum = "cull-shared-album"
    case cullTuning = "cull-tuning"
    case cullShortcuts = "cull-shortcuts"
    // Collections and sharing (UI/Collections/CollectionsSamples.swift).
    case bestPhotos = "best-photos"
    case printPicks = "print-picks"
    case wildlifeLog = "wildlife-log"
    case shareFlow = "share-flow"
    case shareReview = "share-review"
    case captionDrafts = "caption-drafts"
    // Story Edit (UI/Story/StorySamples.swift).
    case storyHome = "story-home"
    case storyIntro = "story-intro"
    case storyTranscribing = "story-transcribing"
    case storyEditor = "story-editor"
    case storyRefine = "story-refine"
    case storyVersions = "story-versions"
    case storySave = "story-save"
    /// The Save sheet after the video is saved (pass 4).
    case storySaved = "story-saved"
    case storySearch = "story-search"
    // Library Tools (UI/LibraryTools/LibraryToolsSamples.swift).
    case libraryTools = "library-tools"
    case librarySimilar = "library-similar"
    case libraryCheck = "library-check"
    case librarySubjects = "library-subjects"
    /// Favorites Not in an Album on a synthetic library (no Photos access needed).
    case libraryFavoritesAlbum = "library-favorites-album"
    /// Settings › Share Results Between Devices with the sync switch shown (UI/Sync/ResultsSyncSamples.swift).
    case resultsSync = "results-sync"
    /// The same page after a results file from another device was opened.
    case resultsSyncImported = "results-sync-imported"
    /// Library Analysis on a synthetic library (UI/LibraryAnalysis/LibraryAnalysisSamples.swift).
    case libraryAnalysis = "library-analysis"
    case libraryAnalysisRunning = "library-analysis-running"
    case libraryAnalysisEmpty = "library-analysis-empty"
    case libraryAnalysisCameras = "library-analysis-cameras"
    case libraryAnalysisFavorites = "library-analysis-favorites"
    case libraryAnalysisSlides = "library-analysis-slides"
    /// Fix Times and Add Locations on a synthetic trip (UI/Travel/TravelTimesSamples.swift).
    case travelTimes = "travel-times"
    case travelTimesPreview = "travel-times-preview"
    /// The preview scrolled to its examples, and one camera's clock page.
    case travelTimesExamples = "travel-times-examples"
    case cameraClock = "camera-clock"
    // App shell extras (UI/Shell/ShellSamples.swift).
    case welcome2 = "welcome-2"
    case welcome3 = "welcome-3"
    case shortcuts
    /// Keyboard Shortcuts with the photo editor in front (its keys first).
    case shortcutsEditor = "shortcuts-editor"
    case activityList = "activity-list"
    case historyDetail = "history-detail"
    // Settings pages.
    case settingsPhotoSafety = "settings-photo-safety"
    case settingsPhotosAccess = "settings-photos-access"
    case settingsRawPairing = "settings-raw-pairing"
    case settingsCulling = "settings-culling"
    case settingsSony = "settings-sony"
    case settingsDownloadHistory = "settings-download-history"
    case settingsFirmware = "settings-firmware"
    case settingsCameras = "settings-cameras"
    case settingsAdvanced = "settings-advanced"
    case settingsOffline = "settings-offline"
    case settingsAutoTransfer = "settings-auto-transfer"

    // UI fixes: states the first QA sweep could not render (UI/Debug/UIFixSamples.swift).
    case activityPillNeedsYou = "activity-pill-needs-you"
    case activityPillPaused = "activity-pill-paused"
    case activityPillDone = "activity-pill-done"
    /// The video editor with an inspector page (or Export) open.
    case videoEditorSpeed = "video-editor-speed"
    case videoEditorColor = "video-editor-color"
    case videoEditorPicture = "video-editor-picture"
    case videoEditorProject = "video-editor-project"
    case videoEditorExport = "video-editor-export"
    /// Photos-backed screens on a synthetic simulator library (generated images), in Full library mode.
    case bestPhotosFull = "best-photos-full"
    case printPicksFull = "print-picks-full"
    case libraryToolsFull = "library-tools-full"
    case librarySimilarFull = "library-similar-full"
    case importAdjustTimeFull = "import-adjust-time-full"
    case importMatchLocationsFull = "import-match-locations-full"

    // Screens added later (sample data only; UI/Debug/PolishSamples.swift).
    /// The activity pill with a running import (Pause and More) and a paused one (Resume and More).
    case activityPillImportRunning = "activity-pill-import-running"
    case activityPillImportPaused = "activity-pill-import-paused"
    /// A History entry with a capture-time change and a location change, each with Undo This Change.
    case historyEntryChanges = "history-entry-changes"
    /// History with the note that some entries could not be read.
    case historyUnreadableNote = "history-unreadable-note"
    /// The Import grid with its Rejected Earlier section, and the start sheet with Import Rejected Too.
    case importRejectedEarlier = "import-rejected-earlier"
    case importStartRejected = "import-start-rejected"
    /// The start sheet when not one photo fits on the device (Select Photos… is the main button).
    case importStartNoRoom = "import-start-no-room"
    /// The start sheet when only some photos fit.
    case importStartSomeRoom = "import-start-some-room"
    /// The Cull burst list filtered to Reviewed earlier.
    case cullReviewedEarlier = "cull-reviewed-earlier"
    /// The Cull burst list grouped by species, and the Show chooser with Group by species (UI/Debug/SpeciesOrderSamples.swift).
    case cullSpeciesGroups = "cull-species-groups"
    case cullSpeciesChooser = "cull-species-chooser"
    // Rows, notes and headers added late (UI/Debug/LateChangeSamples.swift).
    /// The Import root with three unfinished imports whose card is away, each with its "..." menu; the
    /// second scrolled to the end of the list.
    case importInProgressAway = "import-in-progress-away"
    case importInProgressAwayEnd = "import-in-progress-away-end"
    /// Recent Imports with Needs You rows (next-step line) and Done rows.
    case importRecentNeedsYou = "import-recent-needs-you"
    /// The report of an import that stopped, with its "What happened" note.
    case importReportWhatHappened = "import-report-what-happened"
    /// The Cull burst list header: checking the saved analysis, analyzing the rest, failures with a retry.
    case cullCheckingSaved = "cull-checking-saved"
    case cullAnalyzingLeft = "cull-analyzing-left"
    case cullFailuresRetry = "cull-failures-retry"
    /// The Cull burst list at its widest content: analysis running with saved results, bursts reviewed
    /// earlier, four cameras with long names and four-digit counts (a check that nothing runs off the screen).
    case cullOverflowCheck = "cull-overflow-check"
    /// The same, turned to landscape and back to portrait a few seconds after it opens (the bar was once held
    /// at its landscape width afterwards, the list cut off on both sides).
    case cullOverflowRotated = "cull-overflow-rotated"
    /// The Wildlife Log while reading photos, and with no photos in the dates.
    case wildlifeReading = "wildlife-reading"
    case wildlifeNone = "wildlife-none"
    /// The Wildlife Log with species named (and one named by you), and with identification off (Identify Species).
    case wildlifeSpecies = "wildlife-species"
    case wildlifeIdentify = "wildlife-identify"
    // Learn (UI/Learn/LearnSamples.swift): made-up profile and a generated manual.
    case learn
    case learnTip = "learn-tip"
    case learnSkills = "learn-skills"
    case learnProfile = "learn-profile"
    case learnSharpSpeeds = "learn-sharp-speeds"
    case learnReader = "learn-reader"
    case learnEmpty = "learn-empty"
    case learnQuiz = "learn-quiz"
    case learnFocus = "learn-focus"
    case learnProgress = "learn-progress"
    case learnRecap = "learn-recap"
    // Camera Guides (UI/Learn/Guides/CameraGuideSamples.swift): the bundled guides, nothing saved.
    case guides
    case guide
    case guideSetup = "guide-setup"
    case guideFlow = "guide-flow"
    case guideSearch = "guide-search"
    case guideSources = "guide-sources"
    // Lessons (UI/Learn/Lessons/LearnLessonSamples.swift): the bundled lessons, progress in a temp folder.
    case lessons, lesson
    case lessonDrill = "lesson-drill"
    case lessonSearch = "lesson-search"
    /// The Camera Manuals screen (UI/Learn/Manuals/LearnManualSamples.swift): a made-up manual in a temp folder.
    case learnManuals = "learn-manuals"
    /// Photo Coach (UI/Learn/Coach/PhotoCoachSamples.swift): the card for a made-up photo, and Your Photography.
    case photoCoach = "photo-coach"
    case learnPhotography = "learn-photography"
    /// Cull's Continue Reviewing list (synthetic culls in every state) and the overnight analysis setting.
    case cullContinue = "cull-continue"
    // Today and Trips (UI/Trips/TripsSamples.swift): synthetic counts and days, nothing read or saved.
    /// The Today page with everything waiting, and with nothing to do (no camera connected).
    case today
    case todayEmpty = "today-empty"
    /// The Today page of `today`, scrolled to its end (Learn tip and Trips).
    case todayScrolled = "today-scrolled"
    /// Trips, and one day of a trip.
    case trips
    case tripDay = "trip-day"
    /// Cull Settings › Subject detector in its three states, one choice not in the build (UI/Debug/DetectorSwitchSamples.swift).
    case detectorSwitch = "detector-switch"
    /// Photos Near This One on made-up items: the grid with Favorites, a burst and videos, and one photo
    /// open full screen (UI/Culling/NearbyPhotosSamples.swift).
    case nearbyPhotos = "nearby-photos"
    case nearbyViewer = "nearby-viewer"
    /// Home (UI/Shell/HomeSamples.swift): the dashboard with an import, analysis and culls waiting, with
    /// nothing going on, and with Cull's "i" open.
    case home
    case homeEmpty = "home-empty"
    case homeInfo = "home-info"
    case homeScrolled = "home-scrolled"
    /// Settings › Logs and Troubleshooting › Crashes and App Endings with made-up endings (UI/DiagnosticsReportView.swift).
    case diagnosticsReport = "diagnostics-report"
}

enum SampleMode {
    static let argument = "-SampleScreen"

    /// The requested screen, or nil in normal use. Always nil on a real device: sample mode overwrites
    /// settings and can write generated photos into Photos, so it runs only in the simulator.
    static let screen: SampleScreen? = requestedScreen(in: ProcessInfo.processInfo.arguments)

    /// Whether this build may run sample mode at all (the simulator only).
    static var isAllowed: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    /// The screen `arguments` ask for, or nil when they ask for none or sample mode is not allowed here.
    static func requestedScreen(in arguments: [String], allowed: Bool = isAllowed) -> SampleScreen? {
        guard allowed else { return nil }
        guard let index = arguments.firstIndex(of: argument), index + 1 < arguments.count else { return nil }
        return SampleScreen(rawValue: arguments[index + 1])
    }

    static var isActive: Bool { screen != nil }

    /// `-SampleLandscape YES`: turn the window to landscape.
    static var landscape: Bool { UserDefaults.standard.bool(forKey: "SampleLandscape") }

    /// `-SampleLandscape NO` given explicitly: turn the window back to portrait (the iPad portrait captures).
    static var portrait: Bool {
        UserDefaults.standard.object(forKey: "SampleLandscape") != nil && !landscape
    }

    /// `-SampleTextSize AX3` (names as in `ControlLayout.sizeNames`): the text size to render with, on
    /// top of the simulator's own setting.
    static var textSize: DynamicTypeSize? {
        guard let name = UserDefaults.standard.string(forKey: "SampleTextSize"),
              let index = ControlLayout.sizeNames.firstIndex(of: name) else { return nil }
        let sizes: [DynamicTypeSize] = [.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge,
                                        .accessibility1, .accessibility2, .accessibility3, .accessibility4, .accessibility5]
        return sizes[index]
    }

    /// `-SampleBoldText YES`: render with Bold Text.
    static var boldText: Bool { UserDefaults.standard.bool(forKey: "SampleBoldText") }
}

/// Sample data for screenshot mode.
@MainActor
enum SampleData {
    static let ricohBluetoothName = "GR_A1B2C3"
    static let djiBluetoothName = "OA6_D4E5F6"

    /// Addresses shown on the Sony screen instead of the machine's real ones.
    static let ftpAddresses = [
        LocalAddress(interface: "bridge100", address: "172.20.10.1"),
        LocalAddress(interface: "en0", address: "192.168.1.20")
    ]

    /// Runs before any singleton reads its settings (called first in the app's init).
    static func prepareDefaults() {
        guard let screen = SampleMode.screen else { return }
        let defaults = UserDefaults.standard
        // No remembered Bluetooth identifiers: nothing may start Bluetooth in screenshot mode.
        defaults.removeObject(forKey: "ricohBLEPeripheralID")
        defaults.removeObject(forKey: "djiBLEPeripheralID")
        defaults.set(ricohBluetoothName, forKey: "ricohBLEPeripheralName")
        defaults.set(djiBluetoothName, forKey: "djiBLEPeripheralName")
        defaults.set(screen == .autoTransfer ? AutoTransferMode.standard.rawValue : AutoTransferMode.manual.rawValue,
                     forKey: AutoTransferSettings.modeKey)
        // Secrets live in an in-memory store here: screenshot mode never reads or replaces the Keychain's.
        SecretStore.shared = .inMemory([SettingsKey.ftpPassword: "sample-pass"])
        // Screens show what a new user gets: Wi-Fi downloads go to Photos.
        defaults.set(true, forKey: SettingsKey.exportAfterDownload)
        defaults.set(true, forKey: WirelessDestination.chosenKey)
        defaults.set(screen == .cullInspect, forKey: "cullInspectOnPhone")
        // Photos-backed "-full" scenes run in Full library mode on the synthetic library; every other
        // scene in the default "Add only" mode (the setting persists between launches).
        if UIFixSamples.usesSampleLibrary(screen) {
            defaults.set(PhotoAccessMode.fullLibrary.rawValue, forKey: SettingsKey.photoAccessMode)
        } else {
            defaults.removeObject(forKey: SettingsKey.photoAccessMode)
        }
        // Story Edit's list (story-home) comes after the intro; story-intro shows the intro itself.
        defaults.set(screen != .storyIntro, forKey: "storyIntroSeen")
        defaults.removeObject(forKey: SettingsKey.importFolderBookmark)
        defaults.removeObject(forKey: SettingsKey.rawPairingFolderBookmark)
        for camera in CameraModel.allCases {
            defaults.removeObject(forKey: "lastCameraQRPayload.\(camera.rawValue)")
        }
        let opened: CameraModel?
        switch screen {
        case .ricoh, .autoTransfer: opened = .ricoh
        case .om3, .manualJoin: opened = .olympus
        case .dji: opened = .djiAction6
        case .sony: opened = .sony
        default: opened = nil
        }
        defaults.set(opened?.rawValue ?? "", forKey: SettingsKey.lastOpenedCamera)
    }

    /// The app model filled with sample state for `screen`.
    static func makeApp(for screen: SampleScreen) -> AppModel {
        let app = AppModel()
        seedBatteries()
        // import-empty is the true first run: no camera connected, no receiver, nothing imported.
        let firstRun = screen == .importEmpty || screen == .todayEmpty || screen == .homeEmpty
        if !firstRun, let ricoh = app.browsers[.ricoh] {
            ricoh.connection = .connected("GR IV")
            let photos = samplePhotos(count: 30)
            ricoh.photos = photos
            ricoh.downloadedIDs = Set(photos.suffix(12).map(\.id))
            for (index, photo) in photos.enumerated() {
                ricoh.thumbnails.prime(SampleImages.image(index: index, size: CGSize(width: 320, height: 214)), for: photo)
            }
        }
        if screen == .manualJoin, let om3 = app.browsers[.olympus] {
            om3.connection = .needsManualJoin(ssid: "OM-3-P-A1B2C3", passphrase: "12345678",
                                              reason: "iOS could not join the camera's network automatically.")
        }
        let ftp = app.ftpController
        if !firstRun {
            ftp.wantsRunning = true
            ftp.isRunning = true
            ftp.connectedClients = 1
            ftp.receivedCount = 12
            ftp.receivedBytes = 12 * 9_800_000
            let now = Date()
            var entries: [FTPLogEntry] = []
            for index in 0..<5 {
                let date = now.addingTimeInterval(TimeInterval(-40 * index))
                let number = 4210 - index
                let text = index == 4 ? "Camera connected." : "Received DSC0\(number).JPG (9.8 MB)"
                entries.append(FTPLogEntry(date: date, text: text, isFile: index != 4))
            }
            ftp.log = entries
        }
        // Every screen below opened on Import before Home was added; Home's own screens choose Home.
        app.selectedTab = .importer
        switch screen {
        case .cameras:
            app.selectedTab = .importer
            app.importRoute = nil
        case .ricoh, .autoTransfer:
            app.selectedTab = .importer
            app.importRoute = .camera(.ricoh)
        case .om3, .manualJoin:
            app.selectedTab = .importer
            app.importRoute = .camera(.olympus)
        case .dji:
            app.selectedTab = .importer
            app.importRoute = .camera(.djiAction6)
        case .sony:
            app.selectedTab = .importer
            app.importRoute = .camera(.sony)
        case .importer:
            app.selectedTab = .importer
            if let folder = try? writeSampleCard() {
                app.importer.folderPicked(.success(folder))
                app.importRoute = app.importer.currentSourceID.map(ImportRoute.source)
            }
        case .importEmpty:
            app.selectedTab = .importer
        case .importScan:
            app.selectedTab = .importer
            app.importer.extraProviders = [SampleImportedProvider()]
            app.importer.useExtraSource(SampleScanSource())
            app.importRoute = app.importer.currentSourceID.map(ImportRoute.source)
        case .importStart, .importOptions, .importStartNoRoom, .importStartSomeRoom:
            app.selectedTab = .importer
            // Invented free space, so the sheet does not depend on the Mac's disk: plenty, about a third
            // of what the sample card needs, or less than the import's working space.
            ImportSpace.sampleAvailableBytes = screen == .importStartNoRoom ? 2_000_000
                : (screen == .importStartSomeRoom ? 780_000_000 : 64_000_000_000)
            app.importer.extraProviders = [SampleImportedProvider()]
            app.importer.useExtraSource(SampleScanSource(mode: .complete))
            app.importRoute = nil
        case .importRunning, .importNothingAdded, .importUnfinished, .importUnreadable, .importStep2, .importPaused,
             .importStopped, .importDone, .importDoneBusy, .importDeleted, .importNeedsReconnect, .importStorage, .importPhotosAccess, .importPartlyDone,
             .importDifferentCard, .importNothingNew:
            app.selectedTab = .importer
            app.importer.extraProviders = [SampleImportedProvider()]
            let mode: SampleScanSource.Mode = screen == .importUnreadable ? .fails : (screen == .importNothingAdded ? .empty : .complete)
            app.importer.useExtraSource(SampleScanSource(mode: mode))
            app.importRoute = app.importer.currentSourceID.map(ImportRoute.source)
            let importer = app.importer
            Task { @MainActor in
                // Once the sample card is read.
                for _ in 0..<40 where importer.isScanning {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                applySampleImportState(screen, to: importer)
            }
        case .library, .rawPairing:
            app.selectedTab = .onDevice
            writeSampleLibrary()
        case .cull, .cullBest, .cullBestDays, .cameraSubjectBox:
            app.selectedTab = .cull
        case .cullBursts, .cullReview, .cullInspect, .cullFull, .cullFullCompare, .cullReviewBox:
            app.selectedTab = .cull
            let box = screen == .cullReviewBox ? SampleReviewBox.photoSize : nil
            if let folder = try? (box == nil ? writeSampleBursts()
                                  : writeSampleBursts(name: SampleReviewBox.cardName, photoSize: box ?? .zero)) {
                let session = CullSessionModel()
                session.skipCameraChooser = true
                session.start(FileCullSource(folder: folder))
                app.sampleCullSession = session
            }
        case .importCardStatus, .importCheckFormat, .importBackup, .importAdjustTime, .importMatchLocations, .importFilter,
             .importRename, .importPreview, .importReport, .importNoCard, .importAdjustTimeFull, .importMatchLocationsFull:
            app.selectedTab = .importer
            app.importer.extraProviders = [SampleImportedProvider()]
            app.importer.useExtraSource(SampleScanSource(mode: .complete))
            app.importRoute = app.importer.currentSourceID.map(ImportRoute.source)
        case .cullFinish, .cullFinishDone, .cullLastLook, .cullBurstVideo, .cullLivePhoto, .cullFamilyPicks, .cullSharedAlbum, .cullTuning, .cullShortcuts:
            app.selectedTab = .cull
            // Last Look marks photos as rejected: its own card, so other scenes' decisions stay clean.
            let folder: URL?
            if screen == .cullLastLook {
                folder = try? writeSampleBursts(name: "LAST_LOOK_CARD", firstNumber: 6000)
            } else {
                folder = try? writeSampleBursts()
            }
            if let folder {
                let session = CullSessionModel()
                session.skipCameraChooser = true
                session.start(FileCullSource(folder: folder))
                app.sampleCullSession = session
            }
        case .bestPhotos, .printPicks, .wildlifeLog, .shareFlow, .shareReview, .captionDrafts,
             .storyHome, .storyIntro, .storyTranscribing, .storyEditor, .storyRefine, .storyVersions, .storySave, .storySaved, .storySearch:
            app.selectedTab = .cull
        case .libraryTools, .librarySimilar, .libraryCheck, .librarySubjects, .libraryFavoritesAlbum, .travelTimes, .travelTimesPreview,
             .travelTimesExamples, .cameraClock, .libraryAnalysis, .libraryAnalysisRunning, .libraryAnalysisEmpty,
             .libraryAnalysisCameras, .libraryAnalysisFavorites, .libraryAnalysisSlides:
            app.selectedTab = .onDevice
        case .settingsPhotoSafety, .settingsPhotosAccess, .settingsRawPairing, .settingsCulling, .settingsSony,
             .settingsDownloadHistory, .settingsFirmware, .settingsCameras, .settingsAdvanced, .settingsOffline,
             .settingsAutoTransfer:
            app.showSettings = true
            app.settingsPath = [SampleData.settingsRoute(for: screen)]
        case .welcome2, .welcome3, .shortcuts, .shortcutsEditor, .activityList, .historyDetail:
            ShellSamples.prepare(app, screen: screen)
        case .videoEditor:
            break
        case .settings:
            app.showSettings = true
        case .privacy:
            app.showSettings = true
            app.settingsPath = [.privacy]
        case .diagnostics:
            app.showSettings = true
            app.settingsPath = [.diagnostics]
        case .photoEditor, .photoEditorMasks, .photoEditorCrop, .photoEditorSaveInfo:
            break
        case .welcome, .activityPill, .historyTimeline, .settingsSearch, .whatsNew, .undoBanner:
            ShellSamples.prepare(app, screen: screen)
        case .activityPillNeedsYou, .activityPillPaused, .activityPillDone:
            UIFixSamples.prepareActivity(app, screen: screen)
        case .videoEditorSpeed, .videoEditorColor, .videoEditorPicture, .videoEditorProject, .videoEditorExport:
            break
        case .bestPhotosFull, .printPicksFull:
            app.selectedTab = .cull
        case .libraryToolsFull, .librarySimilarFull:
            app.selectedTab = .onDevice
        case .activityPillImportRunning, .activityPillImportPaused, .historyEntryChanges, .historyUnreadableNote,
             .importRejectedEarlier, .importStartRejected, .cullReviewedEarlier:
            PolishSamples.prepare(app, screen: screen)
        case .importInProgressAway, .importInProgressAwayEnd, .importRecentNeedsYou, .importReportWhatHappened,
             .cullCheckingSaved, .cullAnalyzingLeft, .cullFailuresRetry, .cullOverflowCheck,
             .cullOverflowRotated:
            LateChangeSamples.prepare(app, screen: screen)
        case .cullSpeciesGroups, .cullSpeciesChooser:
            SpeciesOrderSamples.prepare(app, screen: screen)
        case .wildlifeReading, .wildlifeNone, .wildlifeSpecies, .wildlifeIdentify, .cullContinue:
            app.selectedTab = .cull
        case .detectorSwitch, .nearbyPhotos, .nearbyViewer:
            break
        case .resultsSync, .resultsSyncImported:
            break
        case .learn, .learnTip, .learnSkills, .learnProfile, .learnSharpSpeeds, .learnReader, .learnEmpty, .learnQuiz, .learnFocus, .learnProgress, .learnRecap:
            app.selectedTab = .onDevice
        case .guides, .guide, .guideSetup, .guideFlow, .guideSearch, .guideSources:
            app.selectedTab = .onDevice
        case .lessons, .lesson, .lessonDrill, .lessonSearch, .learnManuals, .photoCoach, .learnPhotography:
            app.selectedTab = .learn
        case .today, .todayEmpty, .todayScrolled:
            TripsSamples.prepareToday(app, empty: screen == .todayEmpty)
        case .trips, .tripDay:
            app.selectedTab = .importer
        case .home, .homeEmpty, .homeInfo, .homeScrolled:
            HomeSamples.prepare(app, screen: screen)
        case .diagnosticsReport:
            break
        }
        prepareBottomStack()
        return app
    }

    /// `-SampleUndo YES` and `-SampleActivity YES`: an Undo message and a running job over any scene, to check
    /// that neither is ever drawn over the screen's own bottom buttons.
    private static func prepareBottomStack() {
        if UserDefaults.standard.bool(forKey: "SampleActivity") {
            ActivityCenter.shared.update(.cullAnalysis, source: .backgroundWork, instance: "sample-bottom",
                                         title: StatusWording.progress(verb: "Identifying wildlife", done: 105, total: 267),
                                         detail: "Latest 2,000 photos", progress: 105.0 / 267.0, place: .cull)
        }
        if UserDefaults.standard.bool(forKey: "SampleUndo") {
            UndoCenter.shared.duration = { 3600 }
            UndoCenter.shared.post("3 photos marked Reject.") {}
        }
    }

    /// An unfinished session of the sample card: `remaining` items still to do, `done` imported.
    /// `onCard`: the items are the sample card's own files (Resume can import them).
    static func sampleSession(remaining: Int, done: Int, onCard: Bool = false) -> ImportSessionState {
        let ids = onCard
            ? Array(SampleScanSource.makeItems().map(\.id).prefix(remaining + done))
            : (0..<(remaining + done)).map { String(format: "DCIM/100SAMPLE/IMG_%04d.ORF", 5000 + $0) }
        let header = ImportSessionState.Header(sessionID: "sample-session", sourceID: "sample-scan", sourceName: "SD_CARD",
                                               options: ImportOptions(), units: ids.map { [$0] },
                                               unitNames: ids.map { ($0 as NSString).lastPathComponent },
                                               startedAt: Date(timeIntervalSince1970: 1_780_000_000))
        var state = ImportSessionState(header: header)
        for id in ids.prefix(done) {
            state.apply(.init(unitID: id, status: .done(assetIdentifier: nil)))
        }
        return state
    }

    /// The settings page each `settings-…` scene opens.
    static func settingsRoute(for screen: SampleScreen) -> SettingsRoute {
        switch screen {
        case .settingsPhotoSafety: return .photoSafety
        case .settingsPhotosAccess: return .photosAccess
        case .settingsRawPairing: return .rawPairing
        case .settingsCulling: return .culling
        case .settingsSony: return .sonyReceiver
        case .settingsDownloadHistory: return .downloadHistory
        case .settingsFirmware: return .firmware
        case .settingsCameras: return .supportedCameras
        case .settingsAdvanced: return .advanced
        case .settingsOffline: return .privacyOffline
        case .settingsAutoTransfer: return .autoTransfer
        default: return .privacy
        }
    }

    private static func applySampleImportState(_ screen: SampleScreen, to importer: ImporterModel) {
        if ImportSamples.applyState(screen, to: importer) { return }
        switch screen {
        case .importRunning:
            var progress = ImportProgressSnapshot(unitsDone: 298, unitsTotal: 731, bytesDone: 466_800_000,
                                                  bytesTotal: 38_940_000_000, currentName: "IMG_5298.JPG + IMG_5298.ORF")
            progress.mode = .pipelined
            progress.cardUnitsDone = 412
            progress.cardFilesDone = 412
            progress.deliveredUnits = 298
            let eta = ImportETA(cardLine: "Off the card in about 6 min", photosLine: "In Photos in about 6 min",
                                overallLine: "About 6 min left", speed: "62 MB/s", cardSecondsLeft: 330, photosSecondsLeft: 340)
            importer.showSampleRun(session: sampleSession(remaining: 732, done: 0), progress: progress, eta: eta, cardFinished: false)
            // Opens Details a moment later: the header above the grid must grow with it (never cut off).
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                importer.showsRunDetails = true
            }
        case .importNothingAdded:
            var summary = ImportRunSummary()
            summary.imported = 0
            importer.showSampleResult(session: sampleSession(remaining: 217, done: 0), summary: summary)
        case .importUnfinished:
            importer.showSampleUnfinished(sampleSession(remaining: 40, done: 20, onCard: true))
        case .importStep2:
            var progress = ImportProgressSnapshot(unitsDone: 590, unitsTotal: 732, bytesDone: 31_400_000_000,
                                                  bytesTotal: 38_940_000_000, currentName: "IMG_5590.JPG")
            progress.mode = .pipelined
            progress.cardUnitsDone = 732
            progress.cardFilesDone = 732
            progress.deliveredUnits = 590
            let eta = ImportETA(photosLine: "In Photos in about 2 min", overallLine: "About 2 min left",
                                photosSecondsLeft: 100)
            importer.showSampleRun(session: sampleSession(remaining: 732, done: 0), progress: progress, eta: eta, cardFinished: true)
        case .importPaused, .importStopped:
            var summary = ImportRunSummary()
            summary.imported = 298
            summary.importedFiles = 298
            summary.stopReason = .userStopped
            let session = sampleSession(remaining: 434, done: 298)
            let mark: ImportSessionMarks.Mark = screen == .importStopped ? .ended : .paused
            importer.setMark(mark, for: session.header.sessionID)
            importer.showSampleResult(session: session, summary: summary)
        case .importDone:
            var summary = ImportRunSummary()
            summary.imported = 732
            summary.importedFiles = 828
            summary.importedPairs = 96
            summary.albumTitle = "Marsh Birds"
            importer.showSampleResult(session: sampleSession(remaining: 0, done: 732), summary: summary)
        case .importDeleted:
            var summary = ImportRunSummary()
            summary.imported = 732
            summary.importedFiles = 828
            summary.importedPairs = 96
            summary.albumTitle = "Marsh Birds"
            importer.showSampleResult(session: sampleSession(remaining: 0, done: 732), summary: summary)
            importer.deleteReport = ImportDeleteReport(deleted: (0..<825).map { "IMG_\($0).ORF" },
                                                       failed: [("IMG_7001.ORF", "changed since it was copied"),
                                                                ("IMG_7002.ORF", "changed since it was copied"),
                                                                ("IMG_7003.ORF", "changed since it was copied")])
        case .importDoneBusy:
            var summary = ImportRunSummary()
            summary.imported = 545
            summary.importedFiles = 1_089
            summary.importedPairs = 544
            summary.importedVideos = 1
            summary.albumTitle = "2025 Move to Lightroom later if upgrade storage"
            importer.showSampleResult(session: sampleSession(remaining: 0, done: 545), summary: summary)
            ActivityCenter.shared.update(.cullAnalysis, instance: "sample",
                                         title: StatusWording.progress(verb: "Identifying wildlife", done: 105, total: 267),
                                         detail: "Latest 2,000 photos", progress: 105.0 / 267.0)
        default:
            break
        }
    }

    private static func seedBatteries() {
        let store = CameraBatteryStore.shared
        store.setLink(.bluetooth, connected: true, camera: .ricoh)
        store.update(camera: .ricoh, reading: BatteryReading(percent: 82, source: .bluetooth, raw: "52", detail: "Battery Level"))
        store.setLink(.bluetooth, connected: true, camera: .djiAction6)
        store.update(camera: .djiAction6, reading: BatteryReading(percent: 64, source: .statusPush, raw: "40", detail: "Status push"))
    }

    static func samplePhotos(count: Int) -> [RemotePhoto] {
        let start = Date().addingTimeInterval(-3 * 3600)
        var photos: [RemotePhoto] = []
        for index in 0..<count {
            let number = 1000 + count - index
            let ext = index % 5 == 1 ? "DNG" : "JPG"
            photos.append(RemotePhoto(folder: "100RICOH", filename: "R000\(number).\(ext)",
                                      size: ext == "DNG" ? 31_000_000 : 9_000_000,
                                      date: start.addingTimeInterval(TimeInterval(120 * (count - index)))))
        }
        return photos
    }

    /// A fake memory card (DCIM/100SAMPLE with generated JPEGs) in the app's caches.
    private static func writeSampleCard() throws -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let card = caches.appendingPathComponent("SAMPLE_CARD", isDirectory: true)
        let folder = card.appendingPathComponent("DCIM/100SAMPLE", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = Date().addingTimeInterval(-26 * 3600)
        for index in 0..<36 {
            let url = folder.appendingPathComponent(String(format: "IMG_%04d.JPG", 2000 + index))
            if FileManager.default.fileExists(atPath: url.path) { continue }
            let step: TimeInterval = index < 18 ? 300 : 900
            let dayOffset: TimeInterval = index < 18 ? 0 : 20 * 3600
            let date = base.addingTimeInterval(TimeInterval(index) * step + dayOffset)
            try SampleImages.jpegData(index: index, size: CGSize(width: 900, height: 600), date: date).write(to: url)
        }
        return card
    }

    /// A fake card of bursts (DCIM/100BURST): six bursts of five frames a second apart, a few minutes
    /// between bursts, plus three single photos. Generated images only.
    /// `-SampleLongBurst 150`: the first sample burst has that many frames (each numbered), to try the filmstrip
    /// on a long burst.
    static var longBurst: Int { max(0, min(400, UserDefaults.standard.integer(forKey: "SampleLongBurst"))) }

    static func writeSampleBursts(name: String = "BURST_CARD", firstNumber: Int = 4000,
                                  photoSize: CGSize = CGSize(width: 1200, height: 800)) throws -> URL {
        let long = longBurst
        let name = long > 0 && name == "BURST_CARD" ? "BURST_CARD_LONG\(long)" : name
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let card = caches.appendingPathComponent(name, isDirectory: true)
        let folder = card.appendingPathComponent("DCIM/100BURST", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = Date(timeIntervalSince1970: 1_780_000_000)
        var number = firstNumber
        for burst in 0..<6 {
            for frame in 0..<(burst == 0 && long > 0 ? long : 5) {
                let url = folder.appendingPathComponent(String(format: "IMG_%04d.JPG", number))
                number += 1
                if FileManager.default.fileExists(atPath: url.path) { continue }
                let date = base.addingTimeInterval(TimeInterval(burst * 300 + frame))
                // Same scene within a burst (index by burst), slightly different frames.
                // A long burst shoots at 10 frames a second, each frame numbered.
                let shot = burst == 0 && long > 0 ? base.addingTimeInterval(Double(frame) * 0.1) : date
                try SampleImages.jpegData(index: burst * 7 + (photoSize.width == 1200 && photoSize.height == 800 ? 0 : frame), size: photoSize, date: shot,
                                          label: burst == 0 && long > 0 ? "\(frame + 1)" : nil).write(to: url)
            }
        }
        for single in 0..<3 {
            let url = folder.appendingPathComponent(String(format: "IMG_%04d.JPG", number))
            number += 1
            if FileManager.default.fileExists(atPath: url.path) { continue }
            let date = base.addingTimeInterval(TimeInterval(2400 + single * 600))
            try SampleImages.jpegData(index: 50 + single, size: photoSize, date: date).write(to: url)
        }
        return card
    }

    /// Generated files in the Library folders (only adds missing sample files; never deletes).
    static func writeSampleLibrary() {
        let base = Date().addingTimeInterval(-5 * 3600)
        let plan: [(CameraModel, String, Int)] = [(.ricoh, "R00%04d.JPG", 18), (.sony, "DSC0%04d.JPG", 6), (.olympus, "P%07d.JPG", 9)]
        for (camera, pattern, count) in plan {
            let folder = LibraryStore.shared.folder(for: camera)
            for index in 0..<count {
                let url = folder.appendingPathComponent(String(format: pattern, 4100 + index))
                if FileManager.default.fileExists(atPath: url.path) { continue }
                let data = SampleImages.jpegData(index: index + 7, size: CGSize(width: 900, height: 600),
                                                 date: base.addingTimeInterval(Double(index) * 240))
                try? data.write(to: url)
            }
        }
    }
}

/// Generated "landscape" images: a sky gradient, a sun and layered hills. No real photos.
enum SampleImages {
    static func image(index: Int, size: CGSize, label: String? = nil) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let hue = CGFloat((index * 37) % 100) / 100
            let top = UIColor(hue: hue, saturation: 0.55, brightness: 0.95, alpha: 1)
            let bottom = UIColor(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.35, brightness: 0.75, alpha: 1)
            let colors = [top.cgColor, bottom.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            let sun = CGFloat((index * 53) % 70 + 15) / 100
            cg.setFillColor(UIColor(white: 1, alpha: 0.85).cgColor)
            let radius = size.height * 0.09
            cg.fillEllipse(in: CGRect(x: size.width * sun - radius, y: size.height * 0.22, width: radius * 2, height: radius * 2))
            for layer in 0..<3 {
                let shade = UIColor(hue: (hue + 0.45).truncatingRemainder(dividingBy: 1),
                                    saturation: 0.35 + CGFloat(layer) * 0.1,
                                    brightness: 0.55 - CGFloat(layer) * 0.15, alpha: 1)
                cg.setFillColor(shade.cgColor)
                let baseY = size.height * (0.55 + CGFloat(layer) * 0.13)
                cg.move(to: CGPoint(x: 0, y: size.height))
                let steps = 6
                for step in 0...steps {
                    let x = size.width * CGFloat(step) / CGFloat(steps)
                    let phase = Double(step * (layer + 2) + index)
                    let wobble = CGFloat(sin(phase)) * size.height * 0.06
                    cg.addLine(to: CGPoint(x: x, y: baseY + wobble))
                }
                cg.addLine(to: CGPoint(x: size.width, y: size.height))
                cg.closePath()
                cg.fillPath()
            }
            if let label {
                // A big frame number, so the frames of a long sample burst can be told apart.
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: size.height * 0.3, weight: .heavy),
                    .foregroundColor: UIColor(white: 1, alpha: 0.9)
                ]
                (label as NSString).draw(at: CGPoint(x: size.width * 0.06, y: size.height * 0.04), withAttributes: attributes)
            }
        }
    }

    /// JPEG data with an EXIF capture date and a placeholder camera model.
    static func jpegData(index: Int, size: CGSize, date: Date, label: String? = nil) -> Data {
        let image = image(index: index, size: size, label: label)
        let data = NSMutableData()
        guard let cgImage = image.cgImage,
              let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return image.jpegData(compressionQuality: 0.8) ?? Data()
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let stamp = formatter.string(from: date)
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.8,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: stamp],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Sample Camera", kCGImagePropertyTIFFDateTime: stamp]
        ]
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        CGImageDestinationFinalize(destination)
        return data as Data
    }
}

/// Shows the requested screen with sample data.
@MainActor
struct SampleScreenHost: View {
    let screen: SampleScreen
    @State private var app: AppModel

    init(screen: SampleScreen) {
        self.screen = screen
        _app = State(initialValue: SampleScreenHost.app(for: screen))
    }

    /// Made once: SwiftUI runs this view's initializer again whenever the scene is rebuilt (leaving the app and
    /// coming back, for one), and `makeApp` starts sample sessions each time it runs, which then analysed side by
    /// side with nothing to end them.
    private static var made: (screen: SampleScreen, app: AppModel)?

    private static func app(for screen: SampleScreen) -> AppModel {
        if let made, made.screen == screen { return made.app }
        let app = SampleData.makeApp(for: screen)
        made = (screen, app)
        return app
    }

    var body: some View {
        content
            .modifier(SampleTextModifier())
            .onAppear { SampleHeartbeat.startIfRequested() }
            .task {
                guard SampleMode.landscape || SampleMode.portrait else { return }
                let mask: UIInterfaceOrientationMask = SampleMode.landscape ? .landscapeRight : .portrait
                // Asked again a moment later: a sheet still presenting (Settings) can turn the first request down.
                for delay in [500_000_000, 2_000_000_000] as [UInt64] {
                    try? await Task.sleep(nanoseconds: delay)
                    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
                        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                    }
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch screen {
        case .cullBest:
            BestOfDayView(onClose: {}, startFolder: try? SampleData.writeSampleBursts())
        case .cullBestDays:
            BestOfDayView(onClose: {}, runner: BestDaysSamples.runner())
        case .cullReview, .cullInspect:
            RootView(app: app)
                .task {
                    // Open the first burst once the sample card is analysed.
                    for _ in 0..<40 {
                        if let session = app.sampleCullSession, let first = session.visibleBursts.first?.id {
                            session.selectedBurstID = first
                            return
                        }
                        try? await Task.sleep(nanoseconds: 250_000_000)
                    }
                }
        case .cullFull, .cullFullCompare:
            SampleFullScreenHost(app: app, compare: screen == .cullFullCompare)
        case .cullReviewBox:
            SampleReviewBox(app: app)
        case .cameraSubjectBox:
            CameraSubjectBoxSamples.view()
        case .rawPairing:
            NavigationStack {
                RawPairingView(model: app.rawPairingModel, cameras: app.orderedBrowsers)
            }
        case .photoEditor, .photoEditorMasks, .photoEditorCrop, .photoEditorSaveInfo:
            PhotoEditorSampleHost(scene: screen.rawValue)
        case .historyTimeline:
            NavigationStack {
                HistoryTimelineView(data: ShellSamples.history)
            }
        case .videoEditor, .videoEditorSpeed, .videoEditorColor, .videoEditorPicture, .videoEditorProject, .videoEditorExport:
            SampleVideoEditorHost()
        case .bestPhotosFull, .printPicksFull, .libraryToolsFull, .librarySimilarFull, .importAdjustTimeFull,
             .importMatchLocationsFull:
            UIFixSamples.view(screen, app: app)
        case .importCardStatus, .importCheckFormat, .importBackup, .importAdjustTime, .importMatchLocations, .importFilter,
             .importRename, .importPreview, .importReport, .importNoCard:
            ImportSamples.view(screen, app: app)
        case .cullFinish, .cullFinishDone, .cullLastLook, .cullBurstVideo, .cullLivePhoto, .cullFamilyPicks, .cullSharedAlbum, .cullTuning, .cullShortcuts:
            CullSamples.view(screen, app: app)
        case .bestPhotos, .printPicks, .wildlifeLog, .shareFlow, .shareReview, .captionDrafts:
            CollectionsSamples.view(screen)
        case .storyHome, .storyIntro, .storyTranscribing, .storyEditor, .storyRefine, .storyVersions, .storySave, .storySaved, .storySearch:
            StorySamples.view(screen)
        case .libraryTools, .librarySimilar, .libraryCheck, .librarySubjects, .libraryFavoritesAlbum:
            LibraryToolsSamples.view(screen)
        case .resultsSync, .resultsSyncImported:
            ResultsSyncSamples.view(screen)
        case .libraryAnalysis, .libraryAnalysisRunning, .libraryAnalysisEmpty, .libraryAnalysisCameras, .libraryAnalysisFavorites,
             .libraryAnalysisSlides:
            LibraryAnalysisSamples.view(screen)
        case .travelTimes, .travelTimesPreview, .travelTimesExamples:
            TravelTimesSamples.view(preview: screen == .travelTimesPreview, scrolled: screen == .travelTimesExamples)
        case .cameraClock:
            TravelTimesSamples.clockEditor()
        case .welcome2, .welcome3, .activityList, .historyDetail, .shortcutsEditor:
            ShellSamples.view(screen, app: app)
        case .historyEntryChanges, .historyUnreadableNote:
            PolishSamples.view(screen, app: app)
        case .importReportWhatHappened, .importInProgressAwayEnd, .importRecentNeedsYou, .wildlifeReading, .wildlifeNone,
             .wildlifeSpecies, .wildlifeIdentify:
            LateChangeSamples.view(screen, app: app)
        case .learn, .learnTip, .learnSkills, .learnProfile, .learnSharpSpeeds, .learnReader, .learnEmpty, .learnQuiz, .learnFocus, .learnProgress, .learnRecap:
            LearnSamples.view(screen)
        case .guides, .guide, .guideSetup, .guideFlow, .guideSearch, .guideSources:
            CameraGuideSamples.view(screen)
        case .lessons, .lesson, .lessonDrill, .lessonSearch:
            LearnLessonSamples.view(LearnLessonSampleScreen(rawValue: screen.rawValue) ?? .lessons)
        case .learnManuals:
            LearnManualSamples.view()
        case .photoCoach:
            PhotoCoachSamples.photoCoach()
        case .learnPhotography:
            PhotoCoachSamples.review()
        case .cullContinue:
            CullContinueSamples.view()
        case .trips, .tripDay:
            TripsSamples.view(screen, app: app)
        case .detectorSwitch:
            DetectorSwitchSamples.view()
        case .nearbyPhotos, .nearbyViewer:
            NearbyPhotosSamples.view(screen)
        case .diagnosticsReport:
            DiagnosticsReportSamples.view()
        default:
            RootView(app: app)
        }
    }
}

/// The Cull full-screen viewer on the first sample burst, once it is analysed.
@MainActor
struct SampleFullScreenHost: View {
    let app: AppModel
    let compare: Bool
    @State private var ready: (session: CullSessionModel, burst: CullContentID, start: CullFullScreenPanes)?

    var body: some View {
        Group {
            if let ready {
                CullFullScreenViewer(model: ready.session, burstID: ready.burst, start: ready.start) { _ in }
            } else {
                ProgressView().tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black.ignoresSafeArea())
            }
        }
        .task {
            // As soon as the first burst is grouped, stop the sample analysis (the viewer does not need
            // it, and on a CI simulator it delays decoding) and decode the photos first, so the
            // screenshot shows them rather than spinners.
            for _ in 0..<40 {
                guard let session = app.sampleCullSession,
                      let burst = session.visibleBursts.first(where: { $0.count > 2 }) else {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    continue
                }
                session.cancelAnalysis()
                let frames = burst.frameIDs
                session.selectedBurstID = burst.id
                let start = compare
                    ? CullFullScreenPanes(pinned: frames[0], other: frames[2], frames: frames)
                    : CullFullScreenPanes(single: frames[1])
                if let source = session.source {
                    for id in start.ids + frames {
                        guard let item = session.item(id) else { continue }
                        if start.ids.contains(id) { _ = await session.images.display(for: item, source: source) }
                        _ = await session.images.thumbnail(for: item, source: source)
                    }
                }
                if compare {
                    // Zoomed in, so the linked zoom shows in both photos.
                    session.zoom = CullZoomState(scale: 1, centre: CGPoint(x: 0.42, y: 0.45), revision: session.zoom.revision + 1)
                }
                ready = (session, burst.id, start)
                return
            }
        }
    }
}

/// A card that keeps being read: hands over files in batches, then waits, so the screenshot shows
/// the grid filling in with the scan still running.
final class SampleScanSource: ImportSource {
    enum Mode {
        /// Keeps reading (the grid fills in with the scan still running).
        case keepsReading
        /// Reads every file, then ends.
        case complete
        /// Ends with no files.
        case empty
        /// Cannot be read.
        case fails
    }

    let id = "sample-scan"
    let displayName = "SD_CARD"
    let kindLabel = "Card or drive"
    let supportsDelete = false
    let mode: Mode
    /// How many sample files the card holds (60 unless a scene wants a short card).
    let itemCount: Int

    init(mode: Mode = .keepsReading, itemCount: Int = 60) {
        self.mode = mode
        self.itemCount = itemCount
    }

    static func makeItems(count: Int = 60) -> [ImportItem] {
        let base = Date(timeIntervalSince1970: 1_780_000_000)
        return (0..<count).map { index in
            let raw = index % 6 == 5
            let name = String(format: raw ? "IMG_%04d.ARW" : "IMG_%04d.JPG", 3000 + index)
            return ImportItem(id: "DCIM/100SAMPLE/" + name, filename: name, relativePath: "DCIM/100SAMPLE/" + name,
                              kind: raw ? .raw : .photo, size: raw ? 25_000_000 : 8_000_000,
                              captureDate: base.addingTimeInterval(TimeInterval(index * 90)))
        }
    }

    func listItems(progress: @escaping (Int) -> Void) async throws -> [ImportItem] {
        try await listItems(progress: progress, found: { _ in })
    }

    func listItems(progress: @escaping (Int) -> Void, found: @escaping ([ImportItem]) -> Void) async throws -> [ImportItem] {
        let all = SampleScanSource.makeItems(count: itemCount)
        switch mode {
        case .keepsReading:
            break
        case .complete:
            found(all)
            return all
        case .empty:
            return []
        case .fails:
            throw NSError(domain: "SampleCard", code: 1, userInfo: [NSLocalizedDescriptionKey: "The card did not answer."])
        }
        var start = 0
        while start < all.count {
            try await Task.sleep(nanoseconds: 300_000_000)
            let end = min(all.count, start + 12)
            found(Array(all[start..<end]))
            progress(-(end * 100 / 160))
            start = end
        }
        // Keep "reading" so the screenshot catches the scan in progress.
        while true {
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    func enrich(_ items: [ImportItem], update: @escaping ([ImportItem]) -> Void) async {}

    func thumbnail(for item: ImportItem, maxPixelSize: Int) async -> CGImage? {
        let index = Int(item.filename.dropFirst(4).prefix(4)) ?? 0
        return await MainActor.run {
            SampleImages.image(index: index, size: CGSize(width: 300, height: 200)).cgImage
        }
    }

    func metadata(for item: ImportItem) async -> ImportMetadata? { nil }

    func copyOriginal(_ item: ImportItem, to destination: URL, progress: @escaping (Int64) -> Void) async throws {
        throw ImportSourceError.notAvailable(displayName)
    }

    func delete(_ items: [ImportItem]) async -> ImportDeleteReport { ImportDeleteReport() }
}

/// Marks some sample files as already in Photos and some as imported before.
struct SampleImportedProvider: ImportedItemProvider {
    func importedReason(for item: ImportItem) -> ImportedReason? {
        let number = Int(item.filename.dropFirst(4).prefix(4)) ?? 0
        if number % 7 == 0 { return .inPhotosLibrary }
        if number < 3006 { return .importedByImporter }
        return nil
    }
}

/// Screenshot mode: the requested text size and Bold Text.
struct SampleTextModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        let bold = content.environment(\.legibilityWeight, SampleMode.boldText ? .bold : nil)
        if let size = SampleMode.textSize {
            bold.environment(\.dynamicTypeSize, size)
        } else {
            bold
        }
    }
}

/// Screenshot mode: `base` with `sheet` presented over it a moment after launch, as the app presents it.
@MainActor
struct SampleSheetHost<Base: View, Sheet: View>: View {
    let fullScreen: Bool
    let base: Base
    let makeSheet: () -> Sheet
    @State private var shown = false

    init(fullScreen: Bool = false, base: Base, @ViewBuilder sheet: @escaping () -> Sheet) {
        self.fullScreen = fullScreen
        self.base = base
        self.makeSheet = sheet
    }

    var body: some View {
        base
            .sheet(isPresented: Binding(get: { shown && !fullScreen }, set: { shown = $0 })) { makeSheet() }
            .fullScreenCover(isPresented: Binding(get: { shown && fullScreen }, set: { shown = $0 })) { makeSheet() }
            .task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                shown = true
            }
    }
}
