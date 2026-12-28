import SwiftUI
import Photos

/// Where the automatic start of a trusted card stands (see `AutoImportRule`).
struct AutoImportState: Equatable {
    /// A trusted card is being checked: its start sheet waits for the rule once the card is read.
    var pendingSourceID: String?
    /// The card whose automatic start was held, and why (the start sheet says it).
    var heldSourceID: String?
    var hold: AutoImportHold?
}

extension ImporterModel {
    // MARK: The switch

    /// Whether "Import new photos as soon as this card connects" is on for a source's card.
    func autoImportEnabled(for sourceID: String) -> Bool {
        guard let id = cardRecord(for: sourceID)?.id else { return false }
        return CardNicknameStore.shared.records().first { $0.id == id }?.autoImport == true
    }

    func setAutoImport(_ on: Bool, for sourceID: String) {
        guard let id = cardRecord(for: sourceID)?.id else { return }
        CardNicknameStore.shared.setAutoImport(on, for: id)
        ImportLog.shared.append("Automatic import \(on ? "on" : "off") for a card")
    }

    // MARK: Connecting

    /// Called where the start sheet would be shown for a newly connected card. For a trusted card the
    /// sheet waits until the card is read (`finishAutoImportCheck`); returns true then.
    func holdStartSheetForAutoImport(_ sourceID: String) -> Bool {
        if autoImportState.heldSourceID == sourceID { autoImportState.heldSourceID = nil; autoImportState.hold = nil }
        guard !SampleMode.isActive, autoImportEnabled(for: sourceID) else { return false }
        autoImportState.pendingSourceID = sourceID
        return true
    }

    /// The card was read: start it automatically, or show the start sheet saying why not. Runs at most
    /// once per connection: `pendingSourceID` is set only where the start sheet is shown once per
    /// connection, and cleared here.
    func finishAutoImportCheck(_ sourceID: String) {
        guard autoImportState.pendingSourceID == sourceID else { return }
        autoImportState.pendingSourceID = nil
        // A start sheet is on screen (another card's, or this card's opened by hand): never start
        // behind it, and never replace it. The person chooses there.
        if startSheetSourceID != nil {
            ImportLog.shared.append("Automatic import skipped: a start sheet is open")
            return
        }
        // Gone or replaced while it was read.
        guard currentSourceID == sourceID else { return }
        let decision = AutoImportRule.decide(autoImportInput(for: sourceID))
        let name = displayName(for: sourceID) ?? "The card"
        switch decision {
        case .nothingNew:
            break
        case .off:
            // Turned off while the card was read: the start sheet shows as it would have.
            if !plannedUnits.isEmpty,
               !unfinishedSessions.contains(where: { $0.header.sourceID == sourceID }) {
                startSheetSourceID = sourceID
            }
        case .start:
            ImportLog.shared.append("Automatic import: starting with the options saved for the card")
            setSelection([])
            // Said first, so anything startImport says (waiting, queued, nothing to import) replaces it.
            message = "Importing new photos from \(NameInText.quoted(name)) automatically. Pause or End Import stops it."
            startImport()
        case .hold(let hold):
            ImportLog.shared.append("Automatic import held: \(hold)")
            autoImportState.heldSourceID = sourceID
            autoImportState.hold = hold
            // As the start sheet itself: not when an unfinished import of this card comes first.
            if !unfinishedSessions.contains(where: { $0.header.sourceID == sourceID }) {
                startSheetSourceID = sourceID
            }
        }
    }

    /// The card could not be read: nothing starts.
    func cancelAutoImportCheck(_ sourceID: String) {
        if autoImportState.pendingSourceID == sourceID { autoImportState.pendingSourceID = nil }
    }

    /// The facts the rule needs, for the open card.
    func autoImportInput(for sourceID: String) -> AutoImportInput {
        let units = currentSourceID == sourceID ? plannedUnits : []
        let estimate = ImportSpace.estimate(units: units, available: ImportSpace.availableBytes(),
                                            destination: options.destination, keepCopy: options.alsoKeepCopy)
        let facts = ImportStartFacts.make(unitSizes: units.map { ($0.totalSize, $0.isVideo) },
                                          needed: estimate.needed, available: estimate.available)
        let record = cardRecord(for: sourceID)
        // The card's ids, newest first: choices saved under an id the card had before still count.
        let cardIDs = record.map { [$0.id] + ($0.formerIDs ?? []).reversed() } ?? []
        let saved = cardIDs.lazy.compactMap { ImportChoicesStore.shared.choices(cardKey: $0, cameraModel: nil) }.first
        let names = Set([displayName(for: sourceID), sources.first { $0.id == sourceID }?.name,
                         record?.lastVolumeName].compactMap { $0 })
        let otherWaiting = !queuedImports.isEmpty || unfinishedSessions.contains { state in
            state.header.sourceID != sourceID && !sources.contains { $0.id == state.header.sourceID }
                && marks.mark(for: state.header.sessionID) == nil
                && state.remaining(includingFailed: false).count > state.stagedAwaitingIDs.count
        }
        return AutoImportInput(switchOn: autoImportEnabled(for: sourceID),
                               newPhotos: units.count,
                               hasUnfinishedImport: unfinishedSessions.contains { $0.header.sourceID == sourceID },
                               lastImportFailed: AutoImportRule.lastImportFailed(history: history, cardIDs: Set(cardIDs), cardNames: names),
                               importRunning: isImporting,
                               otherCardWaiting: otherWaiting,
                               spaceShort: facts.spaceIsShort || facts.available == nil,
                               savedChoices: saved,
                               currentOptions: options,
                               photosCannotAdd: !Self.photosCanAdd())
    }

    /// The card's stable id for its Import History entry (nil when the card is not known now).
    func historyCardID(for state: ImportSessionState) -> String? {
        cardRecord(for: state.header.sourceID)?.id
    }

    private static func photosCanAdd() -> Bool {
        let allowed: (PHAuthorizationStatus) -> Bool = { $0 == .authorized || $0 == .limited }
        return allowed(PHPhotoLibrary.authorizationStatus(for: .readWrite))
            || allowed(PHPhotoLibrary.authorizationStatus(for: .addOnly))
    }
}

// MARK: - Start sheet parts

/// The switch in the start sheet's options.
struct ImportAutoImportToggle: View {
    @Bindable var model: ImporterModel
    let sourceID: String
    @State private var isOn = false

    var body: some View {
        if model.cardRecord(for: sourceID) != nil {
            Divider().padding(.leading, Spacing.screen)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Toggle(isOn: Binding(get: { isOn }, set: { value in
                    isOn = value
                    model.setAutoImport(value, for: sourceID)
                })) {
                    Text("Import New Photos Automatically").font(.body)
                }
                Text("When this card connects, its new photos are imported with the options saved for it. Never deletes from the card. Waits for you when space is short or an earlier import needs attention.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Spacing.screen)
            .padding(.vertical, Spacing.s)
            .frame(minHeight: HitTarget.minimum)
            .onAppear { isOn = model.autoImportEnabled(for: sourceID) }
        }
    }
}

/// Under the card's name: why this trusted card was not imported automatically.
struct ImportAutoImportHeldNote: View {
    let model: ImporterModel
    let sourceID: String

    var body: some View {
        if model.autoImportState.heldSourceID == sourceID, let hold = model.autoImportState.hold {
            Label {
                Text(hold.note).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "pause.circle.fill").foregroundStyle(StatusStyle.amber)
            }
            .font(.subheadline)
            .padding(.horizontal, Spacing.screen)
            .accessibilityElement(children: .combine)
        }
    }
}
