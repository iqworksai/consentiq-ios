import XCTest
@testable import ConsentIQ

@MainActor
final class PageConsentLoadTests: XCTestCase {
    private var captcha: FakeCaptchaProvider!

    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        captcha = FakeCaptchaProvider()
    }

    private func makeConsent(deviceLanguages: [String] = ["en-US"]) -> PageConsent {
        PageConsent(
            token: PageConsentFixtures.token,
            apiURL: Fixtures.apiURL,
            identityToken: nil,
            debug: true,
            propertyKey: nil,
            session: URLSession(configuration: StubURLProtocol.sessionConfiguration),
            captchaProviderFactory: captcha.factory(),
            appAttestorFactory: { _ in nil },
            deviceLanguages: { deviceLanguages }
        )
    }

    private func load(_ json: String, language: String? = nil) async throws -> ConsentPage {
        StubURLProtocol.stub("GET", PageConsentFixtures.consentPointPath, StubResponse(json: json))
        return try await makeConsent().load(language: language)
    }

    private func loadError(status: Int = 200, body: String?) async -> PageConsentError? {
        if let body {
            StubURLProtocol.stub("GET", PageConsentFixtures.consentPointPath, StubResponse(status: status, json: body))
        }
        do {
            _ = try await makeConsent().load()
            return nil
        } catch {
            return error as? PageConsentError
        }
    }

    func testLoadReadsTheSampleConsentPoint() async throws {
        let page = try await load(PageConsentFixtures.consentPointJSON())

        let request = try XCTUnwrap(StubURLProtocol.requests.first)
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(StubURLProtocol.requests.count, 1)
        XCTAssertEqual(request.url.absoluteString, "https://consent.example.test\(PageConsentFixtures.consentPointPath)?lang=en")
        XCTAssertNil(request.headers["Origin"])

        XCTAssertEqual(page.token, PageConsentFixtures.token)
        XCTAssertEqual(page.language, "en")
        XCTAssertEqual(page.languages.map(\.code), ["en", "hi", "ur"])
        XCTAssertEqual(page.languages.last?.isRTL, true)
        XCTAssertEqual(page.languages.last?.nativeName, "Urdu")
        XCTAssertFalse(page.isRTL)
        XCTAssertEqual(page.identifierType, .email)
        XCTAssertNil(page.defaultCountry)
        XCTAssertEqual(page.companyName, "Example Co")
        XCTAssertNil(page.logoURL)
        XCTAssertNil(page.brandColor)
        XCTAssertEqual(page.intro, "Example Co, acting as Data Fiduciary, will process the data below. Give your consent to continue.")
        XCTAssertEqual(page.subtitle, "Consent & privacy notice")
        XCTAssertEqual(page.statement, "I have read and understood the privacy notice issued by Example Co and I consent.")
        XCTAssertEqual(page.items.map(\.id), [PageConsentFixtures.requiredItemId, PageConsentFixtures.optionalItemId])
        XCTAssertEqual(page.items.map(\.isRequired), [true, false])
        XCTAssertEqual(page.items.first?.label, "Student onboarding")
        XCTAssertEqual(page.items.first?.description, "Process my details to set up and manage my account.")
        XCTAssertEqual(page.items.first?.dataItems.count, 8)
        XCTAssertEqual(page.items.last?.dataItems, ["Email", "Location", "Name", "Phone Number"])
        XCTAssertEqual(
            page.noticeURL?.absoluteString,
            "https://consent.example.test\(PageConsentFixtures.noticePath)?notice=\(PageConsentFixtures.noticeId)&lang=en"
        )
        XCTAssertFalse(page.requireNoticeView)
        XCTAssertFalse(page.recordRefusals)
        XCTAssertFalse(page.requireCaptcha)
        XCTAssertEqual(page.labels.accept, "Accept")
        XCTAssertEqual(page.labels.recording, "Recording...")
        XCTAssertEqual(page.labels["tagRequired"], "Required")
        XCTAssertEqual(page.labels["optional"], "")
        XCTAssertNil(page.labels["someFutureFlag"])
        XCTAssertEqual(
            page.hostedPageURL.absoluteString,
            "https://consent.example.test/portal/consent/\(PageConsentFixtures.token)?lang=en"
        )
        XCTAssertEqual(page.hostedPageReasons, [])
        XCTAssertFalse(page.requiresHostedPage)
        XCTAssertFalse(page.showsLanguageSwitcher)
    }

    func testItemTagsAreThePagesOwnLabels() {
        func item(_ isRequired: Bool) -> PageConsentItem {
            PageConsentItem(id: "i", label: "Item", description: nil, dataItems: [], isRequired: isRequired)
        }
        let own = PageConsentLabels(values: ["required": "Mandatory", "optional": "Your choice", "tagRequired": "Required"])
        XCTAssertEqual(own.tag(for: item(true)), "Mandatory")
        XCTAssertEqual(own.tag(for: item(false)), "Your choice")

        let cleared = PageConsentLabels(values: ["required": "", "optional": "", "tagRequired": "Required"])
        XCTAssertNil(cleared.tag(for: item(true)))
        XCTAssertNil(cleared.tag(for: item(false)))

        let older = PageConsentLabels(values: [:])
        XCTAssertEqual(older.tag(for: item(true)), "Required")
        XCTAssertNil(older.tag(for: item(false)))
    }

    func testLoadAsksForTheLanguageAndReadsRightToLeft() async throws {
        let page = try await load(PageConsentFixtures.consentPointJSON(lang: "ur", isRtl: true), language: "ur")

        let request = try XCTUnwrap(StubURLProtocol.requests.first)
        XCTAssertEqual(StubURLProtocol.requests.count, 1)
        XCTAssertEqual(request.url.query, "lang=ur")
        XCTAssertEqual(page.language, "ur")
        XCTAssertTrue(page.isRTL)
        XCTAssertEqual(page.noticeURL?.query, "notice=\(PageConsentFixtures.noticeId)&lang=ur")
        XCTAssertEqual(page.hostedPageURL.query, "lang=ur")
    }

    func testLoadKeepsAnAPIURLPathPrefix() async throws {
        StubURLProtocol.stubFallback(StubResponse(json: PageConsentFixtures.consentPointJSON()))
        let consent = PageConsent(
            token: PageConsentFixtures.token,
            apiURL: try XCTUnwrap(URL(string: "https://consent.example.test/eu/")),
            identityToken: nil,
            debug: false,
            propertyKey: nil,
            session: URLSession(configuration: StubURLProtocol.sessionConfiguration),
            captchaProviderFactory: captcha.factory(),
            appAttestorFactory: { _ in nil },
            deviceLanguages: { ["en-US"] }
        )

        let page = try await consent.load()

        XCTAssertEqual(StubURLProtocol.requests.first?.url.path, "/eu\(PageConsentFixtures.consentPointPath)")
        XCTAssertEqual(page.noticeURL?.path, "/eu\(PageConsentFixtures.noticePath)")
        XCTAssertEqual(
            page.hostedPageURL.absoluteString,
            "https://consent.example.test/eu/portal/consent/\(PageConsentFixtures.token)?lang=en"
        )
    }

    func testWithoutALanguageTheDeviceLanguageOrThePageDefaultIsAsked() async throws {
        let path = PageConsentFixtures.consentPointPath
        let answer = { (lang: String, defaultLanguage: String, presentation: String) in
            StubResponse(json: PageConsentFixtures.consentPointJSON(
                lang: lang,
                defaultLanguage: defaultLanguage,
                presentation: presentation
            ))
        }
        let plain = "{}"
        let pageDefault = #"{"useBrowserLanguage":false}"#
        let cases = [
            LanguageCase(device: ["hi-IN"], answers: [answer("hi", "en", plain)], queries: ["lang=hi"], language: "hi"),
            LanguageCase(
                device: ["fr-FR"],
                answers: [answer("en", "hi", plain), answer("hi", "hi", plain)],
                queries: ["lang=fr", "lang=hi"],
                language: "hi"
            ),
            LanguageCase(
                device: ["hi-IN"],
                answers: [answer("hi", "en", pageDefault), answer("en", "en", pageDefault)],
                queries: ["lang=hi", "lang=en"],
                language: "en"
            ),
            LanguageCase(
                device: [],
                answers: [answer("en", "hi", plain), answer("hi", "hi", plain)],
                queries: [nil, "lang=hi"],
                language: "hi"
            ),
        ]
        for item in cases {
            StubURLProtocol.reset()
            StubURLProtocol.stubSequence("GET", path, item.answers)

            let page = try await makeConsent(deviceLanguages: item.device).load()

            XCTAssertEqual(StubURLProtocol.requests.map(\.url.query), item.queries, "\(item.device)")
            XCTAssertEqual(page.language, item.language, "\(item.device)")
        }
    }

    func testANamedLanguageIsAskedByItsBaseCodeAndFallsBackToThePageDefault() async throws {
        let path = PageConsentFixtures.consentPointPath
        StubURLProtocol.stub("GET", path, StubResponse(json: PageConsentFixtures.consentPointJSON(lang: "hi")))

        let offered = try await makeConsent(deviceLanguages: ["ur-PK"]).load(language: "hi-IN")

        XCTAssertEqual(StubURLProtocol.requests.map(\.url.query), ["lang=hi"])
        XCTAssertEqual(offered.language, "hi")

        StubURLProtocol.reset()
        StubURLProtocol.stubSequence("GET", path, [
            StubResponse(json: PageConsentFixtures.consentPointJSON(lang: "en", defaultLanguage: "hi")),
            StubResponse(json: PageConsentFixtures.consentPointJSON(lang: "hi", defaultLanguage: "hi")),
        ])

        let fallback = try await makeConsent().load(language: "fr-FR")

        XCTAssertEqual(StubURLProtocol.requests.map(\.url.query), ["lang=fr", "lang=hi"])
        XCTAssertEqual(fallback.language, "hi")

        StubURLProtocol.reset()
        StubURLProtocol.stub("GET", path, StubResponse(json: PageConsentFixtures.consentPointJSON(lang: "en", defaultLanguage: "en")))

        let english = try await makeConsent().load(language: "fr")

        XCTAssertEqual(StubURLProtocol.requests.map(\.url.query), ["lang=fr"], "the default is what came back")
        XCTAssertEqual(english.language, "en")
    }

    func testLoadReadsPresentationPhoneAndOptionalFields() async throws {
        let page = try await load(PageConsentFixtures.consentPointJSON(
            identifierType: "phone",
            defaultCountry: "IN",
            fields: #"[{"attribute_id":"a-1","label":"Name","type":"text","required":false}]"#,
            presentation: ##"{"brandColor":"#112233","requireNoticeView":true}"##,
            requireCaptcha: true,
            recordRefusals: true
        ))

        XCTAssertEqual(page.identifierType, .phone)
        XCTAssertEqual(page.defaultCountry, "IN")
        XCTAssertEqual(page.brandColor, "#112233")
        XCTAssertTrue(page.requireNoticeView)
        XCTAssertTrue(page.requireCaptcha)
        XCTAssertTrue(page.recordRefusals)
        XCTAssertTrue(page.showsLanguageSwitcher)
        XCTAssertEqual(page.hostedPageReasons, [], "an optional field keeps the page native")
    }

    func testPagesTheFormDoesNotDrawGoToTheHostedPage() async throws {
        let requiredField = #"[{"attribute_id":"a-1","label":"Name","type":"text","required":true}]"#
        let cases: [(String, [HostedPageReason])] = [
            (PageConsentFixtures.consentPointJSON(consentVariant: "child"), [.childPage]),
            (PageConsentFixtures.consentPointJSON(childrenStatement: #"{"en":"For a child"}"#), [.guardianGate]),
            (PageConsentFixtures.consentPointJSON(disabledStatement: #"{"en":"For a ward"}"#), [.guardianGate]),
            (PageConsentFixtures.consentPointJSON(childrenStatement: #"{"en":"  "}"#), []),
            (PageConsentFixtures.consentPointJSON(childrenStatement: "null"), []),
            (PageConsentFixtures.consentPointJSON(fields: requiredField), [.requiredFields]),
            (
                PageConsentFixtures.consentPointJSON(
                    consentVariant: "child",
                    childrenStatement: #"{"en":"For a child"}"#,
                    fields: requiredField
                ),
                [.childPage, .guardianGate, .requiredFields]
            ),
        ]
        for (json, reasons) in cases {
            StubURLProtocol.reset()
            let page = try await load(json)
            XCTAssertEqual(page.hostedPageReasons, reasons)
            XCTAssertEqual(page.requiresHostedPage, !reasons.isEmpty)
        }
        XCTAssertEqual(HostedPageReason.allCases.map(\.rawValue), ["child_page", "guardian_gate", "required_fields"])
    }

    func testLoadFailuresMapToStableCodes() async {
        let notFound = await loadError(status: 404, body: PageConsentFixtures.problemJSON(status: 404, errorCode: "NOT_FOUND"))
        XCTAssertEqual(notFound?.code, PageConsentError.Code.notFound)
        XCTAssertEqual(notFound?.statusCode, 404)

        StubURLProtocol.reset()
        let limited = await loadError(status: 429, body: PageConsentFixtures.problemJSON(status: 429, errorCode: "RATE_LIMITED"))
        XCTAssertEqual(limited?.code, PageConsentError.Code.rateLimited)

        StubURLProtocol.reset()
        let broken = await loadError(status: 500, body: "oops")
        XCTAssertEqual(broken?.code, PageConsentError.Code.server)
        XCTAssertEqual(broken?.message, "HTTP 500")

        StubURLProtocol.reset()
        let unreadable = await loadError(status: 200, body: "not json")
        XCTAssertEqual(unreadable?.code, PageConsentError.Code.server)

        StubURLProtocol.reset()
        let offline = await loadError(body: nil)
        XCTAssertEqual(offline?.code, PageConsentError.Code.network)
        XCTAssertNil(offline?.statusCode)
    }

    func testRelativeAndUnsafeURLs() throws {
        let base = try XCTUnwrap(URL(string: "https://consent.example.test"))
        XCTAssertEqual(ConsentPage.absoluteURL("/a?b=c", apiURL: base)?.absoluteString, "https://consent.example.test/a?b=c")
        XCTAssertEqual(ConsentPage.absoluteURL("https://cdn.example.test/logo.png", apiURL: base)?.absoluteString,
                       "https://cdn.example.test/logo.png")
        XCTAssertNil(ConsentPage.absoluteURL("", apiURL: base))
        XCTAssertNil(ConsentPage.absoluteURL(nil, apiURL: base))
        XCTAssertNil(ConsentPage.absoluteURL("javascript:alert(1)", apiURL: base))
    }

    #if canImport(UIKit) && canImport(WebKit)
    func testCaptchaPageNamesTheConsentPageToken() {
        XCTAssertEqual(
            WebViewCaptchaProvider.pageURL(apiURL: Fixtures.apiURL, consentToken: PageConsentFixtures.token).absoluteString,
            "https://consent.example.test/api/public/captcha/mobile?token=\(PageConsentFixtures.token)"
        )
        XCTAssertEqual(
            WebViewCaptchaProvider.pageURL(apiURL: Fixtures.apiURL, propertyKey: "pk_test").absoluteString,
            "https://consent.example.test/api/public/captcha/mobile?key=pk_test"
        )
    }
    #endif
}

private struct LanguageCase {
    let device: [String]
    let answers: [StubResponse]
    let queries: [String?]
    let language: String
}
