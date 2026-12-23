import SwiftUI

/// Every colour a weather mood needs, chosen so white text on cards has a contrast of at least 4.5 to 1.
struct MoodPalette: Equatable {
    /// Sky from the top, through the middle, to the horizon.
    var sky: [Color]
    /// Ground from the far ridge to the foreground.
    var ground: [Color]
    /// The surface the cards sit on.
    var sheet: Color
    var card: Color
    var secondary: Color

    private init(_ sky: [UInt32], _ ground: [UInt32], sheet: UInt32, card: UInt32, secondary: UInt32, dim: Double = 0) {
        // `dim` blends towards a night blue for cloudy, rainy or snowy nights.
        func color(_ hex: UInt32, _ night: UInt32) -> Color {
            func channel(_ shift: UInt32) -> Double {
                let a = Double((hex >> shift) & 0xFF), b = Double((night >> shift) & 0xFF)
                return (a + (b - a) * dim) / 255
            }
            return Color(red: channel(16), green: channel(8), blue: channel(0))
        }
        self.sky = sky.map { color($0, 0x0B1030) }
        self.ground = ground.map { color($0, 0x183A33) }
        self.sheet = color(sheet, 0x0F2724)
        self.card = color(card, 0x1B2250)
        self.secondary = Color(hex: secondary)
    }

    static func make(_ mood: FrogMood, isDay: Bool) -> MoodPalette {
        let dim: Double = isDay ? 0 : 0.6
        switch mood {
        case .sunny:
            return MoodPalette([0x2C7BD6, 0x5AA6EC, 0xA9DAF7], [0xA8D49A, 0x7DBB6E, 0x569E4F], sheet: 0x2F5F3A, card: 0x1F5F9E, secondary: 0xCFE6FA)
        case .clearNight:
            return MoodPalette([0x0B1030, 0x18204A, 0x2E3A72], [0x2F5A58, 0x234A44, 0x183A33], sheet: 0x0F2724, card: 0x1B2250, secondary: 0xC9CDF0)
        case .cloudy:
            return MoodPalette([0x5A7190, 0x7F93AC, 0xB7C5D4], [0x9DBE9E, 0x7CA67F, 0x5C8D62], sheet: 0x31503A, card: 0x3E5068, secondary: 0xD5DEE8, dim: dim)
        case .foggy:
            return MoodPalette([0x7D8A97, 0x9CA7B2, 0xCBD2D8], [0xC2CCC6, 0x9FB3A6, 0x7E9A87], sheet: 0x3E5248, card: 0x4A5560, secondary: 0xDCE1E6, dim: dim)
        case .rainy:
            return MoodPalette([0x34496A, 0x4F6687, 0x7F93AE], [0x7EA18A, 0x5F8A6E, 0x46745A], sheet: 0x24402F, card: 0x2B3D57, secondary: 0xC8D6E8, dim: dim)
        case .stormy:
            return MoodPalette([0x15162A, 0x2A2C45, 0x4D4F6B], [0x5C7D6B, 0x45695A, 0x33574A], sheet: 0x1A2C26, card: 0x1E1F33, secondary: 0xC9CAE0)
        case .snowy:
            return MoodPalette([0x5F7FA6, 0x8EA9C9, 0xD4E2F0], [0xE6EEF6, 0xEEF3F9, 0xF8FAFD], sheet: 0x3D5A7D, card: 0x3D5A7D, secondary: 0xD6E3F2, dim: dim * 0.6)
        case .windy:
            return MoodPalette([0x4E6F96, 0x7C9BBE, 0xBFD3E6], [0xA3C88F, 0x7FB06C, 0x5B9550], sheet: 0x2F553A, card: 0x3E5068, secondary: 0xD5DEE8, dim: dim)
        case .hot:
            // A hot night is a clear night sky, not a daytime orange one.
            if !isDay { return make(.clearNight, isDay: false) }
            return MoodPalette([0xC8641E, 0xE8893A, 0xFBC879], [0xE2C27C, 0xCDA65A, 0xB08840], sheet: 0x5A3A1A, card: 0x8A4317, secondary: 0xFBE3CF)
        case .cold:
            return MoodPalette([0x4F6C8E, 0x7D97B5, 0xC8D8E8], [0xB9C9BE, 0x96AE9F, 0x748F7F], sheet: 0x34506E, card: 0x34506E, secondary: 0xD3E1F0, dim: dim)
        }
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = MoodPalette.make(.sunny, isDay: true)
}

extension EnvironmentValues {
    var palette: MoodPalette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

/// The sky behind everything: gradient, sun or moon, clouds, and falling rain or snow.
struct SkyScene: View {
    var mood: FrogMood
    var isDay: Bool
    /// The person asked for a still scene.
    var still: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(colors: MoodPalette.make(mood, isDay: isDay).sky, startPoint: .top, endPoint: .bottom)

            GeometryReader { geo in
                // On a wide screen the sun, moon and clouds belong to the scene column on the left, not behind the cards.
                let full = geo.size.width
                let w = full >= 820 ? min(full * 0.46, 560) : full
                ZStack {
                    if (mood == .sunny || mood == .hot) && isDay {
                        Circle().fill(Color(red: 1.0, green: 0.86, blue: 0.30))
                            .frame(width: 84, height: 84)
                            .shadow(color: .yellow.opacity(0.7), radius: 30)
                            .position(x: w * 0.86, y: 86)
                    }
                    if mood == .clearNight || (mood == .hot && !isDay) {
                        Stars().fill(.white.opacity(0.9))
                        Image(systemName: "moon.fill")
                            .font(.system(size: 54))
                            .foregroundStyle(Color(red: 0.98, green: 0.96, blue: 0.84))
                            .position(x: w * 0.86, y: 86)
                    }
                    if showsClouds {
                        // In the top corners, clear of the place name and the big temperature in the middle.
                        CloudShape().fill(cloudColor).frame(width: 104, height: 44).position(x: w * 0.06, y: 92)
                        CloudShape().fill(cloudColor.opacity(0.85)).frame(width: 112, height: 46).position(x: w * 0.95, y: 128)
                    }
                    if mood == .foggy {
                        ForEach(0..<4, id: \.self) { i in
                            Capsule().fill(.white.opacity(0.28))
                                .frame(width: w * 0.9, height: 22)
                                .position(x: w * (i % 2 == 0 ? 0.42 : 0.58), y: 250 + CGFloat(i) * 46)
                        }
                    }
                }
            }

            if particleKind != .nothing {
                Particles(kind: particleKind, animated: !reduceMotion && !still)
                    .allowsHitTesting(false)
            }
        }
        .clipped()
    }

    private var showsClouds: Bool {
        switch mood {
        case .cloudy, .rainy, .stormy, .snowy, .windy, .cold: return true
        default: return false
        }
    }

    private var cloudColor: Color {
        switch mood {
        case .stormy: return Color(red: 0.26, green: 0.27, blue: 0.34)
        case .rainy: return Color(red: 0.60, green: 0.65, blue: 0.72)
        default: return isDay ? .white.opacity(0.92) : Color(red: 0.50, green: 0.54, blue: 0.62)
        }
    }

    private var particleKind: Particles.Kind {
        switch mood {
        case .rainy: return .rain
        case .stormy: return .heavyRain
        case .snowy: return .snow
        case .windy: return .leaves
        default: return .nothing
        }
    }
}

struct CloudShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let h = rect.height
        let w = rect.width
        path.addRoundedRect(in: CGRect(x: rect.minX, y: rect.minY + h * 0.45, width: w, height: h * 0.55),
                            cornerSize: CGSize(width: h * 0.275, height: h * 0.275))
        path.addEllipse(in: CGRect(x: rect.minX + w * 0.14, y: rect.minY + h * 0.14, width: w * 0.36, height: h * 0.72))
        path.addEllipse(in: CGRect(x: rect.minX + w * 0.40, y: rect.minY, width: w * 0.42, height: h * 0.86))
        return path
    }
}

private struct Stars: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for i in 0..<36 {
            let x = Particles.noise(i, 1.7) * rect.width
            let y = Particles.noise(i, 9.2) * rect.height * 0.6
            let r = 0.8 + Particles.noise(i, 4.4) * 1.4
            path.addEllipse(in: CGRect(x: x, y: y, width: r * 2, height: r * 2))
        }
        return path
    }
}

/// Rain, snow or blowing leaves, drawn in one Canvas.
struct Particles: View {
    enum Kind { case nothing, rain, heavyRain, snow, leaves }
    var kind: Kind
    var animated: Bool

    static func noise(_ i: Int, _ salt: Double) -> Double {
        let v = sin(Double(i) * 12.9898 + salt * 78.233) * 43758.5453
        return v - floor(v)
    }

    var body: some View {
        if animated {
            TimelineView(.animation) { timeline in
                canvas(time: timeline.date.timeIntervalSinceReferenceDate)
            }
        } else {
            canvas(time: 0)
        }
    }

    private func canvas(time: Double) -> some View {
        Canvas { context, size in
            let count: Int
            switch kind {
            case .rain: count = 60
            case .heavyRain: count = 110
            case .snow: count = 70
            case .leaves: count = 9
            case .nothing: count = 0
            }
            for i in 0..<count {
                let seedX = Particles.noise(i, 1.0)
                let seedY = Particles.noise(i, 2.0)
                let speed = 0.6 + Particles.noise(i, 3.0) * 0.6
                switch kind {
                case .rain, .heavyRain:
                    let fall = (seedY + time * speed * 1.1).truncatingRemainder(dividingBy: 1)
                    let x = seedX * (size.width + 40) - fall * 30
                    let y = fall * (size.height + 30) - 15
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: y))
                    path.addLine(to: CGPoint(x: x - 4, y: y + 14))
                    context.stroke(path, with: .color(.white.opacity(0.55)), lineWidth: 1.6)
                case .snow:
                    let fall = (seedY + time * speed * 0.12).truncatingRemainder(dividingBy: 1)
                    let sway = sin(time * speed + Double(i)) * 10
                    let x = seedX * size.width + sway
                    let y = fall * (size.height + 20) - 10
                    let r = 1.5 + Particles.noise(i, 5.0) * 2.5
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r * 2, height: r * 2)),
                                 with: .color(.white.opacity(0.9)))
                case .leaves:
                    let drift = (seedX + time * speed * 0.25).truncatingRemainder(dividingBy: 1)
                    let x = drift * (size.width + 40) - 20
                    let y = seedY * size.height * 0.8 + sin(time * 2 + Double(i)) * 12
                    let rect = CGRect(x: x, y: y, width: 12, height: 6)
                    context.fill(Path(ellipseIn: rect), with: .color(Color(red: 0.80, green: 0.56, blue: 0.20).opacity(0.9)))
                case .nothing:
                    break
                }
            }
        }
    }
}
