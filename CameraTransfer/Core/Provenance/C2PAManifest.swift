import Foundation

// Parsing a C2PA manifest store into what the app reports: manifests (oldest first, the last one is
// the active manifest), each with its claim (CBOR), assertions (actions, ingredients, hard binding)
// and COSE_Sign1 signature (algorithm, certificate chain, RFC 3161 time-stamp).
// Parsing alone proves nothing: C2PAValidator does the checks that can be done offline.

/// A hashed URI (C2PA "hashed_uri"): a JUMBF reference and the hash of what it points to.
struct C2PAHashedURI: Equatable, Sendable {
    var url: String
    var hash: Data
    var alg: String?

    init(url: String, hash: Data, alg: String? = nil) {
        self.url = url
        self.hash = hash
        self.alg = alg
    }

    init?(_ value: CBORValue) {
        guard let url = value["url"]?.text, let hash = value["hash"]?.bytes else { return nil }
        self.init(url: url, hash: hash, alg: value["alg"]?.text)
    }

    /// The manifest label (for absolute URIs) and the box path inside it.
    var target: (manifest: String?, path: [String]) {
        var reference = url
        if let range = reference.range(of: "jumbf=") {
            reference = String(reference[range.upperBound...])
        }
        let isAbsolute = reference.hasPrefix("/")
        let components = reference.split(separator: "/").map(String.init)
        if isAbsolute, components.count >= 2, components[0] == "c2pa" {
            return (components[1], Array(components.dropFirst(2)))
        }
        return (nil, components)
    }

    /// The assertion label, when the URI points into an assertion store.
    var assertionLabel: String? {
        let path = target.path
        guard path.count >= 2, path[0] == "c2pa.assertions" else { return nil }
        return path[1]
    }
}

enum COSEAlgorithm: Int64, Equatable, Sendable {
    case es256 = -7
    case es384 = -35
    case es512 = -36
    case ps256 = -37
    case ps384 = -38
    case ps512 = -39
    case ed25519 = -8

    var name: String {
        switch self {
        case .es256: return "ES256"
        case .es384: return "ES384"
        case .es512: return "ES512"
        case .ps256: return "PS256"
        case .ps384: return "PS384"
        case .ps512: return "PS512"
        case .ed25519: return "Ed25519"
        }
    }
}

/// The claim signature (COSE_Sign1 with a detached payload: the claim bytes).
struct C2PASignature: Equatable, Sendable {
    var algorithmID: Int64?
    /// The protected header bytes exactly as signed.
    var protectedHeader: Data
    var signature: Data
    /// DER certificates, signer first (x5chain).
    var certificates: [Data]
    var signer: ProvenanceCertificate?
    var timeStampToken: Data?
    /// genTime of the first time-stamp token, as stated. Neither the token's signature nor its
    /// authority is checked.
    var statedTime: Date?

    var algorithm: COSEAlgorithm? { algorithmID.flatMap(COSEAlgorithm.init(rawValue:)) }

    static func parse(_ data: Data) throws -> C2PASignature {
        let value = try CBORDecoder.decode(data)
        guard let items = value.untagged.array, items.count == 4,
              let protected = items[0].bytes, let signature = items[3].bytes else {
            throw CBORError.invalid("not a COSE_Sign1 structure")
        }
        let protectedMap: CBORValue = protected.isEmpty ? .map([]) : try CBORDecoder.decode(protected)
        let unprotected = items[1]
        var parsed = C2PASignature(algorithmID: protectedMap[intKey: 1]?.int,
                                   protectedHeader: protected,
                                   signature: signature,
                                   certificates: [],
                                   signer: nil,
                                   timeStampToken: nil,
                                   statedTime: nil)
        let chain = protectedMap[intKey: 33] ?? unprotected[intKey: 33] ?? protectedMap["x5chain"] ?? unprotected["x5chain"]
        if let chain {
            if let single = chain.bytes {
                parsed.certificates = [single]
            } else if let list = chain.array {
                parsed.certificates = list.compactMap(\.bytes)
            }
        }
        if let first = parsed.certificates.first {
            parsed.signer = try? ProvenanceCertificate.parse(first)
        }
        if let stamps = (unprotected["sigTst2"] ?? unprotected["sigTst"])?["tstTokens"]?.array,
           let token = stamps.first?["val"]?.bytes {
            parsed.timeStampToken = token
            parsed.statedTime = ProvenanceTimeStamp.statedTime(token)
        }
        return parsed
    }
}

struct C2PAAction: Equatable, Sendable {
    var action: String
    var softwareAgent: String?
    /// The IPTC digital source type term (the last path component of the vocabulary URI).
    var digitalSourceType: String?
}

struct C2PAIngredient: Equatable, Sendable {
    var title: String?
    var format: String?
    var relationship: String?
    /// The ingredient carried its own Content Credentials.
    var hasManifest: Bool
}

struct C2PAExclusion: Equatable, Sendable {
    var start: Int
    var length: Int
}

struct C2PADataHash: Equatable, Sendable {
    var exclusions: [C2PAExclusion]
    var alg: String?
    var hash: Data
}

/// How the manifest is bound to the file's bytes.
enum C2PAHardBinding: Equatable, Sendable {
    /// c2pa.hash.data: a hash over the file with exclusion ranges (JPEG, PNG, TIFF, ...). Checked.
    case data(C2PADataHash)
    /// c2pa.hash.bmff (HEIF/AVIF/MP4): not checked by this app.
    case bmff
    /// c2pa.hash.boxes: not checked by this app.
    case boxes
    /// c2pa.hash.collection: not checked by this app.
    case collection
    case none
}

struct C2PAManifest: Equatable, Sendable {
    var label: String
    var claimLabel: String
    /// The claim exactly as stored (what the signature covers).
    var claimBytes: Data
    var claimVersion: Int
    var claimGenerator: String?
    var title: String?
    var format: String?
    var claimAlg: String?
    var assertionReferences: [C2PAHashedURI]
    var redactedAssertions: [String]
    /// Assertion boxes by label, in store order.
    var assertionBoxes: [JUMBFSuperBox]
    var actions: [C2PAAction]
    var ingredients: [C2PAIngredient]
    var hardBinding: C2PAHardBinding
    var signature: C2PASignature?
    var signatureProblem: String?

    func assertionBox(labelled label: String) -> JUMBFSuperBox? {
        assertionBoxes.first { $0.label == label }
    }
}

struct C2PAManifestStore: Equatable, Sendable {
    var embedding: C2PAEmbedding
    /// Oldest first; the last is the active manifest.
    var manifests: [C2PAManifest]
    /// Manifests that could not be read.
    var problems: [String]

    var active: C2PAManifest? { manifests.last }
}

enum C2PAReadResult: Equatable, Sendable {
    case none(C2PAContainerFormat)
    case store(C2PAManifestStore)
    case damaged(C2PAContainerFormat, String)
}

enum C2PAReader {
    static func read(fileURL: URL) -> C2PAReadResult {
        guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else {
            return .damaged(.unknown, "The file could not be read.")
        }
        return read(data: data)
    }

    static func read(data: Data) -> C2PAReadResult {
        switch C2PAContainerReader.extract(from: data) {
        case .none(let format):
            return .none(format)
        case .damaged(let format, let reason):
            return .damaged(format, reason)
        case .found(let embedding):
            do {
                return .store(try parse(embedding))
            } catch {
                // Technical detail for debugging only; the summary shown to people never includes it.
                return .damaged(embedding.format, "The Content Credentials could not be read (\(error)).")
            }
        }
    }

    static func parse(_ embedding: C2PAEmbedding) throws -> C2PAManifestStore {
        let store = embedding.store
        let root = try JUMBFParser.parseStore(store)
        var manifests: [C2PAManifest] = []
        var problems: [String] = []
        for box in root.children where box.typeCode == "c2ma" || box.typeCode == "c2um" {
            if let manifest = manifest(box, store: store) {
                manifests.append(manifest)
            } else {
                problems.append("A manifest (\(box.label ?? "unlabelled")) has no readable claim.")
            }
        }
        if manifests.isEmpty { throw JUMBFError.notJUMBF("no readable manifest") }
        return C2PAManifestStore(embedding: embedding, manifests: manifests, problems: problems)
    }

    /// Assertion labels may carry an instance suffix ("c2pa.actions__1").
    static func baseLabel(_ label: String) -> String {
        if let range = label.range(of: "__", options: .backwards) {
            return String(label[..<range.lowerBound])
        }
        return label
    }

    static func content(_ box: JUMBFSuperBox, store: [UInt8]) -> CBORValue? {
        guard let content = box.contents.first else { return nil }
        let bytes = Array(store[content.payload])
        switch content.type {
        case "cbor":
            return try? CBORDecoder.decode(bytes)
        case "json":
            guard let object = try? JSONSerialization.jsonObject(with: Data(bytes)) else { return nil }
            return cbor(fromJSON: object)
        default:
            return nil
        }
    }

    static func cbor(fromJSON object: Any) -> CBORValue {
        switch object {
        case let string as String:
            return .text(string)
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
            let double = number.doubleValue
            if double == double.rounded(), abs(double) < 9e15 { return .integer(Int64(double)) }
            return .float(double)
        case let array as [Any]:
            return .array(array.map { cbor(fromJSON: $0) })
        case let dictionary as [String: Any]:
            return .map(dictionary.keys.sorted().map { CBORPair(key: .text($0), value: cbor(fromJSON: dictionary[$0] as Any)) })
        default:
            return .null
        }
    }

    static func manifest(_ box: JUMBFSuperBox, store: [UInt8]) -> C2PAManifest? {
        guard let claimBox = box.children.first(where: { $0.typeCode == "c2cl" || ($0.label ?? "").hasPrefix("c2pa.claim") }),
              let claimContent = claimBox.contents.first(where: { $0.type == "cbor" }) else { return nil }
        let claimBytes = Data(store[claimContent.payload])
        guard let claim = try? CBORDecoder.decode(claimBytes) else { return nil }
        let claimLabel = claimBox.label ?? "c2pa.claim"
        let version = claimLabel.hasSuffix(".v2") ? 2 : 1

        var references: [C2PAHashedURI] = []
        for key in ["assertions", "created_assertions", "gathered_assertions"] {
            references += (claim[key]?.array ?? []).compactMap { C2PAHashedURI($0) }
        }
        let assertionStore = box.children.first { $0.typeCode == "c2as" || $0.label == "c2pa.assertions" }
        let assertionBoxes = assertionStore?.children ?? []

        var actions: [C2PAAction] = []
        var ingredients: [C2PAIngredient] = []
        var binding = C2PAHardBinding.none
        for assertion in assertionBoxes {
            let label = baseLabel(assertion.label ?? "")
            switch label {
            case "c2pa.actions", "c2pa.actions.v2":
                guard let value = content(assertion, store: store) else { continue }
                actions += (value["actions"]?.array ?? []).compactMap { action($0) }
            case "c2pa.ingredient", "c2pa.ingredient.v2", "c2pa.ingredient.v3":
                guard let value = content(assertion, store: store) else { continue }
                ingredients.append(C2PAIngredient(title: value["dc:title"]?.text ?? value["title"]?.text,
                                                  format: value["dc:format"]?.text ?? value["format"]?.text,
                                                  relationship: value["relationship"]?.text,
                                                  hasManifest: value["c2pa_manifest"] != nil || value["activeManifest"] != nil))
            case "c2pa.hash.data":
                guard case .none = binding, let value = content(assertion, store: store), let hash = value["hash"]?.bytes else { continue }
                let exclusions = (value["exclusions"]?.array ?? []).compactMap { item -> C2PAExclusion? in
                    guard let start = item["start"]?.int, let length = item["length"]?.int,
                          start >= 0, length >= 0, start <= Int64(Int.max / 2), length <= Int64(Int.max / 2) else { return nil }
                    return C2PAExclusion(start: Int(start), length: Int(length))
                }
                binding = .data(C2PADataHash(exclusions: exclusions, alg: value["alg"]?.text, hash: hash))
            case "c2pa.hash.bmff", "c2pa.hash.bmff.v2", "c2pa.hash.bmff.v3":
                if case .none = binding { binding = .bmff }
            case "c2pa.hash.boxes":
                if case .none = binding { binding = .boxes }
            case "c2pa.hash.collection.data":
                if case .none = binding { binding = .collection }
            default:
                break
            }
        }

        var signature: C2PASignature?
        var signatureProblem: String?
        if let signatureBox = box.children.first(where: { $0.typeCode == "c2cs" || $0.label == "c2pa.signature" }),
           let signatureContent = signatureBox.contents.first {
            do {
                signature = try C2PASignature.parse(Data(store[signatureContent.payload]))
            } catch {
                signatureProblem = "The signature could not be read."
            }
        } else {
            signatureProblem = "The manifest has no signature."
        }

        return C2PAManifest(label: box.label ?? "",
                            claimLabel: claimLabel,
                            claimBytes: claimBytes,
                            claimVersion: version,
                            claimGenerator: generator(claim),
                            title: claim["dc:title"]?.text,
                            format: claim["dc:format"]?.text,
                            claimAlg: claim["alg"]?.text,
                            assertionReferences: references,
                            redactedAssertions: (claim["redacted_assertions"]?.array ?? []).compactMap(\.text),
                            assertionBoxes: assertionBoxes,
                            actions: actions,
                            ingredients: ingredients,
                            hardBinding: binding,
                            signature: signature,
                            signatureProblem: signatureProblem)
    }

    /// "Name version" from claim_generator_info (a list in v1 claims, a map in v2), else claim_generator.
    static func generator(_ claim: CBORValue) -> String? {
        let info = claim["claim_generator_info"]
        let first = info?.array?.first ?? info
        if let name = first?["name"]?.text, !name.isEmpty {
            if let version = first?["version"]?.text, !version.isEmpty { return "\(name) \(version)" }
            return name
        }
        return claim["claim_generator"]?.text
    }

    static func action(_ value: CBORValue) -> C2PAAction? {
        guard let name = value["action"]?.text else { return nil }
        let agentValue = value["softwareAgent"]
        var agent = agentValue?.text
        if agent == nil, let agentName = agentValue?["name"]?.text {
            agent = [agentName, agentValue?["version"]?.text].compactMap { $0 }.joined(separator: " ")
        }
        let source = value["digitalSourceType"]?.text ?? value["parameters"]?["digitalSourceType"]?.text
        return C2PAAction(action: name, softwareAgent: agent, digitalSourceType: source.map { sourceTerm($0) })
    }

    /// "…/digitalsourcetype/trainedAlgorithmicMedia" -> "trainedAlgorithmicMedia".
    static func sourceTerm(_ uri: String) -> String {
        uri.split(separator: "/").last.map(String.init) ?? uri
    }
}
