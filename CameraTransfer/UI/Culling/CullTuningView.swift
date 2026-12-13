import SwiftUI

/// Strictness, keepers per burst and burst-gap sensitivity. Changing them re-ranks and regroups from the
/// cached analysis; no file is read again.
struct CullTuningView: View {
    let model: CullSessionModel

    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.cullStrictness) private var strictness = 0.5
    @AppStorage(SettingsKey.cullKeepersPerBurst) private var keepers = 0
    @AppStorage(SettingsKey.cullGapSensitivity) private var gapSensitivity = 0.5

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Slider(value: $strictness, in: 0...1) {
                        Text("Strictness")
                    } minimumValueLabel: {
                        Text("Lenient").font(.caption)
                    } maximumValueLabel: {
                        Text("Strict").font(.caption)
                    }
                    Text(String(format: "Keep frames scoring within %.2f of the best (about %d%% of its sharpness).",
                                CullPreferences.config().keepMargin, keptSharpnessPercent))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Strictness")
                }
                Section {
                    Picker("Best picks per burst", selection: $keepers) {
                        Text("Automatic (1 / 2 / 3)").tag(0)
                        ForEach(1...5, id: \.self) { count in
                            Text("\(count)").tag(count)
                        }
                    }
                } footer: {
                    Text("Automatic: 1 pick for bursts of up to 5 frames, 2 up to 20, 3 beyond. Frames close to the best are suggested as keep candidates on top.")
                }
                Section {
                    Slider(value: $gapSensitivity, in: 0...1) {
                        Text("Burst gap")
                    } minimumValueLabel: {
                        Text("Join").font(.caption)
                    } maximumValueLabel: {
                        Text("Split").font(.caption)
                    }
                    let config = CullPreferences.config()
                    Text(String(format: "A new burst starts after a pause longer than %.2f s, or %.1f × the burst's own frame interval if that is longer.",
                                config.minBurstGap, config.cadenceMultiplier))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Burst grouping")
                }
                Section {
                    Button("Reset to defaults") {
                        strictness = 0.5
                        keepers = 0
                        gapSensitivity = 0.5
                    }
                }
            }
            .navigationTitle("Tuning")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onChange(of: strictness) { _, _ in model.applyTuning() }
            .onChange(of: keepers) { _, _ in model.applyTuning() }
            .onChange(of: gapSensitivity) { _, _ in model.applyTuning() }
        }
    }

    /// Score margin m corresponds to a sharpness ratio of 2^(-2m).
    private var keptSharpnessPercent: Int {
        Int((pow(2, -2 * CullPreferences.config().keepMargin) * 100).rounded())
    }
}

/// Settings > Culling.
struct CullSettingsSection: View {
    @AppStorage(SettingsKey.cullAllowICloudDownload) private var allowICloud = false
    @AppStorage(SettingsKey.cullFavoriteKeepers) private var favoriteKeepers = false
    @AppStorage(SettingsKey.cullWriteRating) private var writeRating = false
    @AppStorage(SettingsKey.cullAllowCardDelete) private var allowCardDelete = false
    @State private var message: String?

    var body: some View {
        Section {
            Toggle("Allow Photos to download iCloud originals when needed", isOn: $allowICloud)
            Toggle("Offer to delete rejects from cards", isOn: $allowCardDelete)
            Toggle("Mark keepers as Favorites when applying in Photos", isOn: $favoriteKeepers)
            if #available(iOS 27, *) {
                Toggle("Give unrated keepers 1 star when applying in Photos", isOn: $writeRating)
            }
            Button("Clear analysis cache (\(ByteCountFormatter.string(fromByteCount: CullAnalysisCache.shared.byteSize, countStyle: .file)))") {
                CullAnalysisCache.shared.clear()
                CullMetadataCache.shared.clear()
                message = "Analysis cache cleared. Frames are analysed again next time."
            }
            Button("Forget all keep / reject decisions", role: .destructive) {
                CullDecisionStore.shared.clearAll()
                message = "All culling decisions were forgotten."
            }
            if let message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Culling")
        } footer: {
            Text("Culling runs entirely on this device with Apple's frameworks; the app itself makes no network connections. With the iCloud option on, Apple's Photos may download an original that is not on this device; with it off, such photos are judged from a smaller local copy or skipped.")
        }
    }
}
