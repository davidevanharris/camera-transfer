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
                        Text("Radar isn't available right now.")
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

private final class RadarOverlay: MKTileOverlay {
    var frameIndex = 0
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
                overlay.maximumZ = 7 // RainViewer's free tiles stop at zoom 7; MapKit stretches them beyond that.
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
