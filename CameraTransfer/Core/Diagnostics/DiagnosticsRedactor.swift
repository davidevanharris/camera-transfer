import Foundation

// Removes what must never leave the device in a shared diagnostics file: photo file names (only the last
// four characters stay), folder paths, places (coordinates), Wi-Fi names and passwords, card names, album
// names, people, the device's name, photo identifiers, e-mail addresses, serial numbers, IP addresses and
// host names. Pure: the
// export passes every line through `redact` with the names known on this device.

struct RedactionContext: Equatable, Sendable {
    var deviceNames: [String] = []
    var cardNames: [String] = []
    var albumNames: [String] = []
    var wifiNames: [String] = []
    var peopleNames: [String] = []
}

enum DiagnosticsRedactor {
    /// File types whose names are removed (photos, videos, sidecars).
    static let mediaExtensions = [
        "jpg", "jpeg", "heic", "heif", "hif", "png", "tif", "tiff", "gif", "webp", "dng", "raw", "arw", "srf", "sr2",
        "orf", "ori", "cr2", "cr3", "crw", "nef", "nrw", "raf", "rw2", "rwl", "pef", "srw", "x3f", "gpr", "3fr", "iiq",
        "mov", "mp4", "m4v", "avi", "mts", "m2ts", "insv", "insp", "lrv", "lrf", "thm", "xmp", "aae", "wav", "m4a"
    ]

    static func redact(_ text: String, context: RedactionContext = RedactionContext()) -> String {
        var result = text
        // Names known on this device first, before other rules change the text around them.
        result = replaceNames(context.deviceNames, in: result, with: "<device>")
        result = replaceNames(context.wifiNames, in: result, with: "<Wi-Fi>")
        result = replaceNames(context.cardNames, in: result, with: "<card>")
        result = replaceNames(context.albumNames, in: result, with: "<album>")
        result = replaceNames(context.peopleNames, in: result, with: "<person>")
        for rule in rules {
            result = rule.apply(result)
        }
        return result
    }

    /// "DSC01234" → "…1234".
    static func lastFour(_ text: String) -> String {
        "…" + String(text.suffix(4))
    }

    // MARK: Rules

    private struct Rule {
        let regex: NSRegularExpression
        let replace: (NSTextCheckingResult, NSString) -> String

        func apply(_ text: String) -> String {
            let ns = text as NSString
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { return text }
            let output = NSMutableString(string: text)
            for match in matches.reversed() {
                output.replaceCharacters(in: match.range, with: replace(match, ns))
            }
            return output as String
        }
    }

    private static func rule(_ pattern: String, _ replace: @escaping (NSTextCheckingResult, NSString) -> String) -> Rule {
        // The patterns are constants checked by the tests: a failure here is a programming error.
        let regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        return Rule(regex: regex, replace: replace)
    }

    private static func fixed(_ pattern: String, _ replacement: String) -> Rule {
        rule(pattern) { _, _ in replacement }
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int, _ ns: NSString) -> String {
        let range = match.range(at: index)
        return range.location == NSNotFound ? "" : ns.substring(with: range)
    }

    private static let extensionsPattern = mediaExtensions.joined(separator: "|")

    /// Last labels of host names: local and private network names, then common public domains (not ones that
    /// are also file extensions, such as "app" or "mov").
    static let hostSuffixes = [
        "local", "lan", "home", "home\\.arpa", "arpa", "internal", "localdomain", "intranet", "corp", "box",
        "com", "net", "org", "io", "co", "info", "biz", "edu", "gov", "uk", "de", "fr", "nl", "jp", "cn", "au", "ca",
        "eu", "ch", "tv", "xyz", "cloud", "online", "site"
    ].joined(separator: "|")

    private static let rules: [Rule] = [
        // Camera QR codes and anything carrying a password.
        fixed(#"WIFI:[^\n]*"#, "WIFI:<hidden>"),
        rule(#"\b(password|passphrase|passcode|pwd|psk)\b(\s*[:=]\s*|\s+)("[^"\n]*"|\S+)"#) { match, ns in
            group(match, 1, ns) + ": <hidden>"
        },
        // Network addresses: IPv6 first (an IPv4-mapped one ends in a dotted address), then IPv4, with a port.
        fixed(#"(?<![\w:])(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){7}|(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,6})?::(?:[0-9a-f]{1,4}(?::[0-9a-f]{1,4}){0,6})?(?::(?:\d{1,3}\.){3}\d{1,3})?)(?:%[\w.]+)?(?![\w:])"#,
              "<IP address>"),
        fixed(#"(?<![\w.])(?:\d{1,3}\.){3}\d{1,3}(?::\d{1,5})?(?!\w|\.\d)"#, "<IP address>"),
        // Wi-Fi Direct network names (Sony and others: "DIRECT-xxXX:ILCE-7CM2").
        fixed(#"\bDIRECT-[\w\-]+(?::[\w\-]+)?"#, "<Wi-Fi>"),
        // Network, card and album labels written as "label: value".
        rule(#"\b(ssid|bssid|network name|wi-fi name|card label|volume name|volume label|album name|album title|person name|device name)\s*[:=]\s*("[^"\n]*"|“[^”\n]*”|[^,;)\n]+)"#) { match, ns in
            group(match, 1, ns) + ": <hidden>"
        },
        // Places: coordinate pairs, ISO 6709, degrees-minutes-seconds and labelled values.
        fixed(#"[+-]\d{1,2}\.\d+[+-]\d{1,3}\.\d+"#, "<place>"),
        fixed(#"-?\d{1,3}\.\d{3,}\s*[,/ ]\s*-?\d{1,3}\.\d{3,}"#, "<place>"),
        fixed(#"\d{1,3}\s*°\s*\d{1,2}\s*['′]\s*[\d.]+\s*(?:["″])?\s*[NSEW]"#, "<place>"),
        rule(#"\b(latitude|longitude|lat|lon|lng|gps|altitude|coordinates?)\b\s*[:=]?\s*-?\d+(?:\.\d+)?"#) { match, ns in
            group(match, 1, ns) + " <hidden>"
        },
        // Anything in quotes: names the user chose or files ("The file “DSC01234.ARW” couldn’t be opened").
        fixed(#"“[^”\n]{1,120}”"#, "“<name>”"),
        fixed(#"‘[^’\n]{1,120}’"#, "‘<name>’"),
        fixed(#""[^"\n]{1,120}""#, "\"<name>\""),
        // Folder paths (may hold an account, album or trip name; folder names may have spaces): only the last
        // part stays, shortened.
        rule(#"(?<![\w.])(?:/[^\s/:;,"'()\[\]<>][^\n/:;,"'()\[\]<>]*(?=/))+/[^\s/:;,"'()\[\]<>]*"#) { match, ns in
            let path = ns.substring(with: match.range)
            let last = (path as NSString).lastPathComponent
            return "<folder>/" + shortenFileName(last)
        },
        // Photo and video file names.
        rule(#"(?<![\w\-…])([\w\-]+)\.("# + extensionsPattern + #")\b"#) { match, ns in
            lastFour(group(match, 1, ns)) + "." + group(match, 2, ns)
        },
        // Photo library identifiers and other UUIDs.
        rule(#"\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}(?:/L0/\d+)?"#) { match, ns in
            lastFour(ns.substring(with: match.range))
        },
        fixed(#"[\w.+\-]+@[\w\-]+\.[\w.\-]+"#, "<e-mail>"),
        // Host names: labelled ones, local and private network names, and names under common public domains
        // (after e-mail addresses, so those go whole).
        rule(#"\b(host ?name|host|bonjour name|router|gateway)\s*[:=]\s*("[^"\n]*"|[^\s,;)]+)"#) { match, ns in
            group(match, 1, ns) + ": <host>"
        },
        fixed(#"(?<![\w.\-@])(?:[a-z0-9](?:[a-z0-9\-]{0,61}[a-z0-9])?\.)+(?:"# + hostSuffixes + #")(?![\w\-]|\.[a-z0-9])"#,
              "<host>"),
        fixed(#"\b(?:[0-9a-f]{2}:){5}[0-9a-f]{2}\b"#, "<hardware address>"),
        rule(#"\b(serial(?: number)?|serial no\.?)\s*[:=#]?\s*[A-Za-z0-9\-]+"#) { match, ns in
            group(match, 1, ns) + " <hidden>"
        }
    ]

    /// "DSC01234.ARW" → "…1234.ARW"; a folder name → "…" and its last four characters.
    static func shortenFileName(_ name: String) -> String {
        let ns = name as NSString
        let ext = ns.pathExtension
        let stem = ns.deletingPathExtension
        if !ext.isEmpty, mediaExtensions.contains(ext.lowercased()) { return lastFour(stem) + "." + ext }
        return lastFour(name)
    }

    private static func replaceNames(_ names: [String], in text: String, with replacement: String) -> String {
        // Longest first, so "SD card 2" goes before "SD card".
        let usable = Set(names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count >= 2 })
            .sorted { $0.count > $1.count }
        var result = text
        for name in usable {
            let pattern = #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: name) + #"(?![\p{L}\p{N}])"#
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            result = regex.stringByReplacingMatches(in: result, range: NSRange(location: 0, length: (result as NSString).length),
                                                    withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
        }
        return result
    }
}
