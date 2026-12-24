import SwiftUI

/// Look Outside diary on the Forecast screen: five big picture buttons (no typing), the words for today's answer,
/// and the last seven days next to what the forecast said. Same words as the web app (web/js/diary.js).
struct LookOutsideCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // The day changes at midnight even while the app stays open.
        TimelineView(.everyMinute) { timeline in
            let now = timeline.date
            let today = model.diary[LookOutsideDiary.dayKey(now)]
            Card(title: "Look Outside diary", symbol: "binoculars.fill") {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Look out of the window. What do you see?")
                        .font(.headline)
                    HStack(spacing: 8) {
                        ForEach(SkyPicture.allCases) { picture in
                            PictureButton(picture: picture, chosen: today?.saw == picture) {
                                model.recordLookOutside(picture)
                                AccessibilityNotification.Announcement(LookOutsideDiary.sentence(model.diary[LookOutsideDiary.dayKey(Date())])).post()
                            }
                        }
                    }
                    if let today {
                        Text(LookOutsideDiary.sentence(today))
                            .font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    DiaryStrip(diary: model.diary, now: now)
                    Text("Tap a picture once a day. Your diary stays on this device.")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
        }
    }
}

/// One big picture button with its word underneath.
private struct PictureButton: View {
    var picture: SkyPicture
    var chosen: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: picture.symbol)
                    .font(.system(size: 28))
                    .frame(height: 34)
                Text(picture.label)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, minHeight: 76)
            .foregroundStyle(chosen ? Color(red: 0.06, green: 0.24, blue: 0.21) : .white)
            .background(chosen ? Color.white : Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(picture.label)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// The last seven days: what the child saw, and the forecast's picture underneath.
private struct DiaryStrip: View {
    var diary: [String: DiaryEntry]
    var now: Date

    var body: some View {
        let days = LookOutsideDiary.lastDays(now)
        let todayKey = LookOutsideDiary.dayKey(now)
        VStack(alignment: .leading, spacing: 6) {
            Text("Your last 7 days")
                .font(.footnote.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Grid(horizontalSpacing: 4, verticalSpacing: 6) {
                GridRow {
                    Text("").gridCellAnchor(.leading).accessibilityHidden(true)
                    ForEach(days, id: \.self) { day in
                        let isToday = LookOutsideDiary.dayKey(day) == todayKey
                        Text(isToday ? "Today" : day.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .foregroundStyle(isToday ? Color.white : Color.white.opacity(0.75))
                            .frame(maxWidth: .infinity)
                            .accessibilityHidden(true)   // each cell below says its own day
                    }
                }
                row("You saw", days: days) { $0.saw }
                row("Forecast said", days: days) { $0.said }
            }
        }
    }

    private func row(_ title: String, days: [Date], pick: @escaping (DiaryEntry) -> SkyPicture?) -> some View {
        GridRow {
            Text(title)
                .font(.caption)
                .lineLimit(2)
                .gridCellAnchor(.leading)
                .accessibilityHidden(true)
            ForEach(days, id: \.self) { day in
                let picture = diary[LookOutsideDiary.dayKey(day)].flatMap(pick)
                let name = LookOutsideDiary.dayKey(day) == LookOutsideDiary.dayKey(now) ? "Today" : day.formatted(.dateTime.weekday(.wide))
                Group {
                    if let picture {
                        Image(systemName: picture.symbol)
                    } else {
                        Text("–")
                    }
                }
                .font(.body)
                .frame(maxWidth: .infinity, minHeight: 24)
                .accessibilityElement()
                .accessibilityLabel("\(name). \(title): \(picture?.label ?? "Nothing yet")")
            }
        }
    }
}

/// Settings: a grown-up can empty the diary, and is asked first.
struct LookOutsideDiarySettings: View {
    @Environment(AppModel.self) private var model
    @State private var asking = false
    @State private var justCleared = false

    var body: some View {
        Section {
            Text(LookOutsideDiary.countNote(model.diary.count, justCleared: justCleared))
            Button("Clear the diary", role: .destructive) { asking = true }
                .disabled(model.diary.isEmpty)
                .confirmationDialog("Clear the diary?", isPresented: $asking, titleVisibility: .visible) {
                    Button("Clear it", role: .destructive) {
                        model.clearDiary()
                        justCleared = true
                    }
                    Button("Keep it", role: .cancel) {}
                }
        } header: {
            Text("Look Outside diary")
        } footer: {
            Text("The diary keeps what you saw for the last 7 days. It stays on this device. A grown-up can clear it here.")
        }
    }
}
