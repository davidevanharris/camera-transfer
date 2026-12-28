import SwiftUI
import MapKit

/// The map: rain radar for the last two hours, or temperature, wind or air quality drawn from forecast values.
struct RadarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frames: [WeatherService.RadarFrame] = []
    @State private var index = 0
    @State private var playing = !UIAccessibility.isReduceMotionEnabled
    @State private var failed = false
    @State private var layer: MapLayer = .rain
    /// The part of the world the map shows now.
    @State private var visible: MKMapRect?
    @State private var field: GridField?
    @State private var fieldFailed = false
    @State private var fieldLoading = false
    @State private var retry = 0
    /// How tall the control panel is, so the map keeps its own labels (and the place) clear of it.
    @State private var panelHeight: CGFloat = 0
    /// When the radar pictures were last fetched. RainViewer makes a new one every ten minutes, so coming back to
    /// this tab sooner than that asks for nothing.
    @State private var framesLoadedAt: Date?

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                RadarMap(frames: frames, index: index, layer: layer,
                         // Only a field that belongs to the chosen layer: never the last layer's colours.
                         field: (layer != .rain && field?.layer == layer) ? field : nil, units: model.units,
                         crossfade: !reduceMotion && !model.calmScene,
                         latitude: model.selectedPlace?.latitude ?? 39.5,
                         longitude: model.selectedPlace?.longitude ?? -98.35,
                         placeID: model.selectedPlace?.id ?? "",
                         placeName: model.selectedPlace?.name ?? "",
                         bottomInset: panelHeight + 16,
                         onMove: { rect in
                             // After the current screen update, never during it.
                             DispatchQueue.main.async { visible = rect }
                         })
                    .ignoresSafeArea(edges: .top)

                VStack(spacing: 10) {
                    Picker("What the map shows", selection: $layer) {
                        ForEach(MapLayer.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)

                    if layer == .rain {
                        rainControls
                    } else {
                        fieldControls
                    }
                }
                .padding(14)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
            .navigationTitle(layer.longTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if layer == .rain {
                            Task { await load(force: true) }
                        } else {
                            retry += 1
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Reload the map")
                }
            }
        }
        .task { await load() }
        // "Keep the scene still" covers the radar too: it waits for the play button.
        .onAppear { if model.calmScene { playing = false } }
        .task(id: playing) {
            guard playing else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 550_000_000)
                guard !frames.isEmpty, layer == .rain else { continue }
                // Hold the newest picture a little longer.
                if index == frames.count - 1 {
                    try? await Task.sleep(nanoseconds: 1_100_000_000)
                }
                if Task.isCancelled { break }
                // The pictures may have been reloaded (or emptied) during the waits above: `% 0` stops the app.
                guard !frames.isEmpty, layer == .rain else { continue }
                index = (index + 1) % frames.count
            }
        }
        .task(id: fieldKey) { await loadField() }
    }

    // MARK: Rain

    @ViewBuilder
    private var rainControls: some View {
        if failed {
            Text("Couldn't load the rain map. Tap the arrow at the top to try again.")
                .font(.subheadline)
        } else if frames.isEmpty {
            ProgressView("Loading the rain map…")
        } else {
            HStack(spacing: 12) {
                Button {
                    playing.toggle()
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(playing ? "Pause" : "Play")

                Slider(value: Binding(
                    get: { Double(index) },
                    set: { index = Int($0.rounded()); playing = false }
                ), in: 0...Double(max(frames.count - 1, 1)), step: 1)
                .accessibilityLabel("Time")
                .accessibilityValue(frameLabel)

                Text(frameLabel)
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .frame(minWidth: 76, alignment: .trailing)
            }
        }
        Text("Where it rained or snowed in the last 2 hours. Radar: RainViewer.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var frameLabel: String {
        guard frames.indices.contains(index) else { return "" }
        // The place's own clock, as on Forecast and Plan.
        return Fmt.time(frames[index].time, in: model.selectedWeather?.timeZone ?? .current)
    }

    private func load(force: Bool = false) async {
        // Pictures fetched a few minutes ago are still the newest there are.
        if !force, !frames.isEmpty, let at = framesLoadedAt, Date().timeIntervalSince(at) < 300 { return }
        // A retry shows "Loading" again, so the reload arrow visibly does something.
        if frames.isEmpty { failed = false }
        do {
            let loaded = try await WeatherService.radarFrames()
            if Task.isCancelled { return }   // the tab was left while this was loading
            // The same pictures again: the map keeps them, and the slider stays where it was put.
            if loaded != frames || !frames.indices.contains(index) {
                frames = loaded
                index = max(loaded.count - 1, 0)
            }
            failed = loaded.isEmpty
            framesLoadedAt = loaded.isEmpty ? nil : Date()
        } catch {
            if Task.isCancelled { return }
            failed = frames.isEmpty
        }
    }

    // MARK: Temperature, wind and air

    @ViewBuilder
    private var fieldControls: some View {
        let key = MapField.legend(for: layer, units: model.units)
        VStack(alignment: .leading, spacing: 6) {
            if let here = hereLine {
                Text(here).font(.subheadline.weight(.semibold))
            }
            LinearGradient(colors: key.colors.map { Color(red: $0.r, green: $0.g, blue: $0.b) },
                           startPoint: .leading, endPoint: .trailing)
                .frame(height: 12)
                .clipShape(Capsule())
                .accessibilityHidden(true)
            HStack {
                Text(key.low)
                Spacer()
                Text(key.high)
            }
            .font(.caption.weight(.medium))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Colors run from \(key.low) to \(key.high)")
            if fieldFailed {
                Text("Couldn't load this map layer. Tap the arrow at the top to try again.")
                    .font(.subheadline)
            } else if fieldLoading && field?.layer != layer {
                ProgressView("Loading…")
            }
            Text("\(layer.longTitle) now, drawn from forecast values. Data: Open-Meteo (CC BY 4.0).\(layer == .air ? " " + WindLook.camsCredit : "")")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The value at the chosen place, in words.
    private var hereLine: String? {
        guard let weather = model.selectedWeather else { return nil }
        let now = weather.current
        switch layer {
        case .temperature:
            return "Here: \(Fmt.temp(now.temperature))"
        case .wind:
            return "Here: \(Int(now.windSpeed.rounded())) \(model.units.windLabel), \(Fmt.windWord(now.windSpeed, units: model.units).lowercased())"
        case .air:
            guard let air = weather.air else { return nil }
            return "Here: \(Int(air.usAQI.rounded())), \(air.category). \(MapField.airAdvice(air.usAQI))"
        case .rain:
            return nil
        }
    }

    /// Changes when the layer, the units or the part of the world on screen changes.
    private var fieldKey: String {
        guard layer != .rain, let rect = visible, Self.usable(rect) else { return "none" }
        let step = max(rect.size.width / 12, 1)
        return "\(layer.rawValue)-\(model.units.rawValue)-\(retry)-\(Int(rect.origin.x / step))-\(Int(rect.origin.y / step))-\(Int(rect.size.width / step * 4))-\(Int(log2(max(rect.size.width, 1)) * 4))"
    }

    /// A part of the map that has been laid out: a null rect (infinite origin) or one with no size would turn into
    /// a crash in `Int(...)` above, or into points that mean nothing.
    nonisolated static func usable(_ rect: MKMapRect) -> Bool {
        !rect.isNull && rect.origin.x.isFinite && rect.origin.y.isFinite
            && rect.size.width.isFinite && rect.size.height.isFinite && rect.size.width > 0 && rect.size.height > 0
    }

    private func loadField() async {
        guard layer != .rain, let rect = visible, Self.usable(rect) else { return }
        let wanted = layer
        // Wait until the map has stopped moving.
        try? await Task.sleep(nanoseconds: 600_000_000)
        if Task.isCancelled { return }
        fieldLoading = true
        fieldFailed = false
        defer { fieldLoading = false }
        var points: [(latitude: Double, longitude: Double)] = []
        for row in 0..<MapField.rows {
            for column in 0..<MapField.columns {
                let x = rect.minX + rect.size.width * Double(column) / Double(MapField.columns - 1)
                let y = rect.minY + rect.size.height * Double(row) / Double(MapField.rows - 1)
                let coordinate = MKMapPoint(x: x, y: y).coordinate
                points.append(MapField.servicePoint(latitude: coordinate.latitude, longitude: coordinate.longitude))
            }
        }
        do {
            let values = try await WeatherService.field(wanted, points: points, units: model.units)
            if Task.isCancelled { return }
            field = GridField(layer: wanted, columns: MapField.columns, rows: MapField.rows, values: values,
                              area: [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height])
        } catch {
            if !Task.isCancelled { fieldFailed = true }
        }
    }
}

/// Radar tiles. RainViewer's free tiles stop at zoom 7 and MapKit shows nothing for closer views,
/// so closer tiles are cut out of the zoom-7 tile and enlarged.
final class RadarOverlay: MKTileOverlay {
    var frameIndex = 0
    static let deepestZoom = 7
    /// How far in the map may go: beyond this a radar tile would be a few blurry pixels.
    static let closestZoom = 12
    private static let cache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.countLimit = 300
        return cache
    }()
    /// Closer tiles already cut out of a zoom-7 tile, so panning back does not decode and redraw them again.
    private static let pieces: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.countLimit = 400
        return cache
    }()
    /// A tile that does not answer gives up after 15 seconds instead of holding a connection for a minute.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        return URLSession(configuration: configuration)
    }()
    /// Tiles being fetched now, and everyone waiting for each. Zoomed in, many map tiles are cut from the same
    /// zoom-7 tile: it is fetched once, not once per map tile.
    private final class Pending: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: [String: [(Data?, Error?) -> Void]] = [:]

        /// True when the caller is the first to ask and must start the fetch.
        func add(_ key: String, _ callback: @escaping (Data?, Error?) -> Void) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if waiting[key] != nil {
                waiting[key]?.append(callback)
                return false
            }
            waiting[key] = [callback]
            return true
        }

        func take(_ key: String) -> [(Data?, Error?) -> Void] {
            lock.lock()
            defer { lock.unlock() }
            return waiting.removeValue(forKey: key) ?? []
        }
    }
    private static let pending = Pending()

    /// The tile RainViewer really has for a map tile, and how many zoom levels it must be enlarged by.
    static func source(z: Int, x: Int, y: Int) -> (z: Int, x: Int, y: Int, extra: Int) {
        let extra = max(0, z - deepestZoom)
        return (z - extra, x >> extra, y >> extra, extra)
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let from = Self.source(z: path.z, x: path.x, y: path.y)
        guard let template = urlTemplate,
              let url = URL(string: template
                .replacingOccurrences(of: "{z}", with: String(from.z))
                .replacingOccurrences(of: "{x}", with: String(from.x))
                .replacingOccurrences(of: "{y}", with: String(from.y))) else {
            result(nil, URLError(.badURL))
            return
        }
        let x = path.x, y = path.y
        let address = url.absoluteString
        let pieceKey = "\(address)#\(path.z)/\(x)/\(y)" as NSString
        if from.extra > 0, let piece = Self.pieces.object(forKey: pieceKey) {
            result(piece as Data, nil)
            return
        }
        func finish(_ data: Data) {
            if from.extra == 0 {
                result(data, nil)
            } else if let piece = Self.cut(data, x: x, y: y, extra: from.extra) {
                Self.pieces.setObject(piece as NSData, forKey: pieceKey)
                result(piece, nil)
            } else {
                result(nil, URLError(.cannotDecodeContentData))
            }
        }
        let key = address as NSString
        if let cached = Self.cache.object(forKey: key) {
            finish(cached as Data)
            return
        }
        let deliver: (Data?, Error?) -> Void = { data, error in
            if let data {
                finish(data)
            } else {
                result(nil, error ?? URLError(.badServerResponse))
            }
        }
        // Someone is already fetching this tile: wait for theirs.
        guard Self.pending.add(address, deliver) else { return }
        Self.session.dataTask(with: url) { data, response, error in
            // An error page (too many requests, not found) is not a tile: it is neither kept nor drawn.
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            let tile: Data? = (200..<300).contains(status) ? data : nil
            if let tile {
                Self.cache.setObject(tile as NSData, forKey: key)
            }
            for callback in Self.pending.take(address) {
                callback(tile, error)
            }
        }.resume()
    }

    /// The part of a zoom-7 tile that covers the closer tile (x, y), enlarged back to a full tile.
    static func cut(_ data: Data, x: Int, y: Int, extra: Int) -> Data? {
        guard let image = UIImage(data: data)?.cgImage else { return nil }
        let parts = 1 << extra
        let width = CGFloat(image.width) / CGFloat(parts)
        let height = CGFloat(image.height) / CGFloat(parts)
        let rect = CGRect(x: CGFloat(x % parts) * width, y: CGFloat(y % parts) * height, width: width, height: height)
        guard let piece = image.cropping(to: rect) else { return nil }
        let size = CGSize(width: 256, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            context.cgContext.interpolationQuality = .high
            UIImage(cgImage: piece).draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// A soft colour picture laid over part of the map.
final class FieldOverlay: NSObject, MKOverlay {
    let coordinate: CLLocationCoordinate2D
    let boundingMapRect: MKMapRect
    let image: CGImage

    init(rect: MKMapRect, image: CGImage) {
        boundingMapRect = rect
        coordinate = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
        self.image = image
    }
}

final class FieldRenderer: MKOverlayRenderer {
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard let field = overlay as? FieldOverlay else { return }
        let rect = self.rect(for: field.boundingMapRect)
        context.saveGState()
        // Pictures draw upside down in a map renderer unless flipped.
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(field.image, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        context.restoreGState()
    }
}

private struct RadarMap: UIViewRepresentable {
    var frames: [WeatherService.RadarFrame]
    var index: Int
    var layer: MapLayer
    var field: GridField?
    var units: Units
    var crossfade: Bool
    var latitude: Double
    var longitude: Double
    var placeID: String
    var placeName: String = ""
    var bottomInset: CGFloat = 0
    var onMove: (MKMapRect) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.pointOfInterestFilter = .excludingAll
        // Keep the view far enough out that the radar picture still means something.
        map.setCameraZoomRange(MKMapView.CameraZoomRange(minCenterCoordinateDistance: 40_000), animated: false)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onMove = onMove
        // The map's own name and legal link stay in view above the control panel.
        if abs(map.layoutMargins.bottom - bottomInset) > 0.5 {
            map.layoutMargins = UIEdgeInsets(top: 8, left: 8, bottom: bottomInset, right: 8)
        }

        if coordinator.placeID != placeID {
            coordinator.placeID = placeID
            let center = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            let region = MKCoordinateRegion(center: center, latitudinalMeters: 500_000, longitudinalMeters: 500_000)
            map.setRegion(region, animated: false)
            // A pin shows which place the forecast is for.
            map.removeAnnotations(map.annotations.filter { $0 is MKPointAnnotation })
            if !placeID.isEmpty {
                let pin = MKPointAnnotation()
                pin.coordinate = center
                pin.title = placeName
                map.addAnnotation(pin)
            }
        }

        if coordinator.frames != frames {
            coordinator.frames = frames
            map.removeOverlays(map.overlays.filter { $0 is RadarOverlay })
            coordinator.renderers = [:]
            // Every picture is added up front, so playing only changes which one is visible.
            for (i, frame) in frames.enumerated() {
                let overlay = RadarOverlay(urlTemplate: frame.urlTemplate)
                overlay.frameIndex = i
                overlay.maximumZ = RadarOverlay.closestZoom
                overlay.canReplaceMapContent = false
                map.addOverlay(overlay, level: .aboveRoads)
            }
        }

        // The colour layer for temperature, wind or air quality.
        if coordinator.fieldStamp != field?.stamp || coordinator.fieldUnits != units {
            coordinator.fieldStamp = field?.stamp
            coordinator.fieldUnits = units
            map.removeOverlays(map.overlays.filter { $0 is FieldOverlay })
            if let field, field.area.count == 4, let image = MapField.image(for: field, units: units) {
                let rect = MKMapRect(x: field.area[0], y: field.area[1], width: field.area[2], height: field.area[3])
                map.addOverlay(FieldOverlay(rect: rect, image: image), level: .aboveRoads)
            }
        }

        coordinator.show(index: index, radarVisible: layer == .rain, animated: crossfade)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var frames: [WeatherService.RadarFrame] = []
        var renderers: [Int: MKTileOverlayRenderer] = [:]
        var currentIndex = 0
        var radarVisible = true
        var placeID: String?
        var fieldStamp: UUID?
        var fieldUnits: Units?
        var onMove: (MKMapRect) -> Void = { _ in }
        private var fade: Task<Void, Never>?

        private func target(_ i: Int) -> CGFloat {
            (radarVisible && i == currentIndex) ? 0.75 : 0
        }

        /// Shows one radar picture, fading from the last one so the rain appears to move.
        func show(index: Int, radarVisible: Bool, animated: Bool) {
            let changed = index != currentIndex || radarVisible != self.radarVisible
            currentIndex = index
            self.radarVisible = radarVisible
            guard changed else { return }
            fade?.cancel()
            guard animated else {
                for (i, renderer) in renderers { renderer.alpha = target(i) }
                return
            }
            let start = renderers.mapValues { $0.alpha }
            fade = Task { @MainActor [weak self] in
                for step in 1...6 {
                    try? await Task.sleep(nanoseconds: 35_000_000)
                    guard let self, !Task.isCancelled else { return }
                    let t = CGFloat(step) / 6
                    for (i, renderer) in self.renderers {
                        let from = start[i] ?? 0
                        renderer.alpha = from + (self.target(i) - from) * t
                    }
                }
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let field = overlay as? FieldOverlay {
                return FieldRenderer(overlay: field)
            }
            guard let radar = overlay as? RadarOverlay else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKTileOverlayRenderer(tileOverlay: radar)
            renderer.alpha = target(radar.frameIndex)
            renderers[radar.frameIndex] = renderer
            return renderer
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            onMove(mapView.visibleMapRect)
        }
    }
}
