import SwiftUI

struct SettingsView: View {
    @AppStorage(SettingsKey.ftpPort) private var ftpPort = AppDefaults.ftpPort
    @AppStorage(SettingsKey.ftpUsername) private var ftpUsername = AppDefaults.ftpUsername
    @AppStorage(SettingsKey.ftpPassword) private var ftpPassword = ""
    @AppStorage(SettingsKey.exportAfterDownload) private var exportAfterDownload = false
    @AppStorage(AutoTransferSettings.allowUnknownCameraBatteryKey) private var allowUnknownCameraBattery = true
    @AppStorage(AutoTransferSettings.keepCopyKey) private var keepCopy = false

    let ftpController: FTPServerController
    let importer: ImporterModel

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
                Text("Default: both phone and camera above 75%. Battery saver: above 90%. Gonna charge soon: above 25%. A charging phone always passes the phone check. Auto-transfer sends only the full-size JPEG of each new shot (no RAW, no video) and adds it to Photos (add-only access unless you chose Full library access, then into the chosen album); shots already on the card when you switch auto mode on are never imported. \"Allow when camera battery is unknown\" matters for the OM-3 and OM-5 (and for a Ricoh or DJI whose battery was not reported; the DJI Osmo Action 6 reports it only in status pushes over Bluetooth or its Wi-Fi session, and may not send one). With \"Keep a copy\" off, the app's own copy is deleted after it is safely in Photos; if adding to Photos fails, the file is kept. Auto-transfer runs only while the app is open: iOS drops the camera Wi-Fi about a minute after the app leaves the foreground.")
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
                Toggle("After download, also add to Photos", isOn: $exportAfterDownload)
            } header: {
                Text("Photos")
            } footer: {
                Text("Adding uses \"Add Photos Only\" permission unless you chose Full library access below, turned on RAW pairing, or cull photos already in Photos.")
            }

            PhotoAccessSettingsSection(importer: importer)

            RawPairingSettingsSection()

            CullSettingsSection()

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

            // One Privacy section: offline guarantee, then what each permission is used for.
            OfflineByDesignSection()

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
                Text("For testing in the Simulator with tools/mock_cameras.py use http://127.0.0.1:8001 (Ricoh) and http://127.0.0.1:8002 (OM System). Only local IP addresses are accepted.")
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
