import SwiftUI

/// With Full Photos access: choose what to cull inside the app (recent photos, a day, this app's
/// imports, an album, a date range), with counts. Fetches are lazy; counts are computed off the main thread.
struct CullPhotosBrowserView: View {
    let model: CullSessionModel

    @Environment(\.dismiss) private var dismiss
    @State private var excludeFavorites = false
    @State private var dayCounts: [Date: Int] = [:]
    @State private var albums: [CullPhotosLibrary.AlbumInfo] = []
    @State private var albumCounts: [String: Int] = [:]
    @State private var sessions: [CullPhotosLibrary.ImportSession] = []
    @State private var sessionCounts: [Date: Int] = [:]
    @State private var rangeStart = Calendar.current.date(byAdding: .day, value: -7, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    @State private var rangeEnd = Date()
    @State private var rangeCount: Int?
    @State private var pendingLarge: (scope: CullPhotosScope, count: Int)?

    private let days = CullPhotosLibrary.recentDays(14)
    private let recentSizes = [200, 500, 1000, 2000]
    /// Larger sessions ask first.
    private let largeSession = 5000

    var body: some View {
        List {
            Section {
                Toggle("Exclude Favorites", isOn: $excludeFavorites)
            } footer: {
                Text("Analysis uses this device only. Photos whose originals are only in iCloud are judged from a smaller local copy (marked lower confidence) or skipped.")
            }
            Section(header: Text("Recent").sectionLabel()) {
                ForEach(recentSizes, id: \.self) { size in
                    scopeButton(.recent(count: size), count: nil)
                }
            }
            Section(header: Text("By day").sectionLabel()) {
                ForEach(days, id: \.self) { day in
                    scopeButton(.day(day), count: dayCounts[day])
                }
            }
            if !sessions.isEmpty {
                Section(header: Text("Added by this app").sectionLabel()) {
                    ForEach(sessions.prefix(20), id: \.day) { session in
                        scopeButton(.assets(session.identifiers, title: "Added " + session.day.formatted(date: .abbreviated, time: .omitted)),
                                    count: sessionCounts[session.day])
                    }
                }
            }
            Section(header: Text("Date range").sectionLabel()) {
                DatePicker("From", selection: $rangeStart, displayedComponents: .date)
                DatePicker("To", selection: $rangeEnd, displayedComponents: .date)
                scopeButton(rangeScope, count: rangeCount)
            }
            Section(header: Text("Albums").sectionLabel()) {
                if albums.isEmpty {
                    Text("No albums.").foregroundStyle(.secondary)
                }
                ForEach(albums) { album in
                    scopeButton(.album(localIdentifier: album.id, title: album.title), count: albumCounts[album.id])
                }
            }
        }
        .navigationTitle("Cull Apple Photos")
        .task(id: excludeFavorites) { await loadCounts() }
        .task(id: rangeScope) { await countRange() }
        .confirmationDialog("Cull \(CountText.of(pendingLarge?.count ?? 0, "photo"))?",
                            isPresented: Binding(get: { pendingLarge != nil }, set: { if !$0 { pendingLarge = nil } }),
                            titleVisibility: .visible) {
            Button("Start") {
                if let pending = pendingLarge { start(pending.scope) }
                pendingLarge = nil
            }
            Button("Cancel", role: .cancel) { pendingLarge = nil }
        } message: {
            Text("Analysis takes a while for this many photos (keep the app open). Results are cached, so you can stop and continue later.")
        }
    }

    private var rangeScope: CullPhotosScope {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: min(rangeStart, rangeEnd))
        let endDay = calendar.startOfDay(for: max(rangeStart, rangeEnd))
        let end = calendar.date(byAdding: .day, value: 1, to: endDay) ?? endDay
        return .dateRange(start, end)
    }

    private func scopeButton(_ scope: CullPhotosScope, count: Int?) -> some View {
        Button {
            request(scope, knownCount: count)
        } label: {
            HStack {
                Text(scope.title)
                Spacer()
                if let count {
                    Text("\(count)").foregroundStyle(.secondary).monospaced()
                }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .disabled(count == 0)
    }

    private func request(_ scope: CullPhotosScope, knownCount: Int?) {
        let favorites = excludeFavorites
        let count = knownCount ?? CullPhotosLibrary.count(scope, excludeFavorites: favorites)
        if count > largeSession {
            pendingLarge = (scope, count)
        } else {
            start(scope)
        }
    }

    private func start(_ scope: CullPhotosScope) {
        model.start(PhotosCullSource(scope: scope, excludeFavorites: excludeFavorites))
        dismiss()
    }

    private func loadCounts() async {
        let favorites = excludeFavorites
        let days = self.days
        let result = await Task.detached(priority: .userInitiated) { () -> ([Date: Int], [CullPhotosLibrary.AlbumInfo], [String: Int], [CullPhotosLibrary.ImportSession], [Date: Int]) in
            var dayCounts: [Date: Int] = [:]
            for day in days {
                dayCounts[day] = CullPhotosLibrary.count(.day(day), excludeFavorites: favorites)
            }
            let albums = CullPhotosLibrary.userAlbums()
            var albumCounts: [String: Int] = [:]
            for album in albums.prefix(200) {
                albumCounts[album.id] = CullPhotosLibrary.count(.album(localIdentifier: album.id, title: album.title), excludeFavorites: favorites)
            }
            let sessions = CullPhotosLibrary.appImportSessions()
            var sessionCounts: [Date: Int] = [:]
            for session in sessions.prefix(20) {
                sessionCounts[session.day] = CullPhotosLibrary.count(.assets(session.identifiers, title: ""), excludeFavorites: favorites)
            }
            return (dayCounts, albums, albumCounts, sessions, sessionCounts)
        }.value
        dayCounts = result.0
        albums = result.1
        albumCounts = result.2
        sessions = result.3
        sessionCounts = result.4
    }

    private func countRange() async {
        let scope = rangeScope
        let favorites = excludeFavorites
        rangeCount = await Task.detached(priority: .userInitiated) {
            CullPhotosLibrary.count(scope, excludeFavorites: favorites)
        }.value
    }
}
