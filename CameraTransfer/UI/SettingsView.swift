import SwiftUI
import UIKit

/// Pages pushed inside Settings.
enum SettingsRoute: Hashable {
    case privacy
    case photoSafety
    case photosAccess
    case rawPairing
    case culling
    case sonyReceiver
    case downloadHistory
    case diagnostics

    @MainActor @ViewBuilder
    func destination(app: AppModel) -> some View {
        switch self {
        case .privacy:
            PrivacyView()
        case .photoSafety:
            PhotoSafetyView()
        case .photosAccess:
            PhotosAccessPage(importer: app.importer)
        case .rawPairing:
            Form { RawPairingSettingsSection() }
                .navigationTitle("RAW pairing")
                .navigationBarTitleDisplayMode(.inline)
        case .culling:
            Form { CullSettingsSection() }
                .navigationTitle("Culling")
                .navigationBarTitleDisplayMode(.inline)
        case .sonyReceiver:
            SonyReceiverSettings(ftpController: app.ftpController)
        case .downloadHistory:
            DownloadHistoryPage()
        case .diagnostics:
            DiagnosticsScreen(app: app)
        }
    }
}

/// Settings, grouped: privacy first, then auto-transfer, Photos, cameras, and Diagnostics last.
struct SettingsView: View {
    let app: AppModel
    @AppStorage(SettingsKey.exportAfterDownload) private var exportAfterDownload = false
    @AppStorage(AutoTransferSettings.allowUnknownCameraBatteryKey) private var allowUnknownCameraBattery = true
    @AppStorage(AutoTransferSettings.keepCopyKey) private var keepCopy = false
    @AppStorage(SettingsKey.photoAccessMode) private var photoMode = PhotoAccessMode.addOnly.rawValue
    @AppStorage(SettingsKey.rawPairingEnabled) private var rawPairingEnabled = false

    var body: some View {
        Form {
            Section {
                NavigationLink(value: SettingsRoute.privacy) {
                    HStack(spacing: Spacing.m) {
                        IconTile(symbol: "lock.shield.fill", tint: .green, size: 40, solid: true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Privacy").font(.headline)
                            Text("Works offline. Never connects to the internet.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, Spacing.xs)
                }
                NavigationLink(value: SettingsRoute.photoSafety) {
                    SettingsLabel(title: "What This App Can Do to Your Photos", symbol: "checkmark.shield.fill", tint: .green)
                }
            }

            Section {
                AutoTransferModePicker(cameraBattery: .unknown, showsDecision: false)
                Toggle("Allow when the camera's battery is unknown", isOn: $allowUnknownCameraBattery)
                Toggle("Keep a copy in the app's folder", isOn: $keepCopy)
            } header: {
                Text("Auto-transfer")
            } footer: {
                Text("Auto-transfer sends only the full-size JPEG of each new shot to Photos, never RAW or video, and never shots that were already on the card. A charging phone always passes the phone check. The OM-3 and OM-5 don't report their battery, so the second switch decides for them. Without a copy, the app's own file is deleted once it is safely in Photos. Works only while the app is open.")
            }

            Section {
                Toggle("Save Wi-Fi Downloads to Photos", isOn: Binding(
                    get: { _ = exportAfterDownload; return WirelessDestination.current().destination == .photos },
                    set: { WirelessDestination.choose($0 ? .photos : .appOnly); exportAfterDownload = $0 }))
                NavigationLink(value: SettingsRoute.photosAccess) {
                    LabeledContent {
                        Text(PhotoAccessMode(rawValue: photoMode)?.label ?? "Add only")
                    } label: {
                        SettingsLabel(title: "Library access and album", symbol: "photo.on.rectangle", tint: .orange)
                    }
                }
                NavigationLink(value: SettingsRoute.rawPairing) {
                    LabeledContent {
                        Text(rawPairingEnabled ? "On" : "Off")
                    } label: {
                        SettingsLabel(title: "RAW pairing", symbol: "camera.aperture", tint: .indigo)
                    }
                }
                NavigationLink(value: SettingsRoute.culling) {
                    SettingsLabel(title: "Culling", symbol: "rectangle.stack", tint: .teal)
                }
            } header: {
                Text("Photos")
            }

            Section {
                NavigationLink(value: SettingsRoute.sonyReceiver) {
                    SettingsLabel(title: "Sony A7CR receiver", symbol: "antenna.radiowaves.left.and.right", tint: .blue)
                }
                NavigationLink(value: SettingsRoute.downloadHistory) {
                    SettingsLabel(title: "Download history", symbol: "clock.arrow.circlepath", tint: .gray)
                }
            } header: {
                Text("Cameras")
            }

            Section {
                NavigationLink(value: SettingsRoute.diagnostics) {
                    SettingsLabel(title: "Diagnostics", symbol: "stethoscope", tint: .gray)
                }
            } footer: {
                Text("Logs, raw battery values, camera addresses and refused connections, for troubleshooting.")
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
}

/// Settings › Library access and album.
struct PhotosAccessPage: View {
    let importer: ImporterModel
    @State private var showAlbumPicker = false

    var body: some View {
        Form {
            PhotoAccessSettingsSection(importer: importer, showAlbumPicker: $showAlbumPicker)
        }
        .navigationTitle("Library access")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showAlbumPicker) {
            PhotoAlbumPicker { _ in }
        }
    }
}

/// Settings › Sony A7CR receiver (FTP port, user and password).
struct SonyReceiverSettings: View {
    let ftpController: FTPServerController
    @AppStorage(SettingsKey.ftpPort) private var ftpPort = AppDefaults.ftpPort
    @AppStorage(SettingsKey.ftpUsername) private var ftpUsername = AppDefaults.ftpUsername
    @AppStorage(SettingsKey.ftpPassword) private var ftpPassword = ""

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
                field("Port", text: portText, prompt: "2121", keyboard: .numberPad)
                field("User", text: $ftpUsername, prompt: "camera", keyboard: .asciiCapable)
                field("Password", text: $ftpPassword, prompt: "password", keyboard: .asciiCapable)
                Button("Make a new password") {
                    ftpPassword = AppDefaults.randomPassword()
                    ftpController.refreshInfo()
                }
            } footer: {
                Text(ftpController.isRunning
                     ? "The receiver is on. Changes apply after you turn it off and on again."
                     : "Use a port between 1024 and 65535. The password keeps other devices on the same network out.")
            }
        }
        .navigationTitle("Sony A7CR receiver")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func field(_ title: String, text: Binding<String>, prompt: String, keyboard: UIKeyboardType) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(prompt, text: text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
                .font(.body.monospaced())
        }
    }
}

/// Settings › Download history: make a camera's files show as new again.
struct DownloadHistoryPage: View {
    @State private var message: String?
    @State private var pending: CameraModel?

    var body: some View {
        Form {
            Section {
                ForEach(CameraModel.wifiCameras) { camera in
                    Button("Forget history of the \(camera.displayName)") {
                        pending = camera
                    }
                }
            } footer: {
                Text("The app remembers which files it downloaded, so they don't show as new again. Forgetting it changes nothing on the camera or in Photos.")
            }
            if let message {
                Section { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Download history")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Forget the download history?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { camera in
            Button("Forget", role: .destructive) {
                LibraryStore.shared.resetIndex(for: camera)
                message = "All files on the \(camera.displayName) will show as new on the next Connect."
                pending = nil
            }
        } message: { camera in
            Text("All files on the \(camera.displayName) will show as new again.")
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
                Text("For testing in the Simulator with tools/mock_cameras.py use http://127.0.0.1:8001 (Ricoh) and http://127.0.0.1:8002 (OM System). Only local addresses are accepted.")
            case .om5:
                Text("Assumed to be the same as the OM-3's (not yet tried on an OM-5).")
            case .djiAction6:
                Text("The camera's address on its own Wi-Fi, used for HTTP and the UDP file-list session (beta).")
            default:
                EmptyView()
            }
        }
    }
}
