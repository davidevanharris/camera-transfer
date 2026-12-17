import SwiftUI

/// A problem in plain language: what happened, what is safe, what to do, one primary button.
struct PlainErrorCard: View {
    let error: PlainError
    var primary: (() -> Void)?
    var onDismiss: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                StatusLabel(kind: .couldnt, text: error.whatHappened, font: .subheadline.weight(.semibold))
                Spacer(minLength: 0)
                if let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, -Spacing.m)
                    .padding(.trailing, -Spacing.m)
                    .accessibilityLabel("Dismiss")
                }
            }
            Label(error.whatIsSafe, systemImage: "checkmark.shield")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Label(error.whatToDo, systemImage: "arrow.right.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let title = error.primaryTitle, let primary {
                Button(title, action: primary)
                    .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
                    .padding(.top, Spacing.xs)
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card - 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.card - 4, style: .continuous)
            .strokeBorder(StatusStyle.red.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

/// "Estimating…" until the rate settles, then one figure.
struct TimeEstimateText: View {
    let estimate: TimeEstimate

    var body: some View {
        Text(estimate.text)
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
            .contentTransition(.identity)
    }
}

/// The trailing Close of sheets (U17): an xmark, labelled "Close".
struct CloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.body.weight(.semibold))
                .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
        }
        .accessibilityLabel("Close")
        .keyboardShortcut(.cancelAction)
    }
}

/// The More menu of tab roots (U17): Settings, History, What's New, Help, and Keyboard Shortcuts on
/// iPad. Import and Cull can adopt it with `RootMoreMenu(app: app)` in place of their gear.
struct RootMoreMenu<Extra: View>: View {
    let app: AppModel
    @ViewBuilder var extra: Extra

    var body: some View {
        Menu {
            extra
            Button { presentAfterMenu { app.showSettings = true } } label: { Label("Settings", systemImage: "gearshape") }
            Button { presentAfterMenu { app.showHistory = true } } label: { Label("History", systemImage: "clock.arrow.circlepath") }
            Button { presentAfterMenu { app.whatsNew = WhatsNew.bundled().first } } label: { Label("What's New", systemImage: "sparkles") }
            Button { presentAfterMenu { app.showWelcome = true } } label: { Label("Help", systemImage: "questionmark.circle") }
            if UIDevice.current.userInterfaceIdiom == .pad {
                Button { presentAfterMenu { app.showShortcuts = true } } label: { Label("Keyboard Shortcuts", systemImage: "keyboard") }
            }
        } label: {
            Label("More", systemImage: "ellipsis")
                .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
        }
        .accessibilityLabel("More")
    }
}

extension RootMoreMenu where Extra == EmptyView {
    init(app: AppModel) {
        self.init(app: app) { EmptyView() }
    }
}

/// "What's New" after an update (and from More and Settings): what changed, and what nobody has
/// checked on the real hardware yet. One button at the bottom, no top bar (U17).
struct WhatsNewSheet: View {
    let entry: WhatsNewEntry
    /// Opens Settings › Cameras (the compatibility list).
    var openCameras: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("What's New").font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                    Text("Version \(entry.version)").font(.dsSecondary).foregroundStyle(.secondary)
                }
                .padding(.top, Spacing.xl)
                Text("New").font(.headline).accessibilityAddTraits(.isHeader)
                ForEach(entry.changes.prefix(3), id: \.self) { line in
                    Label {
                        Text(line).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: StatusKind.done.symbol).foregroundStyle(StatusStyle.color(.done))
                    }
                }
                if let openCameras {
                    Text("Camera Compatibility").font(.headline).padding(.top, Spacing.s).accessibilityAddTraits(.isHeader)
                    Button(action: openCameras) {
                        HStack {
                            Label("Tested, beta and not yet tested cameras", systemImage: "camera")
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                        .frame(minHeight: HitTarget.minimum)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if !entry.unverified.isEmpty {
                    Text("Not Yet Verified").font(.headline).padding(.top, Spacing.s).accessibilityAddTraits(.isHeader)
                    ForEach(entry.unverified, id: \.self) { line in
                        Label {
                            Text(line).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
                        }
                    }
                    Footnote("These may work, but nobody has checked them on the real thing yet.")
                }
            }
            .padding(.horizontal, Spacing.xl)
            .frame(maxWidth: Spacing.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            Button("Continue") { dismiss() }
                .buttonStyle(.ds(.primary))
                .padding(.horizontal, Spacing.xl)
                .padding(.vertical, Spacing.m)
                .frame(maxWidth: Spacing.readableWidth)
                .frame(maxWidth: .infinity)
                .background(.bar)
        }
        .background(Color.dsBackground.ignoresSafeArea())
    }
}
