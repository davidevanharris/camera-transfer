import Foundation
import CoreGraphics

/// Remote control for the Ricoh GR IV over its Wi-Fi HTTP API (/v1).
///
/// Verified on a GR IV with firmware 1.11 by third-party code (lemonadesaltbagel/GR4-WebCam):
/// `GET /v1/liveview` (MJPEG), `POST /v1/camera/shoot`, `GET /v1/props`, `PUT /v1/params/camera`.
/// From Ricoh Image Sync definitions only (not yet seen working on a GR IV): `POST /v1/lens/focus`,
/// `PUT /v1/params/lens`, and video through `captureMode=movie` + `/v1/camera/shoot/start|finish`.
/// The phone must already be on the camera's Wi-Fi (the GR IV tab can wake it over Bluetooth).
actor RicohRemote: CameraRemote {
    nonisolated let camera: RemoteCameraID = .ricoh
    let baseURL: URL
    private let http: CameraHTTP
    private var rawValues: [RemoteSettingKind: [String: String]] = [:]
    private var battery: Int?
    private var log: (@Sendable (String) -> Void)?
    private var liveView: MJPEGStream?

    init(baseURL: URL) {
        self.baseURL = baseURL
        self.http = CameraHTTP(baseURL: baseURL, requestTimeout: 10)
    }

    var capabilities: RemoteCapabilities {
        [.shutter, .liveView, .settings, .touchFocus, .video]
    }

    func connect(log: @escaping @Sendable (String) -> Void) async throws {
        self.log = log
        log("Checking \(baseURL.host ?? "camera") is reachable (the iPhone must be on the GR IV's Wi-Fi)")
        try await http.waitUntilReachable(path: "/v1/ping", timeout: 8)
        let props = try await http.get(try http.url(path: "/v1/props"))
        try RicohRemoteParser.checkError(props)
        let info = RicohParser.parseDeviceInfo(fromProps: props)
        battery = info?.batteryPercent
        log("Connected: \(info?.summary ?? "Ricoh camera")")
    }

    func disconnect() async {
        liveView?.stop()
        liveView = nil
        // Leave the Wi-Fi session running so the GR IV tab can still transfer files.
    }

    func takePicture() async throws {
        // Empty body = shoot without autofocus; "af=on" focuses first. Verified on GR IIIx 1.60 (sky18Dragon).
        try await post("/v1/camera/shoot", body: [("af", "on")])
    }

    func focus(at point: CGPoint) async throws {
        try await post("/v1/lens/focus", body: [("pos", RicohRemoteParser.position(for: point))])
    }

    func startRecording() async throws {
        // EXPERIMENTAL: the GR IV records Full HD, but no working remote video code was found.
        log?("Video over Wi-Fi is experimental on the GR IV: switching to movie mode")
        try await put("/v1/params/camera", body: [("captureMode", "movie")])
        try await post("/v1/camera/shoot/start", body: [])
    }

    func stopRecording() async throws {
        try await post("/v1/camera/shoot/finish", body: [])
        try? await put("/v1/params/camera", body: [("captureMode", "still")])
    }

    func readSettings() async throws -> [RemoteSetting] {
        let data = try await http.get(try http.url(path: "/v1/props"))
        try RicohRemoteParser.checkError(data)
        let parsed = try RicohRemoteParser.parseSettings(fromProps: data)
        rawValues = parsed.rawValues
        battery = parsed.batteryPercent ?? battery
        return parsed.settings
    }

    func setSetting(_ kind: RemoteSettingKind, to value: String) async throws {
        guard let field = RicohRemoteParser.fields.first(where: { $0.kind == kind }), let endpoint = field.endpoint else {
            throw RemoteError.unsupported("Changing \(kind.title) from the phone (use the camera's mode dial)")
        }
        let raw = rawValues[kind]?[value] ?? value
        try await put("/v1/params/\(endpoint)", body: [(field.key, raw)])
    }

    func liveViewFrames() async throws -> AsyncThrowingStream<Data, Error> {
        liveView?.stop()
        let url = try http.url(path: "/v1/liveview")
        let stream = MJPEGStream(request: http.makeRequest(url))
        liveView = stream
        return stream.frames()
    }

    func batteryPercent() async -> Int? { battery }

    // MARK: HTTP

    private func post(_ path: String, body: [(String, String)]) async throws {
        try await send("POST", path, body: body)
    }

    private func put(_ path: String, body: [(String, String)]) async throws {
        try await send("PUT", path, body: body)
    }

    /// Parameters go in a form body, never the query string (the GR III answers 400 to query parameters).
    private func send(_ method: String, _ path: String, body: [(String, String)]) async throws {
        var request = http.makeRequest(try http.url(path: path))
        request.httpMethod = method
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = RicohRemoteParser.formBody(body)
        let (data, response) = try await http.session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else {
            throw RemoteError.protocolError("no HTTP response")
        }
        // Report the camera's own errMsg when it sends one, otherwise the HTTP status.
        try RicohRemoteParser.checkError(data)
        guard (200..<300).contains(status) else {
            throw RemoteError.rejected("\(path): HTTP \(status)")
        }
    }
}
