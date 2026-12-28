import SwiftUI
import UIKit

/// One Wi-Fi camera's page: connect, the photos on its card (Photos-style grid), auto-transfer
/// and setup help. Battery and connection stay pinned at the top (CameraStatusHeader). Logs and raw
/// protocol values live in Troubleshooting (the ••• menu).
struct CameraBrowserView: View {
    @Bindable var model: CameraBrowserViewModel
    /// Firmware, in this page's More menu (set by the camera page's host).
    @Environment(\.openCameraFirmware) private var openFirmware
    @Environment(\.openURL) private var openURL
    /// Compact on iPhone in landscape: the download bar becomes one row so the photos keep the height.
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// Secondary action: "Import from a card or USB" opens the Import tab (nil hides it).
    var openImporter: (() -> Void)? = nil
    /// DJI only: the Bluetooth remote (R SDK) shown as the "Remote control" card.
    var djiRemote: DJIRemoteController? = nil
    /// The connection and auto-transfer sheet, opened from the status line at the top.
    var showDetails: Binding<Bool> = .constant(false)
    @State private var showInstructions = true
    @State private var showDiagnostics = false
    @State private var showScanner = false
    /// Where downloads go (Photos by default for new users; an existing user is asked once).
    @State private var destination = WirelessDestination.current()
    @State private var askDestination = false
    @State private var pendingDownload: PendingDownload?
    /// DJI: asks once whether its videos go to Photos too (they are large).
    @State private var askVideos = false
    @State private var videosToPhotos = false
    @State private var previewID: String?
    @AppStorage(SettingsKey.importAlbumTitle) private var storedAlbumTitle = ""

    enum PendingDownload { case allNew, selected }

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
                CameraWiFiJoinPromptCard(model: model, showsFailure: false)
                // Connected: the photos lead; the connection and auto-transfer are one tap away in the
                // status line's sheet. Not connected: how to connect is the content.
                if !model.isConnected {
                    connectionCard
                    if case .needsManualJoin(let ssid, let passphrase, let reason) = model.connection {
                        ManualJoinCard(ssid: ssid, passphrase: passphrase, reason: reason,
                                       onRetry: model.isBusy ? nil : { model.connect() }) {
                            model.connectWithoutBluetooth()
                        }
                    }
                    AutoTransferCard(model: model)
                    setupGuide
                } else {
                    AutoTransferBanner(model: model)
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
        .shellHasMainButton()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomBar
        }
        .sheet(isPresented: showDetails) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.l) {
                        connectionCard
                        AutoTransferCard(model: model)
                        Button {
                            showDetails.wrappedValue = false
                            // Presented once this sheet has gone: two sheets cannot swap in the same moment.
                            presentAfterSheet { showDiagnostics = true }
                        } label: {
                            Label("Troubleshooting", systemImage: "stethoscope")
                                .frame(minHeight: HitTarget.minimum)
                        }
                    }
                    .padding(Spacing.screen)
                }
                .background(Color.dsBackground)
                .navigationTitle(model.camera.displayName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        CloseButton { showDetails.wrappedValue = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showDiagnostics) {
            NavigationStack {
                CameraDiagnosticsView(model: model)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            CloseButton { showDiagnostics = false }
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
            } else if showDetails.wrappedValue {
                // Not connected: the page shows the connection card itself; one copy is enough.
                showDetails.wrappedValue = false
            }
        }
        .onAppear {
            destination = WirelessDestination.current()
            videosToPhotos = WirelessDestination.videosToPhotos(model.camera)
            model.refreshDeliveryState()
        }
        .confirmationDialog("Add videos from the \(model.camera.shortName) to Photos too?", isPresented: $askVideos, titleVisibility: .visible) {
            Button("Add Videos to Photos") { answerVideos(true) }
            Button("Keep Videos in This App") { answerVideos(false) }
            Button("Cancel", role: .cancel) { pendingDownload = nil }
        } message: {
            Text("Photos always go to Photos. Videos from this camera are large: they can go to Photos too, or stay in this app (\(AppTab.onDevice.title) › \(model.camera.shortName)). You can change this in the destination menu at the bottom of this page.")
        }
        .confirmationDialog("Where should photos from the camera go?", isPresented: $askDestination, titleVisibility: .visible) {
            Button("Save to Photos") { answer(.photos) }
            Button("Keep in This App Only") { answer(.appOnly) }
            Button("Cancel", role: .cancel) { pendingDownload = nil }
        } message: {
            Text("Until now, downloads stayed in this app (\(AppIdentity.filesPath(model.camera.folderName))) and were not added to Photos. You can change this any time on this page.")
        }
        .fullScreenCover(item: Binding(get: { previewID.map(PreviewTarget.init) }, set: { previewID = $0?.id })) { target in
            RemotePhotoPreview(model: model, startID: target.id) { id in
                previewID = nil
                model.isSelecting = true
                if !model.selection.contains(id), let photo = model.photos.first(where: { $0.id == id }) {
                    model.toggleSelection(photo)
                }
            }
        }
    }

    private struct PreviewTarget: Identifiable { let id: String }

    // MARK: Destination

    private var albumTitle: String? {
        _ = storedAlbumTitle
        return PhotoAlbums.isEnabled() && PhotoAccess.hasFullLibrary() ? PhotoAlbums.chosenTitle() : nil
    }

    private var destinationText: String {
        WirelessDestination.line(destination.destination, camera: model.camera, videosToPhotos: videosToPhotos,
                                 albumTitle: albumTitle, addOnly: !PhotoAccess.canReadOwnAssets)
    }

    /// The one line that says where downloads go, and the place to change it.
    private var destinationMenu: some View {
        // Rebuilt only when what it shows changes: a download reports progress several times a second.
        StableMenu(key: "\(destination.destination)|\(videosToPhotos)|\(destinationText)|\(model.camera == .djiAction6)") {
            Picker("Downloads go to", selection: Binding(get: { destination.destination }, set: { choose($0) })) {
                Label("Save to Photos", systemImage: "photo.on.rectangle").tag(WirelessDestination.photos)
                Label("Keep in This App Only", systemImage: "folder").tag(WirelessDestination.appOnly)
            }
            if model.camera == .djiAction6 && destination.destination == .photos {
                Toggle("Also Add Videos to Photos", isOn: Binding(get: { videosToPhotos }, set: { on in
                    WirelessDestination.setVideosToPhotos(on, camera: model.camera)
                    videosToPhotos = on
                }))
            }
        } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: destination.destination == .photos ? "photo.on.rectangle" : "folder")
                    .accessibilityHidden(true)
                Text(destinationText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.footnote)
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: HitTarget.minimum, alignment: .leading)
            .contentShape(Rectangle())
        }
        .equatable()
        .accessibilityLabel("Destination: \(destinationText)")
        .accessibilityHint("Choose whether downloads are saved to Photos or kept in this app only.")
    }

    private func choose(_ value: WirelessDestination) {
        WirelessDestination.choose(value)
        destination = WirelessDestination.current()
    }

    private func answer(_ value: WirelessDestination) {
        choose(value)
        guard let pending = pendingDownload else { return }
        download(pending)
    }

    private func answerVideos(_ on: Bool) {
        WirelessDestination.setVideosToPhotos(on, camera: model.camera)
        videosToPhotos = on
        guard let pending = pendingDownload else { return }
        download(pending)
    }

    /// Asks once (existing users) before the first download after this choice was added, and (DJI)
    /// once whether videos go to Photos, before the first download that includes a video.
    private func download(_ kind: PendingDownload) {
        destination = WirelessDestination.current()
        if destination.needsAsk {
            pendingDownload = kind
            askDestination = true
            return
        }
        let items = kind == .allNew ? model.importCandidates : model.photos.filter { model.selection.contains($0.id) }
        if model.camera == .djiAction6, destination.destination == .photos,
           WirelessDestination.videosChoice(model.camera) == nil, items.contains(where: { $0.kind == .video }) {
            pendingDownload = kind
            askVideos = true
            return
        }
        pendingDownload = nil
        // Auto-Transfer, if it runs, stops after its current file first (the banner says so).
        model.whenCameraIsFree(for: .importPhotos) {
            switch kind {
            case .allNew: model.downloadAllNew()
            case .selected: model.downloadSelected()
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
        // The camera's name shrinks a little before it is cut ("Ricoh G…" on a small iPhone).
        ToolbarItem(placement: .principal) {
            Text(model.camera.displayName)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
        }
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
            StableMenu(key: "\(model.isSelecting)|\(model.isDownloading)|\(model.isBusy)|\(model.camera)|\(openImporter != nil)") {
                if model.isSelecting {
                    Button { model.selectAllVisible() } label: { Label("Select all", systemImage: "checkmark.circle") }
                        .disabled(model.isDownloading)
                }
                if model.camera != .ricoh && model.camera != .djiAction6 {
                    Button { presentAfterMenu { showScanner = true } } label: { Label("Scan the camera's QR code", systemImage: "qrcode.viewfinder") }
                        .disabled(model.isDownloading || model.connection == .connecting)
                }
                if let openImporter {
                    Button(action: openImporter) { Label("Import from a Card or USB", systemImage: "sdcard") }
                }
                Section {
                    if let openFirmware {
                        Button { presentAfterMenu { openFirmware() } } label: { Label("Firmware", systemImage: "cpu") }
                    }
                    Button { presentAfterMenu { showDiagnostics = true } } label: { Label("Troubleshooting", systemImage: "stethoscope") }
                }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .equatable()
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
                if model.camera == .ricoh || model.camera == .djiAction6 {
                    Footnote(CameraNetworkPolicy.explanation(device: DeviceWords.word))
                }
                directConnectButton
                if model.camera != .ricoh && model.camera != .djiAction6 {
                    Button {
                        showScanner = true
                    } label: {
                        Label("Scan the Camera's QR Code", systemImage: "qrcode.viewfinder")
                    }
                    .buttonStyle(.dsSecondary)
                    .disabled(model.isDownloading || model.connection == .connecting)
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
                if model.failureMayBeLocalNetwork {
                    // The camera did not answer at all: Local Network access may be off for this app.
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(.dsSecondary)
                    .accessibilityHint("Opens this app\u{2019}s page in Settings, where Local Network can be turned on.")
                }
                directConnectButton
            case .connected(let description):
                HStack(spacing: Spacing.m) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(description).font(.headline)
                        Text((model.newPhotos.isEmpty ? "\(CountText.of(model.photos.count, "file")) · none new"
                              : "\(CountText.of(model.photos.count, "file")) · \(model.newPhotos.count.formatted()) new")
                             + (model.rejectedEarlierPhotos.isEmpty ? "" : " · \(model.rejectedEarlierPhotos.count.formatted()) rejected earlier"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospaced()
                    }
                    Spacer(minLength: Spacing.s)
                    Button {
                        model.connect()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                    }
                    .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                    .disabled(model.isDownloading)
                    .accessibilityLabel("Refresh")
                    Button("Disconnect") { model.disconnect() }
                        .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                        .disabled(model.isDownloading)
                }
            }
            AutoTransferBanner(model: model)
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
            Button("Already on the Camera's Wi-Fi? Connect Directly") {
                model.connectWithoutBluetooth()
            }
            .font(.subheadline)
            .frame(minHeight: HitTarget.minimum)
            .disabled(model.isDownloading || model.autoTransfer.yielding != nil)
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

    /// The answer first ("18 new of 30"), with the filter on demand, as in Photos.
    private var filterMenu: some View {
        // One row when it fits; otherwise the count and "of 30 on the camera" wrap over the full width
        // with the filter beneath (never "30 new of…").
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                filterCount(oneLine: true)
                Spacer(minLength: Spacing.s)
                filterPicker
            }
            VStack(alignment: .leading, spacing: Spacing.xs) {
                filterCount(oneLine: false)
                filterPicker
            }
        }
    }

    private func filterCount(oneLine: Bool) -> some View {
        // Photos, as Import counts them (a RAW+JPEG pair is one).
        let headline = model.newPhotos.isEmpty ? "Nothing new" : "\(model.newPhotoCount) new"
        let rest = "of \(model.photoCountOnCamera) on the camera"
        return Group {
            if oneLine {
                HStack(alignment: .firstTextBaseline) {
                    Text(headline).font(.headline).monospaced()
                    Text(rest).font(.subheadline).foregroundStyle(.secondary).monospaced()
                }
                .lineLimit(1)
                .fixedSize()
            } else {
                (Text(headline).font(.headline) + Text(" ") + Text(rest).font(.subheadline).foregroundStyle(.secondary))
                    .monospaced()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var filterPicker: some View {
        StableMenu(key: "\(model.filter)|\(CameraBrowserViewModel.Filter.allCases.map { count($0) })") {
            Picker("Show", selection: $model.filter) {
                ForEach(CameraBrowserViewModel.Filter.allCases) { filter in
                    let number = count(filter)
                    if number > 0 || filter == .all || filter == .newOnly {
                        Text("\(title(filter)) (\(number))").tag(filter)
                    }
                }
            }
        } label: {
            Label(model.filter == .all ? "Filter" : title(model.filter),
                  systemImage: model.filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .font(.subheadline)
                .frame(minHeight: HitTarget.minimum)
        }
        .equatable()
        .accessibilityLabel(model.filter == .all ? "Filter" : "Filter: \(title(model.filter))")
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
                                Text("\(number)").foregroundStyle(isOn ? Color.dsOnAccent.opacity(0.8) : Color.secondary)
                            }
                            .font(.subheadline.weight(isOn ? .semibold : .regular).monospaced())
                            .padding(.horizontal, Spacing.m)
                            .frame(minHeight: HitTarget.minimum)
                            .foregroundStyle(isOn ? Color.dsOnAccent : Color.primary)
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
            filterMenu
            if model.pendingCount > 0 && !model.isFinishingPending && !model.isDownloading {
                Banner(kind: .warning, title: "Not in Photos yet",
                       message: "\(PhotosWording.items(model.pendingCount)) downloaded from this camera are kept in this app but are not in Photos yet.",
                       actionTitle: "Add Them to Photos",
                       action: { model.finishPending(trigger: "button", force: true) })
            }
            if let message = model.statusMessage {
                Banner(kind: resultKind,
                       title: model.lastSession.map { $0.countsLine },
                       message: message,
                       actionTitle: keptVideosTitle,
                       action: keptVideosTitle == nil ? nil : { model.addKeptVideosToPhotos() },
                       onDismiss: {
                           model.statusMessage = nil
                           model.lastSession = nil
                       })
            }
            if let warning = model.clockWarning {
                Banner(kind: .warning, title: "Check the camera's clock", message: warning.message,
                       onDismiss: { model.clockWarning = nil })
            }
            // Shown once the import has ended: while it runs, items still on their way are no problems.
            if !model.isDownloading && (!model.downloadErrors.isEmpty || !model.downloadNotes.isEmpty) {
                errorList
            }
            photoGrid
        }
    }

    private var resultKind: Banner.Kind {
        if !model.downloadErrors.isEmpty { return .warning }
        if let session = model.lastSession, !session.waiting.isEmpty || !session.downloadFailures.isEmpty || session.albumProblem != nil {
            return .warning
        }
        return .success
    }

    /// "Add the 4 Videos to Photos" after a download that kept them in this app.
    private var keptVideosTitle: String? {
        guard let session = model.lastSession, !model.lastSessionVideosAdded, !model.isFinishingPending else { return nil }
        let count = session.kept(.videosStayInApp, videos: true)
        guard count > 0 else { return nil }
        return count == 1 ? "Add the Video to Photos" : "Add the \(count) Videos to Photos"
    }

    /// Real problems under the warning title; checks still to come (not problems) as a plain note.
    private var errorList: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if !model.downloadErrors.isEmpty {
                Label("Some files did not reach their destination", systemImage: "exclamationmark.triangle.fill")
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
            ForEach(model.downloadNotes, id: \.self) { note in
                Label(note, systemImage: "clock")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .dsCard()
    }

    @ViewBuilder
    private var photoGrid: some View {
        let visible = model.filteredPhotos
        if visible.isEmpty {
            EmptyStateView(symbol: model.photos.isEmpty ? "sdcard" : "line.3.horizontal.decrease.circle",
                           title: model.photos.isEmpty ? "No photos on the camera" : "Nothing matches the filter",
                           message: model.photos.isEmpty ? nil : "No files match this filter.")
        } else {
            LazyVGrid(columns: PhotoGridDensity.columns(level: density), spacing: PhotoGridDensity.spacing) {
                ForEach(visible) { photo in
                    RemoteThumbnailCell(photo: photo,
                                        loader: model.thumbnails,
                                        isSelecting: model.isSelecting,
                                        isSelected: model.selection.contains(photo.id),
                                        state: model.deliveryState(photo))
                        .onTapGesture {
                            // As in Photos: a tap opens the photo; in Select mode it selects.
                            if model.isSelecting {
                                if !model.isDownloading { model.toggleSelection(photo) }
                            } else {
                                previewID = photo.id
                            }
                        }
                        .accessibilityAction(named: model.selection.contains(photo.id) ? "Deselect" : "Select") {
                            if !model.isDownloading {
                                model.isSelecting = true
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
        } else if !model.isConnected && model.connection != .connecting && !needsManualJoin {
            // The main action sits in the thumb zone.
            Button {
                model.connect()
            } label: {
                Label(isFailed ? "Try again" : "Connect", systemImage: isFailed ? "arrow.clockwise" : "wifi")
            }
            .buttonStyle(.dsPrimary)
            // Auto-Transfer running: Connect stops it after its current file (the banner says so).
            .disabled(model.autoTransfer.yielding != nil)
            .padding(Spacing.s)
            .dsFloatingBar(cornerRadius: 33)
            .padding(.horizontal, Spacing.m)
            .padding(.bottom, Spacing.s)
            .dsReadableWidth()
            // A solid band behind it, so the steps above do not show through as they scroll under.
            .frame(maxWidth: .infinity)
            .background(Color.dsBackground.ignoresSafeArea(edges: .bottom))
        } else if model.isConnected && !model.photos.isEmpty {
            let plan = model.importPlan(for: model.filesToImport)
            let short = verticalSizeClass == .compact
            VStack(alignment: .leading, spacing: 0) {
                if !short { destinationMenu }
                HStack(spacing: Spacing.m) {
                    // Landscape: where they go leads the one row.
                    if short { destinationMenu }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.isSelecting ? "\(model.selectedPhotoCount) selected" : "\(model.importCandidateCount) new")
                            .font(.subheadline.weight(.semibold))
                            .monospaced()
                            .lineLimit(1)
                        // "436 files · 9.8 GB · about 25 min"
                        if let line = plan.line {
                            Text(line)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                // Three lines in portrait: at large text sizes the time estimate was cut off ("abou…").
                                .lineLimit(short ? 1 : 3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: Spacing.s)
                    if model.isSelecting {
                        Button {
                            download(.selected)
                        } label: {
                            Label(downloadTitle(model.selectedPhotoCount), systemImage: "arrow.down.circle.fill")
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
                        .disabled(model.selection.isEmpty || model.autoTransfer.yielding != nil)
                    } else {
                        Button {
                            download(.allNew)
                        } label: {
                            Label(downloadTitle(model.importCandidateCount, kind: model.filter.kind), systemImage: "arrow.down.circle.fill")
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
                        .disabled(model.importCandidates.isEmpty || model.autoTransfer.yielding != nil)
                    }
                }
                importChoiceRow(jpegOnly: plan.jpegOnly)
            }
            .padding(.leading, Spacing.l)
            .padding(.trailing, Spacing.s)
            .padding(.vertical, short ? Spacing.xs : Spacing.s)
            .dsFloatingBar()
            .padding(.horizontal, Spacing.m)
            .padding(.bottom, Spacing.s)
            .dsReadableWidth()
        }
    }
}

extension CameraBrowserView {
    /// Under the Import button: what JPEG only would take (with the switch, which is the JPEG filter),
    /// or, while a filter limits Import, what stays on the camera (with the way back to all).
    @ViewBuilder
    func importChoiceRow(jpegOnly: String?) -> some View {
        if let limited = model.importLimitedLine {
            choiceRow(text: limited, button: "Show All") { model.filter = .all }
        } else if let jpegOnly {
            choiceRow(text: jpegOnly, button: model.isSelecting ? nil : "JPEG Only") { model.filter = .jpeg }
        }
    }

    private func choiceRow(text: String, button: String?, action: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: Spacing.s) {
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let button {
                Spacer(minLength: Spacing.xs)
                Button(button, action: action)
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: HitTarget.minimum)
            }
        }
        .padding(.top, Spacing.xs)
    }

    /// "Import 18" when the photos go to Photos, "Download 18" when they stay in the app; "Import 18
    /// JPEGs" while the filter limits Import to one kind. Counts photos (a RAW+JPEG pair is one).
    func downloadTitle(_ count: Int, kind: FileKind? = nil) -> String {
        WirelessPhotoCount.buttonTitle(verb: destination.destination == .photos ? "Import" : "Download", count: count, kind: kind)
    }
}

/// Full-screen look at a photo on the camera (the camera's own preview image), with swipe between
/// photos, as in Photos. "Select" starts selecting with this photo.
struct RemotePhotoPreview: View {
    let model: CameraBrowserViewModel
    let startID: String
    let onSelect: (String) -> Void
    @State private var currentID: String = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let photos = model.filteredPhotos
        NavigationStack {
            TabView(selection: $currentID) {
                ForEach(photos) { photo in
                    RemotePreviewPage(photo: photo, loader: model.thumbnails,
                                      state: model.deliveryState(photo))
                        .tag(photo.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(photos.first { $0.id == currentID }?.filename ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Select") { onSelect(currentID) }
                }
            }
        }
        .onAppear { currentID = startID }
    }
}

private struct RemotePreviewPage: View {
    let photo: RemotePhoto
    let loader: RemoteThumbnailLoader
    let state: RemoteDeliveryState
    @State private var image: UIImage?

    var body: some View {
        VStack(spacing: Spacing.s) {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(spacing: 2) {
                Text(photo.kind.label + (photo.date.map { " \u{00B7} " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""))
                Text(state.label)
                    .multilineTextAlignment(.center)
                Text("Preview image from the camera")
                    .foregroundStyle(Color.white.opacity(0.7))
            }
            .font(.footnote)
            .foregroundStyle(.white)
            .padding(.bottom, Spacing.m)
        }
        .accessibilityElement(children: .combine)
        .task(id: photo.id) {
            if image == nil { image = loader.cachedImage(for: photo) }
            if image == nil { image = await loader.image(for: photo) }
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
    let state: RemoteDeliveryState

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
                        .foregroundStyle(Color.white, isSelected ? Color.accentColor : Color.black.opacity(0.4))
                        .shadow(color: .black.opacity(0.3), radius: 2)
                        .padding(5)
                } else if state == .waitingForPhotos {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(Color.white, Color.dsWarning)
                        .symbolRenderingMode(.palette)
                        .shadow(color: .black.opacity(0.4), radius: 2)
                        .padding(5)
                        .accessibilityHidden(true)
                } else if state.isDone {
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
            .accessibilityLabel("\(photo.filename), \(photo.kind.label), \(state.label)")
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
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ProgressRow(title: model.totalCount > 0
                            ? "\(model.progressVerb) \(min(model.completedCount + 1, model.totalCount)) of \(model.totalCount)"
                            : model.progressVerb,
                        detail: model.currentFileName.map { "\($0) · \(Int(model.currentFileProgress * 100))%" },
                        value: model.overallProgress,
                        onCancel: { model.cancelDownloads() })
            // "Estimating…" for the first seconds, then "About 12 min left".
            if let timeLeft = model.timeLeftText {
                Text(timeLeft)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                    .contentTransition(.identity)
            }
            // iOS pauses Wi-Fi transfers soon after the app leaves the screen: say so while it runs.
            if let notice = model.backgroundNotice {
                Footnote(notice)
            }
            Footnote(WirelessDownloadWording.keepOpen)
        }
        .onChange(of: scenePhase) { _, phase in
            model.setDownloadInForeground(phase == .active)
        }
        .padding(Spacing.l)
        .dsFloatingBar()
        .padding(.horizontal, Spacing.m)
        .padding(.bottom, Spacing.s)
        .dsReadableWidth()
    }
}
