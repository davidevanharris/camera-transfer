import SwiftUI
import UIKit

/// One animal illustration. It bobs gently and hops when tapped.
struct AnimalSprite: View {
    var animal: Animal
    var mood: FrogMood
    var size: CGFloat
    var delay: Double = 0

    @State private var bobbing = false
    @State private var hopping = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let image = SpriteStore.image(for: animal, mood: mood) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Image(systemName: "pawprint.fill").font(.largeTitle).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.28), radius: 4, y: 5)
        .offset(y: (bobbing ? -4 : 0) + (hopping ? -26 : 0))
        .rotationEffect(.degrees(bobbing ? -1 : 0))
        .contentShape(Rectangle())
        .onTapGesture { hop() }
        .accessibilityElement()
        .accessibilityLabel("\(animal.common), \(animal.latin)\(animal.isWildcard ? ", today's wildcard" : "")")
        .accessibilityAddTraits(.isImage)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true).delay(delay)) {
                bobbing = true
            }
        }
    }

    private func hop() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        guard !reduceMotion else { return }
        withAnimation(.spring(response: 0.22, dampingFraction: 0.5)) { hopping = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { hopping = false }
        }
    }
}

/// Common and Latin name on a dark backing, readable over grass or snow.
struct NameTag: View {
    var animal: Animal
    var near: Bool

    var body: some View {
        VStack(spacing: 0) {
            Text(animal.common).font((near ? Font.subheadline : Font.footnote).weight(.semibold))
            Text(animal.latin).font(near ? .footnote : .caption).italic()
            if animal.isWildcard {
                Text("Today's wildcard")
                    .font(.caption2.weight(.bold))
                    .textCase(.uppercase)
                    .foregroundStyle(Color(red: 1, green: 0.84, blue: 0.29))
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 11))
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityHidden(true)
    }
}

/// Rolling ground with a wavy top edge, drawn in a 430 x 412 design space and stretched to fit.
struct HillShape: Shape {
    var start: CGPoint
    var curves: [(CGPoint, CGPoint, CGPoint)]

    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 430
        let sy = rect.height / 412
        func point(_ p: CGPoint) -> CGPoint { CGPoint(x: rect.minX + p.x * sx, y: rect.minY + p.y * sy) }
        var path = Path()
        path.move(to: point(start))
        for curve in curves {
            path.addCurve(to: point(curve.2), control1: point(curve.0), control2: point(curve.1))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }

    static let far = HillShape(start: CGPoint(x: 0, y: 26), curves: [
        (CGPoint(x: 80, y: -6), CGPoint(x: 150, y: 2), CGPoint(x: 215, y: 18)),
        (CGPoint(x: 280, y: 34), CGPoint(x: 360, y: 40), CGPoint(x: 430, y: 8)),
    ])
    static let mid = HillShape(start: CGPoint(x: 0, y: 120), curves: [
        (CGPoint(x: 100, y: 92), CGPoint(x: 190, y: 128), CGPoint(x: 270, y: 108)),
        (CGPoint(x: 350, y: 88), CGPoint(x: 390, y: 96), CGPoint(x: 430, y: 118)),
    ])
    static let near = HillShape(start: CGPoint(x: 0, y: 236), curves: [
        (CGPoint(x: 110, y: 206), CGPoint(x: 220, y: 250), CGPoint(x: 320, y: 226)),
        (CGPoint(x: 420, y: 202), CGPoint(x: 410, y: 214), CGPoint(x: 430, y: 228)),
    ])
}

/// The hour's animals in one landscape under one horizon: the first stands closest, the last furthest away.
struct LandscapeView: View {
    var animals: [Animal]
    var mood: FrogMood
    /// Mirrors the arrangement so it varies from hour to hour.
    var flipped: Bool = false

    struct Slot {
        /// 0 to 1 across the scene.
        let x: CGFloat
        /// 0 = on the horizon, 1 = right in front.
        let depth: CGFloat
        /// Sprite size in points at a 430-point-wide scene.
        let size: CGFloat
    }

    static func slots(for count: Int) -> [Slot] {
        switch count {
        case ...2:
            return [Slot(x: 0.30, depth: 1, size: 158), Slot(x: 0.70, depth: 0.34, size: 98)]
        case 3:
            return [Slot(x: 0.27, depth: 1, size: 150), Slot(x: 0.74, depth: 0.55, size: 110), Slot(x: 0.42, depth: 0.12, size: 72)]
        default:
            return [Slot(x: 0.25, depth: 1, size: 150), Slot(x: 0.76, depth: 0.66, size: 120),
                    Slot(x: 0.36, depth: 0.30, size: 86), Slot(x: 0.74, depth: 0.08, size: 64)]
        }
    }

    private struct Placed: Identifiable {
        let animal: Animal
        let slot: Slot
        let order: Int
        var id: String { animal.id }
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let scale = min(width / 430, 1.5)
            let slots = Self.slots(for: animals.count)
            let placed = animals.prefix(slots.count).enumerated().map { Placed(animal: $1, slot: slots[$0], order: $0) }
            let colors = groundColors

            ZStack {
                HillShape.far.fill(colors[0])
                HillShape.mid.fill(colors[1])
                HillShape.near.fill(colors[2])

                // Furthest first, so nearer animals overlap them.
                ForEach(placed.reversed()) { item in
                    let size = item.slot.size * scale
                    AnimalSprite(animal: item.animal, mood: mood, size: size, delay: Double(item.order) * 0.7)
                        .position(x: x(item.slot, width), y: baseline(item.slot, scale) - size / 2)
                }
                ForEach(placed) { item in
                    NameTag(animal: item.animal, near: item.slot.depth > 0.5)
                        .frame(width: item.slot.depth > 0.5 ? 176 : 150, height: 64, alignment: .top)
                        .position(x: x(item.slot, width), y: baseline(item.slot, scale) + 34)
                }
            }
            .animation(.easeInOut(duration: 0.4), value: animals)
        }
        .aspectRatio(430.0 / 432.0, contentMode: .fit)
        .frame(maxHeight: 648)
    }

    private func x(_ slot: Slot, _ width: CGFloat) -> CGFloat {
        (flipped ? 1 - slot.x : slot.x) * width
    }

    private func baseline(_ slot: Slot, _ scale: CGFloat) -> CGFloat {
        (10 + slot.depth * 335) * scale
    }

    /// Far, middle and near ground.
    private var groundColors: [Color] {
        switch mood {
        case .snowy: return [Color(hex: 0xDFE9F3), Color(hex: 0xEAF1F8), Color(hex: 0xF6F9FC)]
        case .clearNight: return [Color(hex: 0x2C5A52), Color(hex: 0x234E42), Color(hex: 0x1A4034)]
        case .hot: return [Color(hex: 0xD6C27A), Color(hex: 0xC7B05C), Color(hex: 0xB59A44)]
        case .stormy: return [Color(hex: 0x5C8A6A), Color(hex: 0x4A7C5C), Color(hex: 0x3A6C4C)]
        case .rainy: return [Color(hex: 0x6C9A78), Color(hex: 0x55886A), Color(hex: 0x44785A)]
        case .foggy: return [Color(hex: 0xA9BDB0), Color(hex: 0x8FAE98), Color(hex: 0x789F84)]
        default: return [Color(hex: 0x8CC48C), Color(hex: 0x68B06C), Color(hex: 0x4F9A55)]
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
