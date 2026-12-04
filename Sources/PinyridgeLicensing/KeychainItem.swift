import Foundation
import Security

/// One generic-password entry in the login keychain.
///
/// The license activation and the trial anchor are both kept this way, so
/// they survive the app being deleted and installed again. Every keychain
/// call the package makes goes through here, and every refusal other than
/// "not found" is reported to the log the app supplied.
public struct KeychainItem {
    /// What a keychain read came back with.
    public struct ReadResult {
        /// The status the keychain returned.
        public let status: OSStatus

        /// The stored bytes, when the read succeeded and found some.
        public let value: Data?

        /// - Parameters:
        ///   - status: The status the keychain returned.
        ///   - value: The stored bytes, if any.
        public init(status: OSStatus, value: Data?) {
            self.status = status
            self.value = value
        }
    }

    /// The four keychain calls, as a seam: tests script them, because a test
    /// that reaches the real keychain can hang on a permission dialog.
    public struct Operations {
        /// Reads the entry a query picks out.
        public var copyMatching: ([String: Any]) -> ReadResult

        /// Changes the entry a query picks out to carry new attributes.
        public var update: ([String: Any], [String: Any]) -> OSStatus

        /// Adds an entry.
        public var add: ([String: Any]) -> OSStatus

        /// Removes the entry a query picks out.
        public var delete: ([String: Any]) -> OSStatus

        /// - Parameters:
        ///   - copyMatching: Reads the entry a query picks out.
        ///   - update: Changes the entry a query picks out.
        ///   - add: Adds an entry.
        ///   - delete: Removes the entry a query picks out.
        public init(copyMatching: @escaping ([String: Any]) -> ReadResult,
                    update: @escaping ([String: Any], [String: Any]) -> OSStatus,
                    add: @escaping ([String: Any]) -> OSStatus,
                    delete: @escaping ([String: Any]) -> OSStatus) {
            self.copyMatching = copyMatching
            self.update = update
            self.add = add
            self.delete = delete
        }

        /// The real keychain.
        public static let system = Operations(
            copyMatching: systemCopyMatching,
            update: { SecItemUpdate($0 as CFDictionary, $1 as CFDictionary) },
            add: { SecItemAdd($0 as CFDictionary, nil) },
            delete: { SecItemDelete($0 as CFDictionary) }
        )

        /// Reads from the real keychain.
        ///
        /// - Parameter query: The attributes that pick the entry out.
        /// - Returns: The keychain's status and the bytes it found.
        private static func systemCopyMatching(_ query: [String: Any]) -> ReadResult {
            var found: AnyObject?
            let status = SecItemCopyMatching(query as CFDictionary, &found)

            return ReadResult(status: status, value: found as? Data)
        }
    }

    /// The service the entry is filed under.
    public let service: String

    /// The name that tells this entry from the service's others.
    public let account: String

    private let operations: Operations
    private let log: LicensingLog

    /// - Parameters:
    ///   - service: The service the entry is filed under.
    ///   - account: The name that tells this entry from the service's others.
    ///   - operations: The keychain calls to use.
    ///   - log: Told about every refusal other than "not found".
    public init(service: String, account: String,
                operations: Operations = .system, log: @escaping LicensingLog = { _ in }) {
        self.service = service
        self.account = account
        self.operations = operations
        self.log = log
    }

    /// Reads the entry.
    ///
    /// - Returns: The stored bytes, or nil when there is no entry or the
    ///   keychain refused; a refusal other than "not found" is logged.
    public func read() -> Data? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        let found = operations.copyMatching(query)

        guard found.status == errSecSuccess else {
            report("read", status: found.status)

            return nil
        }

        return found.value
    }

    /// Replaces the entry, or removes it.
    ///
    /// An existing entry is updated in place and only a missing one is added:
    /// deleting and re-adding would drop the access the user has already
    /// granted the entry.
    ///
    /// - Parameter value: The bytes to store, or nil to remove the entry.
    /// - Returns: Whether the keychain ended up holding what was asked for.
    @discardableResult
    public func write(_ value: Data?) -> Bool {
        guard let value else {
            return remove()
        }

        let status = operations.update(baseQuery, [kSecValueData as String: value])

        if status == errSecItemNotFound {
            return add(value)
        }

        guard status == errSecSuccess else {
            report("update", status: status)

            return false
        }

        return true
    }

    /// Adds the entry when there was none to update.
    ///
    /// - Parameter value: The bytes to store.
    /// - Returns: Whether the keychain took them.
    private func add(_ value: Data) -> Bool {
        var attributes = baseQuery
        attributes[kSecValueData as String] = value
        let status = operations.add(attributes)

        guard status == errSecSuccess else {
            report("add", status: status)

            return false
        }

        return true
    }

    /// Removes the entry.
    ///
    /// - Returns: Whether the keychain no longer holds it.
    private func remove() -> Bool {
        let status = operations.delete(baseQuery)

        guard status == errSecSuccess || status == errSecItemNotFound else {
            report("remove", status: status)

            return false
        }

        return true
    }

    /// Logs a keychain refusal, unless it only says there is no such entry.
    ///
    /// - Parameters:
    ///   - action: What was being attempted, as a verb.
    ///   - status: The status the keychain returned.
    private func report(_ action: String, status: OSStatus) {
        guard status != errSecItemNotFound else {
            return
        }

        log("keychain: could not \(action) \(account): status \(status)")
    }

    /// The attributes that pick this entry out.
    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
