import XCTest
@testable import PinyridgeLicensing

final class KeychainItemTests: XCTestCase {
    private var keychain = FakeKeychain()
    private var logged: [String] = []

    /// Starts every test with an empty keychain and log.
    override func setUp() {
        keychain = FakeKeychain()
        logged = []
    }

    /// Makes the item under test.
    ///
    /// - Returns: An entry backed by the fake keychain.
    private func makeItem() -> KeychainItem {
        KeychainItem(service: "com.example.App", account: "entry",
                     operations: keychain.operations, log: { [self] in logged.append($0) })
    }

    /// A missing entry reads as nil and is not worth a log line.
    func testReadOfMissingEntryIsNilAndSilent() {
        XCTAssertNil(makeItem().read())
        XCTAssertTrue(logged.isEmpty)
    }

    /// The read names the entry by class, service and account and asks for its bytes.
    func testReadQueriesByServiceAndAccount() throws {
        keychain.seed(Data("stored".utf8), service: "com.example.App", account: "entry")

        XCTAssertEqual(makeItem().read(), Data("stored".utf8))

        let query = try XCTUnwrap(keychain.queries.first)
        XCTAssertEqual(query[kSecClass as String] as? String, kSecClassGenericPassword as String)
        XCTAssertEqual(query[kSecAttrService as String] as? String, "com.example.App")
        XCTAssertEqual(query[kSecAttrAccount as String] as? String, "entry")
        XCTAssertEqual(query[kSecReturnData as String] as? Bool, true)
        XCTAssertEqual(query.count, 4, "nothing else may narrow the query: existing entries must still match")
    }

    /// A refused read is nil and logged with the status.
    func testRefusedReadIsLogged() {
        keychain.forcedStatus = errSecInteractionNotAllowed

        XCTAssertNil(makeItem().read())
        XCTAssertEqual(logged, ["keychain: could not read entry: status \(errSecInteractionNotAllowed)"])
    }

    /// A first write tries to update, finds nothing, and adds.
    func testFirstWriteUpdatesThenAdds() {
        XCTAssertTrue(makeItem().write(Data("one".utf8)))

        XCTAssertEqual(keychain.calls, ["update", "add"])
        XCTAssertEqual(keychain.value(service: "com.example.App", account: "entry"), Data("one".utf8))
    }

    /// A later write updates in place: no delete, no add.
    func testLaterWriteOnlyUpdates() {
        keychain.seed(Data("one".utf8), service: "com.example.App", account: "entry")

        XCTAssertTrue(makeItem().write(Data("two".utf8)))

        XCTAssertEqual(keychain.calls, ["update"])
        XCTAssertEqual(keychain.value(service: "com.example.App", account: "entry"), Data("two".utf8))
    }

    /// Writing nil removes the entry.
    func testWritingNilRemoves() {
        keychain.seed(Data("one".utf8), service: "com.example.App", account: "entry")

        XCTAssertTrue(makeItem().write(nil))

        XCTAssertEqual(keychain.calls, ["delete"])
        XCTAssertNil(keychain.value(service: "com.example.App", account: "entry"))
    }

    /// Removing an entry that is not there still counts as removed.
    func testRemovingMissingEntrySucceedsSilently() {
        XCTAssertTrue(makeItem().write(nil))
        XCTAssertTrue(logged.isEmpty)
    }

    /// A refused write reports failure and logs it.
    func testRefusedWriteIsLogged() {
        keychain.forcedStatus = errSecAuthFailed

        XCTAssertFalse(makeItem().write(Data("one".utf8)))
        XCTAssertEqual(logged, ["keychain: could not update entry: status \(errSecAuthFailed)"])
    }

    /// A refused removal reports failure and logs it.
    func testRefusedRemovalIsLogged() {
        keychain.forcedStatus = errSecAuthFailed

        XCTAssertFalse(makeItem().write(nil))
        XCTAssertEqual(logged, ["keychain: could not remove entry: status \(errSecAuthFailed)"])
    }

    /// A read result carries what it was made with.
    func testReadResultCarriesItsValues() {
        let result = KeychainItem.ReadResult(status: errSecSuccess, value: Data("x".utf8))

        XCTAssertEqual(result.status, errSecSuccess)
        XCTAssertEqual(result.value, Data("x".utf8))
    }
}
