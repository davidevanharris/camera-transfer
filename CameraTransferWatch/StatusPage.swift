import SwiftUI

/// The first page: the most important job with a large ring, or the empty state.
struct StatusPage: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            content(now: timeline.date)
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        if let status = store.status {
            let job = status.primaryJob(at: now)
            ScrollView {
                VStack(spacing: 6) {
                    if let event = store.event, event.at > status.sentAt {
                        Text(WatchWording.eventTitle(event))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                    }
                    if let job {
                        JobSummary(presentation: WatchWording.present(job: job, age: status.age(at: now),
                                                                      phoneInBackground: status.phoneInBackground))
                    } else {
                        EmptyStateView(updated: status.age(at: now) >= WatchStaleness.quietBelow
                                       ? WatchWording.updated(age: status.age(at: now)) : nil)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            ScrollView {
                VStack(spacing: 6) {
                    Image(systemName: "iphone.and.arrow.forward")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(WatchWording.neverConnectedTitle).font(.headline)
                    Text(WatchWording.neverConnectedDetail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// One job: ring, state, count, time left, age, and one plain sentence when something is wrong.
struct JobSummary: View {
    let presentation: WatchJobPresentation

    var body: some View {
        VStack(spacing: 4) {
            ProgressRing(fraction: presentation.ringFraction,
                         percent: presentation.percent,
                         symbolName: presentation.symbolName,
                         tint: watchTint(for: presentation.tone),
                         dimmed: presentation.isDimmed)
            Text(presentation.headline)
                .font(.headline)
                .multilineTextAlignment(.center)
            if let source = presentation.source {
                Text(source).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if let count = presentation.count {
                Text(count).font(.footnote).monospacedDigit()
            }
            if let left = presentation.timeLeft {
                Text(left).font(.footnote).foregroundStyle(.secondary)
            }
            if let failures = presentation.failures {
                Text(failures).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
            }
            if let updated = presentation.updated {
                Text(updated).font(.caption2).foregroundStyle(.secondary)
            }
            if let notice = presentation.notice {
                Text(notice).font(.caption).multilineTextAlignment(.center).padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(presentation.accessibilitySummary)
    }
}

struct EmptyStateView: View {
    var updated: String?

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "square.and.arrow.down")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(WatchWording.idleTitle).font(.headline)
            Text(WatchWording.idleDetail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let updated {
                Text(updated).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(WatchWording.idleSentence)
    }
}
