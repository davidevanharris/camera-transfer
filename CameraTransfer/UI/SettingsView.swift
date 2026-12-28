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
    case privacyOffline
    case autoTransfer
    case importDefaults
    case learn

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
        case .privacyOffline: self = .privacyOffline
        case .autoTransfer: self = .autoTransfer
        case .importDefaults: self = .importDefaults
        case .learn: self = .learn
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
            CullTuningView(model: nil, presentation: .page)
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
        case .privacyOffline:
            PrivacyOfflinePage()
        case .autoTransfer:
            AutoTransferSettingsPage()
        case .importDefaults:
            ImportDefaultsPage()
        case .learn:
            // Learn is a tab: this page only switches to it (Settings closes).
            Color.clear.onAppear { app.openLearnTab() }
        }
    }
}

/// Settings, grouped: privacy first, then getting photos in, Cull, cameras, help, and Advanced (rarely
/// used switches) last. Each setting has a one-line explanation; a search field finds any of them.
struct SettingsView: View {
    let app: AppModel
    @AppStorage(SettingsKey.photoAccessMode) private var photoMode = PhotoAccessMode.addOnly.rawValue
    @AppStorage(SettingsKey.rawPairingEnabled) private var rawPairingEnabled = false
    @AppStorage(AutoTransferSettings.modeKey) private var autoMode: AutoTransferMode = .manual
    @AppStorage(ShellAppearance.key) private var appearance = ShellAppearance.system
    @State private var query = ShellSamples.settingsQuery
    @State private var showWelcome = false
    @State private var showShortcuts = false
    @State private var showWhatsNew = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let _ = SampleTicker.watch()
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
            SettingsUndo.record(key: AutoTransferSettings.modeKey, title: "Auto-Transfer: \(new.menuTitle)") {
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
            NavigationLink(value: SettingsRoute.privacyOffline) {
                HStack(spacing: Spacing.m) {
                    if !typeSize.isAccessibilitySize {
                        IconTile(symbol: "lock.shield.fill", tint: .green, size: 40, solid: true)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Privacy & Offline Use").font(.headline)
                        Text("What this app can change")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, Spacing.xs)
            }
        }

        // Hidden while the app is dark only (Instrument look); the stored choice is kept.
        if InstrumentTheme.offersAppearanceChoice {
        Section {
            if typeSize.isAccessibilitySize {
                Picker("Appearance", selection: $appearance) {
                    ForEach(ShellAppearance.allCases) { Text($0.shortTitle).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } else {
                Picker("Appearance", selection: $appearance) {
                    ForEach(ShellAppearance.allCases) { Text($0.shortTitle).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings.appearance")
            }
        } header: {
            Text(SettingsEntry.Group.appearance.rawValue).sectionLabel()
        } footer: {
            Text(SettingsCatalog.explanation(SettingsCatalog.appearance))
        }
        }

        Section {
            NavigationLink(value: SettingsRoute.importDefaults) {
                SettingsLabel(title: "Import Defaults", symbol: "square.and.arrow.down", tint: .dsAccent)
            }
            NavigationLink(value: SettingsRoute.autoTransfer) {
                LabeledContent {
                    Text(autoMode == .manual ? "Off" : "On")
                } label: {
                    SettingsLabel(title: "Auto-Transfer", symbol: "bolt.fill", tint: .yellow)
                }
            }
            NavigationLink(value: SettingsRoute.photosAccess) {
                LabeledContent {
                    Text(PhotoAccessMode(rawValue: photoMode)?.label ?? PhotoAccessMode.addOnly.label)
                } label: {
                    SettingsLabel(title: "Photos Access & Saving", symbol: "photo.on.rectangle", tint: .orange)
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
                SettingsLabel(title: "Cull Settings", symbol: "rectangle.stack", tint: .teal)
            }
            NavigationLink { LibraryToolsView() } label: {
                SettingsLabel(title: "Library Tools", symbol: "wrench.and.screwdriver", tint: .purple)
            }
            NavigationLink { ResultsSyncPage() } label: {
                SettingsLabel(title: ResultsSyncWording.settingsRow, symbol: "arrow.triangle.2.circlepath", tint: .blue)
            }
        } header: {
            Text(SettingsEntry.Group.importAndCull.rawValue).sectionLabel()
        }

        CreatorCreditSettingsSection()

        Section {
            NavigationLink(value: SettingsRoute.supportedCameras) {
                LabeledContent {
                    Text("Compatibility")
                } label: {
                    SettingsLabel(title: "Cameras", symbol: "camera", tint: .gray)
                }
            }
            NavigationLink { CameraClocksPage() } label: {
                SettingsLabel(title: "Camera Clocks", symbol: "clock.badge.checkmark", tint: .teal)
            }
            // Learn is a tab: this row closes Settings and switches to it.
            Button { app.openLearnTab() } label: {
                SettingsLabel(title: "Learn", symbol: "graduationcap", tint: .green)
            }
            .foregroundStyle(.primary)
            Button { showWhatsNew = true } label: {
                LabeledContent {
                    Text("Version \(appVersion)")
                } label: {
                    SettingsLabel(title: "What's New", symbol: "sparkles", tint: .accentColor)
                }
            }
            .foregroundStyle(.primary)
            NavigationLink(value: SettingsRoute.advanced) {
                SettingsLabel(title: "Advanced", symbol: "slider.horizontal.3", tint: .gray)
            }
        } footer: {
            Text("Advanced: camera receiver, camera addresses, logs and troubleshooting.")
        }

        Section {
            Button { showWelcome = true } label: {
                SettingsLabel(title: "Show the Welcome Again", symbol: "hand.wave", tint: .accentColor)
            }
            .foregroundStyle(.primary)
            // iPad, or any device with a hardware keyboard attached.
            if UIDevice.current.userInterfaceIdiom == .pad || HardwareKeyboard.shared.isConnected {
                Button { showShortcuts = true } label: {
                    SettingsLabel(title: "Keyboard Shortcuts", symbol: "keyboard", tint: .gray)
                }
                .foregroundStyle(.primary)
            }
        } header: {
            Text(SettingsEntry.Group.help.rawValue).sectionLabel()
        }
    }

    @ViewBuilder
    private var searchResults: some View {
        let results = SettingsCatalog.search(query)
            .filter { InstrumentTheme.offersAppearanceChoice || $0.id != SettingsCatalog.appearance }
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
                Text(results.count == 1 ? "1 setting" : "\(results.count) settings").sectionLabel()
            }
        }
    }

    @ViewBuilder
    private func result(_ entry: SettingsEntry) -> some View {
        switch entry.place {
        case .page(.learn):
            // Learn is a tab: the result closes Settings and switches to it.
            Button { app.openLearnTab() } label: {
                SettingText(title: entry.title, explanation: entry.explanation, path: SettingsCatalog.path(entry))
            }
            .foregroundStyle(.primary)
        case .page(let page):
            NavigationLink(value: SettingsRoute(page)) {
                SettingText(title: entry.title, explanation: entry.explanation, path: SettingsCatalog.path(entry))
            }
        case .inline:
            switch entry.id {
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
            Section {
                WifiToPhotosToggle()
            }
            PhotoAccessSettingsSection(importer: importer, showAlbumPicker: $showAlbumPicker)
        }
        .dsInlineTitle("Photos Access & Saving")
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
    /// Kept in the Keychain (not UserDefaults): loaded when the screen opens, saved on every change.
    @State private var ftpPassword = AppDefaults.ftpPasswordValue()
    @Environment(\.dynamicTypeSize) private var typeSize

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
                    AppDefaults.setFTPPassword(ftpPassword)
                    ftpController.refreshInfo()
                }
            } footer: {
                Text(ftpController.isRunning
                     ? "The receiver is on. Changes apply after you turn it off and on again."
                     : "Use a port between 1024 and 65535. The password keeps other devices on the same network out.")
            }
        }
        .navigationTitle("Camera Receiver")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: ftpPassword) { _, newValue in
            AppDefaults.setFTPPassword(newValue)
        }
    }

    /// Label and value side by side; at accessibility sizes the label goes above the value (design rule
    /// 8), so neither is broken mid-word or cut off.
    @ViewBuilder
    private func field(_ title: String, text: Binding<String>, prompt: String, keyboard: UIKeyboardType) -> some View {
        let input = TextField(prompt, text: text)
            .keyboardType(keyboard)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(.body.monospaced())
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
                input
            }
        } else {
            HStack {
                Text(title).lineLimit(1).fixedSize()
                Spacer()
                input.multilineTextAlignment(.trailing)
            }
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
        .dsInlineTitle("Reset Download History")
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
                    .foregroundStyle(Color.dsDanger)
            }
        } header: {
            Text(camera.displayName).sectionLabel()
        } footer: {
            switch camera {
            case .olympus:
                #if targetEnvironment(simulator)
                // Developer note, Simulator builds only: the mock cameras in tools/ listen on this Mac.
                Text("Simulator: use the local addresses of the mock cameras in tools/mock_cameras.py. Only local addresses are accepted.")
                #else
                Text("The camera\u{2019}s address on its own Wi-Fi. Only local addresses are accepted.")
                #endif
            case .om5:
                Text("Assumed to be the same as the OM-3's (not yet tried on an OM-5).")
            case .djiAction6:
                Text("The camera\u{2019}s address on its own Wi-Fi. Only local addresses are accepted.")
            default:
                EmptyView()
            }
        }
    }
}
