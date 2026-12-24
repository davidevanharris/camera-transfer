import Foundation
import Observation

/// Makes manuals searchable, one at a time, off the main thread, and tells the screens how far it got.
/// Any screen that shows manuals calls `ensureIndexed`; a manual added anywhere is indexed the next time.
@MainActor
@Observable
final class LearnManualIndexCenter {
    static let shared = LearnManualIndexCenter()

    enum State: Equatable {
        case waiting
        /// Pages done of all pages.
        case building(done: Int, total: Int)
        case ready
        /// You stopped it: "Make Searchable" starts it again.
        case stopped
        case failed(String)

        var fraction: Double? {
            if case .building(let done, let total) = self, total > 0 { return Double(done) / Double(total) }
            return nil
        }
    }

    private(set) var states: [UUID: State] = [:]
    /// Bumped when an index finishes, so searches run again.
    private(set) var generation = 0
    @ObservationIgnored private var queue: [(LearnManual, LearnManualLibrary)] = []
    @ObservationIgnored private var current: (id: UUID, task: Task<Result<Void, Error>, Never>)?

    func state(of manual: LearnManual, library: LearnManualLibrary) -> State {
        if let state = states[manual.id] { return state }
        return library.indexStore.isReady(manual.id) ? .ready : .waiting
    }

    func isReady(_ manual: LearnManual, library: LearnManualLibrary) -> Bool {
        state(of: manual, library: library) == .ready
    }

    /// Queues every manual without a finished index.
    func ensureIndexed(_ manuals: [LearnManual], library: LearnManualLibrary) {
        for manual in manuals where !library.indexStore.isReady(manual.id) {
            if case .failed = states[manual.id] { continue }
            if states[manual.id] == .stopped { continue }
            guard current?.id != manual.id, !queue.contains(where: { $0.0.id == manual.id }) else { continue }
            queue.append((manual, library))
            states[manual.id] = .waiting
        }
        startNext()
    }

    /// Tries a failed manual again.
    func retry(_ manual: LearnManual, library: LearnManualLibrary) {
        states[manual.id] = nil
        ensureIndexed([manual], library: library)
    }

    /// Stops making a manual searchable (nothing half made is kept) until `retry`.
    func cancel(_ id: UUID) {
        queue.removeAll { $0.0.id == id }
        if current?.id == id { current?.task.cancel() }
        states[id] = .stopped
    }

    /// Forgets a removed manual (stops its index if it is being made).
    func forget(_ id: UUID) {
        cancel(id)
        states[id] = nil
    }

    private func startNext() {
        guard current == nil, !queue.isEmpty else { return }
        let (manual, library) = queue.removeFirst()
        let id = manual.id
        let store = library.indexStore
        let pdf = library.fileURL(of: manual)
        states[id] = .building(done: 0, total: max(manual.pageCount, 1))
        let worker = Task.detached(priority: .utility) { () -> Result<Void, Error> in
            do {
                var lastReport = 0
                try store.build(id, pdf: pdf) { done, total in
                    // A few updates a second at most.
                    guard done == total || done - lastReport >= max(1, total / 50) else { return }
                    lastReport = done
                    // The center lives as long as the app (`shared`), so holding it here is fine.
                    Task { @MainActor in self.report(id, done: done, total: total) }
                }
                return .success(())
            } catch {
                return .failure(error)
            }
        }
        Task { [weak self] in
            let result = await worker.value
            self?.finish(id, result: result)
        }
        current = (id, worker)
    }

    private func report(_ id: UUID, done: Int, total: Int) {
        guard current?.id == id else { return }
        states[id] = .building(done: done, total: total)
    }

    private func finish(_ id: UUID, result: Result<Void, Error>) {
        switch result {
        case .success:
            states[id] = .ready
            generation += 1
        case .failure(let error):
            if error is CancellationError {
                if states[id] != nil { states[id] = .stopped }
            } else {
                states[id] = .failed((error as? LocalizedError)?.errorDescription ?? "The manual could not be made searchable.")
            }
        }
        current = nil
        startNext()
    }
}
