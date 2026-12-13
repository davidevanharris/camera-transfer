import SwiftUI

/// One Wi-Fi camera's page: connect, the photos on its card (Photos-style grid), auto-transfer
/// and setup help. Battery and connection stay pinned at the top (CameraStatusHeader). Logs and raw
/// protocol values live in Troubleshooting (the ••• menu).
struct CameraBrowserView: View {
    @Bindable var model: CameraBrowserViewModel
    /// Secondary action: "Import from a card or USB" opens the Import tab (nil hides it).
    var openImporter: (() -> Void)? = nil
    /// DJI only: the Bluetooth remote (R SDK) shown as the "Remote control" card.
    var djiRemote: DJIRemoteController? = nil
    @State private var showInstructions = true
    @State private var showDiagnostics = false
    @State private var showScanner = false

    @AppStorage(PhotoGridDensity.key) private var density = PhotoGridDensity.defaultLevel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                if model.camera == .djiAction6 {
                    DJIIntroCard(openImporter: openImporter)
                    if let djiRemote {
                        DJIRemoteCard(remote: djiRemote,
                                      mediaBusy: model.isConnected || model.connection == .connecting || model.autoTransfer.isRunning)
                    }
                }
                connectionCard
                if case .needsManualJoin(let ssid, let passphrase, let reason) = model.connection {
                    ManualJoinCard(ssid: ssid, passphrase: passphrase, reason: reason) {
                        model.connectWithoutBluetooth()
                    }
                }
                AutoTransferCard(model: model)
                if !model.isConnected {
                    setupGuide
                }
                if model.isConnected {
                    photosSection
                }
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.top, Spacing.m)
            .padding(.bottom, Spacing.xxl)
        }
        .background(Color.dsBackground)
        .navigationTitle(model.camera.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomBar
        }
        .sheet(isPresented: $showDiagnostics) {
            NavigationStack {
                CameraDiagnosticsView(model: model)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showDiagnostics = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showScanner) {
            CameraQRScannerSheet(camera: model.camera, log: { model.appendLog($0) }, onJoin: joinHandler) {
                showScanner = false
            }
        }
        .onChange(of: model.connection) { _, newValue in
            if case .connected = newValue {
                withAnimation { showInstructions = false }
            }
        }
    }

    /// OM System: a scanned Wi-Fi QR code can be joined. Ricoh's QR code is only a download link.
    private var joinHandler: ((CameraQRCredentials) -> Void)? {
        model.camera == .ricoh || model.camera == .djiAction6 ? nil : { credentials in
            showScanner = false
            model.joinFromQRCode(credentials)
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if model.isConnected && !model.photos.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Button(model.isSelecting ? "Done" : "Select") {
                    model.isSelecting.toggle()
                    if !model.isSelecting { model.selection = [] }
                }
                .fontWeight(model.isSelecting ? .semibold : .regular)
                .disabled(model.isDownloading)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                if model.isSelecting {
                    Button { model.selectAllVisible() } label: { Label("Select all", systemImage: "checkmark.circle") }
                        .disabled(model.isDownloading)
                }
                if model.camera != .ricoh && model.camera != .djiAction6 {
                    Button { showScanner = true } label: { Label("Scan the camera's QR code", systemImage: "qrcode.viewfinder") }
                        .disabled(model.isBusy)
                }
                if let openImporter, model.camera != .djiAction6 {
                    Button(action: openImporter) { Label("Import from a card or USB", systemImage: "sdcard") }
                }
                Section {
                    Button { showDiagnostics = true } label: { Label("Troubleshooting", systemImage: "stethoscope") }
                }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
        }
    }

    // MARK: Connection

    private var connectHint: String {
        switch model.camera {
        case .ricoh: return "Turns on the camera's Wi-Fi over Bluetooth and joins it."
        case .djiAction6: return "Asks the camera for its Wi-Fi over Bluetooth and joins it. Beta."
        default: return "Join the camera's Wi-Fi in iOS Settings first, or scan its QR code."
        }
    }

    @ViewBuilder
    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            switch model.connection {
            case .idle, .needsManualJoin:
                Footnote(connectHint)
                directConnectButton
                if model.camera != .ricoh && model.camera != .djiAction6 {
                    Button {
                        showScanner = true
                    } label: {
                        Label("Scan the camera's QR code", systemImage: "qrcode.viewfinder")
                    }
                    .buttonStyle(.dsSecondary)
                    .disabled(model.isBusy)
                }
            case .connecting:
                ProgressRow(title: model.stage ?? "Connecting to the camera…", detail: bluetoothStage)
                if model.camera == .djiAction6 && model.djiApprovalPending {
                    Banner(kind: .permission, title: "Confirm on the camera",
                           message: "The camera asks you to allow this device on its screen.")
                }
                directConnectButton
            case .failed(let message):
                Banner(kind: .error, title: "Couldn't connect", message: message)
                directConnectButton
            case .connected(let description):
                HStack(spacing: Spacing.m) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(description).font(.headline)
                        Text(model.newPhotos.isEmpty ? "\(model.photos.count) files · all downloaded"
                             : "\(model.photos.count) files · \(model.newPhotos.count) new")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Spacer(minLength: Spacing.s)
                    Button {
                        model.connect()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                    }
                    .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                    .disabled(model.isBusy)
                    .accessibilityLabel("Refresh")
                    Button("Disconnect") { model.disconnect() }
                        .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                        .disabled(model.isDownloading)
                }
            }
            if model.autoTransfer.isRunning {
                Banner(kind: .info, message: "Auto-transfer is using the camera. Stop it to browse and download yourself.")
            }
        }
        .dsCard()
    }

    private var bluetoothStage: String? {
        switch model.camera {
        case .ricoh: return "Bluetooth: \(RicohBLE.shared.stage.label)"
        case .djiAction6: return DJIBLE.shared.stage.label
        default: return nil
        }
    }

    @ViewBuilder
    private var directConnectButton: some View {
        if (model.camera == .ricoh || model.camera == .djiAction6) && !model.isConnected {
            Button("Already on the camera's Wi-Fi? Connect directly") {
                model.connectWithoutBluetooth()
            }
            .font(.subheadline)
            .frame(minHeight: HitTarget.minimum)
            .disabled(model.isDownloading || model.autoTransfer.isRunning)
        }
    }

    @ViewBuilder
    private var setupGuide: some View {
        switch model.camera {
        case .ricoh:
            RicohPairingView(ble: RicohBLE.shared, isExpanded: $showInstructions)
        case .djiAction6:
            DJIWirelessCard(ble: DJIBLE.shared, isExpanded: $showInstructions)
        default:
            ConnectionInstructionsView(camera: model.camera, isExpanded: $showInstructions)
        }
    }

    // MARK: Photos

    private func count(_ filter: CameraBrowserViewModel.Filter) -> Int {
        switch filter {
        case .all: return model.photos.count
        case .jpeg: return model.photos.filter { $0.kind == .jpeg }.count
        case .raw: return model.photos.filter { $0.kind == .raw }.count
        case .video: return model.photos.filter { $0.kind == .video }.count
        case .newOnly: return model.newPhotos.count
        }
    }

    private func title(_ filter: CameraBrowserViewModel.Filter) -> String {
        filter == .newOnly ? "New" : filter.rawValue
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.s) {
                ForEach(CameraBrowserViewModel.Filter.allCases) { filter in
                    let isOn = model.filter == filter
                    let number = count(filter)
                    if number > 0 || filter == .all || filter == .newOnly {
                        Button {
                            model.filter = filter
                        } label: {
                            HStack(spacing: Spacing.xs) {
                                Text(title(filter))
                                Text("\(number)").foregroundStyle(isOn ? Color.white.opacity(0.8) : Color.secondary)
                            }
                            .font(.subheadline.weight(isOn ? .semibold : .regular).monospacedDigit())
                            .padding(.horizontal, Spacing.m)
                            .frame(minHeight: 36)
                            .foregroundStyle(isOn ? Color.white : Color.primary)
                            .background(isOn ? Color.accentColor : Color.dsFill, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(title(filter)), \(number)")
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var photosSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            filterChips
            if let message = model.statusMessage {
                Banner(kind: model.downloadErrors.isEmpty ? .success : .warning, message: message,
                       onDismiss: { model.statusMessage = nil })
            }
            if !model.downloadErrors.isEmpty {
                errorList
            }
            photoGrid
        }
    }

    private var errorList: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Label("Some files didn't download", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.dsWarning)
            ForEach(Array(model.downloadErrors.prefix(10).enumerated()), id: \.offset) { _, error in
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.downloadErrors.count > 10 {
                Text("and \(model.downloadErrors.count - 10) more")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .dsCard()
    }

    @ViewBuilder
    private var photoGrid: some View {
        let visible = model.filteredPhotos
        if visible.isEmpty {
            EmptyStateView(symbol: model.photos.isEmpty ? "sdcard" : "line.3.horizontal.decrease.circle",
                           title: model.photos.isEmpty ? "The memory card is empty" : "Nothing here",
                           message: model.photos.isEmpty ? nil : "No files match this filter.")
        } else {
            LazyVGrid(columns: PhotoGridDensity.columns(level: density), spacing: PhotoGridDensity.spacing) {
                ForEach(visible) { photo in
                    RemoteThumbnailCell(photo: photo,
                                        loader: model.thumbnails,
                                        isSelecting: model.isSelecting,
                                        isSelected: model.selection.contains(photo.id),
                                        isDownloaded: model.downloadedIDs.contains(photo.id))
                        .onTapGesture {
                            if !model.isDownloading {
                                if !model.isSelecting { model.isSelecting = true }
                                model.toggleSelection(photo)
                            }
                        }
                }
            }
            // Edge to edge, as in Photos; pinch to change the thumbnail size.
            .padding(.horizontal, -Spacing.screen)
            .photoGridPinch(level: $density)
        }
    }

    // MARK: Bottom bar

    private var needsManualJoin: Bool {
        if case .needsManualJoin = model.connection { return true }
        return false
    }

    private var isFailed: Bool {
        if case .failed = model.connection { return true }
        return false
    }

    @ViewBuilder
    private var bottomBar: some View {
        if model.isDownloading {
            DownloadProgressPanel(model: model)
        } else if !model.isConnected && model.connection != .connecting && !model.autoTransfer.isRunning && !needsManualJoin {
            // The main action sits in the thumb zone.
            Button {
                model.connect()
            } label: {
                Label(isFailed ? "Try again" : "Connect", systemImage: isFailed ? "arrow.clockwise" : "wifi")
            }
            .buttonStyle(.dsPrimary)
            .disabled(model.isBusy)
            .padding(Spacing.s)
            .dsFloatingBar(cornerRadius: 33)
            .padding(.horizontal, Spacing.m)
            .padding(.bottom, Spacing.s)
            .dsReadableWidth()
        } else if model.isConnected && !model.photos.isEmpty {
            HStack(spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.isSelecting ? "\(model.selection.count) selected" : "\(model.newPhotos.count) new")
                        .font(.subheadline.weight(.semibold))
                    Text(model.isSelecting ? "Tap photos to choose" : "Not downloaded yet")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .monospacedDigit()
                Spacer(minLength: Spacing.s)
                if model.isSelecting {
                    Button {
                        model.downloadSelected()
                    } label: {
                        Label("Download", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
                    .disabled(model.selection.isEmpty || model.autoTransfer.isRunning)
                } else {
                    Button {
                        model.downloadAllNew()
                    } label: {
                        Label("Download", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
                    .disabled(model.newPhotos.isEmpty || model.autoTransfer.isRunning)
                }
            }
            .padding(.leading, Spacing.l)
            .padding(.trailing, Spacing.s)
            .padding(.vertical, Spacing.s)
            .dsFloatingBar()
            .padding(.horizontal, Spacing.m)
            .padding(.bottom, Spacing.s)
            .dsReadableWidth()
        }
    }
}

/// Merged debug lines of one camera (connection steps, Bluetooth, battery).
enum CameraDiagnostics {
    @MainActor
    static func lines(for model: CameraBrowserViewModel) -> [String] {
        let battery = CameraBatteryStore.shared.logLines(for: model.camera)
        if model.camera == .ricoh {
            return (model.log + RicohBLE.shared.log + battery).sorted()
        }
        if model.camera == .djiAction6 {
            // Bluetooth, datalink and HTTP lines (millisecond stamps) merged with the connect steps
            // and the battery lines (all start with an HH:mm:ss stamp).
            return DebugLogMerge.merge(DebugLogMerge.merge(model.log, DJIBLE.shared.log), battery)
        }
        return battery.isEmpty ? model.log : (model.log + battery).sorted()
    }

    @MainActor
    static func clear(_ model: CameraBrowserViewModel) {
        model.log = []
        CameraBatteryStore.shared.clearLog(camera: model.camera)
        if model.camera == .ricoh { RicohBLE.shared.clearLog() }
        if model.camera == .djiAction6 { DJIBLE.shared.clearLog() }
    }
}

struct RemoteThumbnailCell: View {
    let photo: RemotePhoto
    let loader: RemoteThumbnailLoader
    let isSelecting: Bool
    let isSelected: Bool
    let isDownloaded: Bool

    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: photo.kind.systemImage)
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
            }
            .clipped()
            .overlay {
                if isSelected {
                    Color.white.opacity(0.25)
                }
            }
            .overlay(alignment: .bottomLeading) {
                // JPEG is the default and gets no badge (as in Photos); RAW, video and others do.
                if photo.kind != .jpeg {
                    Text(photo.kind == .other ? (photo.filename as NSString).pathExtension.uppercased() : photo.kind.label.uppercased())
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.5), in: Capsule())
                        .foregroundStyle(.white)
                        .padding(5)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color.white, isSelected ? Color.accentColor : Color.black.opacity(0.2))
                        .shadow(color: .black.opacity(0.3), radius: 2)
                        .padding(5)
                } else if isDownloaded {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.4), radius: 2)
                        .padding(5)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(photo.filename), \(photo.kind.label)\(isDownloaded ? ", downloaded" : "")")
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(isSelected ? AccessibilityTraits.isSelected : AccessibilityTraits())
            .task(id: photo.id) {
                if image == nil {
                    image = loader.cachedImage(for: photo)
                }
                if image == nil {
                    image = await loader.image(for: photo)
                }
            }
    }
}

struct DownloadProgressPanel: View {
    let model: CameraBrowserViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ProgressRow(title: "Downloading \(min(model.completedCount + 1, model.totalCount)) of \(model.totalCount)",
                        detail: model.currentFileName.map { "\($0) · \(Int(model.currentFileProgress * 100))%" },
                        value: model.overallProgress,
                        onCancel: { model.cancelDownloads() })
        }
        .padding(Spacing.l)
        .dsFloatingBar()
        .padding(.horizontal, Spacing.m)
        .padding(.bottom, Spacing.s)
        .dsReadableWidth()
    }
}
