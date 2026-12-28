import Foundation

// What a long job (import, Wi-Fi download, culling analysis, Best Photos, backup, export) says outside the
// app: the system's continued-task indicator (Lock Screen, Dynamic Island, the iPad status area) and the
// app's own Live Activity. Pure, so every state's wording and every decision is unit-tested.
//
// The rules:
// - One surface at a time. While a continued task holds the job, iOS shows its own indicator and the app
//   cannot hide it, so the app's Live Activity stays off; the Live Activity shows only when no continued
//   task does (before iOS 26, a refused request, or a task iOS ended while the app was open).
// - One count. Both surfaces read the same done/total, so they never disagree.
// - A pause is never a failure, and never "done". iOS ending the background time pauses the work cleanly
//   (everything so far is saved; it goes on when the app is open). The continued task is then completed
//   with success: Apple's engineers describe the flag as an instruction about the task, not a verdict on
//   the work, and `false` leaves the system's "Task failed" with an exclamation mark. Only a real failure
//   completes it with `false`, and its words say what to do.
// - Lines fit the Lock Screen of the smallest iPhone at the default text size: titles stay within about
//   22 characters, details within about 40 (a paused line starts with what to do, so only its count can
//   be cut off), with numbers grouped ("1,939").

/// The state of a job as the Lock Screen tells it.
enum JobState: Equatable, Sendable {
    case running
    /// Stopped for now (iOS ended the background time, or Pause); it goes on later. Never "failed", never "done".
    case paused
    /// The person stopped it; what was done is kept.
    case stopped
    case finished
    /// It could not finish (items failed, a problem only the person can solve).
    case failed
}

/// Where a running job shows outside the app.
enum JobSurface: Equatable, Sendable {
    /// The system's continued-task indicator (it holds the background time).
    case system
    /// The app's own Live Activity.
    case liveActivity
}

/// The words for one kind of job.
struct JobWords: Equatable, Sendable {
    var running: String
    var paused: String
    var stopped: String
    var finished: String
    var failed: String
    /// "analyzed" in "1,939 analyzed"; nil: the finished line gives no count.
    var doneVerb: String?
    /// The finished line when there is no count ("Saved in Photos"); nil: "Ready in the app".
    var finishedDetail: String? = nil

    static let analysis = JobWords(running: "Analyzing photos", paused: "Analysis paused", stopped: "Analysis stopped",
                                   finished: "Photos ready to review", failed: "Analysis needs you", doneVerb: "analyzed")
    static let videoAnalysis = JobWords(running: "Analyzing videos", paused: "Analysis paused", stopped: "Analysis stopped",
                                        finished: "Videos ready to review", failed: "Analysis needs you", doneVerb: "analyzed")
    static let importing = JobWords(running: "Importing photos", paused: "Import paused", stopped: "Import stopped",
                                    finished: "Import finished", failed: "Import needs you", doneVerb: "in Photos")
    static let download = JobWords(running: "Downloading photos", paused: "Download paused", stopped: "Download stopped",
                                   finished: "Download finished", failed: "Download needs you", doneVerb: "downloaded")
    static let pairing = JobWords(running: "Pairing RAW files", paused: "Pairing paused", stopped: "Pairing stopped",
                                  finished: "Pairing finished", failed: "Pairing needs you", doneVerb: "paired")
    // Titles within 22 characters (the Lock Screen rule above): "Library analysis paused" was cut off.
    static let libraryAnalysis = JobWords(running: "Analyzing your library", paused: "Library paused",
                                          stopped: "Library stopped", finished: "Library analyzed",
                                          failed: "Library needs you", doneVerb: "analyzed")
    static let backup = JobWords(running: "Backing up", paused: "Backup paused", stopped: "Backup stopped",
                                 finished: "Backup finished", failed: "Backup needs you", doneVerb: "backed up")
    static let export = JobWords(running: "Exporting video", paused: "Export paused", stopped: "Export stopped",
                                 finished: "Video exported", failed: "Export needs you", doneVerb: nil)

    // The story editor's two jobs: "Story Edit" and "Saving Video" (title case) were followed by a bare
    // "Finished" that did not say what finished.
    static let storyTranscribe = JobWords(running: "Transcribing videos", paused: "Transcribing paused",
                                          stopped: "Transcribing stopped", finished: "Videos transcribed",
                                          failed: "Transcribing needs you", doneVerb: nil)
    static let storySave = JobWords(running: "Saving video", paused: "Saving paused", stopped: "Saving stopped",
                                    finished: "Video saved", failed: "Saving needs you", doneVerb: nil,
                                    finishedDetail: "It is in Photos")

    /// A job without words of its own: its running title, then plain state words.
    static func generic(running: String) -> JobWords {
        JobWords(running: running, paused: "Paused", stopped: "Stopped", finished: "Finished", failed: "Needs You", doneVerb: nil)
    }

    /// The words of a kind; nil for kinds whose jobs differ too much to share them (they use `generic`).
    static func forKind(_ kind: BackgroundWorkKind) -> JobWords? {
        switch kind {
        case .importing: return .importing
        case .wirelessCatchUp: return .download
        case .rawPairing: return .pairing
        case .cullingAnalysis: return .analysis
        case .verifiedBackup: return .backup
        case .videoExport: return .export
        case .storyEdit: return nil
        case .libraryAnalysis: return .libraryAnalysis
        }
    }
}

/// Why a job paused, when the app knows. The Lock Screen says it before what to do about it.
enum JobPauseCause: Equatable, Sendable {
    /// The app left the screen (another app, the Home Screen or a locked device) and the job runs only in the open app.
    case appNotOnScreen
    /// iOS ended the job's background time.
    case systemEnded
    /// The person paused it.
    case you
    /// The device is too warm.
    case hot
    /// Low Power Mode is on.
    case lowPower

    /// What happened, as one short sentence that fits one Lock Screen line on the smallest iPhone
    /// (32 characters or fewer). "App not on screen · Open to continue" was jargon and wrapped.
    var words: String {
        switch self {
        case .appNotOnScreen: return "Paused when you left the app"
        case .systemEnded: return "iOS paused it in the background"
        case .you: return "You paused it"
        case .hot: return "Paused: the device is too warm"
        case .lowPower: return "Paused for Low Power Mode"
        }
    }

    /// What to do, on its own line (32 characters or fewer).
    var instruction: String {
        switch self {
        // Opening the app does not continue a pause you chose: Resume does.
        case .you: return JobStatusRules.resumeInApp
        case .hot: return "Open the app once it has cooled"
        case .appNotOnScreen, .systemEnded, .lowPower: return JobStatusRules.openToContinue
        }
    }
}

/// What a job has done, from the one source both surfaces read.
struct JobSnapshot: Equatable, Sendable {
    var state: JobState = .running
    /// Why it paused (paused jobs only); nil when the app does not know.
    var pauseCause: JobPauseCause?
    /// Items done and in total (nil: the job does not count items).
    var done: Int?
    var total: Int?
    /// 0...1 when the job measures progress another way (bytes); nil = use done/total.
    var fraction: Double?
    /// A short line from the job for a running state ("Latest 2,000 photos", a file name).
    var detail: String = ""
}

enum JobStatusRules {
    static let openToContinue = "Open the app to go on"
    /// After "You paused it": a pause the person chose goes on only with Resume.
    static let resumeInApp = "Tap Resume in the app"
    /// The longest a Lock Screen line may be (smallest iPhone, default text size, beside the symbol).
    static let lockScreenLineLimit = 32
    static let openForDetails = "Open the app to see what to do"
    static let continuesInApp = "Continues while the app is open"
    static let separator = " \u{00B7} "

    // MARK: Decisions

    /// Which surface shows a running job: the system's while a continued task holds it (submitted or
    /// running; iOS shows that indicator and the app cannot hide it), otherwise the app's Live Activity.
    static func surface(continuedTaskHoldsJob: Bool) -> JobSurface {
        continuedTaskHoldsJob ? .system : .liveActivity
    }

    /// The `success` value for `setTaskCompleted`: false only for a real failure. A pause, a stop and a
    /// finished job all complete with true, so the system never shows "Task failed" for work that did not fail.
    static func completesTaskSuccessfully(_ state: JobState) -> Bool {
        state != .failed
    }

    /// Only finished work fills the bar; a paused or stopped job never looks done.
    static func showsFullProgress(_ state: JobState) -> Bool {
        state == .finished
    }

    /// A pause or stop that came when every item was already done is a finished job: "Analysis paused"
    /// over "1,985 of 1,985" and "Open the app to continue" told the person to come back for nothing.
    /// A failure stays a failure.
    static func outcome(_ outcome: BackgroundWorkOutcome, done: Int?, total: Int?) -> BackgroundWorkOutcome {
        guard outcome == .paused || outcome == .cancelled, let total, total > 0, let done, done >= total else { return outcome }
        return .success
    }

    static func state(for outcome: BackgroundWorkOutcome) -> JobState {
        switch outcome {
        case .success: return .finished
        case .paused: return .paused
        case .cancelled: return .stopped
        case .failure: return .failed
        }
    }

    // MARK: Wording

    static func title(_ words: JobWords, _ state: JobState) -> String {
        switch state {
        case .running: return words.running
        case .paused: return words.paused
        case .stopped: return words.stopped
        case .finished: return words.finished
        case .failed: return words.failed
        }
    }

    /// "557 of 1,939"; nil without a count.
    static func countLine(done: Int?, total: Int?) -> String? {
        guard let total, total > 0 else { return nil }
        return "\(grouped(min(max(0, done ?? 0), total))) of \(grouped(total))"
    }

    /// The system indicator's second line. It has no other field, so the count goes here.
    static func systemSubtitle(_ words: JobWords, _ job: JobSnapshot) -> String {
        let count = countLine(done: job.done, total: job.total)
        switch job.state {
        case .running:
            return count ?? nonEmpty(job.detail) ?? percent(job.fraction) ?? ""
        case .paused:
            // One line here: what to do first (the title already says it paused), so only the count can
            // be cut off at the end.
            return [job.pauseCause?.instruction ?? openToContinue, count].compactMap { $0 }.joined(separator: separator)
        case .stopped:
            return count.map { "\($0) done" } ?? "What was done is kept"
        case .finished:
            return finishedLine(words, job) ?? words.finishedDetail ?? "Ready in the app"
        case .failed:
            return openForDetails
        }
    }

    /// The Live Activity's line under the bar. Its count sits beside it while the job is running or paused.
    static func liveActivityDetail(_ words: JobWords, _ job: JobSnapshot) -> String {
        switch job.state {
        case .running: return job.detail
        case .paused: return pausedLine(job.pauseCause)
        case .stopped, .finished, .failed: return systemSubtitle(words, job)
        }
    }

    /// Two lines: what happened, then what to do ("Paused when you left the app" / "Open the app to go
    /// on"); each fits one Lock Screen line. Without a known cause, the instruction alone.
    static func pausedLine(_ cause: JobPauseCause?) -> String {
        guard let cause else { return openToContinue }
        return cause.words + "\n" + cause.instruction
    }

    /// The Live Activity shows its own count beside the detail line only while the job runs or is paused.
    static func liveActivityShowsCount(_ state: JobState) -> Bool {
        state == .running || state == .paused
    }

    /// "1,939 analyzed"; nil without a count or a verb.
    static func finishedLine(_ words: JobWords, _ job: JobSnapshot) -> String? {
        guard let verb = words.doneVerb, let total = job.total, total > 0 else { return nil }
        return "\(grouped(min(max(0, job.done ?? total), total))) \(verb)"
    }

    /// "1,939": grouped by thousands with commas, the same on every device (the Lock Screen and the tests).
    static func grouped(_ value: Int) -> String {
        let digits = String(max(0, value))
        var out = ""
        for (index, character) in digits.reversed().enumerated() {
            if index > 0, index % 3 == 0 { out.append(",") }
            out.append(character)
        }
        return String(out.reversed())
    }

    private static func percent(_ fraction: Double?) -> String? {
        guard let fraction, fraction.isFinite else { return nil }
        return "\(Int((min(1, max(0, fraction)) * 100).rounded(.down)))%"
    }

    private static func nonEmpty(_ text: String) -> String? {
        text.isEmpty ? nil : text
    }
}
