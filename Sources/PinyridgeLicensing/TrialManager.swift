import Foundation

/// Where an install stands with us.
public enum LicenseState: Equatable, Sendable {
    /// The trial is running, with this many days left, at least one.
    case trial(daysRemaining: Int)

    /// The trial has run out and no license holds.
    case trialExpired

    /// A license holds.
    case licensed
}

/// The trial clock, and the one question the rest of an app asks: may this
/// install use the product right now?
///
/// The trial anchor — the first launch date — is written to both UserDefaults
/// and the keychain. Defaults die with the app's container; the keychain
/// survives deletion and reinstallation, so reinstalling does not restart
/// the clock. Whichever copy is older governs, and each side heals the other.
public final class TrialManager {
    /// The keychain account the anchor is kept under, for every product.
    public static let keychainAccount = "trial-anchor"

    /// From this many days left, the menu line offers to buy.
    static let buyPromptThresholdDays = 3

    /// The product whose trial this is.
    public let product: LicensedProduct

    /// Seam: tests script the clock.
    public var now: () -> Date = { Date() }

    /// Seam: tests script the defaults store.
    public var defaults: UserDefaults = .standard

    /// Seam: tests script the keychain read. A test run never reads the real one.
    public var readKeychainAnchor: () -> Date?

    /// Seam: tests script the keychain write. A test run never writes the real one.
    public var writeKeychainAnchor: (Date) -> Void

    /// Answered by the license store's remembered activation.
    public var isLicensed: () -> Bool

    /// Seam: whether this is a development build. Consulted only by a
    /// product that exempts development builds from the trial.
    public var isDevelopmentBuild: () -> Bool = { RuntimeEnvironment.isDevelopmentBuild }

    /// Makes a trial with the real clock and stores; tests swap the seams.
    ///
    /// - Parameters:
    ///   - product: The product whose trial this is.
    ///   - licenseStore: Says whether the install holds an activation.
    ///   - keychain: The keychain calls the anchor is kept with.
    ///   - log: Told about anything that could not be read or saved.
    public init(product: LicensedProduct, licenseStore: LicenseStore,
                keychain: KeychainItem.Operations = .system, log: @escaping LicensingLog = { _ in }) {
        let storage = TrialAnchorKeychain(service: product.storage.keychainService, operations: keychain, log: log)

        self.product = product
        readKeychainAnchor = { Self.readOutsideTests(storage) }
        writeKeychainAnchor = { Self.writeOutsideTests($0, to: storage) }
        isLicensed = { licenseStore.isActivated }
    }

    /// The current state, establishing the anchor on first use.
    public var state: LicenseState {
        if isLicensed() || isExemptDevelopmentBuild {
            return .licensed
        }

        let anchor = establishedAnchor()
        let counted = max(0, Calendar.current.dateComponents([.day], from: anchor, to: now()).day ?? 0)
        let used = daysUsed(atLeast: counted)
        let remaining = product.trial.lengthDays - used

        return remaining > 0 ? .trial(daysRemaining: remaining) : .trialExpired
    }

    /// The one gate: the product works while the trial runs or a license holds.
    public var canUseProduct: Bool {
        switch state {
        case .trial, .licensed:
            return true

        case .trialExpired:
            return false
        }
    }

    /// The line the status menu shows, when there is something to say.
    public var menuLine: String? {
        switch state {
        case .trial(let days):
            return trialMenuLine(daysRemaining: days)

        case .trialExpired:
            return "Trial expired — \(buyPrompt)"

        case .licensed:
            return nil
        }
    }

    /// The menu line for a running trial.
    ///
    /// - Parameter days: The days of trial left, at least one.
    /// - Returns: The line, offering to buy once the end is close.
    func trialMenuLine(daysRemaining days: Int) -> String {
        // The last stretch reads differently, because "Trial: 1 day left"
        // scanned exactly like "Trial: 12 days left" and got the same
        // amount of attention: none.
        if days == 1 {
            return "Trial ends tomorrow — \(buyPrompt)"
        }

        if days <= Self.buyPromptThresholdDays {
            return "Trial: \(days) days left — \(buyPrompt)"
        }

        return "Trial: \(days) days left"
    }

    /// The offer the menu line ends with, quoting the price when the product has one.
    private var buyPrompt: String {
        guard let price = product.trial.priceLabel else {
            return "Buy \(product.displayName)…"
        }

        return "Buy \(product.displayName) (\(price))…"
    }

    /// Whether the product exempts development builds and this is one.
    private var isExemptDevelopmentBuild: Bool {
        product.trial.exemptsDevelopmentBuilds && isDevelopmentBuild()
    }

    /// Trial days spent: the count just made, or the highest ever recorded,
    /// whichever is larger. Reading it records it.
    ///
    /// Days are counted from the anchor to now, and that alone can be walked
    /// backwards: set the system date back and the count drops, so the trial
    /// gains time — far enough back and it starts over. Time already spent
    /// cannot un-spend itself, so the highest count ever seen is kept and
    /// never allowed to fall.
    ///
    /// - Parameter counted: The days between the anchor and now.
    /// - Returns: The days of trial used up.
    private func daysUsed(atLeast counted: Int) -> Int {
        let key = product.storage.trialDaysUsedKey
        let recorded = defaults.integer(forKey: key)
        let used = max(recorded, counted)

        if used != recorded {
            defaults.set(used, forKey: key)
        }

        return used
    }

    /// The anchor, reading keychain first (it survives reinstalls), then
    /// defaults, creating it on a genuinely fresh machine. The older copy
    /// wins, and both stores end up carrying it.
    ///
    /// - Returns: The date the trial began.
    private func establishedAnchor() -> Date {
        let key = product.storage.trialAnchorKey
        let keychainDate = readKeychainAnchor()
        let defaultsDate = defaults.object(forKey: key) as? Date
        let anchor = [keychainDate, defaultsDate].compactMap { $0 }.min() ?? now()

        if defaultsDate != anchor {
            defaults.set(anchor, forKey: key)
        }

        if keychainDate != anchor {
            writeKeychainAnchor(anchor)
        }

        return anchor
    }

    // MARK: - Keychain

    /// Reads the anchor, except in a test run.
    ///
    /// - Parameter storage: The keychain entry the anchor is kept in.
    /// - Returns: The anchor, or nil when none is stored or this is a test run.
    private static func readOutsideTests(_ storage: TrialAnchorKeychain) -> Date? {
        guard !RuntimeEnvironment.isRunningTests else {
            return nil
        }

        return storage.read()
    }

    /// Stores the anchor, except in a test run.
    ///
    /// - Parameters:
    ///   - date: The date the trial began.
    ///   - storage: The keychain entry the anchor is kept in.
    private static func writeOutsideTests(_ date: Date, to storage: TrialAnchorKeychain) {
        guard !RuntimeEnvironment.isRunningTests else {
            return
        }

        storage.write(date)
    }
}

/// The keychain entry a trial anchor is kept in, as the text of its seconds
/// since 1970.
struct TrialAnchorKeychain {
    private let item: KeychainItem
    private let log: LicensingLog

    /// - Parameters:
    ///   - service: The product's keychain service.
    ///   - operations: The keychain calls to use.
    ///   - log: Told about anything that could not be read or saved.
    init(service: String, operations: KeychainItem.Operations, log: @escaping LicensingLog) {
        item = KeychainItem(service: service, account: TrialManager.keychainAccount,
                            operations: operations, log: log)
        self.log = log
    }

    /// Reads the anchor.
    ///
    /// The text is a decimal number, which is also what a JSON-encoded number
    /// looks like, so an anchor written that way by an earlier build of a
    /// product reads the same.
    ///
    /// - Returns: The anchor, or nil when none is stored or it cannot be read.
    func read() -> Date? {
        guard let stored = item.read() else {
            return nil
        }

        guard let text = String(data: stored, encoding: .utf8), let interval = TimeInterval(text) else {
            log("trial: the stored trial anchor could not be read")

            return nil
        }

        return Date(timeIntervalSince1970: interval)
    }

    /// Stores the anchor.
    ///
    /// - Parameter date: The date the trial began.
    func write(_ date: Date) {
        item.write(Data(String(date.timeIntervalSince1970).utf8))
    }
}
