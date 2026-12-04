import Foundation

/// Talks to a product's license server and remembers the answer.
///
/// Activation happens once, online, and writes the key and the instance id
/// to the keychain. After that the install is licensed on the cached
/// activation; revalidation runs opportunistically and only an explicit
/// answer from the server — valid or not — changes anything. No network, no
/// change: a laptop on a plane keeps its license.
public final class LicenseStore {
    /// What the server gave this Mac when it accepted a key.
    public struct Activation: Codable, Equatable, Sendable {
        /// The license key that was activated.
        public let key: String

        /// The server's name for this Mac's seat.
        public let instanceID: String

        /// - Parameters:
        ///   - key: The license key that was activated.
        ///   - instanceID: The server's name for this Mac's seat.
        public init(key: String, instanceID: String) {
            self.key = key
            self.instanceID = instanceID
        }
    }

    /// Why an activation did not happen.
    public enum ActivationError: Error, Equatable, Sendable {
        /// The server turned the key down.
        case refused(reason: String)

        /// The server gave no usable answer.
        case unreachable
    }

    /// Sends a request and answers with the body and any error.
    public typealias Transport = (URLRequest, @escaping (Data?, Error?) -> Void) -> Void

    /// The server's endpoints, as path components under the API base.
    private enum Endpoint {
        static let activate = "activate"
        static let validate = "validate"
    }

    /// The names of the fields exchanged with the server.
    private enum Field {
        static let licenseKey = "license_key"
        static let instanceName = "instance_name"
        static let instanceID = "instance_id"
        static let activated = "activated"
        static let instance = "instance"
        static let identifier = "id"
        static let error = "error"
        static let valid = "valid"
    }

    /// The request's method, headers and their values.
    private enum HTTP {
        static let postMethod = "POST"
        static let acceptHeader = "Accept"
        static let contentTypeHeader = "Content-Type"
        static let jsonContentType = "application/json"
        static let formContentType = "application/x-www-form-urlencoded"
    }

    /// The keychain account the activation is kept under, for every product.
    public static let keychainAccount = "license-activation"

    /// Said when the server refuses without giving a reason.
    public static let unexplainedRefusalReason = "the store refused this key"

    /// What this Mac is called when it has no name of its own.
    private static let unnamedMachine = "Mac"

    /// The product this store licenses.
    public let product: LicensedProduct

    /// Seam: tests script the network. The completion runs on the main queue.
    public var transport: Transport = LicenseStore.send

    /// Seam: tests script the keychain read. A test run never reads the real one.
    public var readActivation: () -> Activation?

    /// Seam: tests script the keychain write. A test run never writes the real one.
    public var writeActivation: (Activation?) -> Void

    /// Seam: the identifier this Mac's seat is tied to.
    public var machineIdentifier: () -> String

    /// Seam: the name the server files this Mac's seat under.
    public var machineName: () -> String = { Host.current().localizedName ?? LicenseStore.unnamedMachine }

    /// The one answer the trial gate needs.
    public var isActivated: Bool { readActivation() != nil }

    /// Makes a store with the real network and keychain; tests swap the seams.
    ///
    /// - Parameters:
    ///   - product: The product this store licenses.
    ///   - defaults: Where this Mac's seat identifier is remembered.
    ///   - keychain: The keychain calls the activation is kept with.
    ///   - log: Told about anything that could not be read or saved.
    public init(product: LicensedProduct, defaults: UserDefaults = .standard,
                keychain: KeychainItem.Operations = .system, log: @escaping LicensingLog = { _ in }) {
        let storage = ActivationKeychain(service: product.storage.keychainService, operations: keychain, log: log)
        let identifier = MachineIdentifier(defaultsKey: product.storage.machineIdentifierKey)

        self.product = product
        readActivation = { Self.readOutsideTests(storage) }
        writeActivation = { Self.writeOutsideTests($0, to: storage) }
        machineIdentifier = { identifier.value(in: defaults) }
    }

    /// Activates a key against the server and remembers the instance.
    ///
    /// - Parameters:
    ///   - key: The key as typed or pasted; surrounding space is forgiven.
    ///   - completion: Called once with success, or with why the key was not activated.
    public func activate(key: String, completion: @escaping (Result<Void, ActivationError>) -> Void) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)

        let body = [
            Field.licenseKey: trimmed,
            Field.instanceName: machineName(),
            Field.instanceID: machineIdentifier(),
        ]

        request(Endpoint.activate, body: body) { [weak self] json in
            guard let self else {
                return
            }

            completion(self.recordActivation(of: trimmed, answer: json))
        }
    }

    /// Revalidates the remembered activation when the store can be reached.
    /// Only an explicit verdict changes anything; silence keeps the cache.
    ///
    /// - Parameter completion: Called once with whether the install is still licensed.
    public func revalidateRemembered(completion: @escaping (Bool) -> Void = { _ in }) {
        guard let activation = readActivation() else {
            completion(false)

            return
        }

        let body = [
            Field.licenseKey: activation.key,
            Field.instanceID: activation.instanceID,
        ]

        request(Endpoint.validate, body: body) { [weak self] json in
            guard let isValid = json?[Field.valid] as? Bool else {
                // Unreachable — the cached activation stands.
                completion(true)

                return
            }

            if !isValid {
                self?.writeActivation(nil)
            }

            completion(isValid)
        }
    }

    /// Forgets the activation (for support cases and machine moves).
    public func deactivate() {
        writeActivation(nil)
    }

    // MARK: - Answers

    /// Reads the server's answer to an activation and remembers a success.
    ///
    /// - Parameters:
    ///   - key: The key that was sent.
    ///   - json: The server's answer, or nil when there was none.
    /// - Returns: Success, or why the key was not activated.
    private func recordActivation(of key: String, answer json: [String: Any]?) -> Result<Void, ActivationError> {
        guard let json else {
            return .failure(.unreachable)
        }

        guard (json[Field.activated] as? Bool) == true,
              let instance = json[Field.instance] as? [String: Any],
              let instanceID = instance[Field.identifier] as? String
        else {
            let reason = json[Field.error] as? String ?? Self.unexplainedRefusalReason

            return .failure(.refused(reason: reason))
        }

        writeActivation(Activation(key: key, instanceID: instanceID))

        return .success(())
    }

    // MARK: - HTTP

    /// Posts a form to one of the server's endpoints.
    ///
    /// - Parameters:
    ///   - endpoint: The path component under the API base.
    ///   - body: The fields to send.
    ///   - completion: Called once with the answer's JSON object, or nil when
    ///     the request failed or the answer was not a JSON object.
    private func request(_ endpoint: String, body: [String: String],
                         completion: @escaping ([String: Any]?) -> Void) {
        var urlRequest = URLRequest(url: product.store.licenseAPIBaseURL.appendingPathComponent(endpoint))
        urlRequest.httpMethod = HTTP.postMethod
        urlRequest.setValue(HTTP.jsonContentType, forHTTPHeaderField: HTTP.acceptHeader)
        urlRequest.setValue(HTTP.formContentType, forHTTPHeaderField: HTTP.contentTypeHeader)
        urlRequest.httpBody = FormEncoding.body(from: body)

        transport(urlRequest) { answer, error in
            completion(Self.jsonObject(from: answer, error: error))
        }
    }

    /// Reads a response as a JSON object.
    ///
    /// - Parameters:
    ///   - answer: The response body, if any.
    ///   - error: The transport's error, if any.
    /// - Returns: The object, or nil for a failed request or any other body.
    private static func jsonObject(from answer: Data?, error: Error?) -> [String: Any]? {
        guard error == nil, let answer else {
            return nil
        }

        return (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any]
    }

    /// The real transport: a URL session request answered on the main queue.
    ///
    /// - Parameters:
    ///   - request: The request to send.
    ///   - completion: Called once, on the main queue, with the body and any error.
    private static func send(_ request: URLRequest, completion: @escaping (Data?, Error?) -> Void) {
        let task = URLSession.shared.dataTask(with: request) { answer, _, error in
            DispatchQueue.main.async { completion(answer, error) }
        }

        task.resume()
    }

    // MARK: - Keychain

    /// Reads the remembered activation, except in a test run.
    ///
    /// - Parameter storage: The keychain entry the activation is kept in.
    /// - Returns: The activation, or nil when none is stored or this is a test run.
    private static func readOutsideTests(_ storage: ActivationKeychain) -> Activation? {
        guard !RuntimeEnvironment.isRunningTests else {
            return nil
        }

        return storage.read()
    }

    /// Stores or forgets the activation, except in a test run.
    ///
    /// - Parameters:
    ///   - activation: The activation to remember, or nil to forget it.
    ///   - storage: The keychain entry the activation is kept in.
    private static func writeOutsideTests(_ activation: Activation?, to storage: ActivationKeychain) {
        guard !RuntimeEnvironment.isRunningTests else {
            return
        }

        storage.write(activation)
    }
}

/// The keychain entry a license activation is kept in, as JSON.
struct ActivationKeychain {
    private let item: KeychainItem
    private let log: LicensingLog

    /// - Parameters:
    ///   - service: The product's keychain service.
    ///   - operations: The keychain calls to use.
    ///   - log: Told about anything that could not be read or saved.
    init(service: String, operations: KeychainItem.Operations, log: @escaping LicensingLog) {
        item = KeychainItem(service: service, account: LicenseStore.keychainAccount,
                            operations: operations, log: log)
        self.log = log
    }

    /// Reads the remembered activation.
    ///
    /// - Returns: The activation, or nil when none is stored or it cannot be read.
    func read() -> LicenseStore.Activation? {
        guard let stored = item.read() else {
            return nil
        }

        guard let activation = try? JSONDecoder().decode(LicenseStore.Activation.self, from: stored) else {
            log("license: the stored activation could not be read; treating as unlicensed")

            return nil
        }

        return activation
    }

    /// Stores the activation, or removes it.
    ///
    /// - Parameter activation: The activation to remember, or nil to forget it.
    func write(_ activation: LicenseStore.Activation?) {
        guard let activation else {
            item.write(nil)

            return
        }

        guard let encoded = try? JSONEncoder().encode(activation) else {
            // An activation that cannot be written must not leave an older
            // one standing in its place.
            log("license: could not encode the activation; it was not saved")
            item.write(nil)

            return
        }

        item.write(encoded)
    }
}
