import Foundation

/// Which cited-source addresses the guides may offer as a link. A link only hands the address to Safari
/// when the user taps it; the app itself never fetches anything. Anything that fails this rule is shown as
/// plain text.
enum CameraGuideLink {
    /// The address to open in Safari, or nil when the source must stay plain text: the scheme must be
    /// https, there must be a host, and there must be no user name or password. Text with spaces or
    /// control characters is refused rather than repaired.
    static func openableURL(_ text: String?) -> URL? {
        guard let text, !text.isEmpty,
              text.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let components = URLComponents(string: text),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              let url = components.url else { return nil }
        return url
    }
}
