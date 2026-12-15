import XCTest
@testable import CameraTransfer

/// Stands in for every HTTP load of the sessions under test (installed as the only protocol class), so
/// nothing in these tests ever reaches CFNetwork's real loader, DNS or a socket. A request to the
/// camera's address answers "302 Found" with a Location on a public host name; any other request is
/// recorded (that would be a followed redirect) and failed without network access.
final class RedirectStubProtocol: URLProtocol {
    static let redirectTarget = "https://example.com/portal"
    private static let lock = NSLock()
    private static var seen: [String] = []

    static func reset() { lock.lock(); seen = []; lock.unlock() }
    static var seenURLs: [String] { lock.lock(); defer { lock.unlock() }; return seen }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        Self.lock.lock(); Self.seen.append(url.absoluteString); Self.lock.unlock()
        if NetworkPolicy.check(host: url.host ?? "") == nil {
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1",
                                           headerFields: ["Location": Self.redirectTarget, "Content-Length": "0"])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: Self.redirectTarget)!),
                                redirectResponse: response)
            // A refused redirect leaves the 302 itself as the task's response.
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        } else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        }
    }

    override func stopLoading() {}
}

final class RedirectRefusalTests: XCTestCase {
    private let camera = URL(string: "http://192.168.0.1/v1/props")!

    override func setUp() {
        RedirectStubProtocol.reset()
    }

    func testRedirectPolicy() {
        let public1 = URL(string: "https://example.com/portal")
        XCTAssertFalse(LocalSession.allowsRedirect(from: camera, to: public1), "host name: never followed (no DNS)")
        XCTAssertFalse(LocalSession.allowsRedirect(from: camera, to: URL(string: "http://93.184.216.34/x")), "public address")
        XCTAssertFalse(LocalSession.allowsRedirect(from: camera, to: URL(string: "http://192.168.0.2/x")), "another local device")
        XCTAssertFalse(LocalSession.allowsRedirect(from: camera, to: URL(string: "https://192.168.0.1/x")), "scheme change")
        XCTAssertFalse(LocalSession.allowsRedirect(from: camera, to: URL(string: "http://192.168.0.1:8080/x")), "port change")
        XCTAssertFalse(LocalSession.allowsRedirect(from: camera, to: URL(string: "http://192.168.0.1@example.com/x")), "userinfo trick")
        XCTAssertFalse(LocalSession.allowsRedirect(from: camera, to: URL(string: "ftp://192.168.0.1/x")))
        XCTAssertFalse(LocalSession.allowsRedirect(from: nil, to: camera))
        XCTAssertTrue(LocalSession.allowsRedirect(from: camera, to: URL(string: "http://192.168.0.1/v1/photos/")), "same camera")
    }

    /// The delegate every session gets refuses the redirect (completion nil) and logs it.
    func testDelegateRefusesRedirectToPublicHost() throws {
        let session = LocalSession.make(configuration: stubConfiguration())
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: camera)
        let response = try XCTUnwrap(HTTPURLResponse(url: camera, statusCode: 302, httpVersion: "HTTP/1.1",
                                                     headerFields: ["Location": RedirectStubProtocol.redirectTarget]))
        let delegate = try XCTUnwrap(session.delegate as? LocalSessionDelegate, "LocalSession.make always installs the guard")
        var decided: URLRequest?? = .none
        delegate.urlSession(session, task: task, willPerformHTTPRedirection: response,
                            newRequest: URLRequest(url: URL(string: RedirectStubProtocol.redirectTarget)!)) { decided = .some($0) }
        XCTAssertNotNil(decided, "the completion handler is called")
        XCTAssertNil(decided ?? nil, "redirect refused")
        XCTAssertTrue(NetworkPolicyLog.shared.lines.last?.contains("Refused redirect") == true)
        task.cancel()
    }

    /// End to end through CameraHTTP (the Ricoh / OM client): the 302 to a public host is not followed,
    /// so the public host never reaches the URL loading layer (where its DNS lookup would happen).
    func testCameraHTTPDoesNotFollowRedirectToPublicHost() throws {
        let http = CameraHTTP(baseURL: URL(string: "http://192.168.0.1")!)
        // Same factory and delegate as production, with the stub as the only transport.
        let session = LocalSession.make(configuration: stubConfiguration())
        defer { session.invalidateAndCancel() }
        let request = try http.checkedRequest(camera)
        let finished = XCTestExpectation(description: "task ends")
        let status = StatusBox()
        let task = session.dataTask(with: request) { _, response, _ in
            status.set((response as? HTTPURLResponse)?.statusCode ?? -1)
            finished.fulfill()
        }
        task.resume()
        // Never waits longer than this, whatever URLSession does with the refused redirect.
        _ = XCTWaiter.wait(for: [finished], timeout: 10)
        task.cancel()
        XCTAssertNotEqual(status.value, 200)
        XCTAssertFalse(RedirectStubProtocol.seenURLs.contains { $0.contains("example.com") },
                       "the redirect target was requested: \(RedirectStubProtocol.seenURLs)")
        XCTAssertEqual(RedirectStubProtocol.seenURLs.first, camera.absoluteString)
    }

    /// The download paths (FileDownloadOperation, StreamingFileDownload) use LocalSessionDelegate subclasses.
    func testDownloadDelegatesInheritTheRedirectGuard() {
        XCTAssertTrue(FileDownloadOperation.self.isSubclass(of: LocalSessionDelegate.self))
        XCTAssertTrue(StreamingFileDownload.self.isSubclass(of: LocalSessionDelegate.self))
        let selector = NSSelectorFromString("URLSession:task:willPerformHTTPRedirection:newRequest:completionHandler:")
        XCTAssertTrue(FileDownloadOperation.instancesRespond(to: selector))
        XCTAssertTrue(StreamingFileDownload.instancesRespond(to: selector))
        XCTAssertTrue(LocalSessionDelegate.instancesRespond(to: selector))
    }

    private func stubConfiguration() -> URLSessionConfiguration {
        let config = LocalSession.configuration(requestTimeout: 5)
        config.protocolClasses = [RedirectStubProtocol.self]
        return config
    }
}

private final class StatusBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Int?
    func set(_ value: Int) { lock.lock(); storage = value; lock.unlock() }
    var value: Int? { lock.lock(); defer { lock.unlock() }; return storage }
}
