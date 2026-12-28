import SwiftUI
import Photos
import AVFoundation

/// Where the Story entries lead; presented from the screen's root (`storyCovers`), not from a list section.
enum StoryEntryDestination: String, Identifiable {
    case story, search
    var id: String { rawValue }
}

/// "Make a Story Edit" and "Search Videos" on the Best of the Day page of the Cull tab. The screen that holds
/// the list owns `destination` and presents it with `.storyCovers($destination)` on its root.
struct StoryEditEntrySection: View {
    @Binding var destination: StoryEntryDestination?

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Label("Story Edit", systemImage: "film.stack")
                    .font(.headline)
                Text("Strings the best parts of your videos into one short edit, using what is said in them. Then say what to change.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button {
                    destination = .story
                } label: {
                    Text("Make a Story Edit\u{2026}")
                        .frame(maxWidth: .infinity, minHeight: HitTarget.minimum)
                }
                .buttonStyle(.bordered)
                .padding(.top, Spacing.xs)
            }
            .padding(.vertical, Spacing.xs)
            Button {
                destination = .search
            } label: {
                Label("Search Videos", systemImage: "magnifyingglass")
                    .frame(minHeight: HitTarget.minimum)
            }
        } footer: {
            Text("Runs entirely on this device. Nothing is uploaded.")
        }
    }
}

extension View {
    /// Presents the Story screens from this view, which must be the screen's root and not a row.
    func storyCovers(_ destination: Binding<StoryEntryDestination?>) -> some View {
        fullScreenCover(item: destination) { which in
            switch which {
            case .story: StoryHomeView(onClose: { destination.wrappedValue = nil })
            case .search: StorySearchView(onClose: { destination.wrappedValue = nil })
            }
        }
    }
}

/// The honest first-run explanation.
struct StoryIntroView: View {
    var onContinue: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 44))
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    Text("Story Edit")
                        .font(.largeTitle.bold())
                    point("lock.shield", "Everything runs on this device",
                          "Speech is transcribed by iOS on this \(DeviceWords.word). The story is chosen by Apple Intelligence on the device when it is available, otherwise by the app\u{2019}s own rules. Your videos and their words are not uploaded.")
                    point("waveform", "Transcripts stay here",
                          "What is said in your videos is kept as text in this app only, so the next edit is faster. You can delete the transcripts at any time.")
                    point("doc.on.doc", "Your original files are not changed",
                          "A saved edit is a new video in Photos, in the album \u{201C}Story Edits\u{201D}. Your original video files are not changed.")
                    point("gauge.with.dots.needle.33percent", "Quality depends on this device",
                          "Transcription needs the language installed for on-device dictation, and a newer \(DeviceWords.word) listens faster. Without Apple Intelligence, the built-in rules still make a good first edit.")
                }
                .padding(Spacing.xl)
            }
            // On the bar's solid backing: with no backing the text scrolled visibly under the button (and in
            // landscape the button covered a third of the short screen with text showing round it).
            .bottomActionBar(scrollsAtLargeText: false) {
                Button("Continue", action: onContinue)
                    .buttonStyle(StoryButtonStyle(primary: true))
            }
        }
    }

    private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

/// Small video thumbnails, never from the network.
enum StoryThumbnail {
    static func image(for item: BestVideoItem, side: CGFloat = 160) async -> UIImage? {
        if let identifier = item.assetIdentifier {
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else { return nil }
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = false
            options.deliveryMode = .fastFormat
            options.resizeMode = .fast
            let scale = await MainActor.run { UIScreen.main.scale }
            let size = CGSize(width: side * scale, height: side * scale)
            return await withCheckedContinuation { continuation in
                var resumed = false
                PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: options) { image, _ in
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(returning: image)
                }
            }
        }
        guard let url = item.url else { return nil }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: side * 2, height: side * 2)
        guard let image = try? await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image else { return nil }
        return UIImage(cgImage: image)
    }
}

struct StoryThumbnailView: View {
    let item: BestVideoItem
    var side: CGFloat = 56
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Rectangle().fill(Color.secondary.opacity(0.15))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "video").foregroundStyle(.secondary)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .task(id: item.id) { image = await StoryThumbnail.image(for: item, side: side) }
        .accessibilityHidden(true)
    }
}
