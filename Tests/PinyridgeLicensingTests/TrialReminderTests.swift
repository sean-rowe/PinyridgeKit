import XCTest
@testable import PinyridgeLicensing

/// The scheduling decision is pure, so it is driven directly; delivery is
/// driven through the seams so nothing is ever posted.
final class TrialReminderTests: XCTestCase {
    private static let suiteName = "pinyridge.tests.reminder"

    private var defaults: UserDefaults?
    private var delivered: [TrialReminder.Moment] = []
    private var logged: [String] = []

    /// Starts every test with nothing sent.
    override func setUpWithError() throws {
        defaults = try ScratchDefaults.make(Self.suiteName)
        delivered = []
        logged = []
    }

    /// Leaves no defaults behind.
    override func tearDown() {
        defaults?.removePersistentDomain(forName: Self.suiteName)
    }

    /// Makes a reminder that believes it is bundled, is always allowed to
    /// notify, and records what it would have posted.
    ///
    /// - Parameter product: The product on trial; Tack when nil.
    /// - Returns: The reminder.
    /// - Throws: When the product cannot be built.
    private func makeReminder(product: LicensedProduct? = nil) throws -> TrialReminder {
        let reminder = TrialReminder(product: try product ?? .tackForTesting(), log: { [self] in logged.append($0) })
        reminder.isBundledApp = { true }
        reminder.authorize = { done in done(true) }
        reminder.post = { [self] in delivered.append($0) }

        return reminder
    }

    // MARK: - Tack's scenarios

    /// Nothing is said early in the trial.
    func testNothingIsSaidEarly() {
        XCTAssertNil(TrialReminder.moment(for: .trial(daysRemaining: 9)))
        XCTAssertNil(TrialReminder.moment(for: .trial(daysRemaining: 4)))
    }

    /// Three days out earns a warning.
    func testThreeDaysOutEarnsAWarning() {
        XCTAssertEqual(TrialReminder.moment(for: .trial(daysRemaining: 3)), .threeDaysLeft)
        XCTAssertEqual(TrialReminder.moment(for: .trial(daysRemaining: 2)), .threeDaysLeft)
    }

    /// The last day earns a sharper one.
    func testLastDayEarnsASharperOne() {
        XCTAssertEqual(TrialReminder.moment(for: .trial(daysRemaining: 1)), .oneDayLeft)
    }

    /// The day the trial ends is worth saying out loud.
    func testExpiryIsSaidOutLoud() {
        XCTAssertEqual(TrialReminder.moment(for: .trialExpired), .expired)
    }

    /// A licensed copy is never interrupted.
    func testLicensedCopyIsNeverInterrupted() throws {
        XCTAssertNil(TrialReminder.moment(for: .licensed))

        try makeReminder().check(state: .licensed, defaults: try XCTUnwrap(defaults))

        XCTAssertTrue(delivered.isEmpty)
    }

    /// A reminder already sent is not sent again.
    func testReminderAlreadySentIsNotSentAgain() throws {
        let defaults = try XCTUnwrap(defaults)
        defaults.set(["trial-1"], forKey: "TackTrialRemindersSent")

        try makeReminder().check(state: .trial(daysRemaining: 1), defaults: defaults)

        XCTAssertTrue(delivered.isEmpty, "the sent-set has to stop a repeat")
    }

    /// The notification centre is never touched without an app bundle.
    func testNothingIsDeliveredWithoutAnAppBundle() throws {
        // UNUserNotificationCenter.current() traps without one: this took the
        // whole test process down with SIGSEGV before it was guarded. The
        // real authorizer and poster are left in place here on purpose.
        let reminder = TrialReminder(product: try .tackForTesting())
        reminder.isBundledApp = { false }
        var isGranted: Bool?

        reminder.authorize { isGranted = $0 }
        reminder.post(.expired)
        reminder.check(state: .trialExpired, defaults: try XCTUnwrap(defaults))

        XCTAssertEqual(isGranted, false, "no bundle means no notification centre, and no crash")
        XCTAssertNil(defaults?.stringArray(forKey: "TackTrialRemindersSent"))
    }

    /// A test run has no app bundle, so an unscripted reminder is inert.
    func testTestRunnerIsNotABundledApp() throws {
        XCTAssertFalse(TrialReminder(product: try .tackForTesting()).isBundledApp())
    }

    /// Clicking a reminder takes the user to purchase.
    func testClickingAReminderOpensPurchase() throws {
        let reminder = try makeReminder()

        for identifier in ["trial-3", "trial-1", "trial-expired"] {
            var didBuy = false

            XCTAssertTrue(reminder.handleNotificationResponse(identifier: identifier) { didBuy = true })
            XCTAssertTrue(didBuy, "clicking the reminder must trigger buy/checkout")
        }
    }

    /// Unrelated notifications do not trigger purchase.
    func testUnrelatedNotificationDoesNotOpenPurchase() throws {
        var didBuy = false

        let wasHandled = try makeReminder().handleNotificationResponse(identifier: "unrelated-id") { didBuy = true }

        XCTAssertFalse(wasHandled, "unrelated notification ID should return false")
        XCTAssertFalse(didBuy, "unrelated notification must not trigger purchase")
    }

    // MARK: - Delivery

    /// A due reminder is posted once, recorded under the product's key, and logged.
    func testDueReminderIsDeliveredOnceAndRecorded() throws {
        let defaults = try XCTUnwrap(defaults)
        let reminder = try makeReminder()

        reminder.check(state: .trial(daysRemaining: 3), defaults: defaults)
        reminder.check(state: .trial(daysRemaining: 3), defaults: defaults)

        XCTAssertEqual(delivered, [.threeDaysLeft])
        XCTAssertEqual(defaults.stringArray(forKey: "TackTrialRemindersSent"), ["trial-3"])
        XCTAssertEqual(logged, ["trial reminder delivered: trial-3"])
    }

    /// Each moment is recorded beside the ones before it.
    func testLaterMomentsAreRecordedBesideEarlierOnes() throws {
        let defaults = try XCTUnwrap(defaults)
        let reminder = try makeReminder()

        reminder.check(state: .trial(daysRemaining: 3), defaults: defaults)
        reminder.check(state: .trial(daysRemaining: 1), defaults: defaults)
        reminder.check(state: .trialExpired, defaults: defaults)

        XCTAssertEqual(delivered, [.threeDaysLeft, .oneDayLeft, .expired])
        XCTAssertEqual(Set(defaults.stringArray(forKey: "TackTrialRemindersSent") ?? []),
                       ["trial-3", "trial-1", "trial-expired"])
    }

    /// Without permission nothing is posted and nothing is recorded.
    func testDeniedPermissionDeliversNothing() throws {
        let defaults = try XCTUnwrap(defaults)
        let reminder = try makeReminder()
        reminder.authorize = { done in done(false) }

        reminder.check(state: .trialExpired, defaults: defaults)

        XCTAssertTrue(delivered.isEmpty)
        XCTAssertNil(defaults.stringArray(forKey: "TackTrialRemindersSent"))
    }

    /// Whether to deliver depends only on the sent-set.
    func testShouldDeliver() {
        XCTAssertTrue(TrialReminder.shouldDeliver(.oneDayLeft, alreadySent: []))
        XCTAssertTrue(TrialReminder.shouldDeliver(.oneDayLeft, alreadySent: ["trial-3"]))
        XCTAssertFalse(TrialReminder.shouldDeliver(.oneDayLeft, alreadySent: ["trial-1"]))
    }

    /// The recorded names of the moments are what installs already hold.
    func testMomentRawValuesAreUnchanged() {
        XCTAssertEqual(TrialReminder.Moment.allCases.map(\.rawValue), ["trial-3", "trial-1", "trial-expired"])
    }

    /// Zones records under its own key and answers only its own identifiers.
    func testZonesRecordsAndRecognisesItsOwn() throws {
        let defaults = try XCTUnwrap(defaults)
        let reminder = try makeReminder(product: .zonesForTesting())
        var buyCount = 0

        reminder.check(state: .trialExpired, defaults: defaults)

        XCTAssertEqual(defaults.stringArray(forKey: "ZonesTrialRemindersSent"), ["trial-expired"])
        XCTAssertTrue(reminder.handleNotificationResponse(identifier: "com.pinyridgelabs.Zones.trial-expired") {
            buyCount += 1
        })
        XCTAssertFalse(reminder.handleNotificationResponse(identifier: "trial-expired") { buyCount += 1 })
        XCTAssertEqual(buyCount, 1)
    }

    // MARK: - Notification request

    /// Tack's notification carries Tack's copy under the bare moment name.
    func testTackNotificationRequest() throws {
        let request = try makeReminder().notificationRequest(for: .oneDayLeft)

        XCTAssertEqual(request.identifier, "trial-1")
        XCTAssertEqual(request.content.title, "One day left in your Tack trial")
        XCTAssertEqual(request.content.body,
                       "After tomorrow your windows will ungroup and stay that way until Tack is bought.")
        XCTAssertNil(request.trigger)
        XCTAssertNil(request.content.sound)
    }

    /// Zones' notification carries Zones' copy under its prefixed identifier.
    func testZonesNotificationRequest() throws {
        let request = try makeReminder(product: .zonesForTesting()).notificationRequest(for: .threeDaysLeft)

        XCTAssertEqual(request.identifier, "com.pinyridgelabs.Zones.trial-3")
        XCTAssertEqual(request.content.title, "Three days left in your Zones trial")
    }

    // MARK: - Delegate

    /// The delegate starts the purchase for a reminder and for nothing else.
    func testDelegateRespondsOnlyToReminders() throws {
        let delegate = TrialReminder.Delegate(reminders: try LicensedProduct.tackForTesting().reminders)
        var buyCount = 0
        delegate.onBuy = { buyCount += 1 }

        XCTAssertTrue(delegate.respond(toNotificationIdentifier: "trial-3"))
        XCTAssertFalse(delegate.respond(toNotificationIdentifier: "unrelated-id"))
        XCTAssertEqual(buyCount, 1)
    }

    /// A delegate with nothing to call does nothing.
    func testDelegateWithoutABuyActionDoesNothing() throws {
        let delegate = TrialReminder.Delegate(reminders: try LicensedProduct.tackForTesting().reminders)

        XCTAssertFalse(delegate.respond(toNotificationIdentifier: "trial-3"))
    }

    /// Setting up the delegate without a bundle keeps it but installs it nowhere.
    func testSetupDelegateWithoutABundleKeepsTheDelegate() throws {
        let reminder = TrialReminder(product: try .tackForTesting())
        reminder.isBundledApp = { false }
        var buyCount = 0

        reminder.setupDelegate { buyCount += 1 }

        XCTAssertEqual(reminder.delegate?.respond(toNotificationIdentifier: "trial-expired"), true)
        XCTAssertEqual(buyCount, 1)
    }
}
