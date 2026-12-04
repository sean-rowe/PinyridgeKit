import Foundation

/// Everything about licensing that differs from one app to the next.
///
/// The names in `Storage` are where a customer's license and trial clock
/// already live. Once a product has shipped with them they never change: a
/// renamed keychain service unlicenses every paying customer, and a renamed
/// defaults key hands every trial user a fresh trial.
public struct LicensedProduct: Equatable, Sendable {
    /// Where the product is sold and licensed, and what its keys look like.
    public struct Store: Equatable, Sendable {
        /// The license server's base address; endpoints are appended to it.
        public let licenseAPIBaseURL: URL

        /// The page that buying starts on.
        public let checkoutURL: URL

        /// The URL scheme of the product's activate link, in lower case.
        public let activationScheme: String

        /// The regular expression a license key must match, upper-cased.
        public let licenseKeyPattern: String

        /// - Parameters:
        ///   - licenseAPIBaseURL: The license server's base address.
        ///   - checkoutURL: The page that buying starts on.
        ///   - activationScheme: The URL scheme of the activate link, in lower case.
        ///   - licenseKeyPattern: The regular expression a license key must match.
        public init(licenseAPIBaseURL: URL, checkoutURL: URL,
                    activationScheme: String, licenseKeyPattern: String) {
            self.licenseAPIBaseURL = licenseAPIBaseURL
            self.checkoutURL = checkoutURL
            self.activationScheme = activationScheme
            self.licenseKeyPattern = licenseKeyPattern
        }
    }

    /// The names the product's license and trial are persisted under.
    public struct Storage: Equatable, Sendable {
        /// The keychain service the activation and the trial anchor are filed under.
        public let keychainService: String

        /// The defaults key holding the date the trial began.
        public let trialAnchorKey: String

        /// The defaults key holding the most trial days ever used.
        public let trialDaysUsedKey: String

        /// The defaults key holding the reminders already delivered.
        public let remindersSentKey: String

        /// The defaults key holding the identifier this Mac's seat is tied to.
        public let machineIdentifierKey: String

        /// - Parameters:
        ///   - keychainService: The keychain service both entries are filed under.
        ///   - trialAnchorKey: The defaults key for the date the trial began.
        ///   - trialDaysUsedKey: The defaults key for the most trial days ever used.
        ///   - remindersSentKey: The defaults key for the reminders already delivered.
        ///   - machineIdentifierKey: The defaults key for this Mac's seat identifier.
        public init(keychainService: String, trialAnchorKey: String, trialDaysUsedKey: String,
                    remindersSentKey: String, machineIdentifierKey: String) {
            self.keychainService = keychainService
            self.trialAnchorKey = trialAnchorKey
            self.trialDaysUsedKey = trialDaysUsedKey
            self.remindersSentKey = remindersSentKey
            self.machineIdentifierKey = machineIdentifierKey
        }
    }

    /// How the product's trial runs.
    public struct Trial: Equatable, Sendable {
        /// How many days the trial lasts.
        public let lengthDays: Int

        /// The price the menu line quotes beside "Buy", or nil to quote none.
        public let priceLabel: String?

        /// Whether a development build counts as licensed.
        ///
        /// The anchor lives in the keychain, shared with the installed app, so
        /// the machine a product is built on is the first one to expire. Off
        /// unless a product asks for it.
        public let exemptsDevelopmentBuilds: Bool

        /// - Parameters:
        ///   - lengthDays: How many days the trial lasts.
        ///   - priceLabel: The price the menu line quotes, or nil to quote none.
        ///   - exemptsDevelopmentBuilds: Whether a development build counts as licensed.
        public init(lengthDays: Int, priceLabel: String?, exemptsDevelopmentBuilds: Bool = false) {
            self.lengthDays = lengthDays
            self.priceLabel = priceLabel
            self.exemptsDevelopmentBuilds = exemptsDevelopmentBuilds
        }
    }

    /// The two lines of one reminder notification.
    public struct ReminderText: Equatable, Sendable {
        /// The notification's headline.
        public let title: String

        /// The notification's second line.
        public let body: String

        /// - Parameters:
        ///   - title: The notification's headline.
        ///   - body: The notification's second line.
        public init(title: String, body: String) {
            self.title = title
            self.body = body
        }
    }

    /// What the product's trial reminders say and how they are identified.
    public struct Reminders: Equatable, Sendable {
        /// Said with three days of trial left.
        public let threeDaysLeft: ReminderText

        /// Said with one day of trial left.
        public let oneDayLeft: ReminderText

        /// Said on the day the trial ends.
        public let expired: ReminderText

        /// What a reminder's notification identifier starts with, before the
        /// moment's own name. Empty when the moment's name is the identifier.
        public let notificationIdentifierPrefix: String

        /// - Parameters:
        ///   - threeDaysLeft: Said with three days of trial left.
        ///   - oneDayLeft: Said with one day of trial left.
        ///   - expired: Said on the day the trial ends.
        ///   - notificationIdentifierPrefix: What a reminder's identifier starts with.
        public init(threeDaysLeft: ReminderText, oneDayLeft: ReminderText,
                    expired: ReminderText, notificationIdentifierPrefix: String) {
            self.threeDaysLeft = threeDaysLeft
            self.oneDayLeft = oneDayLeft
            self.expired = expired
            self.notificationIdentifierPrefix = notificationIdentifierPrefix
        }

        /// The copy for one reminder.
        ///
        /// - Parameter moment: The reminder being delivered.
        /// - Returns: Its headline and second line.
        public func text(for moment: TrialReminder.Moment) -> ReminderText {
            switch moment {
            case .threeDaysLeft:
                return threeDaysLeft

            case .oneDayLeft:
                return oneDayLeft

            case .expired:
                return expired
            }
        }

        /// The identifier a reminder's notification is posted under.
        ///
        /// - Parameter moment: The reminder being delivered.
        /// - Returns: The prefix followed by the moment's name.
        public func notificationIdentifier(for moment: TrialReminder.Moment) -> String {
            notificationIdentifierPrefix + moment.rawValue
        }

        /// The reminder a notification identifier belongs to.
        ///
        /// - Parameter identifier: The identifier of a delivered notification.
        /// - Returns: The reminder, or nil for any other notification.
        public func moment(forNotificationIdentifier identifier: String) -> TrialReminder.Moment? {
            guard identifier.hasPrefix(notificationIdentifierPrefix) else {
                return nil
            }

            return TrialReminder.Moment(rawValue: String(identifier.dropFirst(notificationIdentifierPrefix.count)))
        }
    }

    /// The product's name as the user reads it.
    public let displayName: String

    /// Where the product is sold and licensed, and what its keys look like.
    public let store: Store

    /// The names the product's license and trial are persisted under.
    public let storage: Storage

    /// How the product's trial runs.
    public let trial: Trial

    /// What the product's trial reminders say and how they are identified.
    public let reminders: Reminders

    /// - Parameters:
    ///   - displayName: The product's name as the user reads it.
    ///   - store: Where the product is sold and licensed.
    ///   - storage: The names its license and trial are persisted under.
    ///   - trial: How its trial runs.
    ///   - reminders: What its trial reminders say.
    public init(displayName: String, store: Store, storage: Storage, trial: Trial, reminders: Reminders) {
        self.displayName = displayName
        self.store = store
        self.storage = storage
        self.trial = trial
        self.reminders = reminders
    }
}
