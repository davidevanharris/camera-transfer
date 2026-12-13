import SwiftUI
import Photos

/// Settings > Photos library access: "Add only" (default) or "Full library (offline)".
struct PhotoAccessSettingsSection: View {
    let importer: ImporterModel
    @AppStorage(SettingsKey.photoAccessMode) private var modeRaw = PhotoAccessMode.addOnly.rawValue
    @AppStorage(SettingsKey.allowICloudOriginals) private var allowICloud = false
    @AppStorage(SettingsKey.importAlbumEnabled) private var albumEnabled = true
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var status = PhotoAccess.readWriteStatus()
    @State private var showExplanation = false
    @State private var albumTitle = PhotoAlbums.chosenTitle()

    private var mode: PhotoAccessMode { PhotoAccessMode(rawValue: modeRaw) ?? .addOnly }

    var body: some View {
        Section {
            Picker("Photos library access", selection: Binding(
                get: { mode },
                set: { newValue in
                    if newValue == .fullLibrary && mode != .fullLibrary {
                        showExplanation = true
                    } else {
                        modeRaw = newValue.rawValue
                        importer.loadLibraryIndex()
                    }
                })) {
                ForEach(PhotoAccessMode.allCases) { Text($0.label).tag($0) }
            }
            LabeledContent("iOS access now", value: PhotoAccess.statusText(status))
            if mode == .fullLibrary {
                let missing = PhotoAccess.unavailableFeatures(mode: mode, status: status)
                if !missing.isEmpty {
                    Text("Not available with the access iOS granted: " + missing.joined(separator: "; ") + ". In iOS Settings > Privacy & Security > Photos, choose Full Access for this app.")
                        .font(.footnote).foregroundStyle(.orange)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
                if PhotoAccess.hasFullLibrary() {
                    Toggle("Add new items to an album", isOn: $albumEnabled)
                    if albumEnabled {
                        NavigationLink {
                            PhotoAlbumPicker { title in albumTitle = title }
                        } label: {
                            LabeledContent("Album", value: albumTitle)
                        }
                    }
                    LabeledContent("\"Already in Photos\" index", value: importer.libraryIndexStatus)
                    if let progress = importer.libraryIndexProgress {
                        HStack {
                            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                            Button("Stop") { importer.cancelLibraryIndex() }
                        }
                    } else {
                        Button("Update index now") { importer.updateLibraryIndex() }
                    }
                }
            } else {
                Text("Albums need Full library access; in Add only mode new items go to the library without an album.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Toggle("Allow Photos to download iCloud originals when needed", isOn: $allowICloud)
        } header: {
            Text("Photos library access")
        } footer: {
            Text("Add only (default): the app can add photos and videos but cannot see anything in your library. Full library (offline): the app reads album names and, for each item, its file name, dates, size, favorite and edit state, so that imports can go into an album and photos already in your library are recognised; it reads image data only for photos you ask it to pair or analyse. Nothing ever leaves this device. iCloud downloads: off means the app never makes Photos fetch originals from iCloud on its own; when on, Apple's iCloud Photos (not this app) downloads an original if a feature such as RAW pairing needs it. The album applies to everything the app adds to Photos (imports, auto-transfer, downloads, RAW catch-up).")
        }
        .alert("Full library access", isPresented: $showExplanation) {
            Button("Continue") {
                Task {
                    let result = await PhotoAccess.requestReadWrite()
                    status = result
                    modeRaw = PhotoAccessMode.fullLibrary.rawValue
                    importer.loadLibraryIndex()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("iOS will ask for access to your photos; choose Full Access. The app then reads album names and each item's file name, dates, size, favorite and edit state to put imports in an album and to recognise photos already in your library. It reads image data only for photos you ask it to pair or analyse. The app works offline: nothing is sent anywhere.")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { status = PhotoAccess.readWriteStatus() }
        }
        .onAppear { status = PhotoAccess.readWriteStatus() }
    }
}

/// Settings > Privacy ("Offline by design"): the offline guarantee and what every permission and
/// connection is used for. The only privacy section in Settings.
struct OfflineByDesignSection: View {
    @State private var status = PhotoAccess.readWriteStatus()
    @State private var refused: [String] = []

    var body: some View {
        Section {
            Text("This app never connects to the internet. Every connection it makes is checked first and allowed only to local IP addresses (your camera's own Wi-Fi or this phone's hotspot: 10.x, 172.16-31.x, 192.168.x, 169.254.x and the phone itself). Host names and internet addresses are refused before anything is sent. There are no analytics, accounts, crash reporters or web views, and the automated tests check the source code for this on every build.")
                .font(.footnote)
            PrivacyRow(icon: "wifi", title: "Local network",
                       detail: "Plain HTTP to the Ricoh GR IV, OM-3/OM-5 and DJI Osmo Action 6 at their local addresses; for the DJI also a UDP session and a short TCP connection to 192.168.2.1 for its file list; and the Sony connecting to this phone's FTP server (only peers with local addresses are accepted). Never over cellular.")
            PrivacyRow(icon: "dot.radiowaves.left.and.right", title: "Bluetooth",
                       detail: "Used to wake the Ricoh GR IV's Wi-Fi, notice when it is switched on and read its battery level, and to remote-control the DJI Osmo Action 6, read the status and battery it sends, and ask it for its Wi-Fi name and password (the password is never stored or logged in full). Other Bluetooth devices are ignored and their names are not logged. The app stores the identifier of the camera you pick and, for the DJI, a random pairing identifier and remote id made once on this iPhone (iOS does not give apps the phone's own Bluetooth address).")
            PrivacyRow(icon: "wifi.router", title: "Joining camera Wi-Fi",
                       detail: "The app can ask iOS to join the Ricoh's or the DJI's Wi-Fi for you (you confirm each time); the network is forgotten when the app leaves the foreground.")
            PrivacyRow(icon: "photo.on.rectangle", title: "Your photo library",
                       detail: "By default never read: saving to Photos uses add-only access, so the app can add new items but cannot see, list or change anything already there. With Full library access (your choice, under Photos library access) it reads album names and each item's file name, dates, size, favorite and edit state, on this device only.")
            PrivacyRow(icon: "camera.aperture", title: "RAW pairing (off unless you turn it on)",
                       detail: "Turning it on asks iOS for Photos access. Limited Access with no photos selected lets the app see only the photos it added itself; Full Access works too. It uses that to check whether a field JPEG it added was edited, to copy its favorite, hidden state, location and date (on iOS 27 and later also its caption, keywords and star rating) to the new RAW+JPEG item, and to delete the replaced JPEG, which iOS asks you to confirm. The identifiers of the photos it added are kept in a small file inside the app.")
            PrivacyRow(icon: "camera", title: "Camera",
                       detail: "Used only to scan the QR code your camera shows, and (as iOS requires) to read photos from a camera or card reader connected by USB. Nothing is recorded.")
            PrivacyRow(icon: "folder", title: "Files",
                       detail: "Transferred files are stored only in this app's own folder (Files > On My iPhone > Camera Transfer). Deleting the app deletes them.")
            PrivacyRow(icon: "location.slash", title: "Location", detail: "Not used.")
            LabeledContent("Photos access", value: PhotoAccess.statusText(status) + " (add-only: " + PhotoAccess.addOnlyStatusText() + ")")
                .font(.footnote)
            LabeledContent("Refused connection attempts", value: "\(refused.count)")
                .font(.footnote)
            ForEach(Array(refused.suffix(10).enumerated()), id: \.offset) { _, line in
                Text(line).font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
            Text("Check it yourself: Settings > Privacy & Security > App Privacy Report should list no website or domain for this app. You can also turn off Cellular Data for it in Settings > Cellular.")
                .font(.footnote).foregroundStyle(.secondary)
        } header: {
            Text("Privacy: offline by design")
        }
        .onAppear {
            status = PhotoAccess.readWriteStatus()
            refused = NetworkPolicyLog.shared.lines
        }
    }
}

/// One line of the Privacy section.
struct PrivacyRow: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .frame(width: 24)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.bold())
                Text(detail).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }
}
