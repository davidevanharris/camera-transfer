import SwiftUI

/// Settings › Privacy & Offline Use: the one privacy statement and what this app can change, by kind.
/// Every line must stay literally true of the code (as `PhotoSafetyView` is):
/// - Originals: no code writes into an image file's pixels (the photo editor reads originals and
///   writes new files); Photos deletions go through
///   PHAssetChangeRequest.deleteAssets (iOS asks); files in this app and on cards are deleted only after
///   the app's own confirmation (On iPhone Delete, Cull's card rejects when that option is on).
/// - Details: Favorite and star rating are set only when Cull applies picks with that option on; capture
///   time and location only by Adjust Capture Time / Match Locations (ImportMetadataPhotos), with Undo after.
/// - Albums: photos leave an album only on Undo of an add, or when Cull keeps "Cull – Rejects" in step.
/// - RAW Pairing adds a RAW+JPEG item and removes the old JPEG only through iOS's confirmation.
/// - Edited versions in Photos: only PhotoEditSaver.saveToOriginal (PHContentEditingOutput), from the
///   editor's "Save to Original in Photos", asking first when the item has an edit made elsewhere; and
///   LivePhotoLibrary.changeKeyPhoto, from the editor's Change Key Photo after a confirmation, refused
///   for an item that already has edits.
/// - Network: NetworkPolicy allows local addresses only (OfflineGuaranteeTests).
struct PrivacyOfflinePage: View {
    static let statement = "Photo and video analysis happens on this device. This app does not upload your library. Camera connections use local Wi-Fi or Bluetooth. Apple Photos and sharing may use iCloud or the internet, according to your settings."

    static let changes: [(kind: String, symbol: String, text: String)] = [
        ("Original image files", "doc.richtext",
         "Never overwritten: the editor saves new photos or files, or an edited version that Photos keeps beside the original. Deleted only when you choose Delete and see the count: from Photos, iOS asks too; from a card or this app, the app asks."),
        ("Edited versions in Photos", "slider.horizontal.3",
         "Only when you choose Save to Original in Photos in the editor: Photos stores the edited version on that item and keeps the original, and Revert in Photos removes it. An edit made in Photos or another app is replaced only after you confirm. Change Key Photo on a Live Photo works the same way, only after you confirm, and is refused for a photo that already has an edit."),
        ("Details in Photos", "heart",
         "Favorite and star rating change only when you apply Cull's picks with that option on."),
        ("Capture time and location in Photos", "clock.arrow.circlepath",
         "Only when you confirm: Adjust Capture Time changes the date and time of one import's photos, and Match Locations adds a location to those that have none. These are changes to details in Photos, not to image files. The button shows how many photos change, and Undo appears right after. Later, History offers Undo This Change for that import: it asks first, shows the count, and restores only what that change did. Fix Times and Add Locations works the same way after a preview: times only for cameras whose clock you confirmed, approximate locations only for photos without one, and Past Changes offers Undo This Change."),
        ("Albums", "rectangle.stack.badge.plus",
         "Adds photos to albums. Takes photos out of an album only when you undo an add (just the photos that were added), or when Cull updates its \u{201C}\(CullPhotosLibrary.rejectsAlbumTitle)\u{201D} album. Photos taken out of an album stay in your library."),
        ("RAW Pairing", "camera.aperture",
         "Only if you turn it on: adds a RAW+JPEG item and removes the old JPEG only when iOS asks you."),
        ("Keep and Reject", "checkmark.circle",
         "Decisions are stored in this app. Rejecting deletes nothing."),
        ("Shared copies", "square.and.arrow.up",
         "Sharing uses Apple's share sheet and is not offline. You choose what to share.")
    ]

    var body: some View {
        List {
            Section {
                Text(Self.statement)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, Spacing.xs)
            }
            Section {
                ForEach(Self.changes, id: \.kind) { row in
                    HStack(alignment: .top, spacing: Spacing.m) {
                        Image(systemName: row.symbol)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 28)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(row.kind).font(.headline)
                            Text(row.text).font(.body).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, Spacing.xxs)
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("What This App Can Change").sectionLabel()
            } footer: {
                Text("With \"Add to Photos only\", this app can add to Photos but cannot see your library. With full access to Photos, some originals may still be in iCloud and not on this \(AppIdentity.deviceWord).")
            }
            Section {
                NavigationLink(value: SettingsRoute.privacy) {
                    SettingText(title: "Connections and Permissions", explanation: "Each connection and permission, and what it is used for.")
                }
                NavigationLink(value: SettingsRoute.photoSafety) {
                    SettingText(title: "Photos, in Detail", explanation: "Every way this app touches Photos, step by step.")
                }
            }
        }
        .navigationTitle("Privacy & Offline Use")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Settings › Auto-Transfer: the mode and its two switches.
struct AutoTransferSettingsPage: View {
    @AppStorage(AutoTransferSettings.allowUnknownCameraBatteryKey) private var allowUnknownCameraBattery = true
    @AppStorage(AutoTransferSettings.keepCopyKey) private var keepCopy = false

    var body: some View {
        Form {
            Section {
                AutoTransferModePicker(cameraBattery: .unknown, showsDecision: false)
            } footer: {
                Text(SettingsCatalog.explanation(SettingsCatalog.autoTransfer))
            }
            Section {
                Toggle(isOn: $allowUnknownCameraBattery) {
                    SettingText(title: "Also When the Camera Battery Is Unknown",
                                explanation: SettingsCatalog.explanation(SettingsCatalog.unknownBattery))
                }
                Toggle(isOn: $keepCopy) {
                    SettingText(title: "Keep a Copy in This App",
                                explanation: SettingsCatalog.explanation(SettingsCatalog.keepCopy))
                }
            } footer: {
                Text("Without a copy, this app's own file is removed once the photo is in Photos.")
            }
        }
        .navigationTitle("Auto-Transfer")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: allowUnknownCameraBattery) { old, new in
            SettingsUndo.record(key: AutoTransferSettings.allowUnknownCameraBatteryKey,
                                title: new ? "Turned on Unknown Battery" : "Turned off Unknown Battery") {
                UserDefaults.standard.set(old, forKey: AutoTransferSettings.allowUnknownCameraBatteryKey)
            }
        }
        .onChange(of: keepCopy) { old, new in
            SettingsUndo.record(key: AutoTransferSettings.keepCopyKey,
                                title: new ? "Turned on Keep a Copy" : "Turned off Keep a Copy") {
                UserDefaults.standard.set(old, forKey: AutoTransferSettings.keepCopyKey)
            }
        }
    }
}

/// "Save Wi-Fi Downloads to Photos", with Undo (Settings › Photos Access & Saving, and search).
struct WifiToPhotosToggle: View {
    @AppStorage(SettingsKey.exportAfterDownload) private var exportAfterDownload = false

    var body: some View {
        Toggle(isOn: Binding(
            get: { _ = exportAfterDownload; return WirelessDestination.current().destination == .photos },
            set: { newValue in
                let old = WirelessDestination.current().destination == .photos
                WirelessDestination.choose(newValue ? .photos : .appOnly)
                exportAfterDownload = newValue
                guard old != newValue else { return }
                SettingsUndo.record(key: SettingsKey.exportAfterDownload,
                                    title: newValue ? "Wi-Fi downloads go to Photos" : "Wi-Fi downloads stay in this app") {
                    WirelessDestination.choose(old ? .photos : .appOnly)
                    UserDefaults.standard.set(old, forKey: SettingsKey.exportAfterDownload)
                }
            })) {
            SettingText(title: "Save Wi-Fi Downloads to Photos",
                        explanation: SettingsCatalog.explanation(SettingsCatalog.wifiToPhotos))
        }
    }
}
