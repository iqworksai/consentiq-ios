// swiftlint:disable line_length
import Foundation

/// Canned ConsentIQ answers for demo mode and the UI tests, following the server's contract, so the
/// TCF screens can be seen before a property is set up. The TC string here is a placeholder, not a
/// real one: real strings come only from ConsentIQ's server.
final class DemoServer: URLProtocol {
    static let propertyKey = "pk_demo_tv"
    static let apiURL = URL(string: "https://consentiq-demo.invalid")!
    // A placeholder CMP ID for the demo only; a real property gets ConsentIQ's own from its config.
    static let demoCmpId = 2

    static var sessionConfiguration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DemoServer.self]
        return configuration
    }

    override static func canInit(with request: URLRequest) -> Bool { request.url?.host == apiURL.host }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let path = request.url?.path ?? ""
        let body = request.httpBody ?? request.httpBodyStream.map(Self.read) ?? Data()
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let (status, answer): (Int, Any) = {
            switch (request.httpMethod ?? "GET", path) {
            case ("GET", "/api/public/config/\(Self.propertyKey)"): return (200, Self.config)
            case ("POST", "/api/public/tcf/\(Self.propertyKey)/screen"): return (200, Self.screen(json))
            case ("POST", "/api/public/tcf/\(Self.propertyKey)/encode"): return (200, Self.encode(json))
            case ("POST", "/api/public/consent"): return (200, ["success": true, "consentId": "demo", "proofHash": "demo"])
            case ("GET", "/api/public/tcf/\(Self.propertyKey)/device-storage/1001"): return (200, Self.deviceStorage)
            default:
                if path.hasPrefix("/api/public/consent/") { return (200, ["consent": NSNull()]) }
                return (404, ["error": "Not found"])
            }
        }()
        let data = (try? JSONSerialization.data(withJSONObject: answer)) ?? Data()
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static var config: [String: Any] {
        [
            "property": ["id": "demo", "name": "Demo TV app", "platform": "ios", "defaultLanguage": "en", "supportedLanguages": ["en"]],
            "banner": ["primaryColor": "#2563EB", "cornerStyle": "rounded", "bannerBgColor": "#0B1220", "bannerTextColor": "#F1F5F9"],
            "categories": [
                ["code": "necessary", "enabled": true, "defaultState": true, "name": "Necessary", "isRequired": true],
                ["code": "analytics", "enabled": true, "defaultState": false, "name": "Analytics", "isRequired": false],
                ["code": "marketing", "enabled": true, "defaultState": false, "name": "Marketing", "isRequired": false],
            ],
            "requireCaptcha": false,
            "tcf": ["enabled": true, "gdprApplies": true, "cmpId": demoCmpId, "cmpVersion": 1],
            "labels": ["en": [
                "title": "We value your privacy", "acceptAll": "Accept all", "acceptRequired": "Accept only required",
                "reject": "Reject all", "customize": "Customize", "save": "Save preferences",
                "preferencesTitle": "Preferences", "viewNotice": "View notice",
            ]],
        ]
    }

    private static func screen(_ request: [String: Any]) -> [String: Any] {
        let stored = request["stored"] as? [String: Any]
        let reopen = request["reopen"] as? Bool ?? false
        if stored != nil, !reopen { return ["state": "current"] }
        var screen = (try? JSONSerialization.jsonObject(with: Data(DemoData.screen.utf8))) as? [String: Any] ?? [:]
        if reopen, let choices = stored?["choices"] { screen["initialChoices"] = choices }
        return ["state": "show", "screen": screen]
    }

    private static func encode(_ request: [String: Any]) -> [String: Any] {
        let screen = (try? JSONSerialization.jsonObject(with: Data(DemoData.screen.utf8))) as? [String: Any] ?? [:]
        let vendors = screen["vendors"] as? [[String: Any]] ?? []
        let scope = request["scope"] as? String ?? "none"
        var choices = request["choices"] as? [String: [Int]] ?? [:]
        var consent = request["consent"] as? [String: Bool] ?? [:]
        let legInt = (screen["initialChoices"] as? [String: [Int]]) ?? [:]
        let ids = { (key: String) in Array(Set(vendors.flatMap { $0[key] as? [Int] ?? [] })).sorted() }
        switch scope {
        case "all":
            choices = [
                "purposeConsents": ids("consentPurposes"), "purposeLegInts": legInt["purposeLegInts"] ?? [],
                "specialFeatureOptins": ids("specialFeatures"),
                "vendorConsents": vendors.filter { !($0["consentPurposes"] as? [Int] ?? []).isEmpty }.compactMap { $0["id"] as? Int },
                "vendorLegInts": legInt["vendorLegInts"] ?? [], "atpConsents": (screen["atps"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? Int },
            ]
            consent = ["necessary": true, "analytics": true, "marketing": true]
        case "none":
            choices = ["purposeLegInts": legInt["purposeLegInts"] ?? [], "vendorLegInts": legInt["vendorLegInts"] ?? []]
            consent = ["necessary": true, "analytics": false, "marketing": false]
        default:
            consent["necessary"] = true
        }
        let bits = { (key: String, length: Int) in
            (1...length).map { (choices[key] ?? []).contains($0) ? "1" : "0" }.joined()
        }
        let atps = choices["atpConsents"] ?? []
        let purposeOne = (choices["purposeConsents"] ?? []).contains(1)
        let consented = purposeOne ? atps.sorted() : []
        let disclosed = [89, 2577].filter { !consented.contains($0) }
        let tcString = "DEMO-\(scope.uppercased())-\(Int(Date().timeIntervalSince1970))"
        let keys: [String: Any] = [
            "IABTCF_TCString": tcString,
            "IABTCF_PolicyVersion": 5,
            "IABTCF_gdprApplies": 1,
            "IABTCF_PublisherCC": "DE",
            "IABTCF_PurposeOneTreatment": 0,
            "IABTCF_UseNonStandardTexts": 0,
            "IABTCF_PurposeConsents": bits("purposeConsents", 11),
            "IABTCF_PurposeLegitimateInterests": bits("purposeLegInts", 11),
            "IABTCF_SpecialFeaturesOptIns": bits("specialFeatureOptins", 2),
            "IABTCF_VendorConsents": bits("vendorConsents", 1006),
            "IABTCF_VendorLegitimateInterests": bits("vendorLegInts", 1006),
            "IABTCF_AddtlConsent": "2~\(consented.map(String.init).joined(separator: "."))~dv.\(disclosed.map(String.init).joined(separator: "."))",
        ]
        return [
            "tcString": tcString,
            "addtlConsent": keys["IABTCF_AddtlConsent"] as Any,
            "keys": keys,
            "stored": ["tcString": tcString, "choices": choices],
            "consent": consent,
        ]
    }

    private static let deviceStorage: [String: Any] = ["disclosures": [
        ["identifier": "nw_id", "type": "cookie", "maxAgeSeconds": 33_696_000, "cookieRefresh": false, "domains": ["*.example.com"], "purposes": [1, 2]],
        ["identifier": "nw_session", "type": "app", "maxAgeSeconds": NSNull(), "cookieRefresh": false, "domains": [], "purposes": [1]],
    ]]

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
// swiftlint:enable line_length
