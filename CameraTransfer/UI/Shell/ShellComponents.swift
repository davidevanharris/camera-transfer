import SwiftUI

/// A problem in plain language: what happened, what is safe, what to do, one primary button.
struct PlainErrorCard: View {
    let error: PlainError
    var primary: (() -> Void)?
    var onDismiss: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                StatusLabel(kind: .needsYou, text: error.whatHappened, font: .subheadline.weight(.semibold))
                Spacer(minLength: 0)
                if let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, -Spacing.m)
                    .padding(.trailing, -Spacing.m)
                    .accessibilityLabel("Dismiss")
                }
            }
            Label(error.whatIsSafe, systemImage: "checkmark.shield")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Label(error.whatToDo, systemImage: "arrow.right.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let title = error.primaryTitle, let primary {
                Button(title, action: primary)
                    .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
                    .padding(.top, Spacing.xs)
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.dsDanger.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.card - 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.card - 4, style: .continuous)
            .strokeBorder(Color.dsDanger.opacity(0.3), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

/// "Estimating…" until the rate settles, then one figure.
struct TimeEstimateText: View {
    let estimate: TimeEstimate

    var body: some View {
        Text(estimate.text)
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
            .contentTransition(.identity)
    }
}

/// The "What's new" card after an update: what changed, and what is not yet checked on real hardware.
struct WhatsNewSheet: View {
    let entry: WhatsNewEntry
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(entry.title).font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .listRowBackground(Color.clear)
                }
                Section("What changed") {
                    ForEach(entry.changes, id: \.self) { line in
                        Label(line, systemImage: "checkmark.circle.fill")
                            .symbolRenderingMode(.multicolor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !entry.unverified.isEmpty {
                    Section {
                        ForEach(entry.unverified, id: \.self) { line in
                            Label {
                                Text(line).fixedSize(horizontal: false, vertical: true)
                            } icon: {
                                Image(systemName: StatusKind.paused.symbol).foregroundStyle(StatusStyle.color(.paused))
                            }
                        }
                    } header: {
                        Text("Not yet checked on real hardware")
                    }
                }
            }
            .navigationTitle("What's New in \(entry.version)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
