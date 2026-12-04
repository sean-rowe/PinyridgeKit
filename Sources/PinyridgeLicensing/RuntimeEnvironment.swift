import Foundation

/// Receives one line about something the licensing code could not do.
///
/// The package has no logger of its own: each app passes a closure that
/// forwards the line to whatever it logs with, adding its own prefix.
public typealias LicensingLog = (String) -> Void

/// What kind of process this is.
public enum RuntimeEnvironment {
    /// The class every XCTest bundle loads, and nothing else does.
    private static let testCaseClassName = "XCTestCase"

    /// Whether this process is a test run.
    ///
    /// The guard is not a convenience: once a real, signed app has written
    /// its keychain items, their ACLs exclude the test runner, and
    /// SecItemCopyMatching blocks forever on an access dialog nobody can
    /// answer — one stray read from any test hangs the whole suite.
    public static var isRunningTests: Bool {
        NSClassFromString(testCaseClassName) != nil
    }

    /// Whether this is a development build running as the app itself.
    ///
    /// Compiled out of release builds, so nothing shipped can claim to be
    /// one; false under XCTest so a test's trial clock stays testable.
    public static var isDevelopmentBuild: Bool {
        #if DEBUG
        return !isRunningTests
        #else
        return false
        #endif
    }
}
