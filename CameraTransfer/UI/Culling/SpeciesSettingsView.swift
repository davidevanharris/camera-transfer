import SwiftUI

/// Tuning > Animals and plants: the switch (on by default when the model is in the build and the device has enough
/// memory, see `SpeciesSettings.isOnByDefault`; turning it on or off is the person's choice from then on), the model's
/// licence and credit and the benchmark. The experimental burst helpers have a stored setting
/// (`SpeciesSettings.experimentalKey`, off) but are not wired to the ranker, so no switch is shown for them yet.
/// Everything runs on this device.
struct SpeciesSettingsView: View {
    @AppStorage(SpeciesSettings.enabledKey) private var stored: Bool?
    private var enabled: Binding<Bool> {
        Binding(get: { stored ?? SpeciesSettings.isEnabled() }, set: { stored = $0 })
    }
    @State private var benchmark: SpeciesBenchmarkResult?
    @State private var running = false
    @AppStorage(DiagnosticsSetting.key) private var diagnostics = false

    private var modelPresent: Bool { SpeciesIdentifier.shared.isAvailable }

    var body: some View {
        Form {
            Section {
                Toggle("Identify animals and plants (on this device)", isOn: enabled)
                    .accessibilityIdentifier("species.toggle")
                if !modelPresent {
                    Text(SpeciesSettings.modelMissingLine)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("species.missing")
                }
            } footer: {
                Text("After a burst of an animal or a plant is analyzed, its best one or two photos are identified and the result is shared by the whole burst. The Wildlife Log and Cull show the species. \(SpeciesSettings.footnote) Nothing leaves this device.")
            }
            Section(header: Text("Model").sectionLabel()) {
                NavigationLink("License and Credit") { SpeciesLicenceView() }
            }
            if diagnostics {
                Section {
                    Button(running ? "Running\u{2026}" : "Run Benchmark") { runBenchmark() }
                        .disabled(running || !modelPresent)
                    if let benchmark {
                        ForEach(Array(benchmark.lines.enumerated()), id: \.offset) { entry in
                            Text(entry.element).font(.footnote.monospaced())
                        }
                    }
                } header: {
                    Text("Benchmark").sectionLabel()
                } footer: {
                    Text("Times 20 generated images with the species model on this device: load time, compute units, median and 95th percentile, memory and heat. No photo is read; nothing is stored.")
                }
            }
        }
        .navigationTitle("Animals and Plants")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func runBenchmark() {
        running = true
        Task {
            // On the species queue like every model call; the model is let go afterwards.
            let result = await SpeciesIdentifier.shared.run { SpeciesBenchmark.run() }
            SpeciesIdentifier.shared.unloadInBackground()
            benchmark = result
            running = false
        }
    }
}

/// The model's MIT licence text and who to credit.
struct SpeciesLicenceView: View {
    private var licence: String {
        Bundle.main.url(forResource: "LICENSE-BioCLIP2-MIT", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "MIT licence (the text file is missing from this build)."
    }

    var body: some View {
        List {
            Section {
                Text("BioCLIP 2 (Gu et al., 2025), Imageomics Institute. MIT licence. Names and the taxonomy used to match them come from TreeOfLife-200M (CC0 1.0), whose common names were taken from the GBIF Backbone Taxonomy (CC BY 4.0).")
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Credit").sectionLabel()
            }
            Section(header: Text("MIT licence").sectionLabel()) {
                Text(licence).font(.footnote).textSelection(.enabled)
            }
        }
        .navigationTitle("License and Credit")
        .navigationBarTitleDisplayMode(.inline)
    }
}
