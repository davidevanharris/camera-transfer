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
    /// 0 for still air, up to 1 for a strong wind: bends the rain, pushes the snow and draws wind lines.
    var windiness: Double = 0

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

    /// The same sky, with the wind measured in the forecast's units.
    static func sky(for weather: Weather?, at date: Date = Date(), units: Units) -> WatchSky {
        var result = sky(for: weather, at: date)
        result.windiness = windiness(for: weather, units: units)
        return result
    }

    /// 0 below a fresh breeze (about 20 km/h), 1 at a strong wind (about 50 km/h), counting gusts a little.
    static func windiness(for weather: Weather?, units: Units) -> Double {
        guard let weather else { return 0 }
        let factor = units == .imperial ? 1.609 : 1.0
        let speed = max(weather.current.windSpeed, weather.current.windGusts * 0.7) * factor
        return min(1, max(0, (speed - 20) / 30))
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

/// The sky behind a screen. When `animated` is true the weather in it lives: clouds drift in two layers,
/// rain falls and splashes, snow tumbles, sun rays turn slowly, stars twinkle (with a shooting star now and
/// then), storms flash with lightning and wind lines blow past. A change of sky crossfades.
/// It holds a still frame under Reduce Motion, when the watch dims its screen (always on) and whenever the
/// app is not active.
struct SkyBackdrop: View {
    var sky: WatchSky
    var animated: Bool = false
    /// The weather drawn into the sky; turned down on screens full of words.
    var detail: Double = 1

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let moving = WatchMotion.allowsMotion(animated, reduceMotion: reduceMotion, dimmed: dimmed, phase: scenePhase)
        let shown = sky
        // Dimmed: a faint still picture of the weather, under a darker scrim.
        let amount = dimmed ? detail * 0.35 : detail
        // Rain, snow, storms and wind move fast and need about 20 frames a second. Sun rays, stars, clouds and fog
        // drift slowly (and are the blurred, costly ones to draw), so about 15 looks the same and saves battery.
        let fast = shown.kind == .rain || shown.kind == .drizzle || shown.kind == .storm || shown.kind == .snow
            || shown.windiness > 0.05
        let interval = fast ? 1.0 / 20.0 : 1.0 / 15.0
        ZStack {
            ZStack {
                LinearGradient(colors: [shown.top, shown.bottom], startPoint: .top, endPoint: .bottom)
                // The sun or moon: a soft glow in the upper corner, kept faint enough for white words to read over it.
                RadialGradient(colors: [shown.glow.opacity(0.35), shown.glow.opacity(0)],
                               center: UnitPoint(x: 0.85, y: 0.05), startRadius: 2, endRadius: 150)
            }
            .id(shown.mood)
            .transition(.opacity)

            TimelineView(.animation(minimumInterval: interval, paused: !moving)) { context in
                Canvas { canvas, size in
                    WeatherPainter.paint(sky: shown, in: &canvas, size: size,
                                         time: moving ? WatchMotion.clock(context.date) : 0,
                                         detail: amount)
                }
            }
            .id(shown.kind)
            .transition(.opacity)

            // A light dark scrim keeps white words readable everywhere (see the note at the top).
            Color.black.opacity(dimmed ? 0.55 : 0.12)
        }
        .animation(.easeInOut(duration: reduceMotion ? 0.6 : 1.2), value: shown.mood)
        .animation(.easeInOut(duration: 0.8), value: shown.kind)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Draws the weather into the sky with soft shapes. Every position is worked out from the time and fixed
/// "random" numbers, so nothing is stored, nothing grows, and a still frame (time 0) looks complete.
enum WeatherPainter {
    private static func seeded(_ index: Int, _ salt: Int) -> Double {
        WatchMotion.seeded(index, salt)
    }

    private static func circle(_ x: Double, _ y: Double, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }

    /// `time` is 0 for a still frame.
    static func paint(sky: WatchSky, in canvas: inout GraphicsContext, size: CGSize, time: Double, detail: Double) {
        let w = Double(size.width)
        let h = Double(size.height)
        guard w > 1, h > 1, detail > 0 else { return }
        let fair = sky.kind == .clear || sky.kind == .partlyCloudy
        if fair && sky.isDay {
            paintSun(sky: sky, in: &canvas, w: w, h: h, time: time, detail: detail)
        }
        if fair && !sky.isDay {
            paintStars(sky: sky, in: &canvas, w: w, h: h, time: time, detail: detail)
            paintMoon(sky: sky, in: &canvas, w: w, h: h, time: time, detail: detail)
        }
        paintClouds(sky: sky, in: &canvas, w: w, h: h, time: time, detail: detail)
        if sky.kind == .fog {
            paintFog(in: &canvas, w: w, h: h, time: time, detail: detail)
        }
        if sky.kind == .rain || sky.kind == .drizzle || sky.kind == .storm {
            paintRain(sky: sky, in: &canvas, w: w, h: h, time: time, detail: detail)
        }
        if sky.kind == .snow {
            paintSnow(sky: sky, in: &canvas, w: w, h: h, time: time, detail: detail)
        }
        if sky.kind == .storm && time > 0 {
            paintLightning(in: &canvas, w: w, h: h, time: time, detail: detail)
        }
        if sky.windiness > 0.05 {
            paintWind(sky: sky, in: &canvas, w: w, h: h, time: time, detail: detail)
        }
    }

    // MARK: Sun, moon and stars

    private static func paintSun(sky: WatchSky, in canvas: inout GraphicsContext, w: Double, h: Double, time: Double, detail: Double) {
        let cx = w * 0.85
        let cy = h * 0.05
        let strength = sky.kind == .clear ? 1.0 : 0.6
        let reach = max(w, h) * 0.95
        let centre = CGPoint(x: cx, y: cy)
        var rays = canvas
        rays.addFilter(.blur(radius: 3))
        let count = 10
        let spin = time * 0.05   // one slow turn every two minutes
        for i in 0..<count {
            let angle = spin + Double(i) * 2 * Double.pi / Double(count)
            let spread = 0.06 + 0.02 * sin(time * 0.7 + Double(i))
            var ray = Path()
            ray.move(to: CGPoint(x: cx + cos(angle) * 14, y: cy + sin(angle) * 14))
            ray.addLine(to: CGPoint(x: cx + cos(angle - spread) * reach, y: cy + sin(angle - spread) * reach))
            ray.addLine(to: CGPoint(x: cx + cos(angle + spread) * reach, y: cy + sin(angle + spread) * reach))
            ray.closeSubpath()
            let pulse = 0.7 + 0.3 * sin(time * 0.9 + Double(i) * 1.7)
            let alpha = 0.10 * pulse * strength * detail
            let fade = Gradient(colors: [sky.glow.opacity(alpha), sky.glow.opacity(0)])
            rays.fill(ray, with: .radialGradient(fade, center: centre, startRadius: 0, endRadius: reach * 0.8))
        }
        // The sun itself, breathing softly.
        let r = 16 + 2 * sin(time * 1.1)
        var core = canvas
        core.addFilter(.blur(radius: 6))
        core.fill(circle(cx, cy, r), with: .color(sky.glow.opacity(0.22 * strength * detail)))
    }

    private static func paintMoon(sky: WatchSky, in canvas: inout GraphicsContext, w: Double, h: Double, time: Double, detail: Double) {
        let cx = w * 0.84
        let cy = h * 0.09
        let r = 7.0
        var halo = canvas
        halo.addFilter(.blur(radius: 8))
        let pulse = 1 + 0.08 * sin(time * 0.6)
        halo.fill(circle(cx, cy, r * 2.2 * pulse), with: .color(sky.glow.opacity(0.22 * detail)))
        // A crescent: the moon with a round bite clipped out of it.
        var moon = canvas
        moon.clip(to: circle(cx + r * 0.5, cy - r * 0.25, r * 0.9), options: .inverse)
        moon.fill(circle(cx, cy, r), with: .color(sky.glow.opacity(0.6 * detail)))
    }

    private static func paintStars(sky: WatchSky, in canvas: inout GraphicsContext, w: Double, h: Double, time: Double, detail: Double) {
        let count = sky.kind == .clear ? 30 : 16
        for i in 0..<count {
            let x = seeded(i, 1) * w
            let y = seeded(i, 2) * h * 0.62
            let r = 0.6 + seeded(i, 3) * 1.1
            let twinkle = time > 0 ? 0.5 + 0.5 * sin(time * (0.8 + seeded(i, 4) * 1.6) + Double(i) * 1.3) : 0.75
            let alpha = 0.6 * twinkle * detail
            canvas.fill(circle(x, y, r), with: .color(.white.opacity(alpha)))
            if seeded(i, 5) > 0.82 {
                // The brightest stars sparkle with a little cross.
                let arm = r * (2.5 + 2 * twinkle)
                var sparkle = Path()
                sparkle.move(to: CGPoint(x: x - arm, y: y))
                sparkle.addLine(to: CGPoint(x: x + arm, y: y))
                sparkle.move(to: CGPoint(x: x, y: y - arm))
                sparkle.addLine(to: CGPoint(x: x, y: y + arm))
                canvas.stroke(sparkle, with: .color(.white.opacity(alpha * 0.6)), lineWidth: 0.6)
            }
        }
        // Now and then a shooting star.
        guard time > 0 else { return }
        let period = 9.0
        let slot = Int((time / period).rounded(.down))
        guard seeded(slot, 61) < 0.5 else { return }
        let e = time - Double(slot) * period - 1 - seeded(slot, 62) * 6
        guard e >= 0, e < 0.8 else { return }
        let sx = w * (0.3 + seeded(slot, 63) * 0.6)
        let sy = h * (0.05 + seeded(slot, 64) * 0.25)
        let dx = -0.88
        let dy = 0.47
        let travel = e * 150
        let hx = sx + dx * travel
        let hy = sy + dy * travel
        let tailLength = 34.0 * min(1, e / 0.2)
        let tx = hx - dx * tailLength
        let ty = hy - dy * tailLength
        let fade = 1 - e / 0.8
        var streak = Path()
        streak.move(to: CGPoint(x: tx, y: ty))
        streak.addLine(to: CGPoint(x: hx, y: hy))
        let colours = Gradient(colors: [.white.opacity(0), .white.opacity(0.85 * fade * detail)])
        canvas.stroke(streak, with: .linearGradient(colours, startPoint: CGPoint(x: tx, y: ty), endPoint: CGPoint(x: hx, y: hy)),
                      style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
    }

    // MARK: Clouds and fog

    private static func paintClouds(sky: WatchSky, in canvas: inout GraphicsContext, w: Double, h: Double, time: Double, detail: Double) {
        let far: Int
        let near: Int
        switch sky.kind {
        case .clear, .fog:
            return
        case .partlyCloudy:
            far = 1
            near = 2
        case .drizzle, .snow:
            far = 2
            near = 3
        case .cloudy, .rain, .storm:
            far = 3
            near = 3
        }
        let tint: Color = sky.kind == .storm ? Color(white: 0.62) : .white
        let base = (sky.kind == .partlyCloudy ? 0.20 : 0.16) * detail
        let push = 1 + sky.windiness * 3
        // Far clouds: smaller, softer and slower, so the sky has depth.
        paintCloudLayer(in: &canvas, count: far, salt: 100, blur: 11, scale: 0.75, speed: 2.5 * push,
                        opacity: base * 0.7, top: 0.02, depth: 0.3, tint: tint, w: w, h: h, time: time)
        paintCloudLayer(in: &canvas, count: near, salt: 200, blur: 7, scale: 1.0, speed: 5.0 * push,
                        opacity: base, top: 0.08, depth: 0.45, tint: tint, w: w, h: h, time: time)
    }

    private static func paintCloudLayer(in canvas: inout GraphicsContext, count: Int, salt: Int, blur: Double, scale: Double,
                                        speed: Double, opacity: Double, top: Double, depth: Double, tint: Color,
                                        w: Double, h: Double, time: Double) {
        guard count > 0 else { return }
        var soft = canvas
        soft.addFilter(.blur(radius: blur))
        let colour = tint.opacity(opacity)
        for i in 0..<count {
            let cw = (70 + seeded(i, salt + 1) * 60) * scale
            let ch = (22 + seeded(i, salt + 2) * 14) * scale
            let span = w + cw + 40
            let v = speed * (0.7 + seeded(i, salt + 3) * 0.6)   // points per second
            let x = (seeded(i, salt + 4) * span + time * v).truncatingRemainder(dividingBy: span) - cw - 20
            let y = h * (top + seeded(i, salt + 5) * depth) + sin(time * 0.2 + Double(i)) * 2
            soft.fill(Path(ellipseIn: CGRect(x: x, y: y, width: cw, height: ch)), with: .color(colour))
            soft.fill(Path(ellipseIn: CGRect(x: x + cw * 0.18, y: y - ch * 0.5, width: cw * 0.45, height: ch * 1.05)),
                      with: .color(colour))
            soft.fill(Path(ellipseIn: CGRect(x: x + cw * 0.45, y: y - ch * 0.3, width: cw * 0.38, height: ch * 0.9)),
                      with: .color(colour))
        }
    }

    private static func paintFog(in canvas: inout GraphicsContext, w: Double, h: Double, time: Double, detail: Double) {
        var soft = canvas
        soft.addFilter(.blur(radius: 12))
        // Slow pale bands that breathe up and down and slide side to side.
        for i in 0..<5 {
            let y = h * (0.18 + Double(i) * 0.16) + sin(time * 0.1 + Double(i) * 1.3) * 4
            let shift = sin(time * 0.12 + Double(i) * 2.1) * 26
            soft.fill(Path(CGRect(x: -60 + shift, y: y, width: w + 120, height: 16)),
                      with: .color(.white.opacity(0.13 * detail)))
        }
        // Wide wisps drifting across.
        for i in 0..<3 {
            let span = w + 160
            let x = (seeded(i, 30) * span + time * (5 + Double(i) * 2)).truncatingRemainder(dividingBy: span) - 120
            let y = h * (0.25 + seeded(i, 31) * 0.55)
            soft.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 120, height: 34)),
                      with: .color(.white.opacity(0.10 * detail)))
        }
    }

    // MARK: Rain, snow, lightning, wind

    private static func paintRain(sky: WatchSky, in canvas: inout GraphicsContext, w: Double, h: Double, time: Double, detail: Double) {
        let count: Int
        let length: Double
        switch sky.kind {
        case .drizzle:
            count = 18
            length = 6
        case .storm:
            count = 38
            length = 13
        default:
            count = 30
            length = 11
        }
        let slant = 0.2 + sky.windiness * 0.55   // sideways for each point down
        let span = h + 30
        let xspan = w + 40
        for i in 0..<count {
            let nearDrop = seeded(i, 17) > 0.6
            let speed = (nearDrop ? 120.0 : 75.0) + seeded(i, 10) * 45
            let fall = (seeded(i, 12) * span + time * speed).truncatingRemainder(dividingBy: span) - 15
            var x = (seeded(i, 11) * xspan - fall * slant).truncatingRemainder(dividingBy: xspan)
            if x < 0 { x += xspan }
            x -= 20
            let len = length * (nearDrop ? 1.2 : 0.8)
            var line = Path()
            line.move(to: CGPoint(x: x, y: fall))
            line.addLine(to: CGPoint(x: x - len * slant, y: fall + len))
            canvas.stroke(line, with: .color(.white.opacity((nearDrop ? 0.34 : 0.2) * detail)),
                          lineWidth: nearDrop ? 1.2 : 0.8)
        }
        // Little splashes near the bottom, each in a new spot every time.
        guard time > 0, sky.kind != .drizzle else { return }
        for k in 0..<6 {
            let period = 0.8 + seeded(k, 70) * 0.6
            let shifted = time + seeded(k, 71) * period
            let cycle = Int((shifted / period).rounded(.down))
            let u = (shifted - Double(cycle) * period) / period
            guard u < 0.4 else { continue }
            let p = u / 0.4
            let spot = k * 1000 + cycle % 1000
            let sx = seeded(spot, 72) * w
            let sy = h * (0.82 + seeded(spot, 73) * 0.14)
            let rw = 3 + p * 9
            canvas.stroke(Path(ellipseIn: CGRect(x: sx - rw / 2, y: sy - rw * 0.15, width: rw, height: rw * 0.3)),
                          with: .color(.white.opacity(0.35 * (1 - p) * detail)), lineWidth: 0.8)
        }
    }

    private static func paintSnow(sky: WatchSky, in canvas: inout GraphicsContext, w: Double, h: Double, time: Double, detail: Double) {
        let drift = sky.windiness * 25
        let span = h + 10
        let xspan = w + 20
        for i in 0..<30 {
            let nearFlake = i % 3 == 0
            let speed = (nearFlake ? 20.0 : 10.0) + seeded(i, 13) * 10
            let fall = (seeded(i, 14) * span + time * speed).truncatingRemainder(dividingBy: span) - 5
            var x = (seeded(i, 15) * xspan + time * drift * (nearFlake ? 1.3 : 0.8)).truncatingRemainder(dividingBy: xspan) - 10
            x += sin(time * (0.6 + seeded(i, 18) * 0.6) + Double(i)) * (nearFlake ? 8 : 5)
            let r = nearFlake ? 1.8 + seeded(i, 16) * 1.2 : 0.8 + seeded(i, 16) * 0.8
            canvas.fill(circle(x, fall, r), with: .color(.white.opacity((nearFlake ? 0.75 : 0.45) * detail)))
            if nearFlake && r > 2.4 {
                // Big flakes turn slowly, with six little arms.
                let a = time * 0.8 + Double(i)
                var arms = Path()
                for k in 0..<3 {
                    let ang = a + Double(k) * Double.pi / 3
                    let ax = cos(ang) * r * 1.8
                    let ay = sin(ang) * r * 1.8
                    arms.move(to: CGPoint(x: x - ax, y: fall - ay))
                    arms.addLine(to: CGPoint(x: x + ax, y: fall + ay))
                }
                canvas.stroke(arms, with: .color(.white.opacity(0.5 * detail)), lineWidth: 0.6)
            }
        }
    }

    private static func paintLightning(in canvas: inout GraphicsContext, w: Double, h: Double, time: Double, detail: Double) {
        let flash = WatchMotion.lightning(at: time)
        guard flash > 0.01 else { return }
        canvas.fill(Path(CGRect(x: 0, y: 0, width: w, height: h)),
                    with: .color(Color(hex: 0xE6E4FF).opacity(0.18 * flash * detail)))
        guard flash > 0.5 else { return }
        // The bright flashes always fall inside one slot, so the bolt keeps its shape while it shows.
        let slot = WatchMotion.lightningSlot(at: time)
        var bolt = Path()
        var x = w * (0.2 + seeded(slot, 43) * 0.6)
        var y = 0.0
        bolt.move(to: CGPoint(x: x, y: y))
        let steps = 7
        for j in 1...steps {
            y = h * 0.6 * Double(j) / Double(steps)
            x += (seeded(slot * 11 + j, 44) - 0.5) * w * 0.14
            bolt.addLine(to: CGPoint(x: x, y: y))
        }
        var glowing = canvas
        glowing.addFilter(.blur(radius: 4))
        glowing.stroke(bolt, with: .color(Color(hex: 0xC9C4FF).opacity(0.8 * flash * detail)), lineWidth: 4)
        canvas.stroke(bolt, with: .color(.white.opacity(0.9 * flash * detail)),
                      style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
    }

    private static func paintWind(sky: WatchSky, in canvas: inout GraphicsContext, w: Double, h: Double, time: Double, detail: Double) {
        let strength = sky.windiness
        let count = 3 + Int(strength * 4)
        for i in 0..<count {
            let cycle = 2.0 + seeded(i, 91) * 1.5 - strength * 0.6
            let u = ((time + seeded(i, 92) * cycle) / cycle).truncatingRemainder(dividingBy: 1)
            let len = 30 + seeded(i, 93) * 30
            let x = -len + u * (w + len * 2)
            let y = h * (0.12 + seeded(i, 94) * 0.76) + sin(time * 2 + Double(i)) * 3
            var streak = Path()
            streak.move(to: CGPoint(x: x, y: y))
            streak.addCurve(to: CGPoint(x: x + len, y: y - 3),
                            control1: CGPoint(x: x + len * 0.3, y: y + 4),
                            control2: CGPoint(x: x + len * 0.7, y: y - 6))
            let alpha = 0.3 * WatchMotion.bump(u) * (0.5 + strength * 0.5) * detail
            canvas.stroke(streak, with: .color(.white.opacity(alpha)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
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
            // Cards ease in and out at the edges as the Digital Crown scrolls them.
            .modifier(CrownScrollEffect())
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
/// breathes, sways and turns a few degrees towards you and away, with a shadow that grows and shrinks below it,
/// so the flat picture feels a little round. Now and then it squashes (a blink) or hops, and it reacts to the
/// weather: it shivers in the cold, pants and droops in the heat, hops in puddles in the rain, flinches when
/// lightning flashes and leans into the wind. With `tappable` a tap makes it jump, with a tap on the wrist.
/// It holds still under Reduce Motion, when the screen dims and when the app is not active.
struct LivingAnimal: View {
    var id: String
    var size: CGFloat
    var animated: Bool = true
    var glow: Color = .white
    var reaction: AnimalReaction = .calm
    /// Only where the picture is not inside a link (a tap there opens the link instead).
    var tappable: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.scenePhase) private var scenePhase
    @State var tapDate: Date = .distantPast
    @State var flash = false
    @State var tapCount = 0

    var body: some View {
        let moving = WatchMotion.allowsMotion(animated, reduceMotion: reduceMotion, dimmed: dimmed, phase: scenePhase)
        let seed = WatchMotion.stableSeed(id)
        let shownReaction = reaction
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !moving)) { context in
            let t = WatchMotion.clock(context.date)
            let pose = moving
                ? AnimalPose.at(t, reaction: shownReaction, seed: seed, sinceTap: context.date.timeIntervalSince(tapDate))
                : AnimalPose.still
            picture(pose: pose, time: t, moving: moving)
        }
        .modifier(TapToBounce(enabled: tappable, action: tapped))
        .task(id: tapCount) {
            // Under Reduce Motion a tap only brightens the disc for a moment; this fades it back.
            guard tapCount > 0 else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.4)) { flash = false }
        }
        .accessibilityHidden(true)
    }

    private func picture(pose: AnimalPose, time: Double, moving: Bool) -> some View {
        let lift = CGFloat(pose.lift)
        let shadowAlpha = max(0.08, 0.22 - pose.lift * 1.5)
        let shadowWidth = size * max(0.3, 0.52 - lift * 1.2)
        let showTouches = moving && reaction != .calm && reaction != .stormy
        let shownReaction = reaction
        return ZStack {
            // The disc of light behind the animal.
            Circle()
                .fill(RadialGradient(colors: [glow.opacity(dimmed ? 0.18 : 0.95), glow.opacity(dimmed ? 0.06 : 0.55)],
                                     center: .init(x: 0.42, y: 0.35), startRadius: 1, endRadius: size * 0.6))
                .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                .brightness(flash ? 0.12 : 0)
                .frame(width: size, height: size)
            // Its shadow on the ground: smaller and lighter while it is up in the air.
            Ellipse()
                .fill(.black.opacity(shadowAlpha))
                .frame(width: shadowWidth, height: size * 0.08)
                .blur(radius: 2)
                .offset(y: size * 0.36)
            AnimalStill(id: id, size: size * 0.8)
                .scaleEffect(x: CGFloat(pose.scaleX), y: CGFloat(pose.scaleY), anchor: .bottom)
                .rotation3DEffect(.degrees(pose.turn), axis: (x: 0, y: 1, z: 0), anchor: .center, perspective: 0.6)
                .rotationEffect(.degrees(pose.tilt), anchor: .bottom)
                .offset(x: size * CGFloat(pose.dx), y: -size * lift)
                .opacity(dimmed ? 0.55 : 1)
            if showTouches {
                // Rain drops, breath puffs, heat waves or wind lines over the disc.
                Canvas { ctx, canvasSize in
                    ReactionPainter.paint(shownReaction, in: &ctx, size: canvasSize, time: time)
                }
                .frame(width: size, height: size)
                .allowsHitTesting(false)
            }
        }
        .frame(width: size, height: size)
    }

    private func tapped() {
        WatchMotion.tapHaptic()
        tapDate = Date()
        if reduceMotion || dimmed {
            withAnimation(.easeIn(duration: 0.12)) { flash = true }
        }
        tapCount += 1
    }
}
