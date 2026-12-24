import SwiftUI

/// "Keep Exactly…" from the burst list's More menu: type a number and the app keeps that many photos across every
/// burst, spread over species and days, and sets the rest aside. Shows what it will do before it does it; one
/// step the shell's Undo takes back. Never sets aside a photo you kept or favorited.
struct CullKeepExactlyView: View {
    let model: CullSessionModel

    @Environment(\.dismiss) private var dismiss
    @State private var count = 0
    @State private var candidates: [CullKeepExactly.Candidate] = []
    @State private var loaded = false
    @FocusState private var fieldFocused: Bool

    private var plan: CullKeepExactly.Plan { CullKeepExactly.plan(candidates, target: count) }

    var body: some View {
        let plan = plan
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Photos to keep")
                        Spacer(minLength: Spacing.s)
                        TextField("Number", value: $count, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .focused($fieldFocused)
                            .frame(minWidth: 60, minHeight: 44)
                            .accessibilityLabel("Photos to keep")
                    }
                    Stepper("Change by 1", value: $count, in: 0...max(0, candidates.count))
                        .labelsHidden()
                        .frame(minHeight: 44)
                        .accessibilityLabel("Photos to keep")
                        .accessibilityValue("\(count)")
                } footer: {
                    Text("Keeps the best photo of each species first, then each species on other days, then one from each burst, then the next best. Photos you kept or favorited stay kept and count toward the number.")
                }
                Section {
                    Text(CullKeepExactlyWording.preview(plan))
                        .font(.body.weight(.semibold))
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(CullKeepExactlyWording.notes(plan), id: \.self) { note in
                        Text(note)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if model.isRunning {
                        Label("Still analyzing: the choice may change.", systemImage: "hourglass")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Preview")
                } footer: {
                    Text("Set-aside photos are marked Reject; Finish decides what happens to them. Undo takes it all back.")
                }
            }
            .navigationTitle(CullKeepExactlyWording.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(CullKeepExactlyWording.applyTitle(plan)) {
                        fieldFocused = false
                        if model.applyKeepExactly(count) { CullHaptics.burstDone() }
                        dismiss()
                    }
                    .disabled(!loaded || plan.changes.isEmpty)
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            candidates = model.keepExactlyCandidates()
            let kept = candidates.filter { $0.isProtected }.count
            // Start from what is kept now, or a tenth of the photos when nothing is.
            count = kept > 0 ? kept : min(candidates.count, max(1, candidates.count / 10))
            loaded = true
        }
        .onChange(of: count) { _, value in
            if value < 0 { count = 0 }
        }
    }
}
