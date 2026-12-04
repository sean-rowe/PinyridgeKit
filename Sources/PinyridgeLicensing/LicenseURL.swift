import Foundation

/// The `scheme://activate?key=…` link a product's thanks page offers, so the
/// Mac that just bought a license never has to retype it.
public struct LicenseURL {
    /// The host of a published activate link.
    private static let activateHost = "activate"

    /// The name of the query item that carries the key.
    private static let keyQueryItem = "key"

    /// The only path, other than none, an activate link may have.
    private static let rootPath = "/"

    /// The product whose links and keys are recognised.
    public let product: LicensedProduct

    /// - Parameter product: The product whose links and keys are recognised.
    public init(product: LicensedProduct) {
        self.product = product
    }

    /// The key an activate link carries.
    ///
    /// - Parameter url: The link the app was opened with.
    /// - Returns: The key, upper-cased, or nil for anything that is not a
    ///   well-formed activate link.
    public func activationKey(from url: URL) -> String? {
        // The path has to be empty: `scheme://activate/anything?key=` is not a
        // link any app publishes, and accepting it widens what a handler for
        // the scheme can be talked into doing.
        guard url.scheme?.lowercased() == product.store.activationScheme.lowercased(),
              url.host?.lowercased() == Self.activateHost,
              url.path.isEmpty || url.path == Self.rootPath,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let key = items.first(where: { $0.name == Self.keyQueryItem })?.value
        else {
            return nil
        }

        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        return looksLikeLicenseKey(trimmed) ? trimmed : nil
    }

    /// Whether a string has the shape of the product's key. Pasteboard
    /// pre-fill uses this too — clipboard junk must never land in the field.
    ///
    /// - Parameter candidate: The string to check, already trimmed and upper-cased.
    /// - Returns: Whether it has the shape of a key.
    public func looksLikeLicenseKey(_ candidate: String) -> Bool {
        candidate.range(of: product.store.licenseKeyPattern, options: .regularExpression) != nil
    }
}
