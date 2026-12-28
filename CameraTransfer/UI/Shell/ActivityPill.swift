import SwiftUI

/// What the pill's import controls do: the same `ImporterModel` actions the Import screen uses.
struct ActivityImportActions {
    var pause: () -> Void
    var resume: () -> Void
    /// Ending asks first: the caller shows the confirmation, then calls `ImporterModel.endImport()`.
    var askToEnd: () -> Void

    func perform(_ control: ActivityControl) {
        switch control {
        case .pause: pause()
        case .resume: resume()
        case .endImport: askToEnd()
        }
    }
}

/// Pause or Resume as a direct button, and a menu with End Import…, for one import.
struct ActivityControlsView: View {
    let controls: [ActivityControl]
    let actions: ActivityImportActions

    var body: some View {
        HStack(spacing: Spacing.xxs) {
            if let direct = controls.first(where: { !$0.asksFirst }) {
                Button { actions.perform(direct) } label: {
                    Image(systemName: direct.symbol)
                        .font(.body.weight(.semibold))
                        .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(direct.accessibilityLabel)
            }
            switch ActivityControlsLayout.make(askFirst: controls.filter(\.asksFirst)) {
            case .none:
                EmptyView()
            case .button(let control):
                // A button, not a menu: the pill and the Activity rows are rebuilt for every progress update.
                Button { actions.perform(control) } label: {
                    Image(systemName: control.symbol)
                        .font(.body.weight(.semibold))
                        .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(control.accessibilityLabel)
            case .menu(let asking):
                StableMenu(key: asking.map(\.title)) {
                    ForEach(asking, id: \.title) { control in
                        Button { actions.perform(control) } label: { Label(control.title, systemImage: control.symbol) }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                        .contentShape(Rectangle())
                }
                .equatable()
                .accessibilityLabel("More import options")
                .accessibilityIdentifier("activity.pill.more")
            }
        }
    }
}

/// The one app-wide activity indicator: a capsule above the tab bar with what is running, a one-line
/// status and progress. One activity: a tap opens its screen. Several: "2 running", and a tap opens a
/// small list to pick from.
/// An import (the importer's own report) also gets Pause or Resume as a direct button and End Import… in a menu.
struct ActivityPill: View {
    let items: [ActivityItem]
    let open: (ActivityPlace) -> Void
    var importActions: ActivityImportActions?

    @State private var showList = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = SampleTicker.watch()
        if let summary = ActivityCenter.summary(items) {
            let controls = importActions == nil ? [] : ActivityControls.controls(forPill: items)
            HStack(spacing: Spacing.xs) {
                Button {
                    if items.count == 1 { open(items[0].place) } else { showList = true }
                } label: {
                    label(summary: summary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilityLabel(summary: summary))
                .accessibilityHint(items.count == 1 ? "Opens its screen" : "Shows what is running")
                .accessibilityAddTraits(.updatesFrequently)
                if let importActions, !controls.isEmpty {
                    ActivityControlsView(controls: controls, actions: importActions)
                }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.s)
            .frame(minHeight: 50)
            .frame(maxWidth: 460)
            .background(.regularMaterial, in: Capsule())
            .overlay(alignment: .bottom) {
                if let progress = ActivityCenter.overallProgress(items) {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: max(6, proxy.size.width * progress), height: 3)
                    }
                    .frame(height: 3)
                    .padding(.horizontal, Spacing.xl)
                    .padding(.bottom, 2)
                    .accessibilityHidden(true)
                }
            }
            .overlay(Capsule().strokeBorder(Color.dsSeparator.opacity(0.5), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
            .contentShape(Capsule())
            // One slot row at every text size (like the tab bar): the full text is in Activity and VoiceOver.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .popover(isPresented: $showList, arrowEdge: .bottom) {
                ActivityList(items: items, importActions: importActions) { place in
                    showList = false
                    open(place)
                }
                .presentationCompactAdaptation(.sheet)
                .presentationDetents([.medium, .large])
            }
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func label(summary: String) -> some View {
        HStack(spacing: Spacing.s) {
            icon
            VStack(alignment: .leading, spacing: 0) {
                Text(summary)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let detail = ActivityCenter.summaryDetail(items), !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let progress = ActivityCenter.overallProgress(items) {
                Text(progress.formatted(.percent.precision(.fractionLength(0))))
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
            }
            Image(systemName: items.count == 1 ? "chevron.right" : "chevron.up")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var icon: some View {
        if let status = ActivityCenter.leadingStatus(items), status != .running {
            Image(systemName: status.symbol)
                .font(.title3)
                .foregroundStyle(StatusStyle.color(status))
                .frame(width: 26)
                .accessibilityHidden(true)
        } else if let progress = ActivityCenter.overallProgress(items) {
            ProgressRing(progress: progress, lineWidth: 3)
                .frame(width: 22, height: 22)
                .frame(width: 26)
                .accessibilityHidden(true)
        } else if items.count == 1 {
            Image(systemName: items[0].kind.symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 26)
                .accessibilityHidden(true)
        } else {
            Text("\(items.count)")
                .font(.footnote.weight(.bold).monospaced())
                .foregroundStyle(Color.dsOnAccent)
                .frame(width: 24, height: 24)
                .background(Color.accentColor, in: Circle())
                .accessibilityHidden(true)
        }
    }

    private func accessibilityLabel(summary: String) -> String {
        var parts = [summary]
        if let detail = ActivityCenter.summaryDetail(items), !detail.isEmpty { parts.append(detail) }
        if let progress = ActivityCenter.overallProgress(items) { parts.append(StatusWording.percent(progress)) }
        return parts.joined(separator: ", ")
    }
}

/// What is running, one row each; a tap opens the screen that owns it.
struct ActivityList: View {
    let items: [ActivityItem]
    var importActions: ActivityImportActions?
    let open: (ActivityPlace) -> Void
    var center: ActivityCenter = .shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(items) { item in
                HStack(spacing: Spacing.xs) {
                Button { open(item.place) } label: {
                    HStack(spacing: Spacing.m) {
                        Image(systemName: item.kind.symbol)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 28)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            StatusLabel(kind: item.status, text: item.title, progress: item.progress,
                                        font: .subheadline.weight(.semibold))
                            if let detail = item.detail, !detail.isEmpty {
                                Text(detail).font(.footnote).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if let progress = item.progress {
                                ProgressView(value: progress)
                                    .accessibilityHidden(true)
                                if let estimate = center.estimate(for: item) {
                                    TimeEstimateText(estimate: estimate)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: HitTarget.minimum)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens its screen")
                if let importActions {
                    let controls = ActivityControls.controls(for: item)
                    if !controls.isEmpty { ActivityControlsView(controls: controls, actions: importActions) }
                }
                }
            }
            .navigationTitle("Activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { CloseButton { dismiss() } }
            }
        }
        .frame(minWidth: 320, minHeight: 240)
    }
}
