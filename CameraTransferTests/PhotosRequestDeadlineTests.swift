import XCTest
@testable import CameraTransfer

/// The Photos request wait: never hangs, cancels the request on a stall or a cancelled task, and ends once.
final class PhotosRequestDeadlineTests: XCTestCase {
    /// Counts calls from any thread.
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func hit() { lock.lock(); count += 1; lock.unlock() }
        var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    }

    /// Holds the request's finish and progress closures, as Photos would.
    private final class FakeRequest: @unchecked Sendable {
        private let lock = NSLock()
        private var finish: ((String?) -> Void)?
        private var progress: (() -> Void)?
        func set(_ finish: @escaping (String?) -> Void, _ progress: @escaping () -> Void) {
            lock.lock(); self.finish = finish; self.progress = progress; lock.unlock()
        }
        func answer(_ value: String?) { lock.lock(); let f = finish; lock.unlock(); f?(value) }
        func report() { lock.lock(); let p = progress; lock.unlock(); p?() }
    }

    func testAnswerWinsAndRequestIsNotCancelled() async {
        let cancels = Counter()
        let result = await PhotosRequestDeadline.run(stall: 0.5, timedOut: "timeout", cancelled: "cancelled") { finish, _ in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) { finish("photo") }
            return { cancels.hit() }
        }
        XCTAssertEqual(result, "photo")
        XCTAssertEqual(cancels.value, 0)
    }

    func testSynchronousAnswerWins() async {
        let result = await PhotosRequestDeadline.run(stall: 0.5, timedOut: "timeout", cancelled: "cancelled") { finish, _ in
            finish("photo")
            return {}
        }
        XCTAssertEqual(result, "photo")
    }

    func testStallFailsAndCancelsTheRequest() async {
        let cancels = Counter()
        let start = Date()
        let result = await PhotosRequestDeadline.run(stall: 0.1, timedOut: "timeout", cancelled: "cancelled") { _, _ in
            { cancels.hit() }
        }
        XCTAssertEqual(result, "timeout")
        XCTAssertEqual(cancels.value, 1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.9)
    }

    func testTaskCancellationCancelsTheRequestAndFails() async {
        let cancels = Counter()
        let task = Task {
            await PhotosRequestDeadline.run(stall: 5, timedOut: "timeout", cancelled: "cancelled") { _, _ in
                { cancels.hit() }
            }
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()
        let result = await task.value
        XCTAssertEqual(result, "cancelled")
        XCTAssertEqual(cancels.value, 1)
    }

    func testAlreadyCancelledTaskFailsAtOnce() async {
        let cancels = Counter()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await PhotosRequestDeadline.run(stall: 5, timedOut: "timeout", cancelled: "cancelled") { _, _ in
                { cancels.hit() }
            }
        }
        let result = await task.value
        XCTAssertEqual(result, "cancelled")
        XCTAssertEqual(cancels.value, 1)
    }

    func testResumesOnceWhenAnswersComeAfterTheStall() async {
        let fake = FakeRequest()
        let cancels = Counter()
        let result: String? = await PhotosRequestDeadline.run(stall: 0.05, timedOut: "timeout", cancelled: "cancelled") { finish, progress in
            fake.set(finish, progress)
            return { cancels.hit() }
        }
        XCTAssertEqual(result, "timeout")
        // A late answer (and a second one) must not resume again or cancel again; a crash here means it did.
        fake.answer("late")
        fake.answer("later")
        XCTAssertEqual(cancels.value, 1)
    }

    func testExtraAnswersAreIgnored() async {
        let result = await PhotosRequestDeadline.run(stall: 0.5, timedOut: "timeout", cancelled: "cancelled") { finish, _ in
            finish("first")
            finish("second")
            return {}
        }
        XCTAssertEqual(result, "first")
    }

    func testProgressRestartsTheStallTimer() async {
        let fake = FakeRequest()
        let cancels = Counter()
        // Progress every 40 ms for 400 ms with a 150 ms stall limit: a moving download is not cut off.
        let result: String? = await PhotosRequestDeadline.run(stall: 0.15, timedOut: "timeout", cancelled: "cancelled") { finish, progress in
            fake.set(finish, progress)
            DispatchQueue.global().async {
                for _ in 0..<10 {
                    Thread.sleep(forTimeInterval: 0.04)
                    fake.report()
                }
                fake.answer("photo")
            }
            return { cancels.hit() }
        }
        XCTAssertEqual(result, "photo")
        XCTAssertEqual(cancels.value, 0)
    }

    func testThrowingFormThrowsTheGivenErrorOnStall() async {
        struct Gone: Error, Equatable {}
        do {
            let _: Int = try await PhotosRequestDeadline.runThrowing(stall: 0.05, timeoutError: Gone()) { _, _ in {} }
            XCTFail("a stall must never count as success")
        } catch {
            XCTAssertEqual(error as? Gone, Gone())
        }
    }

    func testThrowingFormThrowsCancellationWhenCancelled() async {
        let task = Task { () -> Error? in
            do {
                let _: Int = try await PhotosRequestDeadline.runThrowing(stall: 5) { _, _ in {} }
                return nil
            } catch {
                return error
            }
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()
        let error = await task.value
        XCTAssertTrue(error is CancellationError)
    }

    func testThrowingFormPassesTheAnswer() async throws {
        let value: Int = try await PhotosRequestDeadline.runThrowing(stall: 0.5) { finish, _ in
            finish(.success(7))
            return {}
        }
        XCTAssertEqual(value, 7)
    }
}
