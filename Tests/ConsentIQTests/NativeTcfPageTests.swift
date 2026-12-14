import XCTest
@testable import ConsentIQ

/// The native TCF screens against the server contract, with `/screen`, `/encode` and the consent
/// route stubbed, driven through the SDK as an app would.
@MainActor
final class NativeTcfPageTests: TcfSDKTestCase {
    var presenter: FakeNativeTcfPresenter!

    override func setUp() {
        super.setUp()
        presenter = FakeNativeTcfPresenter()
        stubConfig(tcf: Fixtures.tcfJSON())
        StubURLProtocol.stub("POST", NativeTcfFixtures.screenPath, StubResponse(json: NativeTcfFixtures.showJSON()))
        StubURLProtocol.stub("POST", NativeTcfFixtures.encodePath, StubResponse(json: NativeTcfFixtures.encodeJSON()))
    }

    func makeNativeSDK() -> ConsentIQ {
        let presenter = presenter!
        let sdk = ConsentIQ(
            storage: storage,
            urlSessionConfiguration: StubURLProtocol.sessionConfiguration,
            captchaProviderFactory: FakeCaptchaProvider().factory(available: false),
            appAttestorFactory: { _ in nil },
            tcfPageFactory: { context in
                context.apiClient.map { NativeTcfPage(context: context, client: $0, screenPresenter: presenter) }
            }
        )
        sdk.logSink = { [weak self] line in self?.logLines.append(line) }
        return sdk
    }

    private func shownModel(_ sdk: ConsentIQ, autoShow: Bool = true) async throws -> NativeTcfViewModel {
        await sdk.initialize(config(autoShow: autoShow))
        await waitUntil { [presenter] in presenter?.presented.isEmpty == false }
        return try XCTUnwrap(presenter.presented.last)
    }

    private var screenBodies: [[String: Any]] {
        StubURLProtocol.requests(matching: "POST", NativeTcfFixtures.screenPath).compactMap(\.json)
    }

    private var encodeBodies: [[String: Any]] {
        StubURLProtocol.requests(matching: "POST", NativeTcfFixtures.encodePath).compactMap(\.json)
    }

    private var consentPosts: [RecordedRequest] {
        StubURLProtocol.requests(matching: "POST", Fixtures.consentPath)
    }

    func testFirstPromptAcceptAllEncodesRecordsAndWritesTheKeys() async throws {
        let sdk = makeNativeSDK()
        let model = try await shownModel(sdk)

        let screenBody = try XCTUnwrap(screenBodies.first)
        XCTAssertTrue(screenBody["stored"] is NSNull, "stored is sent as null, not left out")
        XCTAssertEqual(screenBody["reopen"] as? Bool, false)
        XCTAssertNil(screenBody["consent"], "a first prompt sends no saved categories")
        XCTAssertTrue((screenBody["langs"] as? [String])?.contains("en") == true)
        XCTAssertEqual(model.layer, .first)
        XCTAssertEqual(events, ["open"])

        model.acceptAll()
        await sdk.tcfTask?.value

        let encode = try XCTUnwrap(encodeBodies.first)
        XCTAssertEqual(encode["scope"] as? String, "all")
        XCTAssertEqual(encode["screen"] as? Int, 1)
        XCTAssertEqual(encode["vendorListVersion"] as? Int, 101)
        XCTAssertEqual(encode["language"] as? String, "EN", "the TC string's ConsentLanguage is the screen's")
        XCTAssertNil(encode["choices"])

        let post = try XCTUnwrap(consentPosts.first?.json)
        XCTAssertEqual(post["tcString"] as? String, "CQ-native")
        XCTAssertEqual(post["addtlConsent"] as? String, "2~89~dv.")
        XCTAssertEqual(post["consentMethod"] as? String, "sdk")
        XCTAssertEqual(post["language"] as? String, "en")
        XCTAssertEqual((post["cookieConsents"] as? [String: Bool])?["analytics"], true)
        XCTAssertEqual((post["context"] as? [String: Any])?["deviceType"] as? String, ConsentDeviceType.current?.rawValue)
        XCTAssertEqual(post["subjectId"] as? String, sdk.subjectId)
        XCTAssertNil(post["captchaToken"])

        XCTAssertEqual(standard.string(forKey: "IABTCF_TCString"), "CQ-native")
        XCTAssertEqual(standard.object(forKey: "IABTCF_PolicyVersion") as? Int, 5)
        XCTAssertEqual(standard.string(forKey: "IABTCF_AddtlConsent"), "2~89~dv.")
        XCTAssertEqual(standard.object(forKey: "IABTCF_CmpSdkID") as? Int, 300)
        XCTAssertEqual(storage.loadTcfStored()?["tcString"] as? String, "CQ-native")
        XCTAssertEqual(sdk.consent["analytics"], true)
        XCTAssertEqual(events, ["open", "accept", "change:true"])
        XCTAssertTrue(errors.isEmpty, "\(errors)")
        XCTAssertGreaterThanOrEqual(presenter.dismissCount, 1)
    }

    func testRejectAllOnTheFirstLayerIsScreenOne() async throws {
        let rejected = NativeTcfFixtures.encodeJSON(addtlConsent: false, analytics: false)
        StubURLProtocol.stub("POST", NativeTcfFixtures.encodePath, StubResponse(json: rejected))
        let sdk = makeNativeSDK()
        let model = try await shownModel(sdk)

        model.rejectAll()
        await sdk.tcfTask?.value

        XCTAssertEqual(encodeBodies.first?["scope"] as? String, "none")
        XCTAssertEqual(encodeBodies.first?["screen"] as? Int, 1)
        XCTAssertNil(consentPosts.first?.json?["addtlConsent"])
        XCTAssertEqual(events, ["open", "reject", "change:false"])
    }

    func testSaveFromTheDetailLayerSendsTheTogglesAsScreenTwo() async throws {
        let sdk = makeNativeSDK()
        let model = try await shownModel(sdk)

        model.open(.purposes)
        model.flip(.purpose(1))
        model.flip(.specialFeature(1))
        model.flip(.category("analytics"))
        model.flip(.category("necessary"))
        model.save()
        await sdk.tcfTask?.value

        let encode = try XCTUnwrap(encodeBodies.first)
        XCTAssertEqual(encode["scope"] as? String, "custom")
        XCTAssertEqual(encode["screen"] as? Int, 2)
        let choices = try XCTUnwrap(encode["choices"] as? [String: [Int]])
        XCTAssertEqual(choices["purposeConsents"], [1])
        XCTAssertEqual(choices["specialFeatureOptins"], [1])
        XCTAssertEqual(choices["vendorConsents"], [])
        let consent = try XCTUnwrap(encode["consent"] as? [String: Bool])
        XCTAssertEqual(consent["necessary"], true)
        XCTAssertEqual(consent["analytics"], true)
        XCTAssertEqual(Set(consent.keys), ["necessary", "analytics"], "a first prompt sends the screen's categories only")
        XCTAssertEqual(events, ["open", "save", "change:true"])
    }

    func testACurrentDecisionShowsNothing() async {
        StubURLProtocol.stub("POST", NativeTcfFixtures.screenPath, StubResponse(json: NativeTcfFixtures.currentJSON))
        let sdk = makeNativeSDK()

        await initialize(sdk)

        XCTAssertTrue(presenter.presented.isEmpty)
        XCTAssertEqual(standard.object(forKey: "IABTCF_gdprApplies") as? Int, 1)
        XCTAssertTrue(encodeBodies.isEmpty)
        XCTAssertFalse(sdk.isSheetVisible)
    }

    func testAChangedVendorListIsFetchedAgainAndTheSameTogglesSentOnce() async throws {
        StubURLProtocol.stubSequence("POST", NativeTcfFixtures.screenPath, [
            StubResponse(json: NativeTcfFixtures.showJSON(vendorListVersion: 101)),
            StubResponse(json: NativeTcfFixtures.showJSON(vendorListVersion: 102)),
        ])
        StubURLProtocol.stubSequence("POST", NativeTcfFixtures.encodePath, [
            StubResponse(status: 409, json: NativeTcfFixtures.staleListJSON),
            StubResponse(json: NativeTcfFixtures.encodeJSON()),
        ])
        let sdk = makeNativeSDK()
        let model = try await shownModel(sdk)

        model.open(.purposes)
        model.flip(.purpose(2))
        model.save()
        await sdk.tcfTask?.value

        XCTAssertEqual(encodeBodies.map { $0["vendorListVersion"] as? Int }, [101, 102])
        XCTAssertEqual(encodeBodies.map { ($0["choices"] as? [String: [Int]])?["purposeConsents"] }, [[2], [2]])
        XCTAssertEqual(screenBodies.count, 2)
        XCTAssertEqual(consentPosts.count, 1)
        XCTAssertEqual(standard.string(forKey: "IABTCF_TCString"), "CQ-native")
    }

    func testAChangedListThatReadsDifferentlyIsShownAgainBeforeAnyRetry() async throws {
        let changed = NativeTcfFixtures.showJSON(vendorListVersion: 102)
            .replacingOccurrences(of: #""id": 1, "name": "Example Exchange""#, with: #""id": 31, "name": "Example Exchange""#)
        StubURLProtocol.stubSequence("POST", NativeTcfFixtures.screenPath, [
            StubResponse(json: NativeTcfFixtures.showJSON(vendorListVersion: 101)),
            StubResponse(json: changed),
        ])
        StubURLProtocol.stubSequence("POST", NativeTcfFixtures.encodePath, [
            StubResponse(status: 409, json: NativeTcfFixtures.staleListJSON),
            StubResponse(json: NativeTcfFixtures.encodeJSON()),
        ])
        let sdk = makeNativeSDK()
        let model = try await shownModel(sdk)

        model.acceptAll()
        await waitUntil { model.screen.vendorListVersion == 102 }

        XCTAssertEqual(encodeBodies.count, 1, "nothing is encoded the viewer has not seen")
        XCTAssertFalse(model.isDeciding)
        XCTAssertEqual(model.layer, .first)
        XCTAssertTrue(consentPosts.isEmpty)

        model.acceptAll()
        await sdk.tcfTask?.value
        XCTAssertEqual(encodeBodies.map { $0["vendorListVersion"] as? Int }, [101, 102])
        XCTAssertEqual(standard.string(forKey: "IABTCF_TCString"), "CQ-native")
    }

    func testMenuOnAFirstPromptsFirstLayerClosesItAndRecordsNothing() async throws {
        let sdk = makeNativeSDK()
        let model = try await shownModel(sdk)

        model.exit()
        await sdk.tcfTask?.value

        XCTAssertEqual(events, ["open", "close"])
        XCTAssertTrue(encodeBodies.isEmpty)
        XCTAssertTrue(consentPosts.isEmpty)
        XCTAssertNil(standard.string(forKey: "IABTCF_TCString"))
        XCTAssertNil(standard.object(forKey: "IABTCF_gdprApplies"))
        XCTAssertNil(storage.loadTcfStored(), "the next launch asks again")
    }

    func testAListStillStaleAfterOneRetryFallsBackToTheSheet() async throws {
        StubURLProtocol.stub("POST", NativeTcfFixtures.encodePath, StubResponse(status: 409, json: NativeTcfFixtures.staleListJSON))
        let sdk = makeNativeSDK()
        let model = try await shownModel(sdk)

        model.acceptAll()
        await sdk.tcfTask?.value

        XCTAssertEqual(encodeBodies.count, 2)
        XCTAssertTrue(consentPosts.isEmpty)
        XCTAssertEqual(errorCodes, [NativeTcfPage.decisionFailed])
        XCTAssertTrue(sdk.isSheetVisible)
        XCTAssertNil(standard.string(forKey: "IABTCF_TCString"))
    }

    func testTcfOffOnTheServerTurnsTcfOffAndShowsTheSheet() async {
        StubURLProtocol.stub("POST", NativeTcfFixtures.screenPath, StubResponse(status: 409, json: NativeTcfFixtures.tcfOffJSON))
        let sdk = makeNativeSDK()

        await initialize(sdk)

        XCTAssertFalse(sdk.isTcfActive)
        XCTAssertTrue(sdk.isSheetVisible)
        XCTAssertNil(standard.object(forKey: "IABTCF_CmpSdkID"))
        XCTAssertTrue(presenter.presented.isEmpty)
    }

    func testAScreenThatFailsToLoadFallsBackToTheSheet() async {
        // An unreadable vendor list is a 503, a failure like any other.
        StubURLProtocol.stub("POST", NativeTcfFixtures.screenPath, StubResponse(status: 503, json: #"{"error":"Vendor list unavailable"}"#))
        let sdk = makeNativeSDK()

        await initialize(sdk)

        XCTAssertEqual(errorCodes, [TcfError.startFailed])
        XCTAssertTrue(sdk.isSheetVisible)
        XCTAssertTrue(sdk.isTcfActive)
    }

    func testACaptchaRefusalIsFinalLoggedAndNotRetried() async throws {
        StubURLProtocol.stub("POST", Fixtures.consentPath, StubResponse(
            status: 400,
            json: #"{"status":400,"success":false,"error":"Captcha verification failed. Please try again.","errorCode":"CAPTCHA_FAILED"}"#
        ))
        let sdk = makeNativeSDK()
        let model = try await shownModel(sdk)

        model.acceptAll()
        await sdk.tcfTask?.value

        XCTAssertEqual(consentPosts.count, 1)
        XCTAssertEqual((errors.first as? ConsentIQAPIError)?.statusCode, 400)
        XCTAssertTrue(logLines.contains("[ConsentIQ] \(ConsentIQLogger.captchaUnavailableRefusal)"), "\(logLines)")
        XCTAssertTrue(storage.isUnrecorded(propertyKey: Fixtures.propertyKey))
        XCTAssertNil(storage.loadTcfStored())
        XCTAssertEqual(standard.string(forKey: "IABTCF_TCString"), "CQ-native", "the decision still applies this session")
    }

    func testAnUnansweredRecordIsBoundedAndReportedUnrecorded() async throws {
        StubURLProtocol.stub("POST", Fixtures.consentPath, StubResponse(json: Fixtures.submitResultJSON, delay: 2))
        let presenter = presenter!
        let sdk = ConsentIQ(
            storage: storage,
            urlSessionConfiguration: StubURLProtocol.sessionConfiguration,
            captchaProviderFactory: FakeCaptchaProvider().factory(available: false),
            appAttestorFactory: { _ in nil },
            tcfPageFactory: { context in
                let page = NativeTcfPage(context: context, client: context.apiClient!, screenPresenter: presenter)
                page.recordTimeoutNanoseconds = 100_000_000
                return page
            }
        )
        let model = try await shownModel(sdk)

        model.acceptAll()
        await sdk.tcfTask?.value

        XCTAssertEqual((errors.first as? ConsentIQAPIError)?.statusCode, 0)
        XCTAssertTrue(storage.isUnrecorded(propertyKey: Fixtures.propertyKey))
    }

    func testADecisionWithoutKeysIsNeitherRecordedNorApplied() async throws {
        let noKeys = NativeTcfFixtures.encodeJSON(keys: "{}")
        StubURLProtocol.stub("POST", NativeTcfFixtures.encodePath, StubResponse(json: noKeys))
        let sdk = makeNativeSDK()
        let model = try await shownModel(sdk)

        model.acceptAll()
        await sdk.tcfTask?.value

        XCTAssertTrue(consentPosts.isEmpty)
        XCTAssertEqual(errorCodes, [TcfError.invalidDecision])
        XCTAssertTrue(sdk.isSheetVisible)
    }

    func testReopenStartsOnTheDetailLayerAndMenuClosesIt() async throws {
        let sdk = makeNativeSDK()
        await sdk.initialize(config(autoShow: false))
        events = []

        sdk.showPrivacyChoices()
        await waitUntil { [presenter] in presenter?.presented.isEmpty == false }
        let model = try XCTUnwrap(presenter.presented.last)

        XCTAssertEqual(screenBodies.last?["reopen"] as? Bool, true)
        XCTAssertEqual((screenBodies.last?["consent"] as? [String: Bool])?["necessary"], true, "a reopen sends saved categories")
        XCTAssertTrue(model.reopen)
        XCTAssertEqual(model.layer, .purposes)
        XCTAssertEqual(model.rejectLabel, "Withdraw all consent")

        model.open(.vendors)
        model.exit()
        XCTAssertEqual(model.layer, .purposes)
        model.exit()
        await sdk.tcfTask?.value

        XCTAssertEqual(events, ["open", "close"])
        XCTAssertTrue(encodeBodies.isEmpty)
        XCTAssertGreaterThanOrEqual(presenter.dismissCount, 1)
    }

    func testReopenSendsTheStoredDecision() async throws {
        storage.saveTcfStored(["tcString": "CQ-old", "vendorIds": [1, 755]])
        let sdk = makeNativeSDK()
        await sdk.initialize(config(autoShow: false))

        sdk.showPrivacyChoices()
        await waitUntil { [presenter] in presenter?.presented.isEmpty == false }

        let stored = try XCTUnwrap(screenBodies.last?["stored"] as? [String: Any])
        XCTAssertEqual(stored["tcString"] as? String, "CQ-old")
        XCTAssertEqual(stored["vendorIds"] as? [Int], [1, 755])
    }

    func testADecisionThatOutlivesItsDeadlineFallsBackToTheSheet() async throws {
        StubURLProtocol.stub("POST", NativeTcfFixtures.encodePath, StubResponse(json: NativeTcfFixtures.encodeJSON(), delay: 3))
        let presenter = presenter!
        let sdk = ConsentIQ(
            storage: storage,
            urlSessionConfiguration: StubURLProtocol.sessionConfiguration,
            captchaProviderFactory: FakeCaptchaProvider().factory(available: false),
            appAttestorFactory: { _ in nil },
            tcfPageFactory: { context in
                let page = NativeTcfPage(context: context, client: context.apiClient!, screenPresenter: presenter)
                page.decisionTimeoutNanoseconds = 200_000_000
                return page
            }
        )
        let model = try await shownModel(sdk)

        model.acceptAll()
        await sdk.tcfTask?.value

        XCTAssertEqual(errorCodes, [TcfError.decisionFailed])
        XCTAssertTrue(consentPosts.isEmpty)
        XCTAssertTrue(sdk.isSheetVisible)
    }

    func testTheHostedPageIsToldTheDeviceType() async throws {
        let sdk = makeSDK()
        await sdk.initialize(config(autoShow: false))
        sdk.showPrivacyChoices()
        await waitUntil { [page] in page?.startOptions.isEmpty == false }

        let options = try XCTUnwrap(page.startOptions.first)
        XCTAssertEqual(options.arguments["deviceType"] as? String, ConsentDeviceType.current?.rawValue)
    }

    func testNothingToPresentFromFallsBackToTheSheet() async {
        presenter.accepts = false
        let sdk = makeNativeSDK()

        await initialize(sdk)

        XCTAssertEqual(errorCodes, [TcfError.noPresenter])
        XCTAssertTrue(sdk.isSheetVisible)
    }

    func testAnAppDismissingTheScreenClosesTheRun() async throws {
        let sdk = makeNativeSDK()
        _ = try await shownModel(sdk)

        presenter.onDismissedExternally?()
        await sdk.tcfTask?.value

        XCTAssertEqual(events, ["open", "close"])
        XCTAssertTrue(encodeBodies.isEmpty)
    }

    func testOpeningAVendorLoadsItsDeviceStorage() async throws {
        StubURLProtocol.stub("GET", NativeTcfFixtures.deviceStoragePath(755), StubResponse(json: """
        {"disclosures":[{"identifier":"IDE","type":"cookie","maxAgeSeconds":34128000,
          "cookieRefresh":false,"domains":["*.ads.example"],"purposes":[1]}]}
        """))
        let sdk = makeNativeSDK()
        let model = try await shownModel(sdk)

        model.open(.vendor(755))
        await waitUntil { if case .loaded = model.storage[755] { return true } else { return false } }

        guard case .loaded(let entries) = model.storage[755] else { return XCTFail("not loaded") }
        XCTAssertEqual(entries.map(model.storageLine), ["IDE · Cookie · Up to 395 days · *.ads.example"])
        model.open(.vendor(1))
        XCTAssertNil(model.storage[1], "a vendor without a disclosure fetches nothing")
        XCTAssertEqual(StubURLProtocol.requests(matching: "GET", NativeTcfFixtures.deviceStoragePath(1)).count, 0)
    }

    func testThePageGetsTheClientLanguagesAndBanner() async throws {
        let sdk = makeSDK()
        var appConfig = config(autoShow: false)
        appConfig.language = "de"
        await sdk.initialize(appConfig)
        sdk.showPrivacyChoices()
        await waitUntil { [page] in page?.contexts.isEmpty == false }

        let context = try XCTUnwrap(page.contexts.first)
        XCTAssertEqual(context.apiClient?.propertyKey, Fixtures.propertyKey)
        XCTAssertEqual(context.languages, ["de"], "the app's own choice, once")
        XCTAssertEqual(context.banner?.primaryColor, "#112233")
    }

    func testTheDefaultPageMatchesThePlatform() throws {
        let client = ConsentIQAPIClient(propertyKey: Fixtures.propertyKey, apiURL: Fixtures.apiURL)
        let context = TcfPageContext(pageURL: Fixtures.apiURL, presenter: nil, apiClient: client)
        let page = makeDefaultTcfPage(context)
        #if os(tvOS)
        XCTAssertTrue(page is NativeTcfPage)
        #elseif canImport(WebKit) && canImport(UIKit)
        XCTAssertTrue(page is WebViewTcfPage)
        #else
        XCTAssertNil(page)
        #endif
    }
}
