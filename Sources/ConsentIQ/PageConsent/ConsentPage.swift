import Foundation

/// What names the person on a consent page.
public enum PageIdentifierType: String, Sendable {
    case email
    case phone
}

/// Why a consent page has to be completed on the hosted page rather than drawn natively.
public enum HostedPageReason: String, Sendable, CaseIterable {
    /// The page is a child consent page.
    case childPage = "child_page"
    /// The page asks who the consent is for, and a parent or guardian may need to verify.
    case guardianGate = "guardian_gate"
    /// The page has a required additional field.
    case requiredFields = "required_fields"
}

/// How the form shows an identifier the app filled in (`branding.presentation.identifierFieldMode`).
enum PageIdentifierFieldMode: String, Sendable {
    case editable
    case readonly
    case hidden
}

public struct PageLanguage: Sendable, Equatable {
    public let code: String
    public let name: String
    public let nativeName: String
    public let isRTL: Bool
}

public struct PageConsentItem: Sendable, Equatable, Identifiable {
    public let id: String
    public let label: String
    public let description: String?
    public let dataItems: [String]
    public let isRequired: Bool
}

/// Every label the consent page shows, already in the page's language (`content.ui`).
public struct PageConsentLabels: Sendable, Equatable {
    public let values: [String: String]

    public init(values: [String: String]) {
        self.values = values
    }

    public subscript(key: String) -> String? { values[key] }

    // A bundle from an older server may lack a key; the form then falls back to English.
    func text(_ key: String, _ fallback: String) -> String {
        if let value = values[key], !value.isEmpty { return value }
        return fallback
    }

    func tag(for item: PageConsentItem) -> String? {
        let tag = item.isRequired ? values["required"] ?? tagRequired : values["optional"]
        return tag?.isEmpty == false ? tag : nil
    }

    public var accept: String { text("accept", "Accept") }
    public var reject: String { text("reject", "Reject") }
    public var recording: String { text("recording", "Recording...") }
    public var viewNotice: String { text("viewNotice", "View privacy notice") }
    public var openToContinue: String { text("openToContinue", "Open to continue") }
    public var tagRequired: String { text("tagRequired", "Required") }
    public var dataItems: String { text("dataItems", "Data") }
    public var email: String { text("email", "Email") }
    public var phone: String { text("phone", "Phone number") }
    public var emailPlaceholder: String { text("emailPlaceholder", "you@example.com") }
    public var phonePlaceholder: String { text("phonePlaceholder", "") }
    public var thankYou: String { text("thankYou", "Thank you") }
    public var recordedBody: String { text("recordedBody", "Your consent preferences have been recorded.") }
    public var refusedTitle: String { text("refusedTitle", "Refusal recorded") }
    public var refusedBody: String { text("refusedBody", "We have recorded that you did not consent. You can close this page.") }
    public var qrScanBody: String { text("qrScanBody", "Scan this code to give consent on your phone instead.") }
    public var errTickRequired: String { text("errTickRequired", "Please select all required items to continue.") }
    public var errOpenNotice: String { text("errOpenNotice", "Open the privacy notice to continue.") }
    public var errInvalidEmail: String { text("errInvalidEmail", "Please enter a valid email address.") }
    public var errInvalidPhone: String { text("errInvalidPhone", "Please enter a valid phone number.") }
    public var errCaptcha: String { text("errCaptcha", "Please complete the verification to continue.") }
    public var errRecordFailed: String { text("errRecordFailed", "Could not record your consent. Please try again.") }
    public var errNetwork: String { text("errNetwork", "Network error. Please try again.") }
}

/// A consent page as ConsentIQ serves it, ready to draw natively or to hand to the hosted page.
public struct ConsentPage: Sendable {
    public let token: String
    public let language: String
    public let languages: [PageLanguage]
    public let isRTL: Bool
    public let identifierType: PageIdentifierType
    public let defaultCountry: String?
    public let companyName: String?
    public let logoURL: URL?
    public let brandColor: String?
    public let intro: String?
    public let subtitle: String?
    public let statement: String?
    public let items: [PageConsentItem]
    /// The privacy notice in the page's language, absolute.
    public let noticeURL: URL?
    /// The person must open the notice before they can consent; the SDK enforces it, the server does not.
    public let requireNoticeView: Bool
    /// Whether a refusal is recorded. When false, `refuse` records nothing.
    public let recordRefusals: Bool
    /// A captcha is solved before the first submit.
    public let requireCaptcha: Bool
    public let labels: PageConsentLabels
    /// The hosted page for this consent page, in the page's language.
    public let hostedPageURL: URL
    /// Why this page must be completed on the hosted page; empty when it can be drawn natively.
    public let hostedPageReasons: [HostedPageReason]
    let showsLanguageSwitcher: Bool
    let identifierFieldMode: PageIdentifierFieldMode

    public var requiresHostedPage: Bool { !hostedPageReasons.isEmpty }

    init(response: ConsentPointResponse, token requestedToken: String, apiURL: URL, requestedLanguage: String?) {
        let content = response.content
        let presentation = response.branding?.presentation
        let pageToken = response.token ?? requestedToken
        let pageLanguage = response.lang ?? response.defaultLanguage ?? requestedLanguage ?? "en"
        token = pageToken
        language = pageLanguage
        languages = response.languages.map {
            PageLanguage(
                code: $0.code,
                name: $0.name ?? $0.code,
                nativeName: $0.nativeName ?? $0.name ?? $0.code,
                isRTL: $0.isRtl ?? false
            )
        }
        isRTL = response.isRtl ?? (response.dir == "rtl")
        identifierType = response.identifierType == PageIdentifierType.phone.rawValue ? .phone : .email
        defaultCountry = response.defaultCountry.flatMap { $0.isEmpty ? nil : $0 }
        companyName = response.branding?.companyName.flatMap { $0.isEmpty ? nil : $0 }
        logoURL = Self.absoluteURL(response.branding?.logoUrl, apiURL: apiURL)
        brandColor = presentation?.brandColor.flatMap { $0.isEmpty ? nil : $0 }
        intro = content?.intro ?? response.intro
        subtitle = content?.subtitle
        statement = content?.statement ?? response.statementByLang?[pageLanguage]?.stringValue
        items = (content?.consentItems ?? response.consentItems ?? []).map {
            PageConsentItem(
                id: $0.id,
                label: $0.label ?? "",
                description: $0.description,
                dataItems: $0.dataItems ?? [],
                isRequired: $0.isRequired ?? false
            )
        }
        noticeURL = Self.absoluteURL(response.noticeUrl, apiURL: apiURL).flatMap { Self.adding("lang", pageLanguage, to: $0) }
        requireNoticeView = presentation?.requireNoticeView ?? false
        recordRefusals = response.recordRefusals ?? false
        requireCaptcha = response.requireCaptcha ?? false
        labels = PageConsentLabels(values: (content?.ui ?? [:]).compactMapValues(\.stringValue))
        hostedPageURL = Self.hostedPageURL(apiURL: apiURL, token: pageToken, language: pageLanguage)
        showsLanguageSwitcher = !(presentation?.hideLanguageSwitcher ?? false)
        identifierFieldMode = presentation?.identifierFieldMode.flatMap(PageIdentifierFieldMode.init(rawValue:)) ?? .editable

        var reasons: [HostedPageReason] = []
        if response.consentVariant == "child" { reasons.append(.childPage) }
        if Self.hasStatement(response.childrenStatementByLang) || Self.hasStatement(response.disabledStatementByLang) {
            reasons.append(.guardianGate)
        }
        if response.branding?.fields?.contains(where: { $0.required == true }) == true {
            reasons.append(.requiredFields)
        }
        hostedPageReasons = reasons
    }

    static func hasStatement(_ statements: [String: JSONValue]?) -> Bool {
        statements?.values.contains { value in
            if case .string(let text) = value { return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return value != .null
        } ?? false
    }

    /// A server path is put under the API URL, keeping any path prefix it has; only http and https are kept.
    static func absoluteURL(_ value: String?, apiURL: URL) -> URL? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if value.hasPrefix("/") {
            var base = apiURL.absoluteString
            if base.hasSuffix("/") { base.removeLast() }
            return URL(string: base + value)
        }
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }

    static func hostedPageURL(apiURL: URL, token: String, language: String) -> URL {
        let page = absoluteURL("/portal/consent/\(ConsentIQAPIClient.segment(token))", apiURL: apiURL) ?? apiURL
        return adding("lang", language, to: page) ?? page
    }

    static func adding(_ name: String, _ value: String, to url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var items = (components.queryItems ?? []).filter { $0.name != name }
        items.append(URLQueryItem(name: name, value: value))
        components.queryItems = items
        return components.url
    }
}

/// `GET /api/public/consent-point/{token}`, read leniently: a part that does not parse is left out.
struct ConsentPointResponse: Decodable {
    struct Language: Decodable {
        let code: String
        let name: String?
        let nativeName: String?
        let isRtl: Bool?
    }

    struct Item: Decodable {
        let id: String
        let label: String?
        let description: String?
        let dataItems: [String]?
        let isRequired: Bool?

        enum CodingKeys: String, CodingKey {
            case id = "consent_item_id"
            case label, description
            case dataItems = "data_items"
            case isRequired = "is_required"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            label = try? container.decodeIfPresent(String.self, forKey: .label)
            description = try? container.decodeIfPresent(String.self, forKey: .description)
            dataItems = try? container.decodeIfPresent([String].self, forKey: .dataItems)
            isRequired = try? container.decodeIfPresent(Bool.self, forKey: .isRequired)
        }
    }

    struct Field: Decodable {
        let required: Bool?

        enum CodingKeys: String, CodingKey {
            case required
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            required = try? container.decodeIfPresent(Bool.self, forKey: .required)
        }
    }

    struct Presentation: Decodable {
        let brandColor: String?
        let requireNoticeView: Bool?
        let hideLanguageSwitcher: Bool?
        let useBrowserLanguage: Bool?
        let identifierFieldMode: String?

        enum CodingKeys: String, CodingKey {
            case brandColor, requireNoticeView, hideLanguageSwitcher, useBrowserLanguage, identifierFieldMode
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            brandColor = try? container.decodeIfPresent(String.self, forKey: .brandColor)
            requireNoticeView = try? container.decodeIfPresent(Bool.self, forKey: .requireNoticeView)
            hideLanguageSwitcher = try? container.decodeIfPresent(Bool.self, forKey: .hideLanguageSwitcher)
            useBrowserLanguage = try? container.decodeIfPresent(Bool.self, forKey: .useBrowserLanguage)
            identifierFieldMode = try? container.decodeIfPresent(String.self, forKey: .identifierFieldMode)
        }
    }

    struct Branding: Decodable {
        let companyName: String?
        let logoUrl: String?
        let presentation: Presentation?
        let fields: [Field]?

        enum CodingKeys: String, CodingKey {
            case companyName, logoUrl, presentation, fields
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            companyName = try? container.decodeIfPresent(String.self, forKey: .companyName)
            logoUrl = try? container.decodeIfPresent(String.self, forKey: .logoUrl)
            presentation = try? container.decodeIfPresent(Presentation.self, forKey: .presentation)
            fields = try? container.decodeIfPresent([Field].self, forKey: .fields)
        }
    }

    struct Content: Decodable {
        let intro: String?
        let subtitle: String?
        let statement: String?
        let consentItems: [Item]?
        let ui: [String: JSONValue]?

        enum CodingKeys: String, CodingKey {
            case intro, subtitle, statement, consentItems, ui
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            intro = try? container.decodeIfPresent(String.self, forKey: .intro)
            subtitle = try? container.decodeIfPresent(String.self, forKey: .subtitle)
            statement = try? container.decodeIfPresent(String.self, forKey: .statement)
            consentItems = try container.decodeIfPresent([Item].self, forKey: .consentItems)
            ui = try? container.decodeIfPresent([String: JSONValue].self, forKey: .ui)
        }
    }

    let token: String?
    let lang: String?
    let defaultLanguage: String?
    let languages: [Language]
    let isRtl: Bool?
    let dir: String?
    let identifierType: String?
    let defaultCountry: String?
    let branding: Branding?
    let content: Content?
    let intro: String?
    let consentItems: [Item]?
    let noticeUrl: String?
    let requireCaptcha: Bool?
    let recordRefusals: Bool?
    let consentVariant: String?
    let statementByLang: [String: JSONValue]?
    let childrenStatementByLang: [String: JSONValue]?
    let disabledStatementByLang: [String: JSONValue]?

    enum CodingKeys: String, CodingKey {
        case token, lang, defaultLanguage, languages, isRtl, dir, identifierType, defaultCountry
        case branding, content, intro, consentItems, noticeUrl, requireCaptcha, recordRefusals, consentVariant
        case statementByLang, childrenStatementByLang, disabledStatementByLang
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        token = try? container.decodeIfPresent(String.self, forKey: .token)
        lang = try? container.decodeIfPresent(String.self, forKey: .lang)
        defaultLanguage = try? container.decodeIfPresent(String.self, forKey: .defaultLanguage)
        languages = (try? container.decodeIfPresent([Language].self, forKey: .languages)) ?? []
        isRtl = try? container.decodeIfPresent(Bool.self, forKey: .isRtl)
        dir = try? container.decodeIfPresent(String.self, forKey: .dir)
        identifierType = try? container.decodeIfPresent(String.self, forKey: .identifierType)
        defaultCountry = try? container.decodeIfPresent(String.self, forKey: .defaultCountry)
        branding = try? container.decodeIfPresent(Branding.self, forKey: .branding)
        content = try container.decodeIfPresent(Content.self, forKey: .content)
        intro = try? container.decodeIfPresent(String.self, forKey: .intro)
        consentItems = try? container.decodeIfPresent([Item].self, forKey: .consentItems)
        noticeUrl = try? container.decodeIfPresent(String.self, forKey: .noticeUrl)
        requireCaptcha = try? container.decodeIfPresent(Bool.self, forKey: .requireCaptcha)
        recordRefusals = try? container.decodeIfPresent(Bool.self, forKey: .recordRefusals)
        consentVariant = try? container.decodeIfPresent(String.self, forKey: .consentVariant)
        statementByLang = try? container.decodeIfPresent([String: JSONValue].self, forKey: .statementByLang)
        childrenStatementByLang = try? container.decodeIfPresent([String: JSONValue].self, forKey: .childrenStatementByLang)
        disabledStatementByLang = try? container.decodeIfPresent([String: JSONValue].self, forKey: .disabledStatementByLang)
    }
}

extension JSONValue {
    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }
}
