import Foundation
import UserNotifications

/// Tells a trial user the clock is running, before it runs out.
///
/// Nothing did. The countdown existed only as a line inside the menu bar menu,
/// which a user sees only if they open it, and on the last day the product
/// simply stopped working with nothing said. Someone who never opened that
/// menu experienced the app breaking rather than a trial ending.
///
/// Three moments, each delivered at most once: three days left, one day left,
/// and the day the trial ends. No repetition, no badge, nothing while the app
/// is licensed.
public final class TrialReminder {
    /// The moments worth interrupting someone for. The raw value is what is
    /// recorded once the reminder has been delivered.
    public enum Moment: String, CaseIterable, Sendable {
        case threeDaysLeft = "trial-3"
        case oneDayLeft = "trial-1"
        case expired = "trial-expired"
    }

    /// Asks for permission to notify and answers with whether it was given.
    public typealias Authorizer = (@escaping (Bool) -> Void) -> Void

    /// With this many days left, or fewer, the last-day reminder is due.
    static let lastDayThreshold = 1

    /// With this many days left, or fewer, the first reminder is due.
    static let firstReminderThreshold = 3

    /// What an application bundle's path ends in.
    private static let applicationBundleExtension = "app"

    /// The product whose trial is being talked about.
    public let product: LicensedProduct

    /// Seam: whether there is an application bundle to speak for.
    ///
    /// `UNUserNotificationCenter.current()` traps when the process has no
    /// application bundle — a unit-test runner, or a binary run straight from
    /// the build directory. Touching it there killed the whole test process
    /// with SIGSEGV after three tests, so nothing reaches it unless there is a
    /// real bundle to speak for.
    public var isBundledApp: () -> Bool = TrialReminder.hasApplicationBundle

    /// Seam, so the decision can be driven in a test without asking macOS for
    /// permission.
    public lazy var authorize: Authorizer = { [weak self] done in
        Self.requestAuthorization(for: self, done: done)
    }

    /// Seam, so delivery can be driven in a test without posting anything.
    public lazy var post: (Moment) -> Void = { [weak self] moment in
        Self.postNotification(moment, for: self)
    }

    /// The delegate `setupDelegate` installed. Kept here because the
    /// notification centre holds its delegate weakly.
    public private(set) var delegate: Delegate?

    private let log: LicensingLog

    /// - Parameters:
    ///   - product: The product whose trial is being talked about.
    ///   - log: Told when a reminder is delivered.
    public init(product: LicensedProduct, log: @escaping LicensingLog = { _ in }) {
        self.product = product
        self.log = log
    }

    /// Which moment, if any, this state calls for. Pure, so the schedule is
    /// testable without a notification centre or a clock.
    ///
    /// - Parameter state: Where the install stands.
    /// - Returns: The reminder due in that state, or nil when none is.
    public static func moment(for state: LicenseState) -> Moment? {
        switch state {
        case .licensed:
            return nil

        case .trialExpired:
            return .expired

        case .trial(let days):
            return moment(forDaysRemaining: days)
        }
    }

    /// The reminder due with a number of trial days left.
    ///
    /// - Parameter days: The days of trial left.
    /// - Returns: The reminder, or nil while the end is still far off.
    private static func moment(forDaysRemaining days: Int) -> Moment? {
        if days <= lastDayThreshold {
            return .oneDayLeft
        }

        if days <= firstReminderThreshold {
            return .threeDaysLeft
        }

        return nil
    }

    /// Whether this moment should be delivered now: it has not been delivered before.
    ///
    /// - Parameters:
    ///   - moment: The reminder that is due.
    ///   - alreadySent: The raw values of the reminders delivered so far.
    /// - Returns: Whether to deliver it.
    public static func shouldDeliver(_ moment: Moment, alreadySent: Set<String>) -> Bool {
        !alreadySent.contains(moment.rawValue)
    }

    /// Checks the trial and delivers at most one reminder. Safe to call on
    /// every launch and on a timer; the sent-set does the rest.
    ///
    /// - Parameters:
    ///   - state: Where the install stands.
    ///   - defaults: Where the delivered reminders are recorded.
    public func check(state: LicenseState, defaults: UserDefaults = .standard) {
        guard let moment = Self.moment(for: state) else {
            return
        }

        let sent = Set(defaults.stringArray(forKey: product.storage.remindersSentKey) ?? [])

        guard Self.shouldDeliver(moment, alreadySent: sent) else {
            return
        }

        // Permission is asked for only when there is something to say, not on
        // first launch — a permission sheet before the app has done anything
        // is the fastest way to be denied.
        authorize { isGranted in
            self.deliver(moment, isGranted: isGranted, recordingIn: defaults, alongside: sent)
        }
    }

    /// Posts a reminder once permission has been answered, and records it.
    ///
    /// - Parameters:
    ///   - moment: The reminder that is due.
    ///   - isGranted: Whether the user allows notifications.
    ///   - defaults: Where the delivered reminders are recorded.
    ///   - sent: The raw values of the reminders delivered before this one.
    private func deliver(_ moment: Moment, isGranted: Bool,
                         recordingIn defaults: UserDefaults, alongside sent: Set<String>) {
        guard isGranted else {
            return
        }

        post(moment)
        defaults.set(Array(sent.union([moment.rawValue])), forKey: product.storage.remindersSentKey)
        log("trial reminder delivered: \(moment.rawValue)")
    }

    /// Handles user interaction with a delivered reminder.
    ///
    /// - Parameters:
    ///   - identifier: The identifier of the notification the user clicked.
    ///   - onBuy: Starts the purchase.
    /// - Returns: Whether the notification was one of this product's trial
    ///   reminders and triggered the buy action.
    @discardableResult
    public func handleNotificationResponse(identifier: String, onBuy: () -> Void) -> Bool {
        guard product.reminders.moment(forNotificationIdentifier: identifier) != nil else {
            return false
        }

        onBuy()

        return true
    }

    /// Notification centre delegate that intercepts clicks on trial reminder banners.
    public final class Delegate: NSObject, UNUserNotificationCenterDelegate {
        /// Starts the purchase when a reminder is clicked.
        public var onBuy: (() -> Void)?

        private let reminders: LicensedProduct.Reminders

        /// - Parameter reminders: The product's reminders, which say which
        ///   notification identifiers are theirs.
        public init(reminders: LicensedProduct.Reminders) {
            self.reminders = reminders
        }

        /// Called by the notification centre when the user acts on a notification.
        ///
        /// - Parameters:
        ///   - center: The notification centre.
        ///   - response: What the user did, and to which notification.
        ///   - completionHandler: Called once the response has been handled.
        public func userNotificationCenter(
            _ center: UNUserNotificationCenter,
            didReceive response: UNNotificationResponse,
            withCompletionHandler completionHandler: @escaping () -> Void
        ) {
            respond(toNotificationIdentifier: response.notification.request.identifier)
            completionHandler()
        }

        /// Starts the purchase if the notification was a trial reminder.
        ///
        /// - Parameter identifier: The identifier of the notification the user clicked.
        /// - Returns: Whether the purchase was started.
        @discardableResult
        public func respond(toNotificationIdentifier identifier: String) -> Bool {
            guard let onBuy, reminders.moment(forNotificationIdentifier: identifier) != nil else {
                return false
            }

            onBuy()

            return true
        }
    }

    /// Installs the delegate if running as a bundled app.
    ///
    /// - Parameter onBuy: Starts the purchase when a reminder is clicked.
    public func setupDelegate(onBuy: @escaping () -> Void) {
        let delegate = Delegate(reminders: product.reminders)
        delegate.onBuy = onBuy
        self.delegate = delegate

        guard isBundledApp() else {
            return
        }

        UNUserNotificationCenter.current().delegate = delegate
    }

    /// The notification request for a reminder.
    ///
    /// - Parameter moment: The reminder to post.
    /// - Returns: A request delivered at once.
    func notificationRequest(for moment: Moment) -> UNNotificationRequest {
        let text = product.reminders.text(for: moment)
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = text.body

        return UNNotificationRequest(identifier: product.reminders.notificationIdentifier(for: moment),
                                     content: content, trigger: nil)
    }

    // MARK: - Notification centre

    /// Whether the process is an application bundle.
    ///
    /// - Returns: Whether the main bundle has an identifier and is an app.
    private static func hasApplicationBundle() -> Bool {
        Bundle.main.bundleIdentifier != nil
            && Bundle.main.bundleURL.pathExtension == applicationBundleExtension
    }

    /// The real authorizer: asks macOS, when there is a bundle to ask for.
    ///
    /// - Parameters:
    ///   - reminder: The reminder asking, if it still exists.
    ///   - done: Called once with whether notifications are allowed.
    private static func requestAuthorization(for reminder: TrialReminder?, done: @escaping (Bool) -> Void) {
        guard let reminder, reminder.isBundledApp() else {
            done(false)

            return
        }

        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound]) { isGranted, _ in done(isGranted) }
    }

    /// The real poster: hands the reminder to macOS, when there is a bundle
    /// to post for.
    ///
    /// - Parameters:
    ///   - moment: The reminder to post.
    ///   - reminder: The reminder posting, if it still exists.
    private static func postNotification(_ moment: Moment, for reminder: TrialReminder?) {
        guard let reminder, reminder.isBundledApp() else {
            return
        }

        UNUserNotificationCenter.current().add(reminder.notificationRequest(for: moment))
    }
}
