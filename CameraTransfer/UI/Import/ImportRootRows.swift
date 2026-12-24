import SwiftUI
import Photos

/// An In Progress row: name, then the status (icon, word) and the count.
struct ImportProgressRow: View {
    let row: ImportInProgressRow
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Increased on the selected (blue) sidebar row: grey, accent and amber would be unreadable there.
    @Environment(\.backgroundProminence) private var prominence

    private var onSelection: Bool { prominence == .increased }
    private var secondary: AnyShapeStyle {
        onSelection ? AnyShapeStyle(Color.white.opacity(0.85)) : AnyShapeStyle(.secondary)
    }

    var body: some View {
        HStack(spacing: Spacing.m) {
            // At accessibility sizes the icon steps aside so the name keeps the width.
            if !typeSize.isAccessibilitySize {
                Image(systemName: "sdcard")
                    .font(.title3)
                    .foregroundStyle(onSelection ? Color.white : Color.accentColor)
                    .frame(width: 32)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(row.name).font(.body).fixedSize(horizontal: false, vertical: true)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : nil)
                    .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.6 : 1)
                // At accessibility sizes the status goes under the name, the count under the status.
                // On one line when it fits; otherwise the count goes under the status (never wrapped
                // beside it).
                let status = HStack(spacing: Spacing.xs) {
                    ImportStatusIcon(status: row.status)
                    Text(row.word).fontWeight(.semibold)
                }
                Group {
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            status
                            Text(row.detail).foregroundStyle(secondary).monospaced()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: Spacing.xs) {
                                status
                                Text("\u{00B7} \(row.detail)").foregroundStyle(secondary).monospaced().lineLimit(1)
                            }
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                status
                                Text(row.detail).foregroundStyle(secondary).monospaced()
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .font(.subheadline)
                if let warning = row.cardWarning {
                    // Not a Label: in a list row its icon moved to the row's icon column, off the text's line.
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(onSelection ? Color.white : Color.dsWarning)
                            .accessibilityHidden(true)
                        Text(warning).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.footnote)
                }
                if !row.canOpen {
                    Text("Connect the card to open it.")
                        .font(.footnote)
                        .foregroundStyle(secondary)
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
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let status = StatusWording.kind(for: entry)
        // From the owner's text size up the status goes under the name: beside it, it left the count too narrow
        // and "1,468 photos added" wrapped as "1,468 photos / added".
        let large = typeSize.isAccessibilitySize || typeSize >= .xLarge
        HStack(spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(entry.sourceName).font(.body).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(large ? 3 : nil)
                    .minimumScaleFactor(large ? 0.6 : 1)
                Text(ImportCountWording.photos(entry.imported) + " added")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospaced()
                    .fixedSize(horizontal: false, vertical: true)
                // What to do, in words, when the row's status asks for the person.
                if let step = ImportRecentWording.nextStep(remaining: entry.remaining, notImported: entry.notImported,
                                                           needsPerson: status == .needsYou) {
                    Text(step)
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // At accessibility sizes the status goes under the name instead of squeezing it.
                if large {
                    HStack(spacing: Spacing.xs) {
                        ImportStatusIcon(status: status)
                        Text(status.word).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    }
                }
            }
            .layoutPriority(1)
            Spacer(minLength: Spacing.s)
            if !large {
                HStack(spacing: Spacing.xs) {
                    ImportStatusIcon(status: status)
                    Text(status.word).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .fixedSize()
            }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: HitTarget.minimum)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The status icon in its colour (the shell's symbols and colours).
struct ImportStatusIcon: View {
    let status: StatusKind
    /// White on a selected list row, where the status colour would be unreadable.
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        Image(systemName: status.symbol)
            .foregroundStyle(prominence == .increased ? Color.white : StatusStyle.color(status))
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
                                Color.black.opacity(0.55)
                                Text("+\(more.formatted())").font(.headline).monospaced().foregroundStyle(.white)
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

/// The one line under a Recent Imports row that says what "Needs You" is asking for.
extension ImportRecentWording {
    static func nextStep(remaining: Int, notImported: Int, needsPerson: Bool) -> String? {
        guard needsPerson else { return nil }
        if remaining > 0 {
            let rest = remaining == 1 ? "the last 1" : "the other \(remaining.formatted())"
            return "Reconnect the card, then tap here to import \(rest)."
        }
        if notImported > 0 {
            return notImported == 1 ? "1 item didn\u{2019}t import. Tap to see why." : "\(notImported.formatted()) items didn\u{2019}t import. Tap to see why."
        }
        return "Tap to see what is needed."
    }
}
