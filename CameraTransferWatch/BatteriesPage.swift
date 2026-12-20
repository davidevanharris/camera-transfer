import SwiftUI

/// The camera batteries the iPhone app last read, each with how old the reading is.
struct BatteriesPage: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            content(now: timeline.date)
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Camera batteries").font(.headline)
                if let status = store.status, !status.batteries.isEmpty {
                    ForEach(status.batteries) { battery in
                        HStack(spacing: 8) {
                            Image(systemName: Self.symbol(for: battery))
                                .foregroundStyle(battery.isLow ? Color.orange : Color.secondary)
                                .frame(width: 24)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(battery.name).font(.body)
                                Text(WatchWording.batteryNote(battery, now: now))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Text(WatchWording.batteryValue(battery)).font(.body).monospacedDigit()
                        }
                        .opacity(battery.connected ? 1 : 0.6)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(WatchWording.batteryAccessibility(battery, now: now))
                    }
                    if let status = store.status, status.age(at: now) >= WatchStaleness.quietBelow {
                        Text(WatchWording.updated(age: status.age(at: now)))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(WatchWording.noBatteries)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func symbol(for battery: WatchBattery) -> String {
        if battery.onExternalPower == true { return "battery.100.bolt" }
        guard let percent = battery.percent else { return "battery.50percent" }
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}
