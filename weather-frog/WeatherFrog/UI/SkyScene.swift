import SwiftUI

/// Sky colours for a mood, shared by the scene and the screen background.
enum SkyPalette {
    static func colors(for mood: FrogMood, isDay: Bool) -> [Color] {
        switch mood {
        case .sunny:
            return [Color(red: 0.25, green: 0.60, blue: 0.95), Color(red: 0.62, green: 0.84, blue: 0.98)]
        case .hot:
            return [Color(red: 0.96, green: 0.58, blue: 0.26), Color(red: 0.99, green: 0.82, blue: 0.48)]
        case .clearNight:
            return [Color(red: 0.05, green: 0.07, blue: 0.20), Color(red: 0.16, green: 0.20, blue: 0.42)]
        case .cloudy, .windy, .cold:
            return isDay
                ? [Color(red: 0.42, green: 0.52, blue: 0.64), Color(red: 0.68, green: 0.75, blue: 0.82)]
                : [Color(red: 0.10, green: 0.13, blue: 0.22), Color(red: 0.24, green: 0.28, blue: 0.38)]
        case .foggy:
            return isDay
                ? [Color(red: 0.58, green: 0.63, blue: 0.68), Color(red: 0.78, green: 0.81, blue: 0.84)]
                : [Color(red: 0.16, green: 0.18, blue: 0.24), Color(red: 0.30, green: 0.33, blue: 0.38)]
        case .rainy:
            return isDay
                ? [Color(red: 0.26, green: 0.36, blue: 0.50), Color(red: 0.46, green: 0.56, blue: 0.68)]
                : [Color(red: 0.07, green: 0.10, blue: 0.18), Color(red: 0.18, green: 0.24, blue: 0.34)]
        case .stormy:
            return [Color(red: 0.12, green: 0.13, blue: 0.22), Color(red: 0.30, green: 0.31, blue: 0.42)]
        case .snowy:
            return isDay
                ? [Color(red: 0.52, green: 0.64, blue: 0.78), Color(red: 0.82, green: 0.88, blue: 0.94)]
                : [Color(red: 0.12, green: 0.16, blue: 0.28), Color(red: 0.30, green: 0.36, blue: 0.50)]
        }
    }
}

/// The illustrated header: sky, sun or moon, clouds, falling rain or snow, and the frog on a lily pad.
struct SkyScene: View {
    var species: FrogSpecies
    var mood: FrogMood
    var isDay: Bool
    var dressed: Bool
    /// Room left under the lily pad for the frog's name.
    var groundLift: CGFloat = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(colors: SkyPalette.colors(for: mood, isDay: isDay), startPoint: .top, endPoint: .bottom)

            GeometryReader { geo in
                let w = geo.size.width
                ZStack {
                    if mood == .sunny || mood == .hot {
                        Circle().fill(Color(red: 1.0, green: 0.86, blue: 0.30))
                            .frame(width: 84, height: 84)
                            .shadow(color: .yellow.opacity(0.7), radius: 30)
                            .position(x: w * 0.80, y: 64)
                    }
                    if mood == .clearNight {
                        Stars().fill(.white.opacity(0.9))
                        Image(systemName: "moon.fill")
                            .font(.system(size: 54))
                            .foregroundStyle(Color(red: 0.98, green: 0.96, blue: 0.84))
                            .position(x: w * 0.80, y: 64)
                    }
                    if showsClouds {
                        CloudShape().fill(cloudColor).frame(width: 150, height: 60).position(x: w * 0.24, y: 58)
                        CloudShape().fill(cloudColor.opacity(0.85)).frame(width: 190, height: 74).position(x: w * 0.72, y: 86)
                    }
                    if mood == .sunny {
                        CloudShape().fill(.white.opacity(0.85)).frame(width: 120, height: 46).position(x: w * 0.22, y: 70)
                    }
                    if mood == .foggy {
                        ForEach(0..<4, id: \.self) { i in
                            Capsule().fill(.white.opacity(0.28))
                                .frame(width: w * 0.9, height: 22)
                                .position(x: w * (i % 2 == 0 ? 0.42 : 0.58), y: 70 + CGFloat(i) * 44)
                        }
                    }
                }
            }

            // Pond
            Ellipse()
                .fill(Color(red: 0.14, green: 0.42, blue: 0.56).opacity(0.75))
                .frame(height: 90 + groundLift * 2)
                .scaleEffect(x: 1.5)
                .offset(y: 42 + groundLift)
            // Lily pad
            Ellipse()
                .fill(Color(red: 0.30, green: 0.62, blue: 0.30))
                .frame(width: 250, height: 50)
                .offset(y: -6 - groundLift)

            FrogView(species: species, mood: mood, dressed: dressed)
                .offset(y: -22 - groundLift)

            if particleKind != .nothing {
                Particles(kind: particleKind, animated: !reduceMotion)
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
