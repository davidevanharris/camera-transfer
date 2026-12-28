import SwiftUI

/// The "Frog face": a full-screen clock page INSIDE the watch app, meant to be left open like a watch face.
///
/// Apps from the App Store cannot add a real watch face to the Apple Watch, so this is an in-app face, not a
/// system one: it shows only while Weather Frog is open (Settings > General > Return to Clock on the watch
/// decides how long the app stays in front after the wrist goes down).
///
/// It shows the time (updated each minute), the day, today's temperature and weather, a sky that matches the
/// weather and the time of day, and one of today's animals (a different one each hour). When the screen dims (always on) the sky goes dark, the
/// numbers get lighter, and everything holds still.
///
/// What moves (only while this page is on screen and the app is active, never under Reduce Motion or when dimmed):
/// the living sky, the animal (breathing, hopping, reacting to the weather), the little frog beside the date
/// (blinking, looking around, its mouth showing the weather), the minutes rolling over, the weather symbol
/// swapping, and the hourly animal arriving with a soft pop.
struct FrogFacePage: View {
    @Environment(WatchModel.self) private var model
    /// True while this page is the one on screen, so the sky only moves when someone can see it.
    var isShowing: Bool = true

    var body: some View {
        TimelineView(.everyMinute) { context in
            let sky = WatchSky.sky(for: model.weather, at: context.date, units: model.units)
            FaceLayout(date: context.date, sky: sky, isShowing: isShowing)
                .containerBackground(for: .tabView) {
                    SkyBackdrop(sky: sky, animated: isShowing)
                }
        }
        // watchOS keeps its small clock in the corner of every app; the face's big clock sits below it.
        .toolbar(.hidden, for: .navigationBar)
    }
}

private struct FaceLayout: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var date: Date
    var sky: WatchSky
    var isShowing: Bool

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            // Big text sizes: the picture steps aside so the time and weather never get cut off.
            let showAnimal = !typeSize.isAccessibilitySize
            let clockSize = min(width * (showAnimal ? 0.40 : 0.30), geo.size.height * 0.30)
            let reaction = AnimalReaction.from(model.weather, units: model.units)
            // A different one of today's animals each hour (the Now page lists them all).
            let cast = model.todayAnimals(at: date)
            // While there is no place, the longer "choose a place" words need the animal's room.
            let roomForAnimal = showAnimal && !(model.weather == nil && model.placeState == .none)
            let hourAnimal = roomForAnimal ? DailyScene.animal(forHour: DailyScene.hourOfDay(for: date), from: cast) : nil
            let arrival: AnyTransition = reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.8))
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    // The app's own little frog: it blinks, looks around and shows how it feels about the weather.
                    FrogBuddy(size: 20, mood: reaction, animated: isShowing)
                    Text(date, format: .dateTime.weekday(.abbreviated).day())
                        .font(.system(.footnote, design: .rounded).weight(.semibold))
                        .textCase(.uppercase)
                        .tracking(1)
                        .foregroundStyle(dimmed ? Color.white.opacity(0.7) : sky.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .accessibilityLabel(Text(date, format: .dateTime.weekday(.wide).month(.wide).day()))
                }
                Text(date, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
                    .font(.system(size: clockSize, weight: dimmed ? .light : .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .shadow(color: .black.opacity(dimmed ? 0 : 0.25), radius: 3, y: 1)
                    .accessibilityLabel(Text(date, style: .time))
                    .modifier(NumberChange(value: date.timeIntervalSinceReferenceDate))
                    .padding(.top, -2)

                FaceWeatherLine()
                    .padding(.top, 2)

                Spacer(minLength: 4)

                if let animal = hourAnimal {
                    NavigationLink(value: animal.id) {
                        VStack(spacing: 2) {
                            LivingAnimal(id: animal.id, size: min(width * 0.44, geo.size.height * 0.28),
                                         animated: isShowing, glow: sky.glow, reaction: reaction)
                            Text(animal.shortCommon)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            // Every animal is shown with its Latin name too.
                            Text(animal.latin)
                                .font(.system(size: 10)).italic()
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(cast.count == 1 ? "Today's animal" : "One of today's animals"): \(animal.shortCommon), \(animal.latin)")
                    .accessibilityHint("Shows how this animal is doing")
                    .accessibilityAddTraits(.isButton)
                    // Each hour the next animal arrives with a soft pop (a fade under Reduce Motion).
                    .id(animal.id)
                    .transition(arrival)
                }
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.5) : .spring(response: 0.6, dampingFraction: 0.7),
                       value: hourAnimal?.id)
            .frame(width: width, height: geo.size.height, alignment: .top)
        }
        .scenePadding(.horizontal)
        // Use the whole screen down to its bottom edge; the animal is centred, clear of the rounded corners.
        .padding(.bottom, 4)
        .ignoresSafeArea(.container, edges: .bottom)
    }
}

/// Temperature, weather and the place, in one line of words for VoiceOver.
private struct FaceWeatherLine: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        if let weather = model.weather {
            VStack(spacing: 1) {
                HStack(spacing: 5) {
                    Image(systemName: weather.current.condition.symbol)
                        .symbolRenderingMode(dimmed ? .hierarchical : .multicolor)
                        .foregroundStyle(.white)
                        .font(.title3)
                        .modifier(SymbolChange(symbol: weather.current.condition.symbol))
                    Text(Fmt.temp(weather.current.temperature))
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                        .foregroundStyle(.white)
                        .modifier(NumberChange(value: weather.current.temperature))
                    if let today = weather.today {
                        Text("\(Fmt.temp(today.high)) / \(Fmt.temp(today.low))")
                            .font(.system(.footnote, design: .rounded))
                            .foregroundStyle(.softWhite)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                // A saved forecast says so in words; the symbol beside the temperature still shows the weather.
                Text(model.place.map { "\(weather.isOffline ? "Saved forecast" : weather.current.condition.title) · \($0.name)" }
                     ?? (weather.isOffline ? "Saved forecast" : weather.current.condition.title))
                    .font(.caption2)
                    .foregroundStyle(.softWhite)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label(weather))
        } else {
            Text(model.placeState == .none ? WatchPages.noPlaceMessage
                 : (model.errorMessage != nil && !model.isLoading ? "No weather yet. Swipe up to try again."
                    : (model.placeState == .looking ? "Finding your place…" : "Getting the weather…")))
                .font(.caption2)
                .foregroundStyle(.softWhite)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func label(_ weather: Weather) -> String {
        var parts = ["\(Fmt.temp(weather.current.temperature)), \(weather.current.condition.title)"]
        if let today = weather.today {
            parts.append("high \(Fmt.temp(today.high)), low \(Fmt.temp(today.low))")
        }
        if let place = model.place { parts.append("in \(place.name)") }
        if weather.isOffline { parts.append("saved forecast") }
        return parts.joined(separator: ", ")
    }
}
