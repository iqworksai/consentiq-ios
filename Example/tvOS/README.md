# ConsentIQ Apple TV example

A tvOS app wired to the SDK, with Privacy choices and Reset buttons and a panel of every
`IABTCF_*` key a vendor SDK would read. The Xcode project is not checked in (and is gitignored);
create it once locally.

1. In Xcode choose File > New > Project, pick tvOS > App, name it `ConsentIQTVExample`, choose
   SwiftUI and Swift, tick "Include Tests", and save it inside this `Example/tvOS` folder. Set the
   minimum deployment to tvOS 17.0.
2. Delete the generated app and content view files, then drag this folder's `App` files into the
   app target and `UITests/ConsentIQTVExampleUITests.swift` into the UI test target (leave "Copy
   items if needed" unticked to edit the files in place).
3. Add the SDK: File > Add Package Dependencies, click "Add Local", and choose the repository root
   (`../..` from this folder). Add the `ConsentIQ` library to the app target.
4. Replace `YOUR_TVOS_PROPERTY_KEY` in `ConsentIQTVExampleApp.swift` with the public key of your
   Apple TV app's property. A tvOS app with a bundle ID of its own needs a property of its own.
5. Run on an Apple TV simulator.

## Demo mode

Edit the scheme's Run arguments and add `-ConsentIQDemo YES` to run against canned answers
(`App/DemoServer.swift`) instead of a property: the TCF screens show IAB's standard texts with
fictional partners, and nothing is recorded. The TC string in demo mode is a placeholder, not a
real one, and the CMP ID is a placeholder too.

The UI tests launch the app in demo mode and drive it with `XCUIRemote`: the first layer and its
footer, every detail layer, a vendor's details and privacy policy code, Google ad partners,
legitimate interest with Object to all, Save, Accept all and Reject all, a reopened screen closed
with Menu, and a first prompt closed with Menu that asks again on the next launch. Each layer is kept
as a screenshot in the test results.
