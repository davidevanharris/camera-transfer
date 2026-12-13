import Foundation

// Minimal DER reader for the parts of X.509 certificates and RFC 3161 time-stamp tokens that the
// provenance summary shows: subject, issuer, validity, the public key, and the time-stamp's genTime.
// Reading these fields says nothing about whether they are true; see C2PAValidation for what is checked.

struct DERNode: Equatable, Sendable {
    var tag: UInt8
    /// Whole TLV, in the parsed buffer.
    var range: Range<Int>
    /// Contents (V), in the parsed buffer.
    var contentRange: Range<Int>

    var isConstructed: Bool { tag & 0x20 != 0 }
}

enum DERError: Error, Equatable {
    case truncated
    case unsupported(String)
    case tooDeep
}

enum ProvenanceDER {
    static let sequence: UInt8 = 0x30
    static let setTag: UInt8 = 0x31
    static let oid: UInt8 = 0x06
    static let integer: UInt8 = 0x02
    static let bitString: UInt8 = 0x03
    static let octetString: UInt8 = 0x04
    static let utcTime: UInt8 = 0x17
    static let generalizedTime: UInt8 = 0x18

    /// The TLVs that fill `range` (or the whole buffer).
    static func children(of bytes: [UInt8], in range: Range<Int>? = nil) throws -> [DERNode] {
        let range = range ?? 0..<bytes.count
        var nodes: [DERNode] = []
        var offset = range.lowerBound
        while offset < range.upperBound {
            let node = try node(in: bytes, at: offset, limit: range.upperBound)
            nodes.append(node)
            offset = node.range.upperBound
        }
        return nodes
    }

    static func children(of bytes: [UInt8], node: DERNode) throws -> [DERNode] {
        try children(of: bytes, in: node.contentRange)
    }

    static func node(in bytes: [UInt8], at offset: Int, limit: Int) throws -> DERNode {
        guard offset + 2 <= limit, limit <= bytes.count else { throw DERError.truncated }
        let tag = bytes[offset]
        guard tag & 0x1F != 0x1F else { throw DERError.unsupported("multi-byte tag") }
        var position = offset + 1
        let first = bytes[position]
        position += 1
        var length = 0
        if first & 0x80 == 0 {
            length = Int(first)
        } else {
            let count = Int(first & 0x7F)
            guard count > 0 else { throw DERError.unsupported("indefinite length") }
            guard count <= 4, position + count <= limit else { throw DERError.truncated }
            for _ in 0..<count {
                length = (length << 8) | Int(bytes[position])
                position += 1
            }
        }
        guard length >= 0, position + length <= limit else { throw DERError.truncated }
        return DERNode(tag: tag, range: offset..<(position + length), contentRange: position..<(position + length))
    }

    /// Dotted OID text ("2.5.4.3").
    static func oidString(_ bytes: [UInt8], _ node: DERNode) -> String {
        let content = Array(bytes[node.contentRange])
        guard let first = content.first else { return "" }
        var parts = [first < 80 ? Int(first) / 40 : 2, first < 80 ? Int(first) % 40 : Int(first) - 80]
        var value = 0
        for byte in content.dropFirst() {
            value = (value << 7) | Int(byte & 0x7F)
            if byte & 0x80 == 0 {
                parts.append(value)
                value = 0
            }
        }
        return parts.map(String.init).joined(separator: ".")
    }

    static func string(_ bytes: [UInt8], _ node: DERNode) -> String? {
        let content = Array(bytes[node.contentRange])
        switch node.tag {
        case 0x0C, 0x13, 0x16, 0x14, 0x1A:  // UTF8String, PrintableString, IA5String, T61String, VisibleString
            return String(bytes: content, encoding: .utf8) ?? String(bytes: content, encoding: .isoLatin1)
        case 0x1E:  // BMPString (UTF-16BE)
            return String(bytes: content, encoding: .utf16BigEndian)
        default:
            return nil
        }
    }

    /// UTCTime ("YYMMDDHHMMSSZ") or GeneralizedTime ("YYYYMMDDHHMMSS[.fff]Z").
    static func time(_ bytes: [UInt8], _ node: DERNode) -> Date? {
        guard let text = String(bytes: Array(bytes[node.contentRange]), encoding: .ascii) else { return nil }
        return parseTime(text, generalized: node.tag == generalizedTime)
    }

    static func parseTime(_ text: String, generalized: Bool) -> Date? {
        var digits = text
        guard digits.hasSuffix("Z") else { return nil }
        digits.removeLast()
        if let dot = digits.firstIndex(of: ".") {
            digits = String(digits[..<dot])
        }
        let expected = generalized ? 14 : 12
        guard digits.count == expected, digits.allSatisfy(\.isNumber) else { return nil }
        let numbers = Array(digits)
        func value(_ start: Int, _ length: Int) -> Int {
            Int(String(numbers[start..<(start + length)])) ?? 0
        }
        var components = DateComponents()
        var index = 0
        if generalized {
            components.year = value(0, 4)
            index = 4
        } else {
            let year = value(0, 2)
            components.year = year < 50 ? 2000 + year : 1900 + year
            index = 2
        }
        components.month = value(index, 2)
        components.day = value(index + 2, 2)
        components.hour = value(index + 4, 2)
        components.minute = value(index + 6, 2)
        components.second = value(index + 8, 2)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: components)
    }
}

struct ProvenanceNameAttribute: Equatable, Sendable {
    var oid: String
    var value: String
}

/// A distinguished name as written in a certificate.
struct ProvenanceDistinguishedName: Equatable, Sendable {
    /// In certificate order.
    var attributes: [ProvenanceNameAttribute]

    func first(_ oid: String) -> String? { attributes.first { $0.oid == oid }?.value }

    var commonName: String? { first("2.5.4.3") }
    var organization: String? { first("2.5.4.10") }
    var organizationalUnit: String? { first("2.5.4.11") }
    var country: String? { first("2.5.4.6") }

    /// "Common Name, Organization" (what a person recognises), falling back to anything present.
    var displayName: String {
        let parts = [commonName, organization].compactMap { $0 }
        if !parts.isEmpty { return parts.joined(separator: ", ") }
        return attributes.map(\.value).joined(separator: ", ")
    }
}

/// The fields of an X.509 certificate the summary shows. Parsed only; nothing here is trusted.
struct ProvenanceCertificate: Equatable, Sendable {
    var der: Data
    var subject: ProvenanceDistinguishedName
    var issuer: ProvenanceDistinguishedName
    var notBefore: Date?
    var notAfter: Date?
    var serialHex: String
    /// SubjectPublicKeyInfo DER (algorithm + key).
    var subjectPublicKeyInfo: Data
    /// The SPKI algorithm OID (1.2.840.10045.2.1 EC, 1.2.840.113549.1.1.1 RSA, 1.3.101.112 Ed25519,
    /// 1.2.840.113549.1.1.10 RSASSA-PSS).
    var publicKeyAlgorithm: String
    /// The raw key bits (BIT STRING contents without the unused-bits byte).
    var publicKeyBits: Data

    static func parse(_ data: Data) throws -> ProvenanceCertificate {
        let bytes = [UInt8](data)
        let top = try ProvenanceDER.children(of: bytes)
        guard let certificate = top.first, certificate.tag == ProvenanceDER.sequence else { throw DERError.unsupported("not a certificate") }
        let parts = try ProvenanceDER.children(of: bytes, node: certificate)
        guard let tbs = parts.first, tbs.tag == ProvenanceDER.sequence else { throw DERError.unsupported("no TBSCertificate") }
        var fields = try ProvenanceDER.children(of: bytes, node: tbs)
        if let first = fields.first, first.tag == 0xA0 {  // [0] version
            fields.removeFirst()
        }
        // serial, signature, issuer, validity, subject, subjectPublicKeyInfo
        guard fields.count >= 6, fields[0].tag == ProvenanceDER.integer, fields[2].tag == ProvenanceDER.sequence,
              fields[3].tag == ProvenanceDER.sequence, fields[4].tag == ProvenanceDER.sequence,
              fields[5].tag == ProvenanceDER.sequence else {
            throw DERError.unsupported("unexpected TBSCertificate layout")
        }
        let serial = bytes[fields[0].contentRange].map { String(format: "%02x", $0) }.joined()
        let validity = try ProvenanceDER.children(of: bytes, node: fields[3])
        let spki = fields[5]
        let spkiParts = try ProvenanceDER.children(of: bytes, node: spki)
        var algorithm = ""
        var keyBits = Data()
        if spkiParts.count >= 2 {
            if let algorithmID = try ProvenanceDER.children(of: bytes, node: spkiParts[0]).first, algorithmID.tag == ProvenanceDER.oid {
                algorithm = ProvenanceDER.oidString(bytes, algorithmID)
            }
            if spkiParts[1].tag == ProvenanceDER.bitString, spkiParts[1].contentRange.count >= 1 {
                keyBits = Data(bytes[(spkiParts[1].contentRange.lowerBound + 1)..<spkiParts[1].contentRange.upperBound])
            }
        }
        return ProvenanceCertificate(
            der: Data(bytes[certificate.range]),
            subject: try name(bytes, fields[4]),
            issuer: try name(bytes, fields[2]),
            notBefore: validity.count > 0 ? ProvenanceDER.time(bytes, validity[0]) : nil,
            notAfter: validity.count > 1 ? ProvenanceDER.time(bytes, validity[1]) : nil,
            serialHex: serial,
            subjectPublicKeyInfo: Data(bytes[spki.range]),
            publicKeyAlgorithm: algorithm,
            publicKeyBits: keyBits)
    }

    private static func name(_ bytes: [UInt8], _ node: DERNode) throws -> ProvenanceDistinguishedName {
        var attributes: [ProvenanceNameAttribute] = []
        for rdn in try ProvenanceDER.children(of: bytes, node: node) where rdn.tag == ProvenanceDER.setTag {
            for pair in try ProvenanceDER.children(of: bytes, node: rdn) where pair.tag == ProvenanceDER.sequence {
                let items = try ProvenanceDER.children(of: bytes, node: pair)
                guard items.count >= 2, items[0].tag == ProvenanceDER.oid else { continue }
                if let value = ProvenanceDER.string(bytes, items[1]) {
                    attributes.append(ProvenanceNameAttribute(oid: ProvenanceDER.oidString(bytes, items[0]), value: value))
                }
            }
        }
        return ProvenanceDistinguishedName(attributes: attributes)
    }
}

/// RFC 3161 time-stamp tokens (CMS SignedData holding a TSTInfo).
enum ProvenanceTimeStamp {
    static let tstInfoOID = "1.2.840.113549.1.9.16.1.4"

    /// The genTime the token states. The token's own signature and its authority are not checked.
    static func statedTime(_ token: Data) -> Date? {
        let bytes = [UInt8](token)
        guard let nodes = try? ProvenanceDER.children(of: bytes) else { return nil }
        for node in nodes {
            if let date = search(bytes, node, depth: 0) { return date }
        }
        return nil
    }

    private static func search(_ bytes: [UInt8], _ node: DERNode, depth: Int) -> Date? {
        guard depth < 12, node.isConstructed, let children = try? ProvenanceDER.children(of: bytes, node: node) else { return nil }
        // EncapsulatedContentInfo ::= SEQUENCE { eContentType OID, eContent [0] EXPLICIT OCTET STRING }
        if node.tag == ProvenanceDER.sequence, children.count >= 2, children[0].tag == ProvenanceDER.oid,
           ProvenanceDER.oidString(bytes, children[0]) == tstInfoOID, children[1].tag == 0xA0,
           let octets = try? ProvenanceDER.children(of: bytes, node: children[1]).first,
           octets.tag == ProvenanceDER.octetString,
           let tstInfo = try? ProvenanceDER.children(of: bytes, in: octets.contentRange).first,
           tstInfo.tag == ProvenanceDER.sequence,
           let fields = try? ProvenanceDER.children(of: bytes, node: tstInfo) {
            // TSTInfo ::= SEQUENCE { version, policy, messageImprint, serialNumber, genTime, ... }
            if let generalized = fields.first(where: { $0.tag == ProvenanceDER.generalizedTime }) {
                return ProvenanceDER.time(bytes, generalized)
            }
            return nil
        }
        for child in children {
            if let date = search(bytes, child, depth: depth + 1) { return date }
        }
        return nil
    }
}
