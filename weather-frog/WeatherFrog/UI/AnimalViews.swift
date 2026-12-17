import SwiftUI
import UIKit

/// One animal illustration. It moves in its own way for the weather (see AnimalMotion) and hops when tapped.
struct AnimalSprite: View {
    var animal: Animal
    var mood: FrogMood
    var size: CGFloat
    var delay: Double = 0
    /// Opens this animal's card.
    var onSelect: (Animal) -> Void = { _ in }

    /// 0 = on the horizon, 1 = right in front. Far animals are hazier.
    var depth: CGFloat = 1

    @State private var hopping = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.palette) private var palette
    @Environment(AppModel.self) private var model

    var body: some View {
        let moving = !reduceMotion && !model.calmScene && model.animationSpeed > 0
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate * model.animationSpeed + delay
            let pose = moving ? AnimalMotion.pose(kind: animal.kind, id: animal.id, mood: mood, time: time) : AnimalMotion.Pose()
            // Movements are designed for a 150-point animal and shrink with distance.
            let unit = Double(size) / 150
            picture
                .scaleEffect(x: pose.scaleX, y: pose.scaleY, anchor: .bottom)
                .rotationEffect(.degrees(pose.rotation), anchor: .bottom)
                .offset(x: pose.dx * unit, y: pose.dy * unit + (hopping ? -26 : 0))
        }
        .frame(width: size, height: size)
        .background(alignment: .bottom) {
            // Contact shadow, so the animal stands on the ground. It stays put while the animal moves.
            Ellipse()
                .fill(.black.opacity(0.12 + 0.10 * depth))
                .frame(width: size * 0.62, height: size * 0.09)
                .blur(radius: 3)
                .offset(y: 2)
        }
        .contentShape(Rectangle())
        .onTapGesture { hop() }
        .accessibilityElement()
        .accessibilityLabel("\(animal.common), \(animal.latin), \(AnimalOutfits.pose(kind: animal.kind, mood: mood))\(animal.isWildcard ? ", today's guest" : "")")
        .accessibilityAddTraits(.isImage)
        .accessibilityAction(named: "Show animal card") { onSelect(animal) }
    }

    private var picture: some View {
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
        // Distance haze: far animals take on a little of the horizon colour.
        .saturation(1 - 0.3 * (1 - depth))
        .brightness(0.05 * (1 - depth))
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
        VStack(spacing: 1) {
            // Names may wrap onto a second line and shrink a little, but are never cut off.
            Text(animal.common)
                .font((near ? Font.subheadline : Font.footnote).weight(.semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            Text(animal.latin)
                .font(near ? .footnote : .caption)
                .italic()
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            if animal.isWildcard {
                Label("Today's guest", systemImage: "star.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color(red: 1, green: 0.84, blue: 0.29))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color(hex: 0x0A140E).opacity(0.62), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .dynamicTypeSize(...DynamicTypeSize.large)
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
    @Environment(\.palette) private var palette
    var animals: [Animal]
    var mood: FrogMood
    /// Mirrors the arrangement so it varies from hour to hour.
    var flipped: Bool = false
    /// Opens an animal's card when its name is tapped.
    var onSelect: (Animal) -> Void = { _ in }

    /// One sentence describing the whole scene, for VoiceOver.
    static func summary(of animals: [Animal], mood: FrogMood) -> String {
        guard !animals.isEmpty else { return "An empty landscape." }
        let count = animals.count == 1 ? "One animal" : "\(animals.count) animals"
        // Each animal does its own thing, so each gets its own clause.
        let each = animals.map { "\($0.common) \(AnimalOutfits.pose(kind: $0.kind, mood: mood))" }
        return "\(count). " + each.joined(separator: "; ") + "."
    }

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
            return [Slot(x: 0.30, depth: 1, size: 158), Slot(x: 0.72, depth: 0.42, size: 104)]
        case 3:
            return [Slot(x: 0.26, depth: 1, size: 150), Slot(x: 0.74, depth: 0.62, size: 116), Slot(x: 0.46, depth: 0.18, size: 74)]
        default:
            return [Slot(x: 0.24, depth: 1, size: 150), Slot(x: 0.77, depth: 0.70, size: 122),
                    Slot(x: 0.38, depth: 0.34, size: 88), Slot(x: 0.70, depth: 0.10, size: 64)]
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
            let colors = palette.ground

            ZStack {
                HillShape.far.fill(colors[0])
                HillShape.mid.fill(colors[1])
                HillShape.near.fill(colors[2])

                // Furthest first, so nearer animals overlap them.
                ForEach(placed.reversed()) { item in
                    let size = item.slot.size * scale
                    AnimalSprite(animal: item.animal, mood: mood, size: size, delay: Double(item.order) * 0.7,
                                 onSelect: onSelect, depth: item.slot.depth)
                        .position(x: x(item.slot, width), y: baseline(item.slot, scale) - size / 2)
                }
                ForEach(placed) { item in
                    let tagWidth: CGFloat = min(item.slot.depth > 0.5 ? 200 : 168, width / 2 - 6)
                    // Keep the whole tag inside the scene on narrow phones.
                    let tagX = min(max(x(item.slot, width), tagWidth / 2 + 4), width - tagWidth / 2 - 4)
                    Button { onSelect(item.animal) } label: {
                        NameTag(animal: item.animal, near: item.slot.depth > 0.5)
                            .frame(width: tagWidth, height: Self.tagRoom, alignment: .top)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // VoiceOver reaches the card through the animal itself.
                    .accessibilityHidden(true)
                    .position(x: tagX, y: baseline(item.slot, scale) + 5 + Self.tagRoom / 2)
                }
            }
            .animation(.easeInOut(duration: 0.4), value: animals)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.summary(of: animals, mood: mood))
        // Tall enough that the nearest animal's whole name tag sits above the forecast cards.
        .aspectRatio(430.0 / 490.0, contentMode: .fit)
        .frame(maxHeight: 735)
    }

    /// Room under each animal for its tag: two lines of each name plus the guest line.
    static let tagRoom: CGFloat = 104

    private func x(_ slot: Slot, _ width: CGFloat) -> CGFloat {
        (flipped ? 1 - slot.x : slot.x) * width
    }

    private func baseline(_ slot: Slot, _ scale: CGFloat) -> CGFloat {
        (10 + slot.depth * 335) * scale
    }
}

/// Everything about one animal: both names, its ten weather outfits, and a checked fact when there is one.
struct AnimalCardView: View {
    var animal: Animal
    var mood: FrogMood
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let image = SpriteStore.image(for: animal, mood: mood) {
                        Image(uiImage: image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(maxWidth: 240)
                            .accessibilityLabel("\(animal.common), \(AnimalOutfits.pose(kind: animal.kind, mood: mood))")
                    }
                    VStack(spacing: 4) {
                        Text(animal.common).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                        Text(animal.latin).font(.title3).italic().foregroundStyle(.secondary)
                        Text(animal.isWildcard ? "Today's guest" : AnimalLibrary.title(for: animal.kind))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)

                    if let fact = AnimalFacts.all[animal.id] {
                        VStack(alignment: .leading, spacing: 6) {
                            if let home = fact.home, !home.isEmpty {
                                Label(home, systemImage: "globe.americas").font(.subheadline.weight(.semibold))
                            }
                            Text(fact.fact)
                            if let source = fact.source, !source.isEmpty {
                                Text("Source: \(source)").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Outfits for every weather").font(.headline)
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(FrogMood.spriteOrder, id: \.self) { outfit in
                                VStack(spacing: 4) {
                                    if let image = SpriteStore.image(for: animal, mood: outfit) {
                                        Image(uiImage: image).resizable().scaledToFit().frame(width: 88, height: 88)
                                    }
                                    Text(outfit.outfitTitle).font(.footnote.weight(.semibold))
                                }
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("\(outfit.outfitTitle): \(AnimalOutfits.pose(kind: animal.kind, mood: outfit))")
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
            }
            .navigationTitle(animal.common)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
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
