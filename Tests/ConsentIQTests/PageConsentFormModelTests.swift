import XCTest
@testable import ConsentIQ

@MainActor
final class PageConsentFormModelTests: XCTestCase {
    private var captcha: FakeCaptchaProvider!
    private var recorded: [RecordedPageConsent] = []
    private var errors: [PageConsentError] = []
    private var hosted: [(URL, [HostedPageReason])] = []
    private let clock = Date(timeIntervalSince1970: 1_800_000_000)

    private var posts: [RecordedRequest] {
        StubURLProtocol.requests(matching: "POST", PageConsentFixtures.collectPath)
    }

    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        StubURLProtocol.stub("POST", PageConsentFixtures.collectPath, StubResponse(json: PageConsentFixtures.recordedJSON))
        captcha = FakeCaptchaProvider()
        recorded = []
        errors = []
        hosted = []
    }

    private func makeModel(
        _ json: String = PageConsentFixtures.consentPointJSON(),
        identifier: String = "a@b.co",
        takesHostedPage: Bool = false,
        now: (() -> Date)? = nil
    ) -> PageConsentFormModel {
        StubURLProtocol.stub("GET", PageConsentFixtures.consentPointPath, StubResponse(json: json))
        let captcha = captcha!
        let fixed = clock
        let clock = now ?? { fixed }
        var onHostedPage: ((URL, [HostedPageReason]) -> Void)?
        if takesHostedPage {
            onHostedPage = { [unowned self] url, reasons in self.hosted.append((url, reasons)) }
        }
        return PageConsentFormModel(
            identifier: identifier,
            makeConsent: {
                PageConsent(
                    token: PageConsentFixtures.token,
                    apiURL: Fixtures.apiURL,
                    identityToken: nil,
                    debug: false,
                    propertyKey: nil,
                    session: URLSession(configuration: StubURLProtocol.sessionConfiguration),
                    captchaProviderFactory: captcha.factory(),
                    appAttestorFactory: { _ in nil },
                    now: clock,
                    deviceLanguages: { ["en-US"] }
                )
            },
            now: clock,
            onRecorded: { [unowned self] in self.recorded.append($0) },
            onError: { [unowned self] in self.errors.append($0) },
            onHostedPage: onHostedPage
        )
    }

    private func formPage(_ model: PageConsentFormModel) throws -> ConsentPage {
        guard case .form(let page) = model.phase else {
            XCTFail("expected the form, got \(model.phase)")
            throw PageConsentError(code: "test", message: "not a form")
        }
        return page
    }

    func testLoadsOnceAndGrantsNothingUntilThePersonDoes() async throws {
        let model = makeModel()

        await model.start(language: nil)
        await model.start(language: nil)

        let page = try formPage(model)
        XCTAssertEqual(StubURLProtocol.requests(matching: "GET", PageConsentFixtures.consentPointPath).count, 1)
        let required = try XCTUnwrap(page.items.first)
        let optional = try XCTUnwrap(page.items.last)
        XCTAssertFalse(model.isOn(required))
        XCTAssertFalse(model.isOn(optional))
        XCTAssertTrue(model.canSubmit(page))

        await model.submit()

        XCTAssertEqual(model.errorText, "Please select all required items to continue.")
        XCTAssertTrue(posts.isEmpty)
        XCTAssertTrue(errors.isEmpty)

        model.set(required, true)
        model.set(optional, true)
        model.set(optional, false)

        XCTAssertTrue(model.isOn(required))
        XCTAssertFalse(model.isOn(optional))
    }

    func testSubmitRecordsAndReportsTheConsent() async throws {
        let model = makeModel()
        await model.start(language: nil)
        let page = try formPage(model)
        model.set(try XCTUnwrap(page.items.first), true)
        model.set(try XCTUnwrap(page.items.last), true)

        await model.submit()

        guard case .recorded(_, let consent) = model.phase else {
            return XCTFail("expected the recorded state, got \(model.phase)")
        }
        XCTAssertEqual(consent.consentId, "pc-1")
        XCTAssertEqual(recorded.map(\.consentId), ["pc-1"])
        XCTAssertEqual(posts.first?.json?["consentItemConsents"] as? [String: Bool], [
            PageConsentFixtures.requiredItemId: true, PageConsentFixtures.optionalItemId: true,
        ])
        XCTAssertFalse(model.isSubmitting)
    }

    func testANoticeThatMustBeOpenedKeepsSubmitOffUntilItIs() async throws {
        let model = makeModel(PageConsentFixtures.consentPointJSON(presentation: #"{"requireNoticeView":true}"#))
        await model.start(language: nil)
        let page = try formPage(model)

        XCTAssertTrue(model.noticeBlocksSubmit(page))
        XCTAssertFalse(model.canSubmit(page))
        await model.submit()
        XCTAssertEqual(model.errorText, "Open the privacy notice to continue.")
        XCTAssertTrue(posts.isEmpty)

        model.noticeOpened()
        model.set(try XCTUnwrap(page.items.first), true)

        XCTAssertEqual(model.noticeOpenedAt, clock)
        XCTAssertTrue(model.canSubmit(page))
        await model.submit()
        XCTAssertEqual(posts.first?.json?["noticeOpenedMsAgo"] as? Int, 0)
    }

    func testANoticeOpenedMoreThanADayAgoTurnsAcceptOffUntilItIsOpenedAgain() async throws {
        let time = TestClock(clock)
        let model = makeModel(PageConsentFixtures.consentPointJSON(presentation: #"{"requireNoticeView":true}"#), now: { time.now })
        await model.start(language: nil)
        let page = try formPage(model)
        for item in page.items where item.isRequired {
            model.set(item, true)
        }
        model.noticeOpened()
        time.now = clock.addingTimeInterval(10)
        model.noticeOpened()
        XCTAssertEqual(model.noticeOpenedAt, clock.addingTimeInterval(10), "each opening takes a fresh time")

        time.now = clock.addingTimeInterval(25 * 3600)

        XCTAssertFalse(model.canSubmit(page))
        await model.submit()
        XCTAssertNil(model.noticeOpenedAt)
        XCTAssertEqual(model.errorText, "Open the privacy notice to continue.")
        XCTAssertTrue(posts.isEmpty)

        model.noticeOpened()

        XCTAssertTrue(model.canSubmit(page))
        await model.submit()
        XCTAssertEqual(posts.first?.json?["noticeOpenedMsAgo"] as? Int, 0)
    }

    func testALinkNoBrowserOpensStaysUnopenedAndIsShown() async throws {
        let model = makeModel(PageConsentFixtures.consentPointJSON(presentation: #"{"requireNoticeView":true}"#))
        await model.start(language: nil)
        let page = try formPage(model)
        let notice = try XCTUnwrap(page.noticeURL)

        model.browserUnavailable(notice)

        XCTAssertNil(model.noticeOpenedAt)
        XCTAssertEqual(model.unopenedURL, notice)
        XCTAssertFalse(model.canSubmit(page))
        XCTAssertEqual(errors.map(\.code), [PageConsentError.Code.browserUnavailable])
        XCTAssertEqual(PageConsentError.Code.browserUnavailable, "browser_unavailable")

        model.noticeOpened()

        XCTAssertNil(model.unopenedURL)
        XCTAssertEqual(model.noticeOpenedAt, clock)
        XCTAssertTrue(model.canSubmit(page))
    }

    func testFailuresShowThePagesOwnWording() async throws {
        let model = makeModel(identifier: "nobody")
        await model.start(language: nil)
        model.set(try XCTUnwrap(try formPage(model).items.first), true)

        await model.submit()
        XCTAssertEqual(model.errorText, "Please enter a valid email address.")
        XCTAssertEqual(errors.last?.code, PageConsentError.Code.invalidIdentifier)

        model.identifier = "a@b.co"
        StubURLProtocol.stub("POST", PageConsentFixtures.collectPath, StubResponse(
            status: 403,
            json: PageConsentFixtures.problemJSON(status: 403, errorCode: "FORBIDDEN", field: "mode", error: "Server wording")
        ))
        await model.submit()
        XCTAssertEqual(model.errorText, "Could not record your consent. Please try again.")
        XCTAssertEqual(errors.last?.code, PageConsentError.Code.deliveryDisabled)

        let labels = PageConsentLabels(values: [:])
        let message = { (code: String, type: PageIdentifierType) in
            PageConsentFormModel.message(for: PageConsentError(code: code, message: ""), labels: labels, identifierType: type)
        }
        XCTAssertEqual(message(PageConsentError.Code.invalidIdentifier, .phone), labels.errInvalidPhone)
        XCTAssertEqual(message(PageConsentError.Code.requiredConsentMissing, .email), labels.errTickRequired)
        XCTAssertEqual(message(PageConsentError.Code.captchaFailed, .email), labels.errCaptcha)
        XCTAssertEqual(message(PageConsentError.Code.network, .email), labels.errNetwork)
        XCTAssertEqual(message(PageConsentError.Code.noticeNotOpened, .email), labels.errOpenNotice)
        XCTAssertEqual(message(PageConsentError.Code.hostedPageRequired, .email), labels.errRecordFailed)
        XCTAssertEqual(message(PageConsentError.Code.rateLimited, .email), labels.errRecordFailed)
    }

    func testRejectRecordsARefusalOnlyWhereThePageKeepsThem() async throws {
        let quiet = makeModel()
        await quiet.start(language: nil)
        await quiet.reject()
        XCTAssertTrue(posts.isEmpty)

        let keeping = makeModel(PageConsentFixtures.consentPointJSON(recordRefusals: true))
        await keeping.start(language: nil)
        await keeping.reject()

        XCTAssertEqual(posts.first?.json?["refusal"] as? Bool, true)
        XCTAssertEqual(recorded.map(\.refusal), [true])
    }

    func testAPageNeedingTheHostedPageIsHandedOver() async throws {
        let model = makeModel(PageConsentFixtures.consentPointJSON(consentVariant: "child"), takesHostedPage: true)
        await model.start(language: nil)

        guard case .hosted(let page) = model.phase else {
            return XCTFail("expected the hosted page, got \(model.phase)")
        }
        XCTAssertEqual(hosted.map { $0.0 }, [page.hostedPageURL])
        XCTAssertEqual(hosted.map { $0.1 }, [[.childPage]])
        XCTAssertFalse(model.claimHostedPageOpening(), "the app took it over")

        let opening = makeModel(PageConsentFixtures.consentPointJSON(consentVariant: "child"))
        await opening.start(language: nil)
        XCTAssertTrue(opening.claimHostedPageOpening())
        XCTAssertFalse(opening.claimHostedPageOpening(), "opened once")
    }

    func testALoadFailureIsShownAndRetried() async throws {
        let model = makeModel()
        StubURLProtocol.reset()

        await model.start(language: nil)

        guard case .failed(let error) = model.phase else {
            return XCTFail("expected a failure, got \(model.phase)")
        }
        XCTAssertEqual(error.code, PageConsentError.Code.network)
        XCTAssertEqual(errors.map(\.code), [PageConsentError.Code.network])

        StubURLProtocol.stub("GET", PageConsentFixtures.consentPointPath, StubResponse(json: PageConsentFixtures.consentPointJSON()))
        await model.retry()

        _ = try formPage(model)
    }

    func testChangingLanguageKeepsTheChoices() async throws {
        let model = makeModel()
        await model.start(language: nil)
        let optional = try XCTUnwrap(try formPage(model).items.last)
        model.set(optional, true)
        let hindi = StubResponse(json: PageConsentFixtures.consentPointJSON(lang: "hi"))
        StubURLProtocol.stub("GET", PageConsentFixtures.consentPointPath, hindi)

        await model.load(language: "hi")

        let page = try formPage(model)
        XCTAssertEqual(page.language, "hi")
        XCTAssertEqual(StubURLProtocol.requests(matching: "GET", PageConsentFixtures.consentPointPath).last?.url.query, "lang=hi")
        XCTAssertTrue(model.isOn(optional))
    }
}

private final class TestClock {
    var now: Date

    init(_ now: Date) {
        self.now = now
    }
}
