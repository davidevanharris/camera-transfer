import Foundation

/// A problem in plain language (docs/STATUS-LANGUAGE.md › Errors): what happened, what is safe, what
/// to do, and one primary button. Screens build one and show it with `PlainErrorCard`.
struct PlainError: Identifiable, Equatable, Sendable {
    let id = UUID()
    /// "Couldn't add 3 files to Photos"
    var whatHappened: String
    /// "Your files are still in this app."
    var whatIsSafe: String
    /// "Allow adding in iOS Settings, then try again."
    var whatToDo: String
    /// The one primary button ("Try Again", "Open Settings"); nil for none.
    var primaryTitle: String?

    static func == (lhs: PlainError, rhs: PlainError) -> Bool {
        lhs.whatHappened == rhs.whatHappened && lhs.whatIsSafe == rhs.whatIsSafe
            && lhs.whatToDo == rhs.whatToDo && lhs.primaryTitle == rhs.primaryTitle
    }

    /// Adding files kept in this app to Photos failed.
    static func addToPhotosFailed(count: Int, reason: String) -> PlainError {
        PlainError(whatHappened: count == 1 ? "Couldn't add the file to Photos" : "Couldn't add \(count) files to Photos",
                   whatIsSafe: "The files are still in this app. Nothing was changed in Photos.",
                   whatToDo: reason,
                   primaryTitle: count == 1 ? "Try Again" : "Try \(count) Files Again")
    }

    /// A one-string message for toasts and banners: the plain sentences (what happened, what is safe, what to do)
    /// first, the system's own reason only as a second "Details" line.
    static func line(_ plain: String, detail: String?) -> String {
        guard let detail, !detail.isEmpty else { return plain }
        return plain + "\nDetails: " + detail
    }

    /// Some files kept in this app could not be deleted.
    static func deleteFailed(failed: Int) -> PlainError {
        PlainError(whatHappened: failed == 1 ? "Couldn't delete 1 file" : "Couldn't delete \(failed) files",
                   whatIsSafe: "They are still stored in this app. Copies on the camera and in Photos are untouched.",
                   whatToDo: "Try again. If it keeps failing, restart the app.",
                   primaryTitle: failed == 1 ? "Try Again" : "Try \(failed) Files Again")
    }
}
