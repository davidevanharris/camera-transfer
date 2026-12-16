import SwiftUI
import MapKit

/// Animated radar for the last two hours over the selected place.
struct RadarView: View {
    @Environment(AppModel.self) private var model
    @State private var frames: [WeatherService.RadarFrame] = []
    @State private var index = 0
    @State private var playing = true
    @State private var failed = false

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                RadarMap(frames: frames, index: index,
                         latitude: model.selectedPlace?.latitude ?? 39.5,
                         longitude: model.selectedPlace?.longitude ?? -98.35,
                         placeID: model.selectedPlace?.id ?? "")
                    .ignoresSafeArea(edges: .top)

                VStack(spacing: 8) {
                    if failed {
                        Text("Couldn't load radar. Tap the arrow at the top to try again.")
                            .font(.subheadline)
                    } else if frames.isEmpty {
                        ProgressView()
                    } else {
                        HStack(spacing: 12) {
                            Button {
                                playing.toggle()
                            } label: {
                                Image(systemName: playing ? "pause.fill" : "play.fill")
                                    .font(.title3)
                                    .frame(width: 44, height: 44)
                            }
                            .accessibilityLabel(playing ? "Pause radar" : "Play radar")

                            Slider(value: Binding(
                                get: { Double(index) },
                                set: { index = Int($0.rounded()); playing = false }
                            ), in: 0...Double(max(frames.count - 1, 1)), step: 1)
                            .accessibilityLabel("Radar time")

                            Text(frameLabel)
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .frame(minWidth: 76, alignment: .trailing)
                        }
                    }
                    Text("Radar: RainViewer. Past two hours.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
            .navigationTitle("Radar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await load() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Reload radar")
                }
            }
        }
        .task { await load() }
        .task(id: playing) {
            guard playing else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 600_000_000)
                guard !frames.isEmpty else { continue }
                // Hold the newest frame a little longer.
                if index == frames.count - 1 {
                    try? await Task.sleep(nanoseconds: 900_000_000)
                }
                if Task.isCancelled { break }
                index = (index + 1) % frames.count
            }
        }
    }

    private var frameLabel: String {
        guard frames.indices.contains(index) else { return "" }
        return Fmt.time(frames[index].time, in: .current)
    }

    private func load() async {
        do {
            let loaded = try await WeatherService.radarFrames()
            frames = loaded
            index = max(loaded.count - 1, 0)
            failed = loaded.isEmpty
        } catch {
            failed = frames.isEmpty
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
        func finish(_ data: Data) {
            if from.extra == 0 {
                result(data, nil)
            } else if let piece = Self.cut(data, x: x, y: y, extra: from.extra) {
                result(piece, nil)
            } else {
                result(nil, URLError(.cannotDecodeContentData))
            }
        }
        let key = url.absoluteString as NSString
        if let cached = Self.cache.object(forKey: key) {
            finish(cached as Data)
            return
        }
        URLSession.shared.dataTask(with: url) { data, _, error in
            guard let data else {
                result(nil, error)
                return
            }
            Self.cache.setObject(data as NSData, forKey: key)
            finish(data)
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

private struct RadarMap: UIViewRepresentable {
    var frames: [WeatherService.RadarFrame]
    var index: Int
    var latitude: Double
    var longitude: Double
    var placeID: String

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

        if coordinator.placeID != placeID {
            coordinator.placeID = placeID
            let center = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            let region = MKCoordinateRegion(center: center, latitudinalMeters: 500_000, longitudinalMeters: 500_000)
            map.setRegion(region, animated: false)
        }

        if coordinator.frames != frames {
            coordinator.frames = frames
            map.removeOverlays(map.overlays)
            coordinator.renderers = [:]
            for (i, frame) in frames.enumerated() {
                let overlay = RadarOverlay(urlTemplate: frame.urlTemplate)
                overlay.frameIndex = i
                overlay.maximumZ = RadarOverlay.closestZoom
                overlay.canReplaceMapContent = false
                map.addOverlay(overlay, level: .aboveRoads)
            }
        }

        coordinator.currentIndex = index
        for (i, renderer) in coordinator.renderers {
            renderer.alpha = i == index ? 0.75 : 0
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var frames: [WeatherService.RadarFrame] = []
        var renderers: [Int: MKTileOverlayRenderer] = [:]
        var currentIndex = 0
        var placeID: String?

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let radar = overlay as? RadarOverlay else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKTileOverlayRenderer(tileOverlay: radar)
            renderer.alpha = radar.frameIndex == currentIndex ? 0.75 : 0
            renderers[radar.frameIndex] = renderer
            return renderer
        }
    }
}
