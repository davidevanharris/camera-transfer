import SwiftUI

/// The Learn tab: Language Animals and Geography Animals, each a big card (docs/geography-animals-spec.md 5.5).
/// It owns the NavigationStack both sub-apps push onto. Language Animals itself is unchanged.
struct LearnView: View {
    @Environment(AppModel.self) private var model

    init() {}

    static let title = "Learn"
    static let languageTitle = "Language Animals"
    static let languageLine = "Today's weather and animals in another language"
    static let geographyTitle = "Geography Animals"
    static let geographyLine = "Explore the world, one country at a time"

    var body: some View {
        let palette = GeoLook.palette(model)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(LearnView.title)
                        .font(.largeTitle.bold())
                        .foregroundStyle(.white)
                        .accessibilityAddTraits(.isHeader)
                    NavigationLink {
                        LanguageAnimalsView()
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbarColorScheme(.dark, for: .navigationBar)
                    } label: {
                        card(title: LearnView.languageTitle, line: LearnView.languageLine,
                             symbol: "character.bubble.fill", palette: palette)
                    }
                    .buttonStyle(.plain)
                    NavigationLink {
                        GeographyAnimalsView()
                    } label: {
                        card(title: LearnView.geographyTitle, line: LearnView.geographyLine,
                             symbol: "globe.americas.fill", palette: palette)
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
            .background(palette.sheet.ignoresSafeArea())
            .environment(\.palette, palette)
            .navigationTitle(LearnView.title)
            .toolbar(.hidden, for: .navigationBar)
        }
        .task {
            // Read the Geography files once, off the main thread, while the child is on this screen: the first
            // world map and the first country page (Panama's file is the biggest) then open without a pause.
            // Nothing is fetched: these are files in the app.
            // Not a low priority: the child may tap Geography at once, and the main thread then waits for this
            // same reading to finish rather than starting its own.
            await Task.detached(priority: .userInitiated) {
                GeoLibrary.prewarm()
            }.value
        }
    }

    private func card(title: String, line: String, symbol: String, palette: MoodPalette) -> some View {
        HStack(spacing: 16) {
            ZStack {
                Circle().fill(Color.white.opacity(0.16))
                Image(systemName: symbol).font(.system(size: 32, weight: .semibold))
            }
            .frame(width: 72, height: 72)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)
                Text(line)
                    .font(.subheadline)
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.headline)
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 110)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .foregroundStyle(.white)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
