#if canImport(UIKit)
import SwiftUI
import UIKit

/// A ready-made consent page form built on `PageConsent`. It loads the page and draws it natively, or
/// sends the person to the hosted page when the page needs something this form does not draw.
public struct PageConsentForm: View {
    @StateObject private var model: PageConsentFormModel
    @Environment(\.openURL) private var openURL
    @State private var showNoticeCode = false
    private let language: String?

    /// - Parameters:
    ///   - identifier: the person's email or phone, when the app already knows it; they can change it.
    ///   - propertyKey: the iOS property the page is delivered on, so submits carry this app's App Attest proof.
    ///   - onHostedPage: called when the page must be completed on the hosted page. Without it the form
    ///     opens the hosted page in the browser itself.
    public init(
        token: String,
        apiURL: URL = ConsentIQAPIClient.defaultAPIURL,
        language: String? = nil,
        identifier: String = "",
        identityToken: String? = nil,
        propertyKey: String? = nil,
        debug: Bool = false,
        onRecorded: ((RecordedPageConsent) -> Void)? = nil,
        onError: ((PageConsentError) -> Void)? = nil,
        onHostedPage: ((URL, [HostedPageReason]) -> Void)? = nil
    ) {
        self.language = language
        _model = StateObject(wrappedValue: PageConsentFormModel(
            identifier: identifier,
            makeConsent: {
                PageConsent(token: token, apiURL: apiURL, identityToken: identityToken, debug: debug, propertyKey: propertyKey)
            },
            onRecorded: onRecorded,
            onError: onError,
            onHostedPage: onHostedPage
        ))
    }

    public var body: some View {
        Group {
            switch model.phase {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let error):
                failed(error)
            case .hosted(let page):
                hosted(page)
            case .form(let page):
                form(page)
            case .recorded(let page, let recorded):
                recordedView(page, recorded)
            }
        }
        .task {
            await model.start(language: language)
        }
    }

    // MARK: Form

    private func form(_ page: ConsentPage) -> some View {
        let labels = page.labels
        let primary = Color.consentPrimary(page.brandColor)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(page, primary: primary)

                if let intro = page.intro, !intro.isEmpty {
                    Text(intro)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                itemList(page, primary: primary)

                if let statement = page.statement, !statement.isEmpty {
                    Text(statement)
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                noticeLink(page, primary: primary)
                identifierField(page)

                if let errorText = model.errorText {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack(spacing: 8) {
                    Button {
                        Task { await model.submit() }
                    } label: {
                        Text(model.isSubmitting ? labels.recording : labels.accept).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(FilledButtonStyle(color: primary, cornerRadius: 12))
                    .disabled(!model.canSubmit(page))
                    .opacity(model.canSubmit(page) ? 1 : 0.5)

                    if page.recordRefusals {
                        Button {
                            Task { await model.reject() }
                        } label: {
                            Text(labels.reject).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(OutlinedButtonStyle(color: primary, cornerRadius: 12))
                        .disabled(model.isSubmitting)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 32)
        }
        .environment(\.layoutDirection, page.isRTL ? .rightToLeft : .leftToRight)
    }

    private func header(_ page: ConsentPage, primary: Color) -> some View {
        HStack(alignment: .center, spacing: 12) {
            if let logoURL = page.logoURL {
                AsyncImage(url: logoURL) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    Color.clear
                }
                .frame(width: 40, height: 40)
            }
            VStack(alignment: .leading, spacing: 2) {
                if let companyName = page.companyName {
                    Text(companyName).font(.title3.weight(.bold))
                }
                if let subtitle = page.subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            languageMenu(page, primary: primary)
        }
    }

    @ViewBuilder
    private func languageMenu(_ page: ConsentPage, primary: Color) -> some View {
        if page.showsLanguageSwitcher, page.languages.count > 1 {
            let current = page.languages.first { $0.code == page.language }
            Menu {
                ForEach(page.languages, id: \.code) { option in
                    Button(option.nativeName) {
                        Task { await model.load(language: option.code) }
                    }
                }
            } label: {
                Label(current?.nativeName ?? page.language, systemImage: "globe")
                    .font(.subheadline)
            }
            .tint(primary)
            .disabled(model.isSubmitting)
        }
    }

    private func itemList(_ page: ConsentPage, primary: Color) -> some View {
        let labels = page.labels
        return VStack(spacing: 0) {
            ForEach(page.items) { item in
                Toggle(isOn: Binding(get: { model.isOn(item) }, set: { model.set(item, $0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.label)
                                .font(.subheadline.weight(.medium))
                            if item.isRequired {
                                Text(labels.tagRequired)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(primary)
                            }
                        }
                        if let description = item.description, !description.isEmpty {
                            Text(description)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if !item.dataItems.isEmpty {
                            Text(verbatim: "\(labels.dataItems): \(item.dataItems.joined(separator: ", "))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .tint(primary)
                .disabled(item.isRequired || model.isSubmitting)
                .padding(.vertical, 12)
                Divider()
            }
        }
    }

    @ViewBuilder
    private func noticeLink(_ page: ConsentPage, primary: Color) -> some View {
        if let url = page.noticeURL {
            #if os(tvOS)
            // tvOS opens no browser, so the notice is offered as a code to scan with a phone.
            Button(page.labels.viewNotice) {
                model.noticeOpened()
                withAnimation { showNoticeCode.toggle() }
            }
            .tint(primary)
            if showNoticeCode {
                LinkCodeView(url: url, caption: nil)
            }
            #else
            Button(page.labels.viewNotice) {
                openLink(url) { model.noticeOpened() }
            }
            .font(.subheadline.weight(.medium))
            .tint(primary)
            if model.unopenedURL == url {
                LinkCodeView(url: url, caption: nil)
            }
            #endif
        }
        if model.noticeBlocksSubmit(page) {
            Text(page.labels.errOpenNotice)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func identifierField(_ page: ConsentPage) -> some View {
        let labels = page.labels
        let isPhone = page.identifierType == .phone
        return VStack(alignment: .leading, spacing: 6) {
            Text(isPhone ? labels.phone : labels.email)
                .font(.subheadline.weight(.medium))
            TextField(isPhone ? labels.phonePlaceholder : labels.emailPlaceholder, text: $model.identifier)
                .keyboardType(isPhone ? UIKeyboardType.phonePad : UIKeyboardType.emailAddress)
                .textContentType(isPhone ? UITextContentType.telephoneNumber : UITextContentType.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(model.isSubmitting)
                #if !os(tvOS)
                .textFieldStyle(.roundedBorder)
                #endif
        }
    }

    // MARK: Other phases

    private func hosted(_ page: ConsentPage) -> some View {
        let primary = Color.consentPrimary(page.brandColor)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(page, primary: primary)
                if let intro = page.intro, !intro.isEmpty {
                    Text(intro)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                #if os(tvOS)
                LinkCodeView(url: page.hostedPageURL, caption: page.labels.qrScanBody)
                #else
                Button {
                    openLink(page.hostedPageURL)
                } label: {
                    Text(page.labels.openToContinue).frame(maxWidth: .infinity)
                }
                .buttonStyle(FilledButtonStyle(color: primary, cornerRadius: 12))
                if model.unopenedURL == page.hostedPageURL {
                    LinkCodeView(url: page.hostedPageURL, caption: page.labels.qrScanBody)
                }
                #endif
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 32)
        }
        .environment(\.layoutDirection, page.isRTL ? .rightToLeft : .leftToRight)
        .onAppear {
            #if !os(tvOS)
            if model.claimHostedPageOpening() {
                openLink(page.hostedPageURL)
            }
            #endif
        }
    }

    // Counts as opened only once the system took the link; with no browser the link is shown instead.
    private func openLink(_ url: URL, onOpened: @escaping () -> Void = {}) {
        openURL(url) { accepted in
            if accepted {
                onOpened()
            } else {
                model.browserUnavailable(url)
            }
        }
    }

    private func recordedView(_ page: ConsentPage, _ recorded: RecordedPageConsent) -> some View {
        let labels = page.labels
        let primary = Color.consentPrimary(page.brandColor)
        return VStack(spacing: 12) {
            Image(systemName: recorded.refusal ? "xmark.circle" : "checkmark.circle.fill")
                .font(.largeTitle)
                .foregroundStyle(primary)
            Text(recorded.refusal ? labels.refusedTitle : labels.thankYou)
                .font(.title3.weight(.bold))
                .multilineTextAlignment(.center)
            Text(recorded.refusal ? labels.refusedBody : labels.recordedBody)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.layoutDirection, page.isRTL ? .rightToLeft : .leftToRight)
    }

    private func failed(_ error: PageConsentError) -> some View {
        let labels = PageConsentLabels(values: [:])
        return VStack(spacing: 16) {
            Text(error.code == PageConsentError.Code.network ? labels.errNetwork : Self.loadFailedText)
                .font(.subheadline)
                .multilineTextAlignment(.center)
            Button {
                Task { await model.retry() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .accessibilityLabel(Text("Retry"))
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // No page means no translated labels yet, so this one message is English.
    static let loadFailedText = "This consent page could not be loaded."
}

/// The consent page form for UIKit: present it like `ConsentSheetViewController`.
@MainActor
public final class PageConsentViewController: UIHostingController<PageConsentForm> {
    public init(
        token: String,
        apiURL: URL = ConsentIQAPIClient.defaultAPIURL,
        language: String? = nil,
        identifier: String = "",
        identityToken: String? = nil,
        propertyKey: String? = nil,
        debug: Bool = false,
        onRecorded: ((RecordedPageConsent) -> Void)? = nil,
        onError: ((PageConsentError) -> Void)? = nil,
        onHostedPage: ((URL, [HostedPageReason]) -> Void)? = nil
    ) {
        super.init(rootView: PageConsentForm(
            token: token,
            apiURL: apiURL,
            language: language,
            identifier: identifier,
            identityToken: identityToken,
            propertyKey: propertyKey,
            debug: debug,
            onRecorded: onRecorded,
            onError: onError,
            onHostedPage: onHostedPage
        ))
        #if os(tvOS)
        modalPresentationStyle = .fullScreen
        #else
        modalPresentationStyle = .pageSheet
        if let sheet = sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        #endif
    }

    @available(*, unavailable)
    required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("PageConsentViewController does not support storyboards")
    }
}
#endif
