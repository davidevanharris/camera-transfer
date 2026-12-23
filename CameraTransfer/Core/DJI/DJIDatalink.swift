import Foundation
import Network

enum DJIDatalinkError: LocalizedError {
    case timeout(String)
    case noHandshake
    case notOpen
    case listUnanswered

    var errorDescription: String? {
        switch self {
        case .timeout(let step):
            return "Timed out while \(step)."
        case .noHandshake:
            return "The camera did not answer on its Wi-Fi datalink (UDP 9004). Check that this \(DeviceWords.word) is on the camera's Wi-Fi. Local Network access may be off for this app: turn it on in Settings \u{203A} Privacy & Security \u{203A} Local Network."
        case .notOpen:
            return "The Wi-Fi session with the camera is not open."
        case .listUnanswered:
            return "The camera did not answer the file list request for either storage (the session may be 'deaf'). Disconnect, wait a few seconds and connect again; share the debug log if it keeps happening."
        }
    }
}

/// Resumes a continuation at most once (state handler, timeout and cancellation race).
final class DJIOnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

/// A UDP "connection" to the camera (Network.framework). Received datagrams are queued until drained.
final class DJIUDPChannel: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "CameraTransfer.DJI.datalink")
    private let lock = NSLock()
    private var inbox: [[UInt8]] = []
    private var dropped = 0
    private let log: @Sendable (String) -> Void
    private static let maxQueued = 4000

    /// Throws (before anything is sent) unless `host` passes the offline gate (`NetworkPolicy`).
    init(host: String, port: UInt16, log: @escaping @Sendable (String) -> Void) throws {
        try NetworkPolicy.validate(host: host)
        // Never cellular (LocalSession); and only Wi-Fi unless it is the Simulator's loopback mock.
        let parameters = LocalSession.localParameters(NWParameters.udp)
        if !DJIUDPChannel.isLoopback(host) {
            // The camera is only reachable over its own Wi-Fi, never over cellular.
            parameters.requiredInterfaceType = .wifi
        }
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 9004, using: parameters)
        self.log = log
    }

    static func isLoopback(_ host: String) -> Bool {
        host == "localhost" || host == "127.0.0.1" || host == "::1"
    }

    func start(timeout: TimeInterval) async throws {
        let gate = DJIOnceGate()
        let log = self.log
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { [weak connection] state in
                switch state {
                case .ready:
                    log("UDP socket ready")
                    if gate.claim() { continuation.resume() }
                case .waiting(let error):
                    log("UDP socket waiting: \(error) (is this \(DeviceWords.word) on the camera's Wi-Fi, and is Local Network allowed?)")
                case .failed(let error):
                    log("UDP socket failed: \(error)")
                    if gate.claim() { continuation.resume(throwing: error) }
                    connection?.cancel()
                case .cancelled:
                    if gate.claim() { continuation.resume(throwing: CancellationError()) }
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                if gate.claim() {
                    // The socket never opened: it is closed, not left waiting (audit finding 17).
                    self.connection.cancel()
                    continuation.resume(throwing: DJIDatalinkError.timeout("opening the UDP socket"))
                }
            }
        }
        receiveNext()
    }

    private func receiveNext() {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.lock.lock()
                self.inbox.append([UInt8](data))
                if self.inbox.count > DJIUDPChannel.maxQueued {
                    self.inbox.removeFirst(self.inbox.count - DJIUDPChannel.maxQueued)
                    self.dropped += 1
                }
                self.lock.unlock()
            }
            if let error {
                self.log("UDP receive ended: \(error)")
                return
            }
            self.receiveNext()
        }
    }

    func send(_ bytes: [UInt8]) {
        let log = self.log
        connection.send(content: Data(bytes), completion: .contentProcessed { error in
            if let error {
                log("UDP send failed: \(error)")
            }
        })
    }

    func drain() -> [[UInt8]] {
        lock.lock()
        defer { lock.unlock() }
        let items = inbox
        inbox = []
        return items
    }

    func close() {
        connection.stateUpdateHandler = nil
        connection.cancel()
    }

    /// The socket was closed (by `close`, or because it never opened).
    var isCancelled: Bool {
        if case .cancelled = connection.state { return true }
        return false
    }

    /// TCP "poke" to port 7001 before the handshake: connect (1.2 s), write `payload`, wait 400 ms,
    /// close (osmo-sync section 4.4). Failure is logged and otherwise ignored.
    static func tcpPoke(host: String, port: UInt16, payload: [UInt8], log: @escaping @Sendable (String) -> Void) async -> Bool {
        do {
            try NetworkPolicy.validate(host: host)
        } catch {
            log("TCP poke to \(host) refused: \(error.localizedDescription)")
            return false
        }
        let parameters = LocalSession.localParameters(NWParameters.tcp)
        if !isLoopback(host) {
            parameters.requiredInterfaceType = .wifi
        }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 7001, using: parameters)
        let queue = DispatchQueue(label: "CameraTransfer.DJI.poke")
        let gate = DJIOnceGate()
        let ready: Bool = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if gate.claim() { continuation.resume(returning: true) }
                case .failed, .cancelled:
                    if gate.claim() { continuation.resume(returning: false) }
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 1.2) {
                if gate.claim() { continuation.resume(returning: false) }
            }
        }
        guard ready else {
            log("TCP poke to \(host):\(port) did not connect within 1.2 s (carrying on)")
            connection.cancel()
            return false
        }
        connection.send(content: Data(payload), completion: .contentProcessed { error in
            if let error { log("TCP poke send failed: \(error)") }
        })
        try? await Task.sleep(nanoseconds: 400_000_000)
        connection.cancel()
        log("TCP poke to \(host):\(port) sent \(payload.count) bytes")
        return true
    }
}

/// The datalink session: handshake, registration, playback mode held by a ~2 Hz beat, the media
/// list, and the camera's status pushes. All sends go through this actor so the sequence counters
/// never interleave (the camera drops commands outside its receive window). Logic ported from
/// osmo-sync (internal/datalink, docs/PROTOCOL.md section 4-5) and Osmosis (DumlTransport), both MIT.
actor DJIDatalinkSession {
    struct Status: Equatable, Sendable {
        var batteryPercent: Int?
        var playback: Bool?
        var stores: [DJIStorageInfo] = []
        var activeTotalMiB: UInt32?
        var activeFreeMiB: UInt32?
    }

    struct StoreListing: Sendable {
        let store: DJIStore
        let records: [DJIMediaRecord]
        /// The list was cut short (paging limit reached, or a page stalled).
        let incomplete: Bool
    }

    let host: String
    private let log: @Sendable (String) -> Void
    private var channel: DJIUDPChannel?
    private var sequencer: DJIDatalinkSequencer
    private(set) var status = Status()
    private(set) var isOpen = false
    private var holdTask: Task<Void, Never>?
    private var tick = 0
    private var holdingPlayback = false
    private var activeCounter: UInt16?
    private var answers: [UInt16: DJIListAnswer] = [:]
    private var replies: [UInt16: [UInt8]] = [:]
    private var commandCounts: [String: Int] = [:]
    private var datagramsLogged = 0
    private var counterWarningLogged = false

    init(host: String, log: @escaping @Sendable (String) -> Void) {
        self.host = host
        self.log = log
        var generator = SystemRandomNumberGenerator()
        sequencer = DJIDatalinkSequencer.random(using: &generator)
    }

    private static func key(_ set: UInt8, _ id: UInt8) -> UInt16 {
        UInt16(set) << 8 | UInt16(id)
    }

    // MARK: Open / close

    /// Brings the session up: poke, handshake, registration (reopened once if the camera stays
    /// silent), playback mode, then the hold loop. Leaves ~1.7 s for the stores to mount.
    func open() async throws {
        // Offline gate: only a local IP address (the camera is 192.168.2.1); throws before the TCP
        // poke or any datagram is sent.
        try NetworkPolicy.validate(host: host)
        var registered = false
        for attempt in 1...2 {
            try await openOnce()
            registered = await register()
            if registered { break }
            if attempt == 1 {
                log("The camera did not answer the register (0x00/0x88): opening a fresh datalink session with a new session id and base")
                closeChannel()
                try await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        if !registered {
            log("The camera still does not answer the register; carrying on (commands may go unanswered)")
        }
        _ = await enterPlayback()
        startHold()
        try await Task.sleep(nanoseconds: 1_700_000_000)
        isOpen = true
    }

    private func openOnce() async throws {
        var generator = SystemRandomNumberGenerator()
        sequencer = DJIDatalinkSequencer.random(using: &generator)
        answers = [:]
        replies = [:]
        datagramsLogged = 0
        log(String(format: "Opening the datalink to %@ UDP %d (session 0x%04X, base 0x%04X)",
                   host, Int(DJIDatalinkPacket.port), Int(sequencer.session), Int(sequencer.base)))
        _ = await DJIUDPChannel.tcpPoke(host: host, port: DJIDatalinkPacket.pokePort,
                                        payload: DJIMediaBLE.setPairingPIN(identifier: DJIMediaBLE.sharedIdentifier).encode(),
                                        log: log)
        let channel = try DJIUDPChannel(host: host, port: DJIDatalinkPacket.port, log: log)
        // Kept only once the socket is open: a channel that never opened is not taken for an open
        // datalink (audit finding 17).
        try await channel.start(timeout: 8)
        self.channel = channel

        var afterHandshake: [[UInt8]] = []
        var answered = false
        for attempt in 1...20 {
            let packet = sequencer.handshakePacket()
            if attempt == 1 { log("TX handshake [\(packet.count) B] \(DJIBytes.hex(packet, limit: 48))") }
            channel.send(packet)
            try await Task.sleep(nanoseconds: 350_000_000)
            let datagrams = channel.drain()
            if let index = datagrams.firstIndex(where: { DJIDatalinkPacket.packetType($0) == DJIDatalinkPacket.typeHandshake }) {
                log("Handshake answered on attempt \(attempt): \(DJIBytes.hex(datagrams[index], limit: 48))")
                afterHandshake = Array(datagrams[(index + 1)...])
                answered = true
                break
            }
            if !datagrams.isEmpty {
                log("Attempt \(attempt): \(datagrams.count) datagram(s) but no handshake answer")
            }
        }
        guard answered else {
            log("No handshake answer after 20 attempts on UDP \(DJIDatalinkPacket.port)")
            closeChannel()
            throw DJIDatalinkError.noHandshake
        }

        // Drain 5 x 400 ms with an ACK after each. Our sequence starts at the channel the camera
        // sends in bytes 8-9 of its FIRST packet after the handshake (osmo-sync section 4.4).
        var firstChannel: UInt16?
        var pending = afterHandshake
        for _ in 0..<5 {
            try await Task.sleep(nanoseconds: 400_000_000)
            pending += channel.drain()
            for datagram in pending {
                if firstChannel == nil, datagram.count >= 10,
                   DJIDatalinkPacket.packetType(datagram) != DJIDatalinkPacket.typeHandshake,
                   let value = DJIBytes.u16(datagram, 8), value != 0 {
                    firstChannel = value
                }
                process(datagram)
            }
            pending = []
            channel.send(sequencer.ackPacket())
        }
        let chosen = firstChannel ?? sequencer.base
        sequencer.adoptChannel(chosen)
        log(String(format: "Channel 0x%04X (first packet), latest 0x%04X, base 0x%04X; our seq starts at 0x%04X%@",
                   Int(chosen), Int(sequencer.latestChannel ?? 0), Int(sequencer.base), Int(sequencer.seq),
                   firstChannel == nil ? " (no packet carried a channel: using the base)" : ""))
        if chosen != sequencer.base {
            log("The camera answered on its own sequence channel, not our base: it may still hold a session from an earlier connection")
        }
    }

    private func register() async -> Bool {
        replies[Self.key(0x00, 0x88)] = nil
        send(DUMLAddress.dm368Info, flags: DUMLFrame.flagType4, 0x00, 0x81, DJIDatalinkCommands.deviceInfo, "device info")
        await pump(0.4)
        send(DUMLAddress.dm368Register, 0x00, 0x88, DJIDatalinkCommands.presence, "register (presence)")
        await pump(0.4)
        send(DUMLAddress.gimbal, 0x03, 0xDA, DJIDatalinkCommands.gimbalInit, "init")
        await pump(0.4)
        let answered = replies[Self.key(0x00, 0x88)] != nil
        log(answered ? "Register answered" : "Register not answered")
        return answered
    }

    private func enterPlayback() async -> Bool {
        for attempt in 1...3 {
            replies[Self.key(0x02, 0x0C)] = nil
            send(DUMLAddress.camera, 0x02, 0x0C, DJIDatalinkCommands.enterPlayback, "enter playback (attempt \(attempt))")
            for _ in 0..<3 {
                await pump(0.3)
                if status.playback == true {
                    log("Playback mode confirmed (bit 30 of 0x02/0x80)")
                    holdingPlayback = true
                    return true
                }
            }
            if let reply = replies[Self.key(0x02, 0x0C)] {
                log("0x02/0x0C answered \(DJIBytes.hex(reply, limit: 8)) but the playback bit is not set yet")
            }
        }
        log("Playback mode was not confirmed; the list may be incomplete (without it a camera returns only its newest 45 files)")
        holdingPlayback = true
        return false
    }

    /// Leaves playback mode and closes the socket. No documented command switches the camera's
    /// Wi-Fi off; its access point goes to sleep by itself when idle.
    func close() async {
        holdTask?.cancel()
        holdTask = nil
        guard channel != nil else { return }
        if holdingPlayback {
            send(DUMLAddress.camera, 0x02, 0x0C, DJIDatalinkCommands.leavePlayback, "leave playback")
            holdingPlayback = false
            await pump(0.3)
        }
        closeChannel()
        isOpen = false
        log("Datalink closed. The camera's Wi-Fi turns itself off when idle (no command for it is documented).")
    }

    private func closeChannel() {
        channel?.close()
        channel = nil
    }

    // MARK: Hold loop

    private func startHold() {
        holdTask?.cancel()
        tick = 0
        holdTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.holdTick()
            }
        }
    }

    /// ~500 ms tick: receive, ACK, a presence beat every 3 ticks, re-enter playback every 33.
    private func holdTick() async {
        guard channel != nil else {
            try? await Task.sleep(nanoseconds: 300_000_000)
            return
        }
        await pump(0.2)
        tick += 1
        if tick % 3 == 0 {
            send(DUMLAddress.dm368Register, 0x00, 0x88, DJIDatalinkCommands.presence, "presence beat", sampled: true)
        }
        if holdingPlayback && tick % 33 == 0 {
            send(DUMLAddress.camera, 0x02, 0x0C, DJIDatalinkCommands.enterPlayback, "re-assert playback", sampled: true)
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    // MARK: Send / receive

    private func send(_ receiver: UInt8, flags: UInt8 = DUMLFrame.flagRequest, _ set: UInt8, _ id: UInt8,
                      _ payload: [UInt8], _ label: String, sampled: Bool = false) {
        guard let channel else { return }
        let seqBefore = sequencer.seq
        let (packet, frame) = sequencer.commandPacket(receiver: receiver, flags: flags, cmdSet: set, cmdID: id, payload: payload)
        channel.send(packet)
        let countKey = "tx \(frame.command)"
        let count = (commandCounts[countKey] ?? 0) + 1
        commandCounts[countKey] = count
        if !sampled || count <= 2 || count % 30 == 0 {
            log(String(format: "TX %@ -> %02X %@ (udp seq %04X, duml seq %04X)%@ frame %@", frame.command, Int(receiver), label,
                       Int(seqBefore), Int(frame.seq), sampled && count > 2 ? " #\(count)" : "", DJIBytes.hex(frame.encode(), limit: 64)))
        }
    }

    private func pump(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        guard let channel else { return }
        for datagram in channel.drain() {
            process(datagram)
        }
        channel.send(sequencer.ackPacket())
    }

    private func process(_ datagram: [UInt8]) {
        sequencer.observe(datagram)
        if datagramsLogged < 12 {
            datagramsLogged += 1
            let type = DJIDatalinkPacket.packetType(datagram).map { String(format: "%02X", $0) } ?? "?"
            log("RX datagram #\(datagramsLogged) type \(type) [\(datagram.count) B] \(DJIBytes.hex(datagram, limit: 48))")
        }
        for frame in DUMLFrame.scan(datagram) {
            handle(frame)
        }
    }

    private func handle(_ frame: DUMLFrame) {
        let countKey = "rx \(frame.command) \(String(format: "%02X", frame.flags))"
        let count = (commandCounts[countKey] ?? 0) + 1
        commandCounts[countKey] = count

        switch (frame.cmdSet, frame.cmdID) {
        case (0x00, 0x27):
            guard let chunk = DJIListCommands.Chunk.parse(frame.payload) else { return }
            var target = chunk.counter
            if answers[target] == nil, let active = activeCounter {
                if !counterWarningLogged {
                    counterWarningLogged = true
                    log("List chunk with counter \(chunk.counter) while waiting for \(active): attributing it to the open query")
                }
                target = active
            }
            guard var answer = answers[target] else { return }
            answer.absorb(chunk)
            answers[target] = answer
            if chunk.kind != .data || answer.dataChunks <= 2 || chunk.isLast {
                log("RX list chunk \(chunk.kind) counter \(chunk.counter) [\(chunk.data.count) B]\(chunk.isLast ? " LAST" : "") (data chunks so far \(answer.dataChunks))")
            }
            return
        case (0x00, 0x26) where frame.isReply && !frame.payload.isEmpty:
            if let active = activeCounter, var answer = answers[active] {
                answer.queryReply = frame.payload[0]
                answers[active] = answer
            }
            log(String(format: "RX list query answer %@ (00 accepted, D8 not ready)", DJIBytes.hex(frame.payload, limit: 8)))
            return
        case (0x0D, 0x02):
            if let battery = DJIBatteryPush.parse(frame.payload) {
                if status.batteryPercent != battery.percent {
                    log("Camera battery \(battery.percent)%\(battery.millivolts.map { ", \($0) mV" } ?? "")\(battery.milliamps.map { ", \($0) mA" } ?? "")")
                }
                status.batteryPercent = battery.percent
                DJIMediaStatus.updateFromAnywhere(battery, path: "the Wi-Fi datalink")
            }
            return
        case (0x02, 0x80):
            if let playback = DJIStatePush.inPlayback(frame.payload) {
                if status.playback != playback {
                    log("Camera state: playback \(playback ? "on" : "off") (0x02/0x80 \(DJIBytes.hex(frame.payload, limit: 8)))")
                }
                status.playback = playback
            }
            status.activeTotalMiB = DJIBytes.u32(frame.payload, 5)
            status.activeFreeMiB = DJIBytes.u32(frame.payload, 9)
            return
        case (0x02, 0xDC):
            let stores = DJIStorageInfo.parse(frame.payload)
            if !stores.isEmpty && stores != status.stores {
                log("Storage: " + stores.map { "store \($0.storeID) state \($0.state) \($0.freeMiB)/\($0.totalMiB) MiB free" }.joined(separator: "; "))
                status.stores = stores
            }
            return
        default:
            break
        }

        if frame.isReply {
            if !frame.payload.isEmpty {
                replies[Self.key(frame.cmdSet, frame.cmdID)] = frame.payload
            }
            if count <= 3 || count % 50 == 0 {
                log("RX reply \(frame.command) from \(String(format: "%02X", frame.sender)) [\(frame.payload.count) B] \(DJIBytes.hex(frame.payload, limit: 32))\(count > 3 ? " #\(count)" : "")")
            }
        } else if count <= 2 || count % 100 == 0 {
            log("RX \(frame.isRequest ? "request" : "push") \(frame.command) from \(String(format: "%02X", frame.sender)) [\(frame.payload.count) B] \(DJIBytes.hex(frame.payload, limit: 32))\(count > 2 ? " #\(count)" : "")")
        }
    }

    // MARK: Media list

    /// One page of one store: query, wait for the answer (proceed on a state frame), release.
    private func listPage(_ store: DJIStore, cursor: UInt32, firstPage: Bool) async throws -> DJIListAnswer {
        let counter = store.counter
        var result = DJIListAnswer()
        for attempt in 1...(firstPage ? 2 : 1) {
            answers[counter] = DJIListAnswer()
            activeCounter = counter
            send(DUMLAddress.camera, 0x00, 0x26, DJIListCommands.query(counter: counter, cursor: cursor),
                 String(format: "list %@ from cursor 0x%08X", store.label, Int(cursor)))
            var steps = 0
            var quiet = 0
            var lastChunks = 0
            var proceededAt: Int?
            let silentLimit = store == .sd ? 25 : 16
            waiting: while true {
                try Task.checkCancellation()
                try await Task.sleep(nanoseconds: 300_000_000)
                steps += 1
                let current = answers[counter] ?? DJIListAnswer()
                switch current.phase {
                case .done, .empty:
                    break waiting
                case .streaming:
                    quiet = current.dataChunks == lastChunks ? quiet + 1 : 0
                    if quiet >= 10 {
                        log("The \(store.label) list stalled after \(current.dataChunks) chunks; using what arrived")
                        break waiting
                    }
                case .waiting:
                    if let since = proceededAt {
                        if steps - since > 15 { break waiting }
                    } else {
                        proceededAt = steps
                        send(DUMLAddress.camera, 0x00, 0x26, DJIListCommands.proceed(counter: counter), "proceed (\(store.label))")
                    }
                case .silent:
                    if steps >= silentLimit { break waiting }
                }
                lastChunks = current.dataChunks
            }
            send(DUMLAddress.camera, 0x00, 0x26, DJIListCommands.release(counter: counter), "release (\(store.label))")
            result = answers[counter] ?? DJIListAnswer()
            answers[counter] = nil
            activeCounter = nil
            log("Answer for \(store.label): \(result.phase), \(result.dataChunks) data chunks, \(result.bytes.count) bytes, \(result.stateFrames) state, \(result.startFrames) start frames\(result.queryReply.map { String(format: ", query answer %02X", $0) } ?? "")")
            if firstPage && attempt == 1 && result.dataChunks == 0 {
                log("Asking the \(store.label) once more in 1 s (a store may not be mounted right after playback starts)")
                try await Task.sleep(nanoseconds: 1_000_000_000)
                continue
            }
            break
        }
        return result
    }

    /// Lists both stores, paging back from the newest files (at most `maxPages` pages per store).
    func list(maxPages: Int) async throws -> [StoreListing] {
        guard channel != nil else { throw DJIDatalinkError.notOpen }
        var listings: [StoreListing] = []
        var anyAnswer = false
        for store in DJIStore.allCases {
            var cursor = store.newestCursor
            var records: [DJIMediaRecord] = []
            var seen: Set<String> = []
            var incomplete = false
            for page in 0..<max(1, maxPages) {
                let answer = try await listPage(store, cursor: cursor, firstPage: page == 0)
                if answer.dataChunks > 0 || answer.startFrames > 0 || answer.stateFrames > 0 || answer.queryReply != nil {
                    anyAnswer = true
                }
                if answer.phase == .streaming { incomplete = true }
                let decoded = DJIManifest.decode(answer.bytes)
                let fresh = decoded.filter { seen.insert($0.path).inserted }
                records += fresh
                let end = DJIManifest.hasEndMarker(answer.bytes)
                let declared = DJIManifest.declaredCount(answer.bytes).map(String.init) ?? "?"
                log("\(store.label) page \(page + 1): \(decoded.count) records (\(fresh.count) new, header says \(declared))\(end ? ", end of list" : "")")
                guard let next = DJIManifest.nextCursor(handles: decoded.compactMap(\.handle), recordCount: decoded.count,
                                                        endMarker: end, current: cursor, newest: store.newestCursor) else { break }
                if page == maxPages - 1 {
                    incomplete = maxPages > 1 || incomplete
                    if maxPages > 1 { log("Stopped after \(maxPages) pages of the \(store.label)") }
                    break
                }
                cursor = next
            }
            listings.append(StoreListing(store: store, records: records, incomplete: incomplete))
        }
        if !anyAnswer { throw DJIDatalinkError.listUnanswered }
        return listings
    }
}
