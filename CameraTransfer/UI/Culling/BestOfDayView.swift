import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Wrapper so a set of ids can drive `.sheet(item:)`.
struct CullShareTarget: Identifiable {
    let id = UUID()
    let ids: [CullContentID]
}

// MARK: - Entry

/// "Best of the day": pick a day (or a range, or one of the app's imports) in Apple Photos, or a card,
/// then favourite the day's best photos from a ranked list. Separate from culling: nothing is rejected.
struct BestOfDayView: View {
    var onClose: () -> Void
    /// Starts right away on this card or folder (screenshot mode).
    var startFolder: URL? = nil

    @State private var model = BestOfDayModel()
    @State private var started = false

    var body: some View {
        NavigationStack {
            Group {
                if started {
                    BestOfDayResultsView(model: model)
                } else {
                    BestOfDaySetupView(model: model) { started = true }
                }
            }
            .onAppear {
                if let startFolder, !started {
                    model.start(folder: startFolder, day: nil)
                    started = true
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(started ? "Close" : "Cancel") {
                        model.close()
                        onClose()
                    }
                }
                if started {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            model.close()
                            started = false
                        } label: {
                            Label("Another day", systemImage: "calendar")
                        }
                    }
                }
            }
        }
    }
}

struct BestOfDaySetupView: View {
    let model: BestOfDayModel
    var onStart: () -> Void

    enum SourceChoice: String, CaseIterable, Identifiable {
        case photos = "Apple Photos"
        case card = "Card or folder"
        var id: String { rawValue }
    }

    enum PhotosChoice: String, CaseIterable, Identifiable {
        case day = "One day"
        case range = "Date range"
        case importSession = "An import"
        var id: String { rawValue }
    }

    @State private var source = SourceChoice.photos
    @State private var photosChoice = PhotosChoice.day
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var rangeEnd = Calendar.current.startOfDay(for: Date())
    @State private var cardOneDay = false
    @State private var showFolderPicker = false
    @State private var importIndex = 0
    @State private var sessions: [CullPhotosLibrary.ImportSession] = []
    @State private var level = CullPhotosAccess.level

    var body: some View {
        Form {
            Section {
                Text("The day's best photos and videos in ranked order: one per burst, about half of them people, spread over the day, so you can mark them as Favorites with one tap. Nothing is rejected or deleted; everything is judged on this device.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Picker("From", selection: $source) {
                    ForEach(SourceChoice.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            switch source {
            case .photos: photosSection
            case .card: cardSection
            }
        }
        .navigationTitle("Best of the day")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                CullFolderBookmark.remember(url)
                model.start(folder: url, day: cardOneDay ? day : nil)
                onStart()
            }
        }
        .onAppear {
            level = CullPhotosAccess.level
            sessions = CullPhotosLibrary.appImportSessions()
        }
    }

    @ViewBuilder
    private var photosSection: some View {
        if level.canRead {
            Section {
                Picker("Photos", selection: $photosChoice) {
                    ForEach(PhotosChoice.allCases) { Text($0.rawValue).tag($0) }
                }
                switch photosChoice {
                case .day:
                    DatePicker("Day", selection: $day, in: ...Date(), displayedComponents: .date)
                case .range:
                    DatePicker("From", selection: $day, in: ...Date(), displayedComponents: .date)
                    DatePicker("To", selection: $rangeEnd, in: day...max(day, Date()), displayedComponents: .date)
                case .importSession:
                    if sessions.isEmpty {
                        Text("This app has not imported photos yet.").foregroundStyle(.secondary)
                    } else {
                        Picker("Import", selection: $importIndex) {
                            ForEach(Array(sessions.enumerated()), id: \.offset) { index, session in
                                Text("\(session.day.formatted(date: .abbreviated, time: .omitted)) · \(session.identifiers.count) photos").tag(index)
                            }
                        }
                    }
                }
                Button {
                    model.start(photos: scope)
                    onStart()
                } label: {
                    Label("Find the Best Photos and Videos", systemImage: "sparkles")
                }
                .disabled(photosChoice == .importSession && sessions.isEmpty)
            } footer: {
                Text(level == .limited ? "With Limited access only the photos you shared with the app are looked at." : "Only photos on this device are judged; iCloud-only originals are skipped unless you allowed downloads in Settings.")
            }
        } else {
            Section {
                Text("To find the best photos already in Apple Photos the app needs to see them (Limited or Full access). It stays offline either way.")
                    .font(.footnote)
                if level == .notDetermined {
                    Button("Allow Access to Photos\u{2026}") {
                        Task { level = await CullPhotosAccess.request() }
                    }
                    .frame(minHeight: 44)
                }
                PhotoSafetyLink()
            }
        }
    }

    private var cardSection: some View {
        Section {
            Toggle("Only one day", isOn: $cardOneDay)
            if cardOneDay {
                DatePicker("Day", selection: $day, in: ...Date(), displayedComponents: .date)
            }
            Button {
                showFolderPicker = true
            } label: {
                Label("Choose a Card or Folder\u{2026}", systemImage: "sdcard")
            }
        } footer: {
            Text("The day is the camera clock's day. Photos you mark as Favorite become Favorites when you import them to Photos, and get 5 stars in XMP sidecars.")
        }
    }

    private var scope: CullPhotosScope {
        let calendar = Calendar.current
        switch photosChoice {
        case .day:
            return .day(calendar.startOfDay(for: day))
        case .range:
            let start = calendar.startOfDay(for: min(day, rangeEnd))
            let last = calendar.startOfDay(for: max(day, rangeEnd))
            let end = calendar.date(byAdding: .day, value: 1, to: last) ?? last.addingTimeInterval(86400)
            return .dateRange(start, end)
        case .importSession:
            let session = sessions[min(importIndex, max(0, sessions.count - 1))]
            return .assets(session.identifiers, title: "Imported \(session.day.formatted(date: .abbreviated, time: .omitted))")
        }
    }
}

