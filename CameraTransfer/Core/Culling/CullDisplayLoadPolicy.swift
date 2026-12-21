import Foundation

/// What a review screen does when the full-size photo did not load: nothing (the load was cut short),
/// show a smaller copy with a short note, or say why the photo cannot be shown.
enum CullDisplayLoadPolicy {
    enum Decision: Equatable {
        /// The load was cancelled (the frame changed, the screen closed): not a failure, nothing to show
        /// and nothing to remember.
        case cancelled
        /// The full-size image could not be made but a smaller one exists: show it, with this note.
        case showSmaller(note: String)
        /// Nothing to show: this is why.
        case failed(reason: String)
    }

    /// `smallerLongEdge` is the long edge of a smaller copy that could stand in, if one exists.
    static func decide(error: Error, taskCancelled: Bool, name: String, smallerLongEdge: Int?) -> Decision {
        if isCancellation(error, taskCancelled: taskCancelled) { return .cancelled }
        let why = reason(for: error, name: name)
        if let edge = smallerLongEdge, edge > 0 {
            return .showSmaller(note: "Showing a \(edge) px copy. \(why)")
        }
        return .failed(reason: why)
    }

    /// A cancelled task, or an error that only says "cancelled". Checked on the task as well as the error:
    /// a request cut short by cancellation often ends in an ordinary error (e.g. "not on this device"),
    /// which would otherwise be shown as the reason.
    static func isCancellation(_ error: Error, taskCancelled: Bool) -> Bool {
        if taskCancelled || error is CancellationError { return true }
        let ns = error as NSError
        return ns.domain == NSCocoaErrorDomain && ns.code == NSUserCancelledError
    }

    /// The reason in words: the error's own description when it has one, else the system's wording, so
    /// the message is never a bare "could not be shown".
    static func reason(for error: Error, name: String) -> String {
        if let described = (error as? LocalizedError)?.errorDescription, !described.isEmpty {
            return described
        }
        return "\(name) could not be loaded: \(error.localizedDescription)"
    }
}
