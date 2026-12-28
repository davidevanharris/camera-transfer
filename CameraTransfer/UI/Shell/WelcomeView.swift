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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isCompactHeight) private var compactHeight

    static let pageCount = 3

    var body: some View {
        NavigationStack {
            TabView(selection: $page) {
                ScrollView { whatItDoes.padding(Spacing.xl) }.tag(0)
                ScrollView { whatItTouches.padding(Spacing.xl) }.tag(1)
                ScrollView { permissions.padding(Spacing.xl) }.tag(2)
            }
            // The page dots sit in the bottom bar, above Continue: the system's dots float over the
            // page and covered body text on small iPhones at large text sizes.
            .tabViewStyle(.page(indexDisplayMode: .never))
            .safeAreaInset(edge: .bottom) { bottomBar }
            .background(Color.dsBackground.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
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
        // Phone landscape: the dots and the buttons in one row, so the bar takes one row of the short screen
        // instead of three (`CompactHeightLayout.bottomActionsInOneRow`).
        let oneRow = CompactHeightLayout.bottomActionsInOneRow(compactHeight: compactHeight)
        return Group {
            if oneRow {
                HStack(spacing: Spacing.m) {
                    pageDots
                    buttons
                }
            } else {
                VStack(spacing: Spacing.s) {
                    pageDots
                    buttons
                }
            }
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.top, Spacing.s)
        .padding(.bottom, oneRow ? Spacing.xs : Spacing.l)
        .frame(maxWidth: Spacing.readableWidth)
        // The bar spans the screen; only its buttons keep the readable width (iPad).
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    @ViewBuilder
    private var buttons: some View {
            if page < Self.pageCount - 1 {
                Button("Continue") { withAnimation(reduceMotion ? nil : .default) { page += 1 } }
                    .buttonStyle(.ds(.primary))
            } else {
                // Continue asks iOS for add-only access (the one prompt the welcome triggers).
                Button("Continue") {
                    Task {
                        _ = await PhotoExporter.requestAddOnlyAccess()
                        photosStatus = PHPhotoLibrary.authorizationStatus(for: .addOnly)
                        onFinish()
                    }
                }
                .buttonStyle(.ds(.primary))
                Button("Not Now") { onFinish() }
                    .buttonStyle(.ds(.secondary))
                    .accessibilityHint("Closes the welcome without asking. iOS asks at the first import.")
            }
    }

    private var pageDots: some View {
        HStack(spacing: Spacing.s) {
            ForEach(0..<Self.pageCount, id: \.self) { index in
                Circle()
                    .fill(index == page ? Color.primary : Color.secondary.opacity(0.35))
                    .frame(width: 7, height: 7)
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(page + 1) of \(Self.pageCount)")
    }

    // MARK: Pages

    private var whatItDoes: some View {
        infoPage(symbol: "camera.on.rectangle", title: "From camera to keepers",
                 rows: [
                    ("square.and.arrow.down", "Import", "From a card, a cable or your camera's Wi-Fi."),
                    ("rectangle.stack.badge.minus", "Cull", "See each burst together. You decide what to keep."),
                    ("graduationcap", "Learn", "Lessons, and tips from your own photos and camera manuals."),
                    ("iphone", "On this device", "Analysis happens on this \(AppIdentity.deviceWord). This app does not upload your library.")
                 ])
    }

    // Every line here is `PrivacyOfflinePage.changes`, which must stay literally true of the code.
    private var whatItTouches: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            header(symbol: "checkmark.shield", title: "What this app can change")
            ForEach(PrivacyOfflinePage.changes, id: \.kind) { row in
                HStack(alignment: .top, spacing: Spacing.m) {
                    Image(systemName: row.symbol)
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 32)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(row.kind).font(.headline)
                        Text(row.text).font(.body).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Footnote("The full list is in Settings \u{203A} Privacy & Offline Use.")
        }
        .frame(maxWidth: Spacing.readableWidth, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            header(symbol: "photo.badge.plus", title: "Adding to Photos")
            Text("Next, iOS asks if this app may add to your Photos. It can then add items, but it can't see or change the ones you already have.")
                .font(.dsBody)
                .fixedSize(horizontal: false, vertical: true)
            if let photosStatusText {
                StatusLabel(kind: photosStatusText == "Allowed" ? .done : .needsYou, text: photosStatusText)
            }
            Text("Asked later, only when you need it").font(.headline).accessibilityAddTraits(.isHeader)
            permissionRow(symbol: "sdcard", title: "Camera", reason: "To read a card or camera you plug in. Nothing is recorded.")
            permissionRow(symbol: "network", title: "Local Network", reason: "To reach a camera on its Wi-Fi.")
            permissionRow(symbol: "dot.radiowaves.left.and.right", title: "Bluetooth", reason: "To wake a camera.")
            permissionRow(symbol: "photo.on.rectangle", title: "Full Photos access", reason: "To cull or check photos already in Photos.")
            Footnote("If you don't allow it, you can still cull a card and store items in this app.")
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

    private func infoPage(symbol: String?, title: String?, rows: [(String, String, String)]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            if let symbol, let title { header(symbol: symbol, title: title) }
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

    private func permissionRow(symbol: String, title: String, reason: String) -> some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title).font(.headline)
                Text(reason).font(.dsSecondary).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
