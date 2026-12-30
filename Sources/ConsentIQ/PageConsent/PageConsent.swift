import Foundation

/// Why a page consent could not be loaded or recorded. Decide on `code`, never on `message`.
public struct PageConsentError: Error, LocalizedError, Equatable, Sendable {
    public enum Code {
        public static let notFound = "not_found"
        public static let requiredConsentMissing = "required_consent_missing"
        public static let invalidIdentifier = "invalid_identifier"
        public static let captchaFailed = "captcha_failed"
        public static let deliveryDisabled = "delivery_disabled"
        public static let refusalsNotRecorded = "refusals_not_recorded"
        public static let identityNotVerified = "identity_not_verified"
        public static let rateLimited = "rate_limited"
        public static let refused = "refused"
        public static let server = "server"
        public static let network = "network"
        public static let noticeNotOpened = "notice_not_opened"
        public static let hostedPageRequired = "hosted_page_required"
        public static let browserUnavailable = "browser_unavailable"
    }

    public let code: String
    public let message: String
    /// The HTTP status ConsentIQ answered with; nil when nothing was sent or no answer came.
    public let statusCode: Int?
    /// The request field ConsentIQ named, when it named one.
    public let field: String?

    public init(code: String, message: String, statusCode: Int? = nil, field: String? = nil) {
        self.code = code
        self.message = message
        self.statusCode = statusCode
        self.field = field
    }

    public var errorDescription: String? { message }
}

/// A page consent ConsentIQ recorded.
public struct RecordedPageConsent: Sendable, Equatable {
    public let consentId: String
    public let proofHash: String
    /// The person refused: every item was recorded as not granted.
    public let refusal: Bool
    public let consents: [String: Bool]
}

/// Collects consent on a ConsentIQ consent page: a named person (email or phone) agreeing to the page's
/// items under its privacy notice. Load the page, draw it (or use `PageConsentForm`), then submit or refuse.
@MainActor
public final class PageConsent {
    public let token: String
    public let apiURL: URL
    /// Your server's signature for this person, sent with every submit unread.
    public var identityToken: String?

    private let apiClient: ConsentIQAPIClient
    private let logger: ConsentIQLogger
    private let captchaProviderFactory: CaptchaProviderFactory
    private lazy var captchaProvider: (any CaptchaTokenProviding)? = captchaProviderFactory(apiURL, token)
    private let now: () -> Date
    private let makeNonce: () -> String
    private let deviceLanguages: () -> [String]

    /// - Parameter propertyKey: the public key of the iOS property the page is delivered on. With it, each
    ///   submit carries this app's App Attest proof, registered once per install and shared with `ConsentIQ`
    ///   on that property. Without it no proof is sent and ConsentIQ holds the submit to the browser rule.
    public convenience init(
        token: String,
        apiURL: URL = ConsentIQAPIClient.defaultAPIURL,
        identityToken: String? = nil,
        debug: Bool = false,
        propertyKey: String? = nil
    ) {
        self.init(
            token: token,
            apiURL: apiURL,
            identityToken: identityToken,
            debug: debug,
            propertyKey: propertyKey,
            session: .shared,
            captchaProviderFactory: { makeDefaultPageCaptchaProvider(apiURL: $0, token: $1) }
        )
    }

    init(
        token: String,
        apiURL: URL,
        identityToken: String?,
        debug: Bool,
        propertyKey: String?,
        session: URLSession,
        captchaProviderFactory: @escaping CaptchaProviderFactory,
        appAttestorFactory: @escaping AppAttestorFactory = defaultAppAttestorFactory,
        now: @escaping () -> Date = { Date() },
        makeNonce: @escaping () -> String = { UUID().uuidString.lowercased() },
        deviceLanguages: @escaping () -> [String] = { Locale.preferredLanguages },
        logSink: ((String) -> Void)? = nil
    ) {
        self.token = token
        self.apiURL = apiURL
        self.identityToken = identityToken
        self.logger = ConsentIQLogger(debugEnabled: debug, sink: logSink)
        var apiClient = ConsentIQAPIClient(propertyKey: propertyKey ?? "", apiURL: apiURL, session: session, logger: logger)
        if let propertyKey, !propertyKey.isEmpty {
            apiClient.attestor = appAttestorFactory(apiClient)
        }
        self.apiClient = apiClient
        self.captchaProviderFactory = captchaProviderFactory
        self.now = now
        self.makeNonce = makeNonce
        self.deviceLanguages = deviceLanguages
    }

    /// The consent page in `language` (its base code: `hi-IN` asks for `hi`) when the page offers it.
    /// Without one it opens in the device's language when the page offers it and follows the browser
    /// language. Otherwise it opens in the page's default language.
    public func load(language: String? = nil) async throws -> ConsentPage {
        logger.debug("Loading consent page")
        let named = language.map(PropertyConfig.baseTag).flatMap { $0.isEmpty ? nil : $0 }
        let deviceLanguage = deviceLanguages().first.map(PropertyConfig.baseTag)
        let asked = named ?? deviceLanguage
        var response = try await fetchPage(language: asked)
        // The server answers in English for a language it does not offer, so the right one is known only after one answer.
        let wanted: String?
        if let named {
            wanted = response.lang == named ? named : response.defaultLanguage
        } else {
            wanted = Self.wantedLanguage(response, deviceLanguage: deviceLanguage)
        }
        if let wanted, response.lang != wanted {
            response = try await fetchPage(language: wanted)
        }
        let page = ConsentPage(response: response, token: token, apiURL: apiURL, requestedLanguage: asked)
        if page.requiresHostedPage {
            logger.debug("Consent page needs the hosted page: \(page.hostedPageReasons.map(\.rawValue).joined(separator: ", "))")
        }
        return page
    }

    private func fetchPage(language: String?) async throws -> ConsentPointResponse {
        let (data, status) = try await exchange { try await self.apiClient.consentPoint(token: self.token, language: language) }
        guard (200..<300).contains(status) else {
            throw Self.error(status: status, data: data)
        }
        guard let response = try? JSONDecoder().decode(ConsentPointResponse.self, from: data) else {
            throw PageConsentError(code: PageConsentError.Code.server, message: "Unreadable consent page", statusCode: status)
        }
        return response
    }

    nonisolated static func wantedLanguage(_ response: ConsentPointResponse, deviceLanguage: String?) -> String? {
        let followsDevice = response.branding?.presentation?.useBrowserLanguage != false
        if followsDevice, let deviceLanguage, response.languages.contains(where: { $0.code == deviceLanguage }) {
            return deviceLanguage
        }
        return response.defaultLanguage
    }

    /// ConsentIQ keeps a notice open time at most a day old, and allows this device's clock a minute ahead.
    nonisolated static let noticeOpenMaxAge: TimeInterval = 24 * 60 * 60
    nonisolated static let noticeOpenClockSkew: TimeInterval = 60

    /// The notice was opened recently enough for ConsentIQ to keep the time with the consent.
    nonisolated static func isNoticeOpenFresh(_ openedAt: Date?, now: Date) -> Bool {
        guard let openedAt else { return false }
        let age = now.timeIntervalSince(openedAt)
        return age >= -noticeOpenClockSkew && age <= noticeOpenMaxAge
    }

    /// Records the person's choices. Every item on the page is sent, missing ones as not granted, and
    /// required items must be granted. `noticeOpenedAt` is when they opened the privacy notice, if they did;
    /// a time more than a day old, or more than a minute ahead, counts as not opened.
    /// `phoneCountry` is the ISO2 country the person chose for a phone typed without `+`. Left out, the
    /// page's default country is sent, so show it to them; empty, none is sent.
    public func submit(
        page: ConsentPage,
        identifier: String,
        consents: [String: Bool],
        noticeOpenedAt: Date? = nil,
        phoneCountry: String? = nil
    ) async throws -> RecordedPageConsent {
        try Self.checkNativePage(page)
        let openedAt = Self.isNoticeOpenFresh(noticeOpenedAt, now: now()) ? noticeOpenedAt : nil
        if page.requireNoticeView && openedAt == nil {
            throw PageConsentError(
                code: PageConsentError.Code.noticeNotOpened,
                message: "This consent page requires the privacy notice to be opened within the last day",
                field: "noticeOpenedMsAgo"
            )
        }
        let values = Dictionary(page.items.map { ($0.id, consents[$0.id] ?? false) }, uniquingKeysWith: { first, _ in first })
        if page.items.contains(where: { $0.isRequired && values[$0.id] != true }) {
            throw PageConsentError(
                code: PageConsentError.Code.requiredConsentMissing,
                message: "Every required item must be granted",
                field: "consentItemConsents"
            )
        }
        let subject = try Self.subject(identifier, page: page, phoneCountry: phoneCountry)
        return try await record(page: page, subject: subject, consents: values, refusal: false, noticeOpenedAt: openedAt)
    }

    /// Records that the person refused every item. Only a page that records refusals accepts one.
    public func refuse(page: ConsentPage, identifier: String, phoneCountry: String? = nil) async throws -> RecordedPageConsent {
        try Self.checkNativePage(page)
        guard page.recordRefusals else {
            throw PageConsentError(
                code: PageConsentError.Code.refusalsNotRecorded,
                message: "This consent page does not record refusals",
                field: "refusal"
            )
        }
        let values = Dictionary(page.items.map { ($0.id, false) }, uniquingKeysWith: { first, _ in first })
        let subject = try Self.subject(identifier, page: page, phoneCountry: phoneCountry)
        return try await record(page: page, subject: subject, consents: values, refusal: true, noticeOpenedAt: nil)
    }

    private nonisolated static func checkNativePage(_ page: ConsentPage) throws {
        guard page.requiresHostedPage else { return }
        throw PageConsentError(
            code: PageConsentError.Code.hostedPageRequired,
            message: "This consent page must be completed on the hosted page: "
                + page.hostedPageReasons.map(\.rawValue).joined(separator: ", ")
        )
    }

    private nonisolated static func subject(_ identifier: String, page: ConsentPage, phoneCountry: String?) throws -> PageSubject {
        let country: String?
        if let phoneCountry {
            country = phoneCountry.isEmpty ? nil : phoneCountry
        } else {
            country = page.defaultCountry
        }
        guard let subject = PageSubject(identifier: identifier, page: page, phoneCountry: country) else {
            throw PageConsentError(
                code: PageConsentError.Code.invalidIdentifier,
                message: page.identifierType == .phone ? "Not a valid phone number" : "Not a valid email address",
                field: page.identifierType.rawValue
            )
        }
        return subject
    }

    private func record(
        page: ConsentPage,
        subject: PageSubject,
        consents: [String: Bool],
        refusal: Bool,
        noticeOpenedAt: Date?
    ) async throws -> RecordedPageConsent {
        // One nonce per decision, kept on its captcha retry so the server can tell it is the same one.
        let nonce = makeNonce()
        let context = ConsentSubmissionContext.current
        let signedToken = self.identityToken.flatMap { $0.isEmpty ? nil : $0 }
        // An identity token stands in for the captcha, so with one a captcha is solved only if asked for.
        let firstToken: String?
        if page.requireCaptcha && signedToken == nil {
            firstToken = try await solveCaptcha()
        } else {
            firstToken = nil
        }
        let result = try await postAnsweringChallenge(firstToken: firstToken) { captchaToken in
            PageConsentSubmission(
                token: page.token,
                email: subject.email,
                phone: subject.phone,
                phoneCountry: subject.phoneCountry,
                consentItemConsents: consents,
                refusal: refusal ? true : nil,
                mode: "api",
                lang: page.language,
                nonce: nonce,
                noticeOpenedMsAgo: noticeOpenedAt.map { self.millisecondsSince($0) },
                captchaToken: captchaToken,
                identityToken: signedToken,
                context: context
            )
        }
        logger.debug(refusal ? "Page refusal recorded" : "Page consent recorded")
        return RecordedPageConsent(consentId: result.consentId, proofHash: result.proofHash, refusal: refusal, consents: consents)
    }

    /// Posts once and, when asked for a captcha with none sent, solves one and posts once more.
    private func postAnsweringChallenge(
        firstToken: String?,
        body: (String?) -> PageConsentSubmission
    ) async throws -> ConsentSubmissionResult {
        do {
            return try await post(body(firstToken))
        } catch let error as PageConsentError where firstToken == nil && Self.asksForCaptcha(error) {
            logger.debug("Challenged; solving a captcha and sending once more")
            let token = try await solveCaptcha()
            return try await post(body(token))
        }
    }

    /// A 428, or a 400 `CAPTCHA_FAILED` from a page that turned Require CAPTCHA on after it was loaded.
    nonisolated static func asksForCaptcha(_ error: PageConsentError) -> Bool {
        error.statusCode == 428 || (error.statusCode == 400 && error.code == PageConsentError.Code.captchaFailed)
    }

    private func post(_ submission: PageConsentSubmission) async throws -> ConsentSubmissionResult {
        let payload: Data
        do {
            payload = try JSONEncoder().encode(submission)
        } catch {
            throw PageConsentError(code: PageConsentError.Code.server, message: "Could not encode the consent")
        }
        let (data, status) = try await exchange { try await self.apiClient.collect(payload) }
        guard (200..<300).contains(status) else {
            throw Self.error(status: status, data: data)
        }
        guard let result = try? JSONDecoder().decode(ConsentSubmissionResult.self, from: data),
              result.success, !result.consentId.isEmpty else {
            throw PageConsentError(code: PageConsentError.Code.server, message: "Unreadable answer", statusCode: status)
        }
        return result
    }

    private func solveCaptcha() async throws -> String {
        guard let provider = captchaProvider else {
            logger.warning(ConsentIQLogger.captchaFailedWarning)
            throw PageConsentError(code: PageConsentError.Code.captchaFailed, message: "No captcha can be shown on this platform")
        }
        do {
            return try await provider.token()
        } catch {
            logger.debug("Captcha token unavailable: \(error)")
            logger.warning(ConsentIQLogger.captchaFailedWarning)
            throw PageConsentError(code: PageConsentError.Code.captchaFailed, message: "The captcha was not solved")
        }
    }

    private func exchange(_ call: () async throws -> (data: Data, status: Int)) async throws -> (data: Data, status: Int) {
        do {
            return try await call()
        } catch {
            throw PageConsentError(code: PageConsentError.Code.network, message: error.localizedDescription)
        }
    }

    private func millisecondsSince(_ date: Date) -> Int {
        max(0, Int((now().timeIntervalSince(date) * 1000).rounded()))
    }

    nonisolated static func error(status: Int, data: Data) -> PageConsentError {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let errorCode = object?["errorCode"] as? String
        let field = object?["field"] as? String
        let serverMessage = object?["error"] as? String
        let message = serverMessage.flatMap { $0.isEmpty ? nil : $0 } ?? "HTTP \(status)"
        return PageConsentError(
            code: code(status: status, errorCode: errorCode, field: field),
            message: message,
            statusCode: status,
            field: field
        )
    }

    /// Section 6 of the native contract: decided on the status, `errorCode` and `field` only.
    nonisolated static func code(status: Int, errorCode: String?, field: String?) -> String {
        switch status {
        case 400:
            return badRequestCode(errorCode ?? "", field: field)
        case 403:
            return forbiddenCode(errorCode ?? "", field: field)
        case 404:
            return PageConsentError.Code.notFound
        case 428:
            return PageConsentError.Code.captchaFailed
        case 429:
            return PageConsentError.Code.rateLimited
        case 400..<500:
            return PageConsentError.Code.refused
        default:
            return PageConsentError.Code.server
        }
    }

    private nonisolated static func badRequestCode(_ errorCode: String, field: String?) -> String {
        let identifierField = field == "email" || field == "phone"
        switch errorCode {
        case "MISSING_REQUIRED_FIELD" where field == "consentItemConsents":
            return PageConsentError.Code.requiredConsentMissing
        case "MISSING_REQUIRED_FIELD" where identifierField, "INVALID_INPUT" where identifierField:
            return PageConsentError.Code.invalidIdentifier
        case "CAPTCHA_FAILED":
            return PageConsentError.Code.captchaFailed
        default:
            return PageConsentError.Code.refused
        }
    }

    private nonisolated static func forbiddenCode(_ errorCode: String, field: String?) -> String {
        switch errorCode {
        case "FORBIDDEN" where field == "mode":
            return PageConsentError.Code.deliveryDisabled
        case "FORBIDDEN" where field == "refusal":
            return PageConsentError.Code.refusalsNotRecorded
        case "IDENTITY_NOT_VERIFIED":
            return PageConsentError.Code.identityNotVerified
        default:
            return PageConsentError.Code.refused
        }
    }
}

/// The identifier as `/collect` takes it: an email, or a phone as typed with the chosen country when it
/// has no `+`.
struct PageSubject: Equatable {
    let email: String?
    let phone: String?
    let phoneCountry: String?

    init?(identifier: String, page: ConsentPage, phoneCountry: String?) {
        let value = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        switch page.identifierType {
        case .email:
            guard Self.isValidEmail(value) else { return nil }
            email = value
            phone = nil
            self.phoneCountry = nil
        case .phone:
            guard Self.isValidPhone(value) else { return nil }
            email = nil
            phone = value
            self.phoneCountry = value.hasPrefix("+") ? nil : phoneCountry
        }
    }

    static func isValidEmail(_ value: String) -> Bool {
        value.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil
    }

    // A loose check only: the server parses the number with the page's country and is the judge.
    static func isValidPhone(_ value: String) -> Bool {
        guard value.range(of: #"^\+?[\d\s().-]+$"#, options: .regularExpression) != nil else { return false }
        return (7...15).contains(value.filter(\.isNumber).count)
    }
}

struct PageConsentSubmission: Encodable {
    let token: String
    let email: String?
    let phone: String?
    let phoneCountry: String?
    let consentItemConsents: [String: Bool]
    let refusal: Bool?
    let mode: String
    let lang: String
    let nonce: String
    let noticeOpenedMsAgo: Int?
    let captchaToken: String?
    let identityToken: String?
    let context: ConsentSubmissionContext?
}
