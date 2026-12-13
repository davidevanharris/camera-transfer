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
                    if granted { self?.configure() } else { self?.showMessage("Camera access was not allowed. Allow it in Settings > Privacy & Security > Camera.") }
                }
            }
        default:
            showMessage("Camera access was not allowed. Allow it in Settings > Privacy & Security > Camera.")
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

// MARK: - Camera QR card

/// "Scan camera QR code": shows the raw payload (text and hex), logs it, keeps the last one, and for
/// OM System codes offers to join the camera's Wi-Fi.
struct CameraQRCard: View {
    let camera: CameraModel
    let log: (String) -> Void
    /// Called with decoded credentials when the user taps Join (nil hides the button).
    var onJoin: ((CameraQRCredentials) -> Void)? = nil

    @State private var showScanner = false
    @State private var payload: String?

    private var storageKey: String { "lastCameraQRPayload.\(camera.rawValue)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                showScanner = true
            } label: {
                Label("Scan camera QR code", systemImage: "qrcode.viewfinder")
            }
            .buttonStyle(.bordered)

            if let payload {
                let credentials = CameraQRCode.parse(payload)
                Text("The code may contain a password or pairing secret for your own camera. Share it only with people you trust.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                if let credentials {
                    Text("\(credentials.format) code: Wi-Fi \"\(credentials.ssid)\"")
                        .font(.footnote.bold())
                    if let onJoin {
                        Button("Join \"\(credentials.ssid)\"") { onJoin(credentials) }
                            .buttonStyle(.borderedProminent)
                    }
                }
                Text(payload)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                Text(CameraQRCode.hex(payload))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                HStack {
                    Button("Copy") { UIPasteboard.general.string = payload + "\n" + CameraQRCode.hex(payload) }
                    ShareLink(item: payload + "\nhex: " + CameraQRCode.hex(payload)) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                }
                .font(.footnote)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        .onAppear {
            payload = UserDefaults.standard.string(forKey: storageKey)
        }
        .sheet(isPresented: $showScanner) {
            NavigationStack {
                QRScannerView { found in
                    payload = found
                    UserDefaults.standard.set(found, forKey: storageKey)
                    let format = CameraQRCode.parse(found)?.format ?? "unrecognised format"
                    log("Camera QR code (\(format)): \(found)")
                    log("Camera QR code hex: \(CameraQRCode.hex(found))")
                    showScanner = false
                }
                .ignoresSafeArea()
                .navigationTitle("Scan the camera's QR code")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showScanner = false }
                    }
                }
            }
        }
    }
}
