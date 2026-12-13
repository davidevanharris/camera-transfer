import SwiftUI
import UIKit

/// "Share to Shared Album…": the chosen photos go to the system share sheet, where "Add to Shared Album"
/// is Apple's own activity. See `CullSharedAlbum.swift` for what iOS allows and what it does not.
struct CullSharedAlbumSheet: View {
    let model: CullSessionModel
    let ids: [CullContentID]

    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.cullShareOnlyAlbum) private var onlySharedAlbum = true
    @AppStorage(SettingsKey.cullShareCaptionAsText) private var captionAsText = true
    @State private var caption = ""
    @State private var busy = false
    @State private var status: String?
    @State private var probe = CullSharedAlbumProbe()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("\(ids.count) photo\(ids.count == 1 ? "" : "s")")
                        .font(.headline)
                    TextField("Caption for the group (optional)", text: $caption, axis: .vertical)
                        .lineLimit(2...5)
                } footer: {
                    Text("When you share, the caption is copied to the clipboard. If the Shared Album sheet does not show it, tap its comment field and paste.")
                }
                Section {
                    Toggle("Hide Messages, Mail, AirDrop and the like", isOn: $onlySharedAlbum)
                    Toggle("Also pass the caption as text", isOn: $captionAsText)
                } footer: {
                    Text("iOS gives apps no way to pick \"Add to Shared Album\" for you, so you tap it in the share sheet. Hiding the other Apple activities puts it near the top; other apps' share extensions still appear. If \"Add to Shared Album\" is missing, turn off \"Also pass the caption as text\" and try again.")
                }
                Section {
                    Button {
                        Task { await share() }
                    } label: {
                        if busy {
                            HStack { ProgressView(); Text("Preparing photos\u{2026}") }
                        } else {
                            Label("Share to a Shared Album\u{2026}", systemImage: "rectangle.stack.badge.person.crop")
                        }
                    }
                    .disabled(busy || ids.isEmpty)
                    if let status {
                        Text(status).font(.footnote)
                    }
                } footer: {
                    Text(probe.summary + " The app uploads nothing itself; the system's Photos service sends the photos to the album.")
                }
            }
            .navigationTitle("Shared Album")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .task {
                probe = await Task.detached(priority: .utility) { CullSharedAlbumProbe.run() }.value
            }
        }
    }

    private func share() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        status = nil
        let items = ids.compactMap { model.item($0) }
        let prepared = await CullShareExport.prepare(items, allowNetwork: CullPreferences.allowICloudDownload())
        guard !prepared.files.isEmpty else {
            status = "Nothing to share: " + (prepared.failures.first ?? "no photos could be read.")
            try? FileManager.default.removeItem(at: prepared.folder)
            return
        }
        let text = CullSharePlanner.caption(caption)
        if let text { UIPasteboard.general.string = text }
        var activityItems: [Any] = prepared.files
        if let text, captionAsText { activityItems.append(CullCaptionItem(caption: text)) }
        let folder = prepared.folder
        let presented = CullActivityPresenter.present(items: activityItems,
                                                      excluded: CullSharePlanner.excludedActivities(onlySharedAlbum: onlySharedAlbum)) { activity, completed in
            try? FileManager.default.removeItem(at: folder)
            model.appendLog("Share sheet: \(completed ? "shared" : "closed")\(activity.map { " (\($0.rawValue))" } ?? "")")
        }
        if !presented {
            try? FileManager.default.removeItem(at: folder)
            status = "The share sheet could not be shown."
            return
        }
        var line = "\(prepared.files.count) photo(s) in the share sheet."
        if text != nil { line += " Caption copied to the clipboard." }
        if !prepared.failures.isEmpty { line += " \(prepared.failures.count) could not be prepared: " + prepared.failures.prefix(2).joined(separator: "; ") }
        status = line
    }
}

/// The caption as a share-sheet item: text for activities that take text, and the subject line.
final class CullCaptionItem: NSObject, UIActivityItemSource {
    let caption: String

    init(caption: String) {
        self.caption = caption
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        caption
    }

    func activityViewController(_ activityViewController: UIActivityViewController, itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
        caption
    }

    func activityViewController(_ activityViewController: UIActivityViewController, subjectForActivityType activityType: UIActivity.ActivityType?) -> String {
        caption
    }
}

/// Presents UIActivityViewController over the top view controller (a popover on iPad).
enum CullActivityPresenter {
    @MainActor
    @discardableResult
    static func present(items: [Any], excluded: [UIActivity.ActivityType],
                        completion: @escaping @MainActor (UIActivity.ActivityType?, Bool) -> Void) -> Bool {
        guard let top = CullPhotosAccess.topViewController() else { return false }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.excludedActivityTypes = excluded
        controller.completionWithItemsHandler = { activity, completed, _, _ in
            Task { @MainActor in completion(activity, completed) }
        }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
        return true
    }
}

extension SettingsKey {
    /// Shared Album sharing: hide the other documented system activities (on by default).
    static let cullShareOnlyAlbum = "cullShareOnlyAlbum"
    /// Shared Album sharing: pass the caption to the share sheet as text too (on by default).
    static let cullShareCaptionAsText = "cullShareCaptionAsText"
}
