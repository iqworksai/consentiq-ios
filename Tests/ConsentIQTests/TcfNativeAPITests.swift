import XCTest
#if canImport(UIKit)
import UIKit
#endif
@testable import ConsentIQ

final class TcfNativeAPITests: XCTestCase {
    private var client: ConsentIQAPIClient!

    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        client = ConsentIQAPIClient(
            propertyKey: Fixtures.propertyKey,
            apiURL: Fixtures.apiURL,
            session: URLSession(configuration: StubURLProtocol.sessionConfiguration)
        )
    }

    func testScreenPostsTheContractsBodyAndDecodesShow() async throws {
        StubURLProtocol.stub("POST", NativeTcfFixtures.screenPath, StubResponse(json: NativeTcfFixtures.showJSON()))

        let response = try await client.tcfScreen(TcfScreenRequest(stored: nil, reopen: true, langs: ["fr-FR", "en"]))

        let request = try XCTUnwrap(StubURLProtocol.requests(matching: "POST", NativeTcfFixtures.screenPath).first)
        XCTAssertEqual(request.headers["Content-Type"], "application/json")
        let body = try XCTUnwrap(request.json)
        XCTAssertTrue(body["stored"] is NSNull)
        XCTAssertEqual(body["reopen"] as? Bool, true)
        XCTAssertEqual(body["langs"] as? [String], ["fr-FR", "en"])
        guard case .show(let screen) = response else { return XCTFail("expected show") }
        XCTAssertEqual(screen.vendorListVersion, 101)
        XCTAssertEqual(screen.tcfPolicyVersion, 5)
        XCTAssertEqual(screen.firstLayer.partnersLink, "Our partners (3)")
        XCTAssertEqual(screen.firstLayer.specialFeatures, ["Use precise geolocation data"])
        XCTAssertEqual(screen.purposes.first?.partnerCountLabel, "2 partners")
        XCTAssertEqual(screen.purposes[1].illustrations, ["A car ad"])
        XCTAssertEqual(screen.vendors.first?.legIntClaimUrl, "https://example.com/li")
        XCTAssertEqual(screen.vendors.first?.hasDeviceStorage, true)
        XCTAssertEqual(screen.atps.first?.name, "Meta")
        XCTAssertEqual(screen.categories.map(\.code), ["necessary", "analytics"])
        XCTAssertEqual(screen.initialConsent, ["necessary": true, "analytics": false])
        XCTAssertEqual(screen.legIntVendors, [755, 9])
    }

    func testScreenDecodesCurrentAndRefusesAnUnknownState() async throws {
        StubURLProtocol.stubSequence("POST", NativeTcfFixtures.screenPath, [
            StubResponse(json: NativeTcfFixtures.currentJSON),
            StubResponse(json: #"{"state":"later"}"#),
        ])

        let stored = JSONValue.object(["tcString": .string("CQ")])
        let current = try await client.tcfScreen(TcfScreenRequest(stored: stored, reopen: false, langs: []))
        XCTAssertEqual(current, .current)
        let sent = try XCTUnwrap(StubURLProtocol.requests.first?.json?["stored"] as? [String: Any])
        XCTAssertEqual(sent["tcString"] as? String, "CQ")
        do {
            _ = try await client.tcfScreen(TcfScreenRequest(stored: nil, reopen: false, langs: []))
            XCTFail("an unknown state must not pass as current")
        } catch is DecodingError {}
    }

    func testEncodeSendsScopeScreenVersionAndSortedChoices() async throws {
        StubURLProtocol.stub("POST", NativeTcfFixtures.encodePath, StubResponse(json: NativeTcfFixtures.encodeJSON()))
        var choices = TcfChoices.none
        choices.vendorConsents = [755, 1, 32]
        choices.atpConsents = [89]

        let answer = try await client.tcfEncode(TcfEncodeRequest(
            scope: .custom, screen: 2, vendorListVersion: 101, choices: choices, consent: ["necessary": true]
        ))

        let body = try XCTUnwrap(StubURLProtocol.requests.first?.json)
        XCTAssertEqual(body["scope"] as? String, "custom")
        XCTAssertEqual(body["screen"] as? Int, 2)
        XCTAssertEqual(body["vendorListVersion"] as? Int, 101)
        XCTAssertEqual((body["choices"] as? [String: [Int]])?["vendorConsents"], [1, 32, 755])
        XCTAssertEqual((body["choices"] as? [String: [Int]])?["atpConsents"], [89])
        XCTAssertEqual(body["consent"] as? [String: Bool], ["necessary": true])
        XCTAssertEqual(answer.tcString, "CQ-native")
        XCTAssertEqual(answer.addtlConsent, "2~89~dv.")
        XCTAssertEqual(answer.keys["IABTCF_PolicyVersion"]?.foundation as? Int, 5)
        XCTAssertEqual(answer.keys["IABTCF_PurposeConsents"]?.foundation as? String, "11")
        XCTAssertEqual((answer.stored?.foundation as? [String: Any])?["vendorIds"] as? [Int], [1, 9, 755])
    }

    func testAllAndNoneLeaveTheChoicesToTheServer() async throws {
        StubURLProtocol.stub("POST", NativeTcfFixtures.encodePath, StubResponse(json: NativeTcfFixtures.encodeJSON()))

        _ = try await client.tcfEncode(TcfEncodeRequest(
            scope: .none, screen: 1, vendorListVersion: 3, choices: nil, consent: nil, language: nil
        ))

        let body = try XCTUnwrap(StubURLProtocol.requests.first?.json)
        XCTAssertEqual(Set(body.keys), ["scope", "screen", "vendorListVersion"])
    }

    func testErrorsCarryTheServersErrorCode() async throws {
        StubURLProtocol.stub("POST", NativeTcfFixtures.encodePath, StubResponse(status: 409, json: NativeTcfFixtures.staleListJSON))

        do {
            _ = try await client.tcfEncode(TcfEncodeRequest(scope: .all, screen: 1, vendorListVersion: 1, choices: nil, consent: nil))
            XCTFail("expected a 409")
        } catch let error as ConsentIQAPIError {
            XCTAssertEqual(error.statusCode, 409)
            XCTAssertEqual(error.message, "stale-list")
            XCTAssertEqual(error.errorCode, "CONFLICT")
            XCTAssertTrue(NativeTcfPage.isCode(error, NativeTcfPage.staleList))
            XCTAssertFalse(NativeTcfPage.isCode(error, TcfError.tcfOff))
        }
    }

    func testDeviceStorageReadsTheDisclosures() async throws {
        StubURLProtocol.stub("GET", NativeTcfFixtures.deviceStoragePath(755), StubResponse(json: """
        {"disclosures":[{"identifier":"IDE","type":"cookie","maxAgeSeconds":86400,
          "cookieRefresh":false,"domains":["a.test"],"purposes":[1]}]}
        """))

        let entries = try await client.tcfDeviceStorage(vendorId: 755)

        XCTAssertEqual(entries.map(\.identifier), ["IDE"])
        XCTAssertEqual(entries.first?.maxAgeSeconds, 86_400)
    }

    func testABoundReleasesItsCallerEvenFromWorkThatIgnoresCancellation() async {
        let started = Date()
        let result: Int? = await withBound(100_000_000) {
            // Like an App Attest call in flight: it does not stop when cancelled.
            Thread.sleep(forTimeInterval: 1)
            return 1
        }
        XCTAssertNil(result)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.8)
        let fast: Int? = await withBound(1_000_000_000) { 2 }
        XCTAssertEqual(fast, 2)
    }

    func testCancellingTheCallerCancelsTheBoundWork() async {
        let cancelled = Flag()
        let caller = Task {
            await withBound(5_000_000_000) { () -> Int in
                do {
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                } catch {
                    cancelled.set()
                }
                return 1
            }
        }
        try? await Task.sleep(nanoseconds: 100_000_000)
        caller.cancel()
        let result = await caller.value
        XCTAssertNil(result)
        let deadline = Date().addingTimeInterval(2)
        while !cancelled.value, Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(cancelled.value, "the request under the bound is cancelled with its caller")
    }

    func testErrorsCompareByStatusAndMessageAlone() {
        XCTAssertEqual(
            ConsentIQAPIError(statusCode: 403, message: "No", errorCode: "FORBIDDEN"),
            ConsentIQAPIError(statusCode: 403, message: "No")
        )
        XCTAssertNotEqual(ConsentIQAPIError(statusCode: 403, message: "No"), ConsentIQAPIError(statusCode: 400, message: "No"))
    }

    func testJSONValueKeepsIntegersAndStrings() throws {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"a":1,"b":"x","c":[true,null,1.5]}"#.utf8))
        let object = try XCTUnwrap(value.foundation as? [String: Any])

        XCTAssertEqual(object["a"] as? Int, 1)
        XCTAssertEqual(object["b"] as? String, "x")
        let list = try XCTUnwrap(object["c"] as? [Any])
        XCTAssertEqual(list[0] as? Bool, true)
        XCTAssertTrue(list[1] is NSNull)
        XCTAssertEqual(list[2] as? Double, 1.5)
        XCTAssertEqual(JSONValue(foundation: ["a": 1, "b": "x"]), .object(["a": .number(1), "b": .string("x")]))
        XCTAssertNil(JSONValue(foundation: nil))
    }
}

final class ConsentSubmissionFieldTests: XCTestCase {
    func testTcfAndContextFieldsEncodeOnlyWhenSet() throws {
        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            ConsentSubmission(propertyKey: "pk", subjectId: "s")
        )) as? [String: Any]
        XCTAssertNil(plain?["tcString"])
        XCTAssertNil(plain?["addtlConsent"])
        XCTAssertNil(plain?["context"])
        XCTAssertNil(plain?["language"])

        let full = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ConsentSubmission(
            propertyKey: "pk",
            subjectId: "s",
            tcString: "CQ",
            addtlConsent: "2~~dv.",
            language: "en",
            context: ConsentSubmissionContext(deviceType: .tv)
        ))) as? [String: Any]
        XCTAssertEqual(full?["tcString"] as? String, "CQ")
        XCTAssertEqual(full?["addtlConsent"] as? String, "2~~dv.")
        XCTAssertEqual(full?["language"] as? String, "en")
        XCTAssertEqual(full?["context"] as? [String: String], ["deviceType": "tv"])
    }

    @MainActor
    func testTheDeviceTypeFollowsThePlatform() {
        #if os(tvOS)
        XCTAssertEqual(ConsentDeviceType.current, .tv)
        #elseif os(iOS)
        XCTAssertEqual(ConsentDeviceType.current, UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .mobile)
        #else
        XCTAssertNil(ConsentDeviceType.current)
        XCTAssertNil(ConsentSubmissionContext.current)
        #endif
    }

    func testCaptchaRefusalsAreRecognizedByStatusAndCode() {
        XCTAssertTrue(ConsentIQAPIError(statusCode: 428, message: "captcha_required").isCaptchaRefusal)
        XCTAssertTrue(ConsentIQAPIError(statusCode: 428, message: "Solve it", errorCode: "CAPTCHA_REQUIRED").isCaptchaRequired)
        let failed = ConsentIQAPIError(statusCode: 400, message: "Captcha verification failed.", errorCode: "CAPTCHA_FAILED")
        XCTAssertTrue(failed.isCaptchaRefusal)
        XCTAssertFalse(ConsentIQAPIError(statusCode: 400, message: "Bad", errorCode: "INVALID_INPUT").isCaptchaRefusal)
        XCTAssertFalse(ConsentIQAPIError(statusCode: 400, message: "Captcha verification failed.").isCaptchaRefusal)
    }

    func testALinkBecomesAScannableCode() throws {
        let image = try XCTUnwrap(LinkCode.image(for: "https://policies.google.com/privacy"))
        XCTAssertGreaterThanOrEqual(image.width, 21)
        XCTAssertEqual(image.width, image.height)
    }
}

/// tvOS gives an app a small local store, and the IABTCF_ keys live in it beside the app's own data.
final class TcfKeySizeTests: XCTestCase {
    override func setUp() {
        super.setUp()
        clearStandardTcfKeys()
    }

    override func tearDown() {
        clearStandardTcfKeys()
        super.tearDown()
    }

    func testTheLargestDecisionStaysFarBelowTheStoreLimit() throws {
        // Every GVL vendor id up to 1,500 consented and disclosed, all eleven restriction keys at full
        // length, and an Additional Consent string naming 1,000 providers.
        let bits = String(repeating: "1", count: 1_500)
        var keys: [String: Any] = [
            "IABTCF_TCString": String(repeating: "A", count: 4_000),
            "IABTCF_VendorConsents": bits,
            "IABTCF_VendorLegitimateInterests": bits,
            "IABTCF_DisclosedVendors": bits,
            "IABTCF_PurposeConsents": "11111111111",
            "IABTCF_PurposeLegitimateInterests": "01111111111",
            "IABTCF_SpecialFeaturesOptIns": "11",
            "IABTCF_PublisherConsent": "11111111111",
            "IABTCF_PublisherLegitimateInterests": "11111111111",
            "IABTCF_PublisherCustomPurposesConsents": String(repeating: "1", count: 64),
            "IABTCF_PublisherCustomPurposesLegitimateInterests": String(repeating: "1", count: 64),
            "IABTCF_PolicyVersion": 5,
            "IABTCF_PublisherCC": "DE",
            "IABTCF_PurposeOneTreatment": 0,
            "IABTCF_UseNonStandardTexts": 0,
            "IABTCF_gdprApplies": 1,
            "IABTCF_AddtlConsent": "2~" + (1...1_000).map(String.init).joined(separator: ".") + "~dv.",
        ]
        for key in TcfKeyStore.publisherRestrictionKeys {
            keys[key] = String(repeating: "2", count: 1_500)
        }

        TcfKeyStore().write(keys: keys)

        let written = UserDefaults.standard.dictionaryRepresentation().filter { $0.key.hasPrefix("IABTCF_") }
        XCTAssertEqual(written.count, keys.count)
        let bytes = try PropertyListSerialization.data(fromPropertyList: written, format: .binary, options: 0).count
        XCTAssertLessThan(bytes, 64 * 1_024, "worst case is \(bytes) bytes")
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var isSet = false
    var value: Bool { lock.lock(); defer { lock.unlock() }; return isSet }
    func set() { lock.lock(); isSet = true; lock.unlock() }
}
