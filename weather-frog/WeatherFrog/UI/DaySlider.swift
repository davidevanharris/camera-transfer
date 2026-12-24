import SwiftUI

/// Slide through the day: the sums behind the sun on its arc. The same arithmetic as web/js/slide-through-day.js.
enum DaySlide {
    static let name = "Slide through the day"
    /// The arc: how far its ends are from the edges, its ground line, how high it climbs, and the strip's height.
    static let pad: CGFloat = 28
    static let base: CGFloat = 40
    static let rise: CGFloat = 18
    static let height: CGFloat = 64

    /// The hours of today at the place, in order (usually 24).
    static func hours(in weather: Weather) -> [HourPoint] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = weather.timeZone
        return weather.hourly.filter { calendar.isDate($0.time, inSameDayAs: weather.current.time) }
    }

    /// Which of those hours it is now.
    static func nowIndex(in hours: [HourPoint], now: Date) -> Int {
        hours.lastIndex { $0.time <= now } ?? 0
    }

    /// The hour the slider is held at, or nil for now (also when that hour is not one of today's).
    static func hour(at time: Date?, in weather: Weather) -> HourPoint? {
        guard let time else { return nil }
        let today = hours(in: weather)
        guard let index = today.firstIndex(where: { $0.time == time }),
              index != nowIndex(in: today, now: weather.current.time) else { return nil }
        return today[index]
    }

    /// Where hour `index` of `count` sits on the arc in a strip `width` wide: low at both ends of the day, highest in the middle.
    static func point(index: Int, count: Int, width: CGFloat) -> CGPoint {
        let f: CGFloat = count > 1 ? CGFloat(index) / CGFloat(count - 1) : 0.5
        return CGPoint(x: pad + f * (width - 2 * pad), y: base - rise * 4 * f * (1 - f))
    }

    /// Which hour a finger at x (from the strip's left edge) is nearest to.
    static func index(x: CGFloat, count: Int, width: CGFloat) -> Int {
        guard count > 1 else { return 0 }
        let f = max(0, min(1, (x - pad) / max(1, width - 2 * pad)))
        return Int((f * CGFloat(count - 1)).rounded())
    }

    /// "Now · 54°" or "3 PM · 54°".
    static func label(hour: HourPoint, isNow: Bool, nowTemperature: Double, zone: TimeZone) -> String {
        "\(isNow ? "Now" : Fmt.hour(hour.time, in: zone)) · \(Fmt.temp(isNow ? nowTemperature : hour.temperature))"
    }

    /// The same in words, for VoiceOver: "3 PM, 54 degrees".
    static func spoken(hour: HourPoint, isNow: Bool, nowTemperature: Double, zone: TimeZone) -> String {
        "\(isNow ? "Now" : Fmt.hour(hour.time, in: zone)), \(Int((isNow ? nowTemperature : hour.temperature).rounded())) degrees"
    }

    /// One step of the drift back: the next hour toward now, or nil when it is there.
    static func stepToward(_ index: Int, now: Int) -> Int? {
        index == now ? nil : index + (now > index ? 1 : -1)
    }
}

/// A sun (a moon at night) on an arc above the landscape. Dragging it shows each hour of today; letting go drifts
/// back to now. It sits above the scene, so it never takes a touch meant for the animals.
struct DaySliderView: View {
    var weather: Weather
    /// The hour held on the slider. Nil means now.
    @Binding var selected: Date?
    /// "Keep the scene still": no drifting, the sun is simply back at now.
    var still = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var focused: Bool
    @State private var drift: Task<Void, Never>?
    /// True while a finger is on the strip. It goes back to false by itself when the touch ends or is taken away.
    @GestureState private var dragging = false

    var body: some View {
        let hours = DaySlide.hours(in: weather)
        if hours.count >= 2 {
            let nowIndex = DaySlide.nowIndex(in: hours, now: weather.current.time)
            let index = selected.flatMap { time in hours.firstIndex { $0.time == time } } ?? nowIndex
            let isNow = index == nowIndex
            let hour = hours[index]
            let night = !(isNow ? weather.current.condition.isDay : hour.condition.isDay)
            GeometryReader { geo in
                let width = geo.size.width
                let at = DaySlide.point(index: index, count: hours.count, width: width)
                let nowAt = DaySlide.point(index: nowIndex, count: hours.count, width: width)
                ZStack(alignment: .topLeading) {
                    Path { path in
                        path.move(to: CGPoint(x: DaySlide.pad, y: DaySlide.base))
                        path.addQuadCurve(to: CGPoint(x: width - DaySlide.pad, y: DaySlide.base),
                                          control: CGPoint(x: width / 2, y: DaySlide.base - 2 * DaySlide.rise))
                    }
                    .stroke(.white.opacity(0.7), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [1, 7]))
                    if !isNow {
                        // A small mark where now is, so it is easy to see where the sun will go back to.
                        Circle().fill(.white.opacity(0.9)).frame(width: 7, height: 7).position(nowAt)
                    }
                    face(night: night)
                        .frame(width: 44, height: 44)
                        .position(at)
                        .animation(still || reduceMotion ? nil : .linear(duration: 0.05), value: index)
                    Text(DaySlide.label(hour: hour, isNow: isNow, nowTemperature: weather.current.temperature, zone: weather.timeZone))
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 1)
                        .background(Color(red: 0.03, green: 0.08, blue: 0.14).opacity(0.5), in: Capsule())
                        .fixedSize()
                        .position(x: width / 2, y: DaySlide.height - 10)
                }
                .frame(width: width, height: DaySlide.height, alignment: .topLeading)
                .contentShape(Rectangle())
                // A touch anywhere on the strip takes the sun to that hour; it follows the finger until the finger lifts.
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($dragging) { _, state, _ in state = true }
                        .onChanged { value in
                            drift?.cancel()
                            let time = hours[DaySlide.index(x: value.location.x, count: hours.count, width: width)].time
                            if selected != time { selected = time }
                        }
                )
            }
            .frame(height: DaySlide.height)
            // Letting go, or a touch the system took away (a scroll, an alert): either way the sun goes back to now.
            .onChange(of: dragging) { _, isDragging in
                if !isDragging { letGo(hours: hours, nowIndex: nowIndex) }
            }
            .accessibilityElement()
            .accessibilityLabel(DaySlide.name)
            .accessibilityValue(DaySlide.spoken(hour: hour, isNow: isNow, nowTemperature: weather.current.temperature, zone: weather.timeZone))
            .accessibilityAdjustableAction { direction in
                drift?.cancel()
                let next = max(0, min(hours.count - 1, index + (direction == .increment ? 1 : -1)))
                selected = hours[next].time
            }
            .accessibilityFocused($focused)
            // VoiceOver has no "letting go": the hour stays while the slider is in focus and goes back when focus leaves.
            .onChange(of: focused) { _, isFocused in
                if !isFocused { letGo(hours: hours, nowIndex: nowIndex) }
            }
            // Leaving the screen part-way: no hour stays held behind.
            .onDisappear { drift?.cancel(); selected = nil }
        }
    }

    /// A sun by day, a crescent moon by night, drawn here (no picture file).
    @ViewBuilder
    private func face(night: Bool) -> some View {
        if night {
            Image(systemName: "moon.fill")
                .font(.system(size: 26))
                .foregroundStyle(Color(red: 0.98, green: 0.96, blue: 0.84))
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
        } else {
            Circle()
                .fill(Color(red: 1, green: 0.85, blue: 0.29))
                .overlay(Circle().stroke(.white.opacity(0.95), lineWidth: 2))
                .frame(width: 30, height: 30)
                .shadow(color: Color(red: 1, green: 0.84, blue: 0.31).opacity(0.85), radius: 7)
        }
    }

    /// Letting go: the sun drifts back along the arc to now, an hour at a time. When motion is reduced it is simply back.
    private func letGo(hours: [HourPoint], nowIndex: Int) {
        drift?.cancel()
        guard let time = selected, let start = hours.firstIndex(where: { $0.time == time }) else {
            selected = nil
            return
        }
        if still || reduceMotion {
            selected = nil
            return
        }
        drift = Task { @MainActor in
            var index = start
            while let next = DaySlide.stepToward(index, now: nowIndex), next != nowIndex {
                try? await Task.sleep(nanoseconds: 45_000_000)
                if Task.isCancelled { return }
                index = next
                selected = hours[index].time
            }
            try? await Task.sleep(nanoseconds: 45_000_000)
            if Task.isCancelled { return }
            selected = nil
        }
    }
}
