import SwiftUI

/// "How many" in a Wildlife Log entry: a stepper for the individuals the person counted. Saved at once with the
/// entry's other confirmations (Done and the kind buttons read the saved note, so the count is kept).
struct WildlifeCountSection: View {
    let model: WildlifeLogModel
    let entry: WildlifeEntry

    private var count: Int? { WildlifeCount.clamped(model.notes[entry.id]?.count) }

    var body: some View {
        Section {
            Stepper {
                HStack {
                    Text("How Many")
                    Spacer()
                    Text(WildlifeCount.label(count))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            } onIncrement: {
                set(WildlifeCount.increased(count))
            } onDecrement: {
                set(WildlifeCount.decreased(count))
            }
            .frame(minHeight: HitTarget.minimum)
            .accessibilityIdentifier("wildlife.count")
        } footer: {
            Text("Used when you export sightings. Not counted goes to eBird as X (present).")
        }
    }

    private func set(_ value: Int?) {
        var note = model.notes[entry.id] ?? WildlifeNote()
        guard note.count != value else { return }
        note.count = value
        model.set(note, for: entry)
    }
}
