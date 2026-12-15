import SwiftUI
import UIKit

/// "Make a Clip": the burst as a short video or animated image, added to Photos as a new item through the
/// importer's checked path (read back from Photos). The photos themselves are only read.
struct CullClipSheet: View {
    let model: CullSessionModel
    let burstID: CullContentID

    @Environment(\.dismiss) private var dismiss
    @State private var options = CullClipOptions()
    @State private var busy = false
    @State private var progress: (Int, Int)?
    @State private var result: String?
    @State private var task: Task<Void, Never>?

    private var burst: CullBurstState? { model.burst(burstID) }

    private var photos: [CullContentID] {
        guard let burst else { return [] }
        return CullClipPlan.photos(burst.frameIDs, decisions: model.decisions, keptOnly: options.keptOnly)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    let sequence = CullClipPlan.sequence(photos, options: options)
                    Text("\(photos.count) photos \u{00B7} \(String(format: "%.1f", CullClipPlan.duration(frames: sequence.count, speed: options.speed))) seconds")
                        .font(.headline)
                    if (burst?.count ?? 0) > CullClipPlan.maximumPhotos {
                        Text("Only the first \(CullClipPlan.maximumPhotos) photos are used.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Clip") {
                    Picker("Make", selection: $options.format) {
                        ForEach(CullClipOptions.Format.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Speed", selection: $options.speed) {
                        ForEach(CullClipOptions.Speed.allCases) { speed in
                            Text("\(speed.label) (\(speed.fps) photos a second)").tag(speed)
                        }
                    }
                    Picker("Playback", selection: $options.loop) {
                        ForEach(CullClipOptions.Loop.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("Only Kept Photos", isOn: $options.keptOnly)
                        .disabled(keptCount < 2)
                }
                Section {
                    Button {
                        start()
                    } label: {
                        if busy {
                            HStack {
                                ProgressView()
                                Text(progress.map { "Making the clip: \($0.0) of \($0.1)" } ?? "Making the clip\u{2026}")
                            }
                        } else {
                            Label("Make Clip and Add to Photos", systemImage: "film.stack")
                        }
                    }
                    .disabled(busy || photos.count < 2)
                    if busy {
                        Button("Stop", role: .cancel) { task?.cancel() }
                    }
                    if let result {
                        Text(result).font(.footnote)
                    }
                } footer: {
                    Text("The clip is a new item in Photos (with your import album when one is set). The photos it is made from are not changed.")
                }
            }
            .navigationTitle("Make a Clip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        task?.cancel()
                        dismiss()
                    }
                }
            }
            .interactiveDismissDisabled(busy)
        }
    }

    private var keptCount: Int {
        burst?.frameIDs.filter { model.decision($0) == .keep }.count ?? 0
    }

    private func start() {
        guard !busy, let source = model.source else { return }
        let photos = self.photos
        let options = self.options
        let sequence = CullClipPlan.sequence(photos, options: options)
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
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CullClips", isDirectory: true)
            let url = folder.appendingPathComponent(CullClipPlan.fileName(date: date, format: options.format))
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try await CullClipRenderer.render(sequence: sequence, options: options, to: url, image: { id, size in
                    guard let item = items[id] else { throw CullClipRenderer.RenderError.noFrames }
                    return try await source.image(for: item, maxPixelSize: size, purpose: .display).image
                }, progress: { done, total in
                    Task { @MainActor in progress = (done, total) }
                })
                let export = try await PhotoExporter.export(items: [
                    PhotoExporter.ExportItem(primary: url, kind: options.format == .video ? .video : .photo, alternateRAW: nil)
                ])
                if export.added > 0 {
                    result = "Added to Photos: " + export.line
                    CullHaptics.burstDone()
                    model.appendLog("Clip made from \(photos.count) photos (\(options.format.label)); \(export.line)")
                } else {
                    result = "The clip was made but Photos did not take it: " + (export.failures.first ?? export.line)
                }
                // Only the app's own render is removed; the photos were only read.
                try? FileManager.default.removeItem(at: url)
            } catch is CancellationError {
                result = "Stopped. Nothing was added to Photos."
                try? FileManager.default.removeItem(at: url)
            } catch {
                result = error.localizedDescription
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}
