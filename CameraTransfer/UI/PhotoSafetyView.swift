import SwiftUI

/// "What this app can and can't do to your photos": one page, reachable from Settings and from every
/// place that asks for Photos access. Every line must stay true of the code; the comment above each
/// line names the code path it rests on. Change the line when the code changes.
struct PhotoSafetyView: View {
    /// Changes to details and albums in Photos (audit M5), listed with the changes that need your go-ahead.
    /// - Capture time: AdjustCaptureTimeView -> ImportMetadataPhotos.setDates (PHAssetChangeRequest.creationDate),
    ///   only this import's photos, behind a button that names the count; UndoCenter offers Undo after, and the
    ///   import's History entry offers Undo This Change later (HistoryMetadataChangesSection, MetadataUndoPlanner).
    /// - Location: MatchLocationsView -> ImportMetadataPhotos.setLocations, only photos without a location;
    ///   Undo clears only the locations it added (and, from History, only if the photo still has that location).
    /// - Album removals: undo of an album add (LibraryToolsPhotoKit.remove, ShareFlow, SubjectAlbums) takes out
    ///   only what that add put in; Cull's import keeps "Cull – Rejects" in step (CullPhotosActions.removeFromAlbum).
    static let detailRows: [(symbol: String, title: String, detail: String)] = [
        ("clock.arrow.circlepath",
         "Change the capture time of imported photos in Photos",
         "Adjust Capture Time changes the date and time saved with the photos of one import, in Photos. This is a change to the photo\u{2019}s details, not to the image file. The button shows how many photos change, and Undo appears right after. Later, that import\u{2019}s entry in History offers Undo This Change: it asks first, shows how many photos it will restore, and puts back only the capture times that change made."),
        ("mappin.and.ellipse",
         "Add locations to imported photos in Photos",
         "Match Locations adds a location to photos of one import that have none, in Photos. This is a change to the photo\u{2019}s details, not to the image file. The button shows how many photos change, and Undo appears right after and removes only the locations it added. Later, that import\u{2019}s entry in History offers Undo This Change: it asks first, shows the count, and removes only a location that change added, and only if the photo still has it."),
        // - Fix Times and Add Locations: TravelTimesView -> TravelPhotoLibrary.apply (PHAssetChangeRequest creationDate and
        //   location, only photos without a location, only cameras with a confirmed clock), after a preview that names
        //   the count; TravelChangeStore keeps the originals, so Undo This Change / Apply Again touch only what is unchanged.
        ("clock.badge.checkmark",
         "Fix times and add approximate locations in Photos",
         "Fix Times and Add Locations sets the date of photos from cameras whose clock zone you confirmed, and adds an approximate location to photos that have none, from photos taken with this \(DeviceWords.word) at about the same time. This is a change to the photo\u{2019}s details, not to the image file. A preview shows the count first; Undo appears right after, and Past Changes offers Undo This Change later, which puts back only what that change did."),
        ("rectangle.stack.badge.minus",
         "Take photos out of albums",
         "Undo after adding photos to an album takes out only the photos that were just added. While Cull imports, it takes photos you no longer reject out of its \u{201C}\(CullPhotosLibrary.rejectsAlbumTitle)\u{201D} album. Photos taken out of an album stay in your library.")
    ]

    var body: some View {
        List {
            Section {
                // Deleting from Photos exists only in CullPhotosSource.delete (PHAssetChangeRequest.deleteAssets)
                // and RawPairingExecutor.deleteAssets; iOS shows its own confirmation for every deleteAssets.
                SafetyRow(symbol: "trash.slash",
                          title: "Delete from your Photos library without iOS asking you",
                          detail: "iOS asks before anything is deleted, and deleted items stay in Recently Deleted for about 30 days.")
                // No code writes into an original image file: card files are only moved, deleted or given a
                // sidecar; the photo editor only reads originals (PhotoEditOriginal) and writes new files.
                // The only PHContentEditingOutputs are PhotoEditSaver.saveToOriginal and
                // LivePhotoLibrary.changeKeyPhoto (both listed below): Photos keeps the original of each.
                SafetyRow(symbol: "wand.and.rays.inverse",
                          title: "Change a picture's original image",
                          detail: "Original files on cards, in this app and in Photos keep their pixels. The editor saves new photos or files, or, only when you choose it, an edited version that Photos keeps beside the original (see below).")
                // NetworkPolicy refuses non-local addresses; OfflineGuaranteeTests scan the code on every build.
                SafetyRow(symbol: "network.slash",
                          title: "Use the internet",
                          detail: "It talks only to your cameras, on their own Wi-Fi or over Bluetooth. iCloud Photos, if you use it, syncs what's in Photos; that's Apple, not this app.")
            } header: {
                Text("Never").sectionLabel()
            }

            Section {
                // CullActionsView .deletePhotos and the burst review's "Delete Whole Burst" confirm first;
                // iOS then asks again (see above).
                SafetyRow(symbol: "trash",
                          title: "Delete photos you rejected from Photos",
                          detail: "After Last Look you confirm in the app, then iOS asks again. Photos keeps them in Recently Deleted for 30 days.")
                // RawPairingView shows the plan; RawPairingExecutor deletes replaced JPEGs through deleteAssets.
                SafetyRow(symbol: "camera.aperture",
                          title: "Replace JPEGs with RAW + JPEG (RAW catch-up)",
                          detail: "You see the plan first, and iOS asks before the old JPEGs are deleted.")
                // CullActionsView .applyPhotos (albums, Favorites, star ratings); the ♥ button writes isFavorite.
                SafetyRow(symbol: "heart",
                          title: "Set or remove Favorites, set star ratings, add to albums",
                          detail: "When you tap \u{2665} in Cull, or tap Apply after culling. Apply says beforehand how many photos become Favorites.")
                // CullActionsView .moveRejects and .writeSidecars, each behind a confirmation.
                SafetyRow(symbol: "folder.badge.minus",
                          title: "Move rejected files on a card into a \u{201C}\(CullRejectMover.folderName)\u{201D} folder, or write rating files",
                          detail: "Nothing is deleted, and you can move them back.")
                // Cull never deletes from a card (CullSessionModel.canDeleteDirectly is false for folders).
                SafetyRow(symbol: "sdcard",
                          title: "Cull never deletes from a card",
                          detail: "Rejected photos are skipped when you import; the card keeps every file. Only Import can delete from a card, and only when you turn that on.")
                // PhotoEditSaver.saveToOriginal (PHContentEditingOutput), only from the editor's Save sheet
                // choice "Save to Original in Photos"; an existing edit made elsewhere is replaced only after
                // the confirmation PhotoEditSaveWording.replaceOtherEdit*.
                SafetyRow(symbol: "slider.horizontal.3",
                          title: "Save an edit onto a photo in Photos",
                          detail: "Only when you choose \u{201C}Save to Original in Photos\u{201D} in the editor. Photos stores the edited version on that item and keeps the original; Revert in Photos removes the edit. If the photo already has an edit made in Photos or another app, the app asks first, because that edit is replaced.")
                // LivePhotoLibrary.changeKeyPhoto (PHContentEditingOutput), only from the editor's Change Key Photo
                // sheet after "Change the key photo?"; refused before any write when the item already has edits.
                SafetyRow(symbol: "livephoto",
                          title: "Change a Live Photo\u{2019}s key photo",
                          detail: "Only when you choose Change Key Photo in the editor and confirm. Photos keeps the original; Revert in Photos undoes it. A Live Photo that already has an edit is refused, so that edit is never replaced.")
                // BurstLivePhotoSheet: adds one new item (LivePhotoLibrary.add) after "Use This Photo"; the
                // burst's photos are only read. Rejecting the other frames is a separate, confirmed Cull mark.
                SafetyRow(symbol: "photo.badge.plus",
                          title: "Make a Live Photo from a burst",
                          detail: "Adds one new Live Photo to Photos after you confirm its key photo. The burst\u{2019}s photos are not changed. Rejecting the other frames is a separate choice, and it deletes nothing.")
                // LibraryView confirmation dialog before LibraryStore.delete.
                SafetyRow(symbol: "internaldrive",
                          title: "Delete files kept in this app",
                          detail: "Only files that are in this app, not in Photos.")
                ForEach(Self.detailRows, id: \.title) { row in
                    SafetyRow(symbol: row.symbol, title: row.title, detail: row.detail)
                }
            } header: {
                Text("Only when you confirm").sectionLabel()
            }

            Section {
                // ImportOptions.deleteAfterImport (off by default) + ImportStatusPanel confirmation.
                SafetyRow(symbol: "sdcard",
                          title: "Delete imported files from a card",
                          detail: "Only with \u{201C}Delete from the Card After Import\u{201D} on, only files whose import was checked, and you confirm.")
                // AutoTransferCoordinator.transfer: exports, then deletes the app's own copy unless "Keep a copy".
                SafetyRow(symbol: "bolt.horizontal",
                          title: "Add new shots to Photos automatically",
                          detail: "Auto-Transfer adds each new shot to Photos and then removes this app's own copy, unless you keep a copy.")
                // PhotoAccessMode.fullLibrary, and culling photos in Photos (read-write access).
                SafetyRow(symbol: "photo.on.rectangle.angled",
                          title: "Read your photo library",
                          detail: "Only with full access to Photos, or when you cull, pick the best of a day or use RAW catch-up with photos in Photos. It reads on this device only.")
                // LearnScanner: reads EXIF (first bytes of each file, isNetworkAccessAllowed = false) and stores only
                // per-camera totals in LearnStore; it has no write path to Photos or to files.
                SafetyRow(symbol: "graduationcap",
                          title: LearnWording.safetyTitle,
                          detail: LearnWording.safetyDetail)
            } header: {
                Text("Only if you turned it on").sectionLabel()
            } footer: {
                Text("With the standard \u{201C}Add to Photos only\u{201D} access, iOS lets this app add photos but not see or change any.")
            }
        }
        .navigationTitle("Your Photos")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SafetyRow: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(minWidth: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// A link to the safety page, for every place that asks for Photos access. Works in any container:
/// it opens the page in a sheet.
struct PhotoSafetyLink: View {
    var title = "What This App Can Do to Your Photos"
    @State private var show = false

    var body: some View {
        Button {
            show = true
        } label: {
            Label(title, systemImage: "checkmark.shield")
                .frame(minHeight: HitTarget.minimum)
        }
        .sheet(isPresented: $show) {
            NavigationStack {
                PhotoSafetyView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { show = false }
                        }
                    }
            }
        }
    }
}
