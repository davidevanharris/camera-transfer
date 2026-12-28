import SwiftUI

// Language Animals "plus": the list of features and the tiles that open them (specification 3.8).
// Each feature lives in its own file in this folder and describes itself with one `LangFeature`.

/// One feature, as the hub and the other features see it.
struct LangFeature: Identifiable {
    /// A short name that never changes ("hop", "listentap", "garden", ...).
    var id: String
    /// The words on its tile, in English.
    var title: String
    /// The picture on its tile: an existing icon spec ("wx:sun", "animal:golden:6", "dots:3", ...).
    var icon: String
    /// Its place among the tiles (the feature's number in the specification).
    var order: Int
    /// False when the feature cannot run for this language or on this device.
    var available: (LangPlusContext) -> Bool
    /// The feature's own screen. It leaves by calling `ctx.close()`.
    var makeView: (LangPlusContext) -> AnyView
    /// One round about one item, for features that lend rounds to others; nil when it cannot make one.
    var makeRound: ((LangPlusContext, String) -> (any LangRound)?)?

    init(id: String, title: String, icon: String, order: Int,
         available: @escaping (LangPlusContext) -> Bool = { _ in true },
         makeView: @escaping (LangPlusContext) -> AnyView,
         makeRound: ((LangPlusContext, String) -> (any LangRound)?)? = nil) {
        self.id = id
        self.title = title
        self.icon = icon
        self.order = order
        self.available = available
        self.makeView = makeView
        self.makeRound = makeRound
    }
}

enum LangPlusRegistry {
    /// Every feature in the app, in tile order.
    static var all: [LangFeature] = builtIn()

    /// The features built into the app. Each feature file adds one line below, for example
    /// `features.append(LangHop.feature)`.
    static func builtIn() -> [LangFeature] {
        var features: [LangFeature] = []
        // FEATURES-GO-HERE
        features.append(LangAdvanced.feature)
        features.append(LangBuild.feature)
        features.append(LangChant.feature)
        features.append(LangChat.feature)
        features.append(LangEars.feature)
        features.append(LangFrogSays.feature)
        features.append(LangGap.feature)
        features.append(LangGarden.feature)
        features.append(LangGrownUp.feature)
        features.append(LangHop.feature)
        features.append(LangListenTap.feature)
        features.append(LangPlacement.feature)
        features.append(LangReporter.feature)
        features.append(LangSayIt.feature)
        features.append(LangSounds.feature)
        features.append(LangSpell.feature)
        features.append(LangStory.feature)
        features.append(LangUnits.feature)
        features.sort { $0.order < $1.order }
        return features
    }

    /// The features that can run for this language on this device, in tile order.
    static func available(_ ctx: LangPlusContext) -> [LangFeature] {
        ctx.features.filter { $0.available(ctx) }.sorted { $0.order < $1.order }
    }

    static func feature(_ id: String) -> LangFeature? {
        all.first { $0.id == id }
    }

    /// A round from another feature, when that feature is there, can run and can make one.
    static func round(_ featureID: String, _ ctx: LangPlusContext, _ key: String) -> (any LangRound)? {
        guard let feature = ctx.feature(featureID), let make = feature.makeRound else { return nil }
        return make(ctx, key)
    }
}

/// The tiles for the features that can run, shown on the Language Animals screen. With no features it
/// shows nothing.
struct LangPlusHub: View {
    @ObservedObject var context: LangPlusContext
    @Environment(\.palette) private var palette
    @State private var open: LangFeature?
    @State private var visitStarted = Date()
    @State private var restOffered = false
    @State private var showRest = false

    /// After about this long in one visit the animals offer a rest, once. Nothing is ever locked.
    static let restAfter: TimeInterval = 15 * 60

    init(context: LangPlusContext) {
        self.context = context
    }

    var body: some View {
        let features = LangPlusRegistry.available(context)
        if !features.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Play and learn")
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                if !context.hasVoice {
                    Text("\(context.languageName) has no computer voice yet. A grown-up can read the sound guide aloud.")
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if showRest { restCard }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                    ForEach(features) { feature in
                        Button {
                            context.onClose = { open = nil }
                            open = feature
                        } label: {
                            VStack(spacing: 8) {
                                context.picture(feature.icon, size: 64)
                                Text(feature.title)
                                    .font(.headline)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, minHeight: 132)
                            .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(feature.title)
                    }
                }
            }
            .fullScreenCover(item: $open, onDismiss: closed) { feature in
                LangFeatureScreen(feature: feature, context: context)
                    .environment(\.palette, palette)
            }
        }
    }

    private var restCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("The animals are having a rest. Come back later?")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                // Both choices look the same: neither is the "right" one.
                Button {
                    showRest = false
                } label: {
                    Text("Keep playing")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Color.white.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.plain)
                Button {
                    showRest = false
                } label: {
                    Text("Have a rest")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Color.white.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .foregroundStyle(.white)
    }

    private func closed() {
        context.stopSaying()
        if let speech = context.speech {
            Task { @MainActor in speech.stopEverything() }
        }
        if !restOffered, Date().timeIntervalSince(visitStarted) >= LangPlusHub.restAfter {
            restOffered = true
            showRest = true
        }
    }
}

/// A feature's screen with a way back that is always there.
struct LangFeatureScreen: View {
    var feature: LangFeature
    @ObservedObject var context: LangPlusContext
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    context.close()
                    dismiss()
                } label: {
                    Label("Back", systemImage: "chevron.left")
                        .font(.headline)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 48)
                        .background(Color.white.opacity(0.18), in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to Language Animals")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            feature.makeView(context)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(palette.sheet.ignoresSafeArea())
    }
}

/// Makes the context for the chosen language from the app's own weather and animals, and shows the hub.
/// The first version's Language Animals screen places this under its own parts.
struct LangPlusHubHost: View {
    var pack: LanguagePack
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var context: LangPlusContext?

    private var weatherNow: LangWeatherNow {
        guard let weather = model.selectedWeather else { return LangWeatherNow() }
        let mood = FrogBrain.mood(for: weather, units: model.units)
        let temperature = weather.current.temperature
        return LangWeatherNow(mood: mood.rawValue,
                              isDay: weather.current.condition.isDay,
                              tempC: model.units == .metric ? temperature : (temperature - 32) * 5 / 9)
    }

    var body: some View {
        let now = weatherNow
        Group {
            if LangPlusRegistry.all.isEmpty {
                EmptyView()
            } else if let context = context, context.code == pack.code {
                LangPlusHub(context: context)
            }
        }
        .task(id: pack.code) {
            guard !LangPlusRegistry.all.isEmpty else { return }
            context?.close()
            let animals = DailyScene.animals(day: DailyScene.dayNumber(for: Date())).map { $0.id }
            // Level 2 word cards join level 1 when the language has them (LangLevel2.swift); otherwise level 1 alone.
            let made = LangPlusContext.make(pack: LangLevel2.merged(pack), weather: now, animalsToday: animals, reduceMotion: reduceMotion)
            context = made
            // An older learner's study levels are big files: read them in the background now, so the
            // "Study levels" screen does not wait for them when it opens.
            if made.store.isOlderLearner {
                LangAdvanced.warmLevels(code: made.code,
                                        levels: LangAdvanced.studyLevels(band: made.store.learnerBand, code: made.code,
                                                                         framework: LangAdvanced.bundledFramework))
            }
        }
        .onChange(of: now) { _, newValue in
            context?.weather = newValue
        }
        .onChange(of: reduceMotion) { _, newValue in
            context?.reduceMotion = newValue
        }
        .onDisappear {
            context?.stopSaying()
        }
    }
}
