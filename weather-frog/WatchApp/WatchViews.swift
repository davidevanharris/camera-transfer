import SwiftUI
import UIKit

/// Four pages, swiped with the Digital Crown: the Frog face (an in-app clock face, see FrogFaceView.swift),
/// Now, What to wear and Next hours (which ends with the short "about" notes). Each page sits on a sky that
/// matches the weather.
struct WatchRootView: View {
    @Environment(WatchModel.self) private var model
    @State private var page = WatchRootView.firstPage
    /// The animal cards opened on top of the pages. While one is open the pages under it hold still.
    @State private var path = NavigationPath()

    var body: some View {
        let onTop = path.isEmpty
        NavigationStack(path: $path) {
            TabView(selection: $page) {
                FrogFacePage(isShowing: onTop && page == 0)
                    .tag(0)
                NowPage(isShowing: onTop && page == 1)
                    .tag(1)
                WearPage(isShowing: onTop && page == 2)
                    .tag(2)
                HoursPage(isShowing: onTop && page == 3)
                    .tag(3)
            }
            .tabViewStyle(.verticalPage)
            .navigationDestination(for: String.self) { id in
                if let animal = AnimalLibrary.animal(id: id) {
                    AnimalCardView(animal: animal)
                }
            }
        }
        .fontDesign(.rounded)
    }

    /// Always the Frog face. Debug builds can open another page for screenshots: launch with `-startPage 2`.
    private static var firstPage: Int {
        #if DEBUG
        return WatchPages.clamped(UserDefaults.standard.integer(forKey: "startPage"))   // 0...3
        #else
        return 0
        #endif
    }
}

/// The sky behind a page, as a tab-page background (it fills the whole screen, under the time and title).
private struct PageSky: ViewModifier {
    @Environment(WatchModel.self) private var model
    var animated = false
    var detail: Double = 0.6

    func body(content: Content) -> some View {
        content.containerBackground(for: .tabView) {
            SkyBackdrop(sky: WatchSky.sky(for: model.weather, units: model.units), animated: animated, detail: detail)
        }
    }
}

extension View {
    fileprivate func pageSky(animated: Bool = false, detail: Double = 0.6) -> some View {
        modifier(PageSky(animated: animated, detail: detail))
    }
}

// MARK: - Now

struct NowPage: View {
    @Environment(WatchModel.self) private var model
    var isShowing: Bool = true
    @ScaledMetric(relativeTo: .largeTitle) private var tempSize: CGFloat = 46

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let place = model.place, let weather = model.weather {
                    let sky = WatchSky.sky(for: weather)
                    let reaction = AnimalReaction.from(weather, units: model.units)
                    Text(place.name)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(Fmt.temp(weather.current.temperature))
                            .font(.system(size: tempSize, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .modifier(NumberChange(value: weather.current.temperature))
                        Image(systemName: weather.current.condition.symbol)
                            .symbolRenderingMode(.multicolor)
                            .font(.title2)
                            .modifier(SymbolChange(symbol: weather.current.condition.symbol))
                            .modifier(PageArrivalBounce(trigger: isShowing))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(Fmt.temp(weather.current.temperature)), \(weather.current.condition.title)")
                    VStack(alignment: .leading, spacing: 4) {
                        Text(weather.current.condition.title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(sky.accent)
                        Text(FrogBrain.line(for: weather, units: model.units, onWatch: true))
                            .font(.footnote)
                            .foregroundStyle(.white)
                            .fixedSize(horizontal: false, vertical: true)
                        if let today = weather.today {
                            HStack(spacing: 10) {
                                Label(Fmt.temp(today.high), systemImage: "arrow.up")
                                    .accessibilityLabel("High \(Fmt.temp(today.high))")
                                Label(Fmt.temp(today.low), systemImage: "arrow.down")
                                    .accessibilityLabel("Low \(Fmt.temp(today.low))")
                            }
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.softWhite)
                            .labelStyle(TightLabel())
                        }
                    }
                    .watchCard()
                    if weather.isOffline {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("\(savedTitle(weather)). The weather could not be updated.", systemImage: "clock.arrow.circlepath")
                                .font(.footnote)
                                .foregroundStyle(.white)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Try again") {
                                Task { await model.refresh(force: true) }
                            }
                        }
                        .watchCard()
                    }
                    TimelineView(.everyMinute) { timeline in
                        // All of today's animals, each with both names and a tap to its card.
                        let animals = model.todayAnimals(at: timeline.date)
                        if !animals.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(WatchPages.animalsHeading(count: animals.count))
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 4)
                                    .padding(.top, 2)
                                    .accessibilityAddTraits(.isHeader)
                                ForEach(animals) { animal in
                                    NavigationLink(value: animal.id) {
                                        AnimalRow(animal: animal, glow: sky.glow, animated: isShowing, label: nil,
                                                  reaction: reaction)
                                            .watchCard()
                                            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityHint("Shows how this animal is doing")
                                }
                                Text("Real animals that are in danger in the wild. Tap one to learn about it.")
                                    .font(.caption2)
                                    .foregroundStyle(.softWhite)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.horizontal, 4)
                            }
                        }
                    }
                    AttributionText()
                } else {
                    WatchStatusView(isShowing: isShowing)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .scenePadding(.horizontal)   // keeps words clear of the screen's curved edges on every watch size
        }
        .navigationTitle("Now")
        .pageSky(animated: isShowing, detail: 0.7)
    }

    /// "Saved forecast" with its age: the time when it is from today, the day when it is older.
    private func savedTitle(_ weather: Weather) -> String {
        if Calendar.current.isDateInToday(weather.fetchedAt) {
            return "Saved forecast from \(Fmt.time(weather.fetchedAt, in: .current))"
        }
        if Calendar.current.isDateInYesterday(weather.fetchedAt) {
            return "Saved forecast from yesterday"
        }
        return "Saved forecast"
    }
}

/// An icon and its words with less space between them, for short numbers.
struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

/// The animal of the day: a small living picture and its names.
struct AnimalRow: View {
    var animal: Animal
    var glow: Color = .white
    var animated: Bool = true
    /// Small words over the names; nil when a heading above the rows already says it.
    var label: String? = "Today's animal"
    /// How the picture reacts to the weather (shivers, pants, hops in the rain...).
    var reaction: AnimalReaction = .calm
    @ScaledMetric(relativeTo: .footnote) private var pictureSize: CGFloat = 54

    var body: some View {
        HStack(spacing: 8) {
            // An animal without a watch picture gets the coloured paw placeholder (see AnimalStill).
            LivingAnimal(id: animal.id, size: pictureSize, animated: animated, glow: glow, reaction: reaction)
            VStack(alignment: .leading, spacing: 1) {
                if let label {
                    Text(label)
                        .font(.caption2)
                        .foregroundStyle(.softWhite)
                }
                // Both names in full, however long: they wrap, they are never cut off.
                Text(animal.shortCommon)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text(animal.latin)
                    .font(.caption2)
                    .italic()
                    .foregroundStyle(.softWhite)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.softWhite)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Cell 0 of the animal's picture sheet (the resting pose), shipped with the watch as a small PNG.
struct AnimalStill: View {
    var id: String
    var size: CGFloat

    var body: some View {
        Group {
            if let image = WatchPictures.still(id: id) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Circle()
                    .fill(Color(hue: SpriteStore.placeholderHue(for: id), saturation: 0.45, brightness: 0.75))
                    .overlay(Image(systemName: "pawprint.fill").foregroundStyle(.white))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

enum WatchPictures {
    private static let cache = NSCache<NSString, UIImage>()

    static func still(id: String) -> UIImage? {
        if let cached = cache.object(forKey: id as NSString) { return cached }
        guard let url = Bundle.main.url(forResource: "watch-\(id)", withExtension: "png"),
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        cache.setObject(image, forKey: id as NSString)
        return image
    }
}

/// Shown until there is a forecast: looking for a place, no place, loading or an error.
struct WatchStatusView: View {
    @Environment(WatchModel.self) private var model
    /// True while the page this sits on is the one on screen, so the waiting frog only moves when it can be seen.
    var isShowing: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.placeState {
            case .looking:
                HStack(spacing: 8) {
                    FrogBuddy(size: 28, animated: isShowing)
                    ProgressView()
                        .tint(.white)
                }
                Text("Finding your place…")
                    .font(.footnote)
            case .none:
                Image(systemName: "iphone")
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .accessibilityHidden(true)
                Text(WatchPages.noPlaceMessage)
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            case .ready:
                if let message = model.errorMessage, !model.isLoading {
                    Text(message)
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try again") {
                        Task { await model.refresh(force: true) }
                    }
                } else if model.weather != nil, !model.isLoading {
                    // A saved forecast too old to have any hours left.
                    Text("No forecast for the next hours yet.")
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try again") {
                        Task { await model.refresh(force: true) }
                    }
                } else {
                    HStack(spacing: 8) {
                        FrogBuddy(size: 28, animated: isShowing)
                        ProgressView()
                            .tint(.white)
                    }
                    Text("Getting the weather…")
                        .font(.footnote)
                }
            }
        }
        .foregroundStyle(.white)
        .watchCard()
    }
}

struct AttributionText: View {
    var body: some View {
        Text("Weather data: Open-Meteo (CC BY 4.0) and the US National Weather Service. Air quality: CAMS (Copernicus Atmosphere Monitoring Service).")
            .font(.caption2)
            .foregroundStyle(.softWhite)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 4)
            .padding(.horizontal, 4)
    }
}

// MARK: - What to wear

struct WearPage: View {
    @Environment(WatchModel.self) private var model
    /// True while this page is the one on screen, so its sky only moves when someone can see it.
    var isShowing: Bool = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let weather = model.weather, let shown = weather.upcomingHours.first,
                   let walk = Activity.all.first(where: { $0.id == "walk" }) {
                    let sky = WatchSky.sky(for: weather)
                    VStack(alignment: .leading, spacing: 6) {
                        CardHeading(title: "What to wear now", symbol: "tshirt.fill", tint: sky.accent)
                        ForEach(Array(ActivityPlanner.outfit(for: walk, hour: shown, units: model.units).enumerated()), id: \.offset) { _, item in
                            AdviceRow(text: item, symbol: "checkmark.circle.fill", tint: Color(hex: 0x7CE3A1), trigger: isShowing)
                        }
                    }
                    .watchCard()

                    let later = ActivityPlanner.hoursLater(in: weather)
                    let bring = ActivityPlanner.bringLater(now: shown, later: later.hours, units: model.units, zone: weather.timeZone)
                    VStack(alignment: .leading, spacing: 6) {
                        CardHeading(title: later.tonight ? "Bring for tonight" : "Bring for later today",
                                    symbol: later.tonight ? "moon.stars.fill" : "backpack.fill", tint: sky.accent)
                        if bring.isEmpty {
                            AdviceRow(text: later.tonight ? "Nothing extra. The next few hours look much like now." : "Nothing extra. The rest of today looks much like now.",
                                      symbol: "checkmark.circle.fill", tint: Color(hex: 0x7CE3A1), trigger: isShowing)
                        } else {
                            ForEach(Array(bring.enumerated()), id: \.offset) { _, item in
                                AdviceRow(text: item, symbol: "plus.circle.fill", tint: Color(hex: 0xFFC56B), trigger: isShowing)
                            }
                        }
                    }
                    .watchCard()

                    Text("For a walk outside. These are ideas from the forecast.")
                        .font(.caption2)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(.softWhite)
                        .padding(.horizontal, 4)
                    AttributionText()
                } else {
                    WatchStatusView(isShowing: isShowing)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .scenePadding(.horizontal)   // keeps words clear of the screen's curved edges on every watch size
        }
        .navigationTitle("What to wear")
        .pageSky(animated: isShowing, detail: 0.5)
    }
}

/// One piece of advice: a coloured mark and words that wrap, never cut off.
private struct AdviceRow: View {
    var text: String
    var symbol: String
    var tint: Color
    /// The mark gives a little bounce each time this changes (the page coming into view).
    var trigger: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .symbolRenderingMode(.palette)
                .foregroundStyle(Color.black.opacity(0.85), tint)   // a dark mark on a bright coloured dot
                .font(.footnote)
                .modifier(PageArrivalBounce(trigger: trigger))
                .accessibilityHidden(true)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Next hours

struct HoursPage: View {
    @Environment(WatchModel.self) private var model
    /// True while this page is the one on screen, so its sky only moves when someone can see it.
    var isShowing: Bool = true
    @Environment(\.dynamicTypeSize) private var typeSize
    // Column widths grow with the text size; sized to fit the smallest watch (about 146 points between the margins).
    @ScaledMetric(relativeTo: .footnote) private var timeWidth: CGFloat = 40
    @ScaledMetric(relativeTo: .footnote) private var iconWidth: CGFloat = 22
    @ScaledMetric(relativeTo: .footnote) private var tempWidth: CGFloat = 32

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let weather = model.weather {
                    let hours = weather.hours(ahead: 8)
                    let sky = WatchSky.sky(for: weather)
                    if hours.isEmpty {
                        Text("No hourly forecast yet.")
                            .font(.footnote)
                            .foregroundStyle(.white)
                            .watchCard()
                    } else {
                        VStack(spacing: 2) {
                            ForEach(Array(hours.enumerated()), id: \.element.id) { index, hour in
                                HourRow(label: index == 0 ? "Now" : Fmt.hour(hour.time, in: weather.timeZone),
                                        hour: hour, isNow: index == 0, accent: sky.accent,
                                        stacked: typeSize.isAccessibilitySize,
                                        timeWidth: timeWidth, iconWidth: iconWidth, tempWidth: tempWidth,
                                        trigger: index == 0 && isShowing)
                                    .modifier(CrownScrollEffect())
                                if index < hours.count - 1 {
                                    Divider().overlay(Color.white.opacity(0.12))
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        .padding(.horizontal, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color.black.opacity(0.28))
                                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(.white.opacity(0.10), lineWidth: 0.5))
                        )
                        // The card reaches a little into the side margins, so the rows keep the full width
                        // they need on the smallest watch; the words themselves stay inside the margins.
                        .padding(.horizontal, -6)
                    }
                    AttributionText()
                } else {
                    WatchStatusView(isShowing: isShowing)
                }
                // What used to be the About page: where the place and units come from, and what the first page is.
                AboutNotes()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .scenePadding(.horizontal)   // keeps words clear of the screen's curved edges on every watch size
        }
        .navigationTitle("Next hours")
        .pageSky(animated: isShowing, detail: 0.5)
    }
}

private struct HourRow: View {
    var label: String
    var hour: HourPoint
    var isNow: Bool
    var accent: Color
    var stacked: Bool
    var timeWidth: CGFloat
    var iconWidth: CGFloat
    var tempWidth: CGFloat
    /// The weather mark bounces when this changes (only the "Now" row, as the page comes into view).
    var trigger: Bool = false

    var body: some View {
        // A missing or broken number counts as no chance (turning "not a number" into a whole number would crash).
        let chance = hour.precipProbability.isFinite ? Int(min(100, max(0, hour.precipProbability)).rounded()) : 0
        Group {
            if stacked {
                // Very large text: two lines, so nothing is squeezed or cut off.
                VStack(alignment: .leading, spacing: 2) {
                    timeText
                    HStack(spacing: 6) { icon; temp; Spacer(minLength: 0); rain(chance) }
                }
            } else {
                HStack(spacing: 4) {
                    timeText.frame(width: timeWidth, alignment: .leading)
                    icon.frame(width: iconWidth)
                    temp.frame(width: tempWidth, alignment: .trailing)
                    Spacer(minLength: 0)
                    rain(chance)
                }
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 2)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isNow ? Color.white.opacity(0.14) : .clear)
        )
        .accessibilityElement(children: .combine)
    }

    private var timeText: some View {
        Text(label)
            .font(.footnote.weight(isNow ? .bold : .regular))
            .foregroundStyle(isNow ? accent : .white)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private var icon: some View {
        Image(systemName: hour.condition.symbol)
            .symbolRenderingMode(.multicolor)
            .modifier(SymbolChange(symbol: hour.condition.symbol))
            .modifier(PageArrivalBounce(trigger: trigger))
            .accessibilityLabel(hour.condition.title)
    }

    private var temp: some View {
        Text(Fmt.temp(hour.temperature))
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .modifier(NumberChange(value: hour.temperature))
    }

    @ViewBuilder
    private func rain(_ chance: Int) -> some View {
        // Only when rain or snow is a real chance: a column of "0%" says nothing.
        if chance >= 20 {
            let snow = hour.condition.kind == .snow
            HStack(spacing: 1) {
                Image(systemName: snow ? "snowflake" : "drop.fill")
                    .font(.caption2)
                    .foregroundStyle(Color(hex: 0x7FD3FF))
                    .accessibilityHidden(true)
                Text("\(chance)%")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color(hex: 0xBFE9FF))
                    .lineLimit(1)
                    .fixedSize()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(chance) percent chance of \(snow ? "snow" : "rain")")
        }
    }
}

// MARK: - About notes (at the end of Next hours)

/// The short notes that used to be a page of their own. Words only: no links on the watch.
private struct AboutNotes: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardHeading(title: "Weather Frog", symbol: "cloud.sun.fill", tint: Color(hex: 0xFFD66B))
            Text(WatchPages.unitsNote(fromPhone: model.unitsFromPhone))
                .font(.caption2)
                .foregroundStyle(.softWhite)
                .fixedSize(horizontal: false, vertical: true)
            Text("The first page is a clock you can leave open. It is part of this app, so it shows while Weather Frog is open.")
                .font(.caption2)
                .foregroundStyle(.softWhite)
                .fixedSize(horizontal: false, vertical: true)
            if model.weather == nil {
                // With a forecast the same words already sit just above this card.
                Text("Weather data: Open-Meteo (CC BY 4.0) and the US National Weather Service. Air quality: CAMS (Copernicus Atmosphere Monitoring Service).")
                    .font(.caption2)
                    .foregroundStyle(.softWhite)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .watchCard()
    }
}

// MARK: - Animal card

struct AnimalCardView: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var animal: Animal
    @ScaledMetric(relativeTo: .title) private var pictureSize: CGFloat = 96
    /// False for the first moment on screen, so the picture and cards can arrive.
    @State var arrived = false

    var body: some View {
        let sky = WatchSky.sky(for: model.weather, units: model.units)
        let reaction = AnimalReaction.from(model.weather, units: model.units)
        let still = reduceMotion
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                // Tap the animal: it jumps, with a tap on the wrist.
                LivingAnimal(id: animal.id, size: min(pictureSize, 130), glow: sky.glow,
                             reaction: reaction, tappable: true)
                    .frame(maxWidth: .infinity)
                    .scaleEffect(arrived || still ? 1 : 0.7)
                    .opacity(arrived ? 1 : 0)
                    .animation(still ? .easeInOut(duration: 0.3) : .spring(response: 0.5, dampingFraction: 0.65), value: arrived)
                VStack(alignment: .leading, spacing: 4) {
                    Text(animal.shortCommon)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(animal.latin)
                        .font(.footnote)
                        .italic()
                        .foregroundStyle(.softWhite)
                        .fixedSize(horizontal: false, vertical: true)
                    StatusDots(code: animal.status, text: animal.statusText, arrived: arrived)
                        .padding(.top, 2)
                }
                .watchCard()
                .offset(y: arrived || still ? 0 : 14)
                .opacity(arrived ? 1 : 0)
                .animation(still ? .easeInOut(duration: 0.3) : .spring(response: 0.5, dampingFraction: 0.8).delay(0.08), value: arrived)
                // The short sentence in a young reader's words when there is one, otherwise the full one.
                let sentence = animal.watchCardSentence
                if !sentence.isEmpty || !animal.quoteSource.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        if !sentence.isEmpty {
                            Text(sentence)
                                .font(.footnote)
                                .foregroundStyle(.white)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !animal.quoteSource.isEmpty {
                            Text("Source: \(animal.quoteSource)")
                                .font(.caption2)
                                .foregroundStyle(.softWhite)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .watchCard()
                    .offset(y: arrived || still ? 0 : 14)
                    .opacity(arrived ? 1 : 0)
                    .animation(still ? .easeInOut(duration: 0.3) : .spring(response: 0.5, dampingFraction: 0.8).delay(0.16), value: arrived)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .scenePadding(.horizontal)   // keeps words clear of the screen's curved edges on every watch size
        }
        .onAppear { arrived = true }
        .navigationTitle("Animal")
        .containerBackground(for: .navigation) {
            SkyBackdrop(sky: sky, animated: true, detail: 0.5)
        }
    }
}

/// The status in words with five dots, so it never relies on colour alone.
struct StatusDots: View {
    var code: String
    var text: String
    /// When this turns true the coloured dots pop in one by one (they simply fade in under Reduce Motion).
    var arrived: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(text)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(hex: 0xFFB866))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 3) {
                ForEach(0..<5, id: \.self) { index in
                    let filled = index < AnimalStatus.dots(code)
                    let popped = arrived || !filled
                    Circle()
                        .fill(filled ? Color(hex: 0xFFB866) : Color.white.opacity(0.25))
                        .frame(width: 7, height: 7)
                        .scaleEffect(popped || reduceMotion ? 1 : 0.2)
                        .opacity(popped ? 1 : 0.3)
                        .animation(reduceMotion ? .easeInOut(duration: 0.3)
                                   : .spring(response: 0.35, dampingFraction: 0.55).delay(0.3 + Double(index) * 0.08),
                                   value: arrived)
                }
            }
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A weather or advice mark gives one small bounce when its page comes into view. Nothing under Reduce Motion.
struct PageArrivalBounce: ViewModifier {
    var trigger: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.symbolEffect(.bounce, options: .nonRepeating, value: reduceMotion ? false : trigger)
    }
}
