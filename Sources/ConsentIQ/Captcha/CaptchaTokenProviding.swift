import Foundation

@MainActor
protocol CaptchaTokenProviding {
    func token() async throws -> String
}

/// Builds the captcha provider for an API URL and property key; the key binds each token to the property.
typealias CaptchaProviderFactory = @MainActor @Sendable (URL, String) -> (any CaptchaTokenProviding)?

enum CaptchaError: Error, CustomStringConvertible {
    case timedOut
    case pageLoadFailed
    case challengeFailed(code: String?)
    case cancelled

    var description: String {
        switch self {
        case .timedOut: return "timed out"
        case .pageLoadFailed: return "page load failed"
        case .challengeFailed(let code): return "challenge failed (\(code ?? "no code"))"
        case .cancelled: return "cancelled"
        }
    }
}

@MainActor
func makeDefaultCaptchaProvider(apiURL: URL, propertyKey: String) -> (any CaptchaTokenProviding)? {
    #if canImport(UIKit) && canImport(WebKit)
    return WebViewCaptchaProvider.shared(apiURL: apiURL, propertyKey: propertyKey)
    #else
    return nil
    #endif
}

/// The captcha for a consent page, loaded with the page's token in place of a property key.
@MainActor
func makeDefaultPageCaptchaProvider(apiURL: URL, token: String) -> (any CaptchaTokenProviding)? {
    #if canImport(UIKit) && canImport(WebKit)
    return WebViewCaptchaProvider.shared(apiURL: apiURL, consentToken: token)
    #else
    return nil
    #endif
}

extension PropertyConfig {
    var requiresCaptchaToken: Bool {
        requireCaptcha && turnstileSiteKey != nil
    }
}

extension ConsentIQAPIError {
    /// The server asks for a captcha when a request looks automated, whatever the property's setting.
    var isCaptchaRequired: Bool {
        statusCode == 428 && (message == "captcha_required" || errorCode == "CAPTCHA_REQUIRED")
    }

    /// Refused for want of a captcha: challenged as automated, or sent without one where the property
    /// requires it.
    var isCaptchaRefusal: Bool {
        isCaptchaRequired || (statusCode == 400 && errorCode == "CAPTCHA_FAILED")
    }
}

/// Sends a submission and, when the server answers 428 captcha_required, solves one challenge and
/// sends it once more. A first send that carried no token, as an attested one does, is also answered
/// after a 400 CAPTCHA_FAILED. A captcha that fails or is cancelled throws `CaptchaError`; nothing
/// is resent. Without a provider (tvOS shows no captcha) the refusal is thrown as it came.
@MainActor
func submitAnsweringChallenge(
    firstToken: String?,
    provider: () -> (any CaptchaTokenProviding)?,
    send: (String?) async throws -> ConsentSubmissionResult
) async throws -> ConsentSubmissionResult {
    do {
        return try await send(firstToken)
    } catch let error as ConsentIQAPIError where error.isCaptchaRequired || (firstToken == nil && error.isCaptchaRefusal) {
        guard let provider = provider() else { throw error }
        let token = try await provider.token()
        return try await send(token)
    }
}
