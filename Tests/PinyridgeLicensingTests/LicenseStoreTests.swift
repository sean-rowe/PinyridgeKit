import XCTest
@testable import PinyridgeLicensing

final class LicenseStoreTests: XCTestCase {
    private static let suiteName = "pinyridge.tests.store"

    private var store: LicenseStore?
    private var remembered: LicenseStore.Activation?
    private var requests: [URLRequest] = []
    private var defaults: UserDefaults?

    /// Clears what the previous test remembered and sent.
    override func setUpWithError() throws {
        remembered = nil
        requests = []
        defaults = try ScratchDefaults.make(Self.suiteName)
    }

    /// Leaves no defaults behind.
    override func tearDown() {
        defaults?.removePersistentDomain(forName: Self.suiteName)
        store = nil
    }

    /// Makes a store whose keychain is a variable and whose network is scripted.
    ///
    /// - Parameters:
    ///   - product: The product to license; Tack when nil.
    ///   - answer: The server's JSON answer, or nil for no connection.
    /// - Returns: The store.
    /// - Throws: When the product or the answer cannot be built.
    @discardableResult
    private func makeStore(product: LicensedProduct? = nil, answer: [String: Any]?) throws -> LicenseStore {
        let made = LicenseStore(product: try product ?? .tackForTesting(), defaults: try XCTUnwrap(defaults))
        let body = try answer.map { try JSONSerialization.data(withJSONObject: $0) }
        made.readActivation = { [self] in remembered }
        made.writeActivation = { [self] in remembered = $0 }
        made.machineName = { "Test Mac" }

        made.transport = { [self] request, completion in
            requests.append(request)
            completion(body, body == nil ? URLError(.notConnectedToInternet) : nil)
        }

        store = made

        return made
    }

    /// Activates a key and hands back the outcome.
    ///
    /// - Parameters:
    ///   - key: The key to activate.
    ///   - store: The store to activate it with.
    /// - Returns: The outcome, or nil if the store never answered.
    private func activate(_ key: String, with store: LicenseStore) -> Result<Void, LicenseStore.ActivationError>? {
        var outcome: Result<Void, LicenseStore.ActivationError>?
        store.activate(key: key) { outcome = $0 }

        return outcome
    }

    /// The fields of the form body a request carried, decoded.
    ///
    /// - Parameter request: The request the store sent.
    /// - Returns: The parameter names and their decoded values.
    private func formFields(of request: URLRequest) -> [String: String] {
        let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        var fields: [String: String] = [:]

        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            fields[String(parts[0])] = parts.count > 1 ? String(parts[1]).removingPercentEncoding : ""
        }

        return fields
    }

    // MARK: - Tack's scenarios

    /// A valid key activates against the server and is remembered.
    func testValidKeyActivatesAndIsRemembered() throws {
        let store = try makeStore(answer: [
            "activated": true,
            "instance": ["id": "instance-abc123", "name": "Test Mac"],
            "meta": ["store_id": 4242, "product_id": 777],
        ])

        guard case .success = activate("ABCD-1234", with: store) else {
            return XCTFail("activation should succeed")
        }

        XCTAssertEqual(remembered, LicenseStore.Activation(key: "ABCD-1234", instanceID: "instance-abc123"),
                       "the instance id is what validate needs later")
        XCTAssertTrue(store.isActivated)
    }

    /// An invalid key is refused with the server's reason and nothing is remembered.
    func testInvalidKeyIsRefusedWithTheStoresReason() throws {
        let store = try makeStore(answer: ["activated": false, "error": "license_key not found"])

        guard case .failure(let error) = activate("NOPE-0000", with: store) else {
            return XCTFail("activation should fail")
        }

        XCTAssertEqual(error, .refused(reason: "license_key not found"))
        XCTAssertNil(remembered)
        XCTAssertFalse(store.isActivated)
    }

    /// A remembered activation survives a server that cannot be reached.
    func testRememberedActivationWorksOffline() throws {
        let store = try makeStore(answer: nil)
        remembered = LicenseStore.Activation(key: "ABCD-1234", instanceID: "instance-abc123")
        var isStillLicensed: Bool?

        store.revalidateRemembered { isStillLicensed = $0 }

        XCTAssertEqual(isStillLicensed, true, "no network must never cost anyone their license")
        XCTAssertNotNil(remembered)
        XCTAssertTrue(store.isActivated)
    }

    // MARK: - Activation

    /// With no answer from the server the activation is unreachable, not refused.
    func testActivationWithoutAnAnswerIsUnreachable() throws {
        let store = try makeStore(answer: nil)

        guard case .failure(let error) = activate("ABCD-1234", with: store) else {
            return XCTFail("activation should fail")
        }

        XCTAssertEqual(error, .unreachable)
        XCTAssertNil(remembered)
    }

    /// A refusal without a reason gets the stock one.
    func testUnexplainedRefusalHasAReason() throws {
        let store = try makeStore(answer: ["activated": false])

        guard case .failure(let error) = activate("ABCD-1234", with: store) else {
            return XCTFail("activation should fail")
        }

        XCTAssertEqual(error, .refused(reason: "the store refused this key"))
    }

    /// An acceptance that names no instance is not an activation.
    func testAcceptanceWithoutAnInstanceIsRefused() throws {
        let store = try makeStore(answer: ["activated": true])

        guard case .failure = activate("ABCD-1234", with: store) else {
            return XCTFail("activation should fail")
        }

        XCTAssertNil(remembered)
    }

    /// The activate request is a form post to Tack's endpoint with Tack's field names.
    func testActivateRequestShape() throws {
        let store = try makeStore(answer: ["activated": true, "instance": ["id": "seat"]])
        store.machineIdentifier = { "machine-1" }

        _ = activate("  TACK-ABCD-EFGH-JKMN \n", with: store)

        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://tack.pinyridgelabs.com/api/licenses/activate")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")

        XCTAssertEqual(formFields(of: request), [
            "license_key": "TACK-ABCD-EFGH-JKMN",
            "instance_name": "Test Mac",
            "instance_id": "machine-1",
        ])

        XCTAssertEqual(remembered?.key, "TACK-ABCD-EFGH-JKMN", "the key is remembered trimmed")
    }

    /// A computer name with form separators in it stays one parameter.
    func testMachineNameCannotSplitTheForm() throws {
        let store = try makeStore(answer: ["activated": true, "instance": ["id": "seat"]])
        store.machineName = { "Work & Home = 1+1" }

        _ = activate("ABCD-1234", with: store)

        let request = try XCTUnwrap(requests.first)
        let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        XCTAssertTrue(body.contains("instance_name=Work%20%26%20Home%20%3D%201%2B1"), body)
        XCTAssertEqual(formFields(of: request).count, 3)
    }

    /// Zones' store talks to Zones' server.
    func testZonesStoreUsesItsOwnServer() throws {
        let store = try makeStore(product: .zonesForTesting(), answer: ["activated": true, "instance": ["id": "seat"]])

        _ = activate("ZONES-ABCD-EFGH-JKMN", with: store)

        XCTAssertEqual(requests.first?.url?.absoluteString, "https://zones.pinyridgelabs.com/api/licenses/activate")
    }

    // MARK: - Revalidation

    /// With nothing remembered there is nothing to validate and nothing is sent.
    func testRevalidatingWithoutAnActivationSendsNothing() throws {
        let store = try makeStore(answer: ["valid": true])
        var isStillLicensed: Bool?

        store.revalidateRemembered { isStillLicensed = $0 }

        XCTAssertEqual(isStillLicensed, false)
        XCTAssertTrue(requests.isEmpty)
    }

    /// A valid verdict keeps the activation, and the request names the seat.
    func testValidVerdictKeepsTheActivation() throws {
        let store = try makeStore(answer: ["valid": true])
        remembered = LicenseStore.Activation(key: "ABCD-1234", instanceID: "instance-abc123")
        var isStillLicensed: Bool?

        store.revalidateRemembered { isStillLicensed = $0 }

        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(isStillLicensed, true)
        XCTAssertNotNil(remembered)
        XCTAssertEqual(request.url?.absoluteString, "https://tack.pinyridgelabs.com/api/licenses/validate")
        XCTAssertEqual(formFields(of: request), ["license_key": "ABCD-1234", "instance_id": "instance-abc123"])
    }

    /// Only an explicit "not valid" forgets the activation.
    func testInvalidVerdictForgetsTheActivation() throws {
        let store = try makeStore(answer: ["valid": false])
        remembered = LicenseStore.Activation(key: "ABCD-1234", instanceID: "instance-abc123")
        var isStillLicensed: Bool?

        store.revalidateRemembered { isStillLicensed = $0 }

        XCTAssertEqual(isStillLicensed, false)
        XCTAssertNil(remembered)
    }

    /// An answer that gives no verdict leaves the activation alone.
    func testAnswerWithoutAVerdictKeepsTheActivation() throws {
        let store = try makeStore(answer: ["error": "server on fire"])
        remembered = LicenseStore.Activation(key: "ABCD-1234", instanceID: "instance-abc123")
        var isStillLicensed: Bool?

        store.revalidateRemembered { isStillLicensed = $0 }

        XCTAssertEqual(isStillLicensed, true)
        XCTAssertNotNil(remembered)
    }

    /// Deactivating forgets the activation without asking the server.
    func testDeactivateForgetsLocally() throws {
        let store = try makeStore(answer: nil)
        remembered = LicenseStore.Activation(key: "ABCD-1234", instanceID: "instance-abc123")

        store.deactivate()

        XCTAssertNil(remembered)
        XCTAssertTrue(requests.isEmpty)
    }

    // MARK: - Machine identifier

    /// The identifier is made up once, kept under the product's key, and reused.
    func testMachineIdentifierIsStoredUnderTheProductsKey() throws {
        let defaults = try XCTUnwrap(defaults)
        let store = try makeStore(answer: nil)

        let first = store.machineIdentifier()

        XCTAssertFalse(first.isEmpty)
        XCTAssertEqual(defaults.string(forKey: "Tack.MachineIdentifier"), first)
        XCTAssertEqual(store.machineIdentifier(), first)
        XCTAssertEqual(MachineIdentifier(defaultsKey: "Tack.MachineIdentifier").value(in: defaults), first)
    }

    /// An identifier already stored is the one sent; an empty one is replaced.
    func testExistingMachineIdentifierIsKept() throws {
        let defaults = try XCTUnwrap(defaults)
        let identifier = MachineIdentifier(defaultsKey: "Tack.MachineIdentifier")
        defaults.set("already-here", forKey: "Tack.MachineIdentifier")

        XCTAssertEqual(identifier.value(in: defaults), "already-here")

        defaults.set("", forKey: "Tack.MachineIdentifier")

        XCTAssertFalse(identifier.value(in: defaults).isEmpty)
    }

    // MARK: - Keychain

    /// The activation is stored as JSON of key and instanceID under Tack's names.
    func testActivationIsStoredAsJSONUnderTacksNames() throws {
        let keychain = FakeKeychain()
        let storage = ActivationKeychain(service: try LicensedProduct.tackForTesting().storage.keychainService,
                                         operations: keychain.operations, log: { _ in })

        storage.write(LicenseStore.Activation(key: "TACK-ABCD-EFGH-JKMN", instanceID: "instance-abc123"))

        let stored = try XCTUnwrap(keychain.value(service: "com.pinyridgelabs.Tack", account: "license-activation"))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: stored) as? [String: String])
        XCTAssertEqual(object, ["key": "TACK-ABCD-EFGH-JKMN", "instanceID": "instance-abc123"])
        XCTAssertEqual(keychain.calls, ["update", "add"])
    }

    /// An activation written by the shipped app reads back.
    func testActivationWrittenByTheShippedAppIsRead() throws {
        let keychain = FakeKeychain()
        let shipped = Data(#"{"key":"TACK-ABCD-EFGH-JKMN","instanceID":"instance-abc123"}"#.utf8)
        keychain.seed(shipped, service: "com.pinyridgelabs.Tack", account: "license-activation")
        let storage = ActivationKeychain(service: "com.pinyridgelabs.Tack", operations: keychain.operations, log: { _ in })

        XCTAssertEqual(storage.read(),
                       LicenseStore.Activation(key: "TACK-ABCD-EFGH-JKMN", instanceID: "instance-abc123"))
    }

    /// Forgetting removes the entry; bytes that are not an activation read as none and are logged.
    func testForgettingAndUnreadableActivation() {
        let keychain = FakeKeychain()
        var logged: [String] = []
        let storage = ActivationKeychain(service: "com.pinyridgelabs.Tack", operations: keychain.operations,
                                         log: { logged.append($0) })
        keychain.seed(Data("not json".utf8), service: "com.pinyridgelabs.Tack", account: "license-activation")

        XCTAssertNil(storage.read())
        XCTAssertEqual(logged.count, 1)

        storage.write(nil)

        XCTAssertNil(keychain.value(service: "com.pinyridgelabs.Tack", account: "license-activation"))
    }

    /// A store nobody scripted must not reach the keychain from a test run.
    func testUnscriptedStoreNeverTouchesTheKeychainUnderTests() throws {
        let keychain = FakeKeychain()
        let unscripted = LicenseStore(product: try .tackForTesting(), defaults: try XCTUnwrap(defaults),
                                      keychain: keychain.operations)

        XCTAssertFalse(unscripted.isActivated)
        unscripted.deactivate()
        unscripted.writeActivation(LicenseStore.Activation(key: "K", instanceID: "I"))

        XCTAssertTrue(keychain.calls.isEmpty)
    }

    // MARK: - Form encoding

    /// Everything but letters, digits and "-._~" is escaped.
    func testFormEncodingEscapesSeparators() {
        XCTAssertEqual(FormEncoding.encodedPair(name: "instance_name", value: "Work & Home"),
                       "instance_name=Work%20%26%20Home")
        XCTAssertEqual(FormEncoding.encodedPair(name: "k", value: "a+b=c;d$e,f"), "k=a%2Bb%3Dc%3Bd%24e%2Cf")
        XCTAssertEqual(FormEncoding.encodedPair(name: "k", value: "TACK-ab.c_d~9"), "k=TACK-ab.c_d~9")
    }

    /// A body joins its pairs with "&".
    func testFormBodyJoinsPairs() {
        XCTAssertEqual(FormEncoding.body(from: ["only": "one"]), Data("only=one".utf8))

        let body = String(data: FormEncoding.body(from: ["a": "1", "b": "2"]) ?? Data(), encoding: .utf8) ?? ""
        XCTAssertEqual(Set(body.split(separator: "&").map(String.init)), ["a=1", "b=2"])
    }
}
