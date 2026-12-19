import Foundation

// How snapshots, commands and events travel between the phone and the watch, and when the phone sends.
// Only the shapes and rules live here (pure, tested); the WatchConnectivity calls are in the two apps.
//
//  - Latest state:  updateApplicationContext (the system keeps only the newest; delivered when the
//                   watch app next runs).
//  - Fast progress and controls: sendMessage, only while the watch app is reachable.
//  - Events that must arrive (finished, needs you): transferUserInfo (queued, delivered in order).

/// Keys of the dictionaries WatchConnectivity carries. Values are JSON `Data` made by `WatchWire`.
enum WatchWireKey {
    static let status = "status"
    static let command = "command"
    static let reply = "reply"
    static let event = "event"
}

enum WatchWire {
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

    static func encode<T: Encodable>(_ value: T) -> Data? {
        try? encoder().encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        try? decoder().decode(type, from: data)
    }

    /// `["status": Data]`, a property list WatchConnectivity accepts.
    static func payload(status: WatchStatus) -> [String: Any]? {
        encode(status).map { [WatchWireKey.status: $0] }
    }

    static func status(from payload: [String: Any]) -> WatchStatus? {
        (payload[WatchWireKey.status] as? Data).flatMap { decode(WatchStatus.self, from: $0) }
    }

    static func payload(command: WatchCommandRequest) -> [String: Any]? {
        encode(command).map { [WatchWireKey.command: $0] }
    }

    static func command(from payload: [String: Any]) -> WatchCommandRequest? {
        (payload[WatchWireKey.command] as? Data).flatMap { decode(WatchCommandRequest.self, from: $0) }
    }

    static func payload(reply: WatchCommandReply) -> [String: Any]? {
        encode(reply).map { [WatchWireKey.reply: $0] }
    }

    static func reply(from payload: [String: Any]) -> WatchCommandReply? {
        (payload[WatchWireKey.reply] as? Data).flatMap { decode(WatchCommandReply.self, from: $0) }
    }

    static func payload(event: WatchEvent) -> [String: Any]? {
        encode(event).map { [WatchWireKey.event: $0] }
    }

    static func event(from payload: [String: Any]) -> WatchEvent? {
        (payload[WatchWireKey.event] as? Data).flatMap { decode(WatchEvent.self, from: $0) }
    }
}

/// A control asked for from the watch. A command is never queued for later: if the phone cannot be
/// reached the watch says so, because a "stop" that arrives an hour late would be wrong.
struct WatchCommandRequest: Codable, Equatable, Sendable {
    var id: String
    var command: WatchCommand
    /// The job it is meant for; the phone refuses it if that job is no longer the one it can act on.
    var jobID: String?
    var sentAt: Date

    /// A command older than this is refused by the phone.
    static let validFor: TimeInterval = 30

    func isCurrent(at now: Date) -> Bool {
        let age = now.timeIntervalSince(sentAt)
        return age <= Self.validFor && age >= -Self.validFor
    }
}

struct WatchCommandReply: Codable, Equatable, Sendable {
    var id: String
    var ok: Bool
    var message: String
}

/// Something that happened that the wrist should feel: a job finished or needs the person.
struct WatchEvent: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case finished
        case needsYou
        case partlyDone
        case couldntFinish
        case stopped

        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Kind(rawValue: raw) ?? .needsYou
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }

        /// Success for a clean finish, a notification tap for everything that needs a look.
        var isGood: Bool { self == .finished }
    }

    var id: String
    var kind: Kind
    var jobKind: WatchJobKind
    var source: String?
    var failures: Int
    var at: Date
}

/// Finds the events between two snapshots: a job that reached an outcome or started to need the person.
enum WatchEventDetector {
    static func events(from old: WatchStatus?, to new: WatchStatus) -> [WatchEvent] {
        var found: [WatchEvent] = []
        for job in new.jobs {
            let kind: WatchEvent.Kind
            switch job.state {
            case .finished: kind = .finished
            case .needsYou: kind = .needsYou
            case .partlyDone: kind = .partlyDone
            case .couldntFinish: kind = .couldntFinish
            case .stopped: kind = .stopped
            default: continue
            }
            // Only a change: the same job in the same state last time is not news.
            if let before = old?.jobs.first(where: { $0.id == job.id }), before.state == job.state { continue }
            // A job first seen already finished (the watch app opened late) is news only to the phone
            // that watched it end; the watch decides that itself by age, so it is reported here too.
            found.append(WatchEvent(id: "\(job.id)|\(job.state.rawValue)|\(Int(new.sentAt.timeIntervalSince1970))",
                                    kind: kind, jobKind: job.kind, source: job.source, failures: job.failures, at: new.sentAt))
        }
        return found
    }
}

/// When the phone sends a snapshot. Stateful (it remembers the last send), pure otherwise: the caller
/// passes the clock, so every rule is tested.
struct WatchSendPolicy: Equatable, Sendable {
    struct Decision: Equatable, Sendable {
        /// `sendMessage` (only meaningful while the watch app is reachable).
        var message: Bool
        /// `updateApplicationContext`.
        var context: Bool
        var isNothing: Bool { !message && !context }
    }

    /// At most one message this often.
    var messageInterval: TimeInterval = 1
    /// Context at least this often while something should be reporting, and at least this much progress.
    var contextInterval: TimeInterval = 5
    var contextFractionStep: Double = 0.01
    /// Progress smaller than this is not worth a message.
    var messageFractionStep: Double = 0.001

    private(set) var lastMessageAt: Date?
    private(set) var lastMessage: WatchStatus?
    private(set) var lastContextAt: Date?
    private(set) var lastContext: WatchStatus?

    init() {}

    mutating func decide(_ status: WatchStatus, reachable: Bool, now: Date) -> Decision {
        let reporting = status.jobs.contains { $0.state.expectsUpdates }
        var message = false
        var context = false

        if let sent = lastContext, let sentAt = lastContextAt {
            if !status.sameStructure(as: sent) {
                // A state, control, failure or battery change: at once.
                context = true
            } else if now.timeIntervalSince(sentAt) >= contextInterval && reporting {
                context = true
            } else if !status.looksLike(sent, fractionStep: contextFractionStep), now.timeIntervalSince(sentAt) >= messageInterval {
                context = true
            }
        } else {
            context = true
        }

        if reachable {
            if let sent = lastMessage, let sentAt = lastMessageAt {
                let since = now.timeIntervalSince(sentAt)
                if !status.sameStructure(as: sent) {
                    message = true
                } else if since >= messageInterval && !status.looksLike(sent, fractionStep: messageFractionStep) {
                    message = true
                } else if since >= contextInterval && reporting {
                    // Keeps "Updated just now" true while the job runs.
                    message = true
                }
            } else {
                message = true
            }
        }

        if message {
            lastMessage = status
            lastMessageAt = now
        }
        if context {
            lastContext = status
            lastContextAt = now
        }
        return Decision(message: message, context: context)
    }

    /// Forget what was sent (the watch app was installed again, or a new session started).
    mutating func reset() {
        lastMessage = nil
        lastMessageAt = nil
        lastContext = nil
        lastContextAt = nil
    }
}
