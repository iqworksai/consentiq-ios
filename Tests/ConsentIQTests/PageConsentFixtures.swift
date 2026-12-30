import Foundation
@testable import ConsentIQ

/// A consent-point answer captured from a live server and trimmed to ASCII; `branding.fields` is set per test.
enum PageConsentFixtures {
    static let token = "11111111-1111-4111-8111-111111111111"
    static let consentPointPath = "/api/public/consent-point/\(token)"
    static let collectPath = "/api/public/collect"
    static let requiredItemId = "22222222-2222-4222-8222-222222222222"
    static let optionalItemId = "66666666-6666-4666-8666-666666666666"
    static let noticePath = "/api/public/privacy/33333333-3333-4333-8333-333333333333"
    static let noticeId = "44444444-4444-4444-8444-444444444444"

    static let recordedJSON = #"{"success":true,"consentId":"pc-1","proofHash":"hash-1","consent":{"id":"pc-1"}}"#
    static let captchaRequiredJSON = #"{"status":428,"success":false,"error":"captcha_required","errorCode":"CAPTCHA_REQUIRED"}"#

    static let samplePresentation = #"{"hideQrCode":true,"hideReadAloud":true,"hideRegulation":true,"hideLanguageSwitcher":true}"#

    static func problemJSON(status: Int, errorCode: String, field: String? = nil, error: String = "Refused") -> String {
        let fieldPart = field.map { #","field":"\#($0)""# } ?? ""
        return #"{"type":"about:blank","status":\#(status),"success":false,"error":"\#(error)","errorCode":"\#(errorCode)"\#(fieldPart)}"#
    }

    static func consentPointJSON(
        lang: String = "en",
        defaultLanguage: String = "en",
        isRtl: Bool = false,
        identifierType: String = "email",
        defaultCountry: String? = nil,
        consentVariant: String = "adult",
        childrenStatement: String = "{}",
        disabledStatement: String = "{}",
        fields: String = "null",
        presentation: String = samplePresentation,
        requireCaptcha: Bool = false,
        recordRefusals: Bool = false
    ) -> String {
        let country = defaultCountry.map { "\"\($0)\"" } ?? "null"
        return #"""
        {
          "success": true, "token": "\#(token)", "mode": "api", "kiosk": true, "minKioskVersion": "1.0.0",
          "consentVariant": "\#(consentVariant)", "identifierType": "\#(identifierType)", "defaultCountry": \#(country),
          "defaultLanguage": "\#(defaultLanguage)", "lang": "\#(lang)", "readAloud": false,
          "dir": "\#(isRtl ? "rtl" : "ltr")", "isRtl": \#(isRtl),
          "branding": { "companyName": "Example Co", "logoUrl": "", "presentation": \#(presentation), "fields": \#(fields) },
          "fiduciaryLabel": "Data Fiduciary", "regulationLabel": "DPDPA",
          "requireCaptcha": \#(requireCaptcha), "turnstileSiteKey": null, "skipIfGranted": false,
          "recordRefusals": \#(recordRefusals), "identityVerificationEnabled": false, "guardianVerificationStrict": false,
          "noticeUrl": "\#(noticePath)?notice=\#(noticeId)",
          "preferenceCenterUrl": "/portal/preferences/55555555-5555-4555-8555-555555555555",
          "statementByLang": { "en": "I have read and understood the privacy notice issued by Example Co." },
          "childrenStatementByLang": \#(childrenStatement),
          "disabledStatementByLang": \#(disabledStatement),
          "noticeByLang": { "en": "# Privacy Policy" },
          "languages": [
            { "code": "en", "name": "English", "nativeName": "English", "isRtl": false },
            { "code": "hi", "name": "Hindi", "nativeName": "Hindi", "isRtl": false },
            { "code": "ur", "name": "Urdu", "nativeName": "Urdu", "isRtl": true }
          ],
          "content": {
            "intro": "Example Co, acting as Data Fiduciary, will process the data below. Give your consent to continue.",
            "subtitle": "Consent & privacy notice",
            "statement": "I have read and understood the privacy notice issued by Example Co and I consent.",
            "childrenStatement": null,
            "personalData": ["Date of birth", "Email"],
            "consentItems": [
              {
                "consent_item_id": "\#(requiredItemId)", "label": "Student onboarding",
                "description": "Process my details to set up and manage my account.",
                "data_items": [
                  "Date of birth", "Email", "Gender", "Mobile Number", "Name", "National ID number", "Phone Number", "Postal Code"
                ],
                "is_required": true
              },
              {
                "consent_item_id": "\#(optionalItemId)", "label": "Marketing communications",
                "description": "Send me offers and updates by email and phone.",
                "data_items": ["Email", "Location", "Name", "Phone Number"],
                "is_required": false
              }
            ],
            "ui": {
              "subtitle": "Consent & privacy notice", "viewNotice": "View privacy notice", "openToContinue": "Open to continue",
              "required": "*", "optional": "", "tagMandatory": "Mandatory", "tagRequired": "Required", "tagOptional": "Optional",
              "dataItems": "Data", "acceptAll": "Accept all", "accept": "Accept", "reject": "Reject", "recording": "Recording...",
              "email": "Email", "phone": "Phone number", "emailPlaceholder": "you@example.com", "phonePlaceholder": "98765 43210",
              "thankYou": "Thank you", "recordedBody": "Your consent preferences have been recorded.",
              "refusedTitle": "Refusal recorded", "refusedBody": "We have recorded that you did not consent. You can close this page.",
              "qrScanBody": "Scan this code to give consent on your phone instead.",
              "errTickRequired": "Please select all required items to continue.",
              "errOpenNotice": "Open the privacy notice to continue.",
              "errInvalidEmail": "Please enter a valid email address.",
              "errInvalidPhone": "Please enter a valid phone number.",
              "errCaptcha": "Please complete the verification to continue.",
              "errRecordFailed": "Could not record your consent. Please try again.",
              "errNetwork": "Network error. Please try again.",
              "someFutureFlag": true
            },
            "customTags": { "required": true, "optional": true }
          },
          "intro": "Example Co, acting as Data Fiduciary, will process the data below. Give your consent to continue.",
          "consentItems": [],
          "purposes": []
        }
        """#
    }
}
