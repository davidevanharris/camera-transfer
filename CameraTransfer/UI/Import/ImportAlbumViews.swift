import SwiftUI
import UIKit
import Photos

/// "Going to: …" — where imported items end up, in one plain line.
enum ImportDestinationSummary {
    /// Pure, for tests: the line for a destination and the album state.
    static func line(kind: ImportDestinationKind, albumInEffect: Bool, albumTitle: String, keepCopy: Bool) -> String {
        switch kind {
        case .photos:
            var text = albumInEffect ? "Photos library, album \u{201C}\(albumTitle)\u{201D}" : "Photos library (no album)"
            if keepCopy { text += ", plus a copy in Files" }
            return text
        case .appFolder:
            return AppIdentity.filesPath() + ", a folder per camera"
        case .share:
            return "The share sheet (you choose where)"
        }
    }

    /// Pure, for tests: where a finished run's items actually went (the album used, not the setting).
    static func actual(kind: ImportDestinationKind, summary: ImportRunSummary, keepCopy: Bool,
                       fallback: String) -> String {
        guard kind == .photos, summary.imported > 0 else { return fallback }
        var text = line(kind: .photos, albumInEffect: summary.albumTitle != nil,
                        albumTitle: summary.albumTitle ?? "", keepCopy: keepCopy)
        if summary.unconfirmed > 0 { text += " (\(summary.unconfirmed) \(PhotosWording.addOnlyNote))" }
        return text
    }

    /// The line for a finished run.
    static func actual(_ options: ImportOptions, summary: ImportRunSummary) -> String {
        actual(kind: options.destination, summary: summary, keepCopy: options.alsoKeepCopy, fallback: current(options))
    }

    /// The line for the current settings.
    static func current(_ options: ImportOptions, defaults: UserDefaults = .standard) -> String {
        let inEffect = PhotoAlbums.isEnabled(defaults) && PhotoAccess.hasFullLibrary(defaults)
        return line(kind: options.destination, albumInEffect: inEffect,
                    albumTitle: PhotoAlbums.chosenTitle(defaults), keepCopy: options.alsoKeepCopy)
    }
}

/// The always-visible destination line.
struct DestinationLine: View {
    var prefix = "Going to"
    let text: String

    var body: some View {
        Label {
            (Text("\(prefix): ").foregroundColor(.secondary) + Text(text).foregroundColor(.primary))
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "arrow.down.to.line.compact")
                .foregroundStyle(Color.accentColor)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

/// Switches the app to Full library mode for albums: asks iOS only if it has not been asked, and
/// changes the mode only when iOS grants Full Access (never silently).
@MainActor
enum FullLibraryEnabler {
    static func enable(importer: ImporterModel?) async -> PHAuthorizationStatus {
        var status = PhotoAccess.readWriteStatus()
        if status == .notDetermined {
            status = await PhotoAccess.requestReadWrite()
        }
        if status == .authorized {
            PhotoAccess.setMode(.fullLibrary)
            UserDefaults.standard.set(true, forKey: SettingsKey.importAlbumEnabled)
            importer?.loadLibraryIndex()
        }
        return status
    }
}

/// What a Full-library feature (Adjust Capture Time, Match Locations) says while it is unavailable, and
/// the one step that makes it available: the app's own "Full library (offline)" setting when only the
/// app's "Add only" mode is in the way (iOS already allows Full Access), the iOS request when iOS has not
/// asked, and iOS Settings only when iOS access is the missing piece.
enum FullLibraryGateWording {
    static func lines(feature: String, mode: PhotoAccessMode, status: PHAuthorizationStatus, appName: String) -> [String] {
        switch status {
        case .authorized where mode == .fullLibrary:
            return []
        case .authorized:
            return ["\(feature) reads and changes photos in your Photos library. iOS already allows this, but \(appName) is set to \u{201C}\(PhotoAccessMode.addOnly.label)\u{201D}.",
                    "Turn on \u{201C}\(PhotoAccessMode.fullLibrary.label)\u{201D} below, or in Settings \u{203A} Photos Access & Saving. Everything stays on this device."]
        case .notDetermined:
            return ["\(feature) needs full access to Photos.",
                    "Choose \u{201C}Allow Full Access\u{201D} when iOS asks. Everything stays on this device."]
        case .limited:
            return ["\(feature) needs full access to Photos. iOS gave \(appName) Limited Access, which shows only the photos you picked.",
                    "Choose Full Access for \(appName) in iOS Settings \u{203A} Privacy & Security \u{203A} Photos, then come back here."]
        default:
            // "iOS Settings" once: the next line names the place.
            return ["\(feature) needs full access to Photos. Photos access is off for \(appName).",
                    "Choose Full Access in iOS Settings \u{203A} Privacy & Security \u{203A} Photos, then come back here."]
        }
    }

    /// The button: the app's own setting, the iOS request, or iOS Settings (same as Library Tools).
    static func action(mode: PhotoAccessMode, status: PHAuthorizationStatus) -> LTAccessWording.Action? {
        LTAccessWording.action(mode: mode, status: status)
    }
}

/// Album rows for a Form section: never shows a switch that has no effect. When albums are
/// unavailable it says why and offers the one step that makes them available, right here.
/// The container attaches `.navigationDestination(isPresented: showPicker)` with `PhotoAlbumPicker`.
struct AlbumChoiceRows: View {
    let importer: ImporterModel?
    @Binding var showPicker: Bool
    @AppStorage(SettingsKey.importAlbumEnabled) private var albumEnabled = true
    @AppStorage(SettingsKey.photoAccessMode) private var modeRaw = PhotoAccessMode.addOnly.rawValue
    @AppStorage(SettingsKey.importAlbumTitle) private var storedTitle = ""
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var status = PhotoAccess.readWriteStatus()
    @State private var showExplanation = false
    @State private var working = false
    @State private var message: String?

    private var mode: PhotoAccessMode { PhotoAccessMode(rawValue: modeRaw) ?? .addOnly }
    private var availability: PhotoAccess.AlbumAvailability { PhotoAccess.albumAvailability(mode: mode, status: status) }
    private var albumTitle: String {
        _ = storedTitle
        return PhotoAlbums.chosenTitle()
    }

    var body: some View {
        Group {
            switch availability {
            case .available:
                Toggle("Add to an album", isOn: $albumEnabled)
                if albumEnabled {
                    Button {
                        showPicker = true
                    } label: {
                        HStack {
                            Text("Album").foregroundStyle(.primary)
                            Spacer()
                            Text(albumTitle).foregroundStyle(Color.accentColor).lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Choose the album, or make a new one")
                }
            case .needsFullLibraryMode:
                LabeledContent("Album", value: "None")
                Button {
                    Task { await turnOn(openPicker: true) }
                } label: {
                    Label("Turn On Full Access to Photos", systemImage: "rectangle.stack.badge.plus")
                }
                .disabled(working)
                PhotoSafetyLink()
                Text("iOS already gives this app Full Access to Photos. Using it here lets imports go into an album and spots photos already in your library. Nothing leaves this device.")
                    .font(.footnote).foregroundStyle(.secondary)
            case .needsPermission:
                LabeledContent("Album", value: "None")
                Button {
                    showExplanation = true
                } label: {
                    Label("Choose an album… (needs full access to Photos)", systemImage: "rectangle.stack.badge.plus")
                }
                .disabled(working)
                PhotoSafetyLink()
            case .limitedByIOS, .deniedByIOS:
                LabeledContent("Album", value: "None")
                Text(availability == .limitedByIOS
                     ? "iOS gives this app Limited Access to Photos, so it can\u{2019}t use albums. Imports still go to your library. To use an album, choose Full Access in iOS Settings \u{203A} Privacy & Security \u{203A} Photos."
                     : "iOS doesn\u{2019}t let this app read Photos, so it can\u{2019}t use albums. Imports still go to your library. To use an album, choose Full Access in iOS Settings \u{203A} Privacy & Security \u{203A} Photos.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Open iOS Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
            if let message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .alert("Turn On Full Access to Photos?", isPresented: $showExplanation) {
            Button("Continue") { Task { await turnOn(openPicker: true) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("iOS will ask for access to your photos; choose Full Access. The app then reads album names and each item's file name, dates and size, to put imports in an album and to recognize photos already in your library. Everything stays on this device.")
        }
        .onAppear { status = PhotoAccess.readWriteStatus() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { status = PhotoAccess.readWriteStatus() }
        }
    }

    private func turnOn(openPicker: Bool) async {
        working = true
        defer { working = false }
        let result = await FullLibraryEnabler.enable(importer: importer)
        status = result
        modeRaw = PhotoAccess.mode().rawValue
        if result == .authorized {
            albumEnabled = true
            message = nil
            if openPicker { showPicker = true }
        } else {
            message = "iOS didn't grant Full Access, so imports go to your library without an album."
        }
    }
}
