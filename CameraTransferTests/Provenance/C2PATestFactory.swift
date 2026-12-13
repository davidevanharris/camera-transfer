import CryptoKit
import Foundation
@testable import CameraTransfer

/// Builds synthetic, signed C2PA files in code: JUMBF boxes, CBOR claims and assertions, a COSE_Sign1
/// signature made with a throwaway P-256 key, a self-signed X.509 certificate and a fake RFC 3161
/// token. All names are made up; no real images, devices or people.
enum C2PATestFactory {
    // MARK: Bytes

    static func be16(_ value: Int) -> [UInt8] { [UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)] }
    static func be32(_ value: Int) -> [UInt8] { (0..<4).reversed().map { UInt8(value >> ($0 * 8) & 0xFF) } }
    static func ascii(_ text: String) -> [UInt8] { Array(text.utf8) }

    // MARK: DER

    static func tlv(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] {
        let count = content.count
        if count < 0x80 { return [tag, UInt8(count)] + content }
        if count < 0x100 { return [tag, 0x81, UInt8(count)] + content }
        return [tag, 0x82, UInt8(count >> 8), UInt8(count & 0xFF)] + content
    }

    static func seq(_ parts: [UInt8]...) -> [UInt8] { tlv(0x30, parts.flatMap { $0 }) }

    static func oid(_ dotted: String) -> [UInt8] {
        let arcs = dotted.split(separator: ".").compactMap { Int($0) }
        var content: [UInt8] = [UInt8(arcs[0] * 40 + arcs[1])]
        for arc in arcs.dropFirst(2) {
            var chunk: [UInt8] = [UInt8(arc & 0x7F)]
            var rest = arc >> 7
            while rest > 0 {
                chunk.insert(UInt8(rest & 0x7F) | 0x80, at: 0)
                rest >>= 7
            }
            content += chunk
        }
        return tlv(0x06, content)
    }

    static func name(commonName: String, organization: String) -> [UInt8] {
        seq(tlv(0x31, seq(oid("2.5.4.3"), tlv(0x0C, ascii(commonName)))),
            tlv(0x31, seq(oid("2.5.4.10"), tlv(0x0C, ascii(organization)))))
    }

    /// A self-signed certificate for `key` (ecdsa-with-SHA256).
    static func certificate(for key: P256.Signing.PrivateKey,
                            commonName: String = "Example Test Signer",
                            organization: String = "Example Test Org",
                            issuerName: String = "Example Test CA") -> Data {
        let algorithm = seq(oid("1.2.840.10045.4.3.2"))
        let validity = seq(tlv(0x17, ascii("260101000000Z")), tlv(0x17, ascii("361231235959Z")))
        let tbs = seq(tlv(0xA0, tlv(0x02, [0x02])),
                      tlv(0x02, [0x01, 0x23]),
                      algorithm,
                      name(commonName: issuerName, organization: organization),
                      validity,
                      name(commonName: commonName, organization: organization),
                      [UInt8](key.publicKey.derRepresentation))
        let signature = (try? key.signature(for: Data(tbs)).derRepresentation) ?? Data()
        return Data(seq(tbs, algorithm, tlv(0x03, [0x00] + [UInt8](signature))))
    }

    /// A CMS-shaped token holding a TSTInfo with `genTime` (no real signature).
    static func timeStampToken(genTime: String) -> Data {
        let tstInfo = seq(tlv(0x02, [0x01]),
                          oid("1.2.3.4"),
                          seq(seq(oid("2.16.840.1.101.3.4.2.1")), tlv(0x04, [UInt8](repeating: 0, count: 32))),
                          tlv(0x02, [0x05]),
                          tlv(0x18, ascii(genTime)))
        let encapsulated = seq(oid("1.2.840.113549.1.9.16.1.4"), tlv(0xA0, tlv(0x04, tstInfo)))
        let signedData = seq(tlv(0x02, [0x03]), tlv(0x31, []), encapsulated)
        return Data(seq(oid("1.2.840.113549.1.7.2"), tlv(0xA0, signedData)))
    }

    // MARK: JUMBF

    static func box(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        be32(8 + payload.count) + ascii(type) + payload
    }

    static func uuid(_ code: String) -> [UInt8] {
        ascii(code) + [0x00, 0x11, 0x00, 0x10, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71]
    }

    static func superBox(_ code: String, label: String, _ children: [[UInt8]]) -> [UInt8] {
        let description = box("jumd", uuid(code) + [0x03] + ascii(label) + [0x00])
        return box("jumb", description + children.flatMap { $0 })
    }

    static func cborAssertion(_ label: String, _ value: CBORValue) -> [UInt8] {
        superBox("cbor", label: label, [box("cbor", [UInt8](CBOREncoder.encode(value)))])
    }

    static func cmap(_ pairs: [(String, CBORValue)]) -> CBORValue {
        .map(pairs.map { CBORPair(key: .text($0.0), value: $0.1) })
    }

    static let iptc = "http://cv.iptc.org/newscodes/digitalsourcetype/"

    static func action(_ name: String, agent: String? = nil, source: String? = nil) -> CBORValue {
        var pairs: [(String, CBORValue)] = [("action", .text(name))]
        if let agent { pairs.append(("softwareAgent", cmap([("name", .text(agent))]))) }
        if let source { pairs.append(("digitalSourceType", .text(iptc + source))) }
        return cmap(pairs)
    }

    // MARK: Manifests

    struct ManifestSpec {
        var label = "urn:c2pa:00000000-0000-4000-8000-000000000001"
        var generatorName = "Example Camera X1"
        var generatorVersion = "1.0"
        var actions: [CBORValue] = [action("c2pa.created", source: "digitalCapture")]
        var ingredients: [CBORValue] = []
        var genTime: String? = "20261201103000Z"
        var corruptSignature = false
        /// Sign with this key but put the other key's certificate in the manifest.
        var mismatchedCertificate = false
    }

    struct DataHashSpec {
        var exclusion: (start: Int, length: Int)?
        var hash: Data
    }

    /// A signing key with its certificates, made once so every rebuild has the same length.
    struct Signer {
        var key = P256.Signing.PrivateKey()
        var certificate: Data
        /// A certificate for a different key.
        var otherCertificate: Data

        init() {
            certificate = C2PATestFactory.certificate(for: key)
            otherCertificate = C2PATestFactory.certificate(for: P256.Signing.PrivateKey())
        }
    }

    static func manifest(_ spec: ManifestSpec, signer: Signer, dataHash: DataHashSpec?) -> [UInt8] {
        let key = signer.key
        var assertions: [(label: String, bytes: [UInt8])] = []
        assertions.append(("c2pa.actions.v2", cborAssertion("c2pa.actions.v2", cmap([("actions", .array(spec.actions))]))))
        for (index, ingredient) in spec.ingredients.enumerated() {
            let label = index == 0 ? "c2pa.ingredient.v3" : "c2pa.ingredient.v3__\(index)"
            assertions.append((label, cborAssertion(label, ingredient)))
        }
        if let dataHash {
            var exclusions: [CBORValue] = []
            if let exclusion = dataHash.exclusion {
                exclusions.append(cmap([("start", .integer(Int64(exclusion.start))), ("length", .integer(Int64(exclusion.length)))]))
            }
            let value = cmap([("exclusions", .array(exclusions)), ("name", .text("jumbf manifest")), ("alg", .text("sha256")),
                             ("hash", .bytes(dataHash.hash)), ("pad", .bytes(Data()))])
            assertions.append(("c2pa.hash.data", cborAssertion("c2pa.hash.data", value)))
        }
        let assertionStore = superBox("c2as", label: "c2pa.assertions", assertions.map { $0.bytes })
        let references: [CBORValue] = assertions.map { item in
            cmap([("url", .text("self#jumbf=c2pa.assertions/\(item.label)")),
                 ("hash", .bytes(Data(SHA256.hash(data: Data(item.bytes.dropFirst(8))))))])
        }
        let claim = cmap([("instanceID", .text("xmp:iid:00000000-0000-4000-8000-0000000000aa")),
                         ("claim_generator_info", cmap([("name", .text(spec.generatorName)), ("version", .text(spec.generatorVersion))])),
                         ("signature", .text("self#jumbf=c2pa.signature")),
                         ("created_assertions", .array(references)),
                         ("alg", .text("sha256"))])
        let claimBytes = CBOREncoder.encode(claim)
        let claimBox = superBox("c2cl", label: "c2pa.claim.v2", [box("cbor", [UInt8](claimBytes))])

        let certificateDER = spec.mismatchedCertificate ? signer.otherCertificate : signer.certificate
        let protected = CBOREncoder.encode(.map([CBORPair(key: .integer(1), value: .integer(-7)),
                                                 CBORPair(key: .integer(33), value: .array([.bytes(certificateDER)]))]))
        let toBeSigned = CBOREncoder.encode(.array([.text("Signature1"), .bytes(protected), .bytes(Data()), .bytes(claimBytes)]))
        var signature = [UInt8]((try? key.signature(for: toBeSigned).rawRepresentation) ?? Data(count: 64))
        if spec.corruptSignature { signature[signature.count - 1] ^= 0x01 }
        var unprotected: [CBORPair] = []
        if let genTime = spec.genTime {
            unprotected.append(CBORPair(key: .text("sigTst2"),
                                        value: cmap([("tstTokens", .array([cmap([("val", .bytes(timeStampToken(genTime: genTime)))])]))])))
        }
        let cose = CBORValue.tagged(18, .array([.bytes(protected), .map(unprotected), .null, .bytes(Data(signature))]))
        let signatureBox = superBox("c2cs", label: "c2pa.signature", [box("cbor", [UInt8](CBOREncoder.encode(cose)))])
        return superBox("c2ma", label: spec.label, [assertionStore, claimBox, signatureBox])
    }

    /// A store; only the last (active) manifest gets the data hash.
    static func store(_ specs: [ManifestSpec], signer: Signer = Signer(), dataHash: DataHashSpec?) -> [UInt8] {
        var manifests: [[UInt8]] = []
        for (index, spec) in specs.enumerated() {
            manifests.append(manifest(spec, signer: signer, dataHash: index == specs.count - 1 ? dataHash : nil))
        }
        return superBox("c2pa", label: "c2pa", manifests)
    }

    // MARK: Containers

    static let jpegPrefix: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10] + ascii("JFIF") + [0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00]
    /// A start-of-scan header, some "entropy-coded" bytes and end of image. Never decoded.
    static let jpegSuffix: [UInt8] = [0xFF, 0xDA, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3F, 0x00]
        + (0..<512).map { UInt8(($0 * 37 + 11) % 251) } + [0xFF, 0xD9]

    static func app11Segments(_ store: [UInt8], payloadPerSegment: Int = 65_000, instance: Int = 0x0211) -> [UInt8] {
        var out: [UInt8] = []
        var offset = 0
        var sequence = 1
        while offset < store.count {
            var body: [UInt8] = [0x4A, 0x50] + be16(instance) + be32(sequence)
            if sequence > 1 { body += Array(store[0..<8]) }
            let take = min(payloadPerSegment, store.count - offset)
            body += Array(store[offset..<(offset + take)])
            out += [0xFF, 0xEB] + be16(body.count + 2) + body
            offset += take
            sequence += 1
        }
        return out
    }

    static let pngPrefix: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        + be32(13) + ascii("IHDR") + [0, 0, 0, 1, 0, 0, 0, 1, 8, 0, 0, 0, 0] + [0, 0, 0, 0]
    static let pngSuffix: [UInt8] = be32(4) + ascii("IDAT") + [1, 2, 3, 4] + [0, 0, 0, 0] + be32(0) + ascii("IEND") + [0xAE, 0x42, 0x60, 0x82]

    static func pngChunk(_ store: [UInt8]) -> [UInt8] {
        be32(store.count) + ascii("caBX") + store + [0, 0, 0, 0]
    }

    struct SignedFile {
        var data: Data
        var store: [UInt8]
        var key: P256.Signing.PrivateKey
    }

    /// prefix + wrap(store) + suffix, with a data hash that excludes exactly the wrapped store.
    static func signedFile(_ specs: [ManifestSpec] = [ManifestSpec()],
                           prefix: [UInt8] = C2PATestFactory.jpegPrefix,
                           suffix: [UInt8] = C2PATestFactory.jpegSuffix,
                           wrap: ([UInt8]) -> [UInt8] = { C2PATestFactory.app11Segments($0) }) -> SignedFile {
        let signer = Signer()
        let hash = Data(SHA256.hash(data: Data(prefix + suffix)))
        var length = 0
        var store: [UInt8] = []
        var wrapped: [UInt8] = []
        for _ in 0..<6 {
            store = self.store(specs, signer: signer, dataHash: DataHashSpec(exclusion: (prefix.count, length), hash: hash))
            wrapped = wrap(store)
            if wrapped.count == length { break }
            length = wrapped.count
        }
        precondition(wrapped.count == length, "the synthetic file did not settle")
        return SignedFile(data: Data(prefix + wrapped + suffix), store: store, key: signer.key)
    }

    static func formatDate(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }
}
