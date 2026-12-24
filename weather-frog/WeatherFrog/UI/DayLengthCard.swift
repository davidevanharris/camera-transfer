import SwiftUI

/// "Daylight today": how long the day is, how that compares with yesterday, which way the days are going,
/// a day and night bar, and one sentence on why. Hidden when there is nothing true to say.
struct DayLengthCard: View {
    var weather: Weather
    var latitude: Double
    @Environment(\.palette) private var palette

    var body: some View {
        if let today = weather.today, let story = DayLength.story(for: weather, latitude: latitude) {
            let bar = DayLength.bar(today: today, zone: weather.timeZone, kind: story.kind)
            Card(title: "Daylight today", symbol: "sun.horizon") {
                VStack(alignment: .leading, spacing: 10) {
                    Text(story.text)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color(red: 0.106, green: 0.133, blue: 0.314))
                            Capsule()
                                .fill(Color(red: 1, green: 0.831, blue: 0.353))
                                .frame(width: max(0, geo.size.width * bar.width))
                                .offset(x: geo.size.width * bar.left)
                        }
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.35), lineWidth: 1))
                    }
                    .frame(height: 18)
                    .accessibilityElement()
                    .accessibilityLabel(DayLength.barLabel(today: today, zone: weather.timeZone, kind: story.kind))
                    .accessibilityAddTraits(.isImage)
                    if today.hasSunTimes {
                        HStack {
                            Text("Sunrise \(Fmt.time(today.sunrise, in: weather.timeZone))")
                            Spacer(minLength: 8)
                            Text("Sunset \(Fmt.time(today.sunset, in: weather.timeZone))")
                        }
                        .font(.footnote)
                        .foregroundStyle(palette.secondary)
                    }
                    Text(story.why)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
