import Foundation
import CoreGraphics
import Network

/// Remote control for the OM System OM-3 over the OI.Share HTTP API at 192.168.0.10.
///
/// Documented for OM-D / OM-1 bodies and assumed for the OM-3 (unconfirmed):
/// `switch_cammode.cgi?mode=rec`, `get_camprop`/`set_camprop`, `exec_takemotion.cgi` (starttake, assignafframe,
/// takeready, startmovietake/stopmovietake) and RTP/UDP live view started with `exec_takemisc.cgi?com=startliveview`.
/// The iPhone must be joined to the camera's Wi-Fi first.
actor OlympusRemote: CameraRemote {
    nonisolated let camera: RemoteCameraID = .olympus
    let baseURL: URL
    private let http: CameraHTTP
    private var log: (@Sendable (String) -> Void)?
    private var liveView: OlympusLiveViewReceiver?
    private var liveViewSize = CGSize(width: 640, height: 480)
    private var commands: Set<String> = []

    static let liveViewPort: UInt16 = 40000
    static let liveViewQuality = "0640x0480"

    init(baseURL: URL) {
        self.baseURL = baseURL
        self.http = CameraHTTP(baseURL: baseURL,
                               headers: ["User-Agent": OlympusClient.userAgent, "Host": baseURL.host ?? "192.168.0.10"],
                               requestTimeout: 10)
    }

    var capabilities: RemoteCapabilities {
        [.shutter, .halfPress, .liveView, .settings, .touchFocus, .video]
    }

    func connect(log: @escaping @Sendable (String) -> Void) async throws {
        self.log = log
        log("Checking \(baseURL.host ?? "camera") is reachable (the iPhone must be on the OM-3's Wi-Fi)")
        try await http.waitUntilReachable(path: "/get_caminfo.cgi", timeout: 8)
        let info = try await http.get(try http.url(path: "/get_caminfo.cgi"))
        log("Camera: \(OlympusParser.parseModel(fromCamInfo: info) ?? "OM System camera")")
        // Record what this body says it supports, so we can tell missing features from bugs.
        if let list = try? await http.get(try http.url(path: "/get_commandlist.cgi")) {
            commands = Set(OlympusRemoteParser.commandNames(list))
            log("Camera lists \(commands.count) commands: \(commands.sorted().joined(separator: ", "))")
        }
        try await get("/switch_cammode.cgi", ["mode": "rec", "lvqty": Self.liveViewQuality])
        log("Switched the camera to shooting mode")
    }

    func disconnect() async {
        await stopLiveView()
        // Back to playback so the OM-3 tab can transfer files.
        try? await get("/switch_cammode.cgi", ["mode": "play"])
    }

    func takePicture() async throws {
        try await get("/exec_takemotion.cgi", ["com": "starttake"])
    }

    func halfPress(_ pressed: Bool) async throws {
        // ASSUMPTION: "takeready" runs autofocus without shooting (inferred from its name).
        if pressed {
            try await get("/exec_takemotion.cgi", ["com": "takeready"])
        }
    }

    func focus(at point: CGPoint) async throws {
        let value = OlympusRemoteParser.point(for: point, liveViewSize: liveViewSize)
        try await get("/exec_takemotion.cgi", ["com": "assignafframe", "point": value])
    }

    func startRecording() async throws {
        // EXPERIMENTAL: listed by the camera API, but no working code was found. May need the mode set to movie.
        try await get("/exec_takemotion.cgi", ["com": "startmovietake"])
    }

    func stopRecording() async throws {
        try await get("/exec_takemotion.cgi", ["com": "stopmovietake"])
    }

    func readSettings() async throws -> [RemoteSetting] {
        let data = try await http.get(try http.url(path: "/get_camprop.cgi",
                                                     query: [URLQueryItem(name: "com", value: "desc"),
                                                             URLQueryItem(name: "propname", value: "desclist")]))
        return OlympusRemoteParser.settings(from: OlympusRemoteParser.parseDescList(data))
    }

    func setSetting(_ kind: RemoteSettingKind, to value: String) async throws {
        guard let name = OlympusRemoteParser.propertyKinds.first(where: { $0.kind == kind })?.name else {
            throw RemoteError.unsupported("Changing \(kind.title)")
        }
        let url = try http.url(path: "/set_camprop.cgi", query: [URLQueryItem(name: "com", value: "set"),
                                                                 URLQueryItem(name: "propname", value: name)])
        var request = http.makeRequest(url)
        request.httpMethod = "POST"
        request.setValue("text/plain;charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = OlympusRemoteParser.setBody(OlympusRemoteParser.raw(kind, value))
        let (_, response) = try await http.session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw RemoteError.rejected("\(kind.title) \(value) (HTTP \(status))")
        }
    }

    func liveViewFrames() async throws -> AsyncThrowingStream<Data, Error> {
        await stopLiveView()
        let receiver = OlympusLiveViewReceiver(port: Self.liveViewPort)
        let frames = try receiver.start()
        liveView = receiver
        try await get("/exec_takemisc.cgi", ["com": "startliveview", "port": String(Self.liveViewPort)])
        log?("Live view started on UDP port \(Self.liveViewPort)")
        return frames
    }

    private func stopLiveView() async {
        guard let receiver = liveView else { return }
        liveView = nil
        receiver.stop()
        try? await get("/exec_takemisc.cgi", ["com": "stopliveview"])
    }

    private func get(_ path: String, _ parameters: [String: String]) async throws {
        let query = parameters.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        do {
            _ = try await http.get(try http.url(path: path, query: query))
        } catch CameraError.httpStatus(let code, _) {
            throw RemoteError.rejected("\(path) \(parameters["com"] ?? parameters["mode"] ?? "") answered HTTP \(code)")
        }
    }
}

/// Listens for the camera's RTP live-view packets on a UDP port and yields JPEG frames.
final class OlympusLiveViewReceiver: @unchecked Sendable {
    private let port: UInt16
    private let queue = DispatchQueue(label: "OlympusLiveView")
    private var listener: NWListener?
    private var connections: [NWConnection] = []
    private var assembler = OlympusRTPAssembler()
    private var continuation: AsyncThrowingStream<Data, Error>.Continuation?

    init(port: UInt16) {
        self.port = port
    }

    func start() throws -> AsyncThrowingStream<Data, Error> {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw RemoteError.protocolError("bad live view port")
        }
        let parameters = NWParameters.udp
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters, on: nwPort)
        self.listener = listener
        let stream = AsyncThrowingStream<Data, Error>(bufferingPolicy: .bufferingNewest(2)) { continuation in
            self.continuation = continuation
            continuation.onTermination = { [weak self] _ in self?.stop() }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.connections.append(connection)
            connection.start(queue: self.queue)
            self.receive(on: connection)
        }
        listener.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state {
                self?.continuation?.finish(throwing: error)
            }
        }
        listener.start(queue: queue)
        return stream
    }

    func stop() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
            self.connections.forEach { $0.cancel() }
            self.connections.removeAll()
            self.continuation?.finish()
            self.continuation = nil
        }
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            if let data, let frame = self.assembler.append(packet: data) {
                self.continuation?.yield(frame)
            }
            if error == nil, self.listener != nil {
                self.receive(on: connection)
            }
        }
    }
}
