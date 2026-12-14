// swiftlint:disable line_length
import Foundation
@testable import ConsentIQ

/// `/screen` and `/encode` answers shaped exactly as the server contract describes them.
enum NativeTcfFixtures {
    static let screenPath = "/api/public/tcf/\(Fixtures.propertyKey)/screen"
    static let encodePath = "/api/public/tcf/\(Fixtures.propertyKey)/encode"
    static func deviceStoragePath(_ vendorId: Int) -> String {
        "/api/public/tcf/\(Fixtures.propertyKey)/device-storage/\(vendorId)"
    }

    static let currentJSON = #"{"state":"current"}"#

    static func showJSON(vendorListVersion: Int = 101, initialChoices: String? = nil) -> String {
        let choices = initialChoices ?? """
        {"purposeConsents":[],"purposeLegInts":[],"specialFeatureOptins":[],"vendorConsents":[],"vendorLegInts":[],"atpConsents":[]}
        """
        return """
        {"state":"show","screen":\(screenJSON(vendorListVersion: vendorListVersion, initialChoices: choices))}
        """
    }

    static func screenJSON(vendorListVersion: Int = 101, initialChoices: String) -> String {
        """
        {
          "language": "EN",
          "vendorListVersion": \(vendorListVersion),
          "tcfPolicyVersion": 5,
          "labels": {
            "title": "We value your privacy", "acceptAll": "Accept all", "rejectAll": "Reject all",
            "withdrawAll": "Withdraw all consent", "customize": "Customize", "save": "Save choices",
            "close": "Close", "back": "Back", "purposesTitle": "Purposes", "choicesTitle": "Manage your choices",
            "vendorsTitle": "Our partners", "legitimateInterestTitle": "Legitimate interest",
            "objectAll": "Object to all", "privacyPolicy": "Privacy policy", "scanToOpen": "Scan to open",
            "storageDisclosure": "Your choices are stored in this app on your device for up to 6 months.",
            "lasts": "Up to {d} days", "lasts.one": "Up to {d} day", "session": "Until you close the browser", "storageTypeCookie": "Cookie",
            "futureCount": { "one": "{n} thing", "other": "{n} things" }
          },
          "firstLayer": {
            "intro": "We and our 3 partners store and/or access information on a device.",
            "purposesLead": "We and our partners process data for these purposes:",
            "purposes": ["Store and/or access information on a device", "Use limited data to select advertising", "Measure advertising performance"],
            "specialFeaturesLead": "With your permission, we and our partners may also use:",
            "specialFeatures": ["Use precise geolocation data"],
            "legitimateInterestNote": "Some partners process data on the basis of legitimate interest, which you can object to.",
            "ownCookiesLead": "This app also stores or accesses information on your device for: Analytics",
            "scopeAndWithdrawal": "Your choices apply to this app only.",
            "partnersLink": "Our partners (3)",
            "legitimateInterestLink": "Legitimate interest"
          },
          "purposes": [
            { "id": 1, "name": "Store and/or access information on a device", "description": "Cookies, device identifiers.", "illustrations": [], "partnerCountLabel": "2 partners" },
            { "id": 2, "name": "Use limited data to select advertising", "description": "Ads based on limited data.", "illustrations": ["A car ad"], "partnerCountLabel": "2 partners" }
          ],
          "legIntPurposeItems": [
            { "id": 7, "name": "Measure advertising performance", "description": "Ad measurement.", "illustrations": ["A click"], "partnerCountLabel": "2 partners" }
          ],
          "specialFeatures": [ { "id": 1, "name": "Use precise geolocation data", "description": "GPS.", "illustrations": [] } ],
          "specialPurposes": [ { "id": 1, "name": "Ensure security", "description": "Fraud.", "illustrations": [] } ],
          "features": [ { "id": 1, "name": "Match and combine data", "description": "Combine.", "illustrations": [] } ],
          "vendors": [
            { "id": 755, "name": "Google Advertising Products", "consentPurposes": [1, 2], "legIntPurposes": [7],
              "flexiblePurposes": [2, 7], "specialPurposes": [1], "features": [1], "specialFeatures": [],
              "dataCategories": ["IP addresses"], "retentionText": "Data kept for up to 548 days",
              "cookieText": "Cookies last up to 396 days", "usesNonCookieAccess": true,
              "policyUrl": "https://policies.google.com/privacy", "legIntClaimUrl": "https://example.com/li",
              "hasDeviceStorage": true },
            { "id": 1, "name": "Example Exchange", "consentPurposes": [1], "legIntPurposes": [],
              "flexiblePurposes": [], "specialPurposes": [], "features": [], "specialFeatures": [1],
              "dataCategories": [], "usesNonCookieAccess": false, "policyUrl": "javascript:alert(1)",
              "hasDeviceStorage": false },
            { "id": 9, "name": "AdBeacon", "consentPurposes": [], "legIntPurposes": [7],
              "flexiblePurposes": [], "specialPurposes": [], "features": [], "specialFeatures": [],
              "dataCategories": [], "usesNonCookieAccess": false, "hasDeviceStorage": false }
          ],
          "legIntPurposes": [7],
          "legIntVendors": [755, 9],
          "atps": [ { "id": 89, "name": "Meta", "policyUrl": "https://www.facebook.com/privacy" } ],
          "categories": [
            { "code": "necessary", "name": "Necessary", "isRequired": true },
            { "code": "analytics", "name": "Analytics", "description": "Usage stats", "isRequired": false }
          ],
          "initialChoices": \(initialChoices),
          "initialConsent": { "necessary": true, "analytics": false }
        }
        """
    }

    static func encodeJSON(addtlConsent: Bool = true, keys: String? = nil, analytics: Bool = true) -> String {
        let keyBlock = keys ?? """
        {"IABTCF_TCString":"CQ-native","IABTCF_PolicyVersion":5,"IABTCF_gdprApplies":1,"IABTCF_PurposeConsents":"11","IABTCF_AddtlConsent":"2~89~dv."}
        """
        return """
        {"tcString":"CQ-native",\(addtlConsent ? #""addtlConsent":"2~89~dv.","# : "")"keys":\(keyBlock),"stored":{"tcString":"CQ-native","vendorIds":[1,9,755]},"consent":{"necessary":true,"analytics":\(analytics)}}
        """
    }

    static let staleListJSON = #"{"type":"about:blank","status":409,"success":false,"error":"stale-list","errorCode":"CONFLICT"}"#
    static let tcfOffJSON = #"{"error":"tcf-off"}"#

    static func screen(_ json: String = showJSON()) throws -> TcfScreenModel {
        guard case .show(let screen) = try JSONDecoder().decode(TcfScreenResponse.self, from: Data(json.utf8)) else {
            throw NSError(domain: "fixture", code: 1)
        }
        return screen
    }
}

@MainActor
final class FakeNativeTcfPresenter: NativeTcfPresenting {
    var accepts = true
    private(set) var presented: [NativeTcfViewModel] = []
    private(set) var dismissCount = 0
    var onDismissedExternally: (() -> Void)?
    var afterPresent: ((NativeTcfViewModel) -> Void)?

    func present(_ model: NativeTcfViewModel, from presenter: AnyObject?, onDismissedExternally: @escaping () -> Void) -> Bool {
        guard accepts else { return false }
        presented.append(model)
        self.onDismissedExternally = onDismissedExternally
        afterPresent?(model)
        return true
    }

    func dismiss() {
        dismissCount += 1
    }
}
// swiftlint:enable line_length
