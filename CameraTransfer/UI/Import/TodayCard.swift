import SwiftUI

/// The Today card at the top of Import home: "412 imported · 14 bursts to review", with one Continue button
/// that opens the next step that applies (`TodayNextStep`). Hidden when there is nothing to say. The counts
/// come from the import history and Cull's Continue Reviewing list, read off the main thread
/// (`TodaySummaryLoader`) by `TodayCardRefresh`, which sits on Import home's list (always on screen, unlike the
/// card): they are read again when an import is recorded, when a tab is switched, when the screen appears
/// again and when the app comes back.
struct TodayCardSection: View {
    let app: AppModel
    private var model: TodayCardModel { .shared }

    var body: some View {
        let summary = model.summary
        if !summary.isEmpty && !SampleMode.isActive {
            Section {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(TodayWording.title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        Text(TodayWording.line(summary)).font(.headline).monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(TodayWording.accessibility(summary))
                    if let step = summary.nextStep {
                        Button(TodayWording.continueButton) { app.perform(step.action) }
                            .buttonStyle(.ds(.tinted, compact: true))
                            .accessibilityHint(TodayWording.hint(step))
                    }
                }
                .padding(.vertical, Spacing.xs)
            }
        }
    }
}

/// Reads the Today card's counts again when they may have changed. Put on Import home's list, which is
/// always present (the card itself has no row when hidden, so it could not carry a `.task`). The read runs
/// in a `.task`, never during a view update, and off the main thread.
struct TodayCardRefresh: ViewModifier {
    let app: AppModel
    @Environment(\.scenePhase) private var scenePhase

    /// Changes whenever the counts may have changed.
    private var key: TodayCardModel.Key {
        let history = app.importer.history
        let text = [history.first?.id ?? "-", String(history.count), String(history.first?.imported ?? 0),
                    app.selectedTab.rawValue].joined(separator: "|")
        return TodayCardModel.Key(text: text, active: scenePhase == .active)
    }

    func body(content: Content) -> some View {
        content
            .task(id: key) { await TodayCardModel.shared.load(key) }
            .onDisappear { TodayCardModel.shared.forget() }
    }
}

/// Holds the card's counts. Shared by the card and `TodayCardRefresh` (the counts are the same in every
/// window).
@MainActor
@Observable
final class TodayCardModel {
    static let shared = TodayCardModel()

    struct Key: Hashable, Sendable {
        var text: String
        var active: Bool
    }

    private(set) var summary: TodaySummary = .empty
    /// The key the shown counts were read for (nil: read again on the next call).
    @ObservationIgnored private var loadedKey: String?
    /// The key being read now.
    @ObservationIgnored private var loadingKey: String?
    /// The newest key asked for; a read for an older key is dropped.
    @ObservationIgnored private var requestedKey: String?
    private let read: @Sendable () async -> TodaySummary

    init(read: @escaping @Sendable () async -> TodaySummary = { await TodaySummaryLoader.load() }) {
        self.read = read
    }

    /// Reads the counts for `key` unless they were already read, or are being read, for it. In the background
    /// nothing is read, and the next foreground call reads again.
    func load(_ key: Key) async {
        guard key.active else {
            forget()
            return
        }
        requestedKey = key.text
        guard key.text != loadedKey, key.text != loadingKey else { return }
        loadingKey = key.text
        let loaded = await read()
        if loadingKey == key.text { loadingKey = nil }
        // A newer key was asked for meanwhile (its own read applies), or the screen or the app went away.
        guard requestedKey == key.text else { return }
        loadedKey = key.text
        if summary != loaded { summary = loaded }
    }

    /// The next `load` reads again, whatever its key.
    func forget() {
        loadedKey = nil
        requestedKey = nil
    }
}
