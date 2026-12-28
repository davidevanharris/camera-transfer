import SwiftUI

/// The outing recap under a finished Cull or import: reads Learn's counts off the main thread and shows the
/// compact card only when `LearnOutingRecap` has something honest to say; otherwise it takes no space.
/// "Open Learn" is handed to the screen (`openLearn`), which presents Learn from its root.
struct LearnOutingRecapSlot: View {
    /// When the photos just culled or imported were taken.
    let captureDates: [Date]
    /// A card of its own on this surface (a screen); nil inside a list row, which is the card already.
    var surface: Color?
    /// Space above the card, only when there is one.
    var spacingAbove: CGFloat = 0
    let openLearn: () -> Void
    @State private var card: LearnOutingRecap.Card?

    var body: some View {
        Group {
            if let card {
                let content = LearnOutingRecapCard(card: card, openLearn: openLearn) {
                    LearnOutingRecapDismissals().dismiss(card.dayKey)
                    withAnimation { self.card = nil }
                }
                Group {
                    if let surface {
                        content
                            .padding(Spacing.l)
                            .background(surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                            .padding(.horizontal, Spacing.screen)
                    } else {
                        content
                    }
                }
                .padding(.top, spacingAbove)
            } else {
                // Takes no space; it is here so the recap is looked up.
                Color.clear.frame(height: 0).accessibilityHidden(true)
            }
        }
        .task(id: captureDates.count) {
            if SampleMode.isActive {
                // Screenshot mode: Learn's made-up profile, its latest day as the outing.
                let profile = LearnSamples.sampleProfile()
                let latest = profile.cameras.flatMap { ($0.days ?? [:]).keys }.max().flatMap(LearnTimeline.date(ofKey:))
                card = LearnOutingRecap.card(profile: profile, learnInUse: true, captureDates: latest.map { [$0] } ?? [])
                return
            }
            let dates = captureDates
            card = await Task.detached(priority: .utility) { Self.load(dates) }.value
        }
    }

    nonisolated private static func load(_ dates: [Date]) -> LearnOutingRecap.Card? {
        let state = LearnStore.shared.load()
        return LearnOutingRecap.card(profile: state.photos.merged(with: state.files), learnInUse: state.lastScan != nil,
                                     captureDates: dates, dismissed: LearnOutingRecapDismissals().days)
    }
}

/// Up to three numbers that beat your usual, one thing to try next time, and a way into Learn.
struct LearnOutingRecapCard: View {
    let card: LearnOutingRecap.Card
    let openLearn: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Label {
                    // Wraps instead of "Your…" at the largest text sizes.
                    Text(card.title).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "graduationcap").foregroundStyle(Color.accentColor)
                }
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        // The label colour itself: `.secondary` inside a button is a faded accent (a dim
                        // blue that was hard to see on the dark card).
                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .padding(.vertical, -Spacing.m)
                .accessibilityLabel(LearnOutingRecapWording.dismiss)
            }
            Text(card.fromLine).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(card.wentWell, id: \.self) { line in
                Label {
                    Text(line).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                .accessibilityElement(children: .combine)
            }
            if let tryNext = card.tryNext {
                Label {
                    Text(tryNext).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "arrow.forward.circle").foregroundStyle(Color.accentColor)
                }
                .accessibilityElement(children: .combine)
            }
            Button(LearnOutingRecapWording.openLearn, action: openLearn)
                .buttonStyle(.borderless)
                .font(.subheadline.weight(.semibold))
                .padding(.top, Spacing.xs)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
