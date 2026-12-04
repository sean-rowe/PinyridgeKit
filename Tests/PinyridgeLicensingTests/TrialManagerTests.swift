import XCTest
@testable import PinyridgeLicensing

final class TrialManagerTests: XCTestCase {
    private static let suiteName = "pinyridge.tests.trial"
    private static let launchDate = Date(timeIntervalSince1970: 1_770_000_000)

    private var defaults: UserDefaults?
    private var keychainAnchor: Date?
    private var readNow = TrialManagerTests.launchDate
    private var storedActivation: LicenseStore.Activation?

    /// Starts every test on a machine that has never run the product.
    override func setUpWithError() throws {
        defaults = try ScratchDefaults.make(Self.suiteName)
        keychainAnchor = nil
        readNow = Self.launchDate
        storedActivation = nil
    }

    /// Leaves no defaults behind.
    override func tearDown() {
        defaults?.removePersistentDomain(forName: Self.suiteName)
    }

    /// A date some days before the launch date.
    ///
    /// - Parameter days: How many days before; negative for after.
    /// - Returns: The date.
    /// - Throws: When the calendar cannot make the date.
    private func date(daysAgo days: Int) throws -> Date {
        try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -days, to: Self.launchDate))
    }

    /// Makes a trial with a scripted clock, defaults, keychain and license.
    ///
    /// - Parameters:
    ///   - product: The product on trial; Tack when nil.
    ///   - anchorDaysAgo: When the trial began, or nil for a fresh machine.
    ///   - inKeychain: Whether the anchor is in the keychain rather than defaults.
    /// - Returns: The trial.
    /// - Throws: When the product or the dates cannot be built.
    private func makeTrial(product: LicensedProduct? = nil, anchorDaysAgo: Int?,
                           inKeychain: Bool = true) throws -> TrialManager {
        let product = try product ?? .tackForTesting()
        let defaults = try XCTUnwrap(defaults)
        let store = LicenseStore(product: product, defaults: defaults)
        store.readActivation = { [self] in storedActivation }
        store.writeActivation = { [self] in storedActivation = $0 }

        let trial = TrialManager(product: product, licenseStore: store)
        trial.defaults = defaults
        trial.now = { [self] in readNow }
        trial.readKeychainAnchor = { [self] in keychainAnchor }
        trial.writeKeychainAnchor = { [self] in keychainAnchor = $0 }

        guard let anchorDaysAgo else {
            return trial
        }

        let anchor = try date(daysAgo: anchorDaysAgo)

        if inKeychain {
            keychainAnchor = anchor
        } else {
            defaults.set(anchor, forKey: product.storage.trialAnchorKey)
        }

        return trial
    }

    // MARK: - Tack's scenarios

    /// A fresh install starts a fourteen day trial.
    func testFreshInstallStartsAFourteenDayTrial() throws {
        let trial = try makeTrial(anchorDaysAgo: nil)

        XCTAssertEqual(trial.state, .trial(daysRemaining: 14))
        XCTAssertTrue(trial.canUseProduct)
        XCTAssertEqual(keychainAnchor, Self.launchDate, "the first read should anchor the clock in the keychain")
        XCTAssertEqual(defaults?.object(forKey: "TackTrialAnchor") as? Date, Self.launchDate)
    }

    /// The trial anchor survives reinstalling the app.
    func testAnchorSurvivesReinstalling() throws {
        let trial = try makeTrial(anchorDaysAgo: 5)

        XCTAssertEqual(trial.state, .trial(daysRemaining: 9),
                       "five days gone from fourteen leaves nine — a reinstall buys nothing")
        XCTAssertNotNil(defaults?.object(forKey: "TackTrialAnchor"),
                        "the keychain copy should heal the wiped defaults")
    }

    /// An expired trial closes the gate.
    func testExpiredTrialClosesTheGate() throws {
        let trial = try makeTrial(anchorDaysAgo: 15)

        XCTAssertEqual(trial.state, .trialExpired)
        XCTAssertFalse(trial.canUseProduct)
    }

    /// A licensed install never counts trial days.
    func testLicensedInstallNeverCountsTrialDays() throws {
        let trial = try makeTrial(anchorDaysAgo: 100)
        trial.isLicensed = { true }

        XCTAssertEqual(trial.state, .licensed)
        XCTAssertTrue(trial.canUseProduct)
        XCTAssertNil(trial.menuLine)
        XCTAssertEqual(defaults?.integer(forKey: "TackTrialDaysUsed"), 0, "a license short-circuits the count")
    }

    /// The menu shows how many trial days remain.
    func testMenuShowsDaysRemaining() throws {
        let trial = try makeTrial(anchorDaysAgo: 4)

        XCTAssertEqual(trial.menuLine, "Trial: 10 days left")
    }

    /// Winding the clock back does not extend the trial.
    func testFutureAnchorBuysNoExtraTrial() throws {
        // What setting the system date back looks like from here: the anchor
        // was written before the change, so it now sits ahead of "now".
        let trial = try makeTrial(anchorDaysAgo: -30)

        XCTAssertEqual(trial.state, .trial(daysRemaining: 14),
                       "a clock set backwards must not buy more trial than the trial is")
    }

    /// Winding the clock back does not revive an expired trial.
    func testWindingTheClockBackDoesNotReviveAnExpiredTrial() throws {
        let trial = try makeTrial(anchorDaysAgo: 15)
        XCTAssertEqual(trial.state, .trialExpired)

        // Days already spent are recorded as they are spent, so winding the
        // date back cannot un-spend them.
        readNow = try date(daysAgo: 365)

        XCTAssertEqual(trial.state, .trialExpired)
        XCTAssertFalse(trial.canUseProduct)
        XCTAssertEqual(defaults?.integer(forKey: "TackTrialDaysUsed"), 15)
    }

    // MARK: - Anchor

    /// An anchor only in defaults is copied to the keychain.
    func testDefaultsAnchorHealsTheKeychain() throws {
        let trial = try makeTrial(anchorDaysAgo: 3, inKeychain: false)

        XCTAssertEqual(trial.state, .trial(daysRemaining: 11))
        XCTAssertEqual(keychainAnchor, try date(daysAgo: 3))
    }

    /// When the two copies disagree the older one governs and replaces the newer.
    func testOlderAnchorWins() throws {
        let trial = try makeTrial(anchorDaysAgo: 2, inKeychain: false)
        keychainAnchor = try date(daysAgo: 6)

        XCTAssertEqual(trial.state, .trial(daysRemaining: 8))
        XCTAssertEqual(defaults?.object(forKey: "TackTrialAnchor") as? Date, try date(daysAgo: 6))

        keychainAnchor = try date(daysAgo: 1)

        XCTAssertEqual(trial.state, .trial(daysRemaining: 8))
        XCTAssertEqual(keychainAnchor, try date(daysAgo: 6))
    }

    /// The last day of the trial is still a trial; the day after is not.
    func testTrialEndsAfterItsLastDay() throws {
        XCTAssertEqual(try makeTrial(anchorDaysAgo: 13).state, .trial(daysRemaining: 1))

        try setUpWithError()

        XCTAssertEqual(try makeTrial(anchorDaysAgo: 14).state, .trialExpired)
    }

    /// Zones keeps its clock under its own names.
    func testZonesUsesItsOwnDefaultsKeys() throws {
        let trial = try makeTrial(product: .zonesForTesting(), anchorDaysAgo: 5)

        XCTAssertEqual(trial.state, .trial(daysRemaining: 9))
        XCTAssertNotNil(defaults?.object(forKey: "ZonesTrialAnchor"))
        XCTAssertEqual(defaults?.integer(forKey: "ZonesTrialDaysUsed"), 5)
        XCTAssertNil(defaults?.object(forKey: "TackTrialAnchor"))
    }

    // MARK: - Menu line

    /// Tack's menu lines, word for word, price included.
    func testTackMenuLines() throws {
        let trial = try makeTrial(anchorDaysAgo: nil)

        XCTAssertEqual(trial.trialMenuLine(daysRemaining: 14), "Trial: 14 days left")
        XCTAssertEqual(trial.trialMenuLine(daysRemaining: 4), "Trial: 4 days left")
        XCTAssertEqual(trial.trialMenuLine(daysRemaining: 3), "Trial: 3 days left — Buy Tack ($19.99)…")
        XCTAssertEqual(trial.trialMenuLine(daysRemaining: 2), "Trial: 2 days left — Buy Tack ($19.99)…")
        XCTAssertEqual(trial.trialMenuLine(daysRemaining: 1), "Trial ends tomorrow — Buy Tack ($19.99)…")
    }

    /// Tack's expired line quotes the price.
    func testTackExpiredMenuLine() throws {
        XCTAssertEqual(try makeTrial(anchorDaysAgo: 20).menuLine, "Trial expired — Buy Tack ($19.99)…")
    }

    /// Zones' menu lines quote no price.
    func testZonesMenuLines() throws {
        let trial = try makeTrial(product: .zonesForTesting(), anchorDaysAgo: 20)

        XCTAssertEqual(trial.menuLine, "Trial expired — Buy Zones…")
        XCTAssertEqual(trial.trialMenuLine(daysRemaining: 1), "Trial ends tomorrow — Buy Zones…")
        XCTAssertEqual(trial.trialMenuLine(daysRemaining: 3), "Trial: 3 days left — Buy Zones…")
        XCTAssertEqual(trial.trialMenuLine(daysRemaining: 9), "Trial: 9 days left")
    }

    // MARK: - License and development builds

    /// Unless a test says otherwise, the license store's activation answers.
    func testLicenseStoreAnswersIsLicensed() throws {
        let trial = try makeTrial(anchorDaysAgo: 100)
        XCTAssertEqual(trial.state, .trialExpired)

        storedActivation = LicenseStore.Activation(key: "K", instanceID: "I")

        XCTAssertEqual(trial.state, .licensed)
    }

    /// A product that exempts development builds reads as licensed in one.
    func testDevelopmentBuildIsExemptWhenTheProductAsks() throws {
        let trial = try makeTrial(product: .zonesForTesting(exemptsDevelopmentBuilds: true), anchorDaysAgo: 100)
        XCTAssertEqual(trial.state, .trialExpired, "a test run is never a development build")

        trial.isDevelopmentBuild = { true }

        XCTAssertEqual(trial.state, .licensed)
        XCTAssertTrue(trial.canUseProduct)
    }

    /// A product that does not ask — Tack — gets no exemption, even in a development build.
    func testDevelopmentBuildIsNotExemptByDefault() throws {
        let trial = try makeTrial(anchorDaysAgo: 100)
        trial.isDevelopmentBuild = { true }

        XCTAssertEqual(trial.state, .trialExpired)
    }

    // MARK: - Keychain

    /// The anchor is stored as the text of its seconds since 1970 under Tack's names.
    func testAnchorIsStoredAsTextUnderTacksNames() throws {
        let keychain = FakeKeychain()
        let storage = TrialAnchorKeychain(service: try LicensedProduct.tackForTesting().storage.keychainService,
                                          operations: keychain.operations, log: { _ in })

        storage.write(Self.launchDate)

        XCTAssertEqual(keychain.value(service: "com.pinyridgelabs.Tack", account: "trial-anchor"),
                       Data("1770000000.0".utf8))
        XCTAssertEqual(keychain.calls, ["update", "add"])
        XCTAssertEqual(storage.read(), Self.launchDate)
    }

    /// A fractional anchor comes back as the same instant.
    func testFractionalAnchorRoundTrips() {
        let keychain = FakeKeychain()
        let storage = TrialAnchorKeychain(service: "com.pinyridgelabs.Tack", operations: keychain.operations, log: { _ in })
        let anchor = Date(timeIntervalSince1970: 1_770_000_000.123456)

        storage.write(anchor)

        XCTAssertEqual(storage.read(), anchor)
    }

    /// What Zones has written so far — JSONEncoder's output for a Double — still reads.
    func testAnchorWrittenByZonesAsJSONIsRead() throws {
        let keychain = FakeKeychain()
        let storage = TrialAnchorKeychain(service: "com.pinyridgelabs.Zones", operations: keychain.operations, log: { _ in })

        for interval in [1_770_000_000.0, 1_770_000_000.123456, 789_012_345.678] {
            let written = try JSONEncoder().encode(interval)
            keychain.seed(written, service: "com.pinyridgelabs.Zones", account: "trial-anchor")

            XCTAssertEqual(storage.read(), Date(timeIntervalSince1970: interval),
                           String(data: written, encoding: .utf8) ?? "")
        }
    }

    /// Bytes that are not a number read as no anchor and are logged.
    func testUnreadableAnchorIsLogged() {
        let keychain = FakeKeychain()
        var logged: [String] = []
        let storage = TrialAnchorKeychain(service: "com.pinyridgelabs.Tack", operations: keychain.operations,
                                          log: { logged.append($0) })
        keychain.seed(Data("yesterday".utf8), service: "com.pinyridgelabs.Tack", account: "trial-anchor")

        XCTAssertNil(storage.read())
        XCTAssertEqual(logged, ["trial: the stored trial anchor could not be read"])
    }

    /// A trial nobody scripted must not reach the keychain from a test run.
    func testUnscriptedTrialNeverTouchesTheKeychainUnderTests() throws {
        let keychain = FakeKeychain()
        let product = try LicensedProduct.tackForTesting()
        let defaults = try XCTUnwrap(defaults)
        let store = LicenseStore(product: product, defaults: defaults, keychain: keychain.operations)
        let trial = TrialManager(product: product, licenseStore: store, keychain: keychain.operations)
        trial.defaults = defaults

        XCTAssertEqual(trial.state, .trial(daysRemaining: 14))
        XCTAssertTrue(keychain.calls.isEmpty)
    }
}
