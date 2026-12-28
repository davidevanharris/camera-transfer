import SwiftUI
import UIKit
import ImageIO
import Photos

/// "Make Live Photo": one burst as one new Live Photo in Photos. The key photo keeps full quality; the
/// other frames become its short video. The suggested key photo must be confirmed here ("Use This Photo")
/// before anything is made. After the Live Photo is saved and read back, a separate step asks what to do
/// with the originals (keep all by default; rejecting uses Cull's own reject marks, never a delete).
struct BurstLivePhotoSheet: View {
    let model: CullSessionModel
    let burstID: CullContentID

    @Environment(\.dismiss) private var dismiss
    @State private var choice: LivePhotoPlan.KeyChoice?
    @State private var choosing = false
    @State private var thumbnails: [CullContentID: UIImage] = [:]
    @State private var large: [CullContentID: UIImage] = [:]
    @State private var stillPixels = 12_000_000
    @State private var busy = false
    @State private var progress: (Int, Int)?
    @State private var failure: PlainError?
    @State private var saved: Saved?
    @State private var confirmReject = false
    @State private var task: Task<Void, Never>?

    /// The Live Photo made in this sheet, and the frames it was made from (the burst can change later).
    struct Saved: Equatable {
        var frames: [CullContentID]
        var key: CullContentID
        var line: String
        /// Photos was read back and holds the Live Photo.
        var verified = true
    }

    private var frames: [CullContentID] { model.burst(burstID)?.frameIDs ?? [] }

    var body: some View {
        NavigationStack {
            // Phone landscape: the key photo beside the steps at the full height (`LandscapePreviewSplit`).
            LandscapePreviewSplit {
                if saved == nil, let choice { keyPhoto(choice) } else { Color.black }
            } content: { showsPreview in
            Form {
                if let saved {
                    originalsStep(saved)
                } else if let choice {
                    keyPhotoSection(choice, showsPhoto: showsPreview)
                    if choosing { filmstripSection(choice) }
                    makeSection(choice)
                } else {
                    Section { Text("This burst is no longer here.") }
                }
            }
            }
            .navigationTitle("Make Live Photo")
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
            // On the sheet's root (house rule), with the exact count.
            .confirmationDialog(saved.map { LivePhotoPlan.rejectTitle(frameCount: $0.frames.count) + "?" } ?? "",
                                isPresented: $confirmReject, titleVisibility: .visible) {
                if let saved, LivePhotoPlan.offersReject(frameCount: saved.frames.count, verified: saved.verified) {
                    Button(LivePhotoPlan.rejectTitle(frameCount: saved.frames.count), role: .destructive) {
                        model.setDecisions(LivePhotoPlan.rejections(frames: saved.frames, key: saved.key, choice: .rejectOthers))
                        model.appendLog("Make Live Photo: rejected \(saved.frames.count - 1) other frames")
                        dismiss()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("They are marked as rejected in Cull, like any reject. Nothing is deleted now, and you can undo it. The key photo\u{2019}s original stays as it is.")
            }
            .onAppear(perform: setUp)
            .task { await loadThumbnails() }
            .task(id: choice?.selected) { await loadLarge() }
        }
    }

    // MARK: Key photo

    /// The key photo, black around it.
    private func keyPhoto(_ choice: LivePhotoPlan.KeyChoice) -> some View {
        let id = frames.indices.contains(choice.selected) ? frames[choice.selected] : nil
        return ZStack {
            Color.black
            if let id, let image = large[id] ?? thumbnails[id] {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                ProgressView().tint(.white)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Key photo, frame \(choice.selected + 1) of \(frames.count)")
    }

    private func keyPhotoSection(_ choice: LivePhotoPlan.KeyChoice, showsPhoto: Bool = true) -> some View {
        let id = frames.indices.contains(choice.selected) ? frames[choice.selected] : nil
        return Section {
            if showsPhoto {
                keyPhoto(choice)
                    .frame(height: 300)
                    .listRowInsets(EdgeInsets())
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(choice.selected == choice.suggested ? "Suggested key photo" : "Frame \(choice.selected + 1) of \(frames.count)")
                    .font(.headline)
                if let id, let reason = reason(for: id, suggested: choice.selected == choice.suggested) {
                    Text(reason).font(.callout).foregroundStyle(.secondary)
                }
            }
            if choice.isConfirmed {
                Label("Key photo confirmed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Button(LivePhotoPlan.chooseAnotherTitle) { choosing = true }
                    .disabled(busy)
            } else {
                Button {
                    self.choice?.confirm()
                    choosing = false
                } label: {
                    Text(LivePhotoPlan.confirmTitle).font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color.dsOnAccent)
                .disabled(busy)
                Button(LivePhotoPlan.chooseAnotherTitle) { choosing = true }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .disabled(busy)
            }
        }
    }

    private func filmstripSection(_ choice: LivePhotoPlan.KeyChoice) -> some View {
        Section {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 4) {
                        ForEach(Array(frames.enumerated()), id: \.offset) { index, id in
                            Button {
                                self.choice?.select(index)
                            } label: {
                                ZStack {
                                    Color.black
                                    if let image = thumbnails[id] { Image(uiImage: image).resizable().scaledToFill() }
                                }
                                .frame(width: 64, height: 64)
                                .clipped()
                                .overlay(RoundedRectangle(cornerRadius: 4)
                                    .stroke(index == choice.selected ? Color.accentColor : .clear, lineWidth: 3))
                                .overlay(alignment: .topTrailing) {
                                    if index == choice.suggested {
                                        Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow).padding(3)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .id(index)
                            .accessibilityLabel("Frame \(index + 1) of \(frames.count)" + (index == choice.suggested ? ", suggested" : ""))
                            .accessibilityAddTraits(index == choice.selected ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onAppear { proxy.scrollTo(choice.selected, anchor: .center) }
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
        } footer: {
            Text("Tap a frame, then \(LivePhotoPlan.confirmTitle).")
        }
    }

    // MARK: Make

    private func makeSection(_ choice: LivePhotoPlan.KeyChoice) -> some View {
        let estimate = self.estimate
        let canMake = LivePhotoPlan.canMake(choice: choice, frameCount: frames.count, busy: busy)
        return Section {
            Text(LivePhotoPlan.summary(frameCount: frames.count, estimate: estimate))
                .font(.headline)
                .monospaced()
            Text(LivePhotoPlan.tradeOff(frameCount: frames.count))
                .font(.callout)
            Button {
                make()
            } label: {
                HStack {
                    if busy { ProgressView() }
                    Text(busy ? (progress.map { "Making\u{2026} \($0.0) of \($0.1)" } ?? "Making\u{2026}") : LivePhotoPlan.makeTitle)
                        .font(.headline)
                        .monospaced()
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Color.dsOnAccent)
            .disabled(!canMake)
            if busy {
                Button("Stop", role: .cancel) { task?.cancel() }
            }
            if let failure {
                PlainErrorCard(error: failure, primary: { self.failure = nil; make() }, onDismiss: { self.failure = nil })
                    .listRowInsets(EdgeInsets())
            }
        } footer: {
            if frames.count > LivePhotoPlan.maximumFrames {
                Text("A Live Photo can be made from up to \(LivePhotoPlan.maximumFrames) photos. Split this burst first.")
            } else if !choice.isConfirmed {
                Text(LivePhotoPlan.confirmFirst)
            } else {
                Text("Saved to Photos as a new Live Photo. The \(LivePhotoPlan.photos(frames.count)) are not changed.")
            }
        }
    }

    // MARK: Originals (separate step)

    private func originalsStep(_ saved: Saved) -> some View {
        Section {
            Label(saved.line, systemImage: "livephoto")
            Button {
                model.appendLog("Make Live Photo: kept the \(saved.frames.count) originals")
                dismiss()
            } label: {
                Text(LivePhotoPlan.keepTitle(frameCount: saved.frames.count)).font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Color.dsOnAccent)
            Button(LivePhotoPlan.rejectTitle(frameCount: saved.frames.count), role: .destructive) {
                confirmReject = true
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .disabled(!LivePhotoPlan.offersReject(frameCount: saved.frames.count, verified: saved.verified))
        } header: {
            Text("The originals").sectionLabel()
        } footer: {
            Text(LivePhotoPlan.originalsMessage(frameCount: saved.frames.count, verified: saved.verified))
        }
    }

    // MARK: Data

    private func setUp() {
        guard choice == nil, let burst = model.burst(burstID), !burst.frameIDs.isEmpty else { return }
        choice = LivePhotoPlan.KeyChoice(suggested: Self.suggestedIndex(burst: burst, decisions: model.decisions))
        stillPixels = keyPixelsGuess()
    }

    /// Your keep (the best pick among your keeps first), else Cull's Best pick.
    static func suggestedIndex(burst: CullBurstState, decisions: [CullContentID: CullDecision]) -> Int {
        let kept = burst.frameIDs.filter { decisions[$0] == .keep }
        let pick = burst.picks.first { kept.contains($0) } ?? kept.first ?? burst.bestID
        return burst.frameIDs.firstIndex(of: pick) ?? 0
    }

    private func reason(for id: CullContentID, suggested: Bool) -> String? {
        guard suggested else { return model.decision(id) == .keep ? "You kept this photo." : nil }
        if model.decision(id) == .keep { return "You kept this photo." }
        if let caption = model.caption(for: id) { return "Best pick: " + caption }
        return "Best pick in this burst."
    }

    private var estimate: LivePhotoPlan.Estimate {
        let bytes = frames.map { model.item($0)?.totalSize ?? 0 }
        let side = sqrt(Double(stillPixels) * 4 / 3)
        let video = LivePhotoPlan.videoSize(upright: CGSize(width: side, height: side * 3 / 4))
        return LivePhotoPlan.estimate(sourceBytes: bytes, frameCount: frames.count, stillPixels: stillPixels, videoSize: video)
    }

    /// The key photo's pixels from its file header or the Photos item (12 MP when unknown).
    private func keyPixelsGuess() -> Int {
        guard let choice, frames.indices.contains(choice.selected), let item = model.item(frames[choice.selected]) else { return stillPixels }
        if let id = item.assetIdentifier, PhotoAccess.canReadOwnAssets,
           let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject {
            return max(1, asset.pixelWidth * asset.pixelHeight)
        }
        if let file = Self.stillFile(item), let source = CGImageSourceCreateWithURL(file as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int {
            return max(1, width * height)
        }
        return stillPixels
    }

    /// The file the key photo is written from: the JPEG or HEIF of a pair, else the RAW.
    static func stillFile(_ item: CullItem) -> URL? {
        (item.files.first { $0.role == .jpeg } ?? item.files.first)?.url
    }

    private func loadThumbnails() async {
        guard let source = model.source else { return }
        for id in frames {
            if let cached = model.images.cachedThumbnail(id) {
                thumbnails[id] = cached
                continue
            }
            guard let item = model.item(id) else { continue }
            if let image = await model.images.thumbnail(for: item, source: source) { thumbnails[id] = image }
            if Task.isCancelled { return }
        }
    }

    private func loadLarge() async {
        guard let choice, frames.indices.contains(choice.selected), let source = model.source else { return }
        let id = frames[choice.selected]
        guard large[id] == nil, let item = model.item(id) else { return }
        if let loaded = try? await source.image(for: item, maxPixelSize: 1200, purpose: .display) {
            // Only a few large previews are kept.
            if large.count > 6 { large.removeAll() }
            large[id] = UIImage(cgImage: loaded.image)
        }
    }

    // MARK: Make

    private func failed(_ reason: String) -> PlainError {
        PlainError(whatHappened: "Couldn\u{2019}t make the Live Photo",
                   whatIsSafe: "The \(LivePhotoPlan.photos(frames.count)) are not changed.",
                   whatToDo: reason,
                   primaryTitle: "Try Again")
    }

    private func make() {
        failure = nil
        guard let choice, let keyIndex = choice.keyIndex,
              LivePhotoPlan.canMake(choice: choice, frameCount: frames.count, busy: busy),
              let source = model.source else { return }
        let frames = self.frames
        let items = frames.compactMap { model.item($0) }
        guard items.count == frames.count else {
            failure = failed("Some photos of this burst could not be found. Close this and open the burst again.")
            return
        }
        let keyItem = items[keyIndex]
        let fps = LivePhotoPlan.frameRate(captureDates: items.map(\.captureDate))
        let albumID: String? = {
            if let photos = source as? PhotosCullSource, case .album(let id, _) = photos.scope { return id }
            return nil
        }()
        busy = true
        progress = nil
        task = Task { @MainActor in
            defer {
                busy = false
                progress = nil
            }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LivePhotos", isDirectory: true)
            var written: LivePhotoFiles?
            do {
                let still: LivePhotoStillSource
                if let asset = keyItem.assetIdentifier {
                    still = .data(try await LivePhotoLibrary.originalData(ofAsset: asset))
                } else if let file = Self.stillFile(keyItem) {
                    still = .file(file)
                } else {
                    throw LivePhotoWriter.WriteError.keyPhotoUnreadable
                }
                let input = LivePhotoInput(frameCount: items.count, keyIndex: keyIndex, fps: fps, still: still) { index, size in
                    try await source.image(for: items[index], maxPixelSize: size, purpose: .display).image
                }
                let files = try await LivePhotoWriter.write(input, to: folder, name: "LIVE_" + String(UUID().uuidString.prefix(8))) { done, total in
                    Task { @MainActor in progress = (done, total) }
                }
                written = files
                let location = LivePhotoLibrary.location(ofImageAt: files.photoURL)
                let result = try await LivePhotoLibrary.add(files, creationDate: keyItem.captureDate, location: location, albumID: albumID)
                let size = LivePhotoPlan.bytes(files.totalBytes)
                let line = result.verified
                    ? "Live Photo saved to Photos (\(size))."
                    : "Added to Photos (\(size)). The app can\u{2019}t check it is a Live Photo without access to read Photos."
                model.appendLog("Make Live Photo: \(items.count) frames at \(fps) fps, key frame \(keyIndex + 1), \(size), \(files.videoCodec == .hevc ? "HEVC" : "H.264")\(result.verified ? ", checked" : ", not checked")")
                CullHaptics.play(.success)
                saved = Saved(frames: frames, key: frames[keyIndex], line: line, verified: result.verified)
            } catch is CancellationError {
                failure = failed("Stopped. Nothing was added to Photos.")
            } catch {
                failure = failed(PlainError.line("Try again.", detail: error.localizedDescription))
                CullHaptics.play(.error)
            }
            // Only the app's own temporary files are removed; the photos were only read.
            if let written {
                try? FileManager.default.removeItem(at: written.photoURL)
                try? FileManager.default.removeItem(at: written.videoURL)
            }
        }
    }
}
