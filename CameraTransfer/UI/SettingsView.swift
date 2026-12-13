import SwiftUI

struct SettingsView: View {
    @AppStorage(SettingsKey.ftpPort) private var ftpPort = AppDefaults.ftpPort
    @AppStorage(SettingsKey.ftpUsername) private var ftpUsername = AppDefaults.ftpUsername
    @AppStorage(SettingsKey.ftpPassword) private var ftpPassword = ""
    @AppStorage(SettingsKey.exportAfterDownload) private var exportAfterDownload = false
    @AppStorage(AutoTransferSettings.allowUnknownCameraBatteryKey) private var allowUnknownCameraBattery = true
    @AppStorage(AutoTransferSettings.keepCopyKey) private var keepCopy = false

    let ftpController: FTPServerController

    @State private var historyMessage: String?

    private var portText: Binding<String> {
        Binding(
            get: { String(ftpPort) },
            set: { newValue in
                let digits = newValue.filter(\.isNumber)
                if let value = Int(digits), value <= 65535 {
                    ftpPort = value
                }
            }
        )
    }

    var body: some View {
        Form {
            Section {
                AutoTransferModePicker(cameraBattery: .unknown, showsDecision: false)
                Toggle("Allow when camera battery is unknown", isOn: $allowUnknownCameraBattery)
                Toggle("Keep a copy in the app folder", isOn: $keepCopy)
            } header: {
                Text("Auto-transfer")
            } footer: {
                Text("Default: both phone and camera above 75%. Battery saver: above 90%. Gonna charge soon: above 25%. A charging phone always passes the phone check. Auto-transfer sends only the full-size JPEG of each new shot (no RAW, no video) and adds it to Photos with add-only access; shots already on the card when you switch auto mode on are never imported. \"Allow when camera battery is unknown\" matters for the OM-3 and OM-5 (and for a Ricoh or DJI whose battery was not reported; the DJI Osmo Action 6 reports it only in status pushes over Bluetooth or its Wi-Fi session, and may not send one). With \"Keep a copy\" off, the app's own copy is deleted after it is safely in Photos; if adding to Photos fails, the file is kept. Auto-transfer runs only while the app is open: iOS drops the camera Wi-Fi about a minute after the app leaves the foreground.")
            }

            ForEach(CameraModel.wifiCameras) { camera in
                BaseURLSection(camera: camera)
            }

            Section {
                HStack {
                    Text("Port")
                    Spacer()
                    TextField("2121", text: portText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .font(.body.monospaced())
                }
                HStack {
                    Text("User name")
                    Spacer()
                    TextField("camera", text: $ftpUsername)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                        .font(.body.monospaced())
                }
                HStack {
                    Text("Password")
                    Spacer()
                    TextField("password", text: $ftpPassword)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                        .font(.body.monospaced())
                }
                Button("Generate new password") {
                    ftpPassword = AppDefaults.randomPassword()
                    ftpController.refreshInfo()
                }
            } header: {
                Text("Sony A7CR FTP server")
            } footer: {
                Text(ftpController.isRunning
                     ? "The server is running. Changes apply after you stop and start it again."
                     : "Use a port between 1024 and 65535. The password protects the server from other devices on the same network.")
            }

            Section {
                Toggle("After download, also add to Photos (add-only)", isOn: $exportAfterDownload)
            } header: {
                Text("Photos")
            } footer: {
                Text("Uses \"Add Photos Only\" permission, so the app cannot see your existing photos. The only exception is RAW pairing below, which is off unless you turn it on.")
            }

            RawPairingSettingsSection()

            Section {
                ForEach(CameraModel.wifiCameras) { camera in
                    Button("Forget download history for \(camera.displayName)") {
                        LibraryStore.shared.resetIndex(for: camera)
                        historyMessage = "All files on the \(camera.displayName) will show as new on the next Connect."
                    }
                }
                if let historyMessage {
                    Text(historyMessage).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Download history")
            }

            Section {
                privacyRow("photo.on.rectangle", "Your photo library",
                           "By default never read: saving to Photos (optional, and used by auto-transfer) uses add-only access, so the app can add new items but cannot see, list or change anything already there.")
                privacyRow("camera.aperture", "RAW pairing (off unless you turn it on)",
                           "Turning it on asks iOS for Photos access. Choose Limited Access and select no photos: iOS then lets the app see only the photos it added itself. It uses that to check whether a field JPEG it added was edited, to copy its favorite, hidden state, location and date (on iOS 27 and later also its caption, keywords and star rating) to the new RAW+JPEG item, and to delete the replaced JPEG, which iOS asks you to confirm. The app refuses to work with Full Access: if you grant it, RAW pairing is blocked and nothing in the app reads your library until you switch to Limited Access; adding photos then works exactly as with add-only access. The identifiers of the photos it added are kept in a small file inside the app.")
                privacyRow("folder", "Files",
                           "Transferred files are stored only in this app's own folder (Files > On My iPhone > Camera Transfer). Deleting the app deletes them.")
                privacyRow("wifi", "Network",
                           "The app only talks to your camera on the local network (plain HTTP to the camera, a UDP and a short TCP connection to the DJI Osmo Action 6 for its file list, or the camera connecting to this phone's FTP server). No internet requests, no analytics, no accounts, no tracking.")
                privacyRow("dot.radiowaves.left.and.right", "Bluetooth",
                           "Used to wake the Ricoh GR IV's Wi-Fi and notice when it is switched on, and to remote-control the DJI Osmo Action 6 and ask it for its Wi-Fi name and password (the password is never stored or logged in full). Other Bluetooth devices are ignored and their names are not logged. The app stores the identifier of the camera you pick and, for the DJI, a random pairing identifier and remote id made once on this iPhone (iOS does not give apps the phone's own Bluetooth address).")
                privacyRow("wifi.router", "Joining camera Wi-Fi",
                           "The app can ask iOS to join the Ricoh's or the DJI's Wi-Fi for you (you confirm each time); the network is forgotten when the app leaves the foreground.")
                privacyRow("location.slash", "Location",
                           "Not used.")
            } header: {
                Text("Privacy")
            }

            Section {
                LabeledContent("Version", value: appVersion)
            } header: {
                Text("About")
            }
        }
        .navigationTitle("Settings")
    }

    private var appVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (\(build))"
    }

    private func urlField(_ title: String, text: Binding<String>) -> some View {
        TextField(title, text: text)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(.body.monospaced())
    }

    @ViewBuilder
    private func validity(for value: String) -> some View {
        if CameraHTTP.parseBaseURL(value) == nil {
            Text("Not a valid address.")
                .font(.footnote)
                .foregroundStyle(.red)
        }
    }

    private func privacyRow(_ icon: String, _ title: String, _ detail: String) -> some View {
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

/// Camera address setting of one Wi-Fi camera.
struct BaseURLSection: View {
    let camera: CameraModel
    @AppStorage private var value: String
    private let defaultValue: String

    init(camera: CameraModel) {
        self.camera = camera
        let fallback = AppDefaults.defaultBaseURL(for: camera) ?? ""
        self.defaultValue = fallback
        self._value = AppStorage(wrappedValue: fallback, AppDefaults.baseURLKey(for: camera) ?? "unusedBaseURL")
    }

    var body: some View {
        Section {
            TextField("Base URL", text: $value)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.body.monospaced())
            if value != defaultValue {
                Button("Reset to \(defaultValue)") { value = defaultValue }
            }
            if CameraHTTP.parseBaseURL(value) == nil {
                Text("Not a valid address.")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text(camera.displayName)
        } footer: {
            switch camera {
            case .olympus:
                Text("For testing in the Simulator with tools/mock_cameras.py use http://localhost:8001 (Ricoh) and http://localhost:8002 (OM System).")
            case .om5:
                Text("Assumed to be the same as the OM-3's (unverified on an OM-5).")
            case .djiAction6:
                Text("The camera's address on its own Wi-Fi, used for HTTP and the UDP file-list session (experimental).")
            default:
                EmptyView()
            }
        }
    }
}
