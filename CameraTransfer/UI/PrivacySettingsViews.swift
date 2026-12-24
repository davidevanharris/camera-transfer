import SwiftUI
import Photos

/// Settings › Library access and album: "Add only" (default) or "Full library (offline)".
struct PhotoAccessSettingsSection: View {
    let importer: ImporterModel
    @Binding var showAlbumPicker: Bool
    @AppStorage(SettingsKey.photoAccessMode) private var modeRaw = PhotoAccessMode.addOnly.rawValue
    @AppStorage(SettingsKey.allowICloudOriginals) private var allowICloud = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var status = PhotoAccess.readWriteStatus()
    @State private var showExplanation = false

    private var mode: PhotoAccessMode { PhotoAccessMode(rawValue: modeRaw) ?? .addOnly }

    var body: some View {
        Section {
            Picker("Access", selection: Binding(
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
            LabeledContent("iOS allows", value: PhotoAccess.statusText(status))
            if mode == .fullLibrary {
                let missing = PhotoAccess.unavailableFeatures(mode: mode, status: status)
                if !missing.isEmpty {
                    Text("Not available with the access iOS gave: " + missing.joined(separator: "; ") + ". In iOS Settings › Privacy & Security › Photos, choose Full Access for this app.")
                        .font(.footnote).foregroundStyle(.orange)
                    Button("Open iOS Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            }
            // Cull has its own iCloud switch (Cull Settings): this one is named for what it covers.
            Toggle("Download iCloud Originals for RAW Pairing and Editing", isOn: $allowICloud)
            PhotoSafetyLink()
        } header: {
            Text("Library access").sectionLabel()
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add to Photos only: this app can add photos but can't see your library. Full access to Photos: imports can go into an album, and photos you already have are recognized. Nothing leaves this device.")
                DisclosureGroup("Learn More") {
                    Text("With full access to Photos the app reads album names and each item's file name, dates, size, Favorite and edit state. It reads image data only for photos you ask it to pair or cull. With iCloud originals on, iCloud Photos (not this app) fetches an original when RAW pairing or the photo editor needs it. Cull has its own switch for this.")
                }
            }
        }
        .alert("Full Access to Photos", isPresented: $showExplanation) {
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
            Text("iOS will ask for access to your photos; choose Full Access. The app then reads album names and each item's file name, dates, size, Favorite and edit state to put imports in an album and to recognize photos already in your library. It reads image data only for photos you ask it to pair or analyze. The app works offline: nothing is sent anywhere.")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { status = PhotoAccess.readWriteStatus() }
        }
        .onAppear { status = PhotoAccess.readWriteStatus() }

        Section {
            DestinationLine(prefix: "New items go to", text: ImportDestinationSummary.current(ImportOptions()))
            AlbumChoiceRows(importer: importer, showPicker: $showAlbumPicker)
        } header: {
            Text("Album").sectionLabel()
        } footer: {
            Text("Used for everything this app adds to Photos.")
        }

        if PhotoAccess.hasFullLibrary() {
            Section {
                LabeledContent("Photos checked", value: importer.libraryIndexStatus)
                if importer.libraryIndexPaused {
                    Text("Paused while an import adds to Photos; it goes on afterwards.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let progress = importer.libraryIndexProgress {
                    HStack {
                        ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                        Button("Stop") { importer.cancelLibraryIndex() }
                    }
                } else {
                    Button("Check again now") { importer.updateLibraryIndex() }
                }
            } header: {
                Text("\u{201C}Already in Photos\u{201D}").sectionLabel()
            } footer: {
                Text("A list of your library's file names and dates, kept on this device. A card is checked against the Photos items from its own dates, so imports never wait for this list.")
            }
        }
    }
}

/// Settings › Privacy: the offline guarantee and what every permission and connection is used for.
struct PrivacyView: View {
    @State private var status = PhotoAccess.readWriteStatus()
    @State private var refusedCount = 0

    @ViewBuilder
    private var privacyPills: some View {
        StatusPill(text: "\(refusedCount) blocked attempts", tone: .success, symbol: "shield.lefthalf.filled")
        StatusPill(text: "Photos: \(PhotoAccess.statusText(status))", tone: .neutral, symbol: "photo")
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    IconTile(symbol: "lock.shield.fill", tint: .green, size: 56, solid: true)
                    Text("Offline by design").font(.title2.weight(.bold))
                    Text("This app never connects to the internet. Every connection is checked first and allowed only to local addresses: your camera's own Wi-Fi or this device's hotspot. There are no accounts, analytics, crash reporters or web views, and automated tests check the code for this on every build.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    // Side by side when both fit; stacked otherwise (never cut off).
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Spacing.s) { privacyPills }
                        VStack(alignment: .leading, spacing: Spacing.s) { privacyPills }
                    }
                }
                .padding(.vertical, Spacing.s)
            }
            Section {
                PrivacyRow(icon: "wifi", title: "Local network",
                           detail: "Talks to the Ricoh GR IV, OM-3/OM-5 and DJI Osmo Action 6 at their local addresses, and lets the Sony send to this device. Only local addresses are accepted, never over cellular.")
                PrivacyRow(icon: "dot.radiowaves.left.and.right", title: "Bluetooth",
                           detail: "Wakes the Ricoh's Wi-Fi and reads its battery; remote-controls the DJI and asks it for its Wi-Fi details (the password is never stored or logged in full). Other Bluetooth devices are ignored and their names are not logged. The app keeps the identifier of the camera you pick and, for the DJI, a random pairing identifier made once on this device.")
                PrivacyRow(icon: "wifi.router", title: "Joining camera Wi-Fi",
                           detail: "The app can ask iOS to join the Ricoh's or DJI's Wi-Fi for you (you confirm each time); the network is forgotten when the app leaves the foreground.")
                PrivacyRow(icon: "photo.on.rectangle", title: "Your photo library",
                           detail: "By default never read: saving uses \"Add to Photos only\", so the app can add but can't see or change anything. With full access to Photos (your choice) it reads album names and each item's file name, dates, size, Favorite and edit state, on this device only.")
                PrivacyRow(icon: "camera.aperture", title: "RAW pairing (off unless you turn it on)",
                           detail: "Needs Photos access. With Limited Access and no photos selected, the app sees only the photos it added itself. It copies a replaced JPEG's Favorite, hidden state, location and date (on iOS 27 also caption, keywords and rating) to the new RAW+JPEG item, and deletes the replaced JPEG only after iOS asks you.")
                PrivacyRow(icon: "camera", title: "Camera",
                           detail: "Only to scan the QR code your camera shows, and (as iOS requires) to read from a camera or card reader on USB. Nothing is recorded.")
                PrivacyRow(icon: "folder", title: "Files",
                           detail: "Transferred files stay in this app's own folder (\(AppIdentity.filesPath())). Deleting the app deletes them.")
                PrivacyRow(icon: "location.slash", title: "Location", detail: "Not used.")
            } header: {
                Text("What each permission is for").sectionLabel()
            }
            Section {
                Text("Settings › Privacy & Security › App Privacy Report should list no website or domain for this app. You can also turn off Cellular Data for it in Settings › Cellular.")
                    .font(.subheadline)
            } header: {
                Text("Check it yourself").sectionLabel()
            }
        }
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            status = PhotoAccess.readWriteStatus()
            refusedCount = NetworkPolicyLog.shared.lines.count
        }
    }
}

/// One line of the Privacy page.
struct PrivacyRow: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            Image(systemName: icon)
                .font(.body)
                .frame(width: 28)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .combine)
    }
}
