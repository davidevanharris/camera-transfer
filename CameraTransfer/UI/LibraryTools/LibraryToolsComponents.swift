import SwiftUI
import Photos
import UIKit

// MARK: - Access

/// Plain words for why the tools are off and the one step that turns them on (pure).
enum LTAccessWording {
    enum Action: Equatable {
        /// iOS already allows Full Access (or has not asked): switch the app to Full library.
        case enable(String)
        /// Only iOS Settings can change it.
        case openSettings(String)
    }

    static func message(mode: PhotoAccessMode, status: PHAuthorizationStatus, appName: String) -> String {
        switch status {
        case .authorized where mode == .fullLibrary:
            return "Full access to Photos is on."
        case .authorized:
            return "These tools read your whole Photos library to find duplicates, check for problems and sort photos by subject. iOS already allows this, but \(appName) is set to \u{201C}Add to Photos only\u{201D}. Turn on \u{201C}Full access to Photos\u{201D} below, or in Settings \u{203A} Photos Access & Saving, to use them. Everything stays on this device; nothing is sent anywhere."
        case .notDetermined:
            return "These tools read your whole Photos library to find duplicates, check for problems and sort photos by subject. It all happens on this device, offline. Choose \u{201C}Allow Full Access\u{201D} when iOS asks."
        case .limited:
            return "iOS gave \(appName) Limited Access, which shows only the photos you picked, so these tools cannot see your whole library. To use them, choose Full Access for \(appName) in iOS Settings \u{203A} Privacy & Security \u{203A} Photos."
        default:
            return "Photos access is off for \(appName) in iOS Settings. To use these tools, choose Full Access in iOS Settings \u{203A} Privacy & Security \u{203A} Photos."
        }
    }

    static func action(mode: PhotoAccessMode, status: PHAuthorizationStatus) -> Action? {
        switch status {
        case .authorized where mode == .fullLibrary: return nil
        case .authorized: return .enable("Turn On Full Access")
        case .notDetermined: return .enable("Allow Full Access")
        default: return .openSettings("Open iOS Settings")
        }
    }
}

/// Shown instead of the tools while Full library access is off.
struct LTAccessCard: View {
    var onChange: () -> Void = {}
    @Environment(\.openURL) private var openURL
    @State private var status = PhotoAccess.readWriteStatus()
    @State private var working = false

    var body: some View {
        let mode = PhotoAccess.mode()
        let action = LTAccessWording.action(mode: mode, status: status)
        Banner(kind: .permission, title: "Needs Full Access to Photos",
               message: LTAccessWording.message(mode: mode, status: status, appName: AppIdentity.displayName),
               actionTitle: title(action), action: action == nil || working ? nil : { perform(action) })
            .onAppear { status = PhotoAccess.readWriteStatus() }
    }

    private func title(_ action: LTAccessWording.Action?) -> String? {
        switch action {
        case .enable(let text)?, .openSettings(let text)?: return text
        case nil: return nil
        }
    }

    private func perform(_ action: LTAccessWording.Action?) {
        switch action {
        case .enable?:
            working = true
            Task {
                status = await FullLibraryEnabler.enable(importer: nil)
                working = false
                onChange()
            }
        case .openSettings?:
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        case nil:
            break
        }
    }
}

// MARK: - Progress

/// The running job: "Checking 4,210 of 12,480", "for similar photos · About 3 min left", and Pause.
/// Pause keeps everything done so far; Resume continues from there.
struct LTProgressSection: View {
    let model: LibraryToolsModel
    /// Only for these jobs (nil: any).
    var jobs: Set<LibraryToolsModel.Job>?

    var body: some View {
        if let job = model.job, jobs?.contains(job) ?? true {
            let progress = model.progress ?? LTProgress(title: job.verb)
            Section {
                ProgressRow(title: progress.line, detail: progress.subline, value: progress.fraction,
                            cancelTitle: "Pause", onCancel: { model.cancel() })
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(progress.line). \(progress.subline ?? "")")
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityAction(named: "Pause") { model.cancel() }
            }
        }
    }
}

/// The slot under the content: the Undo message after an album change (8 s), else the screen's main
/// button. From AX3 the main button is not pinned; the screen shows it in its content instead
/// (`LTInlinePrimary`).
struct LTBottomBar: View {
    let model: LibraryToolsModel
    var primaryTitle: String?
    var primaryEnabled = true
    var primaryAction: () -> Void = {}
    @Environment(\.dynamicTypeSize) private var typeSize

    private var showsUndo: Bool { model.undo != nil && model.job == nil }
    private var showsPrimary: Bool { primaryTitle != nil && model.job == nil && BottomActionLayout.pins(typeSize) }

    var body: some View {
        // The shared bottom bar (solid backing): list text never shows through a disabled button.
        Group {
            if showsUndo || showsPrimary {
                BottomActionBar {
                    if let undo = model.undo, model.job == nil {
                        LTUndoBanner(text: undo.message, undo: { model.performUndo() })
                            .task(id: undo.id) {
                                // Longer while VoiceOver is on, so the message can be found and acted on.
                                let seconds: UInt64 = UIAccessibility.isVoiceOverRunning ? 30 : 8
                                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                                model.dismissUndo(undo.id)
                            }
                            .onAppear {
                                UIAccessibility.post(notification: .announcement, argument: undo.message + " Undo available.")
                            }
                    } else if let primaryTitle {
                        Button(action: primaryAction) {
                            Text(primaryTitle)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                        }
                        .buttonStyle(.dsPrimary)
                        .disabled(!primaryEnabled)
                    }
                }
            }
        }
        .animation(.default, value: model.undo?.id)
    }
}

/// The main button inside the content, from AX3 (where a pinned button would take too much of the screen).
struct LTInlinePrimary: View {
    let model: LibraryToolsModel
    var title: String?
    var enabled = true
    var action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let title, typeSize >= .accessibility3, model.job == nil, model.undo == nil {
            Section {
                Button(action: action) {
                    Text(title).frame(maxWidth: .infinity)
                }
                .buttonStyle(.dsPrimary)
                .disabled(!enabled)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
        }
    }
}

/// "Added 46 photos to the album “Similar Photos to Review”." with Undo.
struct LTUndoBanner: View {
    let text: String
    let undo: (() -> Void)?

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color.dsSuccess)
                .accessibilityHidden(true)
            Text(text)
                .font(.footnote.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let undo {
                Button("Undo", action: undo)
                    .font(.body.weight(.semibold))
                    .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
                    .keyboardShortcut("z", modifiers: .command)
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.s)
        .frame(minHeight: 56)
        .dsFloatingBar(cornerRadius: 28)
        .accessibilityElement(children: .contain)
    }
}

/// The last message (result, pause or problem), dismissable; Resume after a pause.
struct LTMessageSection: View {
    let model: LibraryToolsModel

    var body: some View {
        if let message = model.message, model.job == nil {
            Section {
                HStack(alignment: .top, spacing: Spacing.m) {
                    if model.paused {
                        Image(systemName: "pause.circle.fill")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    Text(message)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button {
                        model.message = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss")
                }
                if model.paused {
                    Button("Resume") { model.resume() }
                }
            }
        }
    }
}

// MARK: - Scope

enum LTScopeChoice: String, CaseIterable, Identifiable {
    case last30Days
    case thisYear
    case whole
    case lastYear
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .whole: return "All Photos"
        case .thisYear: return "This Year"
        case .lastYear: return "Last Year"
        case .last30Days: return "Last 30 Days"
        case .custom: return "Choose Dates"
        }
    }

    /// The scope and how to name it in messages.
    func scope(from: Date, to: Date, now: Date = Date(), calendar: Calendar = .current) -> (scope: LTScope, text: String) {
        switch self {
        case .whole:
            return (.whole, "All photos")
        case .thisYear:
            let year = calendar.component(.year, from: now)
            let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? now
            return (LTScope.days(from: start, to: now, calendar: calendar), "\(year)")
        case .lastYear:
            let year = calendar.component(.year, from: now) - 1
            let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? now
            let end = calendar.date(from: DateComponents(year: year, month: 12, day: 31)) ?? now
            return (LTScope.days(from: start, to: end, calendar: calendar), "\(year)")
        case .last30Days:
            let start = calendar.date(byAdding: .day, value: -29, to: now) ?? now
            return (LTScope.days(from: start, to: now, calendar: calendar), "The last 30 days")
        case .custom:
            let style = Date.FormatStyle(date: .abbreviated, time: .omitted)
            return (LTScope.days(from: from, to: to, calendar: calendar),
                    "\(min(from, to).formatted(style)) to \(max(from, to).formatted(style))")
        }
    }
}

struct LTScopeSection: View {
    @Binding var choice: LTScopeChoice
    @Binding var from: Date
    @Binding var to: Date
    var footer: String

    var body: some View {
        Section {
            Picker("Photos to Check", selection: $choice) {
                ForEach(LTScopeChoice.allCases) { Text($0.title).tag($0) }
            }
            if choice == .custom {
                DatePicker("From", selection: $from, displayedComponents: .date)
                DatePicker("To", selection: $to, displayedComponents: .date)
            }
        } header: {
            Text("Photos to Check")
        } footer: {
            Text(footer)
        }
    }
}

// MARK: - Thumbnails

/// Small images of library items, from the device only (never downloaded from iCloud).
@MainActor
final class LTThumbnailLoader {
    static let shared = LTThumbnailLoader()
    private let manager = PHCachingImageManager()
    private let cache = NSCache<NSString, UIImage>()
    /// Decoded bytes the cache may hold: Photos can return images larger than asked, so a count alone
    /// could reach hundreds of MB next to the Vision work of a scan.
    static let costLimit = 40_000_000
    private var memoryWarning: NSObjectProtocol?

    init() {
        cache.countLimit = 600
        cache.totalCostLimit = Self.costLimit
        memoryWarning = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                               object: nil, queue: .main) { [cache] _ in
            cache.removeAllObjects()
        }
    }

    /// Decoded size of an image in bytes (what it costs in memory, not on disk).
    nonisolated static func cost(of image: UIImage) -> Int {
        if let cg = image.cgImage { return cg.bytesPerRow * cg.height }
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        return Int(pixels.isFinite ? pixels * 4 : 0)
    }

    /// Empties the cache (a memory warning does this too).
    func removeAll() {
        cache.removeAllObjects()
    }

    /// Whether an image for `key` is cached (for tests).
    func cachedImage(_ id: String, side: CGFloat) -> UIImage? {
        cache.object(forKey: "\(id)|\(Int(side))" as NSString)
    }

    /// Stores an image with its decoded size as the cost.
    func store(_ image: UIImage, for id: String, side: CGFloat) {
        cache.setObject(image, forKey: "\(id)|\(Int(side))" as NSString, cost: Self.cost(of: image))
    }

    func image(for id: String, side: CGFloat) async -> UIImage? {
        let key = "\(id)|\(Int(side))" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: LTPhotoKit.fetchOptions()).firstObject else {
            return nil
        }
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isSynchronous = false
        let manager = self.manager
        let image: UIImage? = await withCheckedContinuation { continuation in
            let once = LTOnce()
            manager.requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill,
                                 options: options) { image, info in
                // Photos calls back once for high-quality requests; never resume twice regardless.
                let degraded = (info?[PHImageResultIsDegradedKey] as? NSNumber)?.boolValue ?? false
                guard !degraded || image == nil, once.claim() else { return }
                continuation.resume(returning: image)
            }
        }
        if let image { store(image, for: id, side: side) }
        return image
    }
}

/// True only for the first caller.
final class LTOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

struct LTThumbnail: View {
    let id: String
    var side: CGFloat
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Rectangle().fill(Color.dsInset)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: Radius.thumbnail, style: .continuous))
        .accessibilityHidden(true)
        .task(id: id) {
            image = await LTThumbnailLoader.shared.image(for: id, side: side * scale)
        }
    }
}

// MARK: - Rows

/// A tool on the Library Tools screen: icon, title and one sentence.
struct LTToolRow: View {
    let title: String
    let subtitle: String
    let symbol: String
    var tint: Color = .accentColor

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            IconTile(symbol: symbol, tint: tint, size: 36, solid: true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title).font(.body.weight(.medium))
                Text(subtitle)
                    .font(.dsSecondary)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, Spacing.xxs)
    }
}

enum LTDates {
    /// "Sat 12 Dec 2026, 14:02".
    static func long(_ created: Int64?) -> String {
        guard let created else { return "No date" }
        return Date(timeIntervalSince1970: TimeInterval(created))
            .formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year().hour().minute())
    }

    static func text(_ created: Int64?) -> String {
        guard let created else { return "No date" }
        return Date(timeIntervalSince1970: TimeInterval(created)).formatted(date: .abbreviated, time: .shortened)
    }
}

/// "Show 200 More" for long lists.
struct LTShowMoreButton: View {
    let shown: Int
    let total: Int
    let action: () -> Void

    var body: some View {
        if shown < total {
            Button("Show \(LTFormat.count(min(200, total - shown))) More (\(LTFormat.count(total - shown)) Left)", action: action)
        }
    }
}
