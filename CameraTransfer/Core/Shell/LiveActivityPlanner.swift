import Foundation

// Which Live Activities stay on the Lock Screen. Pure: given what the system has on screen and what the
// app wants to do, it says which activities to end, which one to update and whether to ask for a new one.
// The ActivityKit calls that carry this out are in LiveActivityController.swift (LiveActivityHub).
//
// The rules:
// - At most one activity per kind of work (analysis, import, download…). Starting or resuming work
//   reuses the activity that kind already has when it can still be updated; otherwise every other
//   activity of that kind is removed at once before a new one is asked for.
// - A result (finished, needs you) may stay visible for a few minutes, but it goes the moment newer work
//   of the same kind starts. Work the user stopped is removed at once: "Stopped" beside nothing helps no one.
// - An activity that no work in this process drives (left by an earlier run that iOS ended, or by a job
//   that went away) is removed at launch and whenever the app comes to the front.

enum LiveActivityPlanner {
    typealias Kind = ImportActivityAttributes.Kind
    typealias RunState = ImportActivityAttributes.RunState

    /// What the system says about one activity (ActivityKit's activityState).
    enum Phase: Equatable, Sendable {
        /// On screen and can be updated.
        case active
        /// On screen, past its stale date (drawn as paused); can still be updated.
        case stale
        /// Ended with its final content, still on screen until its dismissal time.
        case ended
        /// Gone from the screen.
        case dismissed

        var canUpdate: Bool { self == .active || self == .stale }
    }

    /// Who drives an activity in this process.
    enum Owner: Hashable, Sendable {
        /// Live work (one `ImportLiveActivity`) holds it, by that work's token.
        case work(String)
        /// Work in this process ended it with a result that stays visible for a while.
        case finishedHere
        /// Nothing in this process: left by an earlier run, or by work that went away.
        case none
    }

    struct Existing: Equatable, Sendable {
        var id: String
        var kind: Kind
        var phase: Phase
        var owner: Owner
    }

    struct Plan: Equatable, Sendable {
        /// End these with immediate dismissal, in this order.
        var endImmediately: [String] = []
        /// Take this activity over for the work and update it (nil = none to reuse).
        var reuse: String?
        /// Ask the system for a new activity.
        var request = false
    }

    /// Work of `kind`, driven by `owner`, wants to show (start, resume or carry on).
    ///
    /// Reuses, in this order, the owner's own activity of that kind, then one nobody drives; never another
    /// live job's (two jobs updating one activity would flicker: the newer job wins and the other's goes).
    /// Everything else of that kind goes, and so does anything nobody drives, of any kind.
    static func start(kind: Kind, owner: String, existing: [Existing]) -> Plan {
        let candidates = existing.filter { $0.kind == kind && $0.phase.canUpdate }
        let reuse = candidates.first { $0.owner == .work(owner) } ?? candidates.first { $0.owner == .none }
        var plan = Plan()
        plan.reuse = reuse?.id
        plan.request = reuse == nil
        for activity in existing where activity.id != reuse?.id && activity.phase != .dismissed {
            if activity.kind == kind || activity.owner == .none || activity.owner == .work(owner) {
                plan.endImmediately.append(activity.id)
            }
        }
        return plan
    }

    /// At launch and when the app comes to the front: keep only what live work in this process drives
    /// (one per kind) and results this process showed that no newer work of their kind has replaced.
    /// `liveOwners` is the work that is still running or paused in this process.
    static func reconcile(existing: [Existing], liveOwners: Set<String>) -> Plan {
        var plan = Plan()
        var keptWorkKinds = Set<Kind>()
        // Live work first, so a result of the same kind knows newer work replaced it.
        for activity in existing where activity.phase != .dismissed {
            guard case .work(let token) = activity.owner else { continue }
            if liveOwners.contains(token), activity.phase.canUpdate, !keptWorkKinds.contains(activity.kind) {
                keptWorkKinds.insert(activity.kind)
            } else {
                plan.endImmediately.append(activity.id)
            }
        }
        for activity in existing where activity.phase != .dismissed {
            switch activity.owner {
            case .work: continue
            case .none: plan.endImmediately.append(activity.id)
            case .finishedHere:
                if keptWorkKinds.contains(activity.kind) { plan.endImmediately.append(activity.id) }
            }
        }
        return plan
    }

    /// How long an ended activity stays on the Lock Screen: a result for `linger` seconds, work the user
    /// stopped not at all (0).
    static func dismissDelay(for state: RunState, linger: TimeInterval) -> TimeInterval {
        switch state {
        case .stopped: return 0
        case .done, .needsYou, .paused, .running: return max(0, linger)
        }
    }
}
