import ActivityKit
import SwiftUI
import WidgetKit

/// The Dynamic Island, shared by both configurations below.
func importDynamicIsland(_ context: ActivityViewContext<ImportActivityAttributes>) -> DynamicIsland {
    DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
            ImportSymbol(context: context)
                .font(.title2)
                .padding(.leading, 4)
        }
        DynamicIslandExpandedRegion(.trailing) {
            ImportTrailingText(context: context)
                .font(.headline)
                .padding(.trailing, 4)
        }
        DynamicIslandExpandedRegion(.center) {
            Text(context.state.title)
                .font(.headline)
                .lineLimit(1)
        }
        DynamicIslandExpandedRegion(.bottom) {
            VStack(alignment: .leading, spacing: 6) {
                ImportProgressBar(context: context)
                ImportDetailLine(context: context)
                    .font(.caption)
            }
            .padding(.horizontal, 4)
        }
    } compactLeading: {
        ImportSymbol(context: context)
    } compactTrailing: {
        ImportTrailingText(context: context)
    } minimal: {
        ImportMinimal(context: context)
    }
    .keylineTint(ImportStyle.tint(context))
}

/// Lock Screen banner and Dynamic Island for `ImportActivityAttributes` (iOS 17).
struct ImportLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ImportActivityAttributes.self) { context in
            ImportLockScreenView(context: context)
        } dynamicIsland: { context in
            importDynamicIsland(context)
        }
    }
}

/// The same, plus its own layout for the Apple Watch Smart Stack (iOS 18 and later). Without it the
/// watch shows only the compact Dynamic Island views.
@available(iOS 18.0, *)
struct ImportLiveActivityWidgetWithWatch: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ImportActivityAttributes.self) { context in
            ImportFamilyView(context: context)
        } dynamicIsland: { context in
            importDynamicIsland(context)
        }
        .supplementalActivityFamilies([.small])
    }
}

@available(iOS 18.0, *)
struct ImportFamilyView: View {
    let context: ActivityViewContext<ImportActivityAttributes>
    @Environment(\.activityFamily) private var family

    var body: some View {
        switch family {
        case .small:
            ImportWatchView(context: context)
        default:
            ImportLockScreenView(context: context)
        }
    }
}

/// Smart Stack: the percent large, the bar, and one short line.
struct ImportWatchView: View {
    let context: ActivityViewContext<ImportActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                ImportSymbol(context: context)
                Spacer(minLength: 4)
                ImportTrailingText(context: context)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(ImportStyle.tint(context))
            }
            ImportProgressBar(context: context)
            Text(ImportStyle.detail(context))
                .font(.caption2)
                .lineLimit(2)
                .foregroundStyle(.secondary)
        }
    }
}

enum ImportStyle {
    /// The app's amber accent (Instrument look); the widget target has no access to the app's palette.
    static let accent = Color(red: 0xFF / 255, green: 0xB2 / 255, blue: 0x24 / 255)
    /// Graphite banner behind the Lock Screen view, so the amber readouts read the same as in the app.
    static let banner = Color(red: 0x0B / 255, green: 0x0C / 255, blue: 0x0E / 255)

    static func tint(_ context: ActivityViewContext<ImportActivityAttributes>) -> Color {
        if context.isStale && !context.state.state.isFinal { return .orange }
        switch context.state.state {
        case .running: return accent
        case .paused: return .orange
        case .needsYou: return .yellow
        case .done: return .green
        case .stopped: return .gray
        }
    }

    static func symbol(_ context: ActivityViewContext<ImportActivityAttributes>) -> String {
        if context.isStale && !context.state.state.isFinal { return "pause.circle.fill" }
        return context.state.state.symbolName ?? context.attributes.kind.symbolName
    }

    /// What the line under the bar says.
    static func detail(_ context: ActivityViewContext<ImportActivityAttributes>) -> String {
        let state = context.state
        // The app stopped updating a running activity (iOS suspended it): the work is paused, not failed.
        if context.isStale && !state.state.isFinal {
            return "Open the app to continue"
        }
        if !state.phase.isEmpty { return state.phase }
        if let count = state.countLine { return count }
        return state.state.label
    }
}

struct ImportSymbol: View {
    let context: ActivityViewContext<ImportActivityAttributes>

    var body: some View {
        Image(systemName: ImportStyle.symbol(context))
            .foregroundStyle(ImportStyle.tint(context))
    }
}

/// Percent while running; "Paused" when the app stopped updating a running activity. Otherwise nothing:
/// the title already says the state ("Analysis paused", "Import finished"), and the line must not crowd it.
struct ImportTrailingText: View {
    let context: ActivityViewContext<ImportActivityAttributes>

    var body: some View {
        let state = context.state
        // The leading side already shows the state's symbol (pause, tick…), so this side never repeats
        // it: it shows how far the work got, or nothing.
        if !state.state.isFinal, let percent = state.percentText {
            Text(percent)
                .fontDesign(.monospaced)
                .monospacedDigit()
                .foregroundStyle(ImportStyle.tint(context))
        }
    }
}

struct ImportMinimal: View {
    let context: ActivityViewContext<ImportActivityAttributes>

    var body: some View {
        if let progress = context.state.progress, context.state.state == .running {
            ProgressView(value: progress)
                .progressViewStyle(.circular)
                .tint(ImportStyle.tint(context))
        } else {
            ImportSymbol(context: context)
        }
    }
}

struct ImportProgressBar: View {
    let context: ActivityViewContext<ImportActivityAttributes>

    var body: some View {
        if let progress = context.state.progress {
            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .tint(ImportStyle.tint(context))
        }
    }
}

/// "120 of 800 · About 14 min left" and, when an estimate exists, a countdown.
struct ImportDetailLine: View {
    let context: ActivityViewContext<ImportActivityAttributes>

    var body: some View {
        let now = Date()
        HStack(spacing: 6) {
            Text(ImportStyle.detail(context))
                .lineLimit(1)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if !context.isStale, context.state.showsCountdown(now: now), let end = context.state.estimatedEnd {
                Text(timerInterval: now...end, countsDown: true)
                    .fontDesign(.monospaced)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 70, alignment: .trailing)
                    .foregroundStyle(.secondary)
            } else if context.state.showsCountBesideDetail, let count = context.state.countLine,
                      !ImportStyle.detail(context).contains(count) {
                Text(count)
                    .fontDesign(.monospaced)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct ImportLockScreenView: View {
    let context: ActivityViewContext<ImportActivityAttributes>

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ImportSymbol(context: context)
                .font(.title2)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(context.state.title)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    ImportTrailingText(context: context)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ImportStyle.tint(context))
                }
                ImportProgressBar(context: context)
                ImportDetailLine(context: context)
                    .font(.subheadline)
            }
        }
        .padding(16)
        // Dark graphite banner whatever the Lock Screen's appearance (the app is dark only).
        .environment(\.colorScheme, .dark)
        .activityBackgroundTint(ImportStyle.banner)
        .activitySystemActionForegroundColor(.white)
    }
}
