import SwiftUI

/// Pip, the Weather Frog mascot: an original character drawn entirely in code.
/// Teal with a cream belly, three back spots and coral toes.
struct FrogView: View {
    var mood: FrogMood
    var dressed: Bool = true

    @State private var blinking = false
    @State private var breathing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let skin = Color(red: 0.16, green: 0.66, blue: 0.56)
    private let skinDark = Color(red: 0.09, green: 0.48, blue: 0.42)
    private let belly = Color(red: 0.98, green: 0.95, blue: 0.82)
    private let coral = Color(red: 0.98, green: 0.50, blue: 0.42)
    private let blush = Color(red: 0.99, green: 0.66, blue: 0.56)

    var body: some View {
        ZStack {
            // Back legs
            Ellipse().fill(skinDark).frame(width: 62, height: 44).offset(x: -62, y: 44)
            Ellipse().fill(skinDark).frame(width: 62, height: 44).offset(x: 62, y: 44)
            // Back feet
            foot.offset(x: -72, y: 64)
            foot.offset(x: 72, y: 64)

            // Body
            Ellipse().fill(skin).frame(width: 150, height: 118).offset(y: 14)
                .scaleEffect(breathing ? 1.02 : 1.0, anchor: .bottom)
            Ellipse().fill(belly).frame(width: 96, height: 62).offset(y: 42)

            // Spots
            Circle().fill(skinDark.opacity(0.6)).frame(width: 14, height: 14).offset(x: -60, y: 24)
            Circle().fill(skinDark.opacity(0.6)).frame(width: 9, height: 9).offset(x: -50, y: 40)
            Circle().fill(skinDark.opacity(0.6)).frame(width: 11, height: 11).offset(x: 60, y: 30)

            // Front feet
            foot.offset(x: -30, y: 70)
            foot.offset(x: 30, y: 70)

            // Eye bumps
            Circle().fill(skin).frame(width: 52, height: 52).offset(x: -34, y: -40)
            Circle().fill(skin).frame(width: 52, height: 52).offset(x: 34, y: -40)
            eye.offset(x: -34, y: -40)
            eye.offset(x: 34, y: -40)

            // Cheeks
            Circle().fill(blush).frame(width: 15, height: 15).offset(x: -54, y: -2)
            Circle().fill(blush).frame(width: 15, height: 15).offset(x: 54, y: -2)

            mouth.offset(y: -6)

            if dressed { outfit }
        }
        .frame(width: 220, height: 200)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) {
                breathing = true
            }
        }
        .task {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64.random(in: 2_500_000_000...5_000_000_000))
                withAnimation(.easeInOut(duration: 0.1)) { blinking = true }
                try? await Task.sleep(nanoseconds: 140_000_000)
                withAnimation(.easeInOut(duration: 0.1)) { blinking = false }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Pip the frog, \(accessibilityMood)")
    }

    private var accessibilityMood: String {
        switch mood {
        case .sunny: return "wearing sunglasses in the sun"
        case .clearNight: return "sleepy under the stars"
        case .cloudy: return "sitting under the clouds"
        case .foggy: return "peering through fog"
        case .rainy: return "in a yellow rain hat"
        case .stormy: return "hiding from the storm in a rain hat"
        case .snowy: return "in a wool hat and scarf"
        case .windy: return "holding on in the wind"
        case .hot: return "in sunglasses, feeling the heat"
        case .cold: return "wrapped in a scarf"
        }
    }

    private var foot: some View {
        HStack(spacing: 2) {
            Circle().fill(coral).frame(width: 11, height: 11)
            Circle().fill(coral).frame(width: 12, height: 12).offset(y: 2)
            Circle().fill(coral).frame(width: 11, height: 11)
        }
    }

    private var sleepy: Bool { mood == .clearNight }
    private var worried: Bool { mood == .stormy }

    private var eye: some View {
        ZStack {
            Circle().fill(.white).frame(width: 38, height: 38)
            Circle().fill(Color(red: 0.10, green: 0.14, blue: 0.16))
                .frame(width: 18, height: 18)
                .offset(y: worried ? -4 : 1)
            Circle().fill(.white).frame(width: 6, height: 6).offset(x: 4, y: worried ? -8 : -3)
            // Eyelid
            Circle().fill(skin).frame(width: 40, height: 40)
                .mask(alignment: .top) {
                    Rectangle().frame(height: blinking ? 40 : (sleepy ? 22 : 0))
                }
        }
    }

    private var mouth: some View {
        MouthShape(curve: worried ? -4 : (mood == .cold || mood == .foggy ? 3 : 12))
            .stroke(skinDark, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            .frame(width: 56, height: 16)
    }

    @ViewBuilder
    private var outfit: some View {
        switch mood {
        case .sunny, .hot:
            sunglasses
        case .rainy, .stormy:
            rainHat
        case .snowy:
            woolHat
            scarf
        case .cold, .windy:
            scarf
        default:
            EmptyView()
        }
    }

    private var sunglasses: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(.black.opacity(0.85)).frame(width: 40, height: 26).offset(x: -34, y: -38)
            RoundedRectangle(cornerRadius: 9).fill(.black.opacity(0.85)).frame(width: 40, height: 26).offset(x: 34, y: -38)
            Rectangle().fill(.black.opacity(0.85)).frame(width: 30, height: 4).offset(y: -42)
            RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.35)).frame(width: 12, height: 4)
                .rotationEffect(.degrees(-20)).offset(x: -40, y: -42)
            RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.35)).frame(width: 12, height: 4)
                .rotationEffect(.degrees(-20)).offset(x: 28, y: -42)
        }
    }

    private var rainHat: some View {
        let yellow = Color(red: 1.0, green: 0.80, blue: 0.16)
        return ZStack {
            Ellipse().fill(yellow.opacity(0.9)).frame(width: 150, height: 34).offset(y: -62)
            HalfDome().fill(yellow).frame(width: 96, height: 52).offset(y: -84)
            Capsule().fill(Color(red: 0.90, green: 0.62, blue: 0.08)).frame(width: 96, height: 6).offset(y: -62)
        }
    }

    private var woolHat: some View {
        let red = Color(red: 0.86, green: 0.24, blue: 0.27)
        return ZStack {
            HalfDome().fill(red).frame(width: 110, height: 56).offset(y: -84)
            Capsule().fill(.white).frame(width: 118, height: 16).offset(y: -60)
            Circle().fill(.white).frame(width: 22, height: 22).offset(y: -114)
        }
    }

    private var scarf: some View {
        let red = Color(red: 0.86, green: 0.24, blue: 0.27)
        return ZStack {
            Capsule().fill(red).frame(width: 118, height: 18).offset(y: 16)
            RoundedRectangle(cornerRadius: 5).fill(red).frame(width: 18, height: 44)
                .rotationEffect(.degrees(mood == .windy ? -55 : -8)).offset(x: 44, y: 34)
            Capsule().fill(.white.opacity(0.5)).frame(width: 118, height: 3).offset(y: 16)
        }
    }
}

private struct MouthShape: Shape {
    var curve: CGFloat
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.midY),
                          control: CGPoint(x: rect.midX, y: rect.midY + curve))
        return path
    }
}

private struct HalfDome: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addCurve(to: CGPoint(x: rect.maxX, y: rect.maxY),
                      control1: CGPoint(x: rect.minX, y: rect.minY - rect.height * 0.3),
                      control2: CGPoint(x: rect.maxX, y: rect.minY - rect.height * 0.3))
        path.closeSubpath()
        return path
    }
}

#Preview {
    VStack {
        FrogView(mood: .sunny)
        FrogView(mood: .rainy)
        FrogView(mood: .snowy)
    }
}
