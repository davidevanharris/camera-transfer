import Foundation

// All the words and timing rules of the watch app, as pure functions, so they are unit-tested on the
// phone's test target. The screens only place what these return. Sentence case, short, plain.

/// How old a snapshot may be before the watch stops trusting it.
enum WatchStaleness {
    /// Older than this and a running job is drawn dimmed with "Updated 20 s ago".
    static let staleAfter: TimeInterval = 15
    /// Older than this and a running job says it is not updating (the phone app was suspended or is out of reach).
    static let lostAfter: TimeInterval = 60
    /// Outcomes (finished, stopped...) leave the screen this long after the phone sent them.
    static let resultLifetime: TimeInterval = 10 * 60
    /// Below this the age is not worth a line.
    static let quietBelow: TimeInterval = 15

    enum Freshness: Equatable, Sendable {
        /// Current: draw normally.
        case live
        /// A little old: draw dimmed, say how old, hide the time left.
        case stale
        /// The phone has gone quiet while the job should be reporting: do not show a moving job.
        case lost
    }

    /// Only a job that should be reporting can be stale or lost. A paused or finished job does not change, so
    /// its age is told (when it is large enough to matter) but it is never "not updating".
    static func freshness(state: WatchRunState, age: TimeInterval) -> Freshness {
        guard state.expectsUpdates else { return .live }
        if age >= lostAfter { return .lost }
        if age >= staleAfter { return .stale }
        return .live
    }
}

enum WatchWording {
    static let appName = "Photo Super App"

    // MARK: Numbers

    /// "62%". Rounded down, and never "100%" before the job says it is done.
    static func percent(fraction: Double?, state: WatchRunState) -> String? {
        if state == .finished { return "100%" }
        guard let fraction, fraction.isFinite else { return nil }
        let clamped = min(1, max(0, fraction))
        // The small addition keeps 0.57 (57.00000000000001 or 56.99999999999999 in floating point) at 57.
        var value = Int((clamped * 100 + 1e-9).rounded(.down))
        if value > 99 { value = 99 }
        return "\(value)%"
    }

    /// 0...1 for the ring, nil for none.
    static func ringFraction(fraction: Double?, done: Int, total: Int, state: WatchRunState) -> Double? {
        if state == .finished { return 1 }
        if let fraction, fraction.isFinite { return min(1, max(0, fraction)) }
        if total > 0 { return min(1, max(0, Double(done) / Double(total))) }
        return nil
    }

    /// "1,204 of 2,000"; nil when there is no count. `locale` is for tests.
    static func count(done: Int, total: Int, locale: Locale = .current) -> String? {
        guard total > 0 else { return nil }
        let shown = min(max(0, done), total)
        return "\(grouped(shown, locale: locale)) of \(grouped(total, locale: locale))"
    }

    static func grouped(_ value: Int, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// "About 12 min left", "Less than a minute left", "About 1 h 5 min left". Same figures as the phone.
    static func timeLeft(seconds: Double?) -> String? {
        guard let seconds, seconds.isFinite, seconds > 0, seconds < 10_000_000 else { return nil }
        if seconds < 60 { return "Less than a minute left" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "About \(minutes) min left" }
        let hours = minutes / 60
        let rest = (minutes % 60) / 5 * 5
        return rest == 0 ? "About \(hours) h left" : "About \(hours) h \(rest) min left"
    }

    /// "20 s ago", "2 min ago", "1 h ago", "3 d ago".
    static func ago(_ age: TimeInterval) -> String {
        let seconds = min(1_000_000_000, max(0, age.isFinite ? age : 0))
        if seconds < 60 { return "\(Int(seconds)) s ago" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) min ago" }
        let hours = minutes / 60
        if hours < 48 { return "\(hours) h ago" }
        return "\(hours / 24) d ago"
    }

    /// "Updated just now", "Updated 20 s ago", "Updated 2 min ago".
    static func updated(age: TimeInterval) -> String {
        age < 10 ? "Updated just now" : "Updated \(ago(age))"
    }

    static func photos(_ count: Int, locale: Locale = .current) -> String {
        count == 1 ? "1 photo" : "\(grouped(count, locale: locale)) photos"
    }

    /// "1 item couldn't be imported" (same words as the phone's history).
    static func failures(_ count: Int) -> String? {
        switch count {
        case ..<1: return nil
        case 1: return "1 item couldn\u{2019}t be imported"
        default: return "\(count) items couldn\u{2019}t be imported"
        }
    }

    // MARK: Fixed texts

    static let idleTitle = "Nothing running"
    static let idleDetail = "Start an import on your iPhone."
    static let idleSentence = "Nothing running. Start an import on your iPhone."
    static let lostTitle = "Not updating"
    static let lostDetail = "Open Photo Super App on your iPhone to keep it going."
    static let lostInBackground = "The app on your iPhone is in the background, so updates stopped. Open it to keep going."
    static let attentionDetail = "Open Photo Super App on your iPhone."
    static let unknownDetail = "Check your iPhone."
    static let noBatteries = "No battery readings yet. Connect a camera in the app on your iPhone."
    static let notReachable = "Your iPhone isn\u{2019}t reachable. Open Photo Super App on it, then try again."
    static let controlsOffWhileStale = "Controls come back when the numbers are current."
    static let noControlsForJob = "This can only be paused or ended on your iPhone."

    /// What the watch cannot do, said plainly.
    static let limits = "From here you can pause, resume or end an import, and press the shutter of a connected camera remote. Starting an import, choosing photos, culling and deleting are on your iPhone."

    static let neverConnectedTitle = "Not connected yet"
    static let neverConnectedDetail = "Open Photo Super App on your iPhone."

    static let endTitle = "End this import?"

    /// "Import finished", "Analysis needs you": the line for an event that arrived while the watch app was away.
    static func eventTitle(_ event: WatchEvent) -> String {
        let noun = event.jobKind.noun
        switch event.kind {
        case .finished: return "\(noun) finished"
        case .needsYou: return "\(noun) needs you"
        case .partlyDone: return "\(noun) partly done"
        case .couldntFinish: return "\(noun) couldn\u{2019}t finish"
        case .stopped: return "\(noun) stopped"
        }
    }

    /// "412 photos stay in Photos. The other 320 stay on OM-3 and are not imported." (the phone's words).
    static func endMessage(added: Int?, left: Int?, source: String?, locale: Locale = .current) -> String {
        guard let added, let left else { return "What is already in Photos stays there. The rest is not imported." }
        var name = "the card"
        if let source, !source.isEmpty { name = source }
        let first = added == 1 ? "1 photo stays" : "\(grouped(added, locale: locale)) photos stay"
        return "\(first) in Photos. The other \(grouped(left, locale: locale)) stay on \(name) and are not imported."
    }

    /// Short answers shown after a control was used.
    static func reply(for command: WatchCommand, ok: Bool) -> String {
        switch (command, ok) {
        case (.pause, true): return "Paused."
        case (.resume, true): return "Resumed."
        case (.stop, true): return "Import ended."
        case (.pressShutter, true): return "Shutter pressed."
        case (.pause, false): return "Couldn\u{2019}t pause. Check your iPhone."
        case (.resume, false): return "Couldn\u{2019}t resume. Check your iPhone."
        case (.stop, false): return "Couldn\u{2019}t end it. Check your iPhone."
        case (.pressShutter, false): return "The remote isn\u{2019}t ready. Check your iPhone."
        }
    }
}

/// One job, worded and judged for the screen at one moment.
struct WatchJobPresentation: Equatable, Sendable {
    enum Tone: Equatable, Sendable { case normal, good, attention, dim }

    var headline: String
    var source: String?
    var percent: String?
    var ringFraction: Double?
    var count: String?
    var timeLeft: String?
    var failures: String?
    /// "Updated 2 min ago", shown once the number is old enough to matter.
    var updated: String?
    /// One plain sentence when something is wrong or needs the phone.
    var notice: String?
    var freshness: WatchStaleness.Freshness
    var tone: Tone
    var symbolName: String
    var accessibilitySummary: String

    var isDimmed: Bool { freshness != .live }
}

extension WatchWording {
    /// Words and rules for one job. `age` is the snapshot's age; `phoneInBackground` comes from the snapshot.
    static func present(job: WatchJob, age: TimeInterval, phoneInBackground: Bool, locale: Locale = .current) -> WatchJobPresentation {
        // A pause after the last item is a finished job: "Paused" over "1,985 of 1,985" was untrue.
        var job = job
        if job.state == .paused, job.total > 0, job.done >= job.total { job.state = .finished }
        let freshness = WatchStaleness.freshness(state: job.state, age: age)
        let ring = ringFraction(fraction: job.fraction, done: job.done, total: job.total, state: job.state)
        let percentText = percent(fraction: ring, state: job.state)
        let countText = count(done: job.done, total: job.total, locale: locale)
        // A time left is only true while the numbers are current.
        let leftText = (job.state == .running && freshness == .live) ? timeLeft(seconds: job.secondsLeft) : nil
        let updatedText: String? = age >= WatchStaleness.quietBelow ? updated(age: age) : nil
        let failuresText = failures(job.failures)

        var headline: String
        var notice: String?
        var tone = WatchJobPresentation.Tone.normal
        switch job.state {
        case .preparing: headline = "Preparing"
        case .waiting: headline = "Waiting"
        case .running: headline = job.kind.runningWord
        case .paused: headline = "Paused"
        case .needsYou:
            headline = "Needs You"
            notice = attentionDetail
            tone = .attention
        case .couldntFinish:
            headline = "Couldn\u{2019}t finish"
            notice = attentionDetail
            tone = .attention
        case .partlyDone:
            headline = "Partly done"
            notice = attentionDetail
            tone = .attention
        case .finished:
            headline = "Finished"
            tone = .good
        case .nothingNew: headline = "Nothing new"
        case .stopped: headline = "Stopped"
        case .unknown:
            headline = "Check your iPhone"
            notice = unknownDetail
        }
        if freshness == .lost {
            headline = lostTitle
            notice = phoneInBackground ? lostInBackground : lostDetail
            tone = .dim
        } else if freshness == .stale {
            tone = .dim
        }

        var spoken = [headline]
        if let source = job.source { spoken.append(source) }
        if let percentText {
            let words = percentText.replacingOccurrences(of: "%", with: " percent")
            spoken.append(freshness == .lost ? "last seen at \(words)" : words)
        }
        if let countText { spoken.append(countText) }
        if let leftText { spoken.append(leftText.lowercased()) }
        if let failuresText { spoken.append(failuresText) }
        if let updatedText { spoken.append(updatedText.lowercased()) }
        if let notice { spoken.append(notice) }

        let symbol: String
        switch job.state {
        case .finished: symbol = "checkmark.circle.fill"
        case .paused: symbol = "pause.circle.fill"
        case .needsYou, .couldntFinish, .partlyDone, .unknown: symbol = "exclamationmark.circle.fill"
        case .stopped: symbol = "stop.circle.fill"
        case .nothingNew: symbol = "minus.circle.fill"
        default: symbol = job.kind.symbolName
        }
        return WatchJobPresentation(headline: headline, source: job.source, percent: percentText, ringFraction: ring,
                                    count: countText, timeLeft: leftText, failures: failuresText, updated: updatedText,
                                    notice: notice, freshness: freshness, tone: tone,
                                    symbolName: freshness == .lost ? "iphone.slash" : symbol,
                                    accessibilitySummary: spoken.joined(separator: ", "))
    }

    /// A battery line: "80%", "2/3", "—".
    static func batteryValue(_ battery: WatchBattery) -> String {
        if let percent = battery.percent { return "\(percent)%" }
        if let step = battery.step { return step }
        return "\u{2014}"
    }

    /// "Connected" or "Last seen 3 min ago".
    static func batteryNote(_ battery: WatchBattery, now: Date) -> String {
        if battery.connected && now.timeIntervalSince(battery.readAt) < 3 * 60 { return "Connected" }
        let age = max(0, now.timeIntervalSince(battery.readAt))
        return battery.connected ? "Read \(ago(age))" : "Last seen \(ago(age))"
    }

    static func batteryAccessibility(_ battery: WatchBattery, now: Date) -> String {
        var text = "\(battery.name) battery, "
        if let percent = battery.percent { text += "\(percent) percent" }
        else if let step = battery.step { text += step }
        else { text += "unknown" }
        if battery.onExternalPower == true { text += ", on external power" }
        text += ", " + batteryNote(battery, now: now).lowercased()
        return text
    }
}
