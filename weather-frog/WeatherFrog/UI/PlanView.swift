import SwiftUI
import Charts

/// Outdoor planner: for each activity, the best times in the next two days and what to wear.
struct PlanView: View {
    @Environment(AppModel.self) private var model
    @State private var addingActivity = false

    var body: some View {
        NavigationStack {
            Group {
                if let weather = model.selectedWeather, let place = model.selectedPlace {
                    list(weather: weather, place: place)
                } else {
                    ContentUnavailableView("No forecast yet", systemImage: "figure.hiking",
                                           description: Text("Once a forecast loads, the best times for each activity show here."))
                }
            }
            .navigationTitle("Plan")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { addingActivity = true } label: {
                        Label("Add your own activity", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $addingActivity) {
                AddActivityView()
            }
        }
    }

    private struct Row: Identifiable {
        let activity: Activity
        let scores: [ActivityPlanner.HourScore]
        let windows: [ActivityPlanner.Window]
        var id: String { activity.id }
        var best: Double { windows.map(\.score).max() ?? scores.map(\.score).max() ?? 0 }
    }

    private func list(weather: Weather, place: Place) -> some View {
        let rows = model.allActivities.map { activity -> Row in
            let scores = ActivityPlanner.scores(activity, weather: weather, units: model.units)
            return Row(activity: activity, scores: scores,
                       windows: ActivityPlanner.windows(from: scores, calendar: ActivityPlanner.calendar(for: weather)))
        }
        let good = rows.filter { !$0.windows.isEmpty }.sorted { $0.best > $1.best }
        let fair = rows.filter { $0.windows.isEmpty && $0.best >= 45 }.sorted { $0.best > $1.best }
        let poor = rows.filter { $0.windows.isEmpty && $0.best < 45 }.sorted { $0.best > $1.best }

        return List {
            if !good.isEmpty {
                Section {
                    ForEach(good) { row in
                        link(row, weather: weather)
                    }
                } header: {
                    Text("Good today and tomorrow in \(place.name)")
                } footer: {
                    Text("Next 2 days, best first.")
                }
            }
            if !fair.isEmpty {
                Section("Possible, but not ideal") {
                    ForEach(fair) { row in
                        link(row, weather: weather)
                    }
                }
            }
            if !poor.isEmpty {
                Section("Not good in the next 2 days") {
                    ForEach(poor) { row in
                        link(row, weather: weather)
                    }
                }
            }
        }
    }

    private func link(_ row: Row, weather: Weather) -> some View {
        NavigationLink {
            ActivityDetailView(activity: row.activity, scores: row.scores, windows: row.windows, weather: weather)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: row.activity.symbol)
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(row.activity.name).font(.body.weight(.medium))
                        if model.isFavorite(row.activity) {
                            Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow)
                                .accessibilityLabel("Pinned")
                        }
                    }
                    Text(subtitle(row, weather: weather))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                RatingBadge(score: row.best)
            }
            .accessibilityElement(children: .combine)
        }
        .swipeActions(edge: .trailing) {
            if model.isCustom(row.activity) {
                Button("Delete", role: .destructive) {
                    model.removeCustomActivity(id: row.activity.id)
                }
            }
        }
        .swipeActions(edge: .leading) {
            Button {
                model.toggleFavorite(row.activity)
            } label: {
                Label(model.isFavorite(row.activity) ? "Unpin" : "Pin",
                      systemImage: model.isFavorite(row.activity) ? "star.slash.fill" : "star.fill")
            }
            .tint(Color(hex: 0x9A5B00))   // dark amber: the white title stays readable, unlike on yellow
        }
    }

    private func subtitle(_ row: Row, weather: Weather) -> String {
        if let first = row.windows.max(by: { $0.score < $1.score }) {
            return ActivityPlanner.describe(first, in: weather.timeZone)
        }
        // The same hours as the activity's own page, so both name the same reason.
        let reasons = row.scores.compactMap(\.limit)
        let common = Dictionary(grouping: reasons, by: { $0 }).max { $0.value.count < $1.value.count }?.key
        return common.map { "No good time. Main reason: \($0.lowercased())." } ?? "No good time in the next 2 days."
    }
}

struct RatingBadge: View {
    var score: Double

    var body: some View {
        Text(ActivityPlanner.rating(score))
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .foregroundStyle(.white)
            .background(color, in: Capsule())
    }

    private var color: Color {
        switch score {
        case 85...: return Color(hex: 0x1E7A47)
        case 65...: return Color(hex: 0x16707D)
        case 45...: return Color(hex: 0x9A5B00)
        default: return Color(hex: 0x6B6B73)
        }
    }
}

struct ActivityDetailView: View {
    var activity: Activity
    var scores: [ActivityPlanner.HourScore]
    var windows: [ActivityPlanner.Window]
    var weather: Weather
    @Environment(AppModel.self) private var model
    /// The day column grows with the text size, so "Today" is never cut off.
    @ScaledMetric(relativeTo: .body) private var dayWidth: CGFloat = 64

    /// The hour the clothing advice is for: the start of the best window, or right now.
    private var outfitHour: HourPoint? {
        let hours = weather.upcomingHours
        if let best = windows.max(by: { $0.score < $1.score }),
           let match = hours.first(where: { $0.time >= best.start }) {
            return match
        }
        return hours.first
    }

    var body: some View {
        List {
            Section("Best times") {
                if windows.isEmpty {
                    Text(noWindowText).foregroundStyle(.secondary)
                } else {
                    ForEach(windows) { window in
                        HStack {
                            Text(ActivityPlanner.describe(window, in: weather.timeZone))
                            Spacer()
                            RatingBadge(score: window.score)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }

            Section {
                ForEach(ActivityPlanner.week(activity, weather: weather, units: model.units)) { pick in
                    HStack {
                        Text(Fmt.weekday(pick.day, in: weather.timeZone))
                            .frame(width: dayWidth, alignment: .leading)
                        if let window = pick.window {
                            Text("\(Fmt.hour(window.start, in: weather.timeZone)) to \(Fmt.hour(window.end, in: weather.timeZone))")
                                .foregroundStyle(.secondary)
                            Spacer()
                            RatingBadge(score: window.score)
                        } else {
                            Text("No good time").foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("This week")
            } footer: {
                Text("The best stretch on each day. Forecasts further out are less certain.")
            }

            Section("Hour by hour") {
                Chart(scores) { item in
                    BarMark(x: .value("Time", item.time, unit: .hour), y: .value("Score", item.score))
                        .foregroundStyle(barColor(item.score))
                }
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(values: [0, 50, 100])
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.hour())
                    }
                }
                .frame(height: 140)
                .overlay {
                    // An empty grid says nothing: say it in words.
                    if !scores.contains(where: { $0.score > 0 }) {
                        Text("No good hours in this stretch.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .environment(\.timeZone, weather.timeZone)   // the place's clock, like the rows above
                .accessibilityLabel("How good each of the next \(scores.count) hours is for \(activity.name.lowercased())")
            }

            if let hour = outfitHour {
                Section {
                    ForEach(ActivityPlanner.outfit(for: activity, hour: hour, units: model.units), id: \.self) { item in
                        Label(item, systemImage: "checkmark.circle")
                    }
                } header: {
                    Text("What to wear and bring")
                } footer: {
                    Text("For \(Fmt.weekday(hour.time, in: weather.timeZone, midSentence: true)) at \(Fmt.hour(hour.time, in: weather.timeZone)): \(hour.condition.title.lowercased()), feels like \(Fmt.temp(hour.feelsLike)). General suggestions from the forecast. \(ActivityPlanner.caveat(for: activity) ?? "")")
                }
            }
        }
        .navigationTitle(activity.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    model.toggleFavorite(activity)
                } label: {
                    Image(systemName: model.isFavorite(activity) ? "star.fill" : "star")
                }
                .accessibilityLabel(model.isFavorite(activity) ? "Unpin from Forecast" : "Pin to Forecast")
            }
        }
    }

    private var noWindowText: String {
        let reasons = scores.compactMap(\.limit)
        let common = Dictionary(grouping: reasons, by: { $0 }).max { $0.value.count < $1.value.count }?.key
        if let common {
            return "No good time in the next 2 days. Main reason: \(common.lowercased())."
        }
        return "No good time in the next 2 days."
    }

    private func barColor(_ score: Double) -> Color {
        switch score {
        case 85...: return Color(red: 0.13, green: 0.62, blue: 0.38)
        case 65...: return Color(red: 0.16, green: 0.62, blue: 0.68)
        case 45...: return Color(red: 0.90, green: 0.62, blue: 0.14)
        default: return Color(red: 0.70, green: 0.70, blue: 0.73)
        }
    }
}

/// A short form for describing an activity of your own.
struct AddActivityView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var low: Double = 50
    @State private var high: Double = 80
    @State private var rain: Double = 0.6
    @State private var daylightOnly = true
    @State private var started = false

    var body: some View {
        let degree = model.units == .imperial ? "°F" : "°C"
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("For example, skateboarding", text: $name)
                }
                Section {
                    Stepper("Coldest: \(Int(low))\(degree)", value: $low, in: -40...(high - 1), step: 1)
                    // 130°F or 55°C at most.
                    Stepper("Warmest: \(Int(high))\(degree)", value: $high, in: (low + 1)...(model.units == .imperial ? 130 : 55), step: 1)
                } header: {
                    Text("Comfortable temperatures")
                } footer: {
                    Text("How it feels outside, with wind and humidity counted in.")
                }
                Section("Rain") {
                    Picker("Rain matters", selection: $rain) {
                        Text("A little").tag(0.3)
                        Text("Somewhat").tag(0.6)
                        Text("A lot").tag(1.0)
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Toggle("Daylight only", isOn: $daylightOnly)
                }
            }
            .navigationTitle("Your own activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        model.addCustomActivity(name: name,
                                                low: CustomActivity.fahrenheit(low, from: model.units),
                                                high: CustomActivity.fahrenheit(high, from: model.units),
                                                rain: rain, daylightOnly: daylightOnly)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                // Start from a sensible range in the person's own units.
                guard !started else { return }
                started = true
                if model.units == .metric {
                    low = 10
                    high = 27
                }
            }
        }
    }
}

/// Pinned activities on the forecast screen: the best time for each in the next day.
struct FavoritesCard: View {
    var weather: Weather
    var openPlan: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let favorites = model.allActivities.filter { model.isFavorite($0) }
        if !favorites.isEmpty {
            Button(action: openPlan) {
                Card(title: "Next good times", symbol: "figure.hiking") {
                    VStack(spacing: 10) {
                        ForEach(favorites) { activity in
                            let scores = Array(ActivityPlanner.scores(activity, weather: weather, units: model.units).prefix(24))
                            let best = ActivityPlanner.windows(from: scores, limit: 1, calendar: ActivityPlanner.calendar(for: weather)).first
                            HStack(spacing: 10) {
                                Image(systemName: activity.symbol).frame(width: 26)
                                Text(activity.name).font(.body.weight(.medium))
                                Spacer(minLength: 8)
                                if let best {
                                    Text(ActivityPlanner.describe(best, in: weather.timeZone))
                                        .font(.subheadline)
                                        .multilineTextAlignment(.trailing)
                                    RatingBadge(score: best.score)
                                } else {
                                    Text("Not in the next day").font(.subheadline).foregroundStyle(.white.opacity(0.75))
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the planner")
        }
    }
}
