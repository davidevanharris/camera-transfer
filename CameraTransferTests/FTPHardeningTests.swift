import XCTest
import Network
@testable import CameraTransfer

/// The camera FTP receiver is reachable by anyone on the same Wi-Fi: wrong passwords are slowed down and
/// locked out, connections and bytes are bounded, free space is kept, idle connections are closed, and
/// every refusal gets an FTP reply and a line in the person's log.
final class FTPHardeningTests: XCTestCase {
    private var root: URL!
    private var clock = Date(timeIntervalSinceReferenceDate: 800_000_000)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FTPHardeningTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func session(peer: String = "192.168.0.50", guard loginGuard: FTPLoginGuard? = nil,
                         limits: FTPLimits = .standard, free: @escaping (URL) -> Int64? = { _ in 100_000_000_000 }) -> FTPSession {
        let session = FTPSession(root: root, username: "camera", password: "secret", loginGuard: loginGuard,
                                 limits: limits, now: { [unowned self] in self.clock }, availableBytes: free)
        session.peerAddress = peer
        return session
    }

    private func replies(_ actions: [FTPAction]) -> [String] {
        actions.compactMap {
            switch $0 {
            case .reply(let text), .delayedReply(let text, _): return text
            default: return nil
            }
        }
    }

    private func notices(_ actions: [FTPAction]) -> [String] {
        actions.compactMap { if case .notice(let text) = $0 { return text } else { return nil } }
    }

    private func delay(_ actions: [FTPAction]) -> TimeInterval? {
        for action in actions { if case .delayedReply(_, let seconds) = action { return seconds } }
        return nil
    }

    private func login(_ session: FTPSession, password: String) -> [FTPAction] {
        _ = session.handle(line: "USER camera")
        return session.handle(line: "PASS \(password)")
    }

    // MARK: Wrong passwords

    func testWrongPasswordsWaitLongerThenLockThePeerOut() throws {
        let loginGuard = FTPLoginGuard()
        let ftp = session(guard: loginGuard)
        var delays: [TimeInterval] = []
        for _ in 1...4 {
            let actions = login(ftp, password: "guess")
            XCTAssertEqual(replies(actions), ["530 Login incorrect."])
            XCTAssertEqual(notices(actions), ["Wrong FTP user or password from 192.168.0.50."])
            delays.append(try XCTUnwrap(delay(actions)))
        }
        XCTAssertEqual(delays, [1, 2, 4, 8])
        let fifth = login(ftp, password: "guess")
        XCTAssertEqual(replies(fifth), ["421 Too many failed logins. Try again in 10 minutes."])
        XCTAssertTrue(fifth.contains(.close), "the connection is closed")
        XCTAssertEqual(notices(fifth).count, 1)
        XCTAssertFalse(notices(fifth)[0].contains("guess"), "the password is never shown")

        // Locked out: even the right password is refused, on a new connection too.
        let again = session(guard: loginGuard)
        let refused = login(again, password: "secret")
        XCTAssertEqual(replies(refused).first?.prefix(3), "421")
        XCTAssertFalse(again.isLoggedIn)

        // Another address is not affected.
        XCTAssertEqual(replies(login(session(peer: "192.168.0.51", guard: loginGuard), password: "secret")), ["230 User logged in."])

        // After 10 minutes the right password works.
        clock.addTimeInterval(601)
        let later = session(guard: loginGuard)
        XCTAssertEqual(replies(login(later, password: "secret")), ["230 User logged in."])
        XCTAssertTrue(later.isLoggedIn)
    }

    func testACorrectPasswordResetsTheCount() throws {
        let loginGuard = FTPLoginGuard()
        let ftp = session(guard: loginGuard)
        for _ in 1...3 { _ = login(ftp, password: "nope") }
        XCTAssertEqual(replies(login(ftp, password: "secret")), ["230 User logged in."])
        XCTAssertEqual(delay(login(ftp, password: "nope")), 1, "counting starts again")
    }

    func testFailuresAreForgottenAfterAQuietSpell() {
        let loginGuard = FTPLoginGuard()
        for _ in 1...4 { _ = loginGuard.recordFailure(peer: "10.0.0.9", now: clock) }
        clock.addTimeInterval(16 * 60)
        XCTAssertEqual(loginGuard.recordFailure(peer: "10.0.0.9", now: clock), .delay(1))
    }

    func testManyAddressesTogetherLockEveryoneOut() {
        let loginGuard = FTPLoginGuard()
        for index in 1...19 {
            XCTAssertEqual(replies(login(session(peer: "192.168.1.\(index)", guard: loginGuard), password: "x")),
                           ["530 Login incorrect."])
        }
        let twentieth = login(session(peer: "192.168.1.20", guard: loginGuard), password: "x")
        XCTAssertEqual(replies(twentieth), ["421 Too many failed logins. Try again in 5 minutes."])
        XCTAssertEqual(replies(login(session(peer: "192.168.1.99", guard: loginGuard), password: "secret")).first?.prefix(3), "421")
        clock.addTimeInterval(301)
        XCTAssertEqual(replies(login(session(peer: "192.168.1.99", guard: loginGuard), password: "secret")), ["230 User logged in."])
    }

    func testPasswordComparison() {
        XCTAssertTrue(FTPSession.constantTimeEquals("secret", "secret"))
        XCTAssertTrue(FTPSession.constantTimeEquals("", ""))
        for other in ["secreT", "secre", "secrets", "", "secret\u{0}"] {
            XCTAssertFalse(FTPSession.constantTimeEquals("secret", other), other)
        }
        let ftp = session()
        XCTAssertEqual(replies(login(ftp, password: "secre")), ["530 Login incorrect."])
        _ = ftp.handle(line: "USER Camera")
        XCTAssertEqual(replies(ftp.handle(line: "PASS secret")), ["530 Login incorrect."], "the user name must match too")
    }

    // MARK: Space and size

    private func startUpload(_ ftp: FTPSession, _ name: String = "DSC00001.JPG") -> [FTPAction] {
        _ = login(ftp, password: "secret")
        _ = ftp.passiveListenerReady(ipv4: "192.168.0.2", port: 50000, extended: false)
        return ftp.handle(line: "STOR \(name)")
    }

    private func partURL(_ actions: [FTPAction]) -> URL? {
        for action in actions { if case .receiveFile(let part, _, _) = action { return part } }
        return nil
    }

    func testAnUploadIsRefusedWhenThePhoneIsShortOfSpace() {
        let ftp = session(free: { _ in 500_000_000 })
        let actions = startUpload(ftp)
        XCTAssertEqual(replies(actions), ["452 Not enough free space on the phone."])
        XCTAssertNil(partURL(actions), "nothing is received")
        XCTAssertEqual(notices(actions).count, 1)
        XCTAssertTrue(notices(actions)[0].hasPrefix("Refused DSC00001.JPG: the phone has"), notices(actions)[0])
        // The connection is still usable once space is free (the data channel is not taken).
        XCTAssertEqual(replies(ftp.handle(line: "NOOP")), ["200 OK."])
    }

    func testAFileOverTheSizeLimitIsStoppedAndRemoved() throws {
        var limits = FTPLimits()
        limits.maxFileBytes = 10
        let ftp = session(limits: limits)
        let part = try XCTUnwrap(partURL(startUpload(ftp)))
        XCTAssertNil(ftp.dataReceived(byteCount: 8))
        try Data(count: 8).write(to: part)
        let refusal = try XCTUnwrap(ftp.dataReceived(byteCount: 5))
        XCTAssertTrue(refusal.reply.hasPrefix("552 "), refusal.reply)
        XCTAssertTrue(refusal.notice.contains("DSC00001.JPG"), refusal.notice)
        ftp.transferAborted()
        XCTAssertFalse(FileManager.default.fileExists(atPath: part.path), "the partial file is removed")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { !$0.hasPrefix(".") }, [])
        // The next file starts counting from zero.
        _ = ftp.passiveListenerReady(ipv4: "192.168.0.2", port: 50000, extended: false)
        XCTAssertNotNil(partURL(ftp.handle(line: "STOR DSC00002.JPG")))
        XCTAssertNil(ftp.dataReceived(byteCount: 9))
    }

    func testAConnectionStopsReceivingAtItsTotalLimit() throws {
        var limits = FTPLimits()
        limits.maxSessionBytes = 10
        let ftp = session(limits: limits)
        XCTAssertNotNil(partURL(startUpload(ftp)))
        XCTAssertNil(ftp.dataReceived(byteCount: 10))
        _ = ftp.storeFinished(success: true)
        _ = ftp.passiveListenerReady(ipv4: "192.168.0.2", port: 50000, extended: false)
        let next = ftp.handle(line: "STOR DSC00002.JPG")
        XCTAssertEqual(replies(next), ["552 Upload limit of this connection reached."])
        XCTAssertNil(partURL(next))
    }

    func testFreeSpaceIsCheckedAgainDuringAnUpload() throws {
        var limits = FTPLimits()
        limits.freeSpaceCheckInterval = 100
        var free: Int64 = 5_000_000_000
        let ftp = session(limits: limits, free: { _ in free })
        XCTAssertNotNil(partURL(startUpload(ftp)))
        XCTAssertNil(ftp.dataReceived(byteCount: 60))
        free = 100_000_000
        XCTAssertNil(ftp.dataReceived(byteCount: 30), "not checked before the next 100 bytes")
        let refusal = try XCTUnwrap(ftp.dataReceived(byteCount: 30))
        XCTAssertEqual(refusal.reply, "452 Not enough free space on the phone; transfer aborted.")
    }

    // MARK: Connections and idle time

    func testAdmission() {
        let limits = FTPLimits()
        XCTAssertNil(FTPServer.admission(openSessions: 7, limits: limits, lockout: .allowed, peer: "192.168.0.5"))
        let full = FTPServer.admission(openSessions: 8, limits: limits, lockout: .allowed, peer: "192.168.0.5")
        XCTAssertEqual(full?.reply, "421 Too many connections. Try again later.")
        let locked = FTPServer.admission(openSessions: 0, limits: limits,
                                         lockout: .lockedOut(until: Date().addingTimeInterval(120)), peer: "192.168.0.5")
        XCTAssertEqual(locked?.reply, "421 Too many failed logins. Try again later.")
        XCTAssertTrue(locked?.notice.contains("192.168.0.5") == true)
    }

    func testIdlePolicy() {
        let t0 = clock
        func check(_ seconds: TimeInterval, transferring: Bool = false, loggedIn: Bool = true) -> FTPIdleOutcome {
            FTPIdlePolicy.check(now: t0.addingTimeInterval(seconds), lastControl: t0, lastData: t0,
                                transferring: transferring, loggedIn: loggedIn)
        }
        XCTAssertEqual(check(299), .none)
        XCTAssertEqual(check(300), .closeControl)
        XCTAssertEqual(check(59, loggedIn: false), .none)
        XCTAssertEqual(check(60, loggedIn: false), .closeControl, "a connection that never logs in goes sooner")
        XCTAssertEqual(check(59, transferring: true), .none)
        XCTAssertEqual(check(60, transferring: true), .abortTransfer)
        XCTAssertEqual(check(3000, transferring: true, loggedIn: true),
                       .abortTransfer, "during a transfer only the data connection's quiet time counts")
    }

    // MARK: Over the network (loopback)

    private final class LineClient: @unchecked Sendable {
        let connection: NWConnection
        private let queue = DispatchQueue(label: "FTPHardeningTests.client")
        private var buffer = ""
        private var waiting: [(String) -> Void] = []
        private var lines: [String] = []

        init(port: UInt16) {
            connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            connection.start(queue: queue)
            receive()
        }

        private func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, complete, error in
                guard let self else { return }
                if let data { self.buffer += String(decoding: data, as: UTF8.self) }
                while let range = self.buffer.range(of: "\r\n") {
                    self.lines.append(String(self.buffer[..<range.lowerBound]))
                    self.buffer.removeSubrange(..<range.upperBound)
                }
                self.flush()
                if !complete && error == nil { self.receive() }
            }
        }

        private func flush() {
            while !lines.isEmpty, !waiting.isEmpty {
                waiting.removeFirst()(lines.removeFirst())
            }
        }

        func nextLine(_ done: @escaping (String) -> Void) {
            queue.async {
                self.waiting.append(done)
                self.flush()
            }
        }

        func send(_ line: String) {
            connection.send(content: Data((line + "\r\n").utf8), completion: .contentProcessed { _ in })
        }
    }

    private func line(_ client: LineClient, timeout: TimeInterval = 5) -> String? {
        let got = expectation(description: "line")
        var result: String?
        client.nextLine { result = $0; got.fulfill() }
        wait(for: [got], timeout: timeout)
        return result
    }

    private func startServer(limits: FTPLimits, notices: @escaping @Sendable (String) -> Void) throws -> (FTPServer, UInt16) {
        let port = UInt16.random(in: 52000...58000)
        let started = expectation(description: "started")
        let server = FTPServer(port: port, root: root, username: "camera", password: "secret", limits: limits) { event in
            switch event {
            case .started: started.fulfill()
            case .notice(let text): notices(text)
            default: break
            }
        }
        try server.start()
        wait(for: [started], timeout: 5)
        return (server, port)
    }

    func testAConnectionOverTheLimitGetsAReplyAndIsClosed() throws {
        var limits = FTPLimits()
        limits.maxSessions = 1
        let noticed = expectation(description: "notice")
        let (server, port) = try startServer(limits: limits) { text in
            if text.hasPrefix("Refused a connection") { noticed.fulfill() }
        }
        defer { server.stop() }
        let first = LineClient(port: port)
        defer { first.connection.cancel() }
        XCTAssertEqual(line(first)?.prefix(3), "220")
        let second = LineClient(port: port)
        defer { second.connection.cancel() }
        XCTAssertEqual(line(second), "421 Too many connections. Try again later.")
        wait(for: [noticed], timeout: 5)
    }

    func testAConnectionThatNeverLogsInIsClosed() throws {
        var limits = FTPLimits()
        limits.loginIdleTimeout = 1
        let noticed = expectation(description: "notice")
        let (server, port) = try startServer(limits: limits) { text in
            if text.hasPrefix("Closed the connection") { noticed.fulfill() }
        }
        defer { server.stop() }
        let client = LineClient(port: port)
        defer { client.connection.cancel() }
        XCTAssertEqual(line(client)?.prefix(3), "220")
        XCTAssertEqual(line(client, timeout: 6), "421 Idle for too long; closing the connection.")
        wait(for: [noticed], timeout: 5)
    }

    func testAWrongPasswordIsAnsweredAfterADelay() throws {
        let (server, port) = try startServer(limits: FTPLimits()) { _ in }
        defer { server.stop() }
        let client = LineClient(port: port)
        defer { client.connection.cancel() }
        XCTAssertEqual(line(client)?.prefix(3), "220")
        client.send("USER camera")
        XCTAssertEqual(line(client)?.prefix(3), "331")
        let sent = Date()
        client.send("PASS wrong")
        client.send("NOOP")
        XCTAssertEqual(line(client), "530 Login incorrect.")
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(sent), 0.9)
        XCTAssertEqual(line(client), "200 OK.", "commands sent meanwhile are answered afterwards, in order")
    }
}
