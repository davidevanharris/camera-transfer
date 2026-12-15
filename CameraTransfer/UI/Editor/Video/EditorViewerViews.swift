import SwiftUI
import AVFoundation
import UIKit

// Video editor: the viewer (AVPlayerLayer), transport (play, time, frame steps) and the jog wheel.

struct EditorPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}

struct EditorViewer: View {
    @Bindable var model: VideoEditorModel
    @State private var showSafeArea = false

    var body: some View {
        ZStack {
            Color.black
            EditorPlayerLayerView(player: model.player)
                .aspectRatio(model.project.settings.renderSize, contentMode: .fit)
                .overlay {
                    if let preview = model.trimPreview {
                        Image(uiImage: preview)
                            .resizable()
                            .scaledToFit()
                            .background(Color.black)
                            .accessibilityHidden(true)
                    }
                }
                .overlay {
                    if showSafeArea {
                        GeometryReader { proxy in
                            Rectangle()
                                .strokeBorder(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                                .frame(width: proxy.size.width * 0.9, height: proxy.size.height * 0.9)
                                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
            if model.project.clips.isEmpty {
                VStack(spacing: Spacing.s) {
                    Image(systemName: "film.stack")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("Add videos or photos to start.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            VStack {
                HStack(alignment: .top) {
                    if model.isBuilding && !model.project.clips.isEmpty {
                        ProgressView()
                            .padding(Spacing.s)
                            .accessibilityLabel("Updating the preview")
                    }
                    Spacer()
                    Button {
                        showSafeArea.toggle()
                    } label: {
                        Image(systemName: showSafeArea ? "rectangle.dashed.badge.record" : "rectangle.dashed")
                            .frame(width: 44, height: 44)
                    }
                    .foregroundStyle(.white.opacity(0.8))
                    .accessibilityLabel(showSafeArea ? "Hide Title-Safe Area" : "Show Title-Safe Area")
                }
                Spacer()
                if let activity = model.activity {
                    EditorActivityLine(text: activity, progress: model.activityProgress) { model.cancelJobs() }
                        .padding(Spacing.s)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { model.togglePlay() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Viewer")
        .accessibilityValue("\(model.isPlaying ? "Playing" : "Paused") at \(EditorTimeText.spoken(model.playhead))")
        .accessibilityAction(named: model.isPlaying ? "Pause" : "Play") { model.togglePlay() }
    }
}

/// One line about background work, with Stop.
struct EditorActivityLine: View {
    let text: String
    let progress: Double?
    let stop: () -> Void

    var body: some View {
        HStack(spacing: Spacing.s) {
            if let progress {
                ProgressView(value: progress)
                    .frame(width: 60)
            } else {
                ProgressView()
            }
            Text(text)
                .font(.caption)
                .lineLimit(3)
            Spacer(minLength: 0)
            Button("Stop", action: stop)
                .font(.caption.weight(.semibold))
                .frame(minHeight: 44)
        }
        .padding(.horizontal, Spacing.m)
        .overPhotoBackground(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct EditorTransport: View {
    @Bindable var model: VideoEditorModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: Spacing.s)) : AnyLayout(HStackLayout(spacing: Spacing.s))
        layout {
            HStack(spacing: Spacing.xs) {
                Button { model.step(frames: -1) } label: {
                    Image(systemName: "backward.frame.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Back One Frame")
                Button { model.togglePlay() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2)
                        .frame(width: 52, height: 44)
                }
                .accessibilityLabel(model.isPlaying ? "Pause" : "Play")
                Button { model.step(frames: 1) } label: {
                    Image(systemName: "forward.frame.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Forward One Frame")
            }
            Text("\(model.timecode) / \(EditorTimeText.timecode(model.duration, rate: model.project.settings.frameRate))")
                .font(.subheadline.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(.secondary)
                .accessibilityLabel("\(EditorTimeText.spoken(model.playhead)) of \(EditorTimeText.spoken(model.duration))")
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            EditorJogWheel(model: model)
                .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 180)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, Spacing.m)
    }
}

/// Drag to move one frame per notch; VoiceOver swipes up or down for a frame.
struct EditorJogWheel: View {
    @Bindable var model: VideoEditorModel
    @State private var lastTranslation: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let notch: CGFloat = 10

    var body: some View {
        GeometryReader { proxy in
            let phase = (lastTranslation.truncatingRemainder(dividingBy: notch))
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                HStack(spacing: notch - 2) {
                    ForEach(0..<Int(proxy.size.width / notch) + 2, id: \.self) { _ in
                        Capsule().fill(Color.white.opacity(0.35)).frame(width: 2, height: 16)
                    }
                }
                .offset(x: reduceMotion ? 0 : phase)
                .clipped()
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { value in
                    let moved = value.translation.width - lastTranslation
                    let steps = Int(moved / notch)
                    if steps != 0 {
                        model.step(frames: steps)
                        lastTranslation += CGFloat(steps) * notch
                    }
                }
                .onEnded { _ in lastTranslation = 0 })
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel("Jog")
        .accessibilityValue(model.timecode)
        .accessibilityHint("Swipe up or down to move one frame.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: model.step(frames: 1)
            case .decrement: model.step(frames: -1)
            @unknown default: break
            }
        }
    }
}
