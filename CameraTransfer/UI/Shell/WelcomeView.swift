import SwiftUI
import Photos

/// Three screens on first launch (skippable, and re-opened from Settings › Help): what the app does;
/// what it can and cannot touch; the permissions it asks for, with plain reasons and a Not Now path.
struct WelcomeView: View {
    var startPage: Int = 0
    let onFinish: () -> Void

    @State private var page = 0
    @State private var photosStatus = PHPhotoLibrary.authorizationStatus(for: .addOnly)
    @Environment(\.dynamicTypeSize) private var typeSize

    static let pageCount = 3

    var body: some View {
        NavigationStack {
            TabView(selection: $page) {
                ScrollView { whatItDoes.padding(Spacing.xl) }.tag(0)
                ScrollView { whatItTouches.padding(Spacing.xl) }.tag(1)
                ScrollView { permissions.padding(Spacing.xl) }.tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            .safeAreaInset(edge: .bottom) { bottomBar }
            .background(Color.dsBackground.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if page < Self.pageCount - 1 {
                        Button("Skip") { onFinish() }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear { page = min(max(startPage, 0), Self.pageCount - 1) }
    }

    private var bottomBar: some View {
        VStack(spacing: Spacing.s) {
            if page < Self.pageCount - 1 {
                Button("Continue") { withAnimation { page += 1 } }
                    .buttonStyle(.ds(.primary))
            } else {
                Button("Start Using the App") { onFinish() }
                    .buttonStyle(.ds(.primary))
            }
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.top, Spacing.s)
        .padding(.bottom, Spacing.l)
        .frame(maxWidth: Spacing.readableWidth)
        .background(.bar)
    }

    // MARK: Pages

    private var whatItDoes: some View {
        infoPage(symbol: "camera.on.rectangle", title: "Photos from your cameras, on this \(AppIdentity.deviceWord)",
             rows: [
                ("square.and.arrow.down", "Import", "From a card, a cable, or straight from the camera over its own Wi-Fi."),
                ("rectangle.stack.badge.minus", "Cull", "Go through bursts, keep the best frames, set aside the rest."),
                (AppTab.onDevice.symbol, AppTab.onDevice.title, "Files kept in this app that are not in Photos.")
             ])
    }

    private var whatItTouches: some View {
        infoPage(symbol: "checkmark.shield", title: "What it can and can't touch",
             rows: [
                ("wifi.slash", "Offline", "It never uses the internet. It talks only to your camera, on its own network."),
                ("plus.square.on.square", "Adds only", "By default it can add to Photos but can't see your library."),
                ("hand.raised", "Never deletes without asking", "Nothing on a card, a camera or in Photos is removed unless you confirm it.")
             ])
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            header(symbol: "lock.open", title: "Permissions, when they are needed")
            Text("iOS asks for each one the first time a feature needs it. You can say no and still use the rest.")
                .font(.dsSecondary)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            permissionRow(symbol: "photo.badge.plus", title: "Add to Photos",
                          reason: "So imports can go into your library. Add only: the app can't see your photos.",
                          status: photosStatusText) {
                if photosStatus == .notDetermined {
                    Button("Allow Now") {
                        Task {
                            _ = await PhotoExporter.requestAddOnlyAccess()
                            photosStatus = PHPhotoLibrary.authorizationStatus(for: .addOnly)
                        }
                    }
                    .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                }
            }
            permissionRow(symbol: "network", title: "Local Network",
                          reason: "To reach your camera's own Wi-Fi. Asked when you first connect.",
                          status: nil) { EmptyView() }
            permissionRow(symbol: "dot.radiowaves.left.and.right", title: "Bluetooth",
                          reason: "To wake a Ricoh GR IV or control a DJI Osmo Action 6. Asked when you pair one.",
                          status: nil) { EmptyView() }
            permissionRow(symbol: "camera", title: "Camera",
                          reason: "To scan the QR code your camera shows, and to read a card or camera on a cable.",
                          status: nil) { EmptyView() }
            Button("Not Now") { onFinish() }
                .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                .accessibilityHint("Closes the welcome. iOS asks when a feature needs a permission.")
        }
        .frame(maxWidth: Spacing.readableWidth, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    private var photosStatusText: String? {
        switch photosStatus {
        case .authorized, .limited: return "Allowed"
        case .denied, .restricted: return "Not allowed (change it in iOS Settings)"
        default: return nil
        }
    }

    // MARK: Building blocks

    private func infoPage(symbol: String, title: String, rows: [(String, String, String)]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            header(symbol: symbol, title: title)
            ForEach(rows, id: \.1) { row in
                HStack(alignment: .top, spacing: Spacing.m) {
                    Image(systemName: row.0)
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 32)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(row.1).font(.headline)
                        Text(row.2).font(.dsSecondary).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: Spacing.readableWidth, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    private func header(symbol: String, title: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: symbol)
                    .font(.system(size: 44))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.title2.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.top, Spacing.l)
    }

    private func permissionRow<Action: View>(symbol: String, title: String, reason: String, status: String?,
                                             @ViewBuilder action: () -> Action) -> some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(title).font(.headline)
                Text(reason).font(.dsSecondary).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let status {
                    StatusLabel(kind: status == "Allowed" ? .done : .needsYou, text: status)
                }
                action()
            }
        }
        .accessibilityElement(children: .contain)
    }
}
