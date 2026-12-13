import CryptoKit
import Foundation
import Security

// What the app can check offline, and nothing more:
// 1. Assertion hashes: each assertion the claim lists hashes to the value in the claim.
// 2. Hard binding (c2pa.hash.data): the file's bytes, minus the exclusion ranges, hash to the value in
//    the manifest. This is what says "the pixels and metadata were not changed after signing".
// 3. Claim signature: the COSE_Sign1 signature over the claim is valid for the public key of the
//    certificate inside the manifest (CryptoKit for ECDSA and Ed25519, Security for RSA-PSS).
// Not done, on purpose: whether that certificate chains to a signer on the C2PA trust list (data that
// changes and would have to be downloaded), revocation (OCSP), and the time-stamp authority's own
// signature. So the best level is "intact, signer not checked" and never "verified".

enum ProvenanceCheck: Equatable, Sendable {
    case passed
    case failed(String)
    case notChecked(String)

    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }

    var isPassed: Bool { self == .passed }
}

/// How far the app's offline checks got. There is deliberately no "verified" level.
enum C2PAVerificationLevel: Equatable, Sendable {
    /// Content Credentials are present; none of the checks could run.
    case presentNotVerified
    /// Some checks passed, none failed, some could not be done (for example a HEIF hash binding).
    case partiallyChecked
    /// Assertions, hash binding and signature all check out on this device; the signer's identity was
    /// not checked against the C2PA trust list.
    case intactSignerNotChecked
    /// A check failed: the file or its credentials changed after signing, or they are damaged.
    case failed
}

struct C2PAValidationReport: Equatable, Sendable {
    var assertionHashes: ProvenanceCheck
    var hardBinding: ProvenanceCheck
    var claimSignature: ProvenanceCheck
    /// Always "not checked": the app has no trust list.
    var trust: ProvenanceCheck = .notChecked(C2PAValidator.trustListNote)

    var checks: [ProvenanceCheck] { [assertionHashes, hardBinding, claimSignature] }

    var level: C2PAVerificationLevel {
        if checks.contains(where: \.isFailure) { return .failed }
        if checks.allSatisfy(\.isPassed) { return .intactSignerNotChecked }
        if checks.contains(where: \.isPassed) { return .partiallyChecked }
        return .presentNotVerified
    }

    var firstFailure: String? {
        for check in checks {
            if case .failed(let reason) = check { return reason }
        }
        return nil
    }
}

enum C2PAValidator {
    static let trustListNote = "signature not checked against a trust list"

    /// Checks `manifest` against `fileData` (the whole file the store came from). Only the active
    /// manifest is bound to the current bytes; earlier manifests describe earlier versions.
    static func validate(_ manifest: C2PAManifest, in store: C2PAManifestStore, fileData: Data) -> C2PAValidationReport {
        let isActive = store.active?.label == manifest.label
        return C2PAValidationReport(
            assertionHashes: checkAssertionHashes(manifest, store: store.embedding.store),
            hardBinding: isActive
                ? checkHardBinding(manifest, fileData: fileData)
                : .notChecked("this manifest describes an earlier version of the file"),
            claimSignature: checkSignature(manifest))
    }

    // MARK: Hashing

    enum DigestState {
        case sha256(SHA256)
        case sha384(SHA384)
        case sha512(SHA512)

        init?(_ alg: String) {
            switch alg.lowercased() {
            case "sha256": self = .sha256(SHA256())
            case "sha384": self = .sha384(SHA384())
            case "sha512": self = .sha512(SHA512())
            default: return nil
            }
        }

        mutating func update(_ data: Data) {
            switch self {
            case .sha256(var hasher):
                hasher.update(data: data)
                self = .sha256(hasher)
            case .sha384(var hasher):
                hasher.update(data: data)
                self = .sha384(hasher)
            case .sha512(var hasher):
                hasher.update(data: data)
                self = .sha512(hasher)
            }
        }

        func finalize() -> Data {
            switch self {
            case .sha256(let hasher): return Data(hasher.finalize())
            case .sha384(let hasher): return Data(hasher.finalize())
            case .sha512(let hasher): return Data(hasher.finalize())
            }
        }
    }

    static func digest(_ alg: String, _ data: Data) -> Data? {
        guard var hasher = DigestState(alg) else { return nil }
        hasher.update(data)
        return hasher.finalize()
    }

    /// Hash of `data` with the exclusion ranges left out; nil when an exclusion lies outside the data
    /// or the algorithm is unknown.
    static func digest(_ alg: String, _ data: Data, excluding exclusions: [C2PAExclusion]) -> Data? {
        guard var hasher = DigestState(alg) else { return nil }
        let base = data.startIndex
        var position = 0
        for exclusion in exclusions.sorted(by: { $0.start < $1.start }) {
            let end = exclusion.start + exclusion.length
            guard exclusion.start >= 0, exclusion.length >= 0, end <= data.count else { return nil }
            if exclusion.start > position {
                hasher.update(data[(base + position)..<(base + exclusion.start)])
            }
            position = max(position, end)
        }
        if position < data.count {
            hasher.update(data[(base + position)..<(base + data.count)])
        }
        return hasher.finalize()
    }

    // MARK: Checks

    static func checkAssertionHashes(_ manifest: C2PAManifest, store: [UInt8]) -> ProvenanceCheck {
        guard !manifest.assertionReferences.isEmpty else { return .failed("The claim lists no assertions.") }
        var checked = 0
        for reference in manifest.assertionReferences {
            if let other = reference.target.manifest, other != manifest.label {
                continue  // points into another manifest; not part of this claim's own assertions
            }
            guard let label = reference.assertionLabel else { continue }
            guard let box = manifest.assertionBox(labelled: label) else {
                if manifest.redactedAssertions.contains(where: { $0.hasSuffix(label) }) { continue }
                return .failed("The assertion \(label) listed in the claim is missing.")
            }
            let alg = reference.alg ?? manifest.claimAlg ?? "sha256"
            guard let hash = digest(alg, Data(store[box.hashedRange])) else {
                return .notChecked("unsupported hash algorithm \(alg)")
            }
            guard hash == reference.hash else {
                return .failed("The assertion \(label) was changed after signing.")
            }
            checked += 1
        }
        return checked > 0 ? .passed : .notChecked("no assertion could be matched to the claim")
    }

    static func checkHardBinding(_ manifest: C2PAManifest, fileData: Data) -> ProvenanceCheck {
        switch manifest.hardBinding {
        case .data(let dataHash):
            let alg = dataHash.alg ?? manifest.claimAlg ?? "sha256"
            guard DigestState(alg) != nil else { return .notChecked("unsupported hash algorithm \(alg)") }
            guard let hash = digest(alg, fileData, excluding: dataHash.exclusions) else {
                return .failed("The manifest's hash ranges do not fit this file.")
            }
            return hash == dataHash.hash ? .passed : .failed("The file's content does not match its Content Credentials (changed after signing).")
        case .bmff:
            return .notChecked("the HEIF/video (BMFF) hash binding is not checked by this app")
        case .boxes:
            return .notChecked("the box hash binding is not checked by this app")
        case .collection:
            return .notChecked("the collection hash binding is not checked by this app")
        case .none:
            return .notChecked("the manifest has no hash binding to this file")
        }
    }

    /// The COSE Sig_structure for a detached payload: ["Signature1", protected, h'', claim].
    static func signedBytes(_ signature: C2PASignature, claim: Data) -> Data {
        CBOREncoder.encode(.array([.text("Signature1"), .bytes(signature.protectedHeader), .bytes(Data()), .bytes(claim)]))
    }

    static func checkSignature(_ manifest: C2PAManifest) -> ProvenanceCheck {
        guard let signature = manifest.signature else {
            return .failed(manifest.signatureProblem ?? "The manifest has no signature.")
        }
        guard let algorithm = signature.algorithm else {
            return .notChecked("signature algorithm \(signature.algorithmID.map { String($0) } ?? "missing") is not supported")
        }
        guard let signer = signature.signer else {
            return .failed("The signature has no readable signing certificate.")
        }
        let message = signedBytes(signature, claim: manifest.claimBytes)
        let valid: Bool
        do {
            valid = try verify(algorithm, signer: signer, message: message, signature: signature.signature)
        } catch {
            return .failed("The signature could not be checked with its certificate's key.")
        }
        return valid ? .passed : .failed("The signature does not match the claim (changed after signing).")
    }

    static func verify(_ algorithm: COSEAlgorithm, signer: ProvenanceCertificate, message: Data, signature: Data) throws -> Bool {
        let spki = [UInt8](signer.subjectPublicKeyInfo)
        switch algorithm {
        case .es256:
            let key = try P256.Signing.PublicKey(derRepresentation: spki)
            return key.isValidSignature(try P256.Signing.ECDSASignature(rawRepresentation: signature), for: message)
        case .es384:
            let key = try P384.Signing.PublicKey(derRepresentation: spki)
            return key.isValidSignature(try P384.Signing.ECDSASignature(rawRepresentation: signature), for: message)
        case .es512:
            let key = try P521.Signing.PublicKey(derRepresentation: spki)
            return key.isValidSignature(try P521.Signing.ECDSASignature(rawRepresentation: signature), for: message)
        case .ed25519:
            let key = try Curve25519.Signing.PublicKey(rawRepresentation: signer.publicKeyBits)
            return key.isValidSignature(signature, for: message)
        case .ps256, .ps384, .ps512:
            let secAlgorithm: SecKeyAlgorithm
            switch algorithm {
            case .ps256: secAlgorithm = .rsaSignatureMessagePSSSHA256
            case .ps384: secAlgorithm = .rsaSignatureMessagePSSSHA384
            default: secAlgorithm = .rsaSignatureMessagePSSSHA512
            }
            guard let key = rsaKey(signer) else { throw C2PAKeyError.unreadableKey }
            var error: Unmanaged<CFError>?
            let ok = SecKeyVerifySignature(key, secAlgorithm, message as CFData, signature as CFData, &error)
            error?.release()
            return ok
        }
    }

    enum C2PAKeyError: Error {
        case unreadableKey
    }

    /// RSA public key from the certificate: the SPKI BIT STRING holds a PKCS #1 RSAPublicKey, which
    /// SecKeyCreateWithData takes for both rsaEncryption and RSASSA-PSS key identifiers.
    static func rsaKey(_ signer: ProvenanceCertificate) -> SecKey? {
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        if let key = SecKeyCreateWithData(signer.publicKeyBits as CFData, attributes as CFDictionary, nil) {
            return key
        }
        guard let certificate = SecCertificateCreateWithData(nil, signer.der as CFData) else { return nil }
        return SecCertificateCopyKey(certificate)
    }

    /// Security.framework's own one-line summary of the signing certificate (usually its common name).
    static func systemSubjectSummary(_ signer: ProvenanceCertificate) -> String? {
        guard let certificate = SecCertificateCreateWithData(nil, signer.der as CFData) else { return nil }
        return SecCertificateCopySubjectSummary(certificate) as String?
    }
}
