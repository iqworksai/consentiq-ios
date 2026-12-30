import Foundation
import Combine

/// What makes a form a different one: any change starts it over with a fresh model.
struct PageConsentFormSettings: Hashable {
    let token: String
    let apiURL: URL
    let identifier: String
    let identityToken: String?
    let propertyKey: String?
    let debug: Bool
}

/// A country the person can pick for a phone number typed without `+`.
struct PhoneCountry: Hashable, Sendable {
    let code: String
    let name: String
}

struct PageConsentFormCallbacks {
    var onRecorded: ((RecordedPageConsent) -> Void)?
    var onError: ((PageConsentError) -> Void)?
    var onHostedPage: ((URL, [HostedPageReason]) -> Void)?
}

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
    @Published private(set) var isLoading = false
    @Published private(set) var errorText: String?
    /// A link the system could not open, shown for the person to copy or scan instead.
    @Published private(set) var unopenedURL: URL?
    /// The ISO2 country for a phone typed without `+`; it starts at the page's default and the person sees it.
    @Published var phoneCountry = ""

    var onRecorded: ((RecordedPageConsent) -> Void)?
    var onError: ((PageConsentError) -> Void)?
    var onHostedPage: ((URL, [HostedPageReason]) -> Void)?

    private let makeConsent: @MainActor () -> PageConsent
    private let now: () -> Date
    private var consent: PageConsent?
    private var started = false
    private var language: String?
    private var requestedLanguage: String?
    private var loadCount = 0
    private var countrySeeded = false
    private let identifierPassed: Bool
    private let hasIdentityToken: Bool

    init(
        identifier: String,
        hasIdentityToken: Bool = false,
        makeConsent: @escaping @MainActor () -> PageConsent,
        now: @escaping () -> Date = { Date() },
        onRecorded: ((RecordedPageConsent) -> Void)? = nil,
        onError: ((PageConsentError) -> Void)? = nil,
        onHostedPage: ((URL, [HostedPageReason]) -> Void)? = nil
    ) {
        self.identifier = identifier
        identifierPassed = !identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        self.hasIdentityToken = hasIdentityToken
        self.makeConsent = makeConsent
        self.now = now
        self.onRecorded = onRecorded
        self.onError = onError
        self.onHostedPage = onHostedPage
    }

    convenience init(
        settings: PageConsentFormSettings,
        callbacks: PageConsentFormCallbacks,
        makeConsent: @escaping @MainActor (PageConsentFormSettings) -> PageConsent = {
            PageConsent(
                token: $0.token,
                apiURL: $0.apiURL,
                identityToken: $0.identityToken,
                debug: $0.debug,
                propertyKey: $0.propertyKey
            )
        }
    ) {
        self.init(
            identifier: settings.identifier,
            hasIdentityToken: !(settings.identityToken ?? "").isEmpty,
            makeConsent: { makeConsent(settings) },
            onRecorded: callbacks.onRecorded,
            onError: callbacks.onError,
            onHostedPage: callbacks.onHostedPage
        )
    }

    /// The view's latest callbacks, taken before each action so a closure the app replaced is never called.
    func refreshCallbacks(_ callbacks: PageConsentFormCallbacks) {
        onRecorded = callbacks.onRecorded
        onError = callbacks.onError
        onHostedPage = callbacks.onHostedPage
    }

    var isRecorded: Bool {
        if case .recorded = phase { return true }
        return false
    }

    /// tvOS opens no notice and draws no captcha, so a page that needs either is completed on a phone
    /// through the hosted page's code. An identity token stands in for the captcha.
    static func drawsNatively(_ page: ConsentPage, onTV: Bool, hasIdentityToken: Bool) -> Bool {
        guard onTV else { return true }
        let needsCaptcha = page.requireCaptcha && !hasIdentityToken
        return !page.requireNoticeView && !needsCaptcha
    }

    func drawsOnThisDevice(_ page: ConsentPage) -> Bool {
        #if os(tvOS)
        return Self.drawsNatively(page, onTV: true, hasIdentityToken: hasIdentityToken)
        #else
        return Self.drawsNatively(page, onTV: false, hasIdentityToken: hasIdentityToken)
        #endif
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

    // Affirmative consent: nothing starts granted, required items included.
    func isOn(_ item: PageConsentItem) -> Bool {
        choices[item.id] == true
    }

    func set(_ item: PageConsentItem, _ value: Bool) {
        guard !isSubmitting else { return }
        choices[item.id] = value
    }

    /// A field the app filled in may be locked or hidden, as the page asks; one it did not fill is editable.
    func identifierField(_ page: ConsentPage) -> PageIdentifierFieldMode {
        identifierPassed ? page.identifierFieldMode : .editable
    }

    @available(iOS 16, tvOS 16, macOS 13, *)
    static func phoneCountries(locale: Locale) -> [PhoneCountry] {
        Locale.Region.isoRegions
            .map(\.identifier)
            .filter { $0.count == 2 && $0.allSatisfy(\.isLetter) }
            .map { code in
                let name = locale.localizedString(forRegionCode: code) ?? code
                return PhoneCountry(code: code, name: "\(name) (\(code))")
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The notice must be opened first and has not been within the last day; a page that requires it but
    /// links none can only be refused.
    func noticeBlocksSubmit(_ page: ConsentPage) -> Bool {
        page.requireNoticeView && !PageConsent.isNoticeOpenFresh(noticeOpenedAt, now: now())
    }

    func canSubmit(_ page: ConsentPage) -> Bool {
        !isSubmitting && !isLoading && !noticeBlocksSubmit(page)
    }

    func noticeOpened() {
        noticeOpenedAt = now()
        unopenedURL = nil
    }

    /// No browser opened `url`, so nothing counts as opened and the link is shown instead.
    func browserUnavailable(_ url: URL) {
        unopenedURL = url
        onError?(PageConsentError(code: PageConsentError.Code.browserUnavailable, message: "No app could open the link"))
    }

    @MainActor
    func start(language: String?) async {
        guard !started || language != requestedLanguage else { return }
        started = true
        requestedLanguage = language
        await load(language: language)
    }

    @MainActor
    func retry() async {
        await load(language: language)
    }

    @MainActor
    func load(language: String?) async {
        guard !isRecorded else { return }
        loadCount += 1
        let ticket = loadCount
        self.language = language
        let current = self.consent ?? makeConsent()
        self.consent = current
        if page == nil { phase = .loading }
        errorText = nil
        isLoading = true
        defer {
            if ticket == loadCount { isLoading = false }
        }
        do {
            let page = try await current.load(language: language)
            // A newer load, or a consent recorded meanwhile, wins over this answer.
            guard ticket == loadCount, !isRecorded else { return }
            applyLoaded(page)
        } catch {
            guard ticket == loadCount, !isRecorded else { return }
            applyLoadFailure(error)
        }
    }

    @MainActor
    private func applyLoaded(_ loaded: ConsentPage) {
        var next: [String: Bool] = [:]
        for item in loaded.items {
            next[item.id] = choices[item.id] == true
        }
        choices = next
        // Seeded once: an empty country after that is the person's choice of none, kept across languages.
        if !countrySeeded {
            countrySeeded = true
            if phoneCountry.isEmpty, let country = loaded.defaultCountry {
                phoneCountry = country.uppercased()
            }
        }
        if loaded.requiresHostedPage {
            phase = .hosted(loaded)
            onHostedPage?(loaded.hostedPageURL, loaded.hostedPageReasons)
        } else {
            phase = .form(loaded)
        }
    }

    @MainActor
    private func applyLoadFailure(_ error: Error) {
        let failure = Self.pageConsentError(error)
        if case .loading = phase {
            phase = .failed(failure)
        } else if let page {
            errorText = Self.message(for: failure, labels: page.labels, identifierType: page.identifierType)
        }
        onError?(failure)
    }

    @MainActor
    func submit() async {
        guard case .form(let page) = phase, let consent, !isSubmitting, !isLoading else { return }
        guard !noticeBlocksSubmit(page) else {
            // A time too old to keep is dropped, so Accept stays off until the notice is opened again.
            noticeOpenedAt = nil
            errorText = page.labels.errOpenNotice
            return
        }
        guard !page.items.contains(where: { $0.isRequired && choices[$0.id] != true }) else {
            errorText = page.labels.errTickRequired
            return
        }
        isSubmitting = true
        errorText = nil
        defer { isSubmitting = false }
        do {
            let recorded = try await consent.submit(
                page: page,
                identifier: identifier,
                consents: choices,
                noticeOpenedAt: noticeOpenedAt,
                phoneCountry: chosenCountry(page)
            )
            phase = .recorded(page, recorded)
            onRecorded?(recorded)
        } catch {
            fail(error, page: page)
        }
    }

    @MainActor
    func reject() async {
        guard case .form(let page) = phase, page.recordRefusals, let consent, !isSubmitting, !isLoading else { return }
        isSubmitting = true
        errorText = nil
        defer { isSubmitting = false }
        do {
            let recorded = try await consent.refuse(page: page, identifier: identifier, phoneCountry: chosenCountry(page))
            phase = .recorded(page, recorded)
            onRecorded?(recorded)
        } catch {
            fail(error, page: page)
        }
    }

    /// Empty sends no country: the person picked none, or the field is hidden so nobody could see one.
    func chosenCountry(_ page: ConsentPage) -> String {
        identifierField(page) == .hidden ? "" : phoneCountry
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
