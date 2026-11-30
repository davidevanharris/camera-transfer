import Foundation
import CoreGraphics

/// Pure helpers for remote control of OM System / Olympus cameras over the OI.Share HTTP API (unit tested).
/// Sources: Olympus "OPC Communication Protocol" 1.0a, a real E-M `get_commandlist.cgi` dump
/// (ccrome/olympus-omd-remote-control) and the olympuswifi Python library. None of it is confirmed on the OM-3.
enum OlympusRemoteParser {
    /// One entry of `get_camprop.cgi?com=desc&propname=desclist`.
    struct PropertyDescription: Equatable {
        let name: String
        let value: String
        let options: [String]
        let isWritable: Bool
    }

    static let propertyKinds: [(kind: RemoteSettingKind, name: String)] = [
        (.shootingMode, "takemode"),
        (.aperture, "focalvalue"),
        (.shutterSpeed, "shutspeedvalue"),
        (.iso, "isospeedvalue"),
        (.exposureCompensation, "expcomp"),
        (.whiteBalance, "wbvalue"),
        (.driveMode, "drivemode"),
    ]

    /// Parses every `<desc>` block: `<propname>`, `<attribute>get|getset</attribute>`, `<value>`, `<enum>a b c</enum>`.
    static func parseDescList(_ data: Data) -> [PropertyDescription] {
        let text = String(decoding: data, as: UTF8.self)
        var result: [PropertyDescription] = []
        for block in blocks(named: "desc", in: text) {
            guard let name = element("propname", in: block) else { continue }
            let attribute = element("attribute", in: block) ?? "get"
            let value = element("value", in: block) ?? ""
            let options = (element("enum", in: block) ?? "")
                .split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
                .map(String.init)
            result.append(PropertyDescription(name: name, value: value, options: options,
                                              isWritable: attribute.lowercased().contains("set")))
        }
        return result
    }

    static func settings(from descriptions: [PropertyDescription]) -> [RemoteSetting] {
        propertyKinds.compactMap { pair in
            guard let description = descriptions.first(where: { $0.name == pair.name }) else { return nil }
            return RemoteSetting(kind: pair.kind,
                                 value: display(pair.kind, description.value),
                                 options: description.options.map { display(pair.kind, $0) },
                                 isWritable: description.isWritable && !description.options.isEmpty)
        }
    }

    /// Camera value -> display. Shutter values are denominators ("250" -> "1/250") except long exposures,
    /// which carry a literal quote ("2\"" -> "2s"). "1.3" stays a fraction denominator ("1/1.3").
    static func display(_ kind: RemoteSettingKind, _ raw: String) -> String {
        switch kind {
        case .aperture:
            return "F" + raw
        case .shutterSpeed:
            if raw.hasSuffix("\"") { return String(raw.dropLast()) + "s" }
            if Double(raw) != nil { return "1/" + raw }
            return raw
        case .iso:
            return Double(raw) != nil ? "ISO " + raw : raw
        default:
            return raw
        }
    }

    /// Display -> camera value (inverse of `display`).
    static func raw(_ kind: RemoteSettingKind, _ shown: String) -> String {
        switch kind {
        case .aperture where shown.hasPrefix("F"):
            return String(shown.dropFirst())
        case .shutterSpeed:
            if shown.hasPrefix("1/") { return String(shown.dropFirst(2)) }
            if shown.hasSuffix("s") { return String(shown.dropLast()) + "\"" }
            return shown
        case .iso where shown.hasPrefix("ISO "):
            return String(shown.dropFirst(4))
        default:
            return shown
        }
    }

    static func setBody(_ value: String) -> Data {
        Data("<?xml version=\"1.0\"?>\r\n<set>\r\n<value>\(value)</value>\r\n</set>\r\n".utf8)
    }

    /// Live-view point "XXXXxYYYY" in live-view pixels (inferred from examples that fit 320x240 / 640x480).
    static func point(for normalized: CGPoint, liveViewSize: CGSize) -> String {
        let x = Int((min(max(normalized.x, 0), 1) * (liveViewSize.width - 1)).rounded())
        let y = Int((min(max(normalized.y, 0), 1) * (liveViewSize.height - 1)).rounded())
        return String(format: "%04dx%04d", x, y)
    }

    /// Names of the CGIs listed by `get_commandlist.cgi` (for logging what the body supports).
    static func commandNames(_ data: Data) -> [String] {
        let text = String(decoding: data, as: UTF8.self)
        return blocks(named: "cgi", in: text, openTagPrefix: "<cgi name=\"").compactMap { block in
            block.split(separator: "\"").first.map(String.init)
        }
    }

    // MARK: Tiny XML helpers (the camera's XML is flat and predictable)

    static func element(_ name: String, in text: String) -> String? {
        guard let open = text.range(of: "<\(name)>"),
              let close = text.range(of: "</\(name)>", range: open.upperBound..<text.endIndex) else { return nil }
        return text[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func blocks(named name: String, in text: String, openTagPrefix: String? = nil) -> [String] {
        let openTag = openTagPrefix ?? "<\(name)>"
        var result: [String] = []
        var searchRange = text.startIndex..<text.endIndex
        while let open = text.range(of: openTag, range: searchRange) {
            let rest = open.upperBound..<text.endIndex
            let close = text.range(of: "</\(name)>", range: rest)
            let end = close?.lowerBound ?? text.endIndex
            result.append(String(text[open.upperBound..<end]))
            searchRange = (close?.upperBound ?? text.endIndex)..<text.endIndex
            if close == nil { break }
        }
        return result
    }
}

/// Reassembles JPEG frames from the camera's RTP live-view packets.
/// RTP: version 2, payload type 96. X (extension) is set on the first packet of a frame, M (marker) on the last;
/// the sequence number increases per packet. Source: OPC spec and olympuswifi `lvreceiver.py`.
struct OlympusRTPAssembler {
    private var current = Data()
    private var expectedSequence: UInt16?
    private var collecting = false

    /// Feeds one UDP datagram; returns a complete JPEG when this packet ends a frame.
    mutating func append(packet: Data) -> Data? {
        let bytes = [UInt8](packet)
        guard bytes.count >= 12, bytes[0] >> 6 == 2 else { return nil }
        let hasExtension = (bytes[0] & 0x10) != 0
        let isLast = (bytes[1] & 0x80) != 0
        let sequence = UInt16(bytes[2]) << 8 | UInt16(bytes[3])
        var payloadStart = 12
        if hasExtension {
            guard bytes.count >= 16 else { return nil }
            let words = Int(UInt16(bytes[14]) << 8 | UInt16(bytes[15]))
            payloadStart = 16 + 4 * words
            guard payloadStart <= bytes.count else { return nil }
            // A packet with the extension header starts a new frame.
            current = Data()
            collecting = true
        } else if let expected = expectedSequence, sequence != expected {
            // Lost a packet: throw this frame away and wait for the next start.
            collecting = false
            current = Data()
        }
        expectedSequence = sequence &+ 1
        guard collecting else { return nil }
        current.append(contentsOf: bytes[payloadStart...])
        guard isLast else { return nil }
        collecting = false
        let frame = current
        current = Data()
        let frameBytes = [UInt8](frame)
        guard frameBytes.count > 4, frameBytes[0] == 0xFF, frameBytes[1] == 0xD8,
              frameBytes[frameBytes.count - 2] == 0xFF, frameBytes[frameBytes.count - 1] == 0xD9 else { return nil }
        return frame
    }
}
