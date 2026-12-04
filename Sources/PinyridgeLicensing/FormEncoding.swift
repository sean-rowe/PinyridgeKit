import Foundation

/// Builds an application/x-www-form-urlencoded request body.
enum FormEncoding {
    /// The punctuation that may appear unescaped beside letters and digits.
    private static let unreservedPunctuation = "-._~"

    /// Separates one parameter from the next.
    private static let pairSeparator = "&"

    /// What may appear unescaped in a form-encoded body.
    ///
    /// `.urlQueryAllowed` is the wrong set for this: it permits `&`, `+`, `=`,
    /// `;`, `$` and `,` — verified — and in a form-encoded body `&` and `=`
    /// separate parameters and `+` decodes to a space. `instance_name` carries
    /// the computer's name, which the user chooses, so a Mac called
    /// "Work & Home" split one parameter into two on the way to the license
    /// server.
    static let allowedCharacters: CharacterSet = {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: unreservedPunctuation)

        return allowed
    }()

    /// Encodes fields as a form body.
    ///
    /// - Parameter fields: The parameter names and their values.
    /// - Returns: The body's bytes, or nil when it cannot be expressed as UTF-8.
    static func body(from fields: [String: String]) -> Data? {
        fields
            .map { encodedPair(name: $0.key, value: $0.value) }
            .joined(separator: pairSeparator)
            .data(using: .utf8)
    }

    /// Encodes one parameter.
    ///
    /// - Parameters:
    ///   - name: The parameter's name, sent as it is.
    ///   - value: The parameter's value, escaped.
    /// - Returns: The `name=value` pair.
    static func encodedPair(name: String, value: String) -> String {
        // Empty rather than the raw value if encoding somehow fails: writing
        // it through unescaped is the thing being prevented.
        let escaped = value.addingPercentEncoding(withAllowedCharacters: allowedCharacters) ?? ""

        return "\(name)=\(escaped)"
    }
}
