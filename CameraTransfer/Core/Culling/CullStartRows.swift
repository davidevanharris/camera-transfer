import Foundation

/// Which rows the Cull start screen's Bursts page shows, so it never offers the same card twice.
///
/// - The remembered card or folder is a row inside Continue Reviewing (not a section of its own), and only
///   when Continue Reviewing does not list it already.
/// - Continue Reviewing shows when it has saved culls, a notice, or the remembered card.
/// - "Cull Before Importing" is one row in Cull From. When the Import tab has a card or folder open, the
///   row is named for it and starts from it; otherwise it asks for one.
struct CullStartRows: Equatable {
    enum CardRow: Equatable {
        /// The card or folder open in the Import tab.
        case card(name: String)
        /// Nothing open in Import: the row asks for a card or folder.
        case chooseCard
    }

    /// The remembered card's name, shown as a row in Continue Reviewing (nil: no row).
    let rememberedRow: String?
    /// Continue Reviewing has something to show.
    let showsContinueSection: Bool
    /// The one "Cull Before Importing" row.
    let card: CardRow

    /// - Parameters:
    ///   - rememberedFolderName: the remembered card or folder, when there is one.
    ///   - savedFolderTitles: titles of the folder culls Continue Reviewing lists.
    ///   - hasSavedCulls: Continue Reviewing lists at least one cull (of any kind).
    ///   - hasNotice: Continue Reviewing has a notice to show.
    ///   - importFolderName: the card or folder open in the Import tab, when culling can read it.
    static func decide(rememberedFolderName: String?, savedFolderTitles: [String], hasSavedCulls: Bool,
                       hasNotice: Bool, importFolderName: String?) -> CullStartRows {
        let remembered = rememberedFolderName.flatMap { name -> String? in
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !savedFolderTitles.contains(name) else { return nil }
            return name
        }
        let importName = importFolderName.flatMap { name -> String? in
            name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : name
        }
        return CullStartRows(rememberedRow: remembered,
                             showsContinueSection: hasSavedCulls || hasNotice || remembered != nil,
                             card: importName.map { .card(name: $0) } ?? .chooseCard)
    }

    // MARK: Wording

    /// The remembered card's row: what it says under the name, and its action.
    static let rememberedSubtitle = "Your Keep and Reject marks are saved"
    static let rememberedAction = "Continue"

    /// "Cull Before Importing…", or "Cull <card> Before Importing…" when Import has one open.
    var cardRowTitle: String {
        switch card {
        case .card(let name): return "Cull \(name) Before Importing\u{2026}"
        case .chooseCard: return "Cull Before Importing\u{2026}"
        }
    }

    /// Read by VoiceOver after the title.
    var cardRowHint: String {
        switch card {
        case .card: return "Review the card's bursts, then import the ones you keep."
        case .chooseCard: return "Choose a card or folder, review its bursts, then import the ones you keep."
        }
    }
}
