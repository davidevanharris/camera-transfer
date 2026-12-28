import Foundation

/// Reading one of the app's own store files, telling "there is no file" apart from "the file is there but cannot be
/// read now". The second happens while the device has not been unlocked since it started (iOS can launch the app
/// in the background then, and every file is locked), with too many files open, or after an I/O error. A store that
/// took that for "empty" and later wrote its file again replaced everything saved with only what changed since
/// (the Continue Reviewing list, the overnight days, the Library Analysis run). A store that meets `.unavailable` keeps what it has on disk
/// and reads it again later instead.
enum StoreFileRead: Equatable {
    case missing
    case data(Data)
    case unavailable

    static func read(_ url: URL, options: Data.ReadingOptions = []) -> StoreFileRead {
        do {
            return .data(try Data(contentsOf: url, options: options))
        } catch {
            // Only a file that is not there is missing; anything else (no permission, locked, I/O) is "not now".
            if let cocoa = error as? CocoaError, cocoa.code == .fileReadNoSuchFile { return .missing }
            return FileManager.default.fileExists(atPath: url.path) ? .unavailable : .missing
        }
    }
}
