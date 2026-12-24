import SwiftUI

/// Content Credentials and Apple Reference Image of one file, read on this device. Shows the logic's
/// own wording, including what was and was not checked; it never calls anything "verified".
struct ProvenanceFileSection: View {
    let url: URL
    @State private var reports: [any ProvenanceReport]?

    var body: some View {
        Section {
            if let reports {
                if reports.isEmpty {
                    Text("No Content Credentials or Apple Reference Image in this file.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(Array(reports.enumerated()), id: \.offset) { _, report in
                        ProvenanceSummaryRow(summary: report.summary)
                    }
                }
            } else {
                HStack(spacing: Spacing.s) {
                    ProgressView()
                    Text("Reading\u{2026}").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Provenance").sectionLabel()
        }
        .task(id: url) {
            reports = nil
            let target = url
            reports = await ProvenanceInspector.reports(forFileAt: target)
        }
    }
}

struct ProvenanceSummaryRow: View {
    let summary: ProvenanceSummary

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Label {
                Text(summary.title).font(.subheadline.weight(.semibold))
            } icon: {
                Image(systemName: symbol).foregroundStyle(color)
            }
            Text(summary.headline)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(summary.details.prefix(4).enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(summary.verification)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch summary.tone {
        case .neutral: return summary.kind == .appleReferenceImage ? "camera.aperture" : "info.circle"
        case .attention: return "exclamationmark.circle"
        case .problem: return "exclamationmark.triangle"
        }
    }

    private var color: Color {
        switch summary.tone {
        case .neutral: return .secondary
        case .attention: return StatusTone.warning.color
        case .problem: return StatusTone.danger.color
        }
    }
}
