import XCTest
@testable import ConsentIQ

/// The notice open time ConsentIQ keeps (at most a day old, a minute of clock skew), and when a page
/// consent solves a captcha: never first with an identity token, and once when a page asks for one late.
@MainActor
final class PageConsentNoticeAndCaptchaTests: XCTestCase {
    private var captcha: FakeCaptchaProvider!
    private let clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var nonces = 0

    private static let captchaFailedJSON =
        #"{"status":400,"success":false,"error":"Captcha verification failed","errorCode":"CAPTCHA_FAILED"}"#

    private var posts: [RecordedRequest] {
        StubURLProtocol.requests(matching: "POST", PageConsentFixtures.collectPath)
    }

    private var granted: [String: Bool] {
        [PageConsentFixtures.requiredItemId: true, PageConsentFixtures.optionalItemId: false]
    }

    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        StubURLProtocol.stub("POST", PageConsentFixtures.collectPath, StubResponse(json: PageConsentFixtures.recordedJSON))
        captcha = FakeCaptchaProvider()
        nonces = 0
    }

    private func makeConsent(identityToken: String? = nil) -> PageConsent {
        let clock = clock
        return PageConsent(
            token: PageConsentFixtures.token,
            apiURL: Fixtures.apiURL,
            identityToken: identityToken,
            debug: false,
            propertyKey: nil,
            session: URLSession(configuration: StubURLProtocol.sessionConfiguration),
            captchaProviderFactory: captcha.factory(),
            appAttestorFactory: { _ in nil },
            now: { clock },
            makeNonce: { [unowned self] in
                self.nonces += 1
                return "nonce-\(self.nonces)"
            },
            deviceLanguages: { ["en-US"] }
        )
    }

    private func page(_ json: String, using consent: PageConsent) async throws -> ConsentPage {
        StubURLProtocol.stub("GET", PageConsentFixtures.consentPointPath, StubResponse(json: json))
        return try await consent.load()
    }

    private func failure(_ work: () async throws -> RecordedPageConsent) async -> PageConsentError? {
        do {
            _ = try await work()
            return nil
        } catch {
            return error as? PageConsentError
        }
    }

    func testTheWindowIsADayBackAndAMinuteAhead() {
        XCTAssertFalse(PageConsent.isNoticeOpenFresh(nil, now: clock))
        XCTAssertFalse(PageConsent.isNoticeOpenFresh(Date(timeIntervalSince1970: 0), now: clock))
        XCTAssertFalse(PageConsent.isNoticeOpenFresh(clock.addingTimeInterval(-25 * 3600), now: clock))
        XCTAssertFalse(PageConsent.isNoticeOpenFresh(clock.addingTimeInterval(120), now: clock))
        XCTAssertTrue(PageConsent.isNoticeOpenFresh(clock.addingTimeInterval(-24 * 3600), now: clock))
        XCTAssertTrue(PageConsent.isNoticeOpenFresh(clock.addingTimeInterval(30), now: clock))
        XCTAssertTrue(PageConsent.isNoticeOpenFresh(clock, now: clock))
    }

    func testARequiredNoticeOpenedOutsideTheWindowIsRefusedBeforeSending() async throws {
        let consent = makeConsent()
        let loaded = try await page(PageConsentFixtures.consentPointJSON(presentation: #"{"requireNoticeView":true}"#), using: consent)
        let outside: [Date?] = [nil, Date(timeIntervalSince1970: 0), clock.addingTimeInterval(-25 * 3600), clock.addingTimeInterval(120)]

        for openedAt in outside {
            let error = await failure {
                try await consent.submit(page: loaded, identifier: "a@b.co", consents: self.granted, noticeOpenedAt: openedAt)
            }
            XCTAssertEqual(error?.code, PageConsentError.Code.noticeNotOpened, "\(String(describing: openedAt))")
        }
        XCTAssertTrue(posts.isEmpty)

        for openedAt in [clock.addingTimeInterval(-23 * 3600), clock.addingTimeInterval(30)] {
            _ = try await consent.submit(page: loaded, identifier: "a@b.co", consents: granted, noticeOpenedAt: openedAt)
        }

        XCTAssertEqual(posts.map { $0.json?["noticeOpenedMsAgo"] as? Int }, [82_800_000, 0])
    }

    func testAnOptionalNoticeOpenedOutsideTheWindowSendsNoTime() async throws {
        let consent = makeConsent()
        let loaded = try await page(PageConsentFixtures.consentPointJSON(), using: consent)

        let stale = clock.addingTimeInterval(-25 * 3600)
        _ = try await consent.submit(page: loaded, identifier: "a@b.co", consents: granted, noticeOpenedAt: stale)

        XCTAssertEqual(posts.count, 1)
        XCTAssertNil(posts.first?.json?["noticeOpenedMsAgo"])
    }

    func testWithAnIdentityTokenRequireCaptchaPostsFirstWithoutACaptcha() async throws {
        let consent = makeConsent(identityToken: "signed")
        let loaded = try await page(PageConsentFixtures.consentPointJSON(requireCaptcha: true), using: consent)

        _ = try await consent.submit(page: loaded, identifier: "a@b.co", consents: granted)

        XCTAssertEqual(captcha.tokenCount, 0)
        XCTAssertEqual(posts.count, 1)
        XCTAssertNil(posts.first?.json?["captchaToken"])
        XCTAssertEqual(posts.first?.json?["identityToken"] as? String, "signed")
    }

    func testACaptchaFailedFromAPageThatTurnedRequireCaptchaOnIsAnsweredOnce() async throws {
        StubURLProtocol.stubSequence("POST", PageConsentFixtures.collectPath, [
            StubResponse(status: 400, json: Self.captchaFailedJSON),
            StubResponse(json: PageConsentFixtures.recordedJSON),
        ])
        let consent = makeConsent()
        let loaded = try await page(PageConsentFixtures.consentPointJSON(), using: consent)

        let recorded = try await consent.submit(page: loaded, identifier: "a@b.co", consents: granted)

        XCTAssertEqual(recorded.consentId, "pc-1")
        XCTAssertEqual(captcha.tokenCount, 1)
        let bodies = posts.compactMap(\.json)
        XCTAssertEqual(bodies.count, 2)
        XCTAssertNil(bodies[0]["captchaToken"])
        XCTAssertEqual(bodies[1]["captchaToken"] as? String, "tok")
        XCTAssertEqual(bodies.map { $0["nonce"] as? String }, ["nonce-1", "nonce-1"])
    }

    func testASecondCaptchaFailedIsNotRetried() async throws {
        StubURLProtocol.stub("POST", PageConsentFixtures.collectPath, StubResponse(status: 400, json: Self.captchaFailedJSON))
        let consent = makeConsent()
        let loaded = try await page(PageConsentFixtures.consentPointJSON(), using: consent)

        let error = await failure { try await consent.submit(page: loaded, identifier: "a@b.co", consents: self.granted) }

        XCTAssertEqual(error?.code, PageConsentError.Code.captchaFailed)
        XCTAssertEqual(error?.statusCode, 400)
        XCTAssertEqual(posts.count, 2)
        XCTAssertEqual(captcha.tokenCount, 1)
    }
}
