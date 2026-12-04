import XCTest
@testable import PinyridgeLicensing

final class LicenseURLTests: XCTestCase {
    /// Makes a URL from a literal.
    ///
    /// - Parameter text: The URL's text.
    /// - Returns: The URL.
    /// - Throws: When the text is not a URL.
    private func url(_ text: String) throws -> URL {
        try XCTUnwrap(URL(string: text))
    }

    /// An activate link with a key yields the key.
    func testTackActivateLinkCarriesItsKey() throws {
        let links = LicenseURL(product: try .tackForTesting())

        XCTAssertEqual(links.activationKey(from: try url("tack://activate?key=TACK-ABCD-EFGH-JKMN")),
                       "TACK-ABCD-EFGH-JKMN")
    }

    /// Case and surrounding space in the link are forgiven.
    func testKeyIsTrimmedAndUppercased() throws {
        let links = LicenseURL(product: try .tackForTesting())

        XCTAssertEqual(links.activationKey(from: try url("TACK://Activate/?key=%20tack-wxyz-2345-mnpq%20")),
                       "TACK-WXYZ-2345-MNPQ")
    }

    /// A link without a usable key yields nothing.
    func testMalformedLinksAreRefused() throws {
        let links = LicenseURL(product: try .tackForTesting())
        let malformed = [
            "tack://activate",
            "tack://activate?key=not-a-key",
            "https://tack.pinyridgelabs.com/activate?key=TACK-ABCD-EFGH-JKMN",
            "tack://activate/anything?key=TACK-ABCD-EFGH-JKMN",
            "tack://other?key=TACK-ABCD-EFGH-JKMN",
            "zones://activate?key=TACK-ABCD-EFGH-JKMN",
        ]

        for text in malformed {
            XCTAssertNil(links.activationKey(from: try url(text)), text)
        }
    }

    /// Only the product's own key shape passes; clipboard junk never does.
    func testTackKeyShape() throws {
        let links = LicenseURL(product: try .tackForTesting())

        XCTAssertTrue(links.looksLikeLicenseKey("TACK-WXYZ-2345-MNPQ"))
        XCTAssertFalse(links.looksLikeLicenseKey("meeting notes tuesday"))
        XCTAssertFalse(links.looksLikeLicenseKey("tack-wxyz-2345-mnpq"))
        XCTAssertFalse(links.looksLikeLicenseKey("TACK-WXYZ-2345-MNP0"), "0 is not in the key alphabet")
        XCTAssertFalse(links.looksLikeLicenseKey("ZONES-WXYZ-2345-MNPQ"))
    }

    /// Zones' links and keys use its own scheme and both of its prefixes.
    func testZonesLinksAndKeys() throws {
        let links = LicenseURL(product: try .zonesForTesting())

        XCTAssertEqual(links.activationKey(from: try url("zones://activate?key=ZONES-ABCD-EFGH-JKMN")),
                       "ZONES-ABCD-EFGH-JKMN")
        XCTAssertTrue(links.looksLikeLicenseKey("ZONE-ABCD-EFGH-JKMN"))
        XCTAssertFalse(links.looksLikeLicenseKey("TACK-ABCD-EFGH-JKMN"))
        XCTAssertNil(links.activationKey(from: try url("tack://activate?key=ZONES-ABCD-EFGH-JKMN")))
    }
}
