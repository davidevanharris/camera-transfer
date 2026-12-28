import SwiftUI
import UniformTypeIdentifiers

/// Settings › Share Results Between Devices: send this device's Cull and Best Photos results as a file,
/// open a file from another device, and (when the iCloud transport is ready) the sync switch.
struct ResultsSyncPage: View {
    /// Screenshot mode: fixed contents, nothing runs.
    struct Sample {
        var showsSwitch = true
        var switchOn = false
        var status: ResultsSyncCoordinator.Status = .off
        var message: String?
    }

    var sample: Sample?

    @AppStorage(ResultsSyncFeature.enabledKey) private var syncOn = false
    @State private var busy: String?
    @State private var message: String?
    @State private var showImporter = false
    @State private var confirmTurnOn = false
    private let coordinator = ResultsSyncCoordinator.shared

    private var showsSwitch: Bool { sample?.showsSwitch ?? ResultsSyncFeature.transportReady }
    private var shownMessage: String? { sample?.message ?? message }

    var body: some View {
        Form {
            if showsSwitch {
                Section {
                    Toggle(ResultsSyncWording.switchTitle, isOn: Binding(
                        get: { sample?.switchOn ?? syncOn },
                        set: { on in
                            guard sample == nil else { return }
                            if on { confirmTurnOn = true } else { coordinator.setEnabled(false) }
                        }))
                    .accessibilityIdentifier("resultsSync.switch")
                    Text(ResultsSyncWording.status(sample?.status ?? coordinator.status))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } footer: {
                    Text(ResultsSyncWording.switchFooter)
                }
                if (sample?.status ?? coordinator.status) == .accountChanged {
                    Section {
                        Button(ResultsSyncWording.useNewAccount) {
                            guard sample == nil else { return }
                            coordinator.useNewAccount()
                        }
                        .accessibilityIdentifier("resultsSync.useNewAccount")
                        Button(ResultsSyncWording.keepOnThisDevice) {
                            guard sample == nil else { return }
                            coordinator.keepOnThisDevice()
                        }
                        .accessibilityIdentifier("resultsSync.keepOnThisDevice")
                    } footer: {
                        Text(ResultsSyncWording.useNewAccountFooter)
                    }
                }
            }

            Section {
                Button(action: send) {
                    Label(ResultsSyncWording.sendButton, systemImage: "square.and.arrow.up")
                }
                .disabled(busy != nil)
                .accessibilityIdentifier("resultsSync.send")
                Button { showImporter = true } label: {
                    Label(ResultsSyncWording.openButton, systemImage: "square.and.arrow.down")
                }
                .disabled(busy != nil)
                .accessibilityIdentifier("resultsSync.open")
                if let busy {
                    HStack(spacing: Spacing.s) {
                        ProgressView()
                        Text(busy).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text(ResultsSyncWording.sendFooter + " " + ResultsSyncWording.whatIsShared)
            }

            if let shownMessage {
                Section {
                    Text(shownMessage)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("resultsSync.message")
                }
            }
        }
        .navigationTitle(ResultsSyncWording.pageTitle)
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: Self.openableTypes) { result in
            guard case .success(let url) = result else { return }
            open(url)
        }
        .alert("Sync results?", isPresented: $confirmTurnOn) {
            Button("Turn On") { coordinator.setEnabled(true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(ResultsSyncWording.whatIsShared + " " + ResultsSyncWording.nothingDeleted)
        }
    }

    /// The results type (declared in Info.plist), and any file as a fallback for a copy that lost it.
    static var openableTypes: [UTType] {
        [UTType(ResultsFileCodec.contentType), UTType(filenameExtension: ResultsFileCodec.fileExtension), .data]
            .compactMap { $0 }
    }

    private func send() {
        guard sample == nil else { return }
        busy = ResultsSyncWording.preparing
        message = nil
        Task { @MainActor in
            defer { busy = nil }
            do {
                let url = try await ResultsManualShare.makeFile(engine: ResultsLocalEngine.shared)
                CullActivityPresenter.present(items: [url], excluded: []) { _, _ in }
            } catch {
                message = ResultsSyncWording.couldNotPrepare
            }
        }
    }

    private func open(_ url: URL) {
        guard sample == nil else { return }
        busy = ResultsSyncWording.reading
        message = nil
        Task { @MainActor in
            let outcome = await ResultsManualShare.open(url, engine: ResultsLocalEngine.shared)
            busy = nil
            message = outcome.message
        }
    }
}
