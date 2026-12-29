import Foundation
import Combine

/// The state behind `PageConsentForm`. It makes its `PageConsent` on first load, so the form's view
/// can create it from any context.
final class PageConsentFormModel: ObservableObject {
    enum Phase {
        case loading
        case failed(PageConsentError)
        case hosted(ConsentPage)
        case form(ConsentPage)
        case recorded(ConsentPage, RecordedPageConsent)
    }

    @Published private(set) var phase: Phase = .loading
    @Published var identifier: String
    @Published private(set) var choices: [String: Bool] = [:]
    @Published private(set) var noticeOpenedAt: Date?
    @Published private(set) var isSubmitting = false
    @Published private(set) var errorText: String?
    /// A link the system could not open, shown for the person to copy or scan instead.
    @Published private(set) var unopenedURL: URL?

    var onRecorded: ((RecordedPageConsent) -> Void)?
    var onError: ((PageConsentError) -> Void)?
    var onHostedPage: ((URL, [HostedPageReason]) -> Void)?

    private let makeConsent: @MainActor () -> PageConsent
    private let now: () -> Date
    private var consent: PageConsent?
    private var started = false
    private var language: String?

    init(
        identifier: String,
        makeConsent: @escaping @MainActor () -> PageConsent,
        now: @escaping () -> Date = { Date() },
        onRecorded: ((RecordedPageConsent) -> Void)? = nil,
        onError: ((PageConsentError) -> Void)? = nil,
        onHostedPage: ((URL, [HostedPageReason]) -> Void)? = nil
    ) {
        self.identifier = identifier
        self.makeConsent = makeConsent
        self.now = now
        self.onRecorded = onRecorded
        self.onError = onError
        self.onHostedPage = onHostedPage
    }

    var page: ConsentPage? {
        switch phase {
        case .hosted(let page), .form(let page), .recorded(let page, _): return page
        case .loading, .failed: return nil
        }
    }

    private var openedHostedPage = false

    /// True once, when the form should open the hosted page itself: the app did not take it over through
    /// `onHostedPage`.
    func claimHostedPageOpening() -> Bool {
        guard onHostedPage == nil, !openedHostedPage else { return false }
        openedHostedPage = true
        return true
    }

    func isOn(_ item: PageConsentItem) -> Bool {
        item.isRequired || choices[item.id] == true
    }

    func set(_ item: PageConsentItem, _ value: Bool) {
        guard !item.isRequired, !isSubmitting else { return }
        choices[item.id] = value
    }

    /// The notice must be opened first and has not been; a page that requires it but links none can only be refused.
    func noticeBlocksSubmit(_ page: ConsentPage) -> Bool {
        page.requireNoticeView && noticeOpenedAt == nil
    }

    func canSubmit(_ page: ConsentPage) -> Bool {
        !isSubmitting && !noticeBlocksSubmit(page)
    }

    func noticeOpened() {
        if noticeOpenedAt == nil {
            noticeOpenedAt = now()
        }
        unopenedURL = nil
    }

    /// No browser opened `url`, so nothing counts as opened and the link is shown instead.
    func browserUnavailable(_ url: URL) {
        unopenedURL = url
        onError?(PageConsentError(code: PageConsentError.Code.browserUnavailable, message: "No app could open the link"))
    }

    @MainActor
    func start(language: String?) async {
        guard !started else { return }
        started = true
        await load(language: language)
    }

    @MainActor
    func retry() async {
        await load(language: language)
    }

    @MainActor
    func load(language: String?) async {
        self.language = language
        let current = self.consent ?? makeConsent()
        self.consent = current
        if page == nil { phase = .loading }
        errorText = nil
        do {
            let page = try await current.load(language: language)
            var next: [String: Bool] = [:]
            for item in page.items {
                next[item.id] = item.isRequired || choices[item.id] == true
            }
            choices = next
            if page.requiresHostedPage {
                phase = .hosted(page)
                onHostedPage?(page.hostedPageURL, page.hostedPageReasons)
            } else {
                phase = .form(page)
            }
        } catch {
            let failure = Self.pageConsentError(error)
            if case .loading = phase {
                phase = .failed(failure)
            } else if let page {
                errorText = Self.message(for: failure, labels: page.labels, identifierType: page.identifierType)
            }
            onError?(failure)
        }
    }

    @MainActor
    func submit() async {
        guard case .form(let page) = phase, let consent, !isSubmitting else { return }
        guard !noticeBlocksSubmit(page) else {
            errorText = page.labels.errOpenNotice
            return
        }
        isSubmitting = true
        errorText = nil
        defer { isSubmitting = false }
        do {
            let recorded = try await consent.submit(page: page, identifier: identifier, consents: choices, noticeOpenedAt: noticeOpenedAt)
            phase = .recorded(page, recorded)
            onRecorded?(recorded)
        } catch {
            fail(error, page: page)
        }
    }

    @MainActor
    func reject() async {
        guard case .form(let page) = phase, page.recordRefusals, let consent, !isSubmitting else { return }
        isSubmitting = true
        errorText = nil
        defer { isSubmitting = false }
        do {
            let recorded = try await consent.refuse(page: page, identifier: identifier)
            phase = .recorded(page, recorded)
            onRecorded?(recorded)
        } catch {
            fail(error, page: page)
        }
    }

    private func fail(_ error: Error, page: ConsentPage) {
        let failure = Self.pageConsentError(error)
        errorText = Self.message(for: failure, labels: page.labels, identifierType: page.identifierType)
        onError?(failure)
    }

    static func pageConsentError(_ error: Error) -> PageConsentError {
        error as? PageConsentError ?? PageConsentError(code: PageConsentError.Code.network, message: error.localizedDescription)
    }

    /// The page's own wording for a failure; the server's text is never shown.
    static func message(for error: PageConsentError, labels: PageConsentLabels, identifierType: PageIdentifierType) -> String {
        switch error.code {
        case PageConsentError.Code.invalidIdentifier:
            return identifierType == .phone ? labels.errInvalidPhone : labels.errInvalidEmail
        case PageConsentError.Code.requiredConsentMissing:
            return labels.errTickRequired
        case PageConsentError.Code.captchaFailed:
            return labels.errCaptcha
        case PageConsentError.Code.network:
            return labels.errNetwork
        case PageConsentError.Code.noticeNotOpened:
            return labels.errOpenNotice
        default:
            return labels.errRecordFailed
        }
    }
}
