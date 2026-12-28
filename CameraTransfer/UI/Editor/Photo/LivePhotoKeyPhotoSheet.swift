import SwiftUI
import UIKit

/// "Change Key Photo" for a Live Photo in Photos: scrub its video, pick a moment, confirm. Uses Photos'
/// own Live Photo editing, so the item stays a Live Photo, Photos keeps the original, and Revert in
/// Photos undoes it. The new key photo has the video's pixels (the sheet says how many).
struct LivePhotoKeyPhotoSheet: View {
    let assetID: String
    /// Called after the key photo was changed (the editor's open copy is then out of date).
    var onChanged: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var item: LivePhotoLibrary.LiveItem?
    @State private var loadError: String?
    @State private var seconds = 0.0
    @State private var preview: UIImage?
    @State private var strip: [UIImage] = []
    @State private var confirm = false
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                if let item {
                    Section {
                        ZStack {
                            Color.black
                            if let preview { Image(uiImage: preview).resizable().scaledToFit() } else { ProgressView().tint(.white) }
                        }
                        .frame(height: 300)
                        .listRowInsets(EdgeInsets())
                        .accessibilityElement()
                        .accessibilityLabel("New key photo at \(String(format: "%.1f", seconds)) seconds")
                        if !strip.isEmpty {
                            HStack(spacing: 0) {
                                ForEach(Array(strip.enumerated()), id: \.offset) { _, image in
                                    Image(uiImage: image).resizable().scaledToFill()
                                        .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36).clipped()
                                }
                            }
                            .accessibilityHidden(true)
                        }
                        Slider(value: $seconds, in: 0...max(0.01, item.duration))
                            .accessibilityLabel("Moment")
                            .accessibilityValue("\(String(format: "%.1f", seconds)) of \(String(format: "%.1f", item.duration)) seconds")
                    } footer: {
                        Text(LivePhotoPlan.videoFrameNote(video: item.videoSize, original: item.stillSize))
                    }
                    Section {
                        Button {
                            confirm = true
                        } label: {
                            HStack {
                                if busy { ProgressView() }
                                Text(busy ? "Changing\u{2026}" : LivePhotoPlan.changeKeyTitle + "\u{2026}").font(.headline)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(Color.dsOnAccent)
                        .disabled(busy)
                        if let failure {
                            Text(failure).font(.footnote).foregroundStyle(.red)
                        }
                    } footer: {
                        Text(LivePhotoPlan.changeKeyMessage)
                    }
                } else if let loadError {
                    Section { Text(loadError) }
                } else {
                    Section { ProgressView("Opening\u{2026}").frame(maxWidth: .infinity) }
                }
            }
            .navigationTitle(LivePhotoPlan.changeKeyTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Not while changing: closing would delete the video the change still reads.
                ToolbarItem(placement: .topBarTrailing) { CloseButton { dismiss() }.disabled(busy) }
            }
            .interactiveDismissDisabled(busy)
            .confirmationDialog("Change the key photo?", isPresented: $confirm, titleVisibility: .visible) {
                Button(LivePhotoPlan.changeKeyTitle) { change() }
                Button("Cancel", role: .cancel) {}
            } message: {
                if let item {
                    Text(LivePhotoPlan.changeKeyMessage + " " + LivePhotoPlan.videoFrameNote(video: item.videoSize, original: item.stillSize))
                }
            }
            .task { await open() }
            .task(id: Int(saturating: seconds * 20)) { await loadPreview() }
            .onDisappear {
                if let url = item?.videoURL { try? FileManager.default.removeItem(at: url) }
            }
        }
    }

    private func open() async {
        do {
            let opened = try await LivePhotoLibrary.open(assetID)
            seconds = opened.photoTime ?? opened.duration / 2
            item = opened
            var images: [UIImage] = []
            let count = 10
            for index in 0..<count {
                let time = opened.duration * (Double(index) + 0.5) / Double(count)
                if let frame = try? await LivePhotoLibrary.frame(of: opened.videoURL, at: time, maxPixelSize: 120) {
                    images.append(UIImage(cgImage: frame))
                }
            }
            strip = images
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func loadPreview() async {
        guard let item else { return }
        try? await Task.sleep(nanoseconds: 80_000_000)
        guard !Task.isCancelled else { return }
        if let frame = try? await LivePhotoLibrary.frame(of: item.videoURL, at: seconds, maxPixelSize: 1200) {
            preview = UIImage(cgImage: frame)
        }
    }

    private func change() {
        guard let item, !busy else { return }
        busy = true
        failure = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                try await LivePhotoLibrary.changeKeyPhoto(item.asset, to: seconds, videoURL: item.videoURL)
                onChanged()
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
