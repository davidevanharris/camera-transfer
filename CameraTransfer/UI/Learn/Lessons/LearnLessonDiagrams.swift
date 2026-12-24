import SwiftUI

// Simple diagrams for the lessons, drawn here from shapes (no images). Labels are SwiftUI text beside or
// under the drawing, so they follow Dynamic Type; colours are semantic, so light, dark and Increase Contrast
// work. Each diagram is one accessibility element with a spoken description.

struct LearnLessonDiagram: View {
    let id: LearnLessonDiagramID

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            content
            Text(Self.caption(id))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.dsInset, in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel("Diagram. \(Self.caption(id)) \(Self.spoken(id))")
    }

    @ViewBuilder
    private var content: some View {
        switch id {
        case .shutterLadder: ShutterLadderDiagram()
        case .panning: PanningDiagram()
        case .afBranches: AFBranchesDiagram()
        case .histogramShapes: HistogramShapesDiagram()
        case .dofDistance: DepthOfFieldDiagram()
        case .backgroundDistance: BackgroundDistanceDiagram()
        case .lightDirection: LightDirectionDiagram()
        case .eyeLevel: EyeLevelDiagram()
        case .ruleOfSpace: RuleOfSpaceDiagram()
        case .storySet: StorySetDiagram()
        case .focusStack: FocusStackDiagram()
        case .flashFalloff: FlashFalloffDiagram()
        case .hyperfocal: HyperfocalDiagram()
        }
    }

    static func caption(_ id: LearnLessonDiagramID) -> String {
        switch id {
        case .shutterLadder: return "Starting shutter speeds by subject. Faster is safer; test your own."
        case .panning: return "Panning: the camera swings with the subject during the exposure."
        case .afBranches: return "A wide focus area grabs the nearest twig. A small point on the eye does not."
        case .histogramShapes: return "Three histograms. Dark tones on the left, bright on the right."
        case .dofDistance: return "Sharp zone around the focus point. Full frame, 600 mm, f/6.3."
        case .backgroundDistance: return "The same background, further and further behind a subject 10 m away (full frame, 600 mm, f/6.3)."
        case .lightDirection: return "Where the light comes from, seen from the camera."
        case .eyeLevel: return "From standing you look down on an animal; at its eye level you meet it."
        case .ruleOfSpace: return "Leave room in front of the animal, in the way it looks or moves."
        case .storySet: return "The kinds of picture that make a story set."
        case .focusStack: return "Focus stacking: each frame is sharp in a thin slice; merged, the whole subject is sharp."
        case .flashFalloff: return "Light from a flash falls off with the square of the distance."
        case .hyperfocal: return "Focused at the hyperfocal distance: sharp from half that distance to infinity. Full frame, 24 mm, f/8."
        }
    }

    static func spoken(_ id: LearnLessonDiagramID) -> String {
        switch id {
        case .shutterLadder:
            return ShutterLadderDiagram.rows.map { "\($0.subject): \($0.speed)" }.joined(separator: ". ") + "."
        case .panning: return "A bird is drawn sharp in the middle while the background is streaked into horizontal lines. An arrow shows the camera turning to follow it."
        case .afBranches: return "A bird sits behind diagonal branches. A large dashed focus area covers a branch in front; a small solid square sits on the bird's eye."
        case .histogramShapes: return "First: a hill in the middle, not touching either end, is fine. Second: a spike pressed against the right edge means clipped highlights. Third: tones bunched to the right but not touching it is exposing to the right."
        case .dofDistance:
            return DepthOfFieldDiagram.rows.map { "At \($0.distance), about \($0.depth) sharp" }.joined(separator: ". ") + "."
        case .backgroundDistance: return "A pattern of leaves is shown four times, more blurred each time: 1 m, 5 m, 10 m and 50 m behind the subject."
        case .lightDirection: return "Three spheres. Front light: evenly lit, flat. Side light: half lit, showing shape. Back light: dark with a bright rim."
        case .eyeLevel: return "A small animal on the ground. A camera at standing height looks steeply down at it; a camera at ground level looks straight at it."
        case .ruleOfSpace: return "Two frames. In the first a bird faces the right edge with almost no room. In the second it sits on the left third, facing into the open space."
        case .storySet: return StorySetDiagram.tiles.map { $0.title }.joined(separator: ", ") + "."
        case .focusStack: return "A flower seen from the side, with several thin overlapping sharp slices from front to back."
        case .flashFalloff: return "At the subject's distance, full light. Twice as far, a quarter of the light, two stops darker. Four times as far, one sixteenth, four stops darker."
        case .hyperfocal: return "A line from the camera to infinity. Focus is set at 2.4 m; everything from 1.2 m to infinity is acceptably sharp."
        }
    }
}

// MARK: - Pieces

/// A small bird, facing right, in a unit rectangle.
struct LessonBirdShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * w, y: rect.minY + y * h) }
        var path = Path()
        path.addEllipse(in: CGRect(origin: p(0.18, 0.35), size: CGSize(width: 0.55 * w, height: 0.42 * h)))
        path.addEllipse(in: CGRect(origin: p(0.58, 0.18), size: CGSize(width: 0.28 * w, height: 0.28 * h)))
        path.move(to: p(0.84, 0.28)); path.addLine(to: p(1.0, 0.33)); path.addLine(to: p(0.84, 0.38)); path.closeSubpath()
        path.move(to: p(0.22, 0.5)); path.addLine(to: p(0.0, 0.72)); path.addLine(to: p(0.1, 0.78)); path.addLine(to: p(0.3, 0.66))
        path.closeSubpath()
        return path
    }
}

struct LegendRow: View {
    let color: Color
    var dashed = false
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            RoundedRectangle(cornerRadius: 2)
                .strokeBorder(color, style: StrokeStyle(lineWidth: 2, dash: dashed ? [4, 3] : []))
                .background(RoundedRectangle(cornerRadius: 2).fill(dashed ? Color.clear : color.opacity(0.25)))
                .frame(width: 16, height: 12)
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Lays out side by side when there is room, stacked at large text sizes.
struct DiagramPanels<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Spacing.m) { content }
        } else {
            HStack(alignment: .top, spacing: Spacing.m) { content }
        }
    }
}

// MARK: - Diagrams

struct ShutterLadderDiagram: View {
    static let rows: [(subject: String, speed: String, stops: Double)] = [
        ("Still heron or deer", "1/250 s", 1),
        ("Perched small bird", "1/1000 s", 3),
        ("Walking animal", "1/1000 s", 3),
        ("Large bird flying", "1/2000 s", 4),
        ("Small bird flying", "1/3200 s", 4.7),
        ("Sharp wing tips", "1/4000 s", 5)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(Array(Self.rows.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.subject).font(.subheadline)
                        Spacer(minLength: Spacing.s)
                        Text(row.speed).font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    GeometryReader { proxy in
                        Capsule()
                            .fill(Color.accentColor.opacity(0.25 + 0.13 * row.stops))
                            .frame(width: max(12, proxy.size.width * row.stops / 5))
                    }
                    .frame(height: 8)
                }
            }
        }
    }
}

struct PanningDiagram: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Canvas { context, size in
                let lines = 9
                for index in 0..<lines {
                    let y = size.height * (0.08 + 0.7 * CGFloat(index) / CGFloat(lines - 1))
                    let start = size.width * (CGFloat((index * 37) % 23) / 60)
                    var streak = Path()
                    streak.move(to: CGPoint(x: start, y: y))
                    streak.addLine(to: CGPoint(x: min(size.width, start + size.width * 0.55), y: y))
                    context.stroke(streak, with: .color(.secondary.opacity(index.isMultiple(of: 2) ? 0.45 : 0.25)),
                                   style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
                let bird = CGRect(x: size.width * 0.38, y: size.height * 0.18, width: size.width * 0.26, height: size.height * 0.45)
                context.fill(LessonBirdShape().path(in: bird), with: .color(.primary))
                var arc = Path()
                arc.addArc(center: CGPoint(x: size.width * 0.5, y: size.height * 1.6), radius: size.height * 0.75,
                           startAngle: .degrees(235), endAngle: .degrees(305), clockwise: false)
                context.stroke(arc, with: .color(.accentColor), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                let tip = CGPoint(x: size.width * 0.5 + size.height * 0.75 * cos(305 * .pi / 180),
                                  y: size.height * 1.6 + size.height * 0.75 * sin(305 * .pi / 180))
                var head = Path()
                head.move(to: CGPoint(x: tip.x - 10, y: tip.y - 6))
                head.addLine(to: tip)
                head.addLine(to: CGPoint(x: tip.x - 4, y: tip.y + 10))
                context.stroke(head, with: .color(.accentColor), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
            .frame(height: 140)
            LegendRow(color: .primary, text: "The subject stays sharp: the camera moves with it")
            LegendRow(color: .secondary, text: "The background streaks")
            LegendRow(color: .accentColor, text: "Swing smoothly and keep going after the burst")
        }
    }
}

struct AFBranchesDiagram: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Canvas { context, size in
                let bird = CGRect(x: size.width * 0.3, y: size.height * 0.2, width: size.width * 0.4, height: size.height * 0.7)
                context.fill(LessonBirdShape().path(in: bird), with: .color(.secondary.opacity(0.6)))
                for offset in [0.15, 0.45, 0.8] as [CGFloat] {
                    var branch = Path()
                    branch.move(to: CGPoint(x: size.width * (offset - 0.2), y: size.height))
                    branch.addLine(to: CGPoint(x: size.width * (offset + 0.15), y: 0))
                    context.stroke(branch, with: .color(.primary.opacity(0.8)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                }
                let wide = CGRect(x: size.width * 0.2, y: size.height * 0.15, width: size.width * 0.6, height: size.height * 0.7)
                context.stroke(Path(roundedRect: wide, cornerRadius: 6), with: .color(.secondary),
                               style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                let eye = CGPoint(x: bird.minX + bird.width * 0.74, y: bird.minY + bird.height * 0.3)
                let point = CGRect(x: eye.x - 9, y: eye.y - 9, width: 18, height: 18)
                context.stroke(Path(point), with: .color(.accentColor), lineWidth: 3)
            }
            .frame(height: 150)
            LegendRow(color: .secondary, dashed: true, text: "Wide area: locks on the nearest contrast, often a twig")
            LegendRow(color: .accentColor, text: "Small point on the eye: focus lands on the bird")
        }
    }
}

struct HistogramShapesDiagram: View {
    private struct HistogramCase: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let tint: Color
        let curve: (Double) -> Double
    }

    private var shapes: [HistogramCase] {
        [HistogramCase(id: "fine", title: "Fine: nothing touching the ends", symbol: "checkmark.circle", tint: .dsSuccess,
               curve: { x in exp(-pow((x - 0.48) / 0.18, 2)) }),
         HistogramCase(id: "clipped", title: "Clipped: a spike at the right edge", symbol: "exclamationmark.triangle", tint: .dsWarning,
               curve: { x in 0.6 * exp(-pow((x - 0.7) / 0.18, 2)) + (x > 0.96 ? 1 : 0) }),
         HistogramCase(id: "right", title: "Exposed to the right: bunched right, not touching", symbol: "arrow.right.circle", tint: .accentColor,
               curve: { x in x > 0.95 ? 0 : exp(-pow((x - 0.75) / 0.13, 2)) })]
    }

    var body: some View {
        DiagramPanels {
            ForEach(shapes) { shape in
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Canvas { context, size in
                        var path = Path()
                        path.move(to: CGPoint(x: 0, y: size.height))
                        let steps = 60
                        for step in 0...steps {
                            let x = Double(step) / Double(steps)
                            path.addLine(to: CGPoint(x: x * size.width, y: size.height * (1 - 0.92 * min(1, shape.curve(x)))))
                        }
                        path.addLine(to: CGPoint(x: size.width, y: size.height))
                        path.closeSubpath()
                        context.fill(path, with: .color(.primary.opacity(0.55)))
                        context.stroke(Path(CGRect(origin: .zero, size: size)), with: .color(.secondary.opacity(0.6)), lineWidth: 1)
                    }
                    .frame(height: 64)
                    Label {
                        Text(shape.title).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: shape.symbol).foregroundStyle(shape.tint)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct DepthOfFieldDiagram: View {
    /// Total depth of field, full frame, 600 mm, f/6.3, circle of confusion 0.03 mm (computed; rounded).
    static let rows: [(distance: String, depth: String, centimetres: Double)] = [
        ("5 m", "2.3 cm", 2.3), ("10 m", "10 cm", 10), ("20 m", "40 cm", 40.7)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ForEach(Array(Self.rows.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Subject at \(row.distance)").font(.subheadline)
                        Spacer(minLength: Spacing.s)
                        Text("\(row.depth) sharp").font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    GeometryReader { proxy in
                        let width = max(6, proxy.size.width * row.centimetres / 45)
                        ZStack {
                            Rectangle().fill(Color.secondary.opacity(0.2)).frame(height: 2)
                            Capsule().fill(Color.accentColor.opacity(0.45)).frame(width: width, height: 14)
                            Rectangle().fill(Color.primary).frame(width: 2, height: 20)
                        }
                        .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                    .frame(height: 22)
                }
            }
            LegendRow(color: .primary, text: "Focus point")
            LegendRow(color: .accentColor, text: "Sharp zone: twice the distance, about four times the depth")
        }
    }
}

struct BackgroundDistanceDiagram: View {
    /// Blur disc on the sensor (mm) for a background this far behind a subject at 10 m (600 mm, f/6.3).
    private let rows: [(label: String, blur: Double)] = [("1 m behind", 0.55), ("5 m behind", 2.0), ("10 m behind", 3.0), ("50 m behind", 5.1)]

    var body: some View {
        DiagramPanels {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Canvas { context, size in
                        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.green.opacity(0.18)))
                        context.addFilter(.blur(radius: row.blur * 2.2))
                        for index in 0..<14 {
                            let x = size.width * CGFloat((index * 41) % 100) / 100
                            let y = size.height * CGFloat((index * 67) % 100) / 100
                            let leaf = CGRect(x: x - 7, y: y - 4, width: 14, height: 8)
                            context.fill(Path(ellipseIn: leaf), with: .color(index.isMultiple(of: 3) ? .yellow.opacity(0.8) : .green.opacity(0.75)))
                        }
                    }
                    .frame(height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.thumbnail))
                    Text(row.label).font(.footnote).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct LightDirectionDiagram: View {
    private enum Kind: String, CaseIterable { case front = "Front: flat, even", side = "Side: shows shape", back = "Back: a bright rim" }

    var body: some View {
        DiagramPanels {
            ForEach(Kind.allCases, id: \.self) { kind in
                VStack(spacing: Spacing.s) {
                    Canvas { context, size in
                        let side = min(size.width, size.height) * 0.7
                        let rect = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2 + 6, width: side, height: side)
                        let ball = Path(ellipseIn: rect)
                        switch kind {
                        case .front:
                            context.fill(ball, with: .color(.orange.opacity(0.75)))
                        case .side:
                            context.fill(ball, with: .linearGradient(Gradient(colors: [.orange, .orange.opacity(0.08)]),
                                                                     startPoint: CGPoint(x: rect.minX, y: rect.midY),
                                                                     endPoint: CGPoint(x: rect.maxX, y: rect.midY)))
                        case .back:
                            context.fill(ball, with: .color(.primary.opacity(0.25)))
                            context.stroke(ball, with: .color(.orange), lineWidth: 4)
                        }
                        context.stroke(ball, with: .color(.secondary.opacity(0.5)), lineWidth: 1)
                        let sun: CGPoint
                        switch kind {
                        case .front: sun = CGPoint(x: size.width / 2, y: 8)
                        case .side: sun = CGPoint(x: 10, y: rect.midY)
                        case .back: sun = CGPoint(x: size.width / 2, y: rect.midY)
                        }
                        let sunRect = CGRect(x: sun.x - 7, y: sun.y - 7, width: 14, height: 14)
                        if kind == .back {
                            context.fill(Path(ellipseIn: sunRect.offsetBy(dx: 0, dy: -side * 0.62)), with: .color(.yellow))
                        } else {
                            context.fill(Path(ellipseIn: sunRect), with: .color(.yellow))
                        }
                    }
                    .frame(height: 90)
                    Text(kind.rawValue).font(.footnote).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

struct EyeLevelDiagram: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Canvas { context, size in
                let ground = size.height * 0.85
                var line = Path()
                line.move(to: CGPoint(x: 0, y: ground)); line.addLine(to: CGPoint(x: size.width, y: ground))
                context.stroke(line, with: .color(.secondary), lineWidth: 2)
                let animal = CGRect(x: size.width * 0.72, y: ground - size.height * 0.28, width: size.width * 0.2, height: size.height * 0.28)
                context.fill(LessonBirdShape().path(in: animal), with: .color(.primary))
                let eye = CGPoint(x: animal.minX + animal.width * 0.74, y: animal.minY + animal.height * 0.3)
                let high = CGPoint(x: size.width * 0.1, y: size.height * 0.1)
                let low = CGPoint(x: size.width * 0.1, y: eye.y)
                for (from, color, dashed) in [(high, Color.secondary, true), (low, Color.accentColor, false)] {
                    var sight = Path()
                    sight.move(to: from); sight.addLine(to: eye)
                    context.stroke(sight, with: .color(color), style: StrokeStyle(lineWidth: 2.5, dash: dashed ? [6, 4] : []))
                    context.fill(Path(roundedRect: CGRect(x: from.x - 14, y: from.y - 9, width: 28, height: 18), cornerRadius: 4), with: .color(color))
                }
            }
            .frame(height: 140)
            LegendRow(color: .secondary, dashed: true, text: "Standing: you see its back and the ground")
            LegendRow(color: .accentColor, text: "Eye level: you meet its eyes, the background falls away")
        }
    }
}

struct RuleOfSpaceDiagram: View {
    var body: some View {
        DiagramPanels {
            frame(title: "Cramped: facing the edge", birdX: 0.62, symbol: "xmark.circle", tint: .dsWarning)
            frame(title: "Room to look and move into", birdX: 0.14, symbol: "checkmark.circle", tint: .dsSuccess)
        }
    }

    private func frame(title: String, birdX: CGFloat, symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Canvas { context, size in
                context.stroke(Path(CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)), with: .color(.secondary), lineWidth: 2)
                for third in [1.0 / 3, 2.0 / 3] {
                    var v = Path()
                    v.move(to: CGPoint(x: size.width * third, y: 0)); v.addLine(to: CGPoint(x: size.width * third, y: size.height))
                    context.stroke(v, with: .color(.secondary.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                let bird = CGRect(x: size.width * birdX, y: size.height * 0.3, width: size.width * 0.36, height: size.height * 0.45)
                context.fill(LessonBirdShape().path(in: bird), with: .color(.primary))
                if birdX < 0.5 {
                    var arrow = Path()
                    arrow.move(to: CGPoint(x: bird.maxX + 6, y: bird.minY + bird.height * 0.33))
                    arrow.addLine(to: CGPoint(x: size.width * 0.9, y: bird.minY + bird.height * 0.33))
                    context.stroke(arrow, with: .color(.accentColor), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [5, 4]))
                }
            }
            .aspectRatio(1.5, contentMode: .fit)
            Label {
                Text(title).font(.footnote).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: symbol).foregroundStyle(tint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct StorySetDiagram: View {
    static let tiles: [(title: String, symbol: String)] = [
        ("Wide: the place", "mountain.2"), ("Medium: the action", "bird"), ("Detail", "leaf"),
        ("Portrait", "eye"), ("Another detail", "pawprint"), ("Ending", "sunset")
    ]
    @ScaledMetric(relativeTo: .footnote) private var tileWidth: CGFloat = 92

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: Spacing.s)], alignment: .leading, spacing: Spacing.s) {
            ForEach(Array(Self.tiles.enumerated()), id: \.offset) { index, tile in
                VStack(spacing: Spacing.xs) {
                    Image(systemName: tile.symbol)
                        .font(.title2)
                        .foregroundStyle(Color.dsTintedLabel)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.thumbnail))
                    Text("\(index + 1). \(tile.title)")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct FocusStackDiagram: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Canvas { context, size in
                let outline = CGRect(x: size.width * 0.15, y: size.height * 0.3, width: size.width * 0.7, height: size.height * 0.4)
                context.fill(Path(ellipseIn: outline), with: .color(.primary.opacity(0.2)))
                context.stroke(Path(ellipseIn: outline), with: .color(.primary.opacity(0.6)), lineWidth: 1.5)
                let slices = 7
                let slice = outline.width / CGFloat(slices) * 1.3
                for index in 0..<slices {
                    let x = outline.minX + outline.width * CGFloat(index) / CGFloat(slices) - slice * 0.15
                    context.fill(Path(CGRect(x: x, y: size.height * 0.12, width: slice, height: size.height * 0.76)),
                                 with: .color(.accentColor.opacity(index.isMultiple(of: 2) ? 0.28 : 0.16)))
                }
                var arrow = Path()
                arrow.move(to: CGPoint(x: size.width * 0.15, y: size.height * 0.95))
                arrow.addLine(to: CGPoint(x: size.width * 0.85, y: size.height * 0.95))
                context.stroke(arrow, with: .color(.secondary), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                var head = Path()
                head.move(to: CGPoint(x: size.width * 0.85 - 8, y: size.height * 0.95 - 6))
                head.addLine(to: CGPoint(x: size.width * 0.85, y: size.height * 0.95))
                head.addLine(to: CGPoint(x: size.width * 0.85 - 8, y: size.height * 0.95 + 6))
                context.stroke(head, with: .color(.secondary), lineWidth: 2)
            }
            .frame(height: 120)
            LegendRow(color: .accentColor, text: "One frame's sharp slice; neighbours overlap a little")
            LegendRow(color: .secondary, text: "Focus steps from front to back")
        }
    }
}

struct FlashFalloffDiagram: View {
    private let rows: [(label: String, share: Double, stops: String)] = [
        ("Subject, 1 × the distance", 1, "full light"),
        ("Background, 2 × as far", 0.25, "¼ of the light, 2 stops darker"),
        ("Background, 4 × as far", 0.0625, "¹⁄₁₆ of the light, 4 stops darker")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .center, spacing: Spacing.m) {
                    RoundedRectangle(cornerRadius: Radius.thumbnail)
                        .fill(Color.yellow.opacity(0.05 + 0.9 * row.share))
                        .overlay(RoundedRectangle(cornerRadius: Radius.thumbnail).strokeBorder(Color.secondary.opacity(0.5)))
                        .frame(width: 44, height: 30)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(row.label).font(.subheadline)
                        Text(row.stops).font(.footnote).foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct HyperfocalDiagram: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Canvas { context, size in
                let y = size.height * 0.5
                // Distances are drawn on a squashed scale: x = d / (d + 2.4 m), so infinity sits at the right edge.
                func x(_ metres: Double) -> CGFloat { 20 + (size.width - 30) * CGFloat(metres / (metres + 2.4)) }
                var axis = Path()
                axis.move(to: CGPoint(x: 20, y: y)); axis.addLine(to: CGPoint(x: size.width - 10, y: y))
                context.stroke(axis, with: .color(.secondary), lineWidth: 2)
                context.fill(Path(CGRect(x: x(1.2), y: y - 10, width: size.width - 10 - x(1.2), height: 20)), with: .color(.accentColor.opacity(0.3)))
                context.fill(Path(roundedRect: CGRect(x: 4, y: y - 10, width: 22, height: 20), cornerRadius: 4), with: .color(.primary))
                var focus = Path()
                focus.move(to: CGPoint(x: x(2.4), y: y - 22)); focus.addLine(to: CGPoint(x: x(2.4), y: y + 22))
                context.stroke(focus, with: .color(.primary), lineWidth: 2.5)
            }
            .frame(height: 60)
            LegendRow(color: .primary, text: "Focus at 2.4 m (the hyperfocal distance)")
            LegendRow(color: .accentColor, text: "Acceptably sharp from 1.2 m to infinity")
            Text("Distances are squashed so that infinity fits on the right.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
