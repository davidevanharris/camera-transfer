import SwiftUI
import Charts

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var shownAlert: WeatherAlert?
    /// An hour the person tapped in the hourly strip: the scene shows that hour until they go back to now.
    @State private var previewTime: Date?
    /// An hour held on the day slider (the sun on its arc above the scene). It goes back to now by itself.
    @State private var slideTime: Date?
    /// The height of the header's words and day slider, measured, so the landscape can be lifted clear of the tab bar.
    @State private var headerWordsHeight: CGFloat = 0
    /// Pretend Weather: what the child picked for the picture, or nil for the real weather. Never saved.
    @State private var pretend: PretendWeather.Choice?
    @State private var shownAnimal: Animal?
    @State private var shownDay: DayPoint?
    @Environment(\.scenePhase) private var scenePhase
    var openPlaces: () -> Void
    var openPlan: () -> Void = {}
    /// First-launch welcome: whether location is turned off for this app, and how to ask for the place again.
    var isLocationDenied: () -> Bool = { false }
    var useLocation: () -> Void = {}

    var body: some View {
        NavigationStack {
            Group {
                if let place = model.selectedPlace {
                    if let weather = model.selectedWeather {
                        forecast(place: place, weather: weather)
                    } else if let message = model.errorMessage, !model.isLoading {
                        // Only once a try has ended: a place that is still loading shows the calm loading scene.
                        ErrorScene(message: message) { Task { await model.refresh() } }
                    } else {
                        LoadingScene()
                    }
                } else {
                    // The welcome the first time, then the plain "No place yet" (see FirstLaunch).
                    let start = FirstLaunch.state(hasPlace: false, welcomed: model.welcomed, isFinding: model.isFindingPlace,
                                                  locationDenied: isLocationDenied()) ?? .noPlace
                    if start == .finding {
                        LoadingScene(text: FirstLaunch.findingText)
                    } else {
                        WelcomeView(state: start,
                                    useLocation: { model.setWelcomed(); useLocation() },
                                    search: { model.setWelcomed(); openPlaces() })
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .sheet(item: $shownAlert) { alert in
            AlertDetailView(alert: alert, timeZone: model.selectedWeather?.timeZone ?? .current)
        }
        .sheet(item: $shownAnimal) { animal in
            LearnMoreView(animal: animal)
                .presentationDetents([.large])
        }
        .sheet(item: $shownDay) { day in
            if let weather = model.selectedWeather {
                DayDetailView(day: day, weather: weather, units: model.units)
                    .presentationDetents([.medium, .large])
            }
        }
        // A previewed hour belongs to the place and the moment it was tapped in: go back to now when either changes.
        .onChange(of: model.selectedPlace?.id) { _, _ in previewTime = nil }
        // "Read it to me" stops when the place changes or a sheet opens over the forecast.
        .onChange(of: "\(model.selectedPlace?.id ?? "")|\(shownAlert != nil)|\(shownAnimal != nil)|\(shownDay != nil)") { _, _ in ReadAloud.shared.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { previewTime = nil }
        }
    }

    /// One Forecast card by name. The order comes from Settings.
    @ViewBuilder
    private func card(_ id: String, weather: Weather) -> some View {
        switch id {
        case "animals":
            TimelineView(.everyMinute) { timeline in
                let day = SceneDay.day(real: DailyScene.dayNumber(for: timeline.date), latitude: model.selectedPlace?.latitude,
                                       longitude: model.selectedPlace?.longitude, animal: pretend?.animal)
                let land = DailyScene.landscape(day: day)
                let animals: [Animal] = land.map { DailyScene.animals(day: day, landscape: $0) } ?? []
                MeetAnimalsCard(landscape: land, animals: animals, onLearnMore: { shownAnimal = $0 }, here: weather, units: model.units)
            }
        case "activities": FavoritesCard(weather: weather, openPlan: openPlan)
        case "wear": WearNowCard(weather: weather, units: model.units, hour: previewHour(weather))
        case "rain": NextHoursRainCard(weather: weather, units: model.units)
        case "hourly": HourlyCard(weather: weather, selected: $previewTime)
        case "daily":
            // Today's high beside the usual for this week (TodayVsUsualCard.swift). The two share one stack with no
            // gap, and the usual card brings its own gap when it has something to say, so no room is taken until then.
            VStack(spacing: 0) {
                DailyCard(weather: weather, units: model.units, onSelect: { shownDay = $0 })
                if let place = model.selectedPlace { TodayVsUsualCard(weather: weather, place: place, units: model.units) }
            }
        case "details":
            if let place = model.selectedPlace { DayLengthCard(weather: weather, latitude: place.latitude) }
            DetailGrid(weather: weather, units: model.units)
        default: EmptyView()
        }
    }

    /// The forecast hour the person tapped, while it is still in the list.
    private func previewHour(_ weather: Weather) -> HourPoint? {
        if let slid = DaySlide.hour(at: slideTime, in: weather) { return slid }
        guard let time = previewTime else { return nil }
        return weather.upcomingHours.first { $0.time == time }
    }

    private func forecast(place: Place, weather real: Weather) -> some View {
        // Testing mode can put its own temperature in place of now's.
        let weather = PretendWeather.applying(pretend, to: real)
        let preview = DaySlide.hour(at: slideTime, in: weather) ?? previewTime.flatMap { time in weather.upcomingHours.first { $0.time == time } }
        // Testing mode can also change the picture's mood and light.
        let mood = PretendWeather.mood(pretend, real: preview.map { FrogBrain.mood(for: $0, units: model.units) } ?? FrogBrain.mood(for: weather, units: model.units))
        let palette = MoodPalette.make(mood, isDay: PretendWeather.isDay(pretend, real: preview?.condition.isDay ?? weather.current.condition.isDay))
        // The iPad tab bar floats at the top from iPadOS 18; before that it sits at the bottom.
        let topBar: Bool = { if #available(iOS 18, *) { return true } else { return false } }()

        return GeometryReader { geo in
            if geo.size.width >= 820 {
                // iPad and other wide screens: the scene stays on the left, the details scroll on the right.
                HStack(alignment: .top, spacing: 0) {
                    // The landscape stands on the bottom of the screen with the sky filling everything above it.
                    ScrollView {
                        header(place: place, weather: weather, mood: mood, preview: preview, wide: true,
                               fill: geo.size.height + (topBar ? geo.safeAreaInsets.bottom : 0))
                    }
                    .frame(width: min(geo.size.width * 0.46, 560))
                    .ignoresSafeArea(edges: topBar ? .bottom : [])
                    ScrollView {
                        cards(weather: weather, alerts: weather.alerts)
                            .padding(.top, topBar ? 96 : geo.safeAreaInsets.top + 16)   // clear of the tab bar that floats at the top of an iPad
                            .padding(.bottom, 24)
                    }
                    // Cards fade out as they pass under the tab bar and the clock, so words never run into them.
                    .mask(alignment: .top) {
                        VStack(spacing: 0) {
                            LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: .black, location: 1)],
                                           startPoint: .top, endPoint: .bottom)
                                .frame(height: topBar ? 96 : geo.safeAreaInsets.top + 16)
                            Color.black
                        }
                        .ignoresSafeArea()
                    }
                    .background(palette.sheet.opacity(0.62))
                }
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        header(place: place, weather: weather, mood: mood, preview: preview, wide: false,
                               room: geo.size.height, width: geo.size.width)
                        // The cards sit on a sheet that rises over the bottom of the landscape. The first alerts are
                        // in the header, where the tab bar never covers them. While an hour is previewed the header
                        // leaves them out, so every alert is listed here.
                        cards(weather: weather, alerts: preview == nil || slideTime != nil ? Array(weather.alerts.dropFirst(2)) : weather.alerts)
                            .padding(.top, 18)
                            .padding(.bottom, 96)   // the last line ends above the tab bar that floats over the page
                            .background(palette.sheet.opacity(0.62), in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28))
                            .padding(.top, -22)
                    }
                }
            }
        }
        .background(
            // The weather at the place on screen fills the whole background: its sky, clouds, rain, snow or stars
            // stay put behind the cards, which sit on a see-through sheet.
            SkyScene(mood: mood, isDay: PretendWeather.isDay(pretend, real: preview?.condition.isDay ?? weather.current.condition.isDay), still: model.calmScene)
                .ignoresSafeArea()
                .accessibilityHidden(true)
        )
        .ignoresSafeArea(edges: .top)
        .refreshable { await model.refresh() }
        .environment(\.colorScheme, .dark)
        .environment(\.palette, palette)
    }

    private func cards(weather: Weather, alerts: [WeatherAlert]) -> some View {
        VStack(spacing: 14) {
            PretendWeatherControl(choice: $pretend, placeID: model.selectedPlace?.id ?? "", units: model.units,
                                  realTemperature: model.selectedWeather?.current.temperature ?? weather.current.temperature)
            if weather.isOffline {
                HStack(spacing: 10) {
                    Image(systemName: "wifi.slash")
                    Text("No internet. This is the forecast from \(savedWhen(weather.fetchedAt)).")
                        .font(.subheadline)
                    Spacer(minLength: 4)
                    Button { Task { await model.refresh() } } label: {
                        Text("Try again")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .foregroundStyle(.white)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            ForEach(alerts) { alert in
                Button { shownAlert = alert } label: { AlertBanner(alert: alert) }
                    .buttonStyle(.plain)
            }
            ForEach(model.cardOrder, id: \.self) { id in
                card(id, weather: weather)
                if id == "animals" { LookOutsideCard() }   // the Look Outside diary sits under "Meet today's animals"
            }
            Text("Updated \(Fmt.time(weather.fetchedAt, in: .current)). Weather data: Open-Meteo (CC BY 4.0), RainViewer and the US National Weather Service. \(WindLook.camsCredit) Official warnings are only for places in the United States.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .padding(.vertical, 8)
        }
        .padding(.horizontal, 16)
        // Chart axes show the place's own time, not the phone's.
        .environment(\.timeZone, weather.timeZone)
    }

    private func header(place: Place, weather: Weather, mood: FrogMood, preview: HourPoint?, wide: Bool, fill: CGFloat? = nil,
                        room: CGFloat? = nil, width: CGFloat = 0) -> some View {
        let now = weather.current
        let isDay = PretendWeather.isDay(pretend, real: preview?.condition.isDay ?? now.condition.isDay)
        let palette = MoodPalette.make(mood, isDay: isDay)
        // While the day slider is held, the header keeps its shape (no "Back to now", the alerts stay): it goes back by itself.
        let held = slideTime == nil ? preview : nil
        // Follow the clock so the landscape changes at midnight.
        return TimelineView(.everyMinute) { timeline in
            VStack(spacing: 14) {
              VStack(spacing: 14) {
                // What you need to know first: place, temperature, one sentence, then the details.
                VStack(spacing: 0) {
                    // One tap lists the saved places; sharing lives in Settings, with the other grown-up items.
                    PlaceMenuButton(place: place, openPlaces: openPlaces)

                    Text(Fmt.temp(preview?.temperature ?? now.temperature))
                        .font(.system(size: 88, weight: .regular, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    Text(preview.map { FrogBrain.line(for: $0, in: weather.timeZone) } ?? FrogBrain.line(for: weather, units: model.units))
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                        .frame(maxWidth: 380)
                    if preview == nil, let why = FrogBrain.why(for: weather, units: model.units) {
                        // "Why?" beside the verdict: one short answer from the numbers on the screen (Core/WhyExplainer.swift).
                        WhyButton(answer: why).id(why.id)
                    }
                    // "Read it to me": the place, temperature, this sentence, what to wear and any alert sentence, aloud (UI/ReadItToMe.swift).
                    ReadItButton(id: "forecast", parts: { ReadAloud.forecastParts(place: place, weather: weather, units: model.units, preview: preview) }, onDark: true)
                    Text(preview.map { "Feels like \(Fmt.temp($0.feelsLike)) · Wind \(Int($0.windSpeed.rounded())) \(model.units.windLabel)" } ?? metaLine(weather))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                    if held == nil, let wear = ActivityPlanner.wearLine(weather: weather, units: model.units) {
                        // The thing a family opens the app for, without scrolling: what to put on, and what to take.
                        Label(wear, systemImage: "tshirt")
                            .font(.subheadline.weight(.semibold))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 8)
                            .frame(maxWidth: 380)
                            .accessibilityLabel("What to wear now: \(wear)")
                    }
                    if !wide && held == nil {
                        // On a phone the alert sits here, in view the moment the app opens.
                        ForEach(weather.alerts.prefix(2)) { alert in
                            Button { shownAlert = alert } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                    Text(alert.event).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                                    Image(systemName: "chevron.right").font(.footnote.weight(.bold))
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .frame(minHeight: 44)
                                .background(Color(red: 0.80, green: 0.22, blue: 0.16), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Weather alert: \(alert.event)")
                            .accessibilityHint("Shows the full alert")
                            .padding(.top, 10)
                        }
                    }
                    if held != nil {
                        Button {
                            withAnimation(.easeInOut(duration: 0.3)) { previewTime = nil }
                        } label: {
                            Label("Back to now", systemImage: "arrow.uturn.backward")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(.black.opacity(0.35), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 6)
                    }
                    PretendWeatherBanner(choice: $pretend)
                }
                .foregroundStyle(.white)
                // Keeps the words readable where the shade below fades out.
                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
                .background(alignment: .top) {
                    // A soft shade so the words stay readable on bright skies.
                    LinearGradient(colors: [.black.opacity(0.30), .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .padding(.top, -90)
                        .padding(.bottom, -28)
                        .allowsHitTesting(false)
                }

                if fill != nil { Spacer(minLength: 0) }

                // Slide through the day: a sun (a moon at night) on an arc, above the landscape and outside its touch area.
                DaySliderView(weather: weather, selected: $slideTime, still: model.calmScene)
                    .padding(.horizontal, 16)
              }
              .background(GeometryReader { g in Color.clear.preference(key: HeaderWordsHeightKey.self, value: g.size.height) })
              // Only a real change: writing the same height again (or a hair's difference) redraws the whole screen for nothing.
              .onPreferenceChange(HeaderWordsHeightKey.self) { if abs($0 - headerWordsHeight) > 0.5 { headerWordsHeight = $0 } }
              .zIndex(1)   // in front of the landscape when it slides up, for the eye and for touches

                // One landscape a day, the same for everyone, with one to three of its animals.
                let day = SceneDay.day(real: DailyScene.dayNumber(for: timeline.date), latitude: model.selectedPlace?.latitude,
                                       longitude: model.selectedPlace?.longitude, animal: pretend?.animal)
                let land = DailyScene.landscape(day: day)
                let animals: [Animal] = land.map { DailyScene.animals(day: day, landscape: $0) } ?? []
                LandscapeView(landscape: land, animals: animals, mood: mood, isDay: isDay, day: day,
                              onSelect: { shownAnimal = $0 },
                              lift: HomeLayout.sceneLift(room: room, width: width, wordsHeight: headerWordsHeight))
                    .task(id: animals.map(\.id)) { model.markSeen(animals) }
            }
            .padding(.top, 56)
            .frame(maxWidth: .infinity, minHeight: fill, alignment: .top)
            .environment(\.palette, palette)
        }
    }

    /// "today at 3:04 PM" or "Thursday at 3:04 PM".
    private func savedWhen(_ date: Date) -> String {
        let day = Calendar.current.isDateInToday(date) ? "today" : date.formatted(.dateTime.weekday(.wide))
        return "\(day) at \(Fmt.time(date, in: .current))"
    }

    /// "Sunny · High 81° · Low 62° · Feels like 78°"
    private func metaLine(_ weather: Weather) -> String {
        var parts = [weather.current.condition.title]
        if let today = weather.today {
            parts.append("High \(Fmt.temp(today.high))")
            parts.append("Low \(Fmt.temp(today.low))")
        }
        parts.append("Feels like \(Fmt.temp(weather.current.feelsLike))")
        return parts.joined(separator: " · ")
    }
}

// MARK: - Cards

struct Card<Content: View>: View {
    var title: String
    var symbol: String
    @ViewBuilder var content: Content
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.secondary)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .foregroundStyle(.white)
    }
}

struct AlertBanner: View {
    var alert: WeatherAlert
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(FrogBrain.kidAlertLine).font(.subheadline.weight(.semibold))
                Text(alert.event).font(.headline)
                Text(alert.sender).font(.footnote).opacity(0.85)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.bold))
        }
        .padding(14)
        .foregroundStyle(.white)
        .background(Color(red: 0.80, green: 0.22, blue: 0.16), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows the full alert")
    }
}

struct AlertDetailView: View {
    var alert: WeatherAlert
    var timeZone: TimeZone
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Label(FrogBrain.kidAlertLine, systemImage: "person.2.fill")
                        .font(.body.weight(.semibold))
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Text(alert.headline).font(.headline)
                    if let expires = alert.expires {
                        Text("Until \(Fmt.weekday(expires, in: timeZone, midSentence: true)) at \(Fmt.time(expires, in: timeZone))")
                            .foregroundStyle(.secondary)
                    }
                    if !alert.instruction.isEmpty {
                        Text("What to do (from \(alert.sender))").font(.subheadline.weight(.semibold))
                        Text(alert.instruction)
                    }
                    Text("Details").font(.subheadline.weight(.semibold))
                    Text(alert.description)
                    Text("Issued by \(alert.sender).").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle(alert.event)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct NextHoursRainCard: View {
    var weather: Weather
    var units: Units

    var body: some View {
        let points = weather.minutely
        let total = points.reduce(0) { $0 + $1.precipitation }
        Card(title: "Next 2 hours", symbol: "umbrella.fill") {
            if points.isEmpty || total < 0.0005 {
                Text("No rain or snow expected in the next 2 hours.").font(.body)
            } else {
                Chart(points) { point in
                    BarMark(x: .value("Time", point.time),
                            y: .value("Amount", point.precipitation),
                            width: .fixed(18))
                        .foregroundStyle(Color(red: 0.45, green: 0.78, blue: 1.0))
                        .cornerRadius(3)
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .minute, count: 30)) { _ in
                        AxisValueLabel(format: .dateTime.hour().minute())
                    }
                }
                .chartYAxis(.hidden)
                .frame(height: 80)
                .accessibilityLabel("Rain in the next 2 hours: \(Fmt.precip(total, units: units)) in total")
                Text("Total: \(Fmt.precip(total, units: units))").font(.footnote).opacity(0.8)
            }
        }
    }
}

struct HourlyCard: View {
    var weather: Weather
    /// The hour being previewed in the scene, if any.
    @Binding var selected: Date?

    var body: some View {
        let hours = Array(weather.upcomingHours.prefix(24))
        // The chance row only takes up room when some hour has a chance worth showing.
        let showsChance = hours.contains { $0.precipProbability >= 20 }
        Card(title: "Hourly", symbol: "clock") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(hours.enumerated()), id: \.element.id) { index, hour in
                        // The chip for the hour the scene is showing: "Now" unless another hour was tapped.
                        let isOn = selected == hour.time || (index == 0 && selected == nil)
                        Button {
                            withAnimation(.easeInOut(duration: 0.3)) {
                                selected = (index == 0 || selected == hour.time) ? nil : hour.time
                            }
                        } label: {
                        VStack(spacing: 6) {
                            Text(index == 0 ? "Now" : Fmt.hour(hour.time, in: weather.timeZone))
                                .font(.footnote.weight(.semibold))
                            Image(systemName: hour.condition.symbol)
                                .symbolRenderingMode(.multicolor)
                                .font(.title3)
                                .frame(minHeight: 26)
                            if showsChance {
                                Text(hour.precipProbability >= 20 ? "\(Int(hour.precipProbability))%" : " ")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color(red: 0.72, green: 0.91, blue: 1.0))
                            }
                            Text(Fmt.temp(hour.temperature)).font(.body.weight(.medium))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 6)
                        .frame(minWidth: 44)
                        .background(isOn ? Color.white.opacity(0.22) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(index == 0 ? "Shows the scene for now" : "Shows the scene for this hour")
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                        .accessibilityLabel("\(index == 0 ? "Now" : Fmt.hour(hour.time, in: weather.timeZone)). \(hour.condition.title), \(Fmt.temp(hour.temperature)).\(hour.precipProbability >= 10 ? " Chance of rain or snow \(Int(hour.precipProbability)) percent." : "")")
                    }
                }
                .padding(.vertical, 2)
            }
            if hours.count > 2 {
                Text("Temperature").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.75))
                Chart(hours) { hour in
                    LineMark(x: .value("Time", hour.time), y: .value("Temperature", hour.temperature))
                        .foregroundStyle(Color(red: 1.0, green: 0.80, blue: 0.36))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartYAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine().foregroundStyle(.white.opacity(0.2))
                        AxisValueLabel {
                            if let v = value.as(Double.self) { Text(Fmt.temp(v)).foregroundStyle(.white.opacity(0.85)) }
                        }
                    }
                }
                .chartXAxis(.hidden)
                .frame(height: 70)
                .accessibilityLabel("Temperature over the next 24 hours")
                Text("Chance of rain or snow").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.75))
                Chart(hours) { hour in
                    AreaMark(x: .value("Time", hour.time), y: .value("Chance", hour.precipProbability))
                        .foregroundStyle(Color(red: 0.45, green: 0.78, blue: 1.0).opacity(0.35))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Time", hour.time), y: .value("Chance", hour.precipProbability))
                        .foregroundStyle(Color(red: 0.55, green: 0.85, blue: 1.0))
                        .interpolationMethod(.monotone)
                }
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(values: [0, 50, 100]) { value in
                        AxisGridLine().foregroundStyle(.white.opacity(0.2))
                        AxisValueLabel {
                            if let v = value.as(Int.self) { Text("\(v)%").foregroundStyle(.white.opacity(0.85)) }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                        AxisValueLabel(format: .dateTime.hour()).foregroundStyle(.white.opacity(0.85))
                    }
                }
                .frame(height: 90)
                .accessibilityLabel("Chance of rain or snow over the next 24 hours")
            }
        }
    }
}

struct DailyCard: View {
    var weather: Weather
    var units: Units
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Opens the day hour by hour (the Forecast screen presents the sheet).
    var onSelect: (DayPoint) -> Void = { _ in }

    var body: some View {
        let days = weather.daily
        let minLow = days.map(\.low).min() ?? 0
        let maxHigh = days.map(\.high).max() ?? 1
        Card(title: ForecastCards.dailyTitle(days: days.count), symbol: "calendar") {
            VStack(spacing: 0) {
                ForEach(days) { day in
                    Button { onSelect(day) } label: {
                    HStack(spacing: 10) {
                        Text(Fmt.weekday(day.date, in: weather.timeZone))
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(minWidth: 64, alignment: .leading)
                        VStack(spacing: 0) {
                            Image(systemName: day.condition.symbol)
                                .symbolRenderingMode(.multicolor)
                                .font(.title3)
                            if day.precipProbability >= 20 {
                                Text("\(Int(day.precipProbability))%")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color(red: 0.55, green: 0.85, blue: 1.0))
                            }
                        }
                        .frame(minWidth: 40)
                        Text(Fmt.temp(day.low))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(minWidth: 44, alignment: .trailing)
                        if typeSize.isAccessibilitySize {
                            Spacer(minLength: 0)
                        } else {
                            RangeBar(low: day.low, high: day.high, minLow: minLow, maxHigh: maxHigh)
                                .frame(height: 6)
                        }
                        Text(Fmt.temp(day.high))
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(minWidth: 44, alignment: .trailing)
                    }
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows this day hour by hour")
                    .accessibilityLabel("\(Fmt.weekday(day.date, in: weather.timeZone)). \(day.condition.title). High \(Fmt.temp(day.high)), low \(Fmt.temp(day.low)).\(day.precipProbability >= 10 ? " Chance of rain or snow \(Int(day.precipProbability)) percent." : "")")
                    if day.id != days.last?.id {
                        Divider().overlay(.white.opacity(0.2))
                    }
                }
            }
        }
    }
}

/// One day in full: the numbers, what it is good for, and every hour.
struct DayDetailView: View {
    var day: DayPoint
    var weather: Weather
    var units: Units
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let zone = weather.timeZone
        let calendar = ActivityPlanner.calendar(for: weather)
        let cutoff = weather.current.time.addingTimeInterval(-3600)
        let hours = weather.hourly.filter { $0.time > cutoff && calendar.isDate($0.time, inSameDayAs: day.date) }
        let picks = ActivityPlanner.best(on: day.date, weather: weather, units: units)
        NavigationStack {
            List {
                Section {
                    LabeledContent("High and low", value: "\(Fmt.temp(day.high)) / \(Fmt.temp(day.low))")
                    LabeledContent("Chance of rain or snow", value: "\(Int(day.precipProbability))%")
                    LabeledContent("Rain", value: Fmt.precip(day.precipSum, units: units))
                    if day.snowSum >= 0.05 {
                        LabeledContent("Snow", value: Fmt.snow(day.snowSum, units: units))
                    }
                    LabeledContent("Wind up to", value: "\(Int(day.windMax.rounded())) \(units.windLabel)")
                    LabeledContent("Highest UV index", value: "\(Int(day.uvMax.rounded()))")
                    if day.hasSunTimes {
                        LabeledContent("Sunrise", value: Fmt.time(day.sunrise, in: zone))
                        LabeledContent("Sunset", value: Fmt.time(day.sunset, in: zone))
                    }
                } header: {
                    Text(day.condition.title)
                }

                if !picks.isEmpty {
                    Section {
                        ForEach(picks) { pick in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 10) {
                                    Label(pick.activity.name, systemImage: pick.activity.symbol)
                                    Spacer(minLength: 8)
                                    Text("\(Fmt.hour(pick.window.start, in: zone)) to \(Fmt.hour(pick.window.end, in: zone))")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    RatingBadge(score: pick.window.score)
                                }
                                // What the forecast cannot tell us (water temperature, snow conditions and so on).
                                if let caveat = ActivityPlanner.caveat(for: pick.activity) {
                                    Text(caveat).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    } header: {
                        Text("Good for")
                    } footer: {
                        Text("These are ideas from the forecast. See Plan for every activity.")
                    }
                }

                if !hours.isEmpty {
                    Section("Hour by hour") {
                        ForEach(hours) { hour in
                            HStack(spacing: 8) {
                                Text(Fmt.hour(hour.time, in: zone))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                    .frame(minWidth: 70, alignment: .leading)
                                Image(systemName: hour.condition.symbol)
                                    .symbolRenderingMode(.multicolor)
                                    .frame(minWidth: 30)
                                    .accessibilityHidden(true)
                                Text(hour.condition.title)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if hour.precipProbability >= 20 {
                                    Text("\(Int(hour.precipProbability))%")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.blue)
                                        .accessibilityLabel("Chance of rain or snow \(Int(hour.precipProbability)) percent")
                                }
                                Text(Fmt.temp(hour.temperature))
                                    .fontWeight(.medium)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                    .frame(minWidth: 48, alignment: .trailing)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .navigationTitle(Fmt.longDay(day.date, in: zone))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct RangeBar: View {
    var low: Double
    var high: Double
    var minLow: Double
    var maxHigh: Double

    var body: some View {
        GeometryReader { geo in
            let span = max(maxHigh - minLow, 1)
            let start = (low - minLow) / span
            let end = (high - minLow) / span
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18))
                Capsule()
                    .fill(LinearGradient(colors: [Color(red: 0.45, green: 0.80, blue: 1.0), Color(red: 1.0, green: 0.78, blue: 0.30)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(6, geo.size.width * (end - start)))
                    .offset(x: geo.size.width * start)
            }
        }
    }
}

/// What to put on for a walk right now, straight on the Forecast screen.
struct WearNowCard: View {
    var weather: Weather
    var units: Units
    /// An hour picked in the hourly strip. Nil means now.
    var hour: HourPoint? = nil

    var body: some View {
        if let shown = hour ?? weather.upcomingHours.first, let walk = Activity.all.first(where: { $0.id == "walk" }) {
            let items = ActivityPlanner.outfit(for: walk, hour: shown, units: units)
            let title = hour == nil ? "What to wear now" : "What to wear at \(Fmt.hour(shown.time, in: weather.timeZone)) \(Fmt.dayPart(shown.time, in: weather.timeZone).lowercased())"
            Card(title: title, symbol: "tshirt") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        Label(item, systemImage: "checkmark")
                            .font(.subheadline)
                    }
                    if hour == nil {
                        let later = ActivityPlanner.hoursLater(in: weather)
                        let bring = ActivityPlanner.bringLater(now: shown, later: later.hours, units: units, zone: weather.timeZone)
                        Text(later.tonight ? "Bring for tonight" : "Bring for later today")
                            .font(.headline)
                            .padding(.top, 6)
                            .accessibilityAddTraits(.isHeader)
                        if bring.isEmpty {
                            Label(later.tonight ? "Nothing extra. The next few hours look much like now." : "Nothing extra. The rest of today looks much like now.",
                                  systemImage: "checkmark")
                                .font(.subheadline)
                        } else {
                            ForEach(Array(bring.enumerated()), id: \.offset) { _, item in
                                Label(item, systemImage: "plus")
                                    .font(.subheadline)
                            }
                        }
                    }
                    Text("For a walk outside. These are ideas from the forecast.")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
        }
    }
}

/// Shown while the first forecast loads: the landscape without animals, so the screen never looks blank.
struct LoadingScene: View {
    var text = "Getting the weather…"
    var body: some View {
        let palette = MoodPalette.make(.cloudy, isDay: true)
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
            Text(text)
                .font(.headline)
                .foregroundStyle(.white)
            Spacer(minLength: 0)
            LandscapeView(landscape: nil, animals: [], mood: .cloudy)
                .accessibilityHidden(true)
        }
        .padding(.top, 140)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            SkyScene(mood: .cloudy, isDay: true, still: true)
                .ignoresSafeArea()
        }
        .background(palette.ground[2].ignoresSafeArea())
        .environment(\.palette, palette)
    }
}

/// Shown when the forecast could not be fetched and nothing is saved: the same sky and hills as loading.
struct ErrorScene: View {
    var message: String
    var retry: () -> Void

    var body: some View {
        let palette = MoodPalette.make(.cloudy, isDay: true)
        VStack(spacing: 14) {
            VStack(spacing: 10) {
                Image(systemName: "wifi.slash")
                    .font(.largeTitle)
                    .accessibilityHidden(true)
                Text("We can't get the weather right now")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(.body)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            .frame(maxWidth: 380)
            .padding(.horizontal, 24)
            Button(action: retry) {
                Text("Try again")
                    .font(.headline)
                    .foregroundStyle(Color(red: 0.12, green: 0.20, blue: 0.30))
                    .padding(.horizontal, 24)
                    .frame(minHeight: 48)
                    .background(.white, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
            Spacer(minLength: 0)
            LandscapeView(landscape: nil, animals: [], mood: .cloudy)
                .accessibilityHidden(true)
        }
        .padding(.top, 140)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            SkyScene(mood: .cloudy, isDay: true, still: true)
                .ignoresSafeArea()
        }
        .background(palette.ground[2].ignoresSafeArea())
        .environment(\.palette, palette)
    }
}

// MARK: - Detail tiles

struct DetailGrid: View {
    var weather: Weather
    var units: Units

    @Environment(\.dynamicTypeSize) private var typeSize

    /// Tiles line up along their tops; at the largest text sizes each tile gets the full width.
    private var columns: [GridItem] {
        typeSize.isAccessibilitySize
            ? [GridItem(.flexible(), spacing: 14, alignment: .top)]
            : [GridItem(.adaptive(minimum: 150), spacing: 14, alignment: .top)]
    }

    var body: some View {
        let now = weather.current
        let hour = weather.upcomingHours.first
        let phase = Moon.phase(on: now.time)
        LazyVGrid(columns: columns, spacing: 14) {
            if let air = weather.air {
                Tile(title: "Air quality", symbol: "aqi.medium",
                     value: "\(Int(air.usAQI.rounded()))", note: "\(air.category) (US AQI)")
            }
            Tile(title: "Feels like", symbol: "thermometer.medium",
                 value: Fmt.temp(now.feelsLike), note: feelsNote)
            if let today = weather.today, let hour {
                Tile(title: "UV index", symbol: "sun.max",
                     value: "\(Int(hour.uvIndex.rounded()))",
                     note: uvNote(peak: today.uvMax))
            }
            Tile(title: "Wind", symbol: "wind",
                 value: "\(Int(now.windSpeed.rounded())) \(units.windLabel)",
                 note: WindLook.note(speed: now.windSpeed, direction: now.windDirection, gusts: now.windGusts, units: units))
            Tile(title: "Humidity", symbol: "humidity",
                 value: "\(Int(now.humidity.rounded()))%",
                 note: hour.map { "Dew point \(Fmt.temp($0.dewPoint))" } ?? "")
            if let hour {
                Tile(title: "Visibility", symbol: "eye",
                     value: Fmt.visibility(hour.visibilityMeters, units: units), note: "How far you can see")
            }
            Tile(title: "Pressure", symbol: "gauge.medium",
                 value: Fmt.pressure(now.pressureHPa, units: units), note: "Sea level")
            if let today = weather.today {
                if today.hasSunTimes {
                    Tile(title: "Sunrise", symbol: "sunrise",
                         value: Fmt.time(today.sunrise, in: weather.timeZone),
                         note: "Sunset \(Fmt.time(today.sunset, in: weather.timeZone))")
                    if weather.current.time < today.sunset {   // not after dark, when it has already been and gone
                        Tile(title: "Golden hour", symbol: "camera",
                             value: Fmt.time(goldenStart(today), in: weather.timeZone),
                             note: goldenNote(today))
                    }
                }
                Tile(title: today.snowSum >= 0.05 ? "Rain and snow today" : "Rain today", symbol: "drop",
                     value: Fmt.precip(today.precipSum, units: units),
                     note: "\(Int(today.precipProbability))% chance")
                if snowAhead >= 0.05 {
                    Tile(title: "Snow", symbol: "snowflake",
                         value: Fmt.snow(today.snowSum, units: units),
                         note: "\(Fmt.snow(snowAhead, units: units)) over the next 3 days")
                }
            }
            Tile(title: "Moon", symbol: Moon.symbol(for: phase),
                 value: "\(Int((Moon.illumination(for: phase) * 100).rounded()))% lit",
                 note: Moon.name(for: phase))
            if let stars = ActivityPlanner.stargazing(hours: weather.hours(ahead: 24),
                                                      moonLit: Moon.illumination(for: phase)) {
                Tile(title: "Stargazing tonight", symbol: "sparkles", value: stars.rating, note: stars.reason)
            }
            if let air = weather.air, air.hasPollen {
                Tile(title: "Pollen", symbol: "leaf",
                     value: pollenLevel(air),
                     note: "Grass, birch, ragweed")
            }
            GlossaryWordsTile()   // tap-a-word glossary: Weather, Climate, Forecast, Radar
        }
    }

    /// Why it feels different from the thermometer reading.
    private var feelsNote: String {
        let now = weather.current
        let gap = now.feelsLike - now.temperature
        let threshold: Double = units == .imperial ? 3 : 1.7
        if gap <= -threshold { return "Wind makes it feel colder than \(Fmt.temp(now.temperature))" }
        if gap >= threshold { return "Humidity makes it feel warmer than \(Fmt.temp(now.temperature))" }
        return "About the same as the air temperature"
    }

    /// When the UV index is 3 or more today.
    private func uvNote(peak: Double) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = weather.timeZone
        let strong = weather.hours(ahead: 24).filter {
            calendar.isDate($0.time, inSameDayAs: weather.current.time) && $0.uvIndex >= 3
        }
        guard let first = strong.first, let last = strong.last else {
            return "Low for the rest of today (peak \(Int(peak.rounded())))"
        }
        return "3 or more from \(Fmt.hour(first.time, in: weather.timeZone)) to \(Fmt.hour(last.time.addingTimeInterval(3600), in: weather.timeZone))"
    }

    /// The warm, low light photographers like: roughly the hour after sunrise and before sunset.
    private func goldenStart(_ today: DayPoint) -> Date {
        weather.current.time < today.sunrise.addingTimeInterval(3600) ? today.sunrise : today.sunset.addingTimeInterval(-3600)
    }

    private func goldenNote(_ today: DayPoint) -> String {
        if weather.current.time < today.sunrise.addingTimeInterval(3600) {
            return "For about an hour after sunrise"
        }
        return "Until sunset at \(Fmt.time(today.sunset, in: weather.timeZone)), then blue hour"
    }

    private var snowAhead: Double {
        weather.daily.prefix(3).reduce(0) { $0 + $1.snowSum }
    }

    private func pollenLevel(_ air: AirQuality) -> String {
        let peak = max(air.grassPollen ?? 0, air.birchPollen ?? 0, air.ragweedPollen ?? 0)
        switch peak {
        case ..<1: return "None"
        case ..<20: return "Low"
        case ..<80: return "Moderate"
        default: return "High"
        }
    }
}

struct Tile: View {
    var title: String
    var symbol: String
    var value: String
    var note: String
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // A title that is a glossary word has a dotted underline, and the tile opens its meaning (GlossarySheet.swift).
            Label { GlossaryWordText(text: title, dotted: !Glossary.terms(forTile: title).isEmpty) } icon: { Image(systemName: symbol) }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.secondary)
            Text(value)
                .font(.title2.weight(.semibold))
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            if !note.isEmpty {
                Text(note).font(.footnote).foregroundStyle(.white.opacity(0.85))
            }
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .padding(14)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
        .glossaryWords(Glossary.terms(forTile: title))
    }
}

/// The measured height of the Forecast header's words and day slider.
private struct HeaderWordsHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Phone layout sums for the Forecast header.
enum HomeLayout {
    /// How far the landscape slides up under the words so that, before any scrolling, the animals' ground stands
    /// above the tab bar that floats over the bottom of the screen. `room` is the height above the tab bar. The
    /// picture's top (sky and far trees) may go behind the words, never more than 38% of it.
    static func sceneLift(room: CGFloat?, width: CGFloat, wordsHeight: CGFloat) -> CGFloat {
        guard let room, room > 0, width > 0, wordsHeight > 0 else { return 0 }
        let picture = width / 1.5
        // top padding + words + gap + caption pill and its gap + picture + the room kept for name tags under it
        let bottom = 56 + wordsHeight + 14 + 34 + picture + LandscapeView.tagRoom
        return min(max(0, bottom - room), picture * 0.38)
    }
}
