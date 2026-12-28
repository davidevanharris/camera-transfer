import SwiftUI
import UIKit
import AVFoundation

/// Header for shared logs: app version, iOS version, device model.
enum DiagnosticsInfo {
    static var deviceModelIdentifier: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    @MainActor
    static var header: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return """
        Photo Super App(le Photos on Steroids) \(short) (\(build))
        \(UIDevice.current.systemName) \(UIDevice.current.systemVersion), \(deviceModelIdentifier)
        Shared \(ISO8601DateFormatter().string(from: Date()))
        """
    }

    @MainActor
    static func shareText(title: String, lines: [String]) -> String {
        header + "\n" + title + " (\(lines.count) lines)\n\n" + lines.joined(separator: "\n")
    }
}

// MARK: - QR scanner

/// Camera-based QR scanner (AVFoundation). Shows a message instead where no camera is available
/// (Simulator) or access was refused.
struct QRScannerView: UIViewControllerRepresentable {
    let onFound: (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerController {
        let controller = QRScannerController()
        controller.onFound = onFound
        return controller
    }

    func updateUIViewController(_ controller: QRScannerController, context: Context) {
        controller.onFound = onFound
    }
}

final class QRScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onFound: ((String) -> Void)?
    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var delivered = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { [weak self] in
                    if granted { self?.configure() } else { self?.showMessage("Camera access was not allowed. Allow it in Settings › Privacy & Security › Camera.") }
                }
            }
        default:
            showMessage("Camera access was not allowed. Allow it in Settings › Privacy & Security › Camera.")
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let session = self.session
        DispatchQueue.global(qos: .userInitiated).async {
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configure() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            showMessage("No camera is available on this device (for example in the Simulator).")
            return
        }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            showMessage("This device cannot scan QR codes.")
            return
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        if output.availableMetadataObjectTypes.contains(.qr) {
            output.metadataObjectTypes = [.qr]
        }
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer
        let session = self.session
        DispatchQueue.global(qos: .userInitiated).async {
            session.startRunning()
        }
    }

    private func showMessage(_ text: String) {
        let label = UILabel()
        label.text = text
        label.textColor = .white
        label.numberOfLines = 0
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
        ])
    }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput,
                                    didOutput metadataObjects: [AVMetadataObject],
                                    from connection: AVCaptureConnection) {
        let payload = metadataObjects
            .compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
            .first
        guard let payload else { return }
        MainActor.assumeIsolated {
            guard !self.delivered else { return }
            self.delivered = true
            self.onFound?(payload)
        }
    }
}

// MARK: - Camera QR code

/// Scans the QR code a camera shows. OM System codes carry the camera's Wi-Fi name and password and
/// can be joined straight away; every code is logged and kept for Troubleshooting.
struct CameraQRScannerSheet: View {
    let camera: CameraModel
    let log: (String) -> Void
    /// Called with decoded credentials when the user taps Join (nil: scan for Troubleshooting only).
    var onJoin: ((CameraQRCredentials) -> Void)?
    let onClose: () -> Void

    @State private var payload: String?

    static func storageKey(_ camera: CameraModel) -> String { "lastCameraQRPayload.\(camera.rawValue)" }

    var body: some View {
        NavigationStack {
            Group {
                if let payload {
                    result(payload)
                } else {
                    QRScannerView { found in
                        payload = found
                        UserDefaults.standard.set(found, forKey: CameraQRScannerSheet.storageKey(camera))
                        let format = CameraQRCode.parse(found)?.format ?? "unrecognised format"
                        log("Camera QR code (\(format)): \(found)")
                        log("Camera QR code hex: \(CameraQRCode.hex(found))")
                    }
                    .ignoresSafeArea()
                }
            }
            .navigationTitle("Scan the Camera's Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", action: onClose)
                }
            }
        }
    }

    @ViewBuilder
    private func result(_ payload: String) -> some View {
        if let credentials = CameraQRCode.parse(payload), let onJoin {
            EmptyStateView(symbol: "wifi",
                           title: "Join \u{201C}\(credentials.ssid)\u{201D}?",
                           message: "The code holds the camera's Wi-Fi details. iOS asks you to confirm joining.") {
                Button("Join and connect") { onJoin(credentials) }
                    .buttonStyle(.dsPrimary)
                Button("Scan again") { self.payload = nil }
                    .buttonStyle(.dsSecondary)
            }
        } else {
            EmptyStateView(symbol: "qrcode",
                           title: "Code saved",
                           message: CameraQRCode.parse(payload) == nil
                               ? "This code isn't a Wi-Fi code the app can join. It is kept in Troubleshooting in case it helps."
                               : "Kept in Troubleshooting.") {
                Button("Done", action: onClose)
                    .buttonStyle(.dsPrimary)
                Button("Scan again") { self.payload = nil }
                    .buttonStyle(.dsSecondary)
            }
        }
    }
}

/// The last QR payload of a camera, as text and hex (it may contain a password: shown only here).
struct CameraQRDiagnosticsSection: View {
    let camera: CameraModel
    @State private var payload: String?

    var body: some View {
        Section {
            if let payload {
                if let credentials = CameraQRCode.parse(payload) {
                    LabeledContent("Format", value: credentials.format)
                    LabeledContent("Wi-Fi", value: credentials.ssid)
                }
                Text(payload).font(.caption.monospaced()).textSelection(.enabled)
                Text(CameraQRCode.hex(payload)).font(.caption2.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                HStack {
                    Button("Copy") { UIPasteboard.general.string = payload + "\n" + CameraQRCode.hex(payload) }
                    Spacer()
                    ShareLink(item: payload + "\nhex: " + CameraQRCode.hex(payload)) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                }
                .buttonStyle(.borderless)
            } else {
                Text("No code scanned yet.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Last scanned QR code").sectionLabel()
        } footer: {
            Text("The code may contain a password or pairing secret for your own camera. Share it only with people you trust.")
        }
        .onAppear { payload = UserDefaults.standard.string(forKey: CameraQRScannerSheet.storageKey(camera)) }
    }
}

// MARK: - Troubleshooting

/// Troubleshooting for one camera: its log, battery readings with raw values, the last QR code.
struct CameraDiagnosticsView: View {
    let model: CameraBrowserViewModel
    @State private var showScanner = false
    @State private var refresh = 0

    var body: some View {
        List {
            Section {
                NavigationLink {
                    ScrollView {
                        DebugLogView(lines: CameraDiagnostics.lines(for: model), title: "\(model.camera.shortName) log",
                                     onClear: { CameraDiagnostics.clear(model) }, startsExpanded: true)
                            .padding()
                    }
                    .navigationTitle("Log")
                    .navigationBarTitleDisplayMode(.inline)
                } label: {
                    LabeledContent("Connection log", value: "\(CameraDiagnostics.lines(for: model).count) lines")
                }
                NavigationLink {
                    CameraBatteryDetails(camera: model.camera)
                        .navigationTitle("Battery Readings")
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Text("Battery readings")
                }
            } footer: {
                Text("If something doesn't work, share the log: it lists each step with technical details, and no photos.")
            }
            CameraQRDiagnosticsSection(camera: model.camera)
                .id(refresh)
            Section {
                Button {
                    showScanner = true
                } label: {
                    Label("Scan the camera's QR code", systemImage: "qrcode.viewfinder")
                }
            }
        }
        .navigationTitle("Troubleshooting")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showScanner, onDismiss: { refresh += 1 }) {
            CameraQRScannerSheet(camera: model.camera, log: { model.appendLog($0) }, onJoin: nil) {
                showScanner = false
            }
        }
    }
}

/// Settings › Diagnostics: every log and raw value in one place.
@MainActor
struct DiagnosticsScreen: View {
    let app: AppModel
    @State private var refused: [String] = []

    var body: some View {
        List {
            Section {
                DiagnosticsReportLink()
            } footer: {
                Text("How the app ended each time, the recent log, and one file to share.")
            }
            Section {
                ForEach(app.orderedBrowsers, id: \.camera) { model in
                    NavigationLink {
                        CameraDiagnosticsView(model: model)
                    } label: {
                        SettingsLabel(title: model.camera.displayName, symbol: model.camera.tileSymbol, tint: .gray)
                    }
                }
                NavigationLink {
                    FTPActivityView(controller: app.ftpController)
                } label: {
                    SettingsLabel(title: "Sony A7CR receiver activity", symbol: CameraModel.sony.tileSymbol, tint: .gray)
                }
                NavigationLink {
                    ScrollView {
                        DebugLogView(lines: ImportLog.shared.lines(), title: "Import Log",
                                     onClear: { ImportLog.shared.clear() }, startsExpanded: true)
                            .padding()
                    }
                    .navigationTitle("Import Log")
                    .navigationBarTitleDisplayMode(.inline)
                } label: {
                    SettingsLabel(title: "Import Log", symbol: "square.and.arrow.down", tint: .gray)
                }
                CullLogSettingsLink()
            } header: {
                Text("Logs").sectionLabel()
            } footer: {
                Text("Logs stay on this device until you share them yourself.")
            }
            Section {
                LabeledContent("Refused connection attempts", value: "\(refused.count)")
                ForEach(Array(refused.suffix(20).enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption2.monospaced()).foregroundStyle(.secondary)
                }
            } header: {
                Text("Network").sectionLabel()
            } footer: {
                Text("The app refuses any connection that isn't to a local address. Each refusal is listed here.")
            }
            Section {
                NavigationLink {
                    Form {
                        ForEach(CameraModel.wifiCameras) { camera in
                            BaseURLSection(camera: camera)
                        }
                    }
                    .navigationTitle("Camera Addresses")
                    .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Text("Camera addresses")
                }
            } footer: {
                Text("Change these only for testing; the cameras use fixed addresses on their own Wi-Fi.")
            }
            Section(header: Text("This device").sectionLabel()) {
                Text(DiagnosticsInfo.header.components(separatedBy: "\n").prefix(2).joined(separator: "\n"))
                    .font(.caption.monospaced()).textSelection(.enabled)
            }
        }
        .navigationTitle("Logs and Troubleshooting")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The same name as the Settings row, shrunk to fit beside Back and Close (it was cut off as "Troubleshooti…").
            ToolbarItem(placement: .principal) {
                Text("Logs and Troubleshooting")
                    .font(.headline.monospaced())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .onAppear { refused = NetworkPolicyLog.shared.lines }
    }
}
