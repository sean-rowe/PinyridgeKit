import XCTest
@testable import PinyridgeLicensing

/// Pins what each shipped product persists and says. A failure here means
/// customers would lose a license or a trial clock, not that a test is stale.
final class LicensedProductTests: XCTestCase {
    /// Tack's persisted names are exactly what Tack writes today.
    func testTackPersistedNamesAreUnchanged() throws {
        let tack = try LicensedProduct.tackForTesting()

        XCTAssertEqual(tack.storage.keychainService, "com.pinyridgelabs.Tack")
        XCTAssertEqual(tack.storage.trialAnchorKey, "TackTrialAnchor")
        XCTAssertEqual(tack.storage.trialDaysUsedKey, "TackTrialDaysUsed")
        XCTAssertEqual(tack.storage.remindersSentKey, "TackTrialRemindersSent")
        XCTAssertEqual(tack.storage.machineIdentifierKey, "Tack.MachineIdentifier")
        XCTAssertEqual(LicenseStore.keychainAccount, "license-activation")
        XCTAssertEqual(TrialManager.keychainAccount, "trial-anchor")
    }

    /// Zones' persisted names are exactly what Zones writes today.
    func testZonesPersistedNamesAreUnchanged() throws {
        let zones = try LicensedProduct.zonesForTesting()

        XCTAssertEqual(zones.storage.keychainService, "com.pinyridgelabs.Zones")
        XCTAssertEqual(zones.storage.trialAnchorKey, "ZonesTrialAnchor")
        XCTAssertEqual(zones.storage.trialDaysUsedKey, "ZonesTrialDaysUsed")
        XCTAssertEqual(zones.storage.remindersSentKey, "ZonesTrialRemindersSent")
    }

    /// The store addresses are the ones each app talks to.
    func testStoreAddresses() throws {
        let tack = try LicensedProduct.tackForTesting()
        let zones = try LicensedProduct.zonesForTesting()

        XCTAssertEqual(tack.store.licenseAPIBaseURL.absoluteString, "https://tack.pinyridgelabs.com/api/licenses")
        XCTAssertEqual(tack.store.checkoutURL.absoluteString, "https://tack.pinyridgelabs.com/buy")
        XCTAssertEqual(zones.store.licenseAPIBaseURL.absoluteString, "https://zones.pinyridgelabs.com/api/licenses")
        XCTAssertEqual(zones.store.checkoutURL.absoluteString, "https://zones.pinyridgelabs.com/#pricing")
    }

    /// The development-build exemption is off unless a product asks for it.
    func testDevelopmentExemptionDefaultsOff() {
        XCTAssertFalse(LicensedProduct.Trial(lengthDays: 14, priceLabel: nil).exemptsDevelopmentBuilds)
    }

    /// Each moment maps to its own copy.
    func testReminderTextForEachMoment() throws {
        let tack = try LicensedProduct.tackForTesting().reminders

        XCTAssertEqual(tack.text(for: .threeDaysLeft).title, "Three days left in your Tack trial")
        XCTAssertEqual(tack.text(for: .threeDaysLeft).body,
                       "Grouping keeps working until then. $19.99 once, for up to three Macs.")
        XCTAssertEqual(tack.text(for: .oneDayLeft).title, "One day left in your Tack trial")
        XCTAssertEqual(tack.text(for: .oneDayLeft).body,
                       "After tomorrow your windows will ungroup and stay that way until Tack is bought.")
        XCTAssertEqual(tack.text(for: .expired).title, "Your Tack trial has ended")
        XCTAssertEqual(tack.text(for: .expired).body,
                       "Grouping has stopped and your windows are back on the desktop. Nothing was lost.")
    }

    /// Zones' copy is its own, not Tack's with the name swapped.
    func testZonesReminderText() throws {
        let zones = try LicensedProduct.zonesForTesting().reminders

        XCTAssertEqual(zones.text(for: .threeDaysLeft).body,
                       "Snapping keeps working until then. $39.99 once, for up to three Macs.")
        XCTAssertEqual(zones.text(for: .oneDayLeft).body,
                       "After tomorrow zone snapping will stop until Zones is bought.")
        XCTAssertEqual(zones.text(for: .expired).title, "Your Zones trial has ended")
    }

    /// Tack's notification identifiers are the bare moment names.
    func testTackNotificationIdentifiers() throws {
        let tack = try LicensedProduct.tackForTesting().reminders

        XCTAssertEqual(tack.notificationIdentifier(for: .threeDaysLeft), "trial-3")
        XCTAssertEqual(tack.notificationIdentifier(for: .oneDayLeft), "trial-1")
        XCTAssertEqual(tack.notificationIdentifier(for: .expired), "trial-expired")
        XCTAssertEqual(tack.moment(forNotificationIdentifier: "trial-1"), .oneDayLeft)
        XCTAssertNil(tack.moment(forNotificationIdentifier: "unrelated-id"))
    }

    /// Zones' notification identifiers carry its prefix, and only those are recognised.
    func testZonesNotificationIdentifiers() throws {
        let zones = try LicensedProduct.zonesForTesting().reminders

        XCTAssertEqual(zones.notificationIdentifier(for: .expired), "com.pinyridgelabs.Zones.trial-expired")
        XCTAssertEqual(zones.moment(forNotificationIdentifier: "com.pinyridgelabs.Zones.trial-3"), .threeDaysLeft)
        XCTAssertNil(zones.moment(forNotificationIdentifier: "trial-3"))
        XCTAssertNil(zones.moment(forNotificationIdentifier: "com.pinyridgelabs.Zones.other"))
    }

    /// Outside a test run is the only place a development build can be claimed.
    func testRuntimeEnvironmentSeesTheTestRun() {
        XCTAssertTrue(RuntimeEnvironment.isRunningTests)
        XCTAssertFalse(RuntimeEnvironment.isDevelopmentBuild)
    }
}
