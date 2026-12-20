import SwiftUI

/// Shown only when more than one thing is running: one row each.
struct JobsPage: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            content(now: timeline.date)
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        if let status = store.status {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(status.visibleJobs(at: now)) { job in
                        let p = WatchWording.present(job: job, age: status.age(at: now), phoneInBackground: status.phoneInBackground)
                        HStack(spacing: 8) {
                            Image(systemName: p.symbolName)
                                .foregroundStyle(watchTint(for: p.tone))
                                .frame(width: 24)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.headline).font(.headline)
                                if let detail = p.count ?? p.source {
                                    Text(detail).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                            if let percent = p.percent {
                                Text(percent).font(.footnote).monospacedDigit()
                            }
                        }
                        .opacity(p.isDimmed ? 0.55 : 1)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(p.accessibilitySummary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
