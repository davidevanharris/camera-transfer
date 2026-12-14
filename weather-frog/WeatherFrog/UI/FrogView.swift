import SwiftUI

/// The frog on the lily pad, drawn entirely in code from a species' colours and markings.
struct FrogView: View {
    var species: FrogSpecies
    var mood: FrogMood
    var dressed: Bool = true

    @State private var blinking = false
    @State private var breathing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // Back legs and feet
            Ellipse().fill(species.legs).frame(width: 62, height: 44).offset(x: -62, y: 44)
            Ellipse().fill(species.legs).frame(width: 62, height: 44).offset(x: 62, y: 44)
            foot.offset(x: -72, y: 64)
            foot.offset(x: 72, y: 64)

            // Body with markings, then belly
            ZStack {
                bodyWithMarkings.offset(y: 14)
                Ellipse().fill(species.belly).frame(width: 96, height: 62).offset(y: 42)
            }
            .scaleEffect(breathing ? 1.025 : 1.0, anchor: .bottom)

            // Front feet
            foot.offset(x: -30, y: 70)
            foot.offset(x: 30, y: 70)

            eye.offset(x: -34, y: -40)
            eye.offset(x: 34, y: -40)

            MouthShape(curve: worried ? -8 : (mood == .cold || mood == .foggy ? 6 : 24))
                .stroke(species.mouth, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .frame(width: 56, height: 16)
                .offset(y: -6)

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
        .accessibilityLabel("\(species.common), \(accessibilityMood)")
    }

    private var accessibilityMood: String {
        guard dressed else { return "on a lily pad" }
        switch mood {
        case .sunny, .hot: return "wearing sunglasses"
        case .clearNight: return "sleepy under the stars"
        case .cloudy: return "sitting under the clouds"
        case .foggy: return "peering through fog"
        case .rainy, .stormy: return "in a yellow rain hat"
        case .snowy: return "in a wool hat and scarf"
        case .windy, .cold: return "wrapped in a scarf"
        }
    }

    private var sleepy: Bool { mood == .clearNight }
    private var worried: Bool { mood == .stormy }

    /// Body ellipse with the species' markings clipped to it. Coordinates match a 220 x 200 drawing.
    private var bodyWithMarkings: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.clip(to: Path(ellipseIn: rect))
            context.fill(Path(rect), with: .color(species.skin))

            func ellipse(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: cx - 35 - rx, y: cy - 55 - ry, width: rx * 2, height: ry * 2))
            }
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x - 35, y: y - 55) }

            for (index, color) in flankBars.enumerated() {
                let y = CGFloat(92 + index * 9)
                context.fill(Path(CGRect(x: 34 - 35, y: y - 55, width: 20, height: 9)), with: .color(color))
                context.fill(Path(CGRect(x: 166 - 35, y: y - 55, width: 20, height: 9)), with: .color(color))
            }

            let mark = GraphicsContext.Shading.color(species.mark)
            switch species.pattern {
            case .plain:
                break
            case .spots:
                let spots: [(CGFloat, CGFloat, CGFloat)] = [
                    (70, 86, 3.5), (94, 76, 3), (128, 78, 3.5), (151, 90, 3), (57, 112, 3.5), (163, 114, 3),
                    (110, 68, 3), (48, 134, 3), (172, 134, 3.5), (78, 100, 2.5), (142, 102, 2.5),
                ]
                for spot in spots {
                    context.fill(ellipse(spot.0, spot.1, spot.2, spot.2), with: mark)
                }
            case .blotches:
                let blotches: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
                    (64, 92, 12, 8), (110, 72, 15, 7), (154, 94, 11, 9), (52, 126, 8, 11),
                    (168, 128, 8, 11), (92, 104, 6, 4), (132, 106, 6, 4),
                ]
                for blotch in blotches {
                    context.fill(ellipse(blotch.0, blotch.1, blotch.2, blotch.3), with: mark)
                }
            case .stripes:
                var left = Path()
                left.move(to: point(74, 62))
                left.addQuadCurve(to: point(58, 168), control: point(46, 110))
                var right = Path()
                right.move(to: point(146, 62))
                right.addQuadCurve(to: point(162, 168), control: point(174, 110))
                let style = StrokeStyle(lineWidth: 9, lineCap: .round)
                context.stroke(left, with: mark, style: style)
                context.stroke(right, with: mark, style: style)
            case .hourglass:
                var glass = Path()
                glass.move(to: point(90, 60))
                glass.addLine(to: point(130, 60))
                glass.addLine(to: point(119, 73))
                glass.addLine(to: point(132, 88))
                glass.addLine(to: point(88, 88))
                glass.addLine(to: point(101, 73))
                glass.closeSubpath()
                context.fill(glass, with: mark)
                context.fill(ellipse(54, 118, 9, 13), with: mark)
                context.fill(ellipse(166, 118, 9, 13), with: mark)
            }
        }
        .frame(width: 150, height: 118)
    }

    /// Six alternating bars down each side, for the leaf frogs.
    private var flankBars: [Color] {
        guard !species.flank.isEmpty else { return [] }
        return (0..<6).map { species.flank[$0 % species.flank.count] }
    }

    private var foot: some View {
        HStack(spacing: 2) {
            Circle().fill(species.toes).frame(width: 11, height: 11)
            Circle().fill(species.toes).frame(width: 12, height: 12).offset(y: 2)
            Circle().fill(species.toes).frame(width: 11, height: 11)
        }
    }

    private var eye: some View {
        let pupilColor = Color(red: 0.07, green: 0.09, blue: 0.10)
        let pupilY: CGFloat = worried ? -4 : 1
        return ZStack {
            Circle().fill(species.skin).frame(width: 52, height: 52)
            Circle().fill(species.iris).frame(width: 38, height: 38)
            Circle().stroke(.white.opacity(0.35), lineWidth: 1.5).frame(width: 38, height: 38)
            Group {
                switch species.pupil {
                case .round:
                    Circle().fill(pupilColor).frame(width: 20, height: 20)
                case .vertical:
                    Capsule().fill(pupilColor).frame(width: 9, height: 24)
                case .horizontal:
                    Capsule().fill(pupilColor).frame(width: 22, height: 10)
                }
            }
            .offset(y: pupilY)
            Circle().fill(.white).frame(width: 6, height: 6).offset(x: 5, y: pupilY - 6)
            // Eyelid
            Circle().fill(species.skin).frame(width: 40, height: 40)
                .mask(alignment: .top) {
                    Rectangle().frame(height: blinking ? 40 : (sleepy ? 22 : 0))
                }
        }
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
        let lens = Color(red: 0.10, green: 0.10, blue: 0.10)
        return ZStack {
            RoundedRectangle(cornerRadius: 9).fill(lens).frame(width: 40, height: 26).offset(x: -34, y: -38)
            RoundedRectangle(cornerRadius: 9).fill(lens).frame(width: 40, height: 26).offset(x: 34, y: -38)
            Rectangle().fill(lens).frame(width: 30, height: 4).offset(y: -42)
            RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.4)).frame(width: 12, height: 4)
                .rotationEffect(.degrees(-20)).offset(x: -42, y: -43)
            RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.4)).frame(width: 12, height: 4)
                .rotationEffect(.degrees(-20)).offset(x: 26, y: -43)
        }
    }

    private var rainHat: some View {
        let yellow = Color(red: 1.0, green: 0.80, blue: 0.16)
        return ZStack {
            Ellipse().fill(yellow.opacity(0.95)).frame(width: 150, height: 34).offset(y: -62)
            HalfDome().fill(yellow).frame(width: 96, height: 52).offset(y: -88)
            Capsule().fill(Color(red: 0.90, green: 0.62, blue: 0.08)).frame(width: 96, height: 6).offset(y: -62)
        }
    }

    private var woolHat: some View {
        let red = Color(red: 0.86, green: 0.24, blue: 0.27)
        return ZStack {
            HalfDome().fill(red).frame(width: 110, height: 56).offset(y: -88)
            Capsule().fill(.white).frame(width: 118, height: 16).offset(y: -60)
            Circle().fill(.white).frame(width: 22, height: 22).offset(y: -112)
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
                      control1: CGPoint(x: rect.minX, y: rect.minY - rect.height * 0.15),
                      control2: CGPoint(x: rect.maxX, y: rect.minY - rect.height * 0.15))
        path.closeSubpath()
        return path
    }
}

#Preview {
    ScrollView {
        ForEach(FrogSpecies.all) { species in
            FrogView(species: species, mood: .sunny, dressed: false)
            Text(species.common)
            Text(species.latin).italic()
        }
    }
}
