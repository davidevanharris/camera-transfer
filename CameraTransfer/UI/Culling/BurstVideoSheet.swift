import SwiftUI
import UIKit

/// "Burst to Video" (design spec 07): the frames of a burst as a new video in Photos, added through the
/// importer's checked path (read back from Photos). The photos are only read.
struct BurstVideoSheet: View {
    let model: CullSessionModel
    let burstID: CullContentID

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var options = BurstVideoOptions()
    @State private var start = 0
    @State private var end = 0
    @State private var busy = false
    @State private var progress: (Int, Int)?
    @State private var result: String?
    /// A failed save in plain language (shell `PlainError`).
    @State private var failure: PlainError?
    @State private var task: Task<Void, Never>?
    @State private var previews: [CullContentID: UIImage] = [:]
    @State private var paused = false

    private var frames: [CullContentID] { model.burst(burstID)?.frameIDs ?? [] }

    private var photos: [CullContentID] {
        BurstVideoPlan.photos(frames, decisions: model.decisions, keptOnly: options.keptOnly, range: start...max(start, end))
    }

    private var keptInBurst: Int { frames.filter { model.decision($0) == .keep }.count }

    var body: some View {
        NavigationStack {
            // Phone landscape: the preview beside the settings at the full height (`LandscapePreviewSplit`).
            LandscapePreviewSplit {
                preview(height: nil)
            } content: { showsPreview in
            Form {
                if showsPreview {
                    Section {
                        preview(height: 220)
                            .listRowInsets(EdgeInsets())
                    }
                }
                Section {
                    Stepper("Starts at Frame \(start + 1)", value: $start, in: 0...max(0, frames.count - 1))
                        .accessibilityValue("Frame \(start + 1) of \(frames.count)")
                    Stepper("Ends at Frame \(end + 1)", value: $end, in: 0...max(0, frames.count - 1))
                        .accessibilityValue("Frame \(end + 1) of \(frames.count)")
                } footer: {
                    Text("\(photos.count) of \(frames.count) photos.")
                        .monospaced()
                }
                Section {
                    Picker("Speed", selection: $options.speed) {
                        ForEach(BurstVideoOptions.Speed.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Playback", selection: $options.playback) {
                        ForEach(BurstVideoOptions.Playback.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Photos to Use", selection: $options.keptOnly) {
                        Text("All in Range").tag(false)
                        Text("Kept Only").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .disabled(keptInBurst == 0)
                } footer: {
                    if keptInBurst == 0 {
                        Text("No kept photos in this burst yet.")
                    } else {
                        Text("Loop and Back and Forth repeat to at least 3 seconds.")
                    }
                }
                Section {
                    Button {
                        save()
                    } label: {
                        HStack {
                            if busy { ProgressView() }
                            Text(busy ? (progress.map { "Saving\u{2026} \($0.0) of \($0.1)" } ?? "Saving\u{2026}") : "Save as New Video")
                                .font(.headline)
                                .monospaced()
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Color.dsOnAccent)
                    .disabled(busy || photos.count < BurstVideoPlan.minimumPhotos)
                    if busy {
                        Button("Stop", role: .cancel) { task?.cancel() }
                    }
                    if let failure {
                        PlainErrorCard(error: failure, primary: { self.failure = nil; save() }, onDismiss: { self.failure = nil })
                            .listRowInsets(EdgeInsets())
                    }
                    if let result {
                        Text(result).font(.footnote)
                    }
                } footer: {
                    Text(photos.count < BurstVideoPlan.minimumPhotos
                         ? "Choose at least \(BurstVideoPlan.minimumPhotos) photos."
                         : "Saved to Photos as a new video. The \(frames.count) photos are not changed.")
                }
            }
            }
            .navigationTitle("Burst to Video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    CloseButton {
                        task?.cancel()
                        dismiss()
                    }
                }
            }
            .interactiveDismissDisabled(busy)
            .onAppear {
                end = max(0, frames.count - 1)
                paused = reduceMotion
            }
            .onChange(of: start) { _, value in if end < value { end = value } }
            .onChange(of: end) { _, value in if start > value { start = value } }
            .task { await loadPreviews() }
        }
    }

    // MARK: Preview

    /// Plays the chosen photos at the chosen speed (from the small previews; paused with Reduce Motion).
    private func preview(height: CGFloat?) -> some View {
        let sequence = BurstVideoPlan.sequence(photos, options: options)
        let fps = Double(options.speed.fps)
        return TimelineView(.periodic(from: .now, by: 1 / fps)) { context in
            let index = sequence.isEmpty || paused ? 0 : Int(context.date.timeIntervalSinceReferenceDate * fps) % sequence.count
            let id = sequence.isEmpty ? nil : sequence[index]
            ZStack {
                Color.black
                if let id, let image = previews[id] {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                }
                Button {
                    paused.toggle()
                } label: {
                    Image(systemName: paused ? "play.fill" : "pause.fill")
                        .font(.title2)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .overPhotoBackground(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(paused ? "Play Preview" : "Pause Preview")
                if let id, let position = photos.firstIndex(of: id) {
                    Text("Frame \(position + 1) of \(photos.count) \u{00B7} \(String(format: "%.1f", BurstVideoPlan.duration(frames: sequence.count, speed: options.speed))) s")
                        .font(.caption.weight(.semibold))
                        .monospaced()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .overPhotoBackground(Capsule())
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .padding(8)
                }
            }
        }
        .frame(height: height)
        .frame(maxHeight: height == nil ? .infinity : nil)
    }

    private func loadPreviews() async {
        guard let source = model.source else { return }
        for id in frames.prefix(BurstVideoPlan.maximumPhotos) {
            if let cached = model.images.cachedThumbnail(id) {
                previews[id] = cached
                continue
            }
            guard let item = model.item(id) else { continue }
            if let image = await model.images.thumbnail(for: item, source: source) { previews[id] = image }
            if Task.isCancelled { return }
        }
    }

    // MARK: Save

    private func savedFailure(_ reason: String) -> PlainError {
        PlainError(whatHappened: "Couldn't save the video",
                   whatIsSafe: "The \(frames.count) photos are not changed. Nothing was added to Photos.",
                   whatToDo: reason,
                   primaryTitle: "Try Again")
    }

    private func save() {
        failure = nil
        guard !busy, let source = model.source else { return }
        let photos = self.photos
        let options = self.options
        let sequence = BurstVideoPlan.sequence(photos, options: options)
        let items = Dictionary(photos.compactMap { id in model.item(id).map { (id, $0) } }, uniquingKeysWith: { first, _ in first })
        let date = photos.first.flatMap { model.item($0)?.captureDate }
        busy = true
        result = nil
        progress = nil
        task = Task { @MainActor in
            defer {
                busy = false
                progress = nil
            }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("BurstVideos", isDirectory: true)
            let url = folder.appendingPathComponent(BurstVideoPlan.fileName(date: date))
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try await BurstVideoRenderer.render(sequence: sequence, fps: options.speed.fps, to: url, image: { id, size in
                    guard let item = items[id] else { throw BurstVideoRenderer.RenderError.noFrames }
                    return try await source.image(for: item, maxPixelSize: size, purpose: .display).image
                }, progress: { done, total in
                    Task { @MainActor in progress = (done, total) }
                })
                let export = try await PhotoExporter.export(items: [PhotoExporter.ExportItem(primary: url, kind: .video, alternateRAW: nil)])
                if export.added > 0 {
                    result = "Saved to Photos. " + export.line
                    CullHaptics.play(.success)
                    model.appendLog("Burst to Video: \(photos.count) photos, \(sequence.count) frames at \(options.speed.fps) fps; \(export.line)")
                } else {
                    failure = savedFailure(export.failures.first ?? export.line)
                    CullHaptics.play(.error)
                }
            } catch is CancellationError {
                result = "Stopped. Nothing was saved."
            } catch {
                failure = savedFailure(PlainError.line("Try again.", detail: error.localizedDescription))
                CullHaptics.play(.error)
            }
            // Only the app's own temporary render is removed; the photos were only read.
            try? FileManager.default.removeItem(at: url)
        }
    }
}
