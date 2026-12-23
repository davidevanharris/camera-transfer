import SwiftUI

// The look shared by every watch screen: a sky that follows the weather and the time of day,
// soft weather drawn into it (clouds, rain, snow, stars), dark glass cards for words, and the
// day's animal drawn as a small living picture.
//
// Contrast: every sky colour below was checked as sky plus sun or moon glow, with a 12% dark scrim
// on top (see `SkyBackdrop`): white text is at least 4.5:1 over every part of every sky, and most
// text also sits on a card. Drifting clouds are not counted.

// MARK: - Sky colours

struct WatchSky: Equatable {
    enum Mood: Equatable {
        case clearDay, partlyDay, cloudyDay, fog, wetDay, snowDay, storm
        case clearNight, cloudyNight, wetNight, snowNight, golden
    }

    var mood: Mood
    var kind: ConditionKind
    var isDay: Bool

    var top: Color {
        switch mood {
        case .clearDay: return Color(hex: 0x1C4E96)
        case .partlyDay: return Color(hex: 0x2A5688)
        case .cloudyDay: return Color(hex: 0x3A4A5E)
        case .fog: return Color(hex: 0x47525F)
        case .wetDay: return Color(hex: 0x22405E)
        case .snowDay: return Color(hex: 0x34557A)
        case .storm: return Color(hex: 0x1C1F33)
        case .clearNight: return Color(hex: 0x0A1030)
        case .cloudyNight: return Color(hex: 0x141A27)
        case .wetNight: return Color(hex: 0x0F1A2A)
        case .snowNight: return Color(hex: 0x18233A)
        case .golden: return Color(hex: 0x2A2C66)
        }
    }

    var bottom: Color {
        switch mood {
        case .clearDay: return Color(hex: 0x3B78BE)
        case .partlyDay: return Color(hex: 0x52799F)
        case .cloudyDay: return Color(hex: 0x5C6E84)
        case .fog: return Color(hex: 0x6B7581)
        case .wetDay: return Color(hex: 0x3E5C7A)
        case .snowDay: return Color(hex: 0x5E7B9C)
        case .storm: return Color(hex: 0x3A3352)
        case .clearNight: return Color(hex: 0x1E2A5C)
        case .cloudyNight: return Color(hex: 0x2B3344)
        case .wetNight: return Color(hex: 0x24344A)
        case .snowNight: return Color(hex: 0x34445E)
        case .golden: return Color(hex: 0xB65A55)
        }
    }

    /// The colour of the sun or moon glow.
    var glow: Color {
        switch mood {
        case .clearDay, .partlyDay: return Color(hex: 0xFFE7A3)
        case .golden: return Color(hex: 0xFFB36B)
        case .cloudyDay, .fog, .wetDay, .snowDay: return Color(hex: 0xDDE6F0)
        case .storm: return Color(hex: 0x8C86B8)
        case .clearNight, .cloudyNight, .wetNight, .snowNight: return Color(hex: 0xC9D4FF)
        }
    }

    /// A gentle tint for small accents (icons, the "Now" pill).
    var accent: Color {
        switch mood {
        case .clearDay, .partlyDay: return Color(hex: 0xFFD66B)
        case .golden: return Color(hex: 0xFFB36B)
        case .wetDay, .wetNight, .storm: return Color(hex: 0x7FD3FF)
        case .snowDay, .snowNight: return Color(hex: 0xD6ECFF)
        default: return Color(hex: 0xB8C8FF)
        }
    }

    static let calm = WatchSky(mood: .clearNight, kind: .clear, isDay: false)

    /// The sky for a forecast at a moment. Day or night comes from today's sunrise and sunset when the
    /// forecast has them (so a face left open all evening turns to night), otherwise from the forecast itself.
    static func sky(for weather: Weather?, at date: Date = Date()) -> WatchSky {
        guard let weather else { return .calm }
        let kind = weather.current.condition.kind
        var isDay = weather.current.condition.isDay
        var nearSunTurn = false
        if let today = weather.today, today.hasSunTimes {
            let sameDay = abs(date.timeIntervalSince(today.sunrise)) < 20 * 3600
            if sameDay {
                isDay = date >= today.sunrise && date < today.sunset
            }
            nearSunTurn = abs(date.timeIntervalSince(today.sunrise)) < 40 * 60
                || abs(date.timeIntervalSince(today.sunset)) < 40 * 60
        }
        let mood: Mood
        switch kind {
        case .clear, .partlyCloudy:
            if nearSunTurn { mood = .golden }
            else if isDay { mood = kind == .clear ? .clearDay : .partlyDay }
            else { mood = kind == .clear ? .clearNight : .cloudyNight }
        case .cloudy: mood = isDay ? .cloudyDay : .cloudyNight
        case .fog: mood = isDay ? .fog : .cloudyNight
        case .drizzle, .rain: mood = isDay ? .wetDay : .wetNight
        case .snow: mood = isDay ? .snowDay : .snowNight
        case .storm: mood = .storm
        }
        return WatchSky(mood: mood, kind: kind, isDay: isDay)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: - Backdrop

/// The sky behind a screen. When `animated` is true the clouds drift and rain or snow falls slowly;
/// it is perfectly still under Reduce Motion and when the watch dims its screen (always on).
struct SkyBackdrop: View {
    var sky: WatchSky
    var animated: Bool = false
    /// The weather drawn into the sky; turned down on screens full of words.
    var detail: Double = 1

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        let moving = animated && !reduceMotion && !dimmed
        ZStack {
            LinearGradient(colors: [sky.top, sky.bottom], startPoint: .top, endPoint: .bottom)
            // The sun or moon: a soft glow in the upper corner, kept faint enough for white words to read over it.
            RadialGradient(colors: [sky.glow.opacity(0.35), sky.glow.opacity(0)],
                           center: UnitPoint(x: 0.85, y: 0.05), startRadius: 2, endRadius: 150)
            if !dimmed {
                TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: !moving)) { context in
                    Canvas { canvas, size in
                        WeatherPainter.paint(sky: sky, in: &canvas, size: size,
                                             time: moving ? context.date.timeIntervalSinceReferenceDate : 0,
                                             detail: detail)
                    }
                }
            }
            // A light dark scrim keeps white words readable everywhere (see the note at the top).
            Color.black.opacity(dimmed ? 0.55 : 0.12)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Draws the weather into the sky with a few soft shapes. Positions come from fixed numbers, so the
/// picture is the same each time and a still frame (time 0) looks complete.
enum WeatherPainter {
    private static func seeded(_ index: Int, _ salt: Int) -> Double {
        let x = sin(Double(index * 127 + salt * 311) * 12.9898) * 43758.5453
        return x - x.rounded(.down)
    }

    static func paint(sky: WatchSky, in canvas: inout GraphicsContext, size: CGSize, time: Double, detail: Double) {
        let w = size.width, h = size.height
        // Stars on clear nights, twinkling very gently.
        if !sky.isDay, sky.kind == .clear || sky.kind == .partlyCloudy {
            for i in 0..<26 {
                let x = seeded(i, 1) * w, y = seeded(i, 2) * h * 0.62
                let r = 0.6 + seeded(i, 3) * 1.1
                let twinkle = 0.55 + 0.45 * sin(time * (0.6 + seeded(i, 4)) + Double(i))
                canvas.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r * 2, height: r * 2)),
                            with: .color(.white.opacity(0.55 * twinkle * detail)))
            }
        }
        // Clouds: soft blurred ovals that drift to the right and wrap around.
        let cloudCount: Int
        switch sky.kind {
        case .clear: cloudCount = 0
        case .partlyCloudy: cloudCount = 3
        case .fog: cloudCount = 0
        default: cloudCount = 5
        }
        if cloudCount > 0 {
            var soft = canvas
            soft.addFilter(.blur(radius: 9))
            for i in 0..<cloudCount {
                let speed = 3 + seeded(i, 5) * 4   // points per second: barely moving
                let span = w + 140
                let x = (seeded(i, 6) * span + time * speed).truncatingRemainder(dividingBy: span) - 70
                let y = h * (0.06 + seeded(i, 7) * 0.45)
                let cw = 70 + seeded(i, 8) * 60, ch = 22 + seeded(i, 9) * 14
                let opacity = (sky.kind == .partlyCloudy ? 0.20 : 0.16) * detail
                soft.fill(Path(ellipseIn: CGRect(x: x, y: y, width: cw, height: ch)), with: .color(.white.opacity(opacity)))
                soft.fill(Path(ellipseIn: CGRect(x: x + cw * 0.25, y: y - ch * 0.45, width: cw * 0.5, height: ch)),
                          with: .color(.white.opacity(opacity)))
            }
        }
        // Fog: slow pale bands.
        if sky.kind == .fog {
            var soft = canvas
            soft.addFilter(.blur(radius: 12))
            for i in 0..<4 {
                let y = h * (0.25 + Double(i) * 0.18)
                let shift = sin(time * 0.15 + Double(i)) * 20
                soft.fill(Path(CGRect(x: -40 + shift, y: y, width: w + 80, height: 16)),
                          with: .color(.white.opacity(0.14 * detail)))
            }
        }
        // Rain and drizzle: thin slanted streaks.
        if sky.kind == .rain || sky.kind == .drizzle || sky.kind == .storm {
            let count = sky.kind == .drizzle ? 18 : 30
            let length = sky.kind == .drizzle ? 6.0 : 11.0
            for i in 0..<count {
                let speed = 70 + seeded(i, 10) * 50
                let x0 = seeded(i, 11) * (w + 20)
                let span: Double = Double(h) + 20
                let fall: Double = seeded(i, 12) * span + time * speed
                let y: Double = fall.truncatingRemainder(dividingBy: span) - 10
                let x = x0 - (y / h) * 12
                var line = Path()
                line.move(to: CGPoint(x: x, y: y))
                line.addLine(to: CGPoint(x: x - 2.5, y: y + length))
                canvas.stroke(line, with: .color(.white.opacity(0.28 * detail)), lineWidth: 1)
            }
        }
        // Snow: small flakes that fall slowly and sway.
        if sky.kind == .snow {
            for i in 0..<28 {
                let speed = 10 + seeded(i, 13) * 12
                let span: Double = Double(h) + 10
                let fall: Double = seeded(i, 14) * span + time * speed
                let y: Double = fall.truncatingRemainder(dividingBy: span) - 5
                let x = seeded(i, 15) * w + sin(time * 0.8 + Double(i)) * 6
                let r = 1 + seeded(i, 16) * 1.6
                canvas.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r * 2, height: r * 2)),
                            with: .color(.white.opacity(0.6 * detail)))
            }
        }
    }
}

// MARK: - Cards and text

/// Dark glass behind a group of words, so they read clearly over any sky.
struct WatchCard: ViewModifier {
    @ScaledMetric(relativeTo: .body) private var padding: CGFloat = 10
    var tint: Color = .black

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(tint.opacity(0.28))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
                    )
            )
    }
}

extension View {
    func watchCard() -> some View { modifier(WatchCard()) }
}

extension ShapeStyle where Self == Color {
    /// Softer white for second lines; still above 4.5:1 on every sky with its scrim.
    static var softWhite: Color { Color.white.opacity(0.88) }
}

/// A small heading with a symbol, used at the top of each card.
struct CardHeading: View {
    var title: String
    var symbol: String
    var tint: Color

    var body: some View {
        Label {
            Text(title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint)
        }
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - The living animal

/// The day's animal, standing on a soft pale disc like a little window of light. When motion is allowed it
/// breathes, bobs and turns a few degrees towards you and away, with a shadow that grows and shrinks below it,
/// so the flat picture feels a little round. It holds still under Reduce Motion and when the screen dims.
struct LivingAnimal: View {
    var id: String
    var size: CGFloat
    var animated: Bool = true
    var glow: Color = .white

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        let moving = animated && !reduceMotion && !dimmed
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !moving)) { context in
            let t = moving ? context.date.timeIntervalSinceReferenceDate : 0
            let breath = sin(t * 2 * .pi / 3.4)            // one slow breath every few seconds
            let turn = sin(t * 2 * .pi / 7.0)              // a slow look left and right
            let bob = max(0, sin(t * 2 * .pi / 3.4 + 0.6)) // a soft little lift
            ZStack {
                // The disc of light behind the animal.
                Circle()
                    .fill(RadialGradient(colors: [glow.opacity(dimmed ? 0.18 : 0.95), glow.opacity(dimmed ? 0.06 : 0.55)],
                                         center: .init(x: 0.42, y: 0.35), startRadius: 1, endRadius: size * 0.6))
                    .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                    .frame(width: size, height: size)
                // Its shadow on the ground.
                Ellipse()
                    .fill(.black.opacity(0.22 - bob * 0.06))
                    .frame(width: size * (0.52 - bob * 0.05), height: size * 0.08)
                    .blur(radius: 2)
                    .offset(y: size * 0.36)
                AnimalStill(id: id, size: size * 0.8)
                    .scaleEffect(x: 1 - breath * 0.008, y: 1 + breath * 0.018, anchor: .bottom)
                    .rotation3DEffect(.degrees(turn * 10), axis: (x: 0, y: 1, z: 0), anchor: .center, perspective: 0.6)
                    .rotationEffect(.degrees(turn * 1.5), anchor: .bottom)
                    .offset(y: -bob * size * 0.03)
                    .opacity(dimmed ? 0.55 : 1)
            }
            .frame(width: size, height: size)
        }
        .accessibilityHidden(true)
    }
}
