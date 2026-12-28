import Foundation

/// How many times this launch loaded a Core ML model, and the last few that were loaded. Loading is the costly
/// part of a model (seconds, and Core ML can write its prepared form to storage), so a model is meant to be loaded
/// once and kept: tests check that an analysis run loads none after its first frame.
final class CoreMLLoadCounter: @unchecked Sendable {
    static let shared = CoreMLLoadCounter()

    private let lock = NSLock()
    private var total = 0
    private var byName: [String: Int] = [:]

    func recordLoad(_ name: String) {
        lock.lock()
        total += 1
        byName[name, default: 0] += 1
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return total
    }

    func count(of name: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return byName[name] ?? 0
    }
}
