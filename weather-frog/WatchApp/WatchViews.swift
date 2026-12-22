import SwiftUI
import UIKit

/// Four pages, swiped with the Digital Crown: Now, What to wear, Next hours, About.
struct WatchRootView: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        NavigationStack {
            TabView {
                NowPage()
                WearPage()
                HoursPage()
                AboutPage()
            }
            .tabViewStyle(.verticalPage)
            .navigationDestination(for: String.self) { id in
                if let animal = AnimalLibrary.animal(id: id) {
                    AnimalCardView(animal: animal)
                }
            }
        }
    }
}

// MARK: - Now

struct NowPage: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if let place = model.place, let weather = model.weather {
                    Text(place.name)
                        .font(.headline)
                        .lineLimit(2)
                    HStack(alignment: .center, spacing: 6) {
                        Image(systemName: weather.current.condition.symbol)
                            .symbolRenderingMode(.multicolor)
                            .font(.title2)
                            .accessibilityHidden(true)
                        Text(Fmt.temp(weather.current.temperature))
                            .font(.system(size: 40, weight: .semibold, design: .rounded))
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(Fmt.temp(weather.current.temperature)), \(weather.current.condition.title)")
                    Text(FrogBrain.line(for: weather, units: model.units, onWatch: true))
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                    if let today = weather.today {
                        Text("High \(Fmt.temp(today.high))  Low \(Fmt.temp(today.low))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    TimelineView(.everyMinute) { timeline in
                        if let animal = model.todayAnimals(at: timeline.date).first {
                            NavigationLink(value: animal.id) {
                                AnimalRow(animal: animal)
                            }
                            .accessibilityHint("Shows how this animal is doing")
                        }
                    }
                    if weather.isOffline {
                        Text("Saved forecast. The weather could not be updated.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    AttributionText()
                } else {
                    WatchStatusView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .scenePadding(.horizontal)   // keeps words clear of the screen's curved edges on every watch size
        }
        .navigationTitle("Now")
    }
}

/// The animal of the day: a still picture and its names.
struct AnimalRow: View {
    var animal: Animal

    var body: some View {
        HStack(spacing: 8) {
            AnimalStill(id: animal.id, size: 52)
            VStack(alignment: .leading, spacing: 1) {
                // Both names in full, however long: they wrap, they are never cut off.
                Text(animal.shortCommon)
                    .font(.footnote.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(animal.latin)
                    .font(.caption2)
                    .italic()
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.placeState {
            case .looking:
                ProgressView()
                Text("Finding your place…")
                    .font(.footnote)
            case .none:
                Image(systemName: "iphone")
                    .font(.title2)
                    .accessibilityHidden(true)
                Text("Open Weather Frog on your iPhone to choose a place.")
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
                    ProgressView()
                    Text("Getting the weather…")
                        .font(.footnote)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AttributionText: View {
    var body: some View {
        Text("Weather data: Open-Meteo.com and the US National Weather Service")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.top, 4)
    }
}

// MARK: - What to wear

struct WearPage: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if let weather = model.weather, let shown = weather.upcomingHours.first,
                   let walk = Activity.all.first(where: { $0.id == "walk" }) {
                    Text("What to wear now")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(Array(ActivityPlanner.outfit(for: walk, hour: shown, units: model.units).enumerated()), id: \.offset) { _, item in
                        Label(item, systemImage: "checkmark")
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)   // long advice wraps; it is never cut off
                    }
                    let later = ActivityPlanner.hoursLater(in: weather)
                    let bring = ActivityPlanner.bringLater(now: shown, later: later.hours, units: model.units, zone: weather.timeZone)
                    Text(later.tonight ? "Bring for tonight" : "Bring for later today")
                        .font(.headline)
                        .padding(.top, 6)
                        .accessibilityAddTraits(.isHeader)
                    if bring.isEmpty {
                        Label(later.tonight ? "Nothing extra. The next few hours look much like now." : "Nothing extra. The rest of today looks much like now.",
                              systemImage: "checkmark")
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ForEach(Array(bring.enumerated()), id: \.offset) { _, item in
                            Label(item, systemImage: "plus")
                                .font(.footnote)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text("For a walk outside. Suggestions from the forecast only.")
                        .font(.caption2)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                } else {
                    WatchStatusView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .scenePadding(.horizontal)   // keeps words clear of the screen's curved edges on every watch size
        }
        .navigationTitle("Wear")
    }
}

// MARK: - Next hours

struct HoursPage: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if let weather = model.weather {
                    let hours = weather.hours(ahead: 8)
                    ForEach(Array(hours.enumerated()), id: \.element.id) { index, hour in
                        let chance = Int(hour.precipProbability.rounded())
                        // Sized to fit the smallest watch (about 146 points between the margins) without cutting anything off.
                        HStack(spacing: 4) {
                            Text(index == 0 ? "Now" : Fmt.hour(hour.time, in: weather.timeZone))
                                .font(.footnote)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(width: 42, alignment: .leading)
                            Image(systemName: hour.condition.symbol)
                                .symbolRenderingMode(.multicolor)
                                .frame(width: 22)
                                .accessibilityLabel(hour.condition.title)
                            Text(Fmt.temp(hour.temperature))
                                .font(.footnote.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(width: 32, alignment: .trailing)
                            Spacer(minLength: 0)
                            // Only when rain is a real chance: a column of "0%" says nothing.
                            if chance >= 20 { HStack(spacing: 1) {
                                Image(systemName: "drop.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.cyan)
                                    .accessibilityHidden(true)
                                Text("\(chance)%")
                                    .font(.caption2)
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("\(chance) percent chance of rain") }
                        }
                        .padding(.vertical, 3)
                        Divider()
                    }
                    if hours.isEmpty {
                        Text("No hourly forecast yet.")
                            .font(.footnote)
                    }
                    AttributionText()
                } else {
                    WatchStatusView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .scenePadding(.horizontal)   // keeps words clear of the screen's curved edges on every watch size
        }
        .navigationTitle("Next hours")
    }
}

// MARK: - About

struct AboutPage: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text("Weather Frog")
                    .font(.headline)
                Text("Weather data: Open-Meteo.com and the US National Weather Service")
                    .font(.footnote)
                Text(model.unitsFromPhone ? "Place and units come from Weather Frog on your iPhone." : "Units follow this watch's region. Open Weather Frog on your iPhone to share its place and units.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Each day shows real animals that are in danger in the wild. Tap the animal on the first page to learn about it.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .scenePadding(.horizontal)   // keeps words clear of the screen's curved edges on every watch size
        }
        .navigationTitle("About")
    }
}

// MARK: - Animal card

struct AnimalCardView: View {
    var animal: Animal

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                AnimalStill(id: animal.id, size: 90)
                    .frame(maxWidth: .infinity)
                Text(animal.shortCommon)
                    .font(.headline)
                Text(animal.latin)
                    .font(.footnote)
                    .italic()
                    .foregroundStyle(.secondary)
                StatusDots(code: animal.status, text: animal.statusText)
                if !animal.homeSentence.isEmpty {
                    Text(animal.homeSentence)
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !animal.quoteSource.isEmpty {
                    Text("Source: \(animal.quoteSource)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .scenePadding(.horizontal)   // keeps words clear of the screen's curved edges on every watch size
        }
        .navigationTitle("Animal")
    }
}

/// The status in words with five dots, so it never relies on colour alone.
struct StatusDots: View {
    var code: String
    var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(text)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.orange)
            HStack(spacing: 3) {
                ForEach(0..<5, id: \.self) { index in
                    Circle()
                        .fill(index < AnimalStatus.dots(code) ? Color.orange : Color.gray.opacity(0.35))
                        .frame(width: 7, height: 7)
                }
            }
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}
