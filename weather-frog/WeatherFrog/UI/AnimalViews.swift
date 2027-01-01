import SwiftUI
import UIKit

/// One cell of an animal's drawing, or a friendly placeholder until the drawing is in the app.
struct AnimalPicture: View {
    var animal: Animal
    var cell: Int
    var size: CGFloat

    var body: some View {
        Group {
            if let image = SpriteStore.image(for: animal, cell: cell) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                AnimalPlaceholder(id: animal.id, cell: cell, size: size)
            }
        }
        .frame(width: size, height: size)
    }
}

/// A rounded shape in the animal's own colour with a pawprint. It shows what the animal is doing, so the scene works before the drawings arrive.
struct AnimalPlaceholder: View {
    var id: String
    var cell: Int
    var size: CGFloat

    var body: some View {
        let hue = SpriteStore.placeholderHue(for: id)
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .fill(Color(hue: hue, saturation: 0.45, brightness: 0.85))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                        .stroke(Color.white.opacity(0.7), lineWidth: max(1, size * 0.02))
                )
                .frame(width: size * 0.7, height: size * 0.6)
            Image(systemName: "pawprint.fill")
                .font(.system(size: size * 0.26))
                .foregroundStyle(.white)
            if let symbol = Self.symbol(for: cell) {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.14, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: size * 0.24, y: -size * 0.2)
            }
            if let accessory = Self.accessory(for: cell) {
                AccessoryView(accessory: accessory, size: size * 0.3)
                    .offset(y: -size * 0.32)
            }
        }
        .frame(width: size, height: size, alignment: .center)
        .offset(y: size * 0.18)
        .accessibilityHidden(true)
    }

    static func symbol(for cell: Int) -> String? {
        switch cell {
        case 3: return "fork.knife"
        case 4: return "sparkles"
        case 5: return "zzz"
        default: return nil
        }
    }

    static func accessory(for cell: Int) -> AnimalAccessory? {
        switch cell {
        case 6: return .sunHat
        case 7: return .leaf
        case 8: return .scarf
        case 9: return .nightcap
        default: return nil
        }
    }
}

/// The small things the animals wear while resting, drawn with a few simple shapes.
struct AccessoryView: View {
    var accessory: AnimalAccessory
    var size: CGFloat

    var body: some View {
        ZStack {
            switch accessory {
            case .sunHat:
                Ellipse()
                    .fill(Color(red: 0.96, green: 0.84, blue: 0.48))
                    .frame(width: size, height: size * 0.28)
                    .offset(y: size * 0.18)
                Capsule()
                    .fill(Color(red: 0.93, green: 0.76, blue: 0.36))
                    .frame(width: size * 0.55, height: size * 0.42)
                Rectangle()
                    .fill(Color(red: 0.85, green: 0.30, blue: 0.25))
                    .frame(width: size * 0.55, height: size * 0.08)
                    .offset(y: size * 0.08)
            case .leaf:
                Ellipse()
                    .fill(Color(red: 0.30, green: 0.68, blue: 0.32))
                    .frame(width: size, height: size * 0.45)
                Rectangle()
                    .fill(Color(red: 0.20, green: 0.45, blue: 0.20))
                    .frame(width: size * 0.9, height: max(1, size * 0.04))
                Rectangle()
                    .fill(Color(red: 0.36, green: 0.30, blue: 0.18))
                    .frame(width: max(1, size * 0.06), height: size * 0.5)
                    .offset(y: size * 0.4)
            case .scarf:
                Capsule()
                    .fill(Color(red: 0.86, green: 0.22, blue: 0.24))
                    .frame(width: size, height: size * 0.26)
                Capsule()
                    .fill(Color(red: 0.86, green: 0.22, blue: 0.24))
                    .frame(width: size * 0.22, height: size * 0.6)
                    .offset(x: size * 0.25, y: size * 0.3)
                Capsule()
                    .fill(Color.white.opacity(0.85))
                    .frame(width: size * 0.22, height: size * 0.07)
                    .offset(x: size * 0.25, y: size * 0.5)
            case .nightcap:
                Triangle()
                    .fill(Color(red: 0.32, green: 0.40, blue: 0.78))
                    .frame(width: size * 0.7, height: size * 0.75)
                Circle()
                    .fill(Color.white)
                    .frame(width: size * 0.22, height: size * 0.22)
                    .offset(x: 0, y: -size * 0.38)
                Capsule()
                    .fill(Color.white)
                    .frame(width: size * 0.8, height: size * 0.16)
                    .offset(y: size * 0.36)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// One animal in the scene. Where it is and which picture it shows come from AnimalChoreography;
/// the gentle breathing (AnimalMotion) plays on top while it rests. Tapping makes it hop.
struct AnimalSprite: View {
    var animal: Animal
    var state: ChoreoState
    var mood: FrogMood
    var size: CGFloat
    /// 0 = far back, 1 = right in front. Far animals are hazier.
    var depth: CGFloat = 1
    /// Scene seconds for the breathing; nil when the scene stands still.
    var breathingTime: Double?
    /// Opens Learn more.
    var onSelect: (Animal) -> Void = { _ in }

    @State private var hopping = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let pose = Self.pose(animal: animal, state: state, mood: mood, time: breathingTime)
        // Movements are designed for a 150-point animal and shrink with distance.
        let unit = Double(size) / 150
        let flip: CGFloat = state.mirrored ? -1 : 1
        AnimalPicture(animal: animal, cell: state.cell, size: size)
            .scaleEffect(x: flip, y: 1)
            .scaleEffect(x: pose.scaleX, y: pose.scaleY, anchor: .bottom)
            .rotationEffect(.degrees(pose.rotation), anchor: .bottom)
            .offset(x: pose.dx * unit, y: pose.dy * unit + (hopping ? -26 : 0))
            .saturation(1 - 0.3 * (1 - depth))
            .brightness(0.05 * (1 - depth))
            .frame(width: size, height: size)
            .contentShape(Rectangle())
            .onTapGesture { hop() }
            .accessibilityElement()
            .accessibilityLabel("\(animal.common), \(animal.latin)")
            .accessibilityHint("Tap to make it hop.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { hop() }
            .accessibilityAction(named: "Learn more about \(animal.common)") { onSelect(animal) }
    }

    static func pose(animal: Animal, state: ChoreoState, mood: FrogMood, time: Double?) -> AnimalMotion.Pose {
        guard state.resting, let time = time else { return AnimalMotion.Pose() }
        return AnimalMotion.pose(kind: animal.kind, id: animal.id, mood: mood, time: time)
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

/// Common and Latin name on a dark backing, readable over grass or snow. Names wrap; they are never cut off.
struct NameTag: View {
    var animal: Animal
    var near: Bool

    var body: some View {
        VStack(spacing: 1) {
            Text(animal.shortCommon)
                .font((near ? Font.subheadline : Font.footnote).weight(.semibold))
                .lineLimit(nil)
            Text(animal.latin)
                .font(near ? .footnote : .caption)
                .italic()
                .lineLimit(nil)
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

/// The day's landscape with its animals, their behaviour loop and the four hidden spots.
struct LandscapeView: View {
    var landscape: Landscape?
    var animals: [Animal]
    var mood: FrogMood
    var isDay: Bool = true
    /// The day number, so found spots start again each day.
    var day: Int = 0
    /// Opens Learn more when a name tag is tapped.
    var onSelect: (Animal) -> Void = { _ in }
    /// How far the picture slides up behind the caption so the animals stand clear of the tab bar on a phone.
    var lift: CGFloat = 0

    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model

    @State private var sceneStart = Date()
    @State private var command: SceneCommand?
    @State private var found: Set<Int> = []
    @State private var sparkleSpot: Int?
    /// Whether the shared web animation engine is drawing the scene; the native scene is the fallback.
    @State private var webScene: WebSceneState = .loading

    enum WebSceneState {
        case loading, ready, failed
    }

    /// Room under the picture: the nearest animals' name tags (30) and the part the forecast sheet covers (26).
    /// Kept small so the whole scene fits above the tab bar on a small phone. The found-spots line sits
    /// under the title instead of at the bottom.
    static let tagRoom: CGFloat = 30
    static let lineRoom: CGFloat = 0
    static let sheetOverlap: CGFloat = 26
    static var extraHeight: CGFloat { tagRoom + lineRoom + sheetOverlap }

    /// One sentence describing the whole scene, for VoiceOver.
    static func summary(landscape: Landscape?, animals: [Animal]) -> String {
        var text = landscape.map { "Today's animals come from \($0.title). " } ?? ""
        guard !animals.isEmpty else { return text + "No animals right now." }
        let count = animals.count == 1 ? "One animal" : "\(animals.count) animals"
        text += "\(count): " + animals.map(\.common).joined(separator: ", ") + "."
        return text
    }

    /// Where the feet of an animal at this depth stand, as a share of the picture's height.
    static func baselineShare(depth: Double) -> Double {
        0.45 + 0.37 * depth
    }

    /// The day's key for found spots: nothing is kept beyond the day.
    private var resetKey: String { "\(landscape?.id ?? "none")-\(day)" }

    var body: some View {
        VStack(spacing: 6) {
            if let landscape = landscape {
                // One small caption that belongs to the picture: it must never read as the place of the forecast
                // above, so it is not a header and there is only one pill.
                Text(AnimalHomeWording.sceneCaption(title: landscape.title, found: found.count, spots: landscape.spots.count))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.92))
                    // One line, shrunk a little on a narrow phone: a second line made the top of the picture busy.
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.26), in: Capsule())
                    .padding(.horizontal, 12)
                    .accessibilityLabel(AnimalHomeWording.sceneCaptionSpoken(title: landscape.title, found: found.count, spots: landscape.spots.count))
                    .zIndex(1)   // stays in front when the picture slides up behind it
            }
            VStack(spacing: 0) {
                Color.clear.aspectRatio(1.5, contentMode: .fit)
                Color.clear.frame(height: Self.extraHeight)
            }
            .overlay {
                GeometryReader { geo in
                    scene(width: geo.size.width, height: geo.size.height)
                }
            }
            .padding(.top, -lift)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.summary(landscape: landscape, animals: animals))
        // Only when the day or the place changes: not each time the Forecast tab comes back into view.
        .onChange(of: resetKey) {
            found = []
            command = nil
            sparkleSpot = nil
        }
        // The Animal album keeps every secret spot found, across days (AnimalAlbum).
        .onChange(of: found) {
            if let id = landscape?.id, !found.isEmpty { model.noteSpots(found, landscape: id) }
        }
    }

    /// True while the web scene is loading or drawing; false once it has failed, or when it cannot be used here.
    private var usesWebScene: Bool {
        landscape != nil && webScene != .failed && SceneWebView.isAvailable
    }

    @ViewBuilder
    private func scene(width: CGFloat, height: CGFloat) -> some View {
        let picture = width / 1.5
        let frozen = AnimalChoreography.isFrozen(speed: model.animationSpeed, calm: model.calmScene, reduceMotion: reduceMotion)
        ZStack(alignment: .topLeading) {
            if usesWebScene {
                webLayer(width: width, height: height, picture: picture)
            } else {
                background(width: width, height: height, picture: picture)
                spotButtons(width: width, picture: picture)
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: frozen)) { timeline in
                    let time = timeline.date.timeIntervalSince(sceneStart) * model.animationSpeed
                    animalLayer(width: width, picture: picture, time: time, frozen: frozen)
                }
                if let index = sparkleSpot, let spot = landscape?.spots[safe: index] {
                    Image(systemName: "sparkles")
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(Color(red: 1, green: 0.92, blue: 0.45))
                        .shadow(color: .black.opacity(0.4), radius: 3)
                        .position(x: CGFloat(spot.x) * width, y: picture * 0.5)
                        .transition(.scale.combined(with: .opacity))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(width: width, height: height)
    }

    /// The web scene fills the whole frame: the page puts the picture at the top and the nearest name tags in the
    /// room under it. There the picture's darkened reflection continues the ground, as in the native scene.
    @ViewBuilder
    private func webLayer(width: CGFloat, height: CGFloat, picture: CGFloat) -> some View {
        let webHeight: CGFloat = height
        let band: CGFloat = max(0, height - picture)
        ZStack(alignment: .topLeading) {
            if webScene == .ready, band > 0, let id = landscape?.id, let image = SpriteStore.landscapeImage(id: id, lifelike: model.artStyle == "photo") {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: width, height: picture)
                    .scaleEffect(x: 1, y: -1)
                    .frame(width: width, height: band, alignment: .top)
                    .clipped()
                    .overlay(Color.black.opacity(0.25))
                    .brightness(isDay ? 0 : -0.22)
                    .saturation(isDay ? 1 : 0.75)
                    .offset(y: picture)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if webScene == .loading {
                // The still landscape while the page starts, so the scene is never an empty sky.
                background(width: width, height: height, picture: picture)
                    .brightness(isDay ? 0 : -0.22)   // night looks like night here too, as in the live scene
                    .saturation(isDay ? 1 : 0.75)
                    .allowsHitTesting(false)
            }
            SceneWebView(script: SceneScript.call(day: day, mood: mood.rawValue, night: !isDay,
                                                  speed: model.animationSpeed,
                                                  // Only the app's own "Keep the scene still" switch stops the animals here.
                                                  calm: model.calmScene,
                                                  style: model.artStyle,
                                                  sounds: model.animalSounds,
                                                  topPad: Double(lift)),
                         onReady: { webScene = .ready },
                         onAnimal: { id in openAnimal(id: id) },
                         onSpots: { list, name in updateFound(list, tapped: !name.isEmpty) },
                         onFailed: { webScene = .failed })
                .frame(width: width, height: webHeight)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .task {
            // A page that cannot load reports it at once (onFailed). This is only for a page that never answers:
            // a slow start (an old iPad, a cold start) can take several seconds and must not lose the scene.
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            if Task.isCancelled { return }
            if webScene == .loading { webScene = .failed }
        }
    }

    /// A tap on an animal's name tag in the web scene opens the same Learn more screen.
    /// (A tap on the animal itself makes it react; only when the scene is kept still does it open the screen too.)
    private func openAnimal(id: String) {
        if let animal = animals.first(where: { $0.id == id }) ?? AnimalLibrary.animal(id: id) {
            onSelect(animal)
        }
    }

    /// The page remembers the spots found today and sends the whole list after each tap, and after each scene
    /// update (then with no spot name). Only a real tap that found a new spot gives a small tap in the hand.
    private func updateFound(_ list: [Int], tapped: Bool) {
        let count = landscape?.spots.count ?? 0
        let new = Set(list.filter { $0 >= 0 && $0 < count })
        if tapped && new.count > found.count {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        found = new
    }

    @ViewBuilder
    private func background(width: CGFloat, height: CGFloat, picture: CGFloat) -> some View {
        // Never a negative height: a squeezed scene (a short iPad window) can be wider than it is tall.
        let extra = max(0, height - picture)
        if let id = landscape?.id, let image = SpriteStore.landscapeImage(id: id, lifelike: model.artStyle == "photo") {
            VStack(spacing: 0) {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: width, height: picture)
                // The foreground continues below the picture as a reflection, darkened so the name tags stay readable.
                Image(uiImage: image)
                    .resizable()
                    .frame(width: width, height: picture)
                    .scaleEffect(x: 1, y: -1)
                    .frame(width: width, height: extra, alignment: .top)
                    .clipped()
                    .overlay(Color.black.opacity(0.25))
            }
            .brightness(isDay ? 0 : -0.22)
            .saturation(isDay ? 1 : 0.75)
            .accessibilityHidden(true)
        } else {
            let colors = palette.ground
            ZStack {
                HillShape.far.fill(colors[0])
                HillShape.mid.fill(colors[1])
                HillShape.near.fill(colors[2])
            }
            .frame(width: width, height: max(0, height - picture * 0.3))
            .offset(y: picture * 0.3)
            .accessibilityHidden(true)
        }
    }

    /// Four invisible tap areas, each about a quarter of the scene wide, from the plants down to the ground.
    /// They are real buttons, so keyboard and VoiceOver users can find them too.
    @ViewBuilder
    private func spotButtons(width: CGFloat, picture: CGFloat) -> some View {
        if let landscape = landscape {
            ForEach(Array(landscape.spots.enumerated()), id: \.offset) { index, spot in
                let areaWidth = width / 4
                let areaHeight = picture * 2 / 3
                let centre = min(max(CGFloat(spot.x) * width, areaWidth / 2), width - areaWidth / 2)
                Button {
                    send(to: index)
                } label: {
                    Color.clear
                        .frame(width: areaWidth, height: areaHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Send the animals to \(spot.name)")
                .position(x: centre, y: picture / 3 + areaHeight / 2)
            }
        }
    }

    @ViewBuilder
    private func animalLayer(width: CGFloat, picture: CGFloat, time: Double, frozen: Bool) -> some View {
        let members = AnimalChoreography.members(for: animals).sorted { $0.depth < $1.depth }
        let scale = min(width / 430, 1.5)
        ZStack(alignment: .topLeading) {
            // Furthest first, so nearer animals overlap them.
            ForEach(members, id: \.id) { member in
                if let animal = animals.first(where: { $0.id == member.id }) {
                    SceneAnimalView(animal: animal, member: member,
                                    state: choreoState(member, time: time, frozen: frozen),
                                    mood: mood, width: width, picture: picture, scale: scale,
                                    breathingTime: frozen ? nil : time + Double(member.index) * 0.7,
                                    onSelect: onSelect)
                }
            }
            // Name tags on top of every animal.
            ForEach(members, id: \.id) { member in
                if let animal = animals.first(where: { $0.id == member.id }) {
                    SceneNameTag(animal: animal, member: member,
                                 state: choreoState(member, time: time, frozen: frozen),
                                 width: width, picture: picture, onSelect: onSelect)
                }
            }
        }
    }

    private func choreoState(_ member: SceneMember, time: Double, frozen: Bool) -> ChoreoState {
        if frozen {
            return AnimalChoreography.frozenState(for: member, mood: mood, command: command)
        }
        return AnimalChoreography.state(for: member, mood: mood, time: time, command: command)
    }

    private func send(to index: Int) {
        let now = Date().timeIntervalSince(sceneStart) * model.animationSpeed
        guard let spot = landscape?.spots[safe: index] else { return }
        command = SceneCommand(spot: index, x: spot.x, issuedAt: now)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if !found.contains(index) {
            found.insert(index)
            withAnimation(.easeOut(duration: 0.35)) { sparkleSpot = index }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                withAnimation(.easeIn(duration: 0.35)) {
                    if sparkleSpot == index { sparkleSpot = nil }
                }
            }
        }
    }
}

/// One animal in the scene with its shadow and, when it starts to move, its falling accessory.
struct SceneAnimalView: View {
    var animal: Animal
    var member: SceneMember
    var state: ChoreoState
    var mood: FrogMood
    var width: CGFloat
    var picture: CGFloat
    var scale: CGFloat
    var breathingTime: Double?
    var onSelect: (Animal) -> Void

    var body: some View {
        let size: CGFloat = CGFloat(member.size) * scale
        let base: CGFloat = picture * CGFloat(LandscapeView.baselineShare(depth: member.depth))
        let x: CGFloat = CGFloat(state.x) * width
        let lift: CGFloat = CGFloat(state.lift)
        let shadow: Double = (0.12 + 0.10 * member.depth) * max(0.2, 1 - state.lift)
        ZStack(alignment: .topLeading) {
            // Contact shadow on the ground, fainter when the animal is in the air.
            Ellipse()
                .fill(Color.black.opacity(shadow))
                .frame(width: size * 0.62, height: size * 0.09)
                .blur(radius: 3)
                .position(x: x, y: base + 2)
                .allowsHitTesting(false)
            AnimalSprite(animal: animal, state: state, mood: mood, size: size, depth: CGFloat(member.depth),
                         breathingTime: breathingTime, onSelect: onSelect)
                .position(x: x, y: base - size / 2 - lift * size)
            if let progress = state.accessoryDrop, let accessory = mood.accessory {
                // The little hat, leaf, scarf or nightcap falls beside the animal and fades away.
                let fall: CGFloat = CGFloat(progress)
                AccessoryView(accessory: accessory, size: size * 0.22)
                    .rotationEffect(.degrees(progress * 50))
                    .opacity(1 - progress)
                    .position(x: x + size * 0.32, y: base - size * 0.75 + size * 0.7 * fall)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// The name tag under an animal. Tapping it opens Learn more.
struct SceneNameTag: View {
    var animal: Animal
    var member: SceneMember
    var state: ChoreoState
    var width: CGFloat
    var picture: CGFloat
    var onSelect: (Animal) -> Void

    var body: some View {
        let near = member.depth > 0.5
        let single: CGFloat = max(0, min(near ? 200 : 168, width / 2 - 6))
        let grouped: CGFloat = max(96, CGFloat(member.spacing) * width - 4)
        let tagWidth: CGFloat = member.groupSize > 1 ? min(grouped, single) : single
        let base: CGFloat = picture * CGFloat(LandscapeView.baselineShare(depth: member.depth))
        let tagX: CGFloat = min(max(CGFloat(state.x) * width, tagWidth / 2 + 4), width - tagWidth / 2 - 4)
        Button {
            onSelect(animal)
        } label: {
            NameTag(animal: animal, near: near)
                .contentShape(Rectangle())
                .frame(width: tagWidth, height: LandscapeView.tagRoom, alignment: .top)
        }
        .buttonStyle(.plain)
        // VoiceOver reaches Learn more through the animal itself and the card below.
        .accessibilityHidden(true)
        .position(x: tagX, y: base + 5 + LandscapeView.tagRoom / 2)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// The status in words with five dots, so it never relies on colour alone.
struct StatusBadge: View {
    var animal: Animal

    var body: some View {
        let filled = AnimalStatus.dots(animal.status)
        HStack(alignment: .center, spacing: 8) {
            HStack(spacing: 3) {
                ForEach(0..<5, id: \.self) { i in
                    Image(systemName: i < filled ? "circle.fill" : "circle")
                        .font(.system(size: 9, weight: .bold))
                }
            }
            Text(animal.statusText)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Self.color(animal.status), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Status: \(animal.statusText). Danger level \(filled) of 5.")
    }

    static func color(_ code: String) -> Color {
        switch code {
        case "NT": return Color(hex: 0x56631C)
        case "VU": return Color(hex: 0x8A5300)
        case "EN": return Color(hex: 0xA2401A)
        case "CR": return Color(hex: 0x9E1F2C)
        case "EW": return Color(hex: 0x4B2A6B)
        default: return Color(hex: 0x444444)
        }
    }
}

/// The "Meet today's animals" card on the Forecast screen.
struct MeetAnimalsCard: View {
    var landscape: Landscape?
    var animals: [Animal]
    var onLearnMore: (Animal) -> Void
    /// The forecast on screen and its units: with them the card adds the weather near the animals' home.
    var here: Weather? = nil
    var units: Units = .imperial

    var body: some View {
        Card(title: "Meet today's animals", symbol: "pawprint.fill") {
            if let landscape = landscape, !landscape.place.isEmpty {
                // A plain sentence, no map pin: the pin belongs to the weather place (the Places tab).
                Text(AnimalHomeWording.homeSentence(place: landscape.place))
                    .font(.subheadline)
                    .opacity(0.85)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if animals.isEmpty {
                Text("The animals are hiding today. Look again tomorrow.")
            }
            ForEach(animals) { animal in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: 12) {
                        AnimalPicture(animal: animal, cell: 0, size: 64)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(animal.common).font(.headline)
                            Text(animal.latin).font(.subheadline).italic().opacity(0.85)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    StatusBadge(animal: animal)
                    // The card has the short sentence a young reader can manage; the cited one is in Learn more.
                    Text(animal.kidSentence.isEmpty ? animal.homeSentence : animal.kidSentence)
                        .fixedSize(horizontal: false, vertical: true)
                    if animal.kidSentence.isEmpty {
                        GrownUpLink("Source: \(animal.quoteSource)", address: animal.quoteUrl, systemImage: "link")
                            .font(.footnote)
                            .tint(Color(red: 0.80, green: 0.93, blue: 1.0))
                    }
                    Button {
                        onLearnMore(animal)
                    } label: {
                        Label("Learn more", systemImage: "book.fill")
                            .font(.body.weight(.semibold))
                            .frame(minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.10, green: 0.42, blue: 0.24))
                    .accessibilityLabel("Learn more about \(animal.common)")
                }
                .padding(.vertical, 4)
                if animal.id != animals.last?.id {
                    Divider().overlay(Color.white.opacity(0.2))
                }
            }
            if let here, !animals.isEmpty {   // the weather near the animals' home right now (AnimalHomeWeatherLine.swift)
                AnimalHomeWeatherLine(landscape: landscape, animals: animals, here: here, units: units)
            }
            AlbumButton()   // opens the Animal album (AlbumView.swift)
        }
    }
}

/// Everything a child can learn about one animal.
struct LearnMoreView: View {
    var animal: Animal
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    AnimalPicture(animal: animal, cell: 0, size: 220)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("A drawing of \("aeiouAEIOUʻ".contains(animal.common.first ?? "x") ? "an" : "a") \(animal.common)")

                    VStack(alignment: .leading, spacing: 4) {
                        Text(animal.common).font(.title2.weight(.bold))
                        Text(animal.latin).font(.title3).italic().foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)

                    // "Read it to me": the common name and the home sentence, aloud. The Latin name stays on the screen.
                    ReadItButton(id: "animal-\(animal.id)", parts: { Briefing.spokenAnimal(common: animal.common, homeSentence: animal.homeSentence) })

                    VStack(alignment: .leading, spacing: 8) {
                        StatusBadge(animal: animal)
                        Text(AnimalStatus.kidLine(animal.status))
                            .fixedSize(horizontal: false, vertical: true)
                        if !animal.statusAuthority.isEmpty {
                            GrownUpLink("Status from: \(animal.statusAuthority)", address: animal.statusUrl, systemImage: "link")
                                .font(.footnote)
                        }
                    }

                    if !animal.kidSentence.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(animal.homeSentence)
                                .fixedSize(horizontal: false, vertical: true)
                            GrownUpLink("Source: \(animal.quoteSource)", address: animal.quoteUrl, systemImage: "link")
                                .font(.footnote)
                        }
                    }

                    Text(animal.learnMore)
                        .fixedSize(horizontal: false, vertical: true)

                    Label {
                        Text(AnimalStatus.climateLine(animal.climate))
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "thermometer.sun.fill")
                    }
                    .font(.body.weight(.semibold))

                    if let indigenous = animal.indigenous {
                        section("People and this animal") {
                            Text(indigenous)
                                .fixedSize(horizontal: false, vertical: true)
                            if animal.indigenousUrl != nil {
                                GrownUpLink("Where this comes from", address: animal.indigenousUrl, systemImage: "link")
                                    .font(.footnote)
                            }
                        }
                    }

                    if !animal.photos.isEmpty {
                        section("Real photos") {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(animal.photos, id: \.self) { photo in
                                        PhotoTile(photo: photo, name: animal.common)
                                    }
                                }
                            }
                        }
                    }

                    section("What it does") {
                        ScrollView(.horizontal, showsIndicators: true) {
                            HStack(alignment: .top, spacing: 12) {
                                ForEach(0..<6, id: \.self) { cell in
                                    VStack(spacing: 6) {
                                        AnimalPicture(animal: animal, cell: cell, size: 96)
                                        Text(animal.behaviourLabel(cell) ?? "")
                                            .font(.footnote.weight(.semibold))
                                            .multilineTextAlignment(.center)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .frame(width: 110)
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(animal.behaviourLabel(cell) ?? "Picture \(cell + 1)")
                                }
                            }
                            .padding(.bottom, 4)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Label("What can I do?", systemImage: "hand.raised.fill")
                            .font(.headline)
                        ForEach(AnimalStatus.actions, id: \.self) { action in
                            Label {
                                Text(action).fixedSize(horizontal: false, vertical: true)
                            } icon: {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    if !animal.sources.isEmpty {
                        section("Where this comes from") {
                            ForEach(animal.sources, id: \.self) { source in
                                GrownUpLink(Self.sourceTitle(source), address: source.url, systemImage: "link")
                                    .font(.subheadline)
                            }
                            Text("A grown-up can open these pages.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: 640, alignment: .leading)
                .padding()
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Learn more")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    static func sourceTitle(_ source: AnimalSource) -> String {
        if source.organisation.isEmpty { return source.title }
        if source.title.isEmpty { return source.organisation }
        return "\(source.organisation): \(source.title)"
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One real photo with its credit and licence.
struct PhotoTile: View {
    var photo: AnimalPhoto
    /// The animal's common name, for VoiceOver.
    var name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            AsyncImage(url: URL(string: photo.url)) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    // Say so: a grey box that never fills in looks broken.
                    VStack(spacing: 6) {
                        Image(systemName: "photo")
                        Text("Couldn't load this photo.")
                            .font(.caption)
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.secondary)
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.gray.opacity(0.2))
                default:
                    Color.gray.opacity(0.2)
                }
            }
            .frame(width: 220, height: 160)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Photo of \(name)")
            .accessibilityAddTraits(.isImage)
            Text([photo.credit, photo.license].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 220, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if !photo.page.isEmpty {
                GrownUpLink("About this photo", address: photo.page, systemImage: "link")
                    .font(.caption)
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
