import XCTest
import CryptoKit
@testable import ConsentIQ

@MainActor
final class PageConsentSubmitTests: XCTestCase {
    private var captcha: FakeCaptchaProvider!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var nonces = 0

    private var posts: [RecordedRequest] {
        StubURLProtocol.requests(matching: "POST", PageConsentFixtures.collectPath)
    }

    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        captcha = FakeCaptchaProvider()
        nonces = 0
    }

    private func makeConsent(
        identityToken: String? = nil,
        captchaAvailable: Bool = true,
        propertyKey: String? = nil,
        appAttestorFactory: @escaping AppAttestorFactory = { _ in nil }
    ) -> PageConsent {
        PageConsent(
            token: PageConsentFixtures.token,
            apiURL: Fixtures.apiURL,
            identityToken: identityToken,
            debug: true,
            propertyKey: propertyKey,
            session: URLSession(configuration: StubURLProtocol.sessionConfiguration),
            captchaProviderFactory: captcha.factory(available: captchaAvailable),
            appAttestorFactory: appAttestorFactory,
            now: { [unowned self] in self.clock },
            makeNonce: { [unowned self] in
                self.nonces += 1
                return "nonce-\(self.nonces)"
            },
            deviceLanguages: { ["en-US"] }
        )
    }

    private func page(_ json: String = PageConsentFixtures.consentPointJSON(), using consent: PageConsent) async throws -> ConsentPage {
        StubURLProtocol.stub("GET", PageConsentFixtures.consentPointPath, StubResponse(json: json))
        return try await consent.load()
    }

    private func stubChallenged() {
        let challenged = StubResponse(status: 428, json: PageConsentFixtures.captchaRequiredJSON)
        StubURLProtocol.stub("POST", PageConsentFixtures.collectPath, challenged)
    }

    private func stubRecorded() {
        StubURLProtocol.stub("POST", PageConsentFixtures.collectPath, StubResponse(json: PageConsentFixtures.recordedJSON))
    }

    private func failure(_ work: () async throws -> RecordedPageConsent) async -> PageConsentError? {
        do {
            _ = try await work()
            return nil
        } catch {
            return error as? PageConsentError
        }
    }

    private var granted: [String: Bool] {
        [PageConsentFixtures.requiredItemId: true, PageConsentFixtures.optionalItemId: false]
    }

    func testSubmitSendsTheContractFields() async throws {
        stubRecorded()
        let consent = makeConsent()
        let loaded = try await page(using: consent)
        var consents = granted
        consents["not-on-the-page"] = true

        let recorded = try await consent.submit(
            page: loaded,
            identifier: "  Person@Example.com ",
            consents: consents,
            noticeOpenedAt: clock.addingTimeInterval(-4.5)
        )

        XCTAssertEqual(recorded, RecordedPageConsent(consentId: "pc-1", proofHash: "hash-1", refusal: false, consents: granted))
        let post = try XCTUnwrap(posts.first)
        XCTAssertEqual(posts.count, 1)
        XCTAssertNil(post.headers["Origin"])
        XCTAssertEqual(post.headers["Content-Type"], "application/json")
        let body = try XCTUnwrap(post.json)
        XCTAssertEqual(body["token"] as? String, PageConsentFixtures.token)
        XCTAssertEqual(body["email"] as? String, "Person@Example.com")
        XCTAssertNil(body["phone"])
        XCTAssertNil(body["phoneCountry"])
        XCTAssertEqual(body["consentItemConsents"] as? [String: Bool], granted)
        XCTAssertNil(body["refusal"])
        XCTAssertEqual(body["mode"] as? String, "api")
        XCTAssertEqual(body["lang"] as? String, "en")
        XCTAssertEqual(body["nonce"] as? String, "nonce-1")
        XCTAssertEqual(body["noticeOpenedMsAgo"] as? Int, 4500)
        XCTAssertNil(body["captchaToken"])
        XCTAssertNil(body["identityToken"])
        XCTAssertNil(body["propertyKey"])
        XCTAssertEqual((body["context"] as? [String: Any])?["deviceType"] as? String, ConsentDeviceType.current?.rawValue)
        XCTAssertEqual(Set(body.keys).subtracting(["context"]), [
            "token", "email", "consentItemConsents", "mode", "lang", "nonce", "noticeOpenedMsAgo",
        ])
    }

    func testMissingItemsAreSentAsNotGrantedAndNoNoticeSendsNoTime() async throws {
        stubRecorded()
        let consent = makeConsent()
        let loaded = try await page(using: consent)

        _ = try await consent.submit(page: loaded, identifier: "a@b.co", consents: [PageConsentFixtures.requiredItemId: true])

        let body = try XCTUnwrap(posts.first?.json)
        XCTAssertEqual(body["consentItemConsents"] as? [String: Bool], granted)
        XCTAssertNil(body["noticeOpenedMsAgo"])
    }

    func testAPhoneGoesAsTypedWithTheDefaultCountryOnlyWithoutAPlus() async throws {
        stubRecorded()
        let consent = makeConsent()
        let loaded = try await page(PageConsentFixtures.consentPointJSON(identifierType: "phone", defaultCountry: "IN"), using: consent)

        _ = try await consent.submit(page: loaded, identifier: "98765 43210", consents: granted)
        _ = try await consent.submit(page: loaded, identifier: "+91 98765-43210", consents: granted)

        let bodies = posts.compactMap(\.json)
        XCTAssertEqual(bodies.count, 2)
        XCTAssertEqual(bodies[0]["phone"] as? String, "98765 43210")
        XCTAssertEqual(bodies[0]["phoneCountry"] as? String, "IN")
        XCTAssertNil(bodies[0]["email"])
        XCTAssertEqual(bodies[1]["phone"] as? String, "+91 98765-43210")
        XCTAssertNil(bodies[1]["phoneCountry"])
        XCTAssertEqual(bodies.map { $0["nonce"] as? String }, ["nonce-1", "nonce-2"], "each decision gets a fresh nonce")
    }

    func testTheAppsPhoneCountryIsSentInPlaceOfThePageDefault() async throws {
        stubRecorded()
        let consent = makeConsent()
        let loaded = try await page(
            PageConsentFixtures.consentPointJSON(identifierType: "phone", defaultCountry: "IN", recordRefusals: true),
            using: consent
        )

        _ = try await consent.submit(page: loaded, identifier: "50 123 4567", consents: granted, phoneCountry: "AE")
        _ = try await consent.refuse(page: loaded, identifier: "50 123 4567", phoneCountry: "AE")
        _ = try await consent.submit(page: loaded, identifier: "+971 50 123 4567", consents: granted, phoneCountry: "AE")
        _ = try await consent.submit(page: loaded, identifier: "50 123 4567", consents: granted, phoneCountry: "")
        _ = try await consent.refuse(page: loaded, identifier: "50 123 4567", phoneCountry: "")
        _ = try await consent.submit(page: loaded, identifier: "50 123 4567", consents: granted)

        let bodies = posts.compactMap(\.json)
        XCTAssertEqual(bodies.map { $0["phoneCountry"] as? String }, ["AE", "AE", nil, nil, nil, "IN"])
    }

    func testTheIdentityTokenPassesThroughUnchanged() async throws {
        stubRecorded()
        let consent = makeConsent(identityToken: "v2.1800000000.abcdef")
        let loaded = try await page(using: consent)

        _ = try await consent.submit(page: loaded, identifier: "a@b.co", consents: granted)

        XCTAssertEqual(posts.first?.json?["identityToken"] as? String, "v2.1800000000.abcdef")
    }

    func testARequiredItemNotGrantedIsRefusedBeforeSending() async throws {
        stubRecorded()
        let consent = makeConsent()
        let loaded = try await page(using: consent)

        let declined = await failure {
            try await consent.submit(page: loaded, identifier: "a@b.co", consents: [PageConsentFixtures.requiredItemId: false])
        }
        let missing = await failure {
            try await consent.submit(page: loaded, identifier: "a@b.co", consents: [:])
        }

        XCTAssertEqual(declined?.code, PageConsentError.Code.requiredConsentMissing)
        XCTAssertNil(declined?.statusCode)
        XCTAssertEqual(missing?.code, PageConsentError.Code.requiredConsentMissing)
        XCTAssertTrue(posts.isEmpty)
    }

    func testAnInvalidIdentifierIsRefusedBeforeSending() async throws {
        stubRecorded()
        let consent = makeConsent()
        let emailPage = try await page(using: consent)
        let phonePage = try await page(PageConsentFixtures.consentPointJSON(identifierType: "phone"), using: consent)

        for identifier in ["", "person", "person@example", "a b@c.de"] {
            let error = await failure { try await consent.submit(page: emailPage, identifier: identifier, consents: self.granted) }
            XCTAssertEqual(error?.code, PageConsentError.Code.invalidIdentifier, identifier)
            XCTAssertEqual(error?.field, "email")
        }
        for identifier in ["", "12345", "98765abc", "+1234567890123456"] {
            let error = await failure { try await consent.submit(page: phonePage, identifier: identifier, consents: self.granted) }
            XCTAssertEqual(error?.code, PageConsentError.Code.invalidIdentifier, identifier)
            XCTAssertEqual(error?.field, "phone")
        }
        XCTAssertTrue(posts.isEmpty)
    }

    func testARefusalIsRecordedOnlyWhereThePageRecordsRefusals() async throws {
        stubRecorded()
        let consent = makeConsent()
        let quiet = try await page(using: consent)
        let recording = try await page(PageConsentFixtures.consentPointJSON(recordRefusals: true), using: consent)

        let refused = await failure { try await consent.refuse(page: quiet, identifier: "a@b.co") }
        XCTAssertEqual(refused?.code, PageConsentError.Code.refusalsNotRecorded)
        XCTAssertTrue(posts.isEmpty)

        let recorded = try await consent.refuse(page: recording, identifier: "a@b.co")

        XCTAssertTrue(recorded.refusal)
        XCTAssertEqual(recorded.consents, [PageConsentFixtures.requiredItemId: false, PageConsentFixtures.optionalItemId: false])
        let body = try XCTUnwrap(posts.first?.json)
        XCTAssertEqual(body["refusal"] as? Bool, true)
        XCTAssertEqual(body["consentItemConsents"] as? [String: Bool], recorded.consents)
        XCTAssertNil(body["noticeOpenedMsAgo"])
    }

    func testANoticeThatMustBeOpenedIsCheckedBeforeSendingButNotForARefusal() async throws {
        stubRecorded()
        let consent = makeConsent()
        let loaded = try await page(
            PageConsentFixtures.consentPointJSON(presentation: #"{"requireNoticeView":true}"#, recordRefusals: true),
            using: consent
        )

        let unopened = await failure { try await consent.submit(page: loaded, identifier: "a@b.co", consents: self.granted) }

        XCTAssertEqual(unopened?.code, PageConsentError.Code.noticeNotOpened)
        XCTAssertNil(unopened?.statusCode)
        XCTAssertTrue(posts.isEmpty)

        _ = try await consent.submit(page: loaded, identifier: "a@b.co", consents: granted, noticeOpenedAt: clock)
        _ = try await consent.refuse(page: loaded, identifier: "a@b.co")

        XCTAssertEqual(posts.count, 2)
        XCTAssertEqual(posts.first?.json?["noticeOpenedMsAgo"] as? Int, 0)
        XCTAssertEqual(posts.last?.json?["refusal"] as? Bool, true)
    }

    func testAPageNeedingTheHostedPageRecordsNothingNatively() async throws {
        stubRecorded()
        let consent = makeConsent()
        let loaded = try await page(PageConsentFixtures.consentPointJSON(consentVariant: "child", recordRefusals: true), using: consent)

        let submitted = await failure { try await consent.submit(page: loaded, identifier: "a@b.co", consents: self.granted) }
        let refused = await failure { try await consent.refuse(page: loaded, identifier: "a@b.co") }

        XCTAssertEqual(submitted?.code, PageConsentError.Code.hostedPageRequired)
        XCTAssertEqual(refused?.code, PageConsentError.Code.hostedPageRequired)
        XCTAssertTrue(posts.isEmpty)
        XCTAssertEqual(captcha.tokenCount, 0)
    }

    func testAChallengeIsAnsweredWithOneCaptchaAndOneRetryOfTheSameDecision() async throws {
        StubURLProtocol.stubSequence("POST", PageConsentFixtures.collectPath, [
            StubResponse(status: 428, json: PageConsentFixtures.captchaRequiredJSON),
            StubResponse(json: PageConsentFixtures.recordedJSON),
        ])
        let consent = makeConsent()
        let loaded = try await page(using: consent)

        let recorded = try await consent.submit(page: loaded, identifier: "a@b.co", consents: granted)

        XCTAssertEqual(recorded.consentId, "pc-1")
        XCTAssertEqual(captcha.tokenCount, 1)
        XCTAssertEqual(captcha.requestedAPIURLs, [Fixtures.apiURL])
        XCTAssertEqual(captcha.requestedPropertyKeys, [PageConsentFixtures.token], "the captcha page is bound by the page token")
        let bodies = posts.compactMap(\.json)
        XCTAssertEqual(bodies.count, 2)
        XCTAssertNil(bodies[0]["captchaToken"])
        XCTAssertEqual(bodies[1]["captchaToken"] as? String, "tok")
        XCTAssertEqual(bodies.map { $0["nonce"] as? String }, ["nonce-1", "nonce-1"])
        XCTAssertEqual(bodies[0]["consentItemConsents"] as? [String: Bool], bodies[1]["consentItemConsents"] as? [String: Bool])
    }

    func testASecondChallengeIsNotRetried() async throws {
        stubChallenged()
        let consent = makeConsent()
        let loaded = try await page(using: consent)

        let error = await failure { try await consent.submit(page: loaded, identifier: "a@b.co", consents: self.granted) }

        XCTAssertEqual(error?.code, PageConsentError.Code.captchaFailed)
        XCTAssertEqual(error?.statusCode, 428)
        XCTAssertEqual(posts.count, 2)
        XCTAssertEqual(captcha.tokenCount, 1)
    }

    func testRequireCaptchaSolvesBeforeTheFirstPostAndNeverRetries() async throws {
        stubRecorded()
        let consent = makeConsent()
        let loaded = try await page(PageConsentFixtures.consentPointJSON(requireCaptcha: true), using: consent)

        _ = try await consent.submit(page: loaded, identifier: "a@b.co", consents: granted)

        XCTAssertEqual(captcha.tokenCount, 1)
        XCTAssertEqual(posts.count, 1)
        XCTAssertEqual(posts.first?.json?["captchaToken"] as? String, "tok")

        stubChallenged()
        let error = await failure { try await consent.submit(page: loaded, identifier: "a@b.co", consents: self.granted) }

        XCTAssertEqual(error?.code, PageConsentError.Code.captchaFailed)
        XCTAssertEqual(posts.count, 2)
        XCTAssertEqual(captcha.tokenCount, 2)
    }

    func testACaptchaThatCannotBeSolvedSendsNothingMore() async throws {
        stubRecorded()
        let unavailable = makeConsent(captchaAvailable: false)
        let required = try await page(PageConsentFixtures.consentPointJSON(requireCaptcha: true), using: unavailable)

        let noProvider = await failure { try await unavailable.submit(page: required, identifier: "a@b.co", consents: self.granted) }

        XCTAssertEqual(noProvider?.code, PageConsentError.Code.captchaFailed)
        XCTAssertTrue(posts.isEmpty)

        stubChallenged()
        captcha.result = .failure(CaptchaError.cancelled)
        let consent = makeConsent()
        let loaded = try await page(using: consent)

        let cancelled = await failure { try await consent.submit(page: loaded, identifier: "a@b.co", consents: self.granted) }

        XCTAssertEqual(cancelled?.code, PageConsentError.Code.captchaFailed)
        XCTAssertEqual(posts.count, 1)
    }

    func testRefusedSubmitsMapTheServerAnswer() async throws {
        StubURLProtocol.stub("POST", PageConsentFixtures.collectPath, StubResponse(
            status: 403,
            json: PageConsentFixtures.problemJSON(status: 403, errorCode: "FORBIDDEN", field: "mode", error: "Consent delivery not enabled")
        ))
        let consent = makeConsent()
        let loaded = try await page(using: consent)

        let error = await failure { try await consent.submit(page: loaded, identifier: "a@b.co", consents: self.granted) }

        XCTAssertEqual(error, PageConsentError(
            code: PageConsentError.Code.deliveryDisabled,
            message: "Consent delivery not enabled",
            statusCode: 403,
            field: "mode"
        ))
        XCTAssertEqual(posts.count, 1, "nothing is resent on failure")
        XCTAssertEqual(captcha.tokenCount, 0)
    }

    func testAnUnreadableAnswerOrNoAnswer() async throws {
        let consent = makeConsent()
        let loaded = try await page(using: consent)

        StubURLProtocol.stub("POST", PageConsentFixtures.collectPath, StubResponse(json: "not json"))
        let unreadable = await failure { try await consent.submit(page: loaded, identifier: "a@b.co", consents: self.granted) }
        XCTAssertEqual(unreadable?.code, PageConsentError.Code.server)

        StubURLProtocol.stub("POST", PageConsentFixtures.collectPath, StubResponse(json: #"{"success":false,"consentId":"pc-9"}"#))
        let unsuccessful = await failure { try await consent.submit(page: loaded, identifier: "a@b.co", consents: self.granted) }
        XCTAssertEqual(unsuccessful?.code, PageConsentError.Code.server)

        StubURLProtocol.stub("POST", PageConsentFixtures.collectPath, StubResponse(status: 400, json: "<html>"))
        let unreadableRefusal = await failure { try await consent.submit(page: loaded, identifier: "a@b.co", consents: self.granted) }
        XCTAssertEqual(unreadableRefusal?.code, PageConsentError.Code.refused)
        XCTAssertEqual(unreadableRefusal?.statusCode, 400)

        StubURLProtocol.reset()
        let offline = await failure { try await consent.submit(page: loaded, identifier: "a@b.co", consents: self.granted) }
        XCTAssertEqual(offline?.code, PageConsentError.Code.network)
    }

    func testEveryAnswerMapsToItsContractCode() {
        let cases: [AnswerCase] = [
            AnswerCase(400, "MISSING_REQUIRED_FIELD", "consentItemConsents", "required_consent_missing"),
            AnswerCase(400, "MISSING_REQUIRED_FIELD", "email", "invalid_identifier"),
            AnswerCase(400, "INVALID_INPUT", "email", "invalid_identifier"),
            AnswerCase(400, "MISSING_REQUIRED_FIELD", "phone", "invalid_identifier"),
            AnswerCase(400, "INVALID_INPUT", "phone", "invalid_identifier"),
            AnswerCase(400, "INVALID_INPUT", "consentItemConsents", "refused"),
            AnswerCase(400, "MISSING_REQUIRED_FIELD", "noticeOpenedMsAgo", "refused"),
            AnswerCase(400, "CAPTCHA_FAILED", nil, "captcha_failed"),
            AnswerCase(428, "CAPTCHA_REQUIRED", nil, "captcha_failed"),
            AnswerCase(428, nil, nil, "captcha_failed"),
            AnswerCase(403, "FORBIDDEN", "mode", "delivery_disabled"),
            AnswerCase(403, "FORBIDDEN", "refusal", "refusals_not_recorded"),
            AnswerCase(403, "FORBIDDEN", nil, "refused"),
            AnswerCase(403, "IDENTITY_NOT_VERIFIED", nil, "identity_not_verified"),
            AnswerCase(403, "ORIGIN_NOT_ALLOWED", nil, "refused"),
            AnswerCase(404, "NOT_FOUND", nil, "not_found"),
            AnswerCase(404, nil, nil, "not_found"),
            AnswerCase(429, "RATE_LIMITED", nil, "rate_limited"),
            AnswerCase(400, "VALIDATION_ERROR", nil, "refused"),
            AnswerCase(401, "UNAUTHORIZED", nil, "refused"),
            AnswerCase(413, "PAYLOAD_TOO_LARGE", nil, "refused"),
            AnswerCase(500, "INTERNAL_ERROR", nil, "server"),
            AnswerCase(503, "SERVICE_UNAVAILABLE", nil, "server"),
            AnswerCase(302, nil, nil, "server"),
        ]
        for answer in cases {
            XCTAssertEqual(
                PageConsent.code(status: answer.status, errorCode: answer.errorCode, field: answer.field),
                answer.expected,
                "\(answer.status) \(answer.errorCode ?? "-") \(answer.field ?? "-")"
            )
        }

        let parsed = PageConsent.error(
            status: 400,
            data: Data(PageConsentFixtures.problemJSON(status: 400, errorCode: "INVALID_INPUT", field: "phone", error: "Bad phone").utf8)
        )
        XCTAssertEqual(parsed, PageConsentError(code: "invalid_identifier", message: "Bad phone", statusCode: 400, field: "phone"))
        XCTAssertEqual(parsed.errorDescription, "Bad phone")

        let bare = PageConsent.error(status: 502, data: Data("<html>".utf8))
        XCTAssertEqual(bare, PageConsentError(code: "server", message: "HTTP 502", statusCode: 502, field: nil))
        XCTAssertEqual(PageConsent.error(status: 403, data: Data("<html>".utf8)).code, "refused")
        XCTAssertEqual(PageConsent.error(status: 404, data: Data()).code, "not_found")
        XCTAssertEqual(PageConsent.error(status: 429, data: Data()).code, "rate_limited")
        XCTAssertEqual(PageConsentError.Code.noticeNotOpened, "notice_not_opened")
        XCTAssertEqual(PageConsentError.Code.hostedPageRequired, "hosted_page_required")
    }

    func testWithAPropertyKeyEachSubmitCarriesAnAssertionOverItsExactBytes() async throws {
        stubRecorded()
        let suiteName = "ai.iqworks.consentiq.pageconsent.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("key-1", forKey: "consentiq_app_attest_key_\(Fixtures.apiURL.absoluteString)|\(Fixtures.propertyKey)")
        let service = FakeAppAttestService()
        let keys = PropertyKeys()
        let consent = makeConsent(propertyKey: Fixtures.propertyKey, appAttestorFactory: { client in
            keys.append(client.propertyKey)
            return AppAttestor(
                service: service,
                defaults: defaults,
                apiURL: client.apiURL.absoluteString,
                propertyKey: client.propertyKey,
                challenge: { Data([1, 2, 3]) },
                register: { _, _, _ in 204 }
            )
        })
        let loaded = try await page(using: consent)

        _ = try await consent.submit(page: loaded, identifier: "a@b.co", consents: granted)

        XCTAssertEqual(keys.values, [Fixtures.propertyKey])
        let post = try XCTUnwrap(posts.first)
        let body = try XCTUnwrap(post.body)
        XCTAssertEqual(post.headers[AppAttestor.keyHeader], "key-1")
        XCTAssertEqual(post.headers[AppAttestor.assertionHeader], Data("assertion".utf8).base64EncodedString())
        XCTAssertEqual(service.assertionHashes, [Data(SHA256.hash(data: body))])
    }

    func testWithoutAPropertyKeyNoProofIsSent() async throws {
        stubRecorded()
        let keys = PropertyKeys()
        let consent = makeConsent(appAttestorFactory: { client in
            keys.append(client.propertyKey)
            return nil
        })
        let loaded = try await page(using: consent)

        _ = try await consent.submit(page: loaded, identifier: "a@b.co", consents: granted)

        XCTAssertEqual(keys.values, [])
        XCTAssertNil(posts.first?.headers[AppAttestor.keyHeader])
        XCTAssertNil(posts.first?.headers[AppAttestor.assertionHeader])
    }
}

private struct AnswerCase {
    let status: Int
    let errorCode: String?
    let field: String?
    let expected: String

    init(_ status: Int, _ errorCode: String?, _ field: String?, _ expected: String) {
        self.status = status
        self.errorCode = errorCode
        self.field = field
        self.expected = expected
    }
}

private final class PropertyKeys: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    var values: [String] {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    func append(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        stored.append(key)
    }
}
