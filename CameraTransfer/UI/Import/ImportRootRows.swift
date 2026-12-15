import SwiftUI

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
    let status: OperationStatus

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
