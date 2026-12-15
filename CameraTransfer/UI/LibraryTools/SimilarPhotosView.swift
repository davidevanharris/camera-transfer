import SwiftUI

/// F5 Similar Photos: groups of look-alikes and identical copies, with a suggested keeper per group and
/// the space the others take. The only action puts the others in the album "Similar Photos to Review"
/// (with Undo). There is no delete anywhere.
struct SimilarPhotosView: View {
    private var model: LibraryToolsModel { .shared }
    @State private var scopeChoice: LTScopeChoice = .whole
    @State private var from = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var to = Date()
    @State private var strictness: LTDuplicateSettings.Strictness = .normal
    @State private var window: WindowChoice = .fiveMinutes
    @State private var acrossYears = false
    @State private var shownGroups = 40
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

    var body: some View {
        let _ = accessCheck
        let full = model.hasFullLibrary
        let groups = model.similarGroups
        let scanned = model.duplicates != nil
        Form {
            if !full {
                Section { LTAccessCard(onChange: { accessCheck += 1 }) }
                    .listRowInsets(EdgeInsets())
            }

            LTProgressSection(model: model, jobs: [.duplicates, .index, .album])
            LTMessageSection(model: model)

            if scanned && model.job != .duplicates {
                if groups.isEmpty {
                    Section {
                        EmptyStateView(symbol: "square.on.square", title: "No similar photos",
                                       message: "Every photo in your library looks different enough.")
                    }
                } else {
                    header(groups)
                    ForEach(groups.prefix(shownGroups)) { group in
                        Section {
                            NavigationLink {
                                SimilarGroupView(groupID: group.id)
                            } label: {
                                LTSimilarGroupCard(group: group)
                            }
                        }
                    }
                    if groups.count > shownGroups {
                        Section {
                            Button("Show More Groups (\(LTFormat.count(groups.count - shownGroups)) Left)") { shownGroups += 40 }
                        }
                    }
                }
            }

            LTScopeSection(choice: $scopeChoice, from: $from, to: $to,
                           footer: "Photos already compared are not compared again, so checking again is quick.")
            Section {
                DisclosureGroup("Options") {
                    Picker("How Similar", selection: $strictness) {
                        ForEach(LTDuplicateSettings.Strictness.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Taken Within", selection: $window) {
                        ForEach(WindowChoice.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Compare Across New Year", isOn: $acrossYears)
                }
            } footer: {
                Text("Only photos taken within the chosen time of each other are compared. Photos from different years are never compared unless you turn that on.")
            }
            if scanned {
                Section {
                    Button("Check Again") { start() }
                        .disabled(!full || model.isRunning)
                }
            }
        }
        .navigationTitle("Similar Photos")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            LTBottomBar(model: model, primaryTitle: primaryTitle(groups, scanned: scanned),
                        primaryEnabled: full && !model.isRunning) {
                if scanned && !groups.isEmpty && model.similarAdded == nil {
                    model.addSimilarToAlbum()
                } else {
                    start()
                }
            }
        }
    }

    private func primaryTitle(_ groups: [LTDuplicateGroup], scanned: Bool) -> String? {
        guard scanned else { return "Check for Similar Photos" }
        if groups.isEmpty || model.similarAdded != nil { return nil }
        let others = model.similarSummary.suggested
        return others > 0 ? "Add the Other \(LTFormat.count(others)) to Album" : nil
    }

    @ViewBuilder
    private func header(_ groups: [LTDuplicateGroup]) -> some View {
        let totals = model.similarSummary
        let photos = groups.reduce(0) { $0 + $1.members.count }
        Section {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text("\(LTFormat.count(groups.count)) \(groups.count == 1 ? "group" : "groups") \u{00B7} \(LTFormat.photos(photos))")
                    .font(.headline)
                Text(headerText(totals))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, Spacing.xs)
        } header: {
            Text(model.duplicatesScopeText)
        } footer: {
            Text(footerText())
        }
    }

    private func headerText(_ totals: LTDuplicateSummary) -> String {
        if let added = model.similarAdded {
            let bytes = added.bytes > 0 ? "about \(LTFormat.bytes(added.bytes))" : "the space"
            return "The other \(LTFormat.photos(added.count)) are in the album \u{201C}\(LTAlbums.similarPhotos)\u{201D}. To free \(bytes), delete them there in Photos."
        }
        let size = totals.bytes > 0 ? "about \(LTFormat.bytes(totals.bytes))" : "some space"
        return "Keeping one photo per group would free \(size). This app never deletes photos. It can put the others in an album for you to review in Photos."
    }

    private func footerText() -> String {
        var text = "Edited, favorite, shared and hidden photos are never put in the album. iOS does not tell apps which photos are in an iCloud Shared Library, so check before deleting anything in Photos."
        if let unreadable = model.duplicates?.unreadable, unreadable > 0 {
            text += " \(LTFormat.photos(unreadable)) could not be compared because they are only in iCloud."
        }
        return text
    }

    private func start() {
        let chosen = scopeChoice.scope(from: from, to: to)
        var settings = LTDuplicateSettings()
        settings.maxDistance = strictness.distance
        settings.window = TimeInterval(window.rawValue)
        settings.acrossYears = acrossYears
        shownGroups = 40
        model.findSimilar(scope: chosen.scope, scopeText: chosen.text, settings: settings)
    }
}

/// A group on the list: date and time, "4 similar · 54 MB", the keeper first with a Keeper badge, and
/// the reason line.
struct LTSimilarGroupCard: View {
    let group: LTDuplicateGroup
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 64

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(LTDates.long(group.created))
                .font(.headline)
            Text(group.countLine)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                strip(count: 5)
                strip(count: 3)
                strip(count: 1)
            }
            Text(LTDuplicateFinder.keeperLine(group))
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(group.countLine), \(LTDates.long(group.created)). \(LTDuplicateFinder.keeperLine(group))")
    }

    private func strip(count: Int) -> some View {
        HStack(spacing: Spacing.xs) {
            ForEach(Array(group.members.prefix(count).enumerated()), id: \.element) { index, id in
                LTThumbnail(id: id, side: side)
                    .overlay(alignment: .bottomLeading) {
                        if index == 0 { LTKeeperBadge().padding(Spacing.xxs) }
                    }
            }
            if group.members.count > count {
                Text("+\(group.members.count - count)")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: side * 0.6)
            }
        }
    }
}

/// "Keeper": a checkmark and the word, never colour alone.
struct LTKeeperBadge: View {
    var body: some View {
        Label("Keeper", systemImage: "checkmark.circle.fill")
            .font(.caption2.weight(.semibold))
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(.regularMaterial, in: Capsule())
            .fixedSize()
    }
}

/// One group: the keeper large, why this one, the others with one word each, "Choose a Different
/// Keeper", and "Add 3 Others to Album".
struct SimilarGroupView: View {
    let groupID: String
    private var model: LibraryToolsModel { .shared }
    @ScaledMetric(relativeTo: .body) private var large: CGFloat = 220
    @ScaledMetric(relativeTo: .body) private var small: CGFloat = 72

    var body: some View {
        if let group = model.similarGroup(groupID), let keeper = model.asset(group.keeper) {
            let others = group.members.dropFirst().compactMap { model.asset($0) }
            Form {
                Section {
                    HStack {
                        Spacer(minLength: 0)
                        LTThumbnail(id: keeper.id, side: large)
                            .overlay(alignment: .bottomLeading) { LTKeeperBadge().padding(Spacing.s) }
                        Spacer(minLength: 0)
                    }
                    .listRowBackground(Color.clear)
                }
                Section {
                    Text(LTDuplicateFinder.keeperLine(group))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(details(keeper))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Why This One")
                }
                Section {
                    ForEach(others) { other in
                        HStack(spacing: Spacing.m) {
                            LTThumbnail(id: other.id, side: small)
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(LTDuplicateFinder.otherWord(other, keeper: keeper, kind: group.kind))
                                    .font(.subheadline.weight(.medium))
                                Text(details(other))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Menu {
                        ForEach(Array(others.enumerated()), id: \.element.id) { index, other in
                            Button("Photo \(index + 2): \(details(other))") {
                                model.chooseKeeper(other.id, in: group.id)
                            }
                        }
                    } label: {
                        Text("Choose a Different Keeper")
                            .frame(minHeight: HitTarget.minimum)
                    }
                    .disabled(model.isRunning)
                } header: {
                    Text(othersHeader(group, count: others.count))
                } footer: {
                    if !group.protected.isEmpty {
                        Text("Edited, favorite, shared and hidden photos stay out of the album.")
                    }
                }
                LTProgressSection(model: model, jobs: [.album])
            }
            .navigationTitle("\(group.members.count) \(group.kind == .exact ? "Identical" : "Similar")")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                LTBottomBar(model: model,
                            primaryTitle: group.suggested.isEmpty ? nil
                                : "Add \(LTFormat.count(group.suggested.count)) \(group.suggested.count == 1 ? "Other" : "Others") to Album",
                            primaryEnabled: !model.isRunning) {
                    model.addSimilarToAlbum(groupIDs: [group.id])
                }
            }
        } else {
            EmptyStateView(symbol: "square.on.square", title: "Group not found", message: "Check again to see the current groups.")
        }
    }

    private func othersHeader(_ group: LTDuplicateGroup, count: Int) -> String {
        let bytes = group.members.dropFirst().compactMap { model.asset($0)?.bytes }.reduce(0, +)
        let word = count == 1 ? "The other one" : "The other \(count)"
        return bytes > 0 ? "\(word) \u{00B7} \(LTFormat.bytes(bytes))" : word
    }

    private func details(_ asset: LTAsset) -> String {
        var parts: [String] = []
        if asset.pixels > 0 { parts.append("\(asset.width)\u{00D7}\(asset.height)") }
        if asset.bytes > 0 { parts.append(LTFormat.bytes(asset.bytes)) }
        if asset.hasRAW { parts.append("RAW") }
        parts.append(contentsOf: asset.protections.map(\.label))
        if let created = asset.created {
            parts.append(Date(timeIntervalSince1970: TimeInterval(created)).formatted(date: .omitted, time: .standard))
        }
        return parts.joined(separator: " \u{00B7} ")
    }
}
