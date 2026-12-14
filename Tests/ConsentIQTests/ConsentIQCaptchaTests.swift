import XCTest
@testable import ConsentIQ

@MainActor
final class ConsentIQCaptchaTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var storage: ConsentStorage!
    private var captcha: FakeCaptchaProvider!
    private var logLines: [String] = []

    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        StubURLProtocol.stubFallback(StubResponse(json: Fixtures.noConsentJSON))
        StubURLProtocol.stub("POST", Fixtures.consentPath, StubResponse(json: Fixtures.submitResultJSON))
        suiteName = "ai.iqworks.consentiq.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        storage = ConsentStorage(userDefaults: defaults)
        captcha = FakeCaptchaProvider()
        logLines = []
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func makeSDK(captchaAvailable: Bool = true) -> ConsentIQ {
        let sdk = ConsentIQ(
            storage: storage,
            urlSessionConfiguration: StubURLProtocol.sessionConfiguration,
            captchaProviderFactory: captcha.factory(available: captchaAvailable)
        )
        sdk.logSink = { [weak self] line in self?.logLines.append(line) }
        return sdk
    }

    private func stubConfig(_ json: String) {
        StubURLProtocol.stub("GET", Fixtures.configPath, StubResponse(json: json))
    }

    private func config(
        onConsentChange: ((ConsentState, MarketingConsentState) -> Void)? = nil,
        onAccept: ((ConsentOutcome) -> Void)? = nil
    ) -> ConsentIQConfig {
        ConsentIQConfig(
            propertyKey: Fixtures.propertyKey,
            apiURL: Fixtures.apiURL,
            debug: true,
            onConsentChange: onConsentChange,
            onAccept: onAccept
        )
    }

    private var posts: [RecordedRequest] {
        StubURLProtocol.requests(matching: "POST", Fixtures.consentPath)
    }

    func testSendsAFreshTokenOnEverySubmitAndNoneAtStartup() async {
        stubConfig(Fixtures.captchaConfigJSON)
        let sdk = makeSDK()

        await sdk.initialize(config())
        XCTAssertEqual(captcha.requestedAPIURLs, [Fixtures.apiURL])
        XCTAssertEqual(captcha.tokenCount, 0)

        await sdk.acceptAll()
        await sdk.rejectAll()
        await sdk.savePreferences(["analytics": true])
        await sdk.updateConsent(["marketing": true])
        await sdk.updateMarketingConsent(["email": true])

        XCTAssertEqual(posts.count, 5)
        XCTAssertEqual(posts.map { $0.json?["captchaToken"] as? String }, Array(repeating: "tok", count: 5))
        XCTAssertEqual(captcha.tokenCount, 5)
        XCTAssertFalse(logLines.contains { $0.localizedCaseInsensitiveContains("captcha") }, "\(logLines)")
    }

    private let challenge = StubResponse(status: 428, json: #"{"error":"captcha_required"}"#)

    func testBindsThePageToThePropertyKey() async {
        stubConfig(Fixtures.captchaConfigJSON)
        let sdk = makeSDK()

        await sdk.initialize(config())

        XCTAssertEqual(captcha.requestedPropertyKeys, [Fixtures.propertyKey])
    }

    func testAnswersAChallengeOnceAndRecordsTheConsent() async throws {
        stubConfig(Fixtures.configJSON())
        StubURLProtocol.stubSequence("POST", Fixtures.consentPath, [challenge, StubResponse(json: Fixtures.submitResultJSON)])
        var changes = 0
        let sdk = makeSDK()
        await sdk.initialize(config(onConsentChange: { _, _ in changes += 1 }))

        await sdk.acceptAll()

        XCTAssertEqual(posts.count, 2)
        XCTAssertNil(posts[0].json?["captchaToken"])
        XCTAssertEqual(posts[1].json?["captchaToken"] as? String, "tok")
        XCTAssertEqual(captcha.requestedPropertyKeys, [Fixtures.propertyKey])
        XCTAssertEqual(captcha.tokenCount, 1)
        XCTAssertEqual(changes, 1)
        XCTAssertNotNil(storage.loadConsent())
    }

    func testRetriesOnlyOnce() async {
        stubConfig(Fixtures.configJSON())
        StubURLProtocol.stub("POST", Fixtures.consentPath, challenge)
        var changes = 0
        let sdk = makeSDK()
        await sdk.initialize(config(onConsentChange: { _, _ in changes += 1 }))

        await sdk.acceptAll()

        XCTAssertEqual(posts.count, 2)
        XCTAssertEqual(captcha.tokenCount, 1)
        XCTAssertEqual(changes, 0)
        // A challenge left unanswered may pass later: the decision stands locally and waits to be resent.
        XCTAssertNotNil(storage.loadConsent())
        XCTAssertNotNil(storage.loadPendingDecision())
    }

    func testACancelledOrTimedOutChallengeSendsNothingMore() async {
        for failure in [CaptchaError.cancelled, CaptchaError.timedOut] {
            storage.clearAll()
            StubURLProtocol.reset()
            StubURLProtocol.stubFallback(StubResponse(json: Fixtures.noConsentJSON))
            stubConfig(Fixtures.configJSON())
            StubURLProtocol.stub("POST", Fixtures.consentPath, challenge)
            captcha.result = .failure(failure)
            logLines = []
            let sdk = makeSDK()
            await sdk.initialize(config())

            await sdk.acceptAll()

            XCTAssertEqual(posts.count, 1, "\(failure)")
            XCTAssertNotNil(storage.loadPendingDecision(), "\(failure)")
            XCTAssertEqual(logLines.filter { $0 == "[ConsentIQ] Captcha check failed; consent not submitted" }.count, 1, "\(logLines)")
        }
    }

    func testAnotherRefusalIsNotAChallenge() async {
        stubConfig(Fixtures.configJSON())
        StubURLProtocol.stub("POST", Fixtures.consentPath, StubResponse(status: 403, json: #"{"error":"Origin not allowed"}"#))
        let sdk = makeSDK()
        await sdk.initialize(config())

        await sdk.acceptAll()

        XCTAssertEqual(posts.count, 1)
        XCTAssertEqual(captcha.tokenCount, 0)
    }

    func testSendsTheIdentityTokenWithEverySubmitForTheAppsOwnSubject() async throws {
        stubConfig(Fixtures.configJSON())
        let sdk = makeSDK()
        var configuration = config()
        configuration.subjectId = "user-42"
        configuration.identityToken = "v2.1700000000.abc"
        await sdk.initialize(configuration)

        await sdk.acceptAll()
        await sdk.rejectAll()

        XCTAssertEqual(posts.map { $0.json?["identityToken"] as? String }, ["v2.1700000000.abc", "v2.1700000000.abc"])
    }

    func testNeverSendsTheIdentityTokenWithAGeneratedSubject() async throws {
        stubConfig(Fixtures.configJSON())
        let sdk = makeSDK()
        var configuration = config()
        configuration.identityToken = "v2.1700000000.abc"
        await sdk.initialize(configuration)

        await sdk.acceptAll()

        XCTAssertEqual(posts.count, 1)
        XCTAssertNil(posts[0].json?["identityToken"])
    }

    func testARefusedRestoreDropsTheLocalCopyAsksAgainAndTellsTheApp() async throws {
        stubConfig(Fixtures.configJSON())
        let refused = StubResponse(status: 403, json: #"{"error":"Identity token did not verify"}"#)
        StubURLProtocol.stub("POST", Fixtures.consentLookupPath("user-42"), refused)
        storage.saveConsent(["necessary": true, "analytics": true], for: "user-42")
        var errors: [Error] = []
        let sdk = makeSDK()
        var configuration = config()
        configuration.subjectId = "user-42"
        configuration.identityToken = "v2.1.sig"
        configuration.onError = { errors.append($0) }
        await sdk.initialize(configuration)

        XCTAssertNil(storage.loadConsent(for: "user-42"))
        XCTAssertEqual(sdk.consent["analytics"], false)
        XCTAssertTrue(sdk.isSheetVisible)
        XCTAssertEqual((errors.first as? ConsentIQAPIError)?.statusCode, 403)
    }

    func testMarksAnAppChosenSubjectAsSiteAndAGeneratedOneNot() async throws {
        stubConfig(Fixtures.configJSON())
        let site = makeSDK()
        var configuration = config()
        configuration.subjectId = "user-42"
        await site.initialize(configuration)
        await site.acceptAll()

        let generated = makeSDK()
        await generated.initialize(config())
        await generated.acceptAll()

        XCTAssertEqual(posts.count, 2)
        XCTAssertEqual(posts[0].json?["subjectSource"] as? String, "site")
        XCTAssertNil(posts[1].json?["subjectSource"])
    }

    func testRestoresAnAppChosenSubjectOnlyWithItsIdentityToken() async throws {
        stubConfig(Fixtures.configJSON())
        StubURLProtocol.stub("POST", Fixtures.consentLookupPath("user-42"), StubResponse(json: Fixtures.savedConsentJSON))
        let sdk = makeSDK()
        var configuration = config()
        configuration.subjectId = "user-42"
        configuration.identityToken = "v2.1.sig"
        await sdk.initialize(configuration)

        let restore = try XCTUnwrap(StubURLProtocol.requests(matching: "POST", Fixtures.consentLookupPath("user-42")).first)
        XCTAssertEqual(restore.json?["identityToken"] as? String, "v2.1.sig")
        XCTAssertTrue(StubURLProtocol.requests(matching: "GET", Fixtures.consentLookupPath("user-42")).isEmpty)
        XCTAssertEqual(sdk.consent["analytics"], true)
    }

    func testNeverLooksUpAnAppChosenSubjectWithoutATokenAndKeepsTheLocalCopy() async throws {
        stubConfig(Fixtures.configJSON())
        storage.saveConsent(["necessary": true, "analytics": true], for: "user-42")
        let sdk = makeSDK()
        var configuration = config()
        configuration.subjectId = "user-42"
        await sdk.initialize(configuration)

        XCTAssertTrue(StubURLProtocol.requests(matching: "GET", Fixtures.consentLookupPath("user-42")).isEmpty)
        XCTAssertTrue(StubURLProtocol.requests(matching: "POST", Fixtures.consentLookupPath("user-42")).isEmpty)
        XCTAssertEqual(sdk.consent["analytics"], true)
    }

    func testRefusesAnAppChosenSubjectIdWithAColon() async throws {
        stubConfig(Fixtures.configJSON())
        let sdk = makeSDK()
        var errors: [Error] = []
        var configuration = config()
        configuration.subjectId = "site:user-42"
        configuration.onError = { errors.append($0) }
        await sdk.initialize(configuration)
        await sdk.acceptAll()

        XCTAssertNil(sdk.subjectId)
        XCTAssertTrue(posts.isEmpty)
        XCTAssertEqual(errors.count, 1)
        XCTAssertTrue(errors.first is InvalidSubjectIdError)
        XCTAssertTrue(logLines.contains { $0.contains("may not contain ':'") })
    }

    func testSendsNoIdentityTokenUnlessGiven() async throws {
        stubConfig(Fixtures.configJSON())
        let sdk = makeSDK()
        await sdk.initialize(config())

        await sdk.acceptAll()

        let body = try XCTUnwrap(posts.first?.json)
        XCTAssertNil(body["identityToken"])
    }

    func testFailureSendsNothingAndKeepsLocalState() async throws {
        stubConfig(Fixtures.captchaConfigJSON)
        captcha.result = .failure(CaptchaError.timedOut)
        var changes = 0
        var accepted = 0
        let sdk = makeSDK()
        await sdk.initialize(config(onConsentChange: { _, _ in changes += 1 }, onAccept: { _ in accepted += 1 }))

        await sdk.acceptAll()

        XCTAssertEqual(captcha.tokenCount, 1)
        XCTAssertEqual(posts.count, 0)
        XCTAssertEqual(sdk.consent["analytics"], true)
        XCTAssertFalse(sdk.isSheetVisible)
        XCTAssertEqual(accepted, 1)
        XCTAssertEqual(changes, 0)
        XCTAssertNil(storage.loadConsent())
        XCTAssertEqual(logLines.filter { $0 == "[ConsentIQ] Captcha check failed; consent not submitted" }.count, 1, "\(logLines)")
        let subjectId = try XCTUnwrap(sdk.subjectId)
        XCTAssertFalse(logLines.contains { $0.contains(subjectId) }, "\(logLines)")
    }

    func testNotRequiredNeverAsksForAToken() async throws {
        stubConfig(Fixtures.configJSON())
        let sdk = makeSDK()

        await sdk.initialize(config())
        await sdk.acceptAll()

        XCTAssertEqual(captcha.requestedAPIURLs, [])
        XCTAssertEqual(captcha.tokenCount, 0)
        let body = try XCTUnwrap(posts.first?.json)
        XCTAssertNil(body["captchaToken"])
        XCTAssertFalse(logLines.contains { $0.localizedCaseInsensitiveContains("captcha") }, "\(logLines)")
    }

    func testRequiredWithoutASiteKeySubmitsWithoutAToken() async throws {
        stubConfig(Fixtures.configJSON(requireCaptcha: true, turnstileSiteKey: nil))
        let sdk = makeSDK()

        await sdk.initialize(config())
        await sdk.acceptAll()

        XCTAssertEqual(captcha.tokenCount, 0)
        let body = try XCTUnwrap(posts.first?.json)
        XCTAssertNil(body["captchaToken"])
    }

    func testWithoutAProviderWarnsOnceAndSubmitsWithoutAToken() async {
        stubConfig(Fixtures.captchaConfigJSON)
        let sdk = makeSDK(captchaAvailable: false)

        await sdk.initialize(config())
        await sdk.acceptAll()
        await sdk.rejectAll()

        let expected = "[ConsentIQ] This property requires a captcha, which this platform cannot show. "
            + "Only submits App Attest proves come from this app can be recorded; otherwise turn off "
            + "\"Require captcha\" for this property in the ConsentIQ dashboard."
        XCTAssertEqual(logLines.filter { $0 == expected }.count, 1, "\(logLines)")
        XCTAssertEqual(posts.count, 2)
        XCTAssertTrue(posts.allSatisfy { $0.json?["captchaToken"] == nil })
        XCTAssertEqual(captcha.tokenCount, 0)
    }
}
