import Foundation
import XCTest
@testable import PinyridgeLicensing

/// Each app's real, shipped values. Tests that pin persisted names and
/// user-facing strings use these, so a change that would unlicense a customer
/// or restart a trial fails here first.
extension LicensedProduct {
    /// Tack, as it ships today.
    ///
    /// - Returns: Tack's product description.
    /// - Throws: When one of the URLs cannot be formed.
    static func tackForTesting() throws -> LicensedProduct {
        LicensedProduct(
            displayName: "Tack",
            store: Store(
                licenseAPIBaseURL: try XCTUnwrap(URL(string: "https://tack.pinyridgelabs.com/api/licenses")),
                checkoutURL: try XCTUnwrap(URL(string: "https://tack.pinyridgelabs.com/buy")),
                activationScheme: "tack",
                licenseKeyPattern: #"^TACK(-[A-HJ-NP-Z2-9]{4}){3}$"#
            ),
            storage: Storage(
                keychainService: "com.pinyridgelabs.Tack",
                trialAnchorKey: "TackTrialAnchor",
                trialDaysUsedKey: "TackTrialDaysUsed",
                remindersSentKey: "TackTrialRemindersSent",
                machineIdentifierKey: "Tack.MachineIdentifier"
            ),
            trial: Trial(lengthDays: 14, priceLabel: "$19.99"),
            reminders: Reminders(
                threeDaysLeft: ReminderText(
                    title: "Three days left in your Tack trial",
                    body: "Grouping keeps working until then. $19.99 once, for up to three Macs."
                ),
                oneDayLeft: ReminderText(
                    title: "One day left in your Tack trial",
                    body: "After tomorrow your windows will ungroup and stay that way until Tack is bought."
                ),
                expired: ReminderText(
                    title: "Your Tack trial has ended",
                    body: "Grouping has stopped and your windows are back on the desktop. Nothing was lost."
                ),
                notificationIdentifierPrefix: ""
            )
        )
    }

    /// Zones, as it ships today.
    ///
    /// - Parameter exemptsDevelopmentBuilds: Whether development builds skip the trial.
    /// - Returns: Zones' product description.
    /// - Throws: When one of the URLs cannot be formed.
    static func zonesForTesting(exemptsDevelopmentBuilds: Bool = true) throws -> LicensedProduct {
        LicensedProduct(
            displayName: "Zones",
            store: Store(
                licenseAPIBaseURL: try XCTUnwrap(URL(string: "https://zones.pinyridgelabs.com/api/licenses")),
                checkoutURL: try XCTUnwrap(URL(string: "https://zones.pinyridgelabs.com/#pricing")),
                activationScheme: "zones",
                licenseKeyPattern: #"^ZONE[S]?(-[A-HJ-NP-Z2-9]{4}){3}$"#
            ),
            storage: Storage(
                keychainService: "com.pinyridgelabs.Zones",
                trialAnchorKey: "ZonesTrialAnchor",
                trialDaysUsedKey: "ZonesTrialDaysUsed",
                remindersSentKey: "ZonesTrialRemindersSent",
                machineIdentifierKey: "ZonesInstallIdentifier"
            ),
            trial: Trial(lengthDays: 14, priceLabel: nil, exemptsDevelopmentBuilds: exemptsDevelopmentBuilds),
            reminders: Reminders(
                threeDaysLeft: ReminderText(
                    title: "Three days left in your Zones trial",
                    body: "Snapping keeps working until then. $39.99 once, for up to three Macs."
                ),
                oneDayLeft: ReminderText(
                    title: "One day left in your Zones trial",
                    body: "After tomorrow zone snapping will stop until Zones is bought."
                ),
                expired: ReminderText(
                    title: "Your Zones trial has ended",
                    body: "Zone snapping has stopped. Your windows are unchanged. Nothing was lost."
                ),
                notificationIdentifierPrefix: "com.pinyridgelabs.Zones."
            )
        )
    }
}

/// A keychain that lives in memory and records every call made to it.
///
/// It honours the real contract the package relies on: a read of a missing
/// entry is "not found", an update of a missing entry is "not found" and
/// changes nothing, an add of an existing entry is a duplicate.
final class FakeKeychain {
    /// The calls made, in order, by name.
    private(set) var calls: [String] = []

    /// The queries the calls were made with, in order.
    private(set) var queries: [[String: Any]] = []

    /// The stored bytes, by "service/account".
    private(set) var entries: [String: Data] = [:]

    /// A status every call returns instead of doing anything, when set.
    var forcedStatus: OSStatus?

    /// The operations to hand to the code under test.
    var operations: KeychainItem.Operations {
        KeychainItem.Operations(
            copyMatching: { [self] in copyMatching($0) },
            update: { [self] in update($0, attributes: $1) },
            add: { [self] in add($0) },
            delete: { [self] in delete($0) }
        )
    }

    /// Puts bytes straight into the keychain, as an earlier run of an app would have.
    ///
    /// - Parameters:
    ///   - value: The bytes to store.
    ///   - service: The service to file them under.
    ///   - account: The account to file them under.
    func seed(_ value: Data, service: String, account: String) {
        entries["\(service)/\(account)"] = value
    }

    /// The bytes stored for an entry.
    ///
    /// - Parameters:
    ///   - service: The entry's service.
    ///   - account: The entry's account.
    /// - Returns: The bytes, or nil when there is no such entry.
    func value(service: String, account: String) -> Data? {
        entries["\(service)/\(account)"]
    }

    /// Notes a call and works out which entry it names.
    ///
    /// - Parameters:
    ///   - name: The call's name.
    ///   - query: The query it was made with.
    /// - Returns: The entry's "service/account" name.
    private func record(_ name: String, _ query: [String: Any]) -> String {
        calls.append(name)
        queries.append(query)
        let service = query[kSecAttrService as String] as? String ?? ""
        let account = query[kSecAttrAccount as String] as? String ?? ""

        return "\(service)/\(account)"
    }

    /// The fake read.
    ///
    /// - Parameter query: The query naming the entry.
    /// - Returns: The status and any bytes found.
    private func copyMatching(_ query: [String: Any]) -> KeychainItem.ReadResult {
        let entry = record("copyMatching", query)

        if let forcedStatus {
            return KeychainItem.ReadResult(status: forcedStatus, value: nil)
        }

        guard let value = entries[entry] else {
            return KeychainItem.ReadResult(status: errSecItemNotFound, value: nil)
        }

        return KeychainItem.ReadResult(status: errSecSuccess, value: value)
    }

    /// The fake update.
    ///
    /// - Parameters:
    ///   - query: The query naming the entry.
    ///   - attributes: The attributes to change.
    /// - Returns: The status.
    private func update(_ query: [String: Any], attributes: [String: Any]) -> OSStatus {
        let entry = record("update", query)

        if let forcedStatus {
            return forcedStatus
        }

        guard entries[entry] != nil else {
            return errSecItemNotFound
        }

        entries[entry] = attributes[kSecValueData as String] as? Data

        return errSecSuccess
    }

    /// The fake add.
    ///
    /// - Parameter attributes: The entry's attributes, including its bytes.
    /// - Returns: The status.
    private func add(_ attributes: [String: Any]) -> OSStatus {
        let entry = record("add", attributes)

        if let forcedStatus {
            return forcedStatus
        }

        guard entries[entry] == nil else {
            return errSecDuplicateItem
        }

        entries[entry] = attributes[kSecValueData as String] as? Data

        return errSecSuccess
    }

    /// The fake delete.
    ///
    /// - Parameter query: The query naming the entry.
    /// - Returns: The status.
    private func delete(_ query: [String: Any]) -> OSStatus {
        let entry = record("delete", query)

        if let forcedStatus {
            return forcedStatus
        }

        guard entries.removeValue(forKey: entry) != nil else {
            return errSecItemNotFound
        }

        return errSecSuccess
    }
}

/// A defaults suite that belongs to one test and is emptied when it is made.
enum ScratchDefaults {
    /// Makes an empty suite.
    ///
    /// - Parameter name: The suite's name, unique to the test class.
    /// - Returns: The empty suite.
    /// - Throws: When the suite cannot be created.
    static func make(_ name: String) throws -> UserDefaults {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)

        return defaults
    }
}
