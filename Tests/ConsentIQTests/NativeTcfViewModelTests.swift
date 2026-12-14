import XCTest
@testable import ConsentIQ

@MainActor
final class NativeTcfViewModelTests: XCTestCase {
    private func model(
        reopen: Bool = false,
        consent: ConsentState = ConsentIQ.defaultConsent,
        json: String = NativeTcfFixtures.showJSON()
    ) throws -> NativeTcfViewModel {
        NativeTcfViewModel(screen: try NativeTcfFixtures.screen(json), reopen: reopen, consent: consent)
    }

    func testAFirstPromptOpensOnTheFirstLayerAndMenuThereClosesIt() throws {
        let model = try model()
        var closed = 0
        model.onClose = { closed += 1 }

        XCTAssertEqual(model.layer, .first)
        XCTAssertEqual(model.title, "We value your privacy")
        XCTAssertEqual(model.rejectLabel, "Reject all")
        model.open(.purposes)
        model.exit()
        XCTAssertEqual(closed, 0, "Menu inside the screens goes back first")
        model.exit()

        XCTAssertEqual(closed, 1)
    }

    func testMenuGoesBackOneLayerAtATime() throws {
        let model = try model()
        model.open(.purposes)
        model.open(.vendors)
        model.open(.vendor(755))
        model.open(.vendor(755))

        XCTAssertEqual(model.stack, [.first, .purposes, .vendors, .vendor(755)])
        model.exit()
        XCTAssertEqual(model.layer, .vendors)
        model.exit()
        model.exit()
        XCTAssertEqual(model.layer, .first)
        XCTAssertFalse(model.canGoBack)
    }

    func testAReopenedScreenStartsOnTheDetailLayerClosesAndReadsWithdraw() throws {
        let model = try model(reopen: true)
        var closed = 0
        model.onClose = { closed += 1 }

        XCTAssertEqual(model.layer, .purposes)
        XCTAssertEqual(model.rejectLabel, "Withdraw all consent")
        model.exit()
        XCTAssertEqual(closed, 1)
    }

    func testDecisionsReportTheirScopeAndScreenOnce() throws {
        let model = try model()
        var decided: [String] = []
        model.onDecide = { scope, screen in decided.append("\(scope.rawValue):\(screen)") }

        model.acceptAll()
        model.rejectAll()
        XCTAssertEqual(decided, ["all:1"], "a second press while deciding is ignored")
        XCTAssertTrue(model.isDeciding)

        model.decisionFailed()
        model.open(.legitimateInterest)
        model.rejectAll()
        XCTAssertEqual(decided, ["all:1", "none:2"])
    }

    func testTogglesStartFromTheServersInitialChoices() throws {
        let initial = #"{"purposeConsents":[1,2],"purposeLegInts":[7],"specialFeatureOptins":[],"#
            + #""vendorConsents":[755],"vendorLegInts":[755,9],"atpConsents":[89]}"#
        let model = try model(json: NativeTcfFixtures.showJSON(initialChoices: initial))

        XCTAssertTrue(model.isOn(.purpose(2)))
        XCTAssertTrue(model.isOn(.atp(89)))
        model.flip(.purpose(2))
        model.flip(.vendor(1))
        XCTAssertFalse(model.isOn(.purpose(2)))
        XCTAssertTrue(model.isOn(.vendor(1)))

        model.objectToAll()
        XCTAssertTrue(model.choices.purposeLegInts.isEmpty)
        XCTAssertTrue(model.choices.vendorLegInts.isEmpty)
        XCTAssertEqual(model.choices.vendorConsents, [755, 1], "object to all leaves consent alone")
    }

    func testRequiredCategoriesStayOnAndTheAppsConsentWins() throws {
        let model = try model(reopen: true, consent: ["necessary": true, "analytics": true])

        XCTAssertTrue(model.isOn(.category("necessary")))
        XCTAssertTrue(model.isOn(.category("analytics")), "the SDK's current choice wins over the server's default")
        model.flip(.category("necessary"))
        XCTAssertTrue(model.isOn(.category("necessary")))
        model.flip(.category("analytics"))
        XCTAssertEqual(model.consent["analytics"], false)
    }

    func testListsFollowTheContract() throws {
        let model = try model()

        XCTAssertEqual(model.consentPurposes.map(\.id), [1, 2], "a purpose only under legitimate interest is not a consent toggle")
        XCTAssertEqual(model.legIntPurposes.map(\.id), [7])
        XCTAssertEqual(model.legIntPurposes.first?.name, "Measure advertising performance", "an LI-only purpose keeps its name")
        XCTAssertEqual(model.legIntPurposes.first?.partnerCountLabel, "2 partners")
        XCTAssertEqual(model.item(.purpose, 7)?.illustrations, ["A click"])
        XCTAssertEqual(model.sortedVendors.map(\.name), ["AdBeacon", "Example Exchange", "Google Advertising Products"])
        XCTAssertEqual(model.legIntVendors.map(\.id), [9, 755])
        XCTAssertTrue(model.hasLegitimateInterest)
        XCTAssertEqual(model.purposeName(7), "Measure advertising performance")
        XCTAssertEqual(model.purposeName(99), "#99")
        model.open(.item(.purpose, 2))
        XCTAssertEqual(model.title, "Use limited data to select advertising")
        model.open(.vendor(9))
        XCTAssertEqual(model.title, "AdBeacon")
    }

    func testLabelsFallBackToEnglishOnlyWhereTheServerSentNone() throws {
        let model = try model()

        XCTAssertEqual(model.label("scanToOpen"), "Scan to open")
        XCTAssertEqual(model.label("atpTitle"), "Other Google ad partners")
        XCTAssertEqual(model.label("futureCount"), "", "a label that is not plain text is dropped, not fatal")
        XCTAssertEqual(model.label("unknown"), "")
    }

    func testOnlyWebAddressesBecomeCodes() {
        XCTAssertNotNil(NativeTcfViewModel.linkURL("https://policies.google.com/privacy"))
        XCTAssertNil(NativeTcfViewModel.linkURL("javascript:alert(1)"))
        XCTAssertNil(NativeTcfViewModel.linkURL("mailto:a@b.c"))
        XCTAssertNil(NativeTcfViewModel.linkURL(nil))
    }

    func testStorageLinesNameTypeDurationAndDomains() throws {
        let model = try model()
        let entries = try JSONDecoder().decode([TcfDeviceStorage].self, from: Data("""
        [{"identifier":"a","type":"cookie","maxAgeSeconds":0,"domains":["x.test"]},
         {"identifier":"b","type":"web","maxAgeSeconds":null,"domains":[]},
         {"identifier":"c","type":"cookie","maxAgeSeconds":86400,"domains":[]}]
        """.utf8))

        XCTAssertEqual(entries.map(model.storageLine), [
            "a · Cookie · Until you close the browser · x.test",
            "b · Browser storage",
            "c · Cookie · Up to 1 day",
        ])
    }

    func testNothingChangesWhileADecisionIsBeingRecorded() throws {
        let model = try model(reopen: true)
        var closed = 0
        model.onClose = { closed += 1 }
        model.onDecide = { _, _ in }
        XCTAssertTrue(model.menuIsHandled)

        model.save()
        model.flip(.purpose(1))
        model.open(.vendors)
        model.objectToAll()
        model.exit()

        XCTAssertFalse(model.isOn(.purpose(1)))
        XCTAssertEqual(model.layer, .purposes)
        XCTAssertEqual(closed, 0)
        XCTAssertFalse(model.menuIsHandled)
    }

    func testMenuIsSwallowedOnlyWhileDeciding() throws {
        let model = try model()
        model.onDecide = { _, _ in }
        XCTAssertTrue(model.menuIsHandled)
        model.acceptAll()
        XCTAssertFalse(model.menuIsHandled)
    }

    func testTheAppsSavedCategoriesApplyOnlyOnReopen() throws {
        let first = try model(consent: ["necessary": true, "analytics": true])
        XCTAssertFalse(first.isOn(.category("analytics")), "a first prompt starts from the server's defaults")
        let reopened = try model(reopen: true, consent: ["necessary": true, "analytics": true])
        XCTAssertTrue(reopened.isOn(.category("analytics")))
    }

    func testARefreshedScreenStartsOverAndKeepsOnlyWhatIsStillOffered() throws {
        let initial = #"{"purposeConsents":[1,2],"purposeLegInts":[7],"specialFeatureOptins":[],"#
            + #""vendorConsents":[755,1],"vendorLegInts":[],"atpConsents":[89]}"#
        let model = try model(json: NativeTcfFixtures.showJSON(initialChoices: initial))
        model.onDecide = { _, _ in }
        model.open(.vendors)
        model.save()

        let fresh = try NativeTcfFixtures.screen(NativeTcfFixtures.showJSON(vendorListVersion: 102)
            .replacingOccurrences(of: #""id": 1, "name": "Example Exchange""#, with: #""id": 31, "name": "Example Exchange""#))
        model.refresh(with: fresh)

        XCTAssertFalse(model.isDeciding)
        XCTAssertEqual(model.layer, .first)
        XCTAssertEqual(model.screen.vendorListVersion, 102)
        XCTAssertEqual(model.choices.vendorConsents, [755], "a vendor the new list lacks is dropped")
        XCTAssertEqual(model.choices.purposeConsents, [1, 2])
    }
}
