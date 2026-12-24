import SwiftUI

/// Flags drawn in code from `parts.flag` (specification 4.2, 3.4): no picture files. Units are flag units,
/// `ratio[0]` wide and `ratio[1]` tall, x to the right, y down, shapes drawn in list order.
enum GeoFlagDraw {
    /// Flag width and height in flag units; 3 by 2 when the data has no usable ratio.
    static func ratio(_ flag: GeoFlag) -> CGSize {
        let r = flag.ratio
        guard r.count >= 2, r[0] > 0, r[1] > 0 else { return CGSize(width: 3, height: 2) }
        return CGSize(width: r[0], height: r[1])
    }

    /// "#da121a" or "da121a" -> a colour; nil for anything else.
    static func color(hex: String?) -> Color? {
        guard var text = hex?.trimmingCharacters(in: .whitespaces) else { return nil }
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        return Color(hex: value)
    }

    /// The corners of a star: one point straight up, inner radius 0.382 r for five points (0.5 r otherwise).
    static func starPoints(cx: Double, cy: Double, r: Double, points: Int) -> [CGPoint] {
        let n = max(3, points)
        let inner = n == 5 ? r * 0.382 : r * 0.5
        return (0..<(n * 2)).map { i in
            let radius = i.isMultiple(of: 2) ? r : inner
            let angle = -Double.pi / 2 + Double(i) * Double.pi / Double(n)
            return CGPoint(x: cx + radius * cos(angle), y: cy + radius * sin(angle))
        }
    }

    /// One shape as a path in a view `scale` points per flag unit. Nil when the shape lacks what it needs.
    static func path(_ shape: GeoFlagShape, scale: CGFloat) -> Path? {
        let s = Double(scale)
        switch shape.t {
        case "rect":
            guard let x = shape.x, let y = shape.y, let w = shape.w, let h = shape.h, w > 0, h > 0 else { return nil }
            return Path(CGRect(x: x * s, y: y * s, width: w * s, height: h * s))
        case "circle":
            guard let cx = shape.cx, let cy = shape.cy, let r = shape.r, r > 0 else { return nil }
            return Path(ellipseIn: CGRect(x: (cx - r) * s, y: (cy - r) * s, width: 2 * r * s, height: 2 * r * s))
        case "star":
            guard let cx = shape.cx, let cy = shape.cy, let r = shape.r, r > 0 else { return nil }
            return polygon(starPoints(cx: cx * s, cy: cy * s, r: r * s, points: shape.points ?? 5))
        case "poly":
            let pts = (shape.pts ?? []).compactMap { $0.count >= 2 ? CGPoint(x: $0[0] * s, y: $0[1] * s) : nil }
            return pts.count >= 3 ? polygon(pts) : nil
        default:
            return nil
        }
    }

    private static func polygon(_ pts: [CGPoint]) -> Path {
        var p = Path()
        p.addLines(pts)
        p.closeSubpath()
        return p
    }

    /// The middle of a shape in flag units (for the little sparkle).
    static func centre(_ shape: GeoFlagShape) -> CGPoint? {
        if let cx = shape.cx, let cy = shape.cy { return CGPoint(x: cx, y: cy) }
        if let x = shape.x, let y = shape.y, let w = shape.w, let h = shape.h { return CGPoint(x: x + w / 2, y: y + h / 2) }
        let pts = (shape.pts ?? []).filter { $0.count >= 2 }
        guard !pts.isEmpty else { return nil }
        return CGPoint(x: pts.map { $0[0] }.reduce(0, +) / Double(pts.count), y: pts.map { $0[1] }.reduce(0, +) / Double(pts.count))
    }

    /// The paint pots: every colour name in `colors`, in the order the shapes first use them, then the rest by name.
    static func potOrder(_ flag: GeoFlag) -> [String] {
        var out: [String] = []
        for shape in flag.shapes where flag.colors[shape.fill] != nil && !out.contains(shape.fill) { out.append(shape.fill) }
        for name in flag.colors.keys.sorted() where !out.contains(name) { out.append(name) }
        return out
    }

    /// The shapes a child paints, in drawing order.
    static func paintable(_ flag: GeoFlag) -> [GeoFlagShape] {
        flag.shapes.filter { $0.paint && path($0, scale: 1) != nil }
    }

    /// True when every paintable shape has its true colour. False for a flag with nothing to paint.
    static func isComplete(_ flag: GeoFlag, paint: [String: String]) -> Bool {
        let shapes = paintable(flag)
        return !shapes.isEmpty && shapes.allSatisfy { paint[$0.id] == $0.fill }
    }

    /// The topmost drawable shape under a point given in flag units (later shapes are drawn on top).
    static func hit(_ flag: GeoFlag, at point: CGPoint, paintableOnly: Bool = true) -> GeoFlagShape? {
        for shape in flag.shapes.reversed() {
            guard let p = path(shape, scale: 1), p.contains(point) else { continue }
            if paintableOnly && !shape.paint { return nil }   // a fixed shape covers what is under it
            return shape
        }
        return nil
    }

    /// A different symbol for each pot, so colour is never the only signal.
    static let potSymbols = ["circle.fill", "square.fill", "triangle.fill", "diamond.fill", "hexagon.fill", "seal.fill", "heart.fill", "star.fill"]
}

/// The flag drawn from its shapes. `paint` (shape id -> colour name) shows a child's painting: paintable shapes take
/// the painted colour or stay empty. `outlineOnly` draws every shape as a line.
struct GeoFlagView: View {
    let flag: GeoFlag
    var paint: [String: String]?
    var outlineOnly: Bool

    init(flag: GeoFlag, paint: [String: String]? = nil, outlineOnly: Bool = false) {
        self.flag = flag
        self.paint = paint
        self.outlineOnly = outlineOnly
    }

    var body: some View {
        let size = GeoFlagDraw.ratio(flag)
        Canvas { context, canvas in
            let scale = canvas.width / size.width
            let empty = Color(white: 0.93)
            let line = Color(white: 0.35)
            context.fill(Path(CGRect(origin: .zero, size: canvas)), with: .color(empty))
            for shape in flag.shapes {
                guard let path = GeoFlagDraw.path(shape, scale: scale) else { continue }
                if outlineOnly {
                    context.stroke(path, with: .color(line), lineWidth: 1.5)
                    continue
                }
                var colourName: String? = shape.fill
                if let paint, shape.paint { colourName = paint[shape.id] }
                if let name = colourName, let colour = GeoFlagDraw.color(hex: flag.colors[name]) {
                    context.fill(path, with: .color(colour))
                } else {
                    context.fill(path, with: .color(empty))
                    context.stroke(path, with: .color(line), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                }
            }
            context.stroke(Path(CGRect(origin: .zero, size: canvas)), with: .color(line.opacity(0.6)), lineWidth: 1)
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(paint == nil && !outlineOnly ? "The flag" : "Your flag painting")
        .accessibilityAddTraits(.isImage)
    }
}

/// The flag painter (3.4): an empty outline, a paint pot for each colour (name and symbol), tap a pot, tap a shape.
/// A shape with its true colour gets a sparkle; any other colour simply stays (it is the child's painting). "Show me
/// the real flag" at any time. When all shapes match, the flag waves once and the flag facts are offered.
/// b4 opens on the meaning, with "Paint it" as an option.
struct GeoFlagPainterView: View {
    let country: GeoCountry
    @EnvironmentObject private var store: GeoStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var paint: [String: String] = [:]
    @State private var pot: String?
    @State private var showReal = false
    @State private var painting: Bool?
    @State private var waved = false
    @State private var wave = false

    init(country: GeoCountry) {
        self.country = country
    }

    private var band: GeoBand { store.band ?? .b2 }
    private var isPainting: Bool { painting ?? (band != .b4) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let flag = country.parts.flag {
                    if isPainting {
                        painter(flag)
                    } else {
                        meaning(flag)
                    }
                } else {
                    Text("There is no flag to paint here yet.")
                }
            }
            .padding()
        }
        .navigationTitle("Flag painter")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Meaning (b4 first, everyone at the end)

    @ViewBuilder private func meaning(_ flag: GeoFlag) -> some View {
        GeoFlagView(flag: flag)
            .frame(maxWidth: 320)
            .frame(maxWidth: .infinity)
        facts(flag)
        Button {
            painting = true
        } label: {
            Label("Paint it", systemImage: "paintbrush.fill")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
    }

    @ViewBuilder private func facts(_ flag: GeoFlag) -> some View {
        ForEach(flag.facts.filter { $0.shows(band) }) { fact in
            GeoFactCard(fact: fact, band: band)
        }
    }

    // MARK: Painting

    @ViewBuilder private func painter(_ flag: GeoFlag) -> some View {
        let done = GeoFlagDraw.isComplete(flag, paint: paint)
        Text(done ? "You painted the flag." : (pot == nil ? "Pick a paint pot, then tap a part of the flag." : "Now tap a part of the flag."))
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)

        HStack(alignment: .top, spacing: 12) {
            canvas(flag)
            if showReal {
                VStack(spacing: 4) {
                    GeoFlagView(flag: flag)
                    Text("The real flag").font(.caption)
                }
                .frame(maxWidth: 140)
            }
        }

        pots(flag)

        // The same shapes as buttons, for VoiceOver and Switch Control.
        VStack(alignment: .leading, spacing: 6) {
            ForEach(GeoFlagDraw.paintable(flag)) { shape in
                Button {
                    apply(to: shape, flag: flag)
                } label: {
                    HStack {
                        Text(shape.label ?? shape.id)
                        Spacer()
                        Text(paint[shape.id] ?? "empty").foregroundStyle(.secondary)
                        if paint[shape.id] == shape.fill { Image(systemName: "sparkle").accessibilityHidden(true) }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("\(shape.label ?? shape.id), \(paint[shape.id] ?? "empty")")
                .accessibilityHint(pot.map { "Paints it \($0)" } ?? "Pick a paint pot first")
            }
        }
        .accessibilityElement(children: .contain)

        Toggle(isOn: $showReal) {
            Text("Show me the real flag")
        }
        .frame(minHeight: 44)

        if done {
            facts(flag)
        }
    }

    private func canvas(_ flag: GeoFlag) -> some View {
        let size = GeoFlagDraw.ratio(flag)
        return GeometryReader { geo in
            let scale = geo.size.width / size.width
            ZStack(alignment: .topLeading) {
                GeoFlagView(flag: flag, paint: paint)
                ForEach(GeoFlagDraw.paintable(flag).filter { paint[$0.id] == $0.fill }) { shape in
                    if let c = GeoFlagDraw.centre(shape) {
                        Image(systemName: "sparkle")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                            .shadow(color: .black.opacity(0.4), radius: 1)
                            .position(x: c.x * scale, y: c.y * scale)
                            .accessibilityHidden(true)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { location in
                let point = CGPoint(x: location.x / max(scale, 0.0001), y: location.y / max(scale, 0.0001))
                if let shape = GeoFlagDraw.hit(flag, at: point) { apply(to: shape, flag: flag) }
            }
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
        .rotation3DEffect(.degrees(wave ? 14 : 0), axis: (x: 0, y: 1, z: 0), anchor: .leading)
        .accessibilityHidden(true)
    }

    private func pots(_ flag: GeoFlag) -> some View {
        let names = GeoFlagDraw.potOrder(flag)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
            ForEach(Array(names.enumerated()), id: \.element) { index, name in
                let symbol = GeoFlagDraw.potSymbols[index % GeoFlagDraw.potSymbols.count]
                let on = pot == name
                Button {
                    pot = name
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: symbol)
                            .font(.title)
                            .foregroundStyle(GeoFlagDraw.color(hex: flag.colors[name]) ?? .gray)
                            .shadow(color: .black.opacity(0.35), radius: 1)
                        Text(name.capitalized).font(.subheadline.weight(on ? .bold : .regular))
                    }
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background(RoundedRectangle(cornerRadius: 14).stroke(on ? Color.accentColor : Color.secondary.opacity(0.4), lineWidth: on ? 3 : 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(name) paint")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func apply(to shape: GeoFlagShape, flag: GeoFlag) {
        guard let pot else { return }
        paint[shape.id] = pot
        guard !waved, GeoFlagDraw.isComplete(flag, paint: paint) else { return }
        waved = true
        store.markSeen("flag", in: country.iso2, need: country.stamp?.need ?? 5)
        guard !reduceMotion else { return }
        withAnimation(.easeInOut(duration: 0.35)) { wave = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            withAnimation(.easeInOut(duration: 0.35)) { wave = false }
        }
    }
}
