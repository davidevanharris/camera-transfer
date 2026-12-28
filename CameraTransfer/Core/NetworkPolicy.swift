import Foundation
import Network

/// The app's offline guarantee. Every outgoing connection must pass `NetworkPolicy.validate` first:
/// only IP literals in loopback (127/8, ::1), link-local (169.254/16, fe80::/10) and private
/// (10/8, 172.16/12, 192.168/16) ranges are allowed. Host names are refused outright (no DNS lookup
/// ever happens for them), as is every public address. A refusal throws before any packet is sent and
/// is written to the network log. Inbound peers (the FTP server) are checked with `isAllowedPeer`.
///
/// Stable API for other features:
/// - `NetworkPolicy.validate(host:)` / `validate(url:)` before connecting anywhere;
/// - `NetworkPolicy.isAllowedPeer(_:)` for accepted inbound connections;
/// - `LocalSession.make(...)` instead of creating `URLSession`s directly;
/// - `LocalSession.localParameters(_:)` to restrict `NWParameters` to non-cellular interfaces.
enum NetworkPolicy {
    enum Violation: LocalizedError, Equatable {
        case notAnIPAddress(String)
        case publicAddress(String)
        case missingHost
        case unsupportedScheme(String)

        var errorDescription: String? {
            switch self {
            case .notAnIPAddress(let host):
                return "Blocked: \"\(host)\" is a name, not a local IP address. This app only connects to cameras on the local network by IP address."
            case .publicAddress(let host):
                return "Blocked: \(host) is not a local network address. This app never connects to the internet."
            case .missingHost:
                return "Blocked: the address has no host."
            case .unsupportedScheme(let scheme):
                return "Blocked: \(scheme) connections are not used by this app."
            }
        }
    }

    /// Throws unless `host` is an allowed IP literal. Logs every refusal.
    static func validate(host rawHost: String) throws {
        if let violation = check(host: rawHost) {
            NetworkPolicyLog.shared.append("Refused connection to \(rawHost): \(violation.localizedDescription)")
            throw violation
        }
    }

    static func validate(url: URL) throws {
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https" else {
            let violation = Violation.unsupportedScheme(scheme.isEmpty ? "unknown" : scheme)
            NetworkPolicyLog.shared.append("Refused \(url.absoluteString): \(violation.localizedDescription)")
            throw violation
        }
        guard let host = url.host, !host.isEmpty else {
            NetworkPolicyLog.shared.append("Refused \(url.absoluteString): no host")
            throw Violation.missingHost
        }
        try validate(host: host)
    }

    /// Pure check; nil when allowed.
    static func check(host rawHost: String) -> Violation? {
        var host = rawHost.trimmingCharacters(in: .whitespaces)
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        // Drop an IPv6 scope ("fe80::1%en0"). Only IPv6 has one: "10.0.0.1%x" is a name, never an
        // IPv4 address, and looking it up would leave the local network.
        if let percent = host.firstIndex(of: "%"), host[..<percent].contains(":") {
            host = String(host[..<percent])
        }
        guard !host.isEmpty else { return .missingHost }
        if let v4 = parseIPv4(host) {
            return isAllowed(ipv4: v4) ? nil : .publicAddress(rawHost)
        }
        if let v6 = IPv6Address(host) {
            return isAllowed(ipv6: [UInt8](v6.rawValue)) ? nil : .publicAddress(rawHost)
        }
        return .notAnIPAddress(rawHost)
    }

    /// Strict dotted-quad parser (no shorthand forms like "10.1" or octal).
    static func parseIPv4(_ text: String) -> [UInt8]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var bytes: [UInt8] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 3, part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = UInt8(part) else { return nil }
            if part.count > 1 && part.hasPrefix("0") { return nil }
            bytes.append(value)
        }
        return bytes
    }

    static func isAllowed(ipv4 bytes: [UInt8]) -> Bool {
        guard bytes.count == 4 else { return false }
        switch (bytes[0], bytes[1]) {
        case (127, _): return true                    // loopback
        case (10, _): return true                     // 10/8
        case (172, 16...31): return true              // 172.16/12
        case (192, 168): return true                  // 192.168/16
        case (169, 254): return true                  // link-local
        default: return false
        }
    }

    static func isAllowed(ipv6 bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else { return false }
        if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return true }       // ::1
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return true }                 // fe80::/10
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
            return isAllowed(ipv4: Array(bytes[12..<16]))                                // ::ffff:a.b.c.d
        }
        return false
    }

    /// For inbound connections (FTP server): only peers on loopback, link-local or private addresses.
    static func isAllowedPeer(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        switch host {
        case .ipv4(let address):
            return isAllowed(ipv4: [UInt8](address.rawValue))
        case .ipv6(let address):
            return isAllowed(ipv6: [UInt8](address.rawValue))
        case .name(let name, _):
            return check(host: name) == nil
        @unknown default:
            return false
        }
    }
}

/// Refused connection attempts, shown in Settings > Privacy and in debug logs.
final class NetworkPolicyLog: @unchecked Sendable {
    static let shared = NetworkPolicyLog()
    private let lock = NSLock()
    private var storage: [String] = []

    func append(_ line: String) {
        lock.lock()
        storage.append(ISO8601DateFormatter().string(from: Date()) + "  " + line)
        if storage.count > 200 { storage.removeFirst(storage.count - 200) }
        lock.unlock()
    }

    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

/// The only place the app creates `URLSession`s: ephemeral, no cookies, caches or credential storage,
/// never over cellular, never waiting for connectivity.
enum LocalSession {
    static func configuration(requestTimeout: TimeInterval = 60, headers: [String: String] = [:]) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = 60 * 60 * 4
        config.waitsForConnectivity = false
        config.allowsCellularAccess = false
        // Camera Wi-Fi networks are neither expensive nor constrained; never use an expensive path.
        config.allowsExpensiveNetworkAccess = false
        config.allowsConstrainedNetworkAccess = true
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.httpMaximumConnectionsPerHost = 2
        if !headers.isEmpty {
            config.httpAdditionalHeaders = headers
        }
        return config
    }

    /// Every session gets a `LocalSessionDelegate` (a plain one when the caller has no delegate of its
    /// own), so no session ever follows a redirect away from the camera: the offline gate checked only
    /// the first URL, and a router or captive portal at a camera's address can answer with a redirect
    /// to the internet.
    static func make(configuration: URLSessionConfiguration = configuration(),
                     delegate: LocalSessionDelegate? = nil,
                     delegateQueue: OperationQueue? = nil) -> URLSession {
        URLSession(configuration: configuration, delegate: delegate ?? LocalSessionDelegate(), delegateQueue: delegateQueue)
    }

    /// Whether a session may follow a redirect from `original` to `target`: only to the same scheme,
    /// IP-literal host and port, and only when that host passes `NetworkPolicy.check` (a host name, a
    /// public address or any other place is refused, so no DNS lookup can follow from a redirect).
    static func allowsRedirect(from original: URL?, to target: URL?) -> Bool {
        guard let original, let target,
              let scheme = target.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = target.host, !host.isEmpty,
              NetworkPolicy.check(host: host) == nil else { return false }
        return original.scheme?.lowercased() == scheme
            && original.host?.lowercased() == host.lowercased()
            && original.port == target.port
            && target.user == nil && target.password == nil
    }

    /// Validates `request`'s URL with `NetworkPolicy` (throws before anything is sent).
    static func checked(_ request: URLRequest) throws -> URLRequest {
        guard let url = request.url else { throw NetworkPolicy.Violation.missingHost }
        try NetworkPolicy.validate(url: url)
        return request
    }

    /// Restricts Network.framework parameters to non-cellular interfaces.
    static func localParameters(_ parameters: NWParameters) -> NWParameters {
        parameters.prohibitedInterfaceTypes = [.cellular]
        return parameters
    }
}

/// The base of every URLSession delegate in the app (`LocalSession.make` accepts only this type).
/// It refuses every redirect that `LocalSession.allowsRedirect` does not allow: the task then ends
/// with the redirect response itself (a 3xx status the callers treat as an error), and nothing is
/// sent to the redirect's target. Each refusal is written to the network log.
///
/// It conforms only to `URLSessionDelegate` and exposes the redirect method by its Objective-C name,
/// so subclasses that declare `URLSessionDataDelegate` / `URLSessionDownloadDelegate` themselves keep
/// their own task-delegate methods visible to URLSession (an inherited conformance would hide them).
class LocalSessionDelegate: NSObject, URLSessionDelegate {
    @objc(URLSession:task:willPerformHTTPRedirection:newRequest:completionHandler:)
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        let original = task.originalRequest?.url ?? response.url
        if LocalSession.allowsRedirect(from: original, to: request.url) {
            completionHandler(request)
            return
        }
        NetworkPolicyLog.shared.append("Refused redirect from \(original?.absoluteString ?? "?") to \(request.url?.absoluteString ?? "?"): this app only talks to the camera it connected to.")
        completionHandler(nil)
    }
}
