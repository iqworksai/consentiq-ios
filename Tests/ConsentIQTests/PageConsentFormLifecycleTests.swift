import XCTest
@testable import ConsentIQ

/// How the form's model follows the app and the page: new settings start over, a language reloads, the
/// latest callbacks are called, a late load never undoes a newer one or a recorded consent, and the
/// phone country and a pre-filled identifier are shown as the page asks.
@MainActor
final class PageConsentFormLifecycleTests: XCTestCase {
    private var captcha: FakeCaptchaProvider!

    private var posts: [RecordedRequest] {
        StubURLProtocol.requests(matching: "POST", PageConsentFixtures.collectPath)
    }

    private var pageLoads: [RecordedRequest] {
        StubURLProtocol.requests(matching: "GET", PageConsentFixtures.consentPointPath)
    }

    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        stubPage(PageConsentFixtures.consentPointJSON())
        StubURLProtocol.stub("POST", PageConsentFixtures.collectPath, StubResponse(json: PageConsentFixtures.recordedJSON))
        captcha = FakeCaptchaProvider()
    }

    private func stubPage(_ json: String, delay: TimeInterval = 0) {
        StubURLProtocol.stub("GET", PageConsentFixtures.consentPointPath, StubResponse(json: json, delay: delay))
    }

    private func settings(identifier: String = "a@b.co", identityToken: String? = nil) -> PageConsentFormSettings {
        PageConsentFormSettings(
            token: PageConsentFixtures.token,
            apiURL: Fixtures.apiURL,
            identifier: identifier,
            identityToken: identityToken,
            propertyKey: nil,
            debug: false
        )
    }

    private func makeModel(
        _ settings: PageConsentFormSettings,
        callbacks: PageConsentFormCallbacks = PageConsentFormCallbacks()
    ) -> PageConsentFormModel {
        let captcha = captcha!
        return PageConsentFormModel(settings: settings, callbacks: callbacks) { settings in
            PageConsent(
                token: settings.token,
                apiURL: settings.apiURL,
                identityToken: settings.identityToken,
                debug: settings.debug,
                propertyKey: settings.propertyKey,
                session: URLSession(configuration: StubURLProtocol.sessionConfiguration),
                captchaProviderFactory: captcha.factory(),
                appAttestorFactory: { _ in nil },
                deviceLanguages: { ["en-US"] }
            )
        }
    }

    private func formPage(_ model: PageConsentFormModel) throws -> ConsentPage {
        guard case .form(let page) = model.phase else {
            XCTFail("expected the form, got \(model.phase)")
            throw PageConsentError(code: "test", message: "not a form")
        }
        return page
    }

    private func grantRequired(_ model: PageConsentFormModel) throws {
        for item in try formPage(model).items where item.isRequired {
            model.set(item, true)
        }
    }

    private func waitForRequests(_ count: Int) async {
        for _ in 0..<300 where StubURLProtocol.requests.count < count {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func testAnyChangeToTheSettingsMakesADifferentForm() {
        let base = settings()

        XCTAssertEqual(base, settings())
        XCTAssertNotEqual(base, settings(identifier: "b@example.com"))
        XCTAssertNotEqual(base, settings(identityToken: "v2.1800000000.abcdef"))
        XCTAssertNotEqual(base, PageConsentFormSettings(
            token: "33333333-3333-4333-8333-333333333333",
            apiURL: Fixtures.apiURL,
            identifier: "a@b.co",
            identityToken: nil,
            propertyKey: nil,
            debug: false
        ))
        XCTAssertNotEqual(base, PageConsentFormSettings(
            token: PageConsentFixtures.token,
            apiURL: Fixtures.apiURL,
            identifier: "a@b.co",
            identityToken: nil,
            propertyKey: Fixtures.propertyKey,
            debug: false
        ))
    }

    func testAModelForNewSettingsStartsFreshAndSendsTheLaterIdentityToken() async throws {
        let first = makeModel(settings())
        await first.start(language: nil)
        let page = try formPage(first)
        first.set(try XCTUnwrap(page.items.first), true)
        first.set(try XCTUnwrap(page.items.last), true)
        first.noticeOpened()
        await first.submit()
        XCTAssertTrue(first.isRecorded)
        XCTAssertNil(posts.first?.json?["identityToken"])

        let later = makeModel(settings(identityToken: "v2.1800000000.abcdef"))

        XCTAssertFalse(later.isRecorded)
        XCTAssertEqual(later.choices, [:])
        XCTAssertNil(later.noticeOpenedAt)
        await later.start(language: nil)
        try grantRequired(later)
        await later.submit()
        let body = try XCTUnwrap(posts.last?.json)
        XCTAssertEqual(posts.count, 2)
        XCTAssertEqual(body["identityToken"] as? String, "v2.1800000000.abcdef")
        XCTAssertEqual(body["consentItemConsents"] as? [String: Bool], [
            PageConsentFixtures.requiredItemId: true, PageConsentFixtures.optionalItemId: false,
        ])

        let bob = makeModel(settings(identifier: "b@example.com"))
        XCTAssertEqual(bob.identifier, "b@example.com")
        XCTAssertEqual(bob.choices, [:])
    }

    func testTheLatestCallbacksAreTheOnesCalled() async throws {
        var calls: [String] = []
        let model = makeModel(settings(), callbacks: PageConsentFormCallbacks(onRecorded: { _ in calls.append("first") }))
        await model.start(language: nil)
        try grantRequired(model)

        model.refreshCallbacks(PageConsentFormCallbacks(onRecorded: { _ in calls.append("latest") }))
        await model.submit()

        XCTAssertEqual(calls, ["latest"])
    }

    func testOnlyANewLanguageReloadsAndTheChoicesStay() async throws {
        let model = makeModel(settings())
        await model.start(language: nil)
        await model.start(language: nil)
        XCTAssertEqual(pageLoads.count, 1)
        let optional = try XCTUnwrap(try formPage(model).items.last)
        model.set(optional, true)
        stubPage(PageConsentFixtures.consentPointJSON(lang: "hi"))

        await model.start(language: "hi")

        XCTAssertEqual(pageLoads.count, 2)
        XCTAssertEqual(pageLoads.last?.url.query, "lang=hi")
        XCTAssertEqual(try formPage(model).language, "hi")
        XCTAssertTrue(model.isOn(optional))
    }

    func testAStaleLoadIsIgnoredAndHoldsSubmitWhileItRuns() async throws {
        let model = makeModel(settings())
        await model.start(language: nil)
        let page = try formPage(model)
        try grantRequired(model)
        StubURLProtocol.stubSequence("GET", PageConsentFixtures.consentPointPath, [
            StubResponse(json: PageConsentFixtures.consentPointJSON(lang: "hi"), delay: 0.5),
            StubResponse(json: PageConsentFixtures.consentPointJSON(lang: "ur")),
        ])
        let before = StubURLProtocol.requests.count

        let slow = Task { await model.load(language: "hi") }
        await waitForRequests(before + 1)

        XCTAssertTrue(model.isLoading)
        XCTAssertFalse(model.canSubmit(page))
        await model.submit()
        await model.reject()
        XCTAssertTrue(posts.isEmpty, "Accept and Reject are held while a load runs")

        await model.load(language: "ur")
        await slow.value

        XCTAssertEqual(try formPage(model).language, "ur")
        XCTAssertFalse(model.isLoading)
    }

    func testALoadThatLandsAfterARecordedConsentIsIgnored() async throws {
        let model = makeModel(settings())
        await model.start(language: nil)
        try grantRequired(model)
        StubURLProtocol.stub("POST", PageConsentFixtures.collectPath, StubResponse(json: PageConsentFixtures.recordedJSON, delay: 0.3))
        stubPage(PageConsentFixtures.consentPointJSON(lang: "hi"), delay: 0.8)

        let submitting = Task { await model.submit() }
        await waitForRequests(2)
        let loading = Task { await model.load(language: "hi") }
        await waitForRequests(3)
        await submitting.value
        XCTAssertTrue(model.isRecorded)

        await loading.value

        XCTAssertTrue(model.isRecorded)
        XCTAssertFalse(model.isLoading)
        await model.load(language: "ur")
        XCTAssertEqual(pageLoads.count, 2, "no load starts once a consent is recorded")
    }

    func testTVSendsAPageItCannotCompleteToThePhone() async throws {
        let required = try await loadedPage(PageConsentFixtures.consentPointJSON(presentation: #"{"requireNoticeView":true}"#))
        let captchaPage = try await loadedPage(PageConsentFixtures.consentPointJSON(requireCaptcha: true))
        let plain = try await loadedPage(PageConsentFixtures.consentPointJSON())
        let draws = PageConsentFormModel.drawsNatively

        for token in [false, true] {
            XCTAssertFalse(draws(required, true, token), "notice, token \(token)")
            XCTAssertTrue(draws(required, false, token))
            XCTAssertTrue(draws(plain, true, token))
            XCTAssertTrue(draws(plain, false, token))
            XCTAssertTrue(draws(captchaPage, false, token))
        }
        XCTAssertFalse(draws(captchaPage, true, false), "no captcha on a TV")
        XCTAssertTrue(draws(captchaPage, true, true), "an identity token stands in for the captcha")
    }

    private func loadedPage(_ json: String) async throws -> ConsentPage {
        stubPage(json)
        let model = makeModel(settings())
        await model.start(language: nil)
        return try formPage(model)
    }

    func testNoCountryPickedStaysPickedWhenThePageReloadsInAnotherLanguage() async throws {
        stubPage(PageConsentFixtures.consentPointJSON(identifierType: "phone", defaultCountry: "IN"))
        let model = makeModel(settings(identifier: "98765 43210"))
        await model.start(language: nil)
        XCTAssertEqual(model.phoneCountry, "IN")
        model.phoneCountry = ""
        stubPage(PageConsentFixtures.consentPointJSON(lang: "hi", identifierType: "phone", defaultCountry: "IN"))

        await model.start(language: "hi")

        XCTAssertEqual(try formPage(model).language, "hi")
        XCTAssertEqual(model.phoneCountry, "")
    }

    func testThePhoneCountryStartsAtThePageDefaultAndThePersonsChoiceIsSent() async throws {
        stubPage(PageConsentFixtures.consentPointJSON(identifierType: "phone", defaultCountry: "IN"))
        let local = makeModel(settings(identifier: "98765 43210"))
        await local.start(language: nil)
        XCTAssertEqual(local.phoneCountry, "IN")
        local.phoneCountry = "AE"
        try grantRequired(local)

        await local.submit()

        XCTAssertEqual(posts.last?.json?["phoneCountry"] as? String, "AE")

        let international = makeModel(settings(identifier: "+971 50 123 4567"))
        await international.start(language: nil)
        try grantRequired(international)

        await international.submit()

        XCTAssertEqual(posts.count, 2)
        XCTAssertEqual(posts.last?.json?["phone"] as? String, "+971 50 123 4567")
        XCTAssertNil(posts.last?.json?["phoneCountry"])
    }

    func testNoCountryPickedOrAHiddenFieldSendsNoCountry() async throws {
        stubPage(PageConsentFixtures.consentPointJSON(identifierType: "phone", defaultCountry: "IN"))
        let picked = makeModel(settings(identifier: "98765 43210"))
        await picked.start(language: nil)
        picked.phoneCountry = ""
        try grantRequired(picked)

        await picked.submit()

        XCTAssertEqual(posts.count, 1)
        XCTAssertNil(posts.last?.json?["phoneCountry"], "the person picked no country")

        stubPage(PageConsentFixtures.consentPointJSON(
            identifierType: "phone",
            defaultCountry: "IN",
            presentation: #"{"identifierFieldMode":"hidden"}"#
        ))
        let hidden = makeModel(settings(identifier: "98765 43210"))
        await hidden.start(language: nil)
        XCTAssertEqual(hidden.chosenCountry(try formPage(hidden)), "")
        try grantRequired(hidden)

        await hidden.submit()

        XCTAssertEqual(posts.count, 2)
        XCTAssertEqual(posts.last?.json?["phone"] as? String, "98765 43210")
        XCTAssertNil(posts.last?.json?["phoneCountry"], "nobody saw a country for a hidden field")
    }

    func testAReadOnlyNumberKeepsTheCountryThePersonPicks() async throws {
        stubPage(PageConsentFixtures.consentPointJSON(
            identifierType: "phone",
            defaultCountry: "IN",
            presentation: #"{"identifierFieldMode":"readonly"}"#
        ))
        let model = makeModel(settings(identifier: "50 123 4567"))
        await model.start(language: nil)
        let page = try formPage(model)
        XCTAssertEqual(model.identifierField(page), .readonly)
        XCTAssertEqual(model.chosenCountry(page), "IN")
        model.phoneCountry = "AE"
        try grantRequired(model)

        await model.submit()

        XCTAssertEqual(posts.last?.json?["phoneCountry"] as? String, "AE")
    }

    #if canImport(UIKit)
    func testThePhoneCountryListHasEveryTwoLetterRegionByName() {
        let countries = PageConsentFormModel.phoneCountries(locale: Locale(identifier: "en_US"))

        XCTAssertTrue(countries.contains(PhoneCountry(code: "IN", name: "India (IN)")))
        XCTAssertTrue(countries.contains { $0.code == "AE" })
        XCTAssertTrue(countries.allSatisfy { $0.code.count == 2 })
        XCTAssertGreaterThan(countries.count, 200)
    }
    #endif

    func testAPrefilledIdentifierIsLockedOrHiddenOnlyWhenThePageAsks() async throws {
        let cases = [
            FieldModeCase(#"{"identifierFieldMode":"readonly"}"#, "a@b.co", .readonly),
            FieldModeCase(#"{"identifierFieldMode":"hidden"}"#, "a@b.co", .hidden),
            FieldModeCase(#"{"identifierFieldMode":"editable"}"#, "a@b.co", .editable),
            FieldModeCase(#"{"identifierFieldMode":"sideways"}"#, "a@b.co", .editable),
            FieldModeCase(#"{"identifierFieldMode":"readonly"}"#, "", .editable),
            FieldModeCase(#"{"identifierFieldMode":"hidden"}"#, "  ", .editable),
        ]
        for item in cases {
            stubPage(PageConsentFixtures.consentPointJSON(presentation: item.presentation))
            let model = makeModel(settings(identifier: item.identifier))
            await model.start(language: nil)
            let page = try formPage(model)

            XCTAssertEqual(model.identifierField(page), item.expected, "\(item.presentation) \(item.identifier)")
        }
    }
}

private struct FieldModeCase {
    let presentation: String
    let identifier: String
    let expected: PageIdentifierFieldMode

    init(_ presentation: String, _ identifier: String, _ expected: PageIdentifierFieldMode) {
        self.presentation = presentation
        self.identifier = identifier
        self.expected = expected
    }
}
