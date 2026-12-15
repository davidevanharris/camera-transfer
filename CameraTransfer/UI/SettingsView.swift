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
    case firmware
    case supportedCameras
    case advanced

    init(_ page: SettingsPage) {
        switch page {
        case .privacy: self = .privacy
        case .photoSafety: self = .photoSafety
        case .photosAccess: self = .photosAccess
        case .rawPairing: self = .rawPairing
        case .culling: self = .culling
        case .sonyReceiver: self = .sonyReceiver
        case .downloadHistory: self = .downloadHistory
        case .diagnostics: self = .diagnostics
        case .firmware: self = .firmware
        case .supportedCameras: self = .supportedCameras
        case .advanced: self = .advanced
        }
    }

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
                .navigationTitle("RAW Pairing")
                .navigationBarTitleDisplayMode(.inline)
        case .culling:
            Form { CullSettingsSection() }
                .navigationTitle("Cull")
                .navigationBarTitleDisplayMode(.inline)
        case .sonyReceiver:
            SonyReceiverSettings(ftpController: app.ftpController)
        case .downloadHistory:
            DownloadHistoryPage()
        case .diagnostics:
            DiagnosticsScreen(app: app)
        case .firmware:
            FirmwarePage()
        case .supportedCameras:
            SupportedCamerasPage()
        case .advanced:
            AdvancedSettingsPage()
        }
    }
}

/// Settings, grouped: privacy first, then getting photos in, Cull, cameras, help, and Advanced (rarely
/// used switches) last. Each setting has a one-line explanation; a search field finds any of them.
struct SettingsView: View {
    let app: AppModel
    @AppStorage(SettingsKey.exportAfterDownload) private var exportAfterDownload = false
    @AppStorage(SettingsKey.photoAccessMode) private var photoMode = PhotoAccessMode.addOnly.rawValue
    @AppStorage(SettingsKey.rawPairingEnabled) private var rawPairingEnabled = false
    @AppStorage(AutoTransferSettings.modeKey) private var autoMode: AutoTransferMode = .manual
    @AppStorage(ShellAppearance.key) private var appearance = ShellAppearance.system
    @State private var query = ShellSamples.settingsQuery
    @State private var showWelcome = false
    @State private var showShortcuts = false
    @State private var showWhatsNew = false

    var body: some View {
        Form {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                sections
            } else {
                searchResults
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Settings")
        .navigationTitle("Settings")
        .onChange(of: autoMode) { old, new in
            SettingsUndo.record(key: AutoTransferSettings.modeKey, title: "Auto-transfer: \(new.menuTitle)") {
                UserDefaults.standard.set(old.rawValue, forKey: AutoTransferSettings.modeKey)
            }
        }
        .onChange(of: appearance) { old, new in
            SettingsUndo.record(key: ShellAppearance.key, title: "Appearance: \(new.title)") {
                UserDefaults.standard.set(old.rawValue, forKey: ShellAppearance.key)
            }
        }
        .sheet(isPresented: $showWelcome) {
            WelcomeView { showWelcome = false }
        }
        .sheet(isPresented: $showShortcuts) {
            KeyboardShortcutsSheet()
        }
        .sheet(isPresented: $showWhatsNew) {
            if let entry = WhatsNew.bundled().first { WhatsNewSheet(entry: entry) }
        }
    }

    @ViewBuilder
    private var sections: some View {
        Section {
            NavigationLink(value: SettingsRoute.privacy) {
                HStack(spacing: Spacing.m) {
                    IconTile(symbol: "lock.shield.fill", tint: .green, size: 40, solid: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Privacy").font(.headline)
                        Text(SettingsCatalog.explanation("privacy"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, Spacing.xs)
            }
            NavigationLink(value: SettingsRoute.photoSafety) {
                SettingsLabel(title: "What This App Can Do to Your Photos", symbol: "checkmark.shield.fill", tint: .green)
            }
        }

        Section {
            Picker("Appearance", selection: $appearance) {
                ForEach(ShellAppearance.allCases) { Text($0.shortTitle).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Appearance")
        } header: {
            Text(SettingsEntry.Group.appearance.rawValue)
        } footer: {
            Text(SettingsCatalog.explanation(SettingsCatalog.appearance))
        }

        Section {
            wifiToPhotosToggle
            AutoTransferModePicker(cameraBattery: .unknown, showsDecision: false)
            NavigationLink(value: SettingsRoute.photosAccess) {
                LabeledContent {
                    Text(PhotoAccessMode(rawValue: photoMode)?.label ?? "Add only")
                } label: {
                    SettingsLabel(title: "Saving to Photos", symbol: "photo.on.rectangle", tint: .orange)
                }
            }
            NavigationLink(value: SettingsRoute.rawPairing) {
                LabeledContent {
                    Text(rawPairingEnabled ? "On" : "Off")
                } label: {
                    SettingsLabel(title: "RAW Pairing", symbol: "camera.aperture", tint: .indigo)
                }
            }
            NavigationLink(value: SettingsRoute.culling) {
                SettingsLabel(title: "Cull Options", symbol: "rectangle.stack", tint: .teal)
            }
        } header: {
            Text(SettingsEntry.Group.importAndCull.rawValue)
        } footer: {
            Text("Auto-transfer runs while this app is open. The OM-3 and OM-5 battery switch and Keep a Copy are under Advanced.")
        }

        Section {
            NavigationLink(value: SettingsRoute.supportedCameras) {
                SettingsLabel(title: "Supported Cameras", symbol: "camera", tint: .gray)
            }
            NavigationLink(value: SettingsRoute.firmware) {
                SettingsLabel(title: "Firmware", symbol: "cpu", tint: .gray)
            }
            Button { showWhatsNew = true } label: {
                LabeledContent {
                    Text("Version \(shortVersion)")
                } label: {
                    SettingsLabel(title: "What's New", symbol: "sparkles", tint: .accentColor)
                }
            }
            .foregroundStyle(.primary)
            NavigationLink(value: SettingsRoute.advanced) {
                SettingsLabel(title: "Advanced", symbol: "slider.horizontal.3", tint: .gray)
            }
        } header: {
            Text(SettingsEntry.Group.cameras.rawValue)
        } footer: {
            Text("Advanced: Sony receiver, the OM-3/OM-5 battery switch, Keep a Copy, Wi-Fi download history and troubleshooting.")
        }

        Section {
            Button { showWelcome = true } label: {
                SettingsLabel(title: "Show the Welcome Again", symbol: "hand.wave", tint: .accentColor)
            }
            .foregroundStyle(.primary)
            Button { showShortcuts = true } label: {
                SettingsLabel(title: "Keyboard Shortcuts", symbol: "keyboard", tint: .gray)
            }
            .foregroundStyle(.primary)
        } header: {
            Text(SettingsEntry.Group.help.rawValue)
        }

        Section {
            LabeledContent("Version", value: appVersion)
        } header: {
            Text("About")
        }
    }

    private var wifiToPhotosToggle: some View {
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

    @ViewBuilder
    private var searchResults: some View {
        let results = SettingsCatalog.search(query)
        if results.isEmpty {
            Section {
                Text("No settings match \u{201C}\(query)\u{201D}").foregroundStyle(.secondary)
            }
        } else {
            Section {
                ForEach(results) { entry in
                    result(entry)
                }
            } header: {
                Text(results.count == 1 ? "1 setting" : "\(results.count) settings")
            }
        }
    }

    @ViewBuilder
    private func result(_ entry: SettingsEntry) -> some View {
        switch entry.place {
        case .page(let page):
            NavigationLink(value: SettingsRoute(page)) {
                SettingText(title: entry.title, explanation: entry.explanation, path: SettingsCatalog.path(entry))
            }
        case .inline:
            switch entry.id {
            case SettingsCatalog.wifiToPhotos:
                wifiToPhotosToggle
            case SettingsCatalog.autoTransfer:
                AutoTransferModePicker(cameraBattery: .unknown, showsDecision: false)
            case SettingsCatalog.appearance:
                Picker(selection: $appearance) {
                    ForEach(ShellAppearance.allCases) { Text($0.title).tag($0) }
                } label: {
                    SettingText(title: entry.title, explanation: entry.explanation)
                }
            case SettingsCatalog.whatsNew:
                Button { showWhatsNew = true } label: {
                    SettingText(title: entry.title, explanation: entry.explanation)
                }
                .foregroundStyle(.primary)
            case SettingsCatalog.welcome:
                Button { showWelcome = true } label: {
                    SettingText(title: entry.title, explanation: entry.explanation)
                }
                .foregroundStyle(.primary)
            case SettingsCatalog.shortcuts:
                Button { showShortcuts = true } label: {
                    SettingText(title: entry.title, explanation: entry.explanation)
                }
                .foregroundStyle(.primary)
            default:
                SettingText(title: entry.title, explanation: entry.explanation)
            }
        }
    }

    private var shortVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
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
        .navigationTitle("Wi-Fi Downloads")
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
