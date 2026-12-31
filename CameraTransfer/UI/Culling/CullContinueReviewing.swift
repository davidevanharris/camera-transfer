import SwiftUI
import Photos
import Observation

/// The rows of Continue Reviewing, read from `CullSessionIndexStore`. Culls whose photos are all gone are
/// dropped quietly when the list is read.
@MainActor
@Observable
final class CullContinueList {
    static let shared = CullContinueList()

    private(set) var records: [CullSessionRecord] = []
    /// "Removed … from the list. No photos were deleted…", or why a row could not open.
    var notice: String?
    /// The overnight reminder was tapped: the Cull screen shows the list.
    var showRequested = false
    /// Notification permission, for the reminder's switch.
    private(set) var permission: NightReminder.Permission = .allowed
    /// Synthetic rows (sample screen): shown, never opened, counted or saved.
    private(set) var isSample = false

    @ObservationIgnored private let store: CullSessionIndexStore

    init(store: CullSessionIndexStore = .shared) {
        self.store = store
    }

    init(sample records: [CullSessionRecord], permission: NightReminder.Permission) {
        self.store = CullSessionIndexStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("ContinueSample"))
        self.records = CullSessionIndex.sorted(records)
        self.permission = permission
        self.isSample = true
    }

    func reload() async {
        guard !isSample else { return }
        let store = self.store
        records = await Task.detached(priority: .userInitiated) { store.records() }.value
        permission = await NightReminderPoster.currentPermission()
        // Photos scopes whose photos are all gone leave the list (only when the app can see photos: without
        // access every count is zero).
        guard CullPhotosAccess.level.canRead else { return }
        let photos = records.filter { $0.kind == .photos }
        guard !photos.isEmpty else { return }
        let counts = await Task.detached(priority: .utility) { () -> [String: Int] in
            var result: [String: Int] = [:]
            for record in photos {
                guard let scope = record.photosScope else { continue }
                result[record.id] = CullPhotosLibrary.count(scope, excludeFavorites: record.excludeFavorites)
            }
            return result
        }.value
        let kept = CullSessionIndex.droppingGone(records, counts: counts)
        guard kept.count != records.count else { return }
        records = kept
        await Task.detached(priority: .utility) { store.dropGone(counts: counts) }.value
    }

    /// "Remove from List": only the list changes; no photo, no mark.
    func remove(_ record: CullSessionRecord) {
        records.removeAll { $0.id == record.id }
        notice = CullContinueWording.removed(record.title)
        guard !isSample else { return }
        let store = self.store
        CullSessionModel.sessionWriter.async {
            store.remove(id: record.id)
            // Its offline copies go.
            Task { @MainActor in OfflineReviewPreparer.shared.kick() }
        }
    }

    /// Opens a row from its saved analysis and saved marks; only photos added since are analysed.
    func open(_ record: CullSessionRecord, in model: CullSessionModel) {
        notice = nil
        guard !isSample else { return }
        switch record.kind {
        case .photos:
            guard let scope = record.photosScope else { return }
            guard CullPhotosAccess.level.canRead else {
                notice = "This app can't see your photos now, so \(record.title) can't open. Allow access to Photos in iOS Settings; your marks are saved."
                return
            }
            model.start(PhotosCullSource(scope: scope, excludeFavorites: record.excludeFavorites))
        case .library:
            model.start(FileCullSource())
        case .folder:
            var stale = false
            guard let data = record.folderBookmark,
                  let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale),
                  CullFolderBookmark.isReachable(url) else {
                notice = "Connect \(record.title) to continue. Your marks are saved."
                return
            }
            CullFolderBookmark.remember(url)
            model.start(FileCullSource(folder: url))
        }
        // After `start` (which closes the cull that was open): the new photos are counted against this.
        model.resumeBaseline = record.photoCount
    }

    /// The reminder's switch was turned on: iOS is asked only when it never was.
    func turnOnReminder() async {
        NightAnalysisSettings.setWantsReminder(true)
        if NightReminder.shouldAskOnTurningOn(permission) {
            permission = await NightReminderPoster.requestPermission()
        }
    }
}

/// Continue Reviewing at the top of the Cull screen: unfinished culls, most recent first. Tapping one opens it
/// at once from the saved analysis and marks; swiping offers Remove from List (no photo is deleted).
struct CullContinueReviewingSection: View {
    let list: CullContinueList
    let model: CullSessionModel
    /// The remembered card when the list does not name it already (`CullStartRows`), and how to open it.
    var rememberedName: String? = nil
    var openRemembered: () -> Void = {}
    @AppStorage(SettingsKey.cullAllowICloudDownload) private var allowICloud = false
    private let offline = OfflineReviewPreparer.shared

    var body: some View {
        if !list.records.isEmpty || list.notice != nil || rememberedName != nil {
            Section {
                ForEach(list.records) { record in
                    Button {
                        list.open(record, in: model)
                    } label: {
                        // With the setting off one line below says so, not every row.
                        CullSessionRow(record: record,
                                       offline: allowICloud && !list.isSample ? offline.statuses[record.id] : nil)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button {
                            list.remove(record)
                        } label: {
                            Label(CullContinueWording.remove, systemImage: "minus.circle")
                        }
                        .tint(.gray)
                    }
                    .accessibilityAction(named: CullContinueWording.remove) { list.remove(record) }
                }
                if !allowICloud, !list.isSample, list.records.contains(where: { $0.kind == .photos }) {
                    // A plain button: nothing is presented from this row.
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                        Text(OfflineReviewWording.needsSwitchLine)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: Spacing.s)
                        Button(OfflineReviewWording.turnOn) {
                            allowICloud = true
                            offline.kick()
                        }
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.borderless)
                        .frame(minHeight: HitTarget.minimum)
                    }
                }
                if let rememberedName {
                    Button(action: openRemembered) {
                        CullLeadRow(title: rememberedName, subtitle: CullStartRows.rememberedSubtitle,
                                    symbol: "sdcard", action: CullStartRows.rememberedAction)
                    }
                    .buttonStyle(.plain)
                }
                if let notice = list.notice {
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if list.permission == .notDetermined && NightAnalysisSettings.isEnabled() && !list.records.isEmpty {
                    Toggle(NightReminder.switchTitle, isOn: Binding(get: { false }, set: { on in
                        if on { Task { await list.turnOnReminder() } }
                    }))
                    .font(.subheadline)
                }
            } header: {
                Text(CullContinueWording.sectionTitle).sectionLabel()
            } footer: {
                if !list.records.isEmpty { Text(CullContinueWording.footer) }
            }
        }
    }
}

/// One unfinished cull: a small picture, the name, the dates, the counts.
struct CullSessionRow: View {
    let record: CullSessionRecord
    /// How far its photos are from being ready offline (nil: not shown).
    var offline: OfflineReviewStatus? = nil

    var body: some View {
        let dates = CullContinueWording.dateRange(first: record.firstDate, last: record.lastDate)
        HStack(spacing: Spacing.m) {
            CullSessionThumbnail(record: record)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(record.title)
                    .font(.headline)
                    .lineLimit(2)
                if let dates, dates != record.title {
                    Text(dates).font(.footnote).foregroundStyle(.secondary)
                }
                Text(CullContinueWording.detail(record))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospaced()
                if let note = CullContinueWording.note(record) {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(CullSessionIndex.isStale(record) ? Color.orange : Color.secondary)
                }
                if let offline {
                    OfflineReviewStatusLine(status: offline)
                }
            }
            Spacer(minLength: Spacing.s)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 64)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([CullContinueWording.accessibility(record, dates: dates),
                             offline.map { OfflineReviewWording.line($0) }].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }
}

/// The row's picture: a Photos thumbnail already on the device (never downloaded), else a symbol.
struct CullSessionThumbnail: View {
    let record: CullSessionRecord
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.secondary.opacity(0.15))
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 52, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
        .task(id: record.thumbnailAssetID) { await load() }
    }

    private var symbol: String {
        switch record.kind {
        case .photos: return "photo.on.rectangle"
        case .folder: return "sdcard"
        case .library: return AppTab.onDevice.symbol
        }
    }

    private func load() async {
        guard let identifier = record.thumbnailAssetID, CullPhotosAccess.level.canRead,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else { return }
        let result = await PhotosImageRequest.request(asset, targetSize: CGSize(width: 156, height: 156),
                                                      deliveryMode: .opportunisticSingle, network: false)
        image = result.image
    }
}
