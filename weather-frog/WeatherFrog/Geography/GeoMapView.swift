import SwiftUI
import UIKit

// Geography Animals: the iPhone map engine (work order W6, spec docs/geography-animals-spec.md 3.1 and 5.5).
// Everything is drawn in code with Canvas: no picture files. All geographic arithmetic goes through W5's GeoMath
// (project, unproject, nearestRegion, haversineKm, ...); this file only does screen arithmetic (fit, zoom, pan).
// Nothing here knows about Panama: every name and point comes from the country file.

// MARK: - Public types (names fixed by the spec, 5.5 W6)

/// Which layers the country map draws. `.forBand` means "choose from the child's band" (1.4).
struct GeoMapLayers: OptionSet, Equatable, Hashable {
    let rawValue: Int
    init(rawValue: Int) { self.rawValue = rawValue }

    static let regions = GeoMapLayers(rawValue: 1 << 0)
    static let places = GeoMapLayers(rawValue: 1 << 1)
    static let lines = GeoMapLayers(rawValue: 1 << 2)
    static let areas = GeoMapLayers(rawValue: 1 << 3)
    static let seas = GeoMapLayers(rawValue: 1 << 4)
    static let neighbours = GeoMapLayers(rawValue: 1 << 5)
    static let grid = GeoMapLayers(rawValue: 1 << 6)
    static let habitats = GeoMapLayers(rawValue: 1 << 7)
    /// A marker, not a layer: the map replaces it with `forBand(band)`.
    static let forBand = GeoMapLayers(rawValue: 1 << 15)

    static let all: GeoMapLayers = [.regions, .places, .lines, .areas, .seas, .neighbours, .grid, .habitats]
    /// Only the land and water (for the "Land and water" part).
    static let physical: GeoMapLayers = [.lines, .areas, .seas]

    /// The layers for a band, from the table in spec 1.4 ("Country map" row). Single items still obey their
    /// own `minBand`, so the canal (minBand 1) shows at b1 while rivers (minBand 3) wait for b3.
    static func forBand(_ band: GeoBand) -> GeoMapLayers {
        switch band {
        case .b1: return [.places, .lines]
        case .b2: return [.places, .lines, .regions, .neighbours, .seas, .areas]
        case .b3: return [.places, .lines, .regions, .neighbours, .seas, .areas, .habitats]
        case .b4: return .all
        }
    }

    /// `.forBand` turned into real layers.
    func resolved(for band: GeoBand) -> GeoMapLayers {
        contains(.forBand) ? GeoMapLayers.forBand(band) : subtracting(.forBand)
    }

    /// The switches shown to b4 children, in order, with their names.
    static let switches: [(layer: GeoMapLayers, name: String)] = [
        (.regions, "Regions"), (.places, "Places"), (.lines, "Rivers and lines"), (.areas, "Lakes and parks"),
        (.seas, "Seas"), (.neighbours, "Neighbours"), (.habitats, "Habitats"), (.grid, "Latitude and longitude"),
    ]
}

enum GeoMapTarget: Equatable, Hashable {
    case region(String), place(String), line(String)
}

struct GeoMapMarker: Identifiable, Equatable {
    var id: String
    var at: GeoLonLat
    var label: String
    /// "animal:<id>:<cell>", "emoji:<one emoji>", "ring" (a gentle pulse: "Here it is.") or nil for a pin.
    var pic: String?
}

struct GeoMapPath: Identifiable, Equatable {
    var id: String
    var points: [GeoLonLat]
    var dashed: Bool
}

/// What a tap found. `scale` (screen points per projected degree) and `mapWidth` (points) are extra, defaulted
/// fields so Find it can apply the spec's reach rule `max(24 pt, 6% of map width)`.
struct GeoMapHit {
    var lonlat: GeoLonLat
    var region: GeoRegion?
    var place: GeoPlace?
    var line: GeoLine?
    var scale: Double = 0
    var mapWidth: Double = 0

    /// The name of the most specific thing hit, if any ("That is David.").
    var name: String? { place?.name ?? line?.name ?? region?.name }
}

// MARK: - Shared helpers (W6 only)

enum GeoMapSupport {
    /// Turns a value into an optional whether or not it already is one, so this file reads W5's models the same
    /// way if a field is declared optional or not.
    static func opt<T>(_ value: T?) -> T? { value }

    /// A `GeoLonLat` from two numbers; nil when either is not a number.
    static func lonLat(_ lon: Double, _ lat: Double) -> GeoLonLat? {
        // Built directly: this runs many times on every map frame (the map's box, the grid lines), and a JSON
        // decoder for each point was far too slow for that.
        guard lon.isFinite, lat.isFinite else { return nil }
        return GeoLonLat(lon: lon, lat: lat)
    }

    /// Projected rectangle (x to the east, y to the south) of `[west, south, east, north]` bounds.
    static func rect(_ bounds: GeoBounds, _ projection: GeoProjection) -> CGRect {
        guard let nw = lonLat(bounds.west, bounds.north), let se = lonLat(bounds.east, bounds.south) else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        let a = GeoMath.project(nw, projection), b = GeoMath.project(se, projection)
        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        return r.width > 0 && r.height > 0 ? r : CGRect(x: r.minX - 0.5, y: r.minY - 0.5, width: 1, height: 1)
    }

    /// Projected rectangle around some points.
    static func rect(of points: [GeoLonLat], _ projection: GeoProjection, grow: CGFloat = 0) -> CGRect? {
        guard !points.isEmpty else { return nil }
        let ps = points.map { GeoMath.project($0, projection) }
        let xs = ps.map(\.x), ys = ps.map(\.y)
        var r = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        let gx = max(r.width * grow, 0.05), gy = max(r.height * grow, 0.05)
        r = r.insetBy(dx: -gx, dy: -gy)
        return r
    }

    /// The animal id in a picture spec "animal:<id>:<cell>", and its cell.
    static func animal(in pic: String?) -> (id: String, cell: Int)? {
        guard let pic, pic.hasPrefix("animal:") else { return nil }
        let bits = pic.split(separator: ":").map(String.init)
        guard bits.count >= 2, !bits[1].isEmpty else { return nil }
        return (bits[1], bits.count >= 3 ? Int(bits[2]) ?? 0 : 0)
    }

    /// Words for a region kind. The comarca line is the wording fixed in spec 3.1.
    static func kindWord(_ kind: String) -> String {
        switch kind.lowercased() {
        case "province": return "Province"
        case "comarca": return "Comarca: a region an Indigenous people governs"
        case "state": return "State"
        case "region": return "Region"
        case "capital": return "Capital city"
        case "city": return "City"
        case "town": return "Town"
        case "port": return "Port"
        case "mountain": return "Mountain"
        case "volcano": return "Volcano"
        case "lake": return "Lake"
        case "island": return "Island"
        case "park": return "Park"
        case "site": return "Place to visit"
        case "river": return "River"
        case "canal": return "Canal"
        case "range": return "Mountain range"
        case "road": return "Road"
        case "border": return "Border"
        default: return kind.prefix(1).uppercased() + kind.dropFirst()
        }
    }

    /// Distance from a point to a segment, in the same units.
    static func distance(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    /// Reach for a tap in screen points: `max(24, 6% of map width)` (spec 3.2).
    static func reach(mapWidth: CGFloat) -> CGFloat { max(24, mapWidth * 0.06) }

    // Map colours (the map is its own picture, so it keeps the same colours in light and dark).
    static let sea = Color(red: 0.70, green: 0.86, blue: 0.95)
    static let land = Color(red: 0.80, green: 0.90, blue: 0.68)
    static let landEdge = Color(red: 0.36, green: 0.52, blue: 0.30)
    static let lit = Color(red: 1.00, green: 0.80, blue: 0.30)
    static let ink = Color(red: 0.10, green: 0.16, blue: 0.22)
    static let water = Color(red: 0.25, green: 0.52, blue: 0.85)
    static let ridge = Color(red: 0.55, green: 0.38, blue: 0.22)
}

// MARK: - Viewport (screen arithmetic only)

/// Fits a projected rectangle into a view with equal scale on both axes, then zooms (1x to 6x) and pans,
/// never letting the map be dragged off screen.
struct GeoMapViewport: Equatable {
    var size: CGSize
    var box: CGRect
    var zoom: CGFloat = 1
    var pan: CGSize = .zero
    var pad: CGFloat = 12

    static let minZoom: CGFloat = 1
    static let maxZoom: CGFloat = 6

    var baseScale: CGFloat {
        guard box.width > 0, box.height > 0 else { return 1 }
        let w = max(1, size.width - 2 * pad), h = max(1, size.height - 2 * pad)
        return max(0.0001, min(w / box.width, h / box.height))
    }
    var scale: CGFloat { baseScale * zoom }

    func toScreen(_ p: CGPoint) -> CGPoint {
        CGPoint(x: size.width / 2 + (p.x - box.midX) * scale + pan.width,
                y: size.height / 2 + (p.y - box.midY) * scale + pan.height)
    }

    func fromScreen(_ s: CGPoint) -> CGPoint {
        CGPoint(x: (s.x - size.width / 2 - pan.width) / scale + box.midX,
                y: (s.y - size.height / 2 - pan.height) / scale + box.midY)
    }

    /// Zoom kept in 1...6 and pan kept so the map never leaves the view.
    func clamped() -> GeoMapViewport {
        var v = self
        v.zoom = min(Self.maxZoom, max(Self.minZoom, zoom.isFinite ? zoom : 1))
        let maxX = max(0, (box.width * v.scale - (size.width - 2 * pad)) / 2)
        let maxY = max(0, (box.height * v.scale - (size.height - 2 * pad)) / 2)
        v.pan = CGSize(width: min(maxX, max(-maxX, pan.width.isFinite ? pan.width : 0)),
                       height: min(maxY, max(-maxY, pan.height.isFinite ? pan.height : 0)))
        return v
    }

    /// Zoomed and panned so `rect` (projected units) fills the view, within the zoom limits.
    func focused(on rect: CGRect) -> GeoMapViewport {
        var v = self
        let w = max(1, size.width - 2 * pad), h = max(1, size.height - 2 * pad)
        let want = min(w / max(rect.width, 0.0001), h / max(rect.height, 0.0001))
        v.zoom = min(Self.maxZoom, max(Self.minZoom, want / baseScale))
        v.pan = CGSize(width: -(rect.midX - box.midX) * v.scale, height: -(rect.midY - box.midY) * v.scale)
        return v.clamped()
    }
}

// MARK: - Country map

struct GeoMapView: View {
    let country: GeoCountry
    let band: GeoBand
    let layers: GeoMapLayers
    let highlight: GeoMapTarget?
    let markers: [GeoMapMarker]
    let paths: [GeoMapPath]
    let focus: GeoBounds?
    let interactive: Bool
    /// Extra (defaulted): false hides the names drawn on the map, for Find it.
    let labels: Bool
    let onTap: ((GeoMapHit) -> Void)?

    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(country: GeoCountry, band: GeoBand, layers: GeoMapLayers = .forBand, highlight: GeoMapTarget? = nil,
         markers: [GeoMapMarker] = [], paths: [GeoMapPath] = [], focus: GeoBounds? = nil,
         interactive: Bool = true, labels: Bool = true, onTap: ((GeoMapHit) -> Void)? = nil) {
        self.country = country
        self.band = band
        self.layers = layers
        self.highlight = highlight
        self.markers = markers
        self.paths = paths
        self.focus = focus
        self.interactive = interactive
        self.labels = labels
        self.onTap = onTap
    }

    private var projection: GeoProjection { country.map.projection }
    private var shown: GeoMapLayers { layers.resolved(for: band) }
    private var box: CGRect { GeoMapSupport.rect(country.map.bounds, projection) }
    /// Not wider than 1.5 : 1, so a long thin country still gets a map a child can tap.
    private var aspect: CGFloat { min(1.5, max(0.8, box.width / max(box.height, 0.0001))) }

    private var visiblePlaces: [GeoPlace] { shown.contains(.places) ? country.map.places.filter { $0.shows(band) } : [] }
    private var visibleLines: [GeoLine] { shown.contains(.lines) ? country.map.lines.filter { $0.shows(band) } : [] }
    private var visibleAreas: [GeoArea] { shown.contains(.areas) ? country.map.areas.filter { $0.shows(band) } : [] }
    private var visibleRegions: [GeoRegion] { shown.contains(.regions) ? country.map.regions : [] }

    var body: some View {
        GeometryReader { geo in
            // Zoom and pan go through GeoAnimating, so "+", "-", "Whole country" and a new focus glide on the Canvas
            // too (a Canvas does not animate by itself), in step with the markers drawn over it.
            GeoAnimating(AnimatablePair(zoom * pinch, AnimatablePair(pan.width + drag.width, pan.height + drag.height))) { value in
                let vp = GeoMapViewport(size: geo.size, box: box, zoom: value.first,
                                        pan: CGSize(width: value.second.first, height: value.second.second)).clamped()
                ZStack(alignment: .topTrailing) {
                    Canvas { context, _ in draw(in: &context, vp) }
                        .accessibilityHidden(true)
                    highlightPulse(vp)
                    markerLayer(vp)
                    if interactive { accessibilityLayer(vp) }
                    if interactive { zoomButtons(geo.size) }
                }
            }
            .contentShape(Rectangle())
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .gesture(SpatialTapGesture().onEnded { value in
                onTap?(hit(at: value.location, liveViewport(geo.size)))
            }, including: interactive ? .all : .subviews)
            .simultaneousGesture(pinchZoom(geo.size), including: interactive ? .all : .subviews)
            // Dragging pans only when zoomed in; at 1x the map cannot move, so a drag scrolls the screen instead.
            .gesture(panDrag(geo.size), including: interactive && zoom > 1.001 ? .all : .subviews)
            .onAppear { applyFocus(geo.size, animated: false) }
            .onChange(of: focus) { _, _ in applyFocus(geo.size, animated: true) }
            // The first layout pass can report a zero size, when onAppear cannot fit the focus yet; fit it once the
            // real size is known.
            .onChange(of: geo.size) { old, new in
                if old.width <= 0 { applyFocus(new, animated: false) }
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Map of \(country.name)")
    }

    // MARK: Viewport and gestures

    private func baseViewport(_ size: CGSize) -> GeoMapViewport {
        GeoMapViewport(size: size, box: box, zoom: zoom, pan: pan).clamped()
    }

    private func liveViewport(_ size: CGSize) -> GeoMapViewport {
        GeoMapViewport(size: size, box: box, zoom: zoom * pinch,
                       pan: CGSize(width: pan.width + drag.width, height: pan.height + drag.height)).clamped()
    }

    private func pinchZoom(_ size: CGSize) -> some Gesture {
        MagnifyGesture()
            .updating($pinch) { value, state, _ in state = value.magnification }
            .onEnded { value in
                let v = GeoMapViewport(size: size, box: box, zoom: zoom * value.magnification, pan: pan).clamped()
                zoom = v.zoom
                pan = v.pan
            }
    }

    private func panDrag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($drag) { value, state, _ in state = value.translation }
            .onEnded { value in
                let v = GeoMapViewport(size: size, box: box, zoom: zoom,
                                       pan: CGSize(width: pan.width + value.translation.width,
                                                   height: pan.height + value.translation.height)).clamped()
                pan = v.pan
            }
    }

    private func setView(_ v: GeoMapViewport, animated: Bool) {
        if animated && !reduceMotion {
            withAnimation(.easeInOut(duration: 0.4)) { zoom = v.zoom; pan = v.pan }
        } else {
            zoom = v.zoom
            pan = v.pan
        }
    }

    private func applyFocus(_ size: CGSize, animated: Bool) {
        guard size.width > 0 else { return }
        if let focus {
            setView(GeoMapViewport(size: size, box: box).focused(on: GeoMapSupport.rect(focus, projection)), animated: animated)
        } else if animated {
            setView(GeoMapViewport(size: size, box: box), animated: true)
        }
    }

    private func zoomButtons(_ size: CGSize) -> some View {
        VStack(spacing: 6) {
            mapButton("plus", label: "Zoom in") {
                let v = GeoMapViewport(size: size, box: box, zoom: zoom * 1.6, pan: CGSize(width: pan.width * 1.6, height: pan.height * 1.6)).clamped()
                setView(v, animated: true)
            }
            mapButton("minus", label: "Zoom out") {
                let v = GeoMapViewport(size: size, box: box, zoom: zoom / 1.6, pan: CGSize(width: pan.width / 1.6, height: pan.height / 1.6)).clamped()
                setView(v, animated: true)
            }
            mapButton("arrow.up.left.and.arrow.down.right", label: "Whole country") {
                setView(GeoMapViewport(size: size, box: box), animated: true)
            }
        }
        .padding(8)
    }

    private func mapButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(GeoMapSupport.ink)
                .frame(width: 44, height: 44)
                .background(.thinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: Hit testing

    private func screen(_ p: GeoLonLat, _ vp: GeoMapViewport) -> CGPoint {
        vp.toScreen(GeoMath.project(p, projection))
    }

    private func hit(at s: CGPoint, _ vp: GeoMapViewport) -> GeoMapHit {
        let lonlat = GeoMath.unproject(vp.fromScreen(s), projection)
        let reach = GeoMapSupport.reach(mapWidth: vp.size.width)
        var place: GeoPlace?
        var best = reach
        for p in visiblePlaces {
            let d = hypot(screen(p.at, vp).x - s.x, screen(p.at, vp).y - s.y)
            if d <= best { best = d; place = p }
        }
        var line: GeoLine?
        var bestLine: CGFloat = 18
        for l in visibleLines {
            let pts = l.points.map { screen($0, vp) }
            guard pts.count > 1 else { continue }
            for i in 1..<pts.count {
                let d = GeoMapSupport.distance(s, toSegment: pts[i - 1], pts[i])
                if d <= bestLine { bestLine = d; line = l }
            }
        }
        var region: GeoRegion?
        if shown.contains(.regions), GeoMath.inOutline(lonlat, country) {
            region = GeoMath.nearestRegion(country, lonlat)
        }
        return GeoMapHit(lonlat: lonlat, region: region, place: place, line: line,
                         scale: Double(vp.scale), mapWidth: Double(vp.size.width))
    }

    // MARK: Drawing

    private func ring(_ pts: [GeoLonLat], _ vp: GeoMapViewport, closed: Bool) -> Path {
        var path = Path()
        guard let first = pts.first else { return path }
        path.move(to: screen(first, vp))
        for p in pts.dropFirst() { path.addLine(to: screen(p, vp)) }
        if closed { path.closeSubpath() }
        return path
    }

    private func label(_ text: String, size: CGFloat, weight: Font.Weight = .semibold, italic: Bool = false, color: Color = GeoMapSupport.ink) -> Text {
        var t = Text(text).font(.system(size: size, weight: weight, design: .rounded)).foregroundColor(color)
        if italic { t = t.italic() }
        return t
    }

    private var labelSize: CGFloat { band == .b1 ? 17 : (band == .b2 ? 15 : 13) }

    private func draw(in context: inout GraphicsContext, _ vp: GeoMapViewport) {
        let full = Path(CGRect(origin: .zero, size: vp.size))
        context.fill(full, with: .color(GeoMapSupport.sea))

        // Land: mainland rings and islands.
        var land = Path()
        for r in country.map.outline { land.addPath(ring(r, vp, closed: true)) }
        for island in country.map.islands { land.addPath(ring(island.poly, vp, closed: true)) }
        context.fill(land, with: .color(GeoMapSupport.land))
        context.stroke(land, with: .color(GeoMapSupport.landEdge), lineWidth: 1.5)

        // Region borders only where the data has them; never invented (3.1).
        for region in visibleRegions {
            guard let poly = region.poly, poly.count > 2 else { continue }
            context.stroke(ring(poly, vp, closed: true), with: .color(GeoMapSupport.landEdge.opacity(0.6)),
                           style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }

        for area in visibleAreas where area.poly.count > 2 {
            let colour = ["lake", "gulf"].contains(area.kind) ? GeoMapSupport.water.opacity(0.55) : GeoMapSupport.landEdge.opacity(0.25)
            context.fill(ring(area.poly, vp, closed: true), with: .color(colour))
        }

        if shown.contains(.grid) { drawGrid(in: &context, vp) }

        drawHighlight(in: &context, vp)

        for line in visibleLines where line.points.count > 1 {
            let path = ring(line.points, vp, closed: false)
            switch line.kind {
            case "canal":
                context.stroke(path, with: .color(GeoMapSupport.water), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            case "river":
                context.stroke(path, with: .color(GeoMapSupport.water), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            case "range":
                context.stroke(path, with: .color(GeoMapSupport.ridge), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [2, 5]))
            case "border":
                context.stroke(path, with: .color(GeoMapSupport.ink.opacity(0.6)), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            default:
                context.stroke(path, with: .color(Color.gray), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            if labels, band != .b1, let mid = line.points.dropFirst(line.points.count / 2).first {
                context.draw(label(line.name, size: labelSize - 2, weight: .medium, italic: true, color: line.kind == "range" ? GeoMapSupport.ridge : GeoMapSupport.water),
                             at: screen(mid, vp), anchor: .bottomLeading)
            }
        }

        for path in paths where path.points.count > 1 {
            context.stroke(ring(path.points, vp, closed: false), with: .color(Color(red: 0.85, green: 0.30, blue: 0.20)),
                           style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round, dash: path.dashed ? [7, 6] : []))
        }

        if labels {
            if shown.contains(.seas) {
                for sea in country.map.seas where sea.shows(band) {
                    guard let at = GeoMapSupport.opt(sea.labelAt) else { continue }
                    context.draw(label(sea.name, size: labelSize - 1, weight: .medium, italic: true, color: GeoMapSupport.water), at: screen(at, vp))
                }
            }
            if shown.contains(.neighbours) {
                for n in country.map.neighbours {
                    guard let at = GeoMapSupport.opt(n.labelAt) else { continue }
                    context.draw(label(n.name, size: labelSize - 1, weight: .medium, color: GeoMapSupport.ink.opacity(0.55)), at: screen(at, vp))
                }
            }
            for region in visibleRegions {
                context.draw(label(region.name, size: labelSize - 2, weight: .medium, color: GeoMapSupport.ink.opacity(0.7)), at: screen(region.labelAt, vp))
            }
        }

        if shown.contains(.habitats) {
            for h in country.map.habitats {
                let p = screen(h.at, vp)
                let leaf = Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12))
                context.fill(leaf, with: .color(Color(red: 0.18, green: 0.55, blue: 0.30)))
                if labels { context.draw(label(h.name, size: labelSize - 3, weight: .medium), at: CGPoint(x: p.x, y: p.y + 8), anchor: .top) }
            }
        }

        for place in visiblePlaces {
            let p = screen(place.at, vp)
            let r: CGFloat = place.kind == "capital" ? 7 : 5
            let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            if place.kind == "volcano" || place.kind == "mountain" {
                var tri = Path()
                tri.move(to: CGPoint(x: p.x, y: p.y - 8))
                tri.addLine(to: CGPoint(x: p.x + 8, y: p.y + 6))
                tri.addLine(to: CGPoint(x: p.x - 8, y: p.y + 6))
                tri.closeSubpath()
                context.fill(tri, with: .color(GeoMapSupport.ridge))
                context.stroke(tri, with: .color(.white), lineWidth: 1.5)
            } else {
                context.fill(dot, with: .color(place.kind == "capital" ? Color.red : GeoMapSupport.ink))
                context.stroke(dot, with: .color(.white), lineWidth: 1.5)
            }
            if labels {
                context.draw(label(place.name, size: labelSize, weight: place.kind == "capital" ? .bold : .semibold),
                             at: CGPoint(x: p.x + r + 3, y: p.y), anchor: .leading)
            }
        }
    }

    private func drawHighlight(in context: inout GraphicsContext, _ vp: GeoMapViewport) {
        guard let highlight else { return }
        switch highlight {
        case .region(let id):
            guard let region = country.map.regions.first(where: { $0.id == id }) else { return }
            if let poly = region.poly, poly.count > 2 {
                context.fill(ring(poly, vp, closed: true), with: .color(GeoMapSupport.lit.opacity(0.55)))
            } else {
                // No border in the data: a soft circle around the label, not a made-up border (3.1).
                let p = screen(region.labelAt, vp)
                let r = max(26, 0.25 * vp.scale)
                let circle = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
                context.fill(circle, with: .radialGradient(Gradient(colors: [GeoMapSupport.lit.opacity(0.75), GeoMapSupport.lit.opacity(0)]),
                                                         center: p, startRadius: 0, endRadius: r))
            }
        case .place(let id):
            guard let place = country.map.places.first(where: { $0.id == id }) else { return }
            let p = screen(place.at, vp)
            let ringPath = Path(ellipseIn: CGRect(x: p.x - 18, y: p.y - 18, width: 36, height: 36))
            context.fill(ringPath, with: .color(GeoMapSupport.lit.opacity(0.5)))
            context.stroke(ringPath, with: .color(GeoMapSupport.lit), lineWidth: 3)
        case .line(let id):
            guard let line = country.map.lines.first(where: { $0.id == id }), line.points.count > 1 else { return }
            context.stroke(ring(line.points, vp, closed: false), with: .color(GeoMapSupport.lit.opacity(0.85)),
                           style: StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round))
        }
    }

    /// Latitude and longitude every whole degree (b4, or when the grid layer is switched on).
    private func drawGrid(in context: inout GraphicsContext, _ vp: GeoMapViewport) {
        let b = country.map.bounds
        let step = max(1.0, ((b.east - b.west) / 8).rounded())
        var lon = (b.west / step).rounded(.down) * step
        while lon <= b.east {
            if let a = GeoMapSupport.lonLat(lon, b.south - 2), let c = GeoMapSupport.lonLat(lon, b.north + 2) {
                var p = Path(); p.move(to: screen(a, vp)); p.addLine(to: screen(c, vp))
                context.stroke(p, with: .color(GeoMapSupport.ink.opacity(0.25)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
                if labels { context.draw(label(Self.degreeText(lon, east: true), size: 10, weight: .regular), at: CGPoint(x: screen(a, vp).x + 2, y: vp.size.height - 4), anchor: .bottomLeading) }
            }
            lon += step
        }
        var lat = (b.south / step).rounded(.down) * step
        while lat <= b.north + step {
            if let a = GeoMapSupport.lonLat(b.west - 2, lat), let c = GeoMapSupport.lonLat(b.east + 2, lat) {
                var p = Path(); p.move(to: screen(a, vp)); p.addLine(to: screen(c, vp))
                context.stroke(p, with: .color(GeoMapSupport.ink.opacity(0.25)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
                if labels { context.draw(label(Self.degreeText(lat, east: false), size: 10, weight: .regular), at: CGPoint(x: 4, y: screen(a, vp).y - 2), anchor: .bottomLeading) }
            }
            lat += step
        }
    }

    /// "79.5° W", "9.0° N": one decimal, as in spec 3.1 b4.
    static func degreeText(_ value: Double, east: Bool) -> String {
        let letter = east ? (value < 0 ? "W" : "E") : (value < 0 ? "S" : "N")
        return String(format: "%.1f° %@", abs(value), letter)
    }

    /// "8.9° N, 79.5° W".
    static func coordinateText(_ p: GeoLonLat) -> String {
        "\(degreeText(p.lat, east: false)), \(degreeText(p.lon, east: true))"
    }

    // MARK: Overlays

    /// Where the highlighted thing is on screen, for the one-off pulse.
    private func highlightPoint(_ vp: GeoMapViewport) -> CGPoint? {
        guard let highlight else { return nil }
        switch highlight {
        case .region(let id):
            return country.map.regions.first(where: { $0.id == id }).map { screen($0.labelAt, vp) }
        case .place(let id):
            return country.map.places.first(where: { $0.id == id }).map { screen($0.at, vp) }
        case .line(let id):
            guard let line = country.map.lines.first(where: { $0.id == id }),
                  let mid = line.points.dropFirst(line.points.count / 2).first else { return nil }
            return screen(mid, vp)
        }
    }

    /// A soft ring that grows and fades once each time the highlight changes ("Here it is", a right answer).
    /// It never repeats and never takes a tap; with Reduce Motion it is not drawn.
    @ViewBuilder
    private func highlightPulse(_ vp: GeoMapViewport) -> some View {
        if let highlight, let point = highlightPoint(vp), point.x.isFinite, point.y.isFinite {
            ZStack {
                GeoBurst(color: GeoMapSupport.lit, lineWidth: 5)
                    .frame(width: 84, height: 84)
                    .position(point)
            }
            .id("pulse-\(String(describing: highlight))")
            .allowsHitTesting(false)
        }
    }

    private func markerLayer(_ vp: GeoMapViewport) -> some View {
        ZStack {
            ForEach(markers) { marker in
                GeoMapMarkerBadge(marker: marker, big: band == .b1)
                    .position(screen(marker.at, vp))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.7), value: markers)
        .allowsHitTesting(false)
    }

    /// One VoiceOver element per region, place and line (the map is never the only way in: screens also list them).
    private func accessibilityLayer(_ vp: GeoMapViewport) -> some View {
        ZStack {
            ForEach(visibleRegions) { region in
                axElement(region.name, hint: GeoMapSupport.kindWord(region.kind), at: screen(region.labelAt, vp),
                          selected: highlight == .region(region.id)) {
                    onTap?(GeoMapHit(lonlat: region.labelAt, region: region, place: nil, line: nil,
                                     scale: Double(vp.scale), mapWidth: Double(vp.size.width)))
                }
            }
            ForEach(visiblePlaces) { place in
                axElement(place.name, hint: GeoMapSupport.kindWord(place.kind), at: screen(place.at, vp),
                          selected: highlight == .place(place.id)) {
                    onTap?(GeoMapHit(lonlat: place.at, region: nil, place: place, line: nil,
                                     scale: Double(vp.scale), mapWidth: Double(vp.size.width)))
                }
            }
            ForEach(visibleLines) { line in
                if let mid = line.points.dropFirst(line.points.count / 2).first {
                    axElement(line.name, hint: GeoMapSupport.kindWord(line.kind), at: screen(mid, vp),
                              selected: highlight == .line(line.id)) {
                        onTap?(GeoMapHit(lonlat: mid, region: nil, place: nil, line: line,
                                         scale: Double(vp.scale), mapWidth: Double(vp.size.width)))
                    }
                }
            }
        }
    }

    private func axElement(_ name: String, hint: String, at point: CGPoint, selected: Bool, action: @escaping () -> Void) -> some View {
        Color.clear
            .frame(width: 44, height: 44)
            .position(point)
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityHint(hint)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { action() }
    }
}

/// A marker on a map: an animal sprite, an emoji, a gentle pulsing ring, or a pin.
struct GeoMapMarkerBadge: View {
    let marker: GeoMapMarker
    var big = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    var body: some View {
        VStack(spacing: 0) {
            if marker.pic == "ring" {
                // The repeating animation is scoped to the scale alone (not started with withAnimation), so it can
                // never catch the marker's position too and make the ring drift across the map.
                Circle()
                    .stroke(GeoMapSupport.lit, lineWidth: 4)
                    .background(Circle().fill(GeoMapSupport.lit.opacity(0.3)))
                    .frame(width: 46, height: 46)
                    .scaleEffect(reduceMotion ? 1 : (pulsing ? 1.25 : 0.9))
                    .animation(reduceMotion ? nil : Animation.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulsing)
                    .onAppear {
                        guard !reduceMotion else { return }
                        pulsing = true
                    }
                    .onDisappear { pulsing = false }
            } else if let a = GeoMapSupport.animal(in: marker.pic), let image = SpriteStore.image(id: a.id, cell: a.cell) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: big ? 60 : 48, height: big ? 60 : 48)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            } else if let pic = marker.pic, pic.hasPrefix("emoji:") {
                Text(String(pic.dropFirst(6))).font(.system(size: big ? 36 : 28))
            } else {
                Image(systemName: "mappin.circle.fill")
                    .font(.system(size: big ? 30 : 24))
                    .foregroundStyle(.white, Color.red)
            }
            if !marker.label.isEmpty, marker.pic != "ring" {
                Text(marker.label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(GeoMapSupport.ink)
                    .padding(.horizontal, 5)
                    .background(Color.white.opacity(0.85), in: Capsule())
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(marker.label)
    }
}

// MARK: - World map

/// The flat world (plate carrée) from world-shapes.json: seven continents, five oceans, and the lines the band
/// knows (1.4 "World map" row). `onTap` gets a continent id, or an ocean id when the tap is on the water.
/// `focus` and `marker` are extra defaulted parameters used by the locator.
struct GeoWorldMapView: View {
    let world: GeoWorld
    let shapes: GeoShapes
    let band: GeoBand
    let lit: String?
    let home: GeoLonLat?
    let focus: GeoBounds?
    let marker: GeoLonLat?
    let onTap: ((String) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(world: GeoWorld, shapes: GeoShapes, band: GeoBand, lit: String? = nil, home: GeoLonLat? = nil,
         focus: GeoBounds? = nil, marker: GeoLonLat? = nil, onTap: ((String) -> Void)? = nil) {
        self.world = world
        self.shapes = shapes
        self.band = band
        self.lit = lit
        self.home = home
        self.focus = focus
        self.marker = marker
        self.onTap = onTap
    }

    private var projection: GeoProjection { shapes.projection }
    private var box: CGRect { GeoMapSupport.rect(shapes.bounds, projection) }

    /// Which reference lines a band sees (spec 1.4): b1 the Equator ("the warm middle line"), b3 the tropics,
    /// b4 the polar circles and the Prime Meridian.
    static func lineIDs(for band: GeoBand) -> [String] {
        switch band {
        case .b1, .b2: return ["equator"]
        case .b3: return ["equator", "tropic-cancer", "tropic-capricorn"]
        case .b4: return ["equator", "tropic-cancer", "tropic-capricorn", "arctic-circle", "antarctic-circle", "prime-meridian"]
        }
    }

    static func lineName(_ line: GeoShapeLine, band: GeoBand) -> String {
        line.id == "equator" && band == .b1 ? "the warm middle line" : line.name
    }

    var body: some View {
        GeometryReader { geo in
            // "Closer" and "Whole world" glide: the zoom and pan go through GeoAnimating so the Canvas moves with
            // the ring and the pin instead of jumping while they slide.
            let target = viewport(geo.size)
            GeoAnimating(AnimatablePair(target.zoom, AnimatablePair(target.pan.width, target.pan.height))) { value in
                let vp = GeoMapViewport(size: geo.size, box: box, zoom: value.first,
                                        pan: CGSize(width: value.second.first, height: value.second.second), pad: 4).clamped()
                layers(vp)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: focus)
        }
        .aspectRatio(max(1, box.width / max(box.height, 1)), contentMode: .fit)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Map of the world")
    }

    private func layers(_ vp: GeoMapViewport) -> some View {
        ZStack {
            Canvas { context, _ in draw(in: &context, vp) }
                .accessibilityHidden(true)
            if let lit, let c = world.continents.first(where: { $0.id == lit }) {
                // A one-off glow where the lit continent is (never repeating, nothing with Reduce Motion).
                ZStack {
                    GeoBurst(color: GeoMapSupport.lit, lineWidth: 5)
                        .frame(width: 90, height: 90)
                        .position(screen(c.labelAt, vp))
                }
                .id("lit-\(c.id)")
                .allowsHitTesting(false)
            }
            ForEach(world.continents, id: \.id) { c in
                Color.clear
                    .frame(width: 60, height: 44)
                    .position(screen(c.labelAt, vp))
                    .accessibilityElement()
                    .accessibilityLabel(c.name)
                    .accessibilityAddTraits(lit == c.id ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { onTap?(c.id) }
            }
            if let home {
                GeoMapMarkerBadge(marker: GeoMapMarker(id: "home", at: home, label: "You are here", pic: nil))
                    .position(screen(home, vp))
                    .allowsHitTesting(false)
            }
            if let marker {
                GeoMapMarkerBadge(marker: GeoMapMarker(id: "spot", at: marker, label: "", pic: "ring"))
                    .position(screen(marker, vp))
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .gesture(SpatialTapGesture().onEnded { value in
            if let id = hit(value.location, vp) { onTap?(id) }
        }, including: onTap == nil ? .subviews : .all)
    }

    private func viewport(_ size: CGSize) -> GeoMapViewport {
        let v = GeoMapViewport(size: size, box: box, pad: 4)
        guard let focus else { return v }
        return v.focused(on: GeoMapSupport.rect(focus, projection))
    }

    private func screen(_ p: GeoLonLat, _ vp: GeoMapViewport) -> CGPoint { vp.toScreen(GeoMath.project(p, projection)) }

    private func hit(_ s: CGPoint, _ vp: GeoMapViewport) -> String? {
        let p = GeoMath.unproject(vp.fromScreen(s), projection)
        for c in shapes.continents where c.polys.contains(where: { GeoMath.pointInPolygon(p, $0) }) { return c.id }
        // On the water: the ocean whose label is nearest.
        return world.oceans.min(by: {
            hypot($0.labelAt.lon - p.lon, $0.labelAt.lat - p.lat) < hypot($1.labelAt.lon - p.lon, $1.labelAt.lat - p.lat)
        })?.id
    }

    private func draw(in context: inout GraphicsContext, _ vp: GeoMapViewport) {
        context.fill(Path(CGRect(origin: .zero, size: vp.size)), with: .color(GeoMapSupport.sea))
        let size: CGFloat = band == .b1 ? 15 : 12

        for c in shapes.continents {
            var path = Path()
            for poly in c.polys {
                guard let first = poly.first else { continue }
                path.move(to: screen(first, vp))
                for p in poly.dropFirst() { path.addLine(to: screen(p, vp)) }
                path.closeSubpath()
            }
            context.fill(path, with: .color(c.id == lit ? GeoMapSupport.lit : GeoMapSupport.land))
            context.stroke(path, with: .color(GeoMapSupport.landEdge), lineWidth: c.id == lit ? 2 : 1)
        }

        // Latitude and longitude every 30 degrees from b3.
        if band >= .b3 {
            for d in stride(from: -150.0, through: 150.0, by: 30.0) {
                if let a = GeoMapSupport.lonLat(d, -90), let b = GeoMapSupport.lonLat(d, 90) {
                    var p = Path(); p.move(to: screen(a, vp)); p.addLine(to: screen(b, vp))
                    context.stroke(p, with: .color(GeoMapSupport.ink.opacity(0.12)), lineWidth: 0.6)
                }
            }
            for d in stride(from: -60.0, through: 60.0, by: 30.0) {
                if let a = GeoMapSupport.lonLat(-180, d), let b = GeoMapSupport.lonLat(180, d) {
                    var p = Path(); p.move(to: screen(a, vp)); p.addLine(to: screen(b, vp))
                    context.stroke(p, with: .color(GeoMapSupport.ink.opacity(0.12)), lineWidth: 0.6)
                }
            }
        }

        let ids = Self.lineIDs(for: band)
        for line in shapes.lines where ids.contains(line.id) {
            var path = Path()
            var at = CGPoint.zero
            if let lat = line.lat, let a = GeoMapSupport.lonLat(-180, lat), let b = GeoMapSupport.lonLat(180, lat) {
                path.move(to: screen(a, vp)); path.addLine(to: screen(b, vp))
                at = CGPoint(x: screen(a, vp).x + 6, y: screen(a, vp).y - 2)
            } else if let lon = line.lon, let a = GeoMapSupport.lonLat(lon, 85), let b = GeoMapSupport.lonLat(lon, -85) {
                path.move(to: screen(a, vp)); path.addLine(to: screen(b, vp))
                at = CGPoint(x: screen(a, vp).x + 3, y: screen(a, vp).y + 2)
            } else { continue }
            let warm = line.id == "equator"
            context.stroke(path, with: .color(warm ? Color.orange : GeoMapSupport.ink.opacity(0.5)),
                           style: StrokeStyle(lineWidth: warm ? 2 : 1, dash: warm ? [] : [5, 4]))
            context.draw(Text(Self.lineName(line, band: band)).font(.system(size: size - 3, weight: .medium, design: .rounded))
                            .foregroundColor(warm ? Color.orange : GeoMapSupport.ink.opacity(0.7)),
                         at: at, anchor: line.lat != nil ? .bottomLeading : .topLeading)
        }

        if band >= .b2 {
            if let n = GeoMapSupport.lonLat(0, 86) {
                context.draw(Text("North Pole").font(.system(size: size - 3, weight: .medium, design: .rounded)).foregroundColor(GeoMapSupport.ink.opacity(0.7)), at: screen(n, vp), anchor: .top)
            }
            if let s = GeoMapSupport.lonLat(0, -88) {
                context.draw(Text("South Pole").font(.system(size: size - 3, weight: .medium, design: .rounded)).foregroundColor(GeoMapSupport.ink.opacity(0.7)), at: screen(s, vp), anchor: .bottom)
            }
        }

        for o in world.oceans {
            context.draw(Text(o.name).italic().font(.system(size: size - 1, weight: .medium, design: .rounded)).foregroundColor(GeoMapSupport.water),
                         at: screen(o.labelAt, vp))
        }
        for c in world.continents {
            context.draw(Text(c.name).font(.system(size: size, weight: .bold, design: .rounded)).foregroundColor(GeoMapSupport.ink),
                         at: screen(c.labelAt, vp))
        }
    }
}

// MARK: - Locator

/// "Where is it?": the world with the continent lit, then closer, the continent with the spot marked.
struct GeoLocatorView: View {
    let locator: GeoLocator
    let continent: String
    @State private var closer = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(locator: GeoLocator, continent: String) {
        self.locator = locator
        self.continent = continent
    }

    private var spot: GeoLonLat? { GeoMapSupport.lonLat(locator.lon, locator.lat) }

    private func continentBounds(_ shapes: GeoShapes) -> GeoBounds? {
        let id = locator.zoom.isEmpty ? continent : locator.zoom
        guard let shape = shapes.continents.first(where: { $0.id == id }) else { return nil }
        let points = shape.polys.flatMap { $0 }
        guard !points.isEmpty else { return nil }
        return GeoMath.bounds(of: points, grow: 0.1)
    }

    var body: some View {
        if let world = GeoLibrary.world, let shapes = GeoLibrary.shapes {
            VStack(spacing: 10) {
                GeoWorldMapView(world: world, shapes: shapes, band: .b2, lit: continent,
                                focus: closer ? continentBounds(shapes) : nil, marker: spot)
                Button {
                    if reduceMotion { closer.toggle() } else { withAnimation(.easeInOut(duration: 0.6)) { closer.toggle() } }
                } label: {
                    Label(closer ? "Whole world" : "Closer", systemImage: closer ? "globe" : "plus.magnifyingglass")
                        .font(.headline)
                        .frame(minHeight: 44)
                        .padding(.horizontal, 18)
                }
                .buttonStyle(.bordered)
            }
            .task {
                // The two steps play once by themselves; with Reduce Motion the child taps "Closer".
                guard !reduceMotion, !closer else { return }
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.8)) { closer = true }
            }
        }
    }
}

// MARK: - Outline shape and compass rose

/// The country's outline (mainland rings and islands) scaled to fit its rect, keeping its shape.
struct GeoOutlineShape: Shape {
    let country: GeoCountry

    init(country: GeoCountry) { self.country = country }

    func path(in rect: CGRect) -> Path {
        let proj = country.map.projection
        let rings: [[GeoLonLat]] = country.map.outline + country.map.islands.map { $0.poly }
        let projected = rings.map { $0.map { GeoMath.project($0, proj) } }
        let all = projected.flatMap { $0 }
        guard let minX = all.map(\.x).min(), let maxX = all.map(\.x).max(),
              let minY = all.map(\.y).min(), let maxY = all.map(\.y).max(), maxX > minX, maxY > minY else { return Path() }
        let s = min(rect.width / (maxX - minX), rect.height / (maxY - minY))
        let ox = rect.minX + (rect.width - (maxX - minX) * s) / 2
        let oy = rect.minY + (rect.height - (maxY - minY) * s) / 2
        var path = Path()
        for ring in projected {
            guard let first = ring.first else { continue }
            path.move(to: CGPoint(x: ox + (first.x - minX) * s, y: oy + (first.y - minY) * s))
            for p in ring.dropFirst() { path.addLine(to: CGPoint(x: ox + (p.x - minX) * s, y: oy + (p.y - minY) * s)) }
            path.closeSubpath()
        }
        return path
    }
}

/// A compass rose drawn in code, with 4 or 8 points.
struct GeoCompassRose: View {
    let points: Int

    init(points: Int = 8) { self.points = points == 4 ? 4 : 8 }

    var body: some View {
        Canvas { context, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = min(size.width, size.height) / 2 - 14
            context.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                           with: .color(GeoMapSupport.ink.opacity(0.35)), lineWidth: 1.5)
            let count = points
            for i in 0..<count {
                let angle = Double(i) * 2 * .pi / Double(count)
                let main = i % 2 == 0 || count == 4
                let len = main ? r : r * 0.62
                let tip = CGPoint(x: c.x + CGFloat(sin(angle)) * len, y: c.y - CGFloat(cos(angle)) * len)
                let w = main ? r * 0.16 : r * 0.11
                let left = CGPoint(x: c.x + CGFloat(sin(angle - .pi / 2)) * w, y: c.y - CGFloat(cos(angle - .pi / 2)) * w)
                let right = CGPoint(x: c.x + CGFloat(sin(angle + .pi / 2)) * w, y: c.y - CGFloat(cos(angle + .pi / 2)) * w)
                var half1 = Path(); half1.move(to: c); half1.addLine(to: left); half1.addLine(to: tip); half1.closeSubpath()
                var half2 = Path(); half2.move(to: c); half2.addLine(to: right); half2.addLine(to: tip); half2.closeSubpath()
                let north = i == 0
                context.fill(half1, with: .color(north ? Color.red : GeoMapSupport.ink))
                context.fill(half2, with: .color(north ? Color.red.opacity(0.6) : GeoMapSupport.ink.opacity(0.45)))
                let names = count == 4 ? ["N", "E", "S", "W"] : ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
                let lr = r + 8
                let at = CGPoint(x: c.x + CGFloat(sin(angle)) * lr, y: c.y - CGFloat(cos(angle)) * lr)
                context.draw(Text(names[i]).font(.system(size: main ? 13 : 10, weight: .bold, design: .rounded))
                                .foregroundColor(north ? .red : GeoMapSupport.ink), at: at)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(points == 4 ? "Compass with north, east, south and west" : "Compass with eight points")
    }
}
