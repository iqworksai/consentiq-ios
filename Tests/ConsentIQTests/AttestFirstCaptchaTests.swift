import XCTest
@testable import ConsentIQ

/// Where the property accepts an app proof for its captcha (`captchaProofAccepted`) and this install has
/// a registered App Attest key, the submit goes with the proof first and a captcha is solved only if the
/// server still refuses it; without a captcha provider (tvOS) that refusal is final.
@MainActor
final class AttestFirstCaptchaTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var captcha: FakeCaptchaProvider!
    private var service: FakeAppAttestService!
    private var logLines: [String] = []
    private var errors: [Error] = []
    private var changes = 0

    private static let captchaFailedJSON =
        #"{"status":400,"success":false,"error":"Captcha verification failed. Please try again.","errorCode":"CAPTCHA_FAILED"}"#
    private static let proofConfigJSON = Fixtures.captchaConfigJSON
        .replacingOccurrences(of: #""requireCaptcha": true,"#, with: #""requireCaptcha": true, "captchaProofAccepted": true,"#)
    private let keyStorageKey = "consentiq_app_attest_key_\(Fixtures.apiURL.absoluteString)|\(Fixtures.propertyKey)"

    private static let captchaRequiredJSON = #"{"status":428,"success":false,"error":"captcha_required","errorCode":"CAPTCHA_REQUIRED"}"#

    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        StubURLProtocol.stubFallback(StubResponse(json: Fixtures.noConsentJSON))
        StubURLProtocol.stub("GET", Fixtures.configPath, StubResponse(json: Self.proofConfigJSON))
        StubURLProtocol.stub("POST", Fixtures.consentPath, StubResponse(json: Fixtures.submitResultJSON))
        StubURLProtocol.stub("POST", "/api/public/app-attest/challenge", StubResponse(json: #"{"challenge":"AQID-g"}"#))
        StubURLProtocol.stub("POST", "/api/public/app-attest/register", StubResponse(status: 204, data: Data()))
        suiteName = "ai.iqworks.consentiq.attestfirst.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.set("key-1", forKey: keyStorageKey)
        captcha = FakeCaptchaProvider()
        service = FakeAppAttestService()
        logLines = []
        errors = []
        changes = 0
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private var attestorFactory: AppAttestorFactory {
        let service = service!
        let defaults = defaults!
        return { client in
            AppAttestor(
                service: service,
                defaults: defaults,
                apiURL: client.apiURL.absoluteString,
                propertyKey: client.propertyKey,
                challenge: { try await client.appAttestChallenge() },
                register: { try await client.registerAppAttestKey(keyId: $0, attestation: $1, challenge: $2) }
            )
        }
    }

    private func makeSDK(captchaAvailable: Bool = true) async -> ConsentIQ {
        let sdk = ConsentIQ(
            storage: ConsentStorage(userDefaults: defaults),
            urlSessionConfiguration: StubURLProtocol.sessionConfiguration,
            captchaProviderFactory: captcha.factory(available: captchaAvailable),
            appAttestorFactory: attestorFactory
        )
        sdk.logSink = { [weak self] line in self?.logLines.append(line) }
        await sdk.initialize(ConsentIQConfig(
            propertyKey: Fixtures.propertyKey,
            apiURL: Fixtures.apiURL,
            autoShow: false,
            debug: true,
            onConsentChange: { [weak self] _, _ in self?.changes += 1 },
            onError: { [weak self] error in self?.errors.append(error) }
        ))
        return sdk
    }

    private var posts: [RecordedRequest] {
        StubURLProtocol.requests(matching: "POST", Fixtures.consentPath)
    }

    func testAnAttestedSubmitOnARequireCaptchaPropertyGoesWithoutACaptchaFirst() async {
        let sdk = await makeSDK()

        await sdk.acceptAll()

        XCTAssertEqual(captcha.tokenCount, 0)
        XCTAssertEqual(posts.count, 1)
        XCTAssertNil(posts.first?.json?["captchaToken"])
        XCTAssertEqual(posts.first?.headers["X-ConsentIQ-Attest-Key"], "key-1")
        XCTAssertEqual(changes, 1)
    }

    func testAnAttestedSubmitRefusedForACaptchaSolvesOneAndRetries() async {
        await assertSolvesOnceAfter(StubResponse(status: 400, json: Self.captchaFailedJSON))
    }

    func testAnAttestedSubmitChallengedSolvesOneAndRetries() async {
        await assertSolvesOnceAfter(StubResponse(status: 428, json: Self.captchaRequiredJSON))
    }

    private func assertSolvesOnceAfter(_ refusal: StubResponse, line: UInt = #line) async {
        StubURLProtocol.stubSequence("POST", Fixtures.consentPath, [refusal, StubResponse(json: Fixtures.submitResultJSON)])
        let sdk = await makeSDK()

        await sdk.acceptAll()

        XCTAssertEqual(captcha.tokenCount, 1, line: line)
        XCTAssertEqual(posts.map { $0.json?["captchaToken"] as? String }, [nil, "tok"], line: line)
        XCTAssertEqual(changes, 1, line: line)
        XCTAssertTrue(errors.isEmpty, "\(errors)", line: line)
    }

    func testACaptchaRefusedAgainIsNotRetriedASecondTime() async {
        StubURLProtocol.stub("POST", Fixtures.consentPath, StubResponse(status: 400, json: Self.captchaFailedJSON))
        let sdk = await makeSDK()

        await sdk.acceptAll()

        XCTAssertEqual(posts.count, 2)
        XCTAssertEqual(captcha.tokenCount, 1)
        XCTAssertEqual((errors.first as? ConsentIQAPIError)?.errorCode, "CAPTCHA_FAILED")
    }

    func testWithoutACaptchaProviderTheRefusalIsFinalAndLogged() async {
        StubURLProtocol.stub("POST", Fixtures.consentPath, StubResponse(status: 400, json: Self.captchaFailedJSON))
        let sdk = await makeSDK(captchaAvailable: false)

        await sdk.acceptAll()

        XCTAssertEqual(posts.count, 1)
        XCTAssertEqual((errors.first as? ConsentIQAPIError)?.statusCode, 400)
        XCTAssertTrue(logLines.contains("[ConsentIQ] \(ConsentIQLogger.captchaUnavailableRefusal)"), "\(logLines)")
        XCTAssertTrue(ConsentStorage(userDefaults: defaults).isUnrecorded(propertyKey: Fixtures.propertyKey))
        XCTAssertEqual(changes, 0)
    }

    func testAKeyRefusedThreeTimesForACaptchaIsRegisteredAgain() async {
        StubURLProtocol.stub("POST", Fixtures.consentPath, StubResponse(status: 400, json: Self.captchaFailedJSON))
        let sdk = await makeSDK(captchaAvailable: false)

        for _ in 0..<4 { await sdk.acceptAll() }

        let registrations = StubURLProtocol.requests(matching: "POST", "/api/public/app-attest/register")
        XCTAssertEqual(registrations.count, 1, "the key the server stopped accepting is replaced")
        XCTAssertEqual(posts.count, 4)
    }

    func testWithoutCaptchaProofAcceptedTheCaptchaIsSolvedFirstAndAKeyIsNotBlamed() async {
        StubURLProtocol.stub("GET", Fixtures.configPath, StubResponse(json: Fixtures.captchaConfigJSON))
        StubURLProtocol.stub("POST", Fixtures.consentPath, StubResponse(status: 400, json: Self.captchaFailedJSON))
        let sdk = await makeSDK()

        for _ in 0..<4 { await sdk.acceptAll() }

        XCTAssertEqual(captcha.tokenCount, 4, "a property that cannot verify a proof gets its captcha up front")
        XCTAssertTrue(posts.allSatisfy { $0.json?["captchaToken"] as? String == "tok" })
        XCTAssertEqual(StubURLProtocol.requests(matching: "POST", "/api/public/app-attest/register").count, 0)
    }

    func testWithoutARegisteredKeyTheCaptchaIsSolvedFirst() async {
        defaults.removeObject(forKey: keyStorageKey)
        let sdk = await makeSDK()

        await sdk.acceptAll()

        XCTAssertEqual(captcha.tokenCount, 1)
        XCTAssertEqual(posts.first?.json?["captchaToken"] as? String, "tok")
        XCTAssertEqual(posts.first?.headers["X-ConsentIQ-Attest-Key"], "key-1", "the key registers on that submit")
    }

    func testWhereAppAttestIsUnsupportedTheCaptchaIsStillSolvedFirst() async {
        service.isSupported = false
        let sdk = await makeSDK()

        await sdk.acceptAll()

        XCTAssertEqual(captcha.tokenCount, 1)
        XCTAssertEqual(posts.count, 1)
        XCTAssertEqual(posts.first?.json?["captchaToken"] as? String, "tok")
        XCTAssertNil(posts.first?.headers["X-ConsentIQ-Attest-Key"])
    }

    func testSubmitsReportTheDeviceType() async {
        let sdk = await makeSDK()

        await sdk.acceptAll()

        let context = posts.first?.json?["context"] as? [String: Any]
        XCTAssertEqual(context?["deviceType"] as? String, ConsentDeviceType.current?.rawValue)
    }

    func testAFormSubmitIsAlsoAttestedFirst() async {
        let defaults = defaults!
        let service = service!
        let form = FormConsent(
            propertyKey: Fixtures.propertyKey,
            apiURL: Fixtures.apiURL,
            subjectId: "person@example.test",
            subjectType: .user,
            channels: ["email"],
            session: URLSession(configuration: StubURLProtocol.sessionConfiguration),
            debug: false,
            onConsentSubmitted: nil,
            onConsentChange: nil,
            consentIQ: nil,
            captchaProviderFactory: captcha.factory(),
            appAttestorFactory: { client in
                AppAttestor(
                    service: service,
                    defaults: defaults,
                    apiURL: client.apiURL.absoluteString,
                    propertyKey: client.propertyKey,
                    challenge: { try await client.appAttestChallenge() },
                    register: { try await client.registerAppAttestKey(keyId: $0, attestation: $1, challenge: $2) }
                )
            }
        )
        StubURLProtocol.stubSequence("POST", Fixtures.consentPath, [
            StubResponse(status: 400, json: Self.captchaFailedJSON),
            StubResponse(json: Fixtures.submitResultJSON),
        ])
        form.set("email", true)

        let result = await form.submit()

        XCTAssertNotNil(result)
        XCTAssertEqual(captcha.tokenCount, 1)
        XCTAssertEqual(posts.map { $0.json?["captchaToken"] as? String }, [nil, "tok"])
    }
}
