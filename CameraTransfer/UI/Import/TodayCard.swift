import SwiftUI

/// The Today card at the top of Import home: "412 imported · 14 bursts to review", with one Continue button
/// that opens the next step that applies (`TodayNextStep`). Hidden when there is nothing to say. The counts
/// come from the import history and Cull's Continue Reviewing list, read off the main thread
/// (`TodaySummaryLoader`); they are read again when an import is recorded, when a tab is switched and when
/// the app comes back.
struct TodayCardSection: View {
    let app: AppModel
    @State private var model = TodayCardModel()
    @Environment(\.scenePhase) private var scenePhase

    /// Changes whenever the counts may have changed.
    private var refreshKey: String {
        let history = app.importer.history
        return [history.first?.id ?? "-", String(history.count), String(history.first?.imported ?? 0),
                app.selectedTab.rawValue].joined(separator: "|")
    }

    var body: some View {
        // A hidden card leaves no row in the list, so nothing could carry a `.task`: the body asks the model
        // to read again whenever the key changes (the read itself runs later, off the main thread).
        let _ = model.refresh(key: refreshKey, active: scenePhase == .active)
        let summary = model.summary
        if !summary.isEmpty && !SampleMode.isActive {
            Section {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(TodayWording.title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        Text(TodayWording.line(summary)).font(.headline).monospacedDigit()
                    }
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

/// Holds the card's counts and reads them again when asked with a new key.
@MainActor
@Observable
final class TodayCardModel {
    private(set) var summary: TodaySummary = .empty
    @ObservationIgnored private var lastKey: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Starts a read when `key` differs from the last one (or the app came back to the foreground). Safe to
    /// call from a view's body: it changes no observed state there.
    func refresh(key: String, active: Bool) {
        guard active else {
            lastKey = nil   // read again when the app comes back
            return
        }
        guard key != lastKey else { return }
        lastKey = key
        task?.cancel()
        task = Task { [weak self] in
            let loaded = await TodaySummaryLoader.load()
            guard !Task.isCancelled, let self, self.summary != loaded else { return }
            self.summary = loaded
        }
    }
}
