import SwiftUI

/// Under the days card: today's high beside the usual for this week, two small bars, and what "usual" means.
/// It takes no room until the usual has been worked out, and stays away if it cannot be (see TodayVsUsual.swift).
struct TodayVsUsualCard: View {
    var weather: Weather
    var place: Place
    var units: Units

    @State private var usual: TodayVsUsual.Usual?
    @State private var shownKey = ""
    @Environment(\.palette) private var palette

    /// One spot and one day. A new key starts a new look-up. (The usual is kept in °C, so units do not matter.)
    private var key: String {
        "\(TodayVsUsual.spot(place))|\(Int((weather.today?.date.timeIntervalSince1970 ?? 0) / 86_400))"
    }

    /// Only a fresh forecast asks: when the forecast itself could not be fetched, a saved usual is used or none.
    private var mayAsk: Bool { !weather.isCached && !weather.isOffline }

    private var taskKey: String { "\(key)|\(mayAsk)" }

    private var story: TodayVsUsual.Story? {
        guard let usual, shownKey == key else { return nil }
        return TodayVsUsual.story(todayHigh: weather.today?.high, usualHighC: usual.high, units: units)
    }

    var body: some View {
        let told = story
        VStack(alignment: .leading, spacing: 10) {
            if let story = told {
                let bar = TodayVsUsual.bar(today: story.today, usual: story.usual, units: units)
                Text(story.text)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 6) {
                    row("Today", value: story.today, share: bar.today, color: Color(red: 1, green: 0.831, blue: 0.353))
                    row("Usual", value: story.usual, share: bar.usual, color: .white.opacity(0.6))
                }
                .accessibilityElement()
                .accessibilityLabel(story.barLabel)
                .accessibilityAddTraits(.isImage)
                Text("\(TodayVsUsual.note) \(TodayVsUsual.source)")
                    .font(.footnote)
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(told == nil ? 0 : 16)
        .background(palette.card.opacity(told == nil ? 0 : 0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .foregroundStyle(.white)
        // It sits in a stack with no gap, right under the days card (HomeView), so it brings the usual gap between
        // cards (14 points) only when there is something to say. With nothing to say it has no height at all.
        .padding(.top, told == nil ? 0 : 14)
        .accessibilityHidden(told == nil)
        .task(id: taskKey) {
            guard let today = weather.today else { usual = nil; return }
            let wanted = key
            let found = await TodayVsUsual.usual(for: place, day: today.date, zone: weather.timeZone, ask: mayAsk)
            guard !Task.isCancelled else { return }
            usual = found
            shownKey = wanted
        }
    }

    private func row(_ name: String, value: Int, share: Double, color: Color) -> some View {
        HStack(spacing: 8) {
            Text(name)
                .font(.footnote)
                .frame(minWidth: 48, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.16))
                    Capsule().fill(color).frame(width: max(6, geo.size.width * share))
                }
            }
            .frame(height: 12)
            Text(Fmt.temp(Double(value)))
                .font(.footnote.weight(.semibold))
                .frame(minWidth: 40, alignment: .trailing)
        }
    }
}
