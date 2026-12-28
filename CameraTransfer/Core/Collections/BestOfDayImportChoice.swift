import Foundation

/// "An Import": Best Photos for one of this app's import sessions in Apple Photos. Shared by Best of the Day's
/// setup (BestOfDayView) and Ranked Days and Cards, so both pick and start an import the same way. Pure.
enum BestOfDayImportChoice {
    /// The picker row for a session: "Dec 12, 2025 · 48 photos".
    static func label(_ session: CullPhotosLibrary.ImportSession) -> String {
        "\(dayText(session)) · \(CountText.of(session.identifiers.count, "photo"))"
    }

    /// The scope for the chosen session, nil when there are none. An index past either end is clamped
    /// (the list can shrink while the screen is open).
    static func scope(_ sessions: [CullPhotosLibrary.ImportSession], index: Int) -> CullPhotosScope? {
        guard !sessions.isEmpty else { return nil }
        let session = sessions[min(max(0, index), sessions.count - 1)]
        return .assets(session.identifiers, title: "Imported \(dayText(session))")
    }

    static let emptyText = "This app has not imported photos yet."

    private static func dayText(_ session: CullPhotosLibrary.ImportSession) -> String {
        session.day.formatted(date: .abbreviated, time: .omitted)
    }
}
