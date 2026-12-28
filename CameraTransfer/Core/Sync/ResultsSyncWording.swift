import Foundation

/// Every word results sharing and sync show. Pure; unit-tested.
enum ResultsSyncWording {
    static let pageTitle = "Share Results Between Devices"
    static let settingsRow = "Share Results Between Devices"
    /// In Cull's and Best Photos' More menus.
    static let menuTitle = "Share Results Between Devices\u{2026}"
    static let sendButton = "Send Results to Another Device"
    static let openButton = "Open Results From Another Device"
    static let switchTitle = "Sync results between my devices"
    static let whatIsShared = "Only your Keep and Reject marks, analysis results and dates are shared, including a compact summary of how each photo looks (numbers, not the photo). Never photos, and never file names."
    static let sendFooter = "Makes a small file you can AirDrop to your iPhone or iPad. Open it there in this app to add these results."
    static let switchFooter = "Uses your iCloud account to keep marks, scores and Best Photos days the same on your iPhone and iPad. Only marks, analysis results and dates are shared, never photos or file names. Turning it off keeps every result on this device."
    /// Added to the Forget All Decisions alert while sync is on.
    static let forgetAllSynced = "Results sync is on, so the marks are cleared on your other devices too."
    static let nothingDeleted = "Nothing is deleted. Rejected photos stay marked until you finish a cull on this device."
    static let preparing = "Preparing results\u{2026}"
    static let reading = "Adding results\u{2026}"
    static let couldNotPrepare = "Couldn't prepare the results file. Nothing was changed."
    static let unreadable = "This file isn't a results file, or it's damaged. Nothing was changed."
    static let newer = "This file is from a newer version of the app. Update the app on this device, then open it again. Nothing was changed."
    static let nothingNew = "Nothing new. This device already has these results."
    static let notAvailable = "iCloud is off for this app or you're signed out. Turn on iCloud Drive in the Settings app to sync."
    static let couldNotRead = "Couldn't read results from iCloud. It tries again when you come back to the app."
    static let couldNotWrite = "Couldn't save results to iCloud. It tries again after your next change."
    static let importTitle = "Results added"
    static let syncOff = "Off. Results stay on this device."
    static let working = "Syncing\u{2026}"
    /// The iCloud account changed since this device last synced.
    static let accountChanged = "You're signed in to a different iCloud account than before. Sync is paused, so nothing from this device goes to that account until you choose. Nothing has been deleted."
    static let keepOnThisDevice = "Keep Results on This Device Only"
    static let useNewAccount = "Sync With This iCloud Account"
    static let useNewAccountFooter = "Syncing with this account shares every result on this device with it, including results that came from your devices on the earlier account. Keeping them on this device turns sync off and keeps all of them here."

    /// "412 decisions, 1,208 analyzed photos and 3 Best Photos days added from your other device."
    static func added(_ summary: ResultsImportSummary, locale: Locale = .current) -> String {
        if summary.addedNothing { return nothingNew }
        var parts: [String] = []
        if summary.decisions > 0 { parts.append(count(summary.decisions, "decision", locale)) }
        if summary.analyses > 0 { parts.append(count(summary.analyses, "analyzed photo", locale)) }
        if summary.bestDays > 0 { parts.append(count(summary.bestDays, "Best Photos day", locale)) }
        if summary.sessions > 0 { parts.append(count(summary.sessions, "past cull", locale)) }
        var lines: [String] = []
        if !parts.isEmpty { lines.append(list(parts) + " added from your other device.") }
        if summary.cleared > 0 { lines.append(cleared(summary.cleared, locale: locale)) }
        return lines.joined(separator: " ")
    }

    /// "3 marks cleared on your other device are cleared here too."
    static func cleared(_ value: Int, locale: Locale = .current) -> String {
        count(value, "mark", locale) + " cleared on your other device " + (value == 1 ? "is" : "are") + " cleared here too."
    }

    /// The whole message after opening a results file.
    static func importMessage(_ summary: ResultsImportSummary, locale: Locale = .current) -> String {
        var lines = [added(summary, locale: locale)]
        if summary.waitingForPhotos > 0 {
            lines.append("Results for " + count(summary.waitingForPhotos, "photo", locale)
                         + " not on this device are kept until those photos arrive.")
        }
        if summary.includesRejects { lines.append(nothingDeleted) }
        return lines.joined(separator: " ")
    }

    /// "Up to date, 2:14 PM" today; "Up to date, Dec 26, 2:14 PM" on another day (a time alone read as today).
    static func status(_ status: ResultsSyncCoordinator.Status, locale: Locale = .current,
                       now: Date = Date(), calendar: Calendar = .current) -> String {
        switch status {
        case .off: return syncOff
        case .working: return working
        case .upToDate(let date):
            let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale))
            guard !calendar.isDate(date, inSameDayAs: now) else { return "Up to date, " + time }
            let day = date.formatted(Date.FormatStyle(locale: locale).month(.abbreviated).day())
            return "Up to date, " + day + ", " + time
        case .unavailable(let why), .failed(let why): return why
        case .accountChanged: return accountChanged
        }
    }

    /// The shared file's name: "Photo results Dec 26, 2026.photoresults" (no device name in it).
    static func fileName(_ date: Date, locale: Locale = .current) -> String {
        let day = date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale))
            .replacingOccurrences(of: "/", with: "-")
        return "Photo results \(day).\(ResultsFileCodec.fileExtension)"
    }

    static func count(_ value: Int, _ noun: String, _ locale: Locale) -> String {
        let number = value.formatted(.number.locale(locale))
        return value == 1 ? "\(number) \(noun)" : "\(number) \(noun)s"
    }

    /// "a", "a and b", "a, b and c".
    static func list(_ parts: [String]) -> String {
        guard parts.count > 1 else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " and " + (parts.last ?? "")
    }
}
