import SwiftUI

/// F5 Similar Photos: the list of groups, each with a Suggested photo and your Keep / Reject marks. The
/// main button counts only your own decisions ("Add 11 to Review Album"); accepting all suggestions is in
/// More. The only final action is album membership: nothing is deleted.
///
/// Groups open in `SimilarGroupReview` until the shared review workspace (burst review) can take an
/// `LTReviewSource`; `LibraryToolsModel` already is one.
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
    @State private var confirmAcceptAll = false
    @State private var reviewing: String?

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
        let main = mainTitle(groups, scanned: scanned)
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
                        EmptyStateView(symbol: "square.on.square", title: "No Matches",
                                       message: "No similar photos were found in \(model.duplicatesScopeText.lowercased()).")
                    }
                } else {
                    header(groups)
                    LTInlinePrimary(model: model, title: main, enabled: full && !model.isRunning) { mainAction(groups) }
                    ForEach(groups.prefix(shownGroups)) { group in
                        Section {
                            Button {
                                reviewing = group.id
                            } label: {
                                LTSimilarGroupRow(group: group, review: model.review)
                            }
                            .buttonStyle(.plain)
                        } header: {
                            Text("\(LTDates.long(group.created)) \u{00B7} \(model.review.header(group))").sectionLabel()
                        }
                    }
                    if groups.count > shownGroups {
                        Section {
                            Button("Show More Groups (\(LTFormat.count(groups.count - shownGroups)) Left)") { shownGroups += 40 }
                        }
                    }
                }
            } else if !scanned {
                LTInlinePrimary(model: model, title: main, enabled: full && !model.isRunning) { start() }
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
                Text("Only photos taken within the chosen time of each other are compared, from small previews on this device. Photos from different years are compared only if you turn that on.")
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
        .toolbar {
            // Only once there are groups, and with its name: an unlabelled grey checkmark said nothing.
            if !groups.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    // One action: a plain button. A menu would close again while a job reports progress, and its
                    // confirmation would be asked for while the menu is still closing.
                    Button("Accept All") { confirmAcceptAll = true }
                        .disabled(model.isRunning)
                        .accessibilityLabel("Accept Suggestions in All Groups")
                }
            }
        }
        .confirmationDialog("Accept the suggestions in all groups?", isPresented: $confirmAcceptAll, titleVisibility: .visible) {
            Button("Accept Suggestions") { model.acceptAllSuggestions() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("In every group you have not reviewed, the suggested photo and any edited, Favorite, shared or hidden photo are marked Keep and the others Reject. Nothing is added to an album until you choose to.")
        }
        .navigationDestination(item: $reviewing) { id in
            // The shared review workspace, opened with this model as its source.
            CullSourceReviewView(source: model, startGroup: id)
        }
        .safeAreaInset(edge: .bottom) {
            LTBottomBar(model: model, primaryTitle: main, primaryEnabled: full && !model.isRunning) {
                if scanned { mainAction(groups) } else { start() }
            }
        }
    }

    private func mainTitle(_ groups: [LTDuplicateGroup], scanned: Bool) -> String? {
        guard scanned else { return "Check for Similar Photos" }
        if model.similarAdded != nil { return nil }
        return model.review.mainButton(groups, albumTitle: LTAlbums.review)
    }

    private func mainAction(_ groups: [LTDuplicateGroup]) {
        if model.review.rejected(groups).isEmpty {
            reviewing = model.review.nextGroup(groups)?.id
        } else {
            model.addRejectedToAlbum()
        }
    }

    @ViewBuilder
    private func header(_ groups: [LTDuplicateGroup]) -> some View {
        let photos = groups.reduce(0) { $0 + $1.members.count }
        let bytes = groups.reduce(Int64(0)) { $0 + $1.totalBytes }
        Section {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text("\(LTFormat.count(groups.count)) \(groups.count == 1 ? "group" : "groups") \u{00B7} \(LTFormat.photos(photos))")
                    .font(.headline)
                Text(headerText(bytes: bytes))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.review.reviewedCount(groups) > 0 || !model.review.rejected(groups).isEmpty {
                    Text(model.review.progress(groups))
                        .font(.footnote.weight(.semibold))
                }
            }
            .padding(.vertical, Spacing.xs)
            .accessibilityElement(children: .combine)
        } header: {
            Text(model.duplicatesScopeText).sectionLabel()
        } footer: {
            Text(footerText())
        }
    }

    private func headerText(bytes: Int64) -> String {
        if let added = model.similarAdded {
            return "\(LTFormat.photos(added)) \(added == 1 ? "is" : "are") in the album \u{201C}\(LTAlbums.review)\u{201D}. They are still in Photos; delete them there if you want the space."
        }
        let size = bytes > 0 ? "About \(LTFormat.bytes(bytes)) in similar photos. " : ""
        return "\(size)Review each group and keep as many as you like. Nothing is deleted."
    }

    private func footerText() -> String {
        var text = "Edited, Favorite, shared and hidden photos are never suggested for the album. iOS does not tell apps which photos are in an iCloud Shared Library, so check before deleting anything in Photos."
        if let unreadable = model.duplicates?.unreadable, unreadable > 0 {
            text += " \(LTFormat.photos(unreadable)) could not be compared because no preview is on this device (only in iCloud)."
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

/// A group in the list: full-bleed thumbnails with marks, and one line (suggestion, then outcome).
struct LTSimilarGroupRow: View {
    let group: LTDuplicateGroup
    let review: LTSimilarReview
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 72
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ViewThatFits(in: .horizontal) {
                strip(count: 5)
                strip(count: 3)
                strip(count: 2)
            }
            Text(review.line(group))
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Spacing.xs)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(review.header(group)), \(LTDates.long(group.created)). \(review.line(group))")
        .accessibilityHint("Opens the group to review")
        .accessibilityAddTraits(.isButton)
    }

    private func strip(count: Int) -> some View {
        HStack(spacing: Spacing.xxs) {
            ForEach(group.members.prefix(count), id: \.self) { id in
                LTThumbnail(id: id, side: side)
                    .overlay { LTMarks(suggested: id == group.keeper, decision: review.decision(id)) }
            }
            if group.members.count > count {
                Text("+\(group.members.count - count)")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: side * 0.5)
            }
        }
    }
}

/// Photo-review marks (not status): Suggested `sparkles` top-left, Kept checkmark bottom-right, Rejected
/// `xmark` with the thumbnail dimmed. Reject is neutral, never red.
struct LTMarks: View {
    let suggested: Bool
    let decision: LTDecision

    var body: some View {
        ZStack {
            if decision == .reject {
                Rectangle().fill(Color.black.opacity(0.4))
            }
            VStack {
                HStack {
                    if suggested { disc("sparkles", dark: true) }
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
                HStack {
                    Spacer(minLength: 0)
                    switch decision {
                    case .keep: disc("checkmark", dark: false)
                    case .reject: disc("xmark", dark: true)
                    case .undecided: EmptyView()
                    }
                }
            }
            .padding(Spacing.xxs)
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.thumbnail, style: .continuous))
        .accessibilityHidden(true)
    }

    private func disc(_ symbol: String, dark: Bool) -> some View {
        Image(systemName: symbol)
            .font(.caption2.weight(.bold))
            .foregroundStyle(dark ? Color.white : Color.black)
            .frame(width: 20, height: 20)
            .background(dark ? Color.black.opacity(0.7) : Color.white, in: Circle())
    }
}

/// Review of one group, one photo per row with Reject and Keep of equal size. Interim screen until the
/// shared review workspace opens `LTReviewSource` groups.
struct SimilarGroupReview: View {
    let groupID: String
    private var model: LibraryToolsModel { .shared }
    @State private var current: String
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 120

    init(groupID: String) {
        self.groupID = groupID
        _current = State(initialValue: groupID)
    }

    var body: some View {
        let groups = model.similarGroups
        let index = groups.firstIndex { $0.id == current }
        if let index, let keeper = model.asset(groups[index].keeper) {
            let group = groups[index]
            Form {
                Section {
                    Text(LTSimilarWording.suggestion(group))
                        .fixedSize(horizontal: false, vertical: true)
                } header: {
                    Text(model.review.header(group)).sectionLabel()
                }
                ForEach(Array(group.members.enumerated()), id: \.element) { position, id in
                    Section {
                        photoRow(id, position: position, count: group.members.count, group: group, keeper: keeper)
                    }
                }
                Section {
                    // Rebuilt only when the group's photos or its suggestion change, not for every progress update.
                    StableMenu(key: "\(group.id)|\(group.members)|\(group.keeper)") {
                        ForEach(group.members.filter { $0 != group.keeper }, id: \.self) { id in
                            Button("Suggest Photo \((group.members.firstIndex(of: id) ?? 0) + 1) Instead") {
                                model.chooseKeeper(id, in: group.id)
                            }
                        }
                    } label: {
                        Text("Suggest a Different Photo")
                            .frame(minHeight: HitTarget.minimum)
                    }
                    .equatable()
                    Button("Skip This Group") { advance(groups) }
                } footer: {
                    Text("Keep and Reject are your decisions in this app. They change nothing in Photos until you add the rejected photos to an album.")
                }
            }
            .navigationTitle("Group \(index + 1) of \(groups.count)")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                LTBottomBar(model: model, primaryTitle: model.review.isReviewed(group) ? nextTitle(groups) : nil,
                            primaryEnabled: !model.isRunning) {
                    advance(groups)
                }
            }
        } else {
            EmptyStateView(symbol: "square.on.square", title: "Group not found", message: "Check again to see the current groups.")
        }
    }

    private func nextTitle(_ groups: [LTDuplicateGroup]) -> String? {
        if model.review.nextGroup(groups, after: current) != nil { return "Next Group" }
        let rejected = model.review.rejected(groups).count
        return rejected > 0 ? "Add \(LTFormat.count(rejected)) to \(LTAlbums.review)" : nil
    }

    private func advance(_ groups: [LTDuplicateGroup]) {
        if let next = model.review.nextGroup(groups, after: current) {
            current = next.id
        } else if !model.review.rejected(groups).isEmpty {
            model.addRejectedToAlbum()
        }
    }

    @ViewBuilder
    private func photoRow(_ id: String, position: Int, count: Int, group: LTDuplicateGroup, keeper: LTAsset) -> some View {
        let decision = model.review.decision(id)
        let asset = model.asset(id)
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .top, spacing: Spacing.m) {
                LTThumbnail(id: id, side: side)
                    .overlay { LTMarks(suggested: id == group.keeper, decision: decision) }
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Photo \(position + 1) of \(count) \u{00B7} \(label(decision, suggested: id == group.keeper))")
                        .font(.subheadline.weight(.semibold))
                    if let asset {
                        if id != group.keeper {
                            Text(LTDuplicateFinder.otherWord(asset, keeper: keeper, kind: group.kind))
                                .font(.subheadline)
                        }
                        Text(details(asset))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            AdaptiveDecisionButtons(decision: decision) { model.setDecision($0, for: id) }
        }
        .accessibilityElement(children: .contain)
    }

    private func label(_ decision: LTDecision, suggested: Bool) -> String {
        let mark: String
        switch decision {
        case .keep: mark = "Kept"
        case .reject: mark = "Rejected"
        case .undecided: mark = "Undecided"
        }
        return suggested ? "Suggested \u{00B7} \(mark)" : mark
    }

    private func details(_ asset: LTAsset) -> String {
        var parts: [String] = []
        if asset.pixels > 0 { parts.append("\(asset.width) \u{00D7} \(asset.height)") }
        if asset.bytes > 0 { parts.append(LTFormat.bytes(asset.bytes)) }
        if asset.hasRAW { parts.append("RAW") }
        parts.append(contentsOf: asset.protections.map(\.label))
        if let created = asset.created {
            parts.append(Date(timeIntervalSince1970: TimeInterval(created)).formatted(date: .omitted, time: .standard))
        }
        return parts.joined(separator: " \u{00B7} ")
    }
}

/// Reject and Keep, equal size, side by side (stacked at accessibility sizes). Tapping the chosen one
/// again makes the photo Undecided.
struct AdaptiveDecisionButtons: View {
    let decision: LTDecision
    let set: (LTDecision) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize >= .accessibility3 ? AnyLayout(VStackLayout(spacing: Spacing.s)) : AnyLayout(HStackLayout(spacing: Spacing.s))
        layout {
            button("Reject", symbol: "xmark", value: .reject)
            button("Keep", symbol: "checkmark", value: .keep)
        }
    }

    private func button(_ title: String, symbol: String, value: LTDecision) -> some View {
        let chosen = decision == value
        return Button {
            set(chosen ? .undecided : value)
        } label: {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, minHeight: HitTarget.minimum)
        }
        .buttonStyle(.bordered)
        .tint(chosen ? .accentColor : .secondary)
        .accessibilityValue(chosen ? "Selected" : "")
        .accessibilityHint(chosen ? "Makes the photo Undecided" : "")
    }
}
