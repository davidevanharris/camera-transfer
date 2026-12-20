import SwiftUI
import Photos

/// Which photo the nearby screen is centred on.
struct NearbyPhotosTarget: Identifiable, Hashable {
    let assetIdentifier: String
    var id: String { assetIdentifier }
}

/// The library around one photo, in time order, with that photo marked and in view. The in-app
/// stand-in for "show in All Photos" (see NearbyPhotos.swift).
struct NearbyPhotosView: View {
    let target: NearbyPhotosTarget
    @Environment(\.dismiss) private var dismiss
    @State private var ids: [String] = []
    @State private var state: LoadState = .loading

    enum LoadState { case loading, ready, missing }

    private let columns = [GridItem(.adaptive(minimum: 100, maximum: 180), spacing: 2)]

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                case .missing:
                    ContentUnavailableView("Not in Photos", systemImage: "photo",
                                           description: Text("This photo is no longer in the Photos library, or has no date."))
                case .ready:
                    grid
                }
            }
            .navigationTitle("Photos Near This One")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .task {
            let identifier = target.assetIdentifier
            let found = await Task.detached(priority: .userInitiated) { NearbyPhotos.identifiers(around: identifier) }.value
            if let found {
                ids = found
                state = .ready
            } else {
                state = .missing
            }
        }
    }

    private var grid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(ids, id: \.self) { id in
                        NearbyPhotoCell(identifier: id, isTarget: id == target.assetIdentifier)
                            .id(id)
                    }
                }
                Text(NearbyPhotosOrder.summary(ids: ids, target: target.assetIdentifier))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding()
            }
            .onAppear { proxy.scrollTo(target.assetIdentifier, anchor: .center) }
        }
    }
}

private struct NearbyPhotoCell: View {
    let identifier: String
    let isTarget: Bool
    @State private var image: UIImage?
    @State private var isVideo = false

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                if isVideo {
                    Image(systemName: "video.fill").font(.caption).foregroundStyle(.white).shadow(radius: 2).padding(4)
                }
            }
            .overlay {
                if isTarget {
                    Rectangle().strokeBorder(Color.accentColor, lineWidth: 4)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(isTarget ? "This photo" : (isVideo ? "Video" : "Photo"))
            .accessibilityAddTraits(isTarget ? [.isImage, .isSelected] : .isImage)
            .task(id: identifier) {
                guard image == nil,
                      let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else { return }
                isVideo = asset.mediaType == .video
                let result = await PhotosImageRequest.request(asset, targetSize: CGSize(width: 360, height: 360),
                                                              deliveryMode: .opportunisticSingle, network: false)
                if let cg = result.image { image = UIImage(cgImage: cg) }
            }
    }
}

extension View {
    /// The nearby-photos screen as a sheet.
    func cullNearbyPhotos(_ target: Binding<NearbyPhotosTarget?>) -> some View {
        sheet(item: target) { NearbyPhotosView(target: $0) }
    }
}
