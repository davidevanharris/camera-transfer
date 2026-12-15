import SwiftUI
import Photos

/// An In Progress row: name, then the status (icon, word) and the count.
struct ImportProgressRow: View {
    let row: ImportInProgressRow

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: "sdcard")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(row.name).font(.body).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Spacing.xs) {
                    ImportStatusIcon(status: row.status)
                    Text(row.word).fontWeight(.semibold)
                    Text("\u{00B7} \(row.detail)").foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.subheadline)
                if !row.canOpen {
                    Text("Connect the card to open it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }
}

/// A Recent Imports row: name, "732 photos", the status word trailing.
struct ImportRecentRow: View {
    let entry: ImportHistoryEntry

    var body: some View {
        let status = ImportRecentWording.status(entry)
        HStack(spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(entry.sourceName).font(.body).foregroundStyle(.primary)
                Text(ImportCountWording.photos(entry.imported) + " added")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: Spacing.s)
            HStack(spacing: Spacing.xs) {
                ImportStatusIcon(status: status)
                Text(status.defaultWord).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: HitTarget.minimum)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The status icon in its colour (a small progress indicator for preparing and running).
struct ImportStatusIcon: View {
    let status: ImportOperationStatus

    var body: some View {
        Group {
            if let symbol = status.symbol {
                Image(systemName: symbol).foregroundStyle(ImportStatusStyle.color(status.tint))
            } else {
                Image(systemName: "circle.dotted.circle").foregroundStyle(ImportStatusStyle.color(status.tint))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Today's newest imported photos, full bleed, "+N" on the last (spec 2.1). Read from Photos only
/// with Full library access; otherwise not shown.
struct ImportRecentStrip: View {
    let identifiers: [String]
    /// Photos added today in all (for "+N").
    let addedToday: Int

    var body: some View {
        let shown = Array(identifiers.prefix(5))
        let more = max(0, addedToday - shown.count)
        HStack(spacing: 2) {
            ForEach(Array(shown.enumerated()), id: \.element) { index, identifier in
                ImportAssetThumb(identifier: identifier)
                    .overlay {
                        if index == shown.count - 1, more > 0 {
                            ZStack {
                                Color.black.opacity(0.35)
                                Text("+\(more.formatted())").font(.headline).monospacedDigit().foregroundStyle(.white)
                            }
                        }
                    }
            }
        }
        .frame(height: 70)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Photos imported today")
    }
}

struct ImportAssetThumb: View {
    let identifier: String
    @State private var image: UIImage?

    var body: some View {
        Color.dsFill
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .frame(maxWidth: .infinity)
            .clipped()
            .task(id: identifier) { image = await ImportAssetThumb.load(identifier) }
    }

    static func load(_ identifier: String) async -> UIImage? {
        guard PhotoAccess.hasFullLibrary(),
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = false
        return await withCheckedContinuation { continuation in
            var resumed = false
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 240, height: 240),
                                                  contentMode: .aspectFill, options: options) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                guard !resumed, !degraded || image == nil else { return }
                resumed = true
                continuation.resume(returning: image)
            }
        }
    }
}
