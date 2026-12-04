# PinyridgeKit

Code shared by the Pinyridge Labs macOS apps.

## PinyridgeLicensing

The trial clock, license activation, trial reminders and activate-link
parsing that Tack and Zones each used to carry a copy of. Tack's
implementation is the standard; this is that code with everything
product-specific moved into one value, `LicensedProduct`.

The target imports only Foundation, Security and UserNotifications, so its
tests run with no display, and it never names a product.

| Type | What it does |
| --- | --- |
| `LicensedProduct` | Everything that differs per app: name, store URLs, key shape, persisted names, trial length, price label, reminder copy. |
| `LicenseStore` | Activates and revalidates a key against the license server; keeps the activation in the keychain. |
| `TrialManager` | The trial clock (`state`), the gate (`canUseProduct`) and the status menu line (`menuLine`). |
| `TrialReminder` | The three one-time notifications, and the delegate that turns a click into a purchase. |
| `LicenseURL` | Reads the key out of a `scheme://activate?key=…` link and recognises a key's shape. |
| `KeychainItem` | The one place the keychain is touched; failures go to the log closure the app passes. |

## Adopting it

Describe the product once, then create one of each object and hold on to
them. There are no singletons.

```swift
import PinyridgeLicensing

enum Licensing {
    static func make(product: LicensedProduct) -> (LicenseStore, TrialManager, TrialReminder) {
        let log: LicensingLog = { AppLog.log("[MyApp] \($0)") }
        let store = LicenseStore(product: product, log: log)
        let trial = TrialManager(product: product, licenseStore: store, log: log)
        let reminder = TrialReminder(product: product, log: log)

        return (store, trial, reminder)
    }
}
```

- The gate is product-neutral. Wrap it in the app's own word:
  `extension TrialManager { var canGroup: Bool { canUseProduct } }`.
- `LicensedProduct.Store` takes `URL`s, so the app decides what happens when a
  literal is not a URL instead of the package force-unwrapping it.
- `Trial(exemptsDevelopmentBuilds: true)` makes a debug build read as licensed.
  It is off by default.
- Every seam Tack's tests use is a public property: `transport`,
  `readActivation`, `writeActivation`, `machineIdentifier`, `machineName`,
  `now`, `defaults`, `readKeychainAnchor`, `writeKeychainAnchor`, `isLicensed`,
  `isDevelopmentBuild`, `isBundledApp`, `authorize`, `post`.
- Under XCTest the default seams never reach the keychain or the notification
  centre. A signed app's keychain entries exclude the test runner, and one
  stray read blocks the whole suite on a dialog nobody can answer.

## A product's persisted names never change

`LicensedProduct.Storage` is where customers' licenses and trial clocks
already live. Once a product has shipped:

- the keychain service, and the accounts `license-activation` and
  `trial-anchor`, stay as they are — renaming one unlicenses every customer;
- the defaults keys stay as they are — renaming one restarts every trial or
  takes a second seat on the same Mac;
- the stored formats stay as they are: the activation is JSON of `key` and
  `instanceID`, the anchor is the UTF-8 text of its seconds since 1970, and
  delivered reminders are recorded as `trial-3`, `trial-1`, `trial-expired`.

The test target holds each shipped app's real values
(`LicensedProduct.tackForTesting()`, `.zonesForTesting()`) and pins them. If
one of those tests fails, the change is wrong, not the test.

## Building

```
swift build
swift test
```
