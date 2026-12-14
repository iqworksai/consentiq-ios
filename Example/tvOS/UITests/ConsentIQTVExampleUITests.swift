import XCTest

/// Drives the demo app with the Siri Remote as a viewer would, and keeps a screenshot of each layer.
final class ConsentIQTVExampleUITests: XCTestCase {
    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-ConsentIQDemo", "YES"]
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Presses `direction` until `id` has focus.
    @discardableResult
    private func focus(
        _ id: String,
        moving direction: XCUIRemote.Button,
        limit: Int = 40,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIElement {
        let target = element(id)
        // A row of a lazy list exists only once it is scrolled near, so existence is checked first.
        for _ in 0..<limit where !(target.exists && target.hasFocus) {
            remote.press(direction)
        }
        XCTAssertTrue(target.exists && target.hasFocus, "\(id) never took focus", file: file, line: line)
        return target
    }

    private func keyLine(_ prefix: String) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func title(is text: String, file: StaticString = #filePath, line: UInt = #line) {
        let title = element("tcf.title")
        XCTAssertTrue(title.waitForExistence(timeout: 10), file: file, line: line)
        XCTAssertEqual(title.label, text, file: file, line: line)
    }

    private func resetToFirstPrompt() {
        app.launch()
        if !element("tcf.title").waitForExistence(timeout: 8) {
            focus("example.reset", moving: .down)
            remote.press(.select)
        }
        title(is: "We value your privacy")
    }

    func testFirstLayerToRejectAll() {
        resetToFirstPrompt()
        snapshot("01-first-layer")

        focus("tcf.accept", moving: .down)
        snapshot("02-first-layer-footer")
        focus("tcf.reject", moving: .right)
        remote.press(.select)

        XCTAssertTrue(element("example.privacyChoices").waitForExistence(timeout: 10))
        XCTAssertTrue(keyLine("IABTCF_TCString = DEMO-NONE").waitForExistence(timeout: 5))
        snapshot("03-keys-after-reject")
    }

    func testMenuClosesAFirstPromptWhichAsksAgainNextLaunch() {
        resetToFirstPrompt()
        focus("tcf.accept", moving: .down)
        focus("tcf.customize", moving: .right)
        remote.press(.select)
        title(is: "Manage your choices")
        // Inside the screens Menu goes back a layer first.
        remote.press(.menu)
        title(is: "We value your privacy")

        remote.press(.menu)
        XCTAssertTrue(element("example.privacyChoices").waitForExistence(timeout: 5))
        XCTAssertFalse(element("tcf.title").exists)
        XCTAssertFalse(keyLine("IABTCF_TCString").exists, "nothing was decided, so no TC string")
        snapshot("17-first-prompt-closed-with-menu")

        app.terminate()
        app.launch()
        title(is: "We value your privacy")
    }

    func testEveryLayerThenSave() {
        resetToFirstPrompt()

        focus("tcf.accept", moving: .down)
        focus("tcf.customize", moving: .right)
        remote.press(.select)
        title(is: "Manage your choices")
        snapshot("04-purposes")

        focus("tcf.row.p1", moving: .down)
        focus("tcf.toggle.p1", moving: .right)
        remote.press(.select)
        XCTAssertEqual(element("tcf.toggle.p1").value as? String, "1")
        focus("tcf.row.f1", moving: .down, limit: 80)
        snapshot("05-special-purposes-and-features")
        focus("tcf.row.canalytics", moving: .down, limit: 40)
        focus("tcf.toggle.canalytics", moving: .right)
        remote.press(.select)
        snapshot("06-own-categories")

        focus("tcf.link.legint", moving: .up, limit: 80)
        focus("tcf.link.vendors", moving: .left)
        remote.press(.select)
        title(is: "Our partners")
        snapshot("07-vendors")

        focus("tcf.row.v1001", moving: .down)
        remote.press(.select)
        title(is: "Northwind Ads (demo)")
        snapshot("08-vendor-detail")
        for _ in 0..<12 { remote.press(.down) }
        snapshot("09-vendor-detail-storage")
        let claim = element("tcf.vendor.claim")
        let privacy = element("tcf.vendor.privacy")
        for _ in 0..<40 where !(claim.exists && claim.hasFocus) && !(privacy.exists && privacy.hasFocus) {
            remote.press(.up)
        }
        focus("tcf.vendor.privacy", moving: .left)
        remote.press(.select)
        XCTAssertTrue(element("tcf.linkCode").waitForExistence(timeout: 5))
        snapshot("10-privacy-policy-code")
        remote.press(.menu)
        remote.press(.menu)
        title(is: "Our partners")

        focus("tcf.row.a89", moving: .down, limit: 60)
        focus("tcf.toggle.a89", moving: .right)
        snapshot("11-google-ad-partners")
        remote.press(.menu)
        title(is: "Manage your choices")

        // Back on the detail layer, focus returns to the link it left from.
        XCTAssertTrue(element("tcf.link.vendors").hasFocus)
        focus("tcf.link.legint", moving: .right)
        remote.press(.select)
        title(is: "Legitimate interest")
        snapshot("12-legitimate-interest")
        focus("tcf.objectAll", moving: .down)
        remote.press(.select)
        snapshot("13-objected-to-all")

        let footer = ["tcf.accept", "tcf.reject", "tcf.save"].map(element)
        for _ in 0..<80 where !footer.contains(where: { $0.exists && $0.hasFocus }) {
            remote.press(.down)
        }
        focus("tcf.save", moving: .right)
        remote.press(.select)
        XCTAssertTrue(keyLine("IABTCF_TCString = DEMO-CUSTOM").waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["IABTCF_PurposeConsents = 10000000000"].exists)
        XCTAssertTrue(app.staticTexts["IABTCF_PurposeLegitimateInterests = 00000000000"].exists)
        snapshot("14-keys-after-custom")
    }

    func testAcceptAllThenReopenWithdraw() {
        resetToFirstPrompt()
        focus("tcf.accept", moving: .down)
        remote.press(.select)
        XCTAssertTrue(keyLine("IABTCF_TCString = DEMO-ALL").waitForExistence(timeout: 10))
        snapshot("15-keys-after-accept")

        focus("example.privacyChoices", moving: .up)
        remote.press(.select)
        title(is: "Manage your choices")
        XCTAssertEqual(element("tcf.reject").label, "Withdraw all consent")
        snapshot("16-reopen-withdraw")

        // A re-opened screen closes with Menu and changes nothing.
        remote.press(.menu)
        XCTAssertTrue(element("example.privacyChoices").waitForExistence(timeout: 5))
        XCTAssertTrue(keyLine("IABTCF_TCString = DEMO-ALL").exists)
    }
}
