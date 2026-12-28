import Foundation
import Security

/// Small secrets (the FTP receiver password, the last camera Wi-Fi QR code) kept in the Keychain instead of
/// UserDefaults, which is plain text in the app container and in device backups. Items are generic passwords,
/// readable after the first unlock (the receiver and background work may read them while the phone is
/// locked), kept on this device only and never synchronised. Tests use `inMemory()`.
final class SecretStore: @unchecked Sendable {
    enum ReadResult: Equatable {
        case found(String)
        case missing
        /// The store could not be read (for example before the first unlock); not the same as missing.
        case failed(OSStatus)

        var value: String? {
            if case .found(let value) = self { return value }
            return nil
        }
    }

    private let readItem: (String) -> ReadResult
    private let writeItem: (String, String) -> OSStatus
    private let deleteItem: (String) -> OSStatus

    private init(read: @escaping (String) -> ReadResult,
                 write: @escaping (String, String) -> OSStatus,
                 delete: @escaping (String) -> OSStatus) {
        self.readItem = read
        self.writeItem = write
        self.deleteItem = delete
    }

    func read(_ key: String) -> ReadResult { readItem(key) }

    /// True when the value is stored.
    @discardableResult
    func set(_ value: String, for key: String) -> Bool { writeItem(key, value) == errSecSuccess }

    /// True when nothing is stored under `key` afterwards.
    @discardableResult
    func remove(_ key: String) -> Bool {
        let status = deleteItem(key)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    // MARK: Shared store

    private static let lock = NSLock()
    nonisolated(unsafe) private static var current: SecretStore = .keychain()

    /// The store the app uses; screenshot mode and tests swap in an in-memory one.
    static var shared: SecretStore {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    // MARK: Keychain

    static func keychain(service: String = "CameraTransfer.secrets") -> SecretStore {
        func base(_ key: String) -> [CFString: Any] {
            [kSecClass: kSecClassGenericPassword,
             kSecAttrService: service,
             kSecAttrAccount: key,
             kSecAttrSynchronizable: kCFBooleanFalse as Any]
        }
        return SecretStore(
            read: { key in
                var query = base(key)
                query[kSecReturnData] = kCFBooleanTrue
                query[kSecMatchLimit] = kSecMatchLimitOne
                var result: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &result)
                switch status {
                case errSecSuccess:
                    guard let data = result as? Data, let text = String(data: data, encoding: .utf8) else {
                        return .failed(errSecDecode)
                    }
                    return .found(text)
                case errSecItemNotFound:
                    return .missing
                default:
                    return .failed(status)
                }
            },
            write: { key, value in
                let data = Data(value.utf8)
                let attributes: [CFString: Any] = [
                    kSecValueData: data,
                    kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                ]
                let status = SecItemUpdate(base(key) as CFDictionary, attributes as CFDictionary)
                guard status == errSecItemNotFound else { return status }
                var add = base(key)
                add.merge(attributes) { _, new in new }
                return SecItemAdd(add as CFDictionary, nil)
            },
            delete: { key in
                SecItemDelete(base(key) as CFDictionary)
            })
    }

    // MARK: In memory (tests, screenshot mode)

    /// The values of an in-memory store; tests read them and make reads or writes fail.
    final class Memory: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [String: String]
        private var readsFail = false
        private var writesFail = false

        init(_ values: [String: String] = [:], failReads: Bool = false, failWrites: Bool = false) {
            storage = values
            readsFail = failReads
            writesFail = failWrites
        }

        var values: [String: String] { lock.withLock { storage } }
        var failReads: Bool {
            get { lock.withLock { readsFail } }
            set { lock.withLock { readsFail = newValue } }
        }
        var failWrites: Bool {
            get { lock.withLock { writesFail } }
            set { lock.withLock { writesFail = newValue } }
        }

        fileprivate func read(_ key: String) -> ReadResult {
            lock.withLock {
                if readsFail { return .failed(errSecInteractionNotAllowed) }
                return storage[key].map(ReadResult.found) ?? .missing
            }
        }

        fileprivate func write(_ key: String, _ value: String?) -> OSStatus {
            lock.withLock {
                if writesFail { return errSecNotAvailable }
                storage[key] = value
                return errSecSuccess
            }
        }
    }

    static func inMemory(_ initial: [String: String] = [:]) -> SecretStore {
        inMemory(Memory(initial))
    }

    static func inMemory(_ memory: Memory) -> SecretStore {
        SecretStore(read: { memory.read($0) },
                    write: { memory.write($0, $1) },
                    delete: { memory.write($0, nil) })
    }
}

/// A secret that earlier versions kept in UserDefaults under `key`. The Keychain item uses the same name.
/// While the old value is still in UserDefaults (a Keychain write failed), it stays the one in use, so the
/// app keeps working; the old key is removed only after the Keychain holds the value.
struct MigratingSecret {
    let key: String

    /// Moves an old UserDefaults value into the store. Returns false when it had to stay in UserDefaults.
    @discardableResult
    func migrate(defaults: UserDefaults = .standard, store: SecretStore = .shared) -> Bool {
        guard let old = defaults.string(forKey: key) else { return true }
        if old.isEmpty {
            defaults.removeObject(forKey: key)
            return true
        }
        guard store.set(old, for: key), store.read(key) == .found(old) else { return false }
        defaults.removeObject(forKey: key)
        return true
    }

    /// The value in use, or nil when there is none (or the store cannot be read right now).
    func value(defaults: UserDefaults = .standard, store: SecretStore = .shared) -> String? {
        if let old = defaults.string(forKey: key), !old.isEmpty { return old }
        return store.read(key).value
    }

    /// Stores a new value: in the store when it can be written, otherwise (and only then) in UserDefaults.
    func set(_ value: String, defaults: UserDefaults = .standard, store: SecretStore = .shared) {
        if store.set(value, for: key) {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(value, forKey: key)
        }
    }

    func remove(defaults: UserDefaults = .standard, store: SecretStore = .shared) {
        defaults.removeObject(forKey: key)
        store.remove(key)
    }
}
