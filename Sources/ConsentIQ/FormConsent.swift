import Foundation
import Combine

public struct FormConsentResult: Sendable {
    public let consentId: String
    public let proofHash: String
    public let consents: MarketingConsentState
}

@MainActor
public final class FormConsent: ObservableObject {
    public nonisolated static let defaultChannels = ["email", "sms", "whatsapp", "push"]

    @Published public private(set) var consents: MarketingConsentState
    @Published public private(set) var isSubmitting = false

    public var subjectId: String
    public var subjectType: SubjectType
    public var identityToken: String?
    /// The identifier `identityToken` was signed for. When the subject id is that identifier written
    /// differently (an email's case, a phone's spacing) the signed form is sent; any other subject goes
    /// unsigned, since the token cannot verify for it.
    public var identityFor: String?
    /// `.site` unless the form borrowed the subject id ConsentIQ generated.
    var subjectSource: SubjectSource? = .site
    public var onConsentSubmitted: ((FormConsentResult) -> Void)?
    public var onConsentChange: ((MarketingConsentState) -> Void)?

    private let channels: [String]
    private let apiClient: ConsentIQAPIClient
    private let logger: ConsentIQLogger
    private weak var consentIQ: ConsentIQ?
    private let captchaProviderFactory: CaptchaProviderFactory
    private lazy var captchaProvider: (any CaptchaTokenProviding)? = captchaProviderFactory(apiClient.apiURL, apiClient.propertyKey)
    private var propertyConfig: PropertyConfig?

    public convenience init(
        propertyKey: String,
        apiURL: URL = ConsentIQAPIClient.defaultAPIURL,
        subjectId: String,
        subjectType: SubjectType = .user,
        channels: [String] = FormConsent.defaultChannels,
        session: URLSession = .shared,
        debug: Bool = false,
        identityToken: String? = nil,
        identityFor: String? = nil,
        onConsentSubmitted: ((FormConsentResult) -> Void)? = nil,
        onConsentChange: ((MarketingConsentState) -> Void)? = nil
    ) {
        self.init(
            propertyKey: propertyKey,
            apiURL: apiURL,
            subjectId: subjectId,
            subjectType: subjectType,
            channels: channels,
            session: session,
            debug: debug,
            onConsentSubmitted: onConsentSubmitted,
            onConsentChange: onConsentChange,
            consentIQ: .shared,
            captchaProviderFactory: { makeDefaultCaptchaProvider(apiURL: $0, propertyKey: $1) }
        )
        self.identityToken = identityToken
        self.identityFor = identityFor
    }

    init(
        propertyKey: String,
        apiURL: URL,
        subjectId: String,
        subjectType: SubjectType,
        channels: [String],
        session: URLSession,
        debug: Bool,
        onConsentSubmitted: ((FormConsentResult) -> Void)?,
        onConsentChange: ((MarketingConsentState) -> Void)?,
        consentIQ: ConsentIQ?,
        captchaProviderFactory: @escaping CaptchaProviderFactory,
        appAttestorFactory: @escaping AppAttestorFactory = defaultAppAttestorFactory,
        logSink: ((String) -> Void)? = nil
    ) {
        self.subjectId = subjectId
        self.subjectType = subjectType
        self.channels = channels
        self.logger = ConsentIQLogger(debugEnabled: debug, sink: logSink)
        var apiClient = ConsentIQAPIClient(propertyKey: propertyKey, apiURL: apiURL, session: session, logger: logger)
        apiClient.attestor = appAttestorFactory(apiClient)
        self.apiClient = apiClient
        self.onConsentSubmitted = onConsentSubmitted
        self.onConsentChange = onConsentChange
        self.consentIQ = consentIQ
        self.captchaProviderFactory = captchaProviderFactory
        self.consents = Self.cleared(channels)
    }

    public convenience init(
        consentIQ: ConsentIQ,
        subjectId: String? = nil,
        subjectType: SubjectType = .user,
        channels: [String] = FormConsent.defaultChannels,
        identityToken: String? = nil,
        identityFor: String? = nil,
        onConsentSubmitted: ((FormConsentResult) -> Void)? = nil,
        onConsentChange: ((MarketingConsentState) -> Void)? = nil
    ) {
        let configuration = consentIQ.configuration
        self.init(
            propertyKey: configuration?.propertyKey ?? "",
            apiURL: configuration?.apiURL ?? ConsentIQAPIClient.defaultAPIURL,
            subjectId: subjectId ?? consentIQ.subjectId ?? "",
            subjectType: subjectType,
            channels: channels,
            session: .shared,
            debug: configuration?.debug ?? false,
            onConsentSubmitted: onConsentSubmitted,
            onConsentChange: onConsentChange,
            consentIQ: consentIQ,
            captchaProviderFactory: consentIQ.captchaProviderFactory,
            appAttestorFactory: consentIQ.appAttestorFactory
        )
        self.identityToken = identityToken
        self.identityFor = identityFor
        if subjectId == nil { self.subjectSource = consentIQ.subjectSource }
    }

    public func toggle(_ channel: String) {
        set(channel, !(consents[channel] ?? false))
    }

    public func set(_ channel: String, _ value: Bool) {
        consents[channel] = value
        onConsentChange?(consents)
    }

    @discardableResult
    public func submit() async -> FormConsentResult? {
        guard !subjectId.isEmpty else {
            logger.debug("Skipping form consent submit: no subject id")
            return nil
        }
        if let invalid = InvalidSubjectIdError.check(subjectId) {
            logger.error(invalid.description)
            return nil
        }
        isSubmitting = true
        defer { isSubmitting = false }
        let captchaToken: String?
        let proofFirst = await apiClient.sendsProofFirst(await resolvePropertyConfig())
        do {
            captchaToken = proofFirst ? nil : try await self.captchaToken()
        } catch {
            logger.debug("Captcha token unavailable: \(error)")
            logger.warning(ConsentIQLogger.captchaFailedWarning)
            return nil
        }
        // A token travels only with an id the app chose; a generated id is random, so it could never verify.
        let signed = subjectSource == .site
            ? signedSubject(identityToken: identityToken, identityFor: identityFor, identifier: subjectId)
            : (subjectId: subjectId, identityToken: nil)
        let deviceContext = ConsentSubmissionContext.current
        do {
            let response = try await submitAnsweringChallenge(firstToken: captchaToken, provider: { captchaProvider }) { token in
                try await apiClient.submitConsent(ConsentSubmission(
                    propertyKey: apiClient.propertyKey,
                    subjectId: signed.subjectId,
                    subjectType: subjectType,
                    marketingConsents: consents,
                    consentMethod: .form,
                    captchaToken: token,
                    identityToken: signed.identityToken,
                    subjectSource: subjectSource,
                    context: deviceContext
                ), proofFirst: proofFirst && token == nil)
            }
            let result = FormConsentResult(consentId: response.consentId, proofHash: response.proofHash, consents: consents)
            onConsentSubmitted?(result)
            return result
        } catch let error as CaptchaError {
            logger.debug("Captcha token unavailable: \(error)")
            logger.warning(ConsentIQLogger.captchaFailedWarning)
            return nil
        } catch {
            logger.error("Failed to submit form consent: \(error.localizedDescription)")
            return nil
        }
    }

    public func reset() {
        consents = Self.cleared(channels)
    }

    private func captchaToken() async throws -> String? {
        guard let captchaProvider, let config = await resolvePropertyConfig(), config.requiresCaptchaToken else { return nil }
        return try await captchaProvider.token()
    }

    private func resolvePropertyConfig() async -> PropertyConfig? {
        if let consentIQ, !consentIQ.isLoading, let config = consentIQ.config,
           consentIQ.configuration?.propertyKey == apiClient.propertyKey,
           consentIQ.configuration?.apiURL == apiClient.apiURL {
            return config
        }
        if let propertyConfig {
            return propertyConfig
        }
        do {
            let config = try await apiClient.getConfig()
            propertyConfig = config
            return config
        } catch {
            logger.debug("Config fetch failed: \(error.localizedDescription)")
            return nil
        }
    }

    private static func cleared(_ channels: [String]) -> MarketingConsentState {
        Dictionary(channels.map { ($0, false) }, uniquingKeysWith: { first, _ in first })
    }
}
