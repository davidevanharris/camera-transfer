import SwiftUI

// Charts and lists for Library Analysis, drawn with plain shapes in the Instrument look (amber bars on
// graphite, monospaced figures). Each chart is one accessibility element that reads its values in words.

/// A card: section label, one plain sentence, then the content.
struct LACard<Content: View>: View {
    let label: String
    var sentence: String?
    var note: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(label).sectionLabel()
            if let sentence {
                Text(sentence)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            content
            if let note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.l)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}

/// Vertical bars with a label under each (focal lengths, hours, years).
struct LABarChart: View {
    struct Bar: Identifiable {
        var id: String
        var label: String
        var value: Int
        /// Read by VoiceOver ("50 mm: 1,204 photos").
        var spoken: String
    }

    let bars: [Bar]
    var height: CGFloat = 120
    var accessibilityTitle: String
    /// Show every nth label (hours have 24 bars).
    var labelEvery = 1
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let top = max(1, bars.map(\.value).max() ?? 1)
        VStack(spacing: Spacing.xs) {
            HStack(alignment: .bottom, spacing: bars.count > 12 ? 2 : Spacing.xs) {
                ForEach(bars) { bar in
                    VStack(spacing: Spacing.xxs) {
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(bar.value > 0 ? Color.dsAccent : Color.dsFill)
                            .frame(height: max(2, height * CGFloat(bar.value) / CGFloat(top)))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: height)
            if !typeSize.isAccessibilitySize {
                HStack(alignment: .top, spacing: bars.count > 12 ? 2 : Spacing.xs) {
                    ForEach(Array(bars.enumerated()), id: \.element.id) { index, bar in
                        Text(index % max(1, labelEvery) == 0 ? bar.label : " ")
                            .font(.dsReadout(.caption))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity)
                    }
                }
            } else {
                // At accessibility sizes the labels would not fit under the bars: the extremes only.
                HStack {
                    Text(bars.first?.label ?? "").readout(.caption)
                    Spacer()
                    Text(bars.last?.label ?? "").readout(.caption)
                }
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(bars.filter { $0.value > 0 }.map(\.spoken).joined(separator: ", "))
    }
}

/// A ranked list: name, share bar, count and percent.
struct LARankedList: View {
    let items: [LARankedItem]
    var emptyText = "Nothing to show yet."
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if items.isEmpty {
            Text(emptyText).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: Spacing.m) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    row(item, rank: index + 1)
                }
            }
        }
    }

    private func row(_ item: LARankedItem, rank: Int) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xxs))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Spacing.s))
            layout {
                Text(item.isUnknown ? "\u{2013}" : "\(rank)")
                    .readout(.caption)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 18, alignment: .leading)
                Text(item.name)
                    .font(.body)
                    .foregroundStyle(item.isUnknown ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                if !typeSize.isAccessibilitySize { Spacer(minLength: Spacing.s) }
                Text("\(LAStatsWording.grouped(item.count)) \u{00B7} \(LAStatsWording.percent(item.share))")
                    .readout(.caption)
                    .foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.dsInset)
                    Capsule().fill(item.isUnknown ? Color.dsSecondaryLabel : Color.dsAccent)
                        .frame(width: max(2, proxy.size.width * CGFloat(min(1, max(0, item.share)))))
                }
            }
            .frame(height: 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.isUnknown ? item.name : "\(rank). \(item.name)")
        .accessibilityValue("\(LAStatsWording.grouped(item.count)) photos, \(LAStatsWording.percent(item.share))")
    }
}

/// A plain list of facts ("2024 · 12,340 photos · OM-1").
struct LAFactList: View {
    struct Line: Identifiable {
        var id: String
        var title: String
        var value: String
    }

    let lines: [Line]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(lines) { line in
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(line.title).readout(.body)
                        Spacer(minLength: Spacing.s)
                        Text(line.value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                    }
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(line.title).readout(.body)
                        Text(line.value).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

extension LAModeStats {
    /// The focal length bars.
    var focalBars: [LABarChart.Bar] {
        LAFocalBucket.allCases.map { bucket in
            let value = focalBuckets[bucket.rawValue]
            return LABarChart.Bar(id: "\(bucket.rawValue)", label: bucket.label, value: value,
                                  spoken: "\(bucket.words): \(LAStatsWording.grouped(value))")
        }
    }
}

extension LAStats {
    var hourBars: [LABarChart.Bar] {
        hours.enumerated().map { hour, value in
            LABarChart.Bar(id: "h\(hour)", label: "\(hour)", value: value,
                           spoken: "\(LAStatsWording.hourText(hour)): \(LAStatsWording.grouped(value))")
        }
    }

    var yearBars: [LABarChart.Bar] {
        years.filter { $0.year > 0 }.reversed().suffix(12).map { line in
            LABarChart.Bar(id: "y\(line.year)", label: "\u{2019}" + String(String(line.year).suffix(2)), value: line.photos,
                           spoken: "\(line.year): \(LAStatsWording.grouped(line.photos))")
        }
    }
}
