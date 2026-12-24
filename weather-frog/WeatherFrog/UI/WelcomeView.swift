import SwiftUI

/// The Forecast screen with no place chosen: the welcome (once), then the plain "No place yet".
struct WelcomeView: View {
    /// .welcome, .noPlace or .denied. (.finding has its own loading scene.)
    var state: FirstLaunch.State
    var useLocation: () -> Void
    var search: () -> Void

    var body: some View {
        let palette = MoodPalette.make(.cloudy, isDay: true)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if state == .welcome {
                    Text(FirstLaunch.welcomeTitle)
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(FirstLaunch.welcomeLines) { line in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(line.emoji)
                                    .font(.title2)
                                    .accessibilityHidden(true)
                                Text(line.text)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                } else {
                    Label(FirstLaunch.noPlaceTitle, systemImage: "location.slash")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(FirstLaunch.noPlaceText)
                        .fixedSize(horizontal: false, vertical: true)
                    if let extra = FirstLaunch.extraLine(for: state) {
                        Text(extra)
                            .fontWeight(.semibold)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                VStack(spacing: 10) {
                    if FirstLaunch.offersLocation(for: state) {
                        Button(action: useLocation) {
                            Label(FirstLaunch.useLocation, systemImage: "location.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        Button(action: search) {
                            Label(FirstLaunch.search, systemImage: "magnifyingglass")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Button(action: search) {
                            Label(FirstLaunch.search, systemImage: "magnifyingglass")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .controlSize(.large)
                if state == .welcome {
                    Text(FirstLaunch.welcomePrivacy)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(22)
            .frame(maxWidth: 520, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.top, 72)
            .padding(.bottom, 96)   // ends above the tab bar that floats over the page
            .frame(maxWidth: .infinity)
        }
        .background {
            SkyScene(mood: .cloudy, isDay: true, still: true)
                .ignoresSafeArea()
        }
        .background(palette.ground[2].ignoresSafeArea())
    }
}
