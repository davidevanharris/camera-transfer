import SwiftUI

/// F5: exact duplicates and look-alikes, with the item to keep and the space the others take. The only
/// action adds the suggested items to the album "Possible Duplicates"; there is no delete.
struct DuplicateFinderView: View {
    private var model: LibraryToolsModel { .shared }
    @State private var scopeChoice: LTScopeChoice = .whole
    @State private var from = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var to = Date()
    @State private var strictness: LTDuplicateSettings.Strictness = .normal
    @State private var window: WindowChoice = .fiveMinutes
    @State private var acrossYears = false
    @State private var filter: Filter = .all
    @State private var shownGroups = 40
    @State private var confirmAdd = false
    @State private var accessCheck = 0

    enum WindowChoice: Int, CaseIterable, Identifiable {
        case oneMinute = 60
        case fiveMinutes = 300
        case thirtyMinutes = 1800

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .oneMinute: return "1 minute"
            case .fiveMinutes: return "5 minutes"
            case .thirtyMinutes: return "30 minutes"
            }
        }
    }

    enum Filter: String, CaseIterable, Identifiable {
        case all, exact, lookAlike
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "All"
            case .exact: return "Exact"
            case .lookAlike: return "Look-alikes"
            }
        }
    }

    var body: some View {
        let _ = accessCheck
        let full = model.hasFullLibrary
        Form {
            if !full {
                Section { LTAccessCard(onChange: { accessCheck += 1 }) }
                    .listRowInsets(EdgeInsets())
            }

            LTScopeSection(choice: $scopeChoice, from: $from, to: $to,
                           footer: "Only new photos are looked at again on later runs, so the second run is quick.")

            Section {
                Picker("How Similar", selection: $strictness) {
                    ForEach(LTDuplicateSettings.Strictness.allCases) { Text($0.title).tag($0) }
                }
                Picker("Taken Within", selection: $window) {
                    ForEach(WindowChoice.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Compare Across New Year", isOn: $acrossYears)
            } header: {
                Text("Look-alikes")
            } footer: {
                Text("Look-alikes are photos that look nearly the same and were taken within the chosen time of each other. Photos from different years are never compared unless you turn this on.")
            }

            Section {
                Button {
                    start()
                } label: {
                    Label(model.duplicates == nil ? "Find Duplicates" : "Find Again", systemImage: "magnifyingglass")
                }
                .disabled(!full || model.isRunning)
            }

            LTProgressSection(model: model, jobs: [.duplicates, .album])
            LTMessageSection(model: model)

            if let outcome = model.duplicates, !outcome.groups.isEmpty {
                summary(outcome)
                Section {
                    Picker("Show", selection: $filter) {
                        ForEach(Filter.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                let groups = filtered(outcome.groups)
                ForEach(groups.prefix(shownGroups)) { group in
                    Section {
                        LTDuplicateGroupRow(group: group, assets: outcome.assets,
                                            excluded: model.excludedFromDuplicates,
                                            toggle: { model.toggleDuplicateSuggestion($0) })
                    } header: {
                        Text("\(group.kind.title) \u{00B7} \(LTDates.text(group.created))")
                    }
                }
                if groups.count > shownGroups {
                    Section {
                        Button("Show More Groups (\(LTFormat.count(groups.count - shownGroups)) Left)") { shownGroups += 40 }
                    }
                }
            }
        }
        .navigationTitle("Duplicates")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Add to \u{201C}\(LTAlbums.possibleDuplicates)\u{201D}?", isPresented: $confirmAdd, titleVisibility: .visible) {
            Button("Add \(LTFormat.items(model.duplicateSummary.suggested))") { model.addDuplicatesToAlbum() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Nothing is deleted. Open the album in Photos to look at the suggestions and delete there if you want to. Items already in the album are not added again.")
        }
    }

    @ViewBuilder
    private func summary(_ outcome: LTDuplicateScan.Outcome) -> some View {
        let totals = model.duplicateSummary
        Section {
            LabeledContent("Groups", value: "\(LTFormat.count(totals.exactGroups)) exact, \(LTFormat.count(totals.lookAlikeGroups)) look-alike")
            LabeledContent("Suggested", value: LTFormat.items(totals.suggested))
            LabeledContent("Space They Take", value: totals.bytes > 0 ? "About \(LTFormat.bytes(totals.bytes))" : "Unknown")
            if totals.protectedCount > 0 {
                LabeledContent("Kept Because Edited, Favorite, Shared or Hidden", value: LTFormat.count(totals.protectedCount))
            }
            Button {
                confirmAdd = true
            } label: {
                Label("Add \(LTFormat.items(totals.suggested)) to \u{201C}\(LTAlbums.possibleDuplicates)\u{201D}\u{2026}", systemImage: "rectangle.stack.badge.plus")
            }
            .disabled(totals.suggested == 0 || model.isRunning)
        } header: {
            Text(model.duplicatesScopeText)
        } footer: {
            Text(footerText(outcome))
        }
    }

    private func footerText(_ outcome: LTDuplicateScan.Outcome) -> String {
        var text = "The suggested item to keep has the highest resolution; then a RAW, an edit or a favorite wins. Edited, favorite, shared and hidden items are never suggested. Tap a suggested photo to leave it out. iOS does not tell apps which items are in an iCloud Shared Library, so check before deleting anything in Photos."
        if outcome.unreadable > 0 {
            text += " \(LTFormat.photos(outcome.unreadable)) could not be compared because only a copy in iCloud exists."
        }
        return text
    }

    private func filtered(_ groups: [LTDuplicateGroup]) -> [LTDuplicateGroup] {
        switch filter {
        case .all: return groups
        case .exact: return groups.filter { $0.kind == .exact }
        case .lookAlike: return groups.filter { $0.kind == .lookAlike }
        }
    }

    private func start() {
        let chosen = scopeChoice.scope(from: from, to: to)
        var settings = LTDuplicateSettings()
        settings.maxDistance = strictness.distance
        settings.window = TimeInterval(window.rawValue)
        settings.acrossYears = acrossYears
        shownGroups = 40
        model.findDuplicates(scope: chosen.scope, scopeText: chosen.text, settings: settings)
    }
}

/// One group: every member with "Keep", "Suggested" or why it is kept.
struct LTDuplicateGroupRow: View {
    let group: LTDuplicateGroup
    let assets: [String: LTAsset]
    let excluded: Set<String>
    let toggle: (String) -> Void
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 96

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: Spacing.m) {
                ForEach(group.members, id: \.self) { id in
                    tile(id)
                }
            }
            .padding(.vertical, Spacing.xs)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private func tile(_ id: String) -> some View {
        let asset = assets[id]
        let tileState = state(of: id)
        let content = VStack(alignment: .leading, spacing: Spacing.xs) {
            LTThumbnail(id: id, side: side)
                .overlay {
                    if tileState == .left {
                        RoundedRectangle(cornerRadius: Radius.thumbnail).fill(Color.black.opacity(0.35))
                    }
                }
            Label {
                Text(label(tileState))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: symbol(tileState))
                    .foregroundStyle(tone(tileState).color)
            }
            .font(.footnote.weight(.semibold))
            if let asset {
                Text(details(asset))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: max(side, 120), alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label(tileState)). \(asset.map(details) ?? "")")
        if tileState == .suggested || tileState == .left {
            Button { toggle(id) } label: { content }
                .buttonStyle(.plain)
                .accessibilityHint(tileState == .suggested ? "Leaves this photo out of the album" : "Suggests this photo again")
        } else {
            content
        }
    }

    enum TileState { case keep, suggested, left, protected }

    private func state(of id: String) -> TileState {
        if id == group.keeper { return .keep }
        if group.protected[id] != nil { return .protected }
        return excluded.contains(id) ? .left : .suggested
    }

    private func label(_ state: TileState) -> String {
        switch state {
        case .keep: return "Keep: \(group.keeperReason)"
        case .suggested: return "Suggested"
        case .left: return "Left out"
        case .protected: return "Kept"
        }
    }

    private func tone(_ state: TileState) -> StatusTone {
        switch state {
        case .keep: return .success
        case .suggested: return .warning
        case .left, .protected: return .neutral
        }
    }

    private func symbol(_ state: TileState) -> String {
        switch state {
        case .keep: return "checkmark.circle.fill"
        case .suggested: return "rectangle.stack.badge.plus"
        case .left: return "minus.circle"
        case .protected: return "lock.fill"
        }
    }

    private func details(_ asset: LTAsset) -> String {
        var parts: [String] = []
        if asset.pixels > 0 { parts.append("\(asset.width)\u{00D7}\(asset.height)") }
        if asset.bytes > 0 { parts.append(LTFormat.bytes(asset.bytes)) }
        if asset.hasRAW { parts.append("RAW") }
        if let reasons = group.protected[asset.id], !reasons.isEmpty {
            parts.append(reasons.map(\.label).joined(separator: ", "))
        }
        return parts.joined(separator: " \u{00B7} ")
    }
}
