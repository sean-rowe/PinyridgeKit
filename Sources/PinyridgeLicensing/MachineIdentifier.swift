import Foundation

/// This Mac, as far as the license server is concerned.
///
/// Activation used to let the server invent an identifier per request, so an
/// activation whose response was lost — a dropped connection, a retry —
/// spent a second seat on the same machine, and three of those locked a
/// paying customer out of their own license. Sending a stable identifier
/// makes a retry land on the activation the first attempt created.
///
/// Stored rather than derived from hardware: it only has to be the same
/// value next time, and reading hardware identifiers is a privacy cost with
/// nothing to show for it here.
struct MachineIdentifier {
    /// The defaults key the identifier is remembered under.
    let defaultsKey: String

    /// The identifier, made up on first use and remembered.
    ///
    /// - Parameter defaults: Where the identifier is remembered.
    /// - Returns: The same identifier on every call for these defaults.
    func value(in defaults: UserDefaults) -> String {
        if let existing = defaults.string(forKey: defaultsKey), !existing.isEmpty {
            return existing
        }

        let fresh = UUID().uuidString
        defaults.set(fresh, forKey: defaultsKey)

        return fresh
    }
}
