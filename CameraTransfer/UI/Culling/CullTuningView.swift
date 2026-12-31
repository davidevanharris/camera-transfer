import SwiftUI

/// Strictness, keepers per burst and burst-gap sensitivity. Changing them re-ranks and regroups from the
/// cached analysis; no file is read again.
/// The one Cull settings page: Cull's "Cull Settings…" sheet (with a session) and Settings › Cull Settings
/// (no session) both show it. Tuning first, then iCloud, ratings, the cache and overnight analysis.
struct CullTuningView: View {
    /// The open session to re-rank when tuning changes; nil from Settings (the next session reads the settings).
    let model: CullSessionModel?
    var presentation: CullSettingsPresentation = .sheet

    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.cullStrictness) private var strictness = 0.5
    @AppStorage(SettingsKey.cullKeepersPerBurst) private var keepers = 0
    @AppStorage(SettingsKey.cullGapSensitivity) private var gapSensitivity = 0.5
    @AppStorage(SettingsKey.cullNoSubjectPenalty) private var noSubjectPenalty = true
    @AppStorage(SettingsKey.cullHeadLock) private var headLock = false
    @AppStorage(SettingsKey.cullShowSingles) private var showSingles = false
    @AppStorage(SettingsKey.cullStackOption) private var stackOption = FocusStackOption.keepAll.rawValue
    @AppStorage(SettingsKey.cullExperimentalComposite) private var experimentalComposite = false
    @AppStorage(SettingsKey.cullWingBlurIntentional) private var wingBlurIntentional = true
    @AppStorage(SettingsKey.cullStrictSharpness) private var strictSharpness = false
    @AppStorage(SettingsKey.cullSimilarWindow) private var similarWindow = 60.0
    @AppStorage(SettingsKey.cullSimilarThreshold) private var similarThreshold = 0.3
    @AppStorage(ResponsivenessSetting.key) private var showResponsiveness = false
    /// Settings › Advanced › Diagnostics: the lab and experimental sections are shown only with it on.
    @AppStorage(DiagnosticsSetting.key) private var diagnostics = false
    @AppStorage(SubjectQualitySetting.key) private var subjectQualityModel = false
    /// Whether a subject quality model is in this build (the switch is hidden without one).
    private let subjectQualityModelBundled = SubjectQualitySetting.isShown()
    @AppStorage(SubjectDetectorSetting.key) private var subjectDetector = SubjectDetectorSetting.defaultChoice.rawValue

    var body: some View {
        CullSettingsNavigation(presentation: presentation) {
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
                    Text("Strictness").sectionLabel()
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
                    Text("Burst grouping").sectionLabel()
                }
                Section {
                    Toggle("Show single photos", isOn: $showSingles)
                } footer: {
                    Text("Off: only groups of two or more frames are shown and analyzed (single photos that could join a burst are still checked).")
                }
                Section {
                    Picker("Focus stacks", selection: $stackOption) {
                        ForEach(FocusStackOption.allCases) { option in
                            Text(option.label).tag(option.rawValue)
                        }
                    }
                } header: {
                    Text("Focus stacks").sectionLabel()
                } footer: {
                    Text("Focus stacks are not ranked like bursts: their frames are focused at different depths on purpose. Choose per stack in the review; this is the default.")
                }
                Section {
                    Toggle("Penalise frames with no subject found", isOn: $noSubjectPenalty)
                } header: {
                    Text("Subject").sectionLabel()
                } footer: {
                    Text("Sharpness is measured on the subject (Vision's subject mask, a cat or dog pose, or the salient region) and normalised for how much texture it has, so sky or water around the subject does not count. When nothing is found, the centre of the frame is measured instead; with this on, such frames lose points if other frames of the burst show a subject.")
                }
                SubjectDetectorSettingsSection()
                Section {
                    Toggle("Lock zoom on the eye / head", isOn: $headLock)
                } header: {
                    Text("Review").sectionLabel()
                } footer: {
                    Text("Off: stepping through frames keeps the same zoom and the same part of the image. On: each frame is re-centred on its detected eye or head; frames where that is uncertain keep the same position. An open eye only breaks ties between similar frames; an uncertain eye never changes the ranking.")
                }
                Section {
                    MotionBlurPicker(strictSharpness: $strictSharpness, wingBlurIntentional: $wingBlurIntentional)
                } header: {
                    Text("Motion blur").sectionLabel()
                } footer: {
                    Text("Frames are judged on the head and eye when the app finds one (a face, a cat or dog head, or a clear dark eye spot on a bird). Motion blur in wings, tail, limbs or a streaked background (panning), or from a long exposure, is not counted against a frame whose head is sharp. Count all blur judges the whole subject and counts every motion blur, as before. You can also mark a single frame's blur as intentional from its menu.")
                }
                Section {
                    CullMarkLegend()
                } header: {
                    Text("Marks on frames").sectionLabel()
                } footer: {
                    Text("Filled marks are your decisions and always win; outlined marks are the app's suggestions for frames you have not decided. Bulk actions such as \"Reject the rest\" never change frames you decided yourself.")
                }
                Section {
                    VStack(alignment: .leading) {
                        Text(similarWindow == 0 ? "Similar shots: off" : "Up to \(Int(similarWindow)) s between shots")
                        Slider(value: $similarWindow, in: 0...120, step: 5)
                    }
                    VStack(alignment: .leading) {
                        Text(String(format: "Similarity: %.2f (lower = stricter)", similarThreshold))
                        Slider(value: $similarThreshold, in: 0.1...0.5, step: 0.05)
                    }
                } header: {
                    Text("Similar shots").sectionLabel()
                } footer: {
                    Text("Slower successions of the same scene from one camera (for example five single frames of the same bird over half a minute) become one group labelled \"Similar shots\". Each shot must look like its neighbour and like the group's first shot (Apple's image feature print), so unrelated scenes are not chained. Rapid bursts are never split by this.")
                }
                if diagnostics {
                    Section {
                        Toggle(ResponsivenessWording.settingTitle, isOn: $showResponsiveness)
                    } header: {
                        Text("Best Photos").sectionLabel()
                    } footer: {
                        Text(ResponsivenessWording.settingFooter)
                    }
                    Section {
                        Toggle("Group composite (everyone smiling)", isOn: $experimentalComposite)
                    } header: {
                        Text("Experimental").sectionLabel()
                    } footer: {
                        Text("Adds \"Group composite\" to a burst's menu: faces from other frames of the burst are blended onto the best frame and saved as a new photo named \"Composite of N frames\". Originals are never changed. It refuses when the frames cannot be aligned or the faces matched confidently. Not tested on many real bursts yet.")
                    }
                    if subjectQualityModelBundled {
                        Section {
                            Toggle(SubjectQualitySetting.title, isOn: $subjectQualityModel)
                        } footer: {
                            Text(SubjectQualitySetting.footer)
                        }
                    }
                }
                Section {
                    NavigationLink {
                        BestOfDaySettingsForm(settings: BestOfDaySettings.load()) { $0.save() }
                    } label: {
                        Label("Best Photos: List Options", systemImage: "sparkles")
                    }
                } footer: {
                    Text("How many to list, the share of people photos, how hard look-alikes are held back, how many videos, the few named weights that rank the day's best photos and videos, and the on-device assessment models.")
                }
                if let model {
                    Section {
                        NavigationLink {
                            TasteView(model: model)
                        } label: {
                            Label("Your taste", systemImage: "person.crop.circle.badge.checkmark")
                        }
                    } footer: {
                        Text("What the app has learned from your own choices, on this device: switch it off, see the app's own ranking, reset, or move it to another device with Export and Import.")
                    }
                }
                Section {
                    NavigationLink {
                        SpeciesSettingsView()
                    } label: {
                        Label("Animals and plants", systemImage: "leaf")
                    }
                } footer: {
                    Text("Name the animal or plant in a burst, on this device. Off until you turn it on.")
                }
                if diagnostics, let model {
                    Section {
                        NavigationLink {
                            AssessmentLabView(model: model)
                        } label: {
                            Label("Assessment lab", systemImage: "chart.bar.xaxis")
                        }
                    } footer: {
                        Text("Every score for each photo of this session side by side: what the photo looks like to the app, Apple's aesthetics, the aesthetic and image quality models, sharpness, exposure, horizon and verticals. For judging whether the models match your taste; nothing is changed.")
                    }
                }
                Section {
                    Button("Reset to defaults") {
                        strictness = 0.5
                        keepers = 0
                        gapSensitivity = 0.5
                        noSubjectPenalty = true
                        headLock = false
                        showSingles = false
                        stackOption = FocusStackOption.keepAll.rawValue
                        experimentalComposite = false
                        subjectQualityModel = false
                        similarWindow = 60
                        similarThreshold = 0.3
                        wingBlurIntentional = true
                        strictSharpness = false
                        subjectDetector = SubjectDetectorSetting.defaultChoice.rawValue
                    }
                }
                CullSettingsSection()
                NightAnalysisSettingsSection()
            }
            .navigationTitle(presentation.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if presentation == .sheet { CloseButton { dismiss() } }
                }
            }
            .onChange(of: strictness) { _, _ in CullTuningChange.apply(to: model) }
            .onChange(of: keepers) { _, _ in CullTuningChange.apply(to: model) }
            .onChange(of: gapSensitivity) { _, _ in CullTuningChange.apply(to: model) }
            .onChange(of: noSubjectPenalty) { _, _ in CullTuningChange.apply(to: model) }
            .onChange(of: showSingles) { _, _ in CullTuningChange.apply(to: model) }
            .onChange(of: stackOption) { _, _ in CullTuningChange.apply(to: model) }
            .onChange(of: similarWindow) { _, _ in CullTuningChange.apply(to: model) }
            .onChange(of: wingBlurIntentional) { _, _ in CullTuningChange.apply(to: model) }
            .onChange(of: strictSharpness) { _, _ in CullTuningChange.apply(to: model) }
            .onChange(of: similarThreshold) { _, _ in CullTuningChange.apply(to: model) }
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
    @AppStorage(SettingsKey.cullRatePicks) private var ratePicks = true
    @State private var message: String?
    @State private var confirmForget = false
    @State private var decisionCount = 0
    /// What "Forget all" removed, until the page closes (for Undo).
    @State private var forgotten: [String: CullDecision]?

    var body: some View {
        Section {
            Toggle("Let Photos Download iCloud Originals", isOn: $allowICloud)
                .onChange(of: allowICloud) { _, _ in OfflineReviewPreparer.shared.kick() }
            Toggle("Set Favorites and Star Ratings When Applying", isOn: $ratePicks)
            if !CullPhotosActions.ratingsAvailable {
                Text("Star ratings need iOS 27; on this system only the Favorite is set.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button("Clear analysis cache (\(ByteText.string(CullAnalysisCache.shared.byteSize)))") {
                CullAnalysisCache.shared.clear()
                CullMetadataCache.shared.clear()
                CullPhotosResourceCache.shared.clear()
                // Best Photos' finished days (checkmarks and saved picks) go too: they came from this analysis.
                BestDayStore.shared.clear()
                // The overnight analysis looks at every recent day again.
                NightAnalysisStateStore.shared.update { $0.doneDays = [:] }
                message = "Analysis cache cleared. Frames are analyzed again next time, and Best Photos forgets its finished days."
            }
            Button("Forget All Keep and Reject Decisions…", role: .destructive) {
                decisionCount = CullDecisionStore.shared.count
                if decisionCount == 0 {
                    message = "There are no Keep or Reject decisions to forget."
                } else {
                    confirmForget = true
                }
            }
            if let note = message {
                HStack {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                    if forgotten != nil {
                        Spacer()
                        Button("Undo") {
                            if let forgotten { CullDecisionStore.shared.restore(forgotten) }
                            forgotten = nil
                            message = "Your decisions are back."
                        }
                        .frame(minHeight: HitTarget.minimum)
                    }
                }
            }
        } header: {
            Text("Cull").sectionLabel()
        } footer: {
            Text(OfflineReviewWording.settingsFooter(used: OfflineReviewStore.shared.usedBytes))
        }
        .alert("Forget \(CountText.of(decisionCount, "decision"))?", isPresented: $confirmForget) {
            Button("Forget \(CountText.of(decisionCount, "Decision"))", role: .destructive) {
                forgotten = CullDecisionStore.shared.snapshot()
                CullDecisionStore.shared.clearAll()
                message = "Forgot \(CountText.of(decisionCount, "decision")). Photos and files are not changed."
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every Keep and Reject mark you made, on every card and in Photos, is cleared. No photo or file is changed or deleted. You can undo this until you leave this page."
                 + (ResultsSyncFeature.isEnabled() ? " " + ResultsSyncWording.forgetAllSynced : ""))
        }
    }
}

/// The line under Cull Settings › Subject detector when the stored choice cannot be used in this build. Pure.
enum SubjectDetectorTuning {
    static func note(stored: String, isAvailable: (SubjectDetectorChoice) -> Bool) -> String? {
        guard let choice = SubjectDetectorChoice(rawValue: stored), choice != .builtIn, !isAvailable(choice) else { return nil }
        return "\(choice.title) is not in this build, so Built-in is used."
    }
}
