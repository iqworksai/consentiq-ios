# ConsentIQ iOS SDK

The native iOS SDK for [ConsentIQ](https://consent.iqworks.ai), IQWorks' consent management
platform. It fetches your property's configuration, shows a consent sheet on first launch,
records the visitor's choices against a pseudonymous subject id, and lets your app gate features
on consent. SwiftUI and UIKit are both supported, on iPhone, iPad and [Apple TV](#apple-tv).

Requires iOS 16.0 or later (tvOS 17.0 or later on Apple TV) and Swift 5.9 or later.

## Install

### Swift Package Manager

In Xcode choose File > Add Package Dependencies, enter
`https://github.com/iqworksai/consentiq-ios`, and pick "Up to Next Major Version" from `1.3.0`.
Add the `ConsentIQ` library to your app target.

Or in `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/iqworksai/consentiq-ios", from: "1.3.0"),
],
targets: [
    .target(name: "YourApp", dependencies: [
        .product(name: "ConsentIQ", package: "consentiq-ios"),
    ]),
]
```

A `ConsentIQ.podspec` is included for teams that vendor pods from git:

```ruby
pod 'ConsentIQ', :git => 'https://github.com/iqworksai/consentiq-ios.git', :tag => 'v1.3.0'
```

## Quick start (SwiftUI)

Configure once at launch and attach the sheet to your root view. The sheet presents itself when
the visitor has not answered yet.

```swift
import SwiftUI
import ConsentIQ

@main
struct MyApp: App {
    init() {
        ConsentIQ.shared.configure(ConsentIQConfig(propertyKey: "YOUR_IOS_PROPERTY_KEY"))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .consentSheet()
        }
    }
}
```

Gate a feature on a category, or observe the state directly:

```swift
struct ContentView: View {
    @ObservedObject private var consentIQ = ConsentIQ.shared

    var body: some View {
        VStack {
            ConsentGate(category: "analytics") {
                AnalyticsBanner()
            }
            Button("Cookie preferences") { consentIQ.showSheet() }
        }
        .onChange(of: consentIQ.consent) { consent in
            if consent["analytics"] == true { Analytics.start() }
        }
    }
}
```

## Quick start (UIKit)

Configure in your app delegate, then present the sheet from any view controller once the
configuration has loaded. `presentSheet(from:)` marks the sheet visible and fires `onOpen` if it
was not already showing.

```swift
import UIKit
import Combine
import ConsentIQ

final class HomeViewController: UIViewController {
    private var cancellables = Set<AnyCancellable>()

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        ConsentIQ.shared.$isSheetVisible
            .removeDuplicates()
            .sink { [weak self] visible in
                guard let self, visible, presentedViewController == nil else { return }
                ConsentIQ.shared.presentSheet(from: self)
            }
            .store(in: &cancellables)
    }

    @objc private func preferencesTapped() {
        ConsentIQ.shared.presentSheet(from: self)
    }
}
```

```swift
func application(_ application: UIApplication,
                 didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    ConsentIQ.shared.configure(ConsentIQConfig(propertyKey: "YOUR_IOS_PROPERTY_KEY"))
    return true
}
```

The sheet dismisses itself after Accept all, Reject all or Save, and a swipe-down reports through
`onClose`.

## One property per platform

A ConsentIQ property is one app platform. Create an iOS property in the dashboard and use its key
in this SDK. If the same product also ships on Android, create an Android property and use its key
with the Android SDK; the two keys are never shared. An app that holds both keys picks by operating
system at runtime, so the iOS key belongs in your iOS target only. iPadOS and Mac Catalyst builds
of the same app use the iOS key.

## API summary

`ConsentIQConfig`

| Field | Default | Meaning |
| --- | --- | --- |
| `propertyKey` | required | The property's public key from the dashboard |
| `apiURL` | `https://consent.iqworks.ai` | ConsentIQ base URL |
| `subjectId` | `nil` | Supply your own id instead of a generated one. It must be random and unguessable, never an account number, email address or phone number: the consent lookup needs only the property key, which ships in your app. It may not contain `:`; such an id is refused with `InvalidSubjectIdError` through `onError`. The SDK marks your id as yours (`subjectSource: "site"`), so ConsentIQ keeps it apart from generated ids. Its stored consent is restored only with `identityToken`; without one the SDK relies on the copy on the device |
| `autoGenerateSubjectId` | `true` | Generate and persist a UUID when `subjectId` is nil |
| `language` | `nil` | Override the property's default language, for example `"ar-EG"` |
| `autoShow` | `true` | Show the sheet on launch when no consent exists |
| `debug` | `false` | Verbose logging under subsystem `ai.iqworks.consentiq`. Turn it on in debug builds only |
| `identityToken` | `nil` | Your server's signature for this person, sent with every submission for the `subjectId` you supply (never with a generated id, which it cannot match). ConsentIQ verifies it and marks the record verified by your organization. Sign on your server, never in the app |
| `onError` | `nil` | Called when the SDK recovers from a failure: a TCF screen that could not load or answer, a decision ConsentIQ refused for good (`400`, `403`, `404`, `409`, `422`, or any failure on a property that requires a captcha on every submit), a restore refused with `403`, or a property config that could not be fetched (`ConfigLoadError`, with the `ConsentIQAPIError` or `URLError` in `underlying`) |

`ConsentIQ` (`@MainActor`, `ObservableObject`, use `ConsentIQ.shared`)

| Member | Meaning |
| --- | --- |
| `consent`, `marketingConsent` | Published maps of category and channel to `Bool`; `necessary` is always `true` |
| `config` | Published `PropertyConfig` once loaded |
| `isLoading`, `isSheetVisible`, `language`, `regulation` | Published state; `regulation` is the server-resolved regime or `nil` |
| `isTcfActive` | Published; `true` while the property's IAB TCF screens replace the native sheet |
| `configure(_:)` | Starts initialization in a task; `initialize(_:)` is the awaitable form |
| `hasConsent(_:)`, `hasMarketingConsent(_:)` | Query a category or channel |
| `acceptAll()`, `rejectAll()`, `savePreferences(_:)` | The sheet's three outcomes; each also has an `async` form |
| `updateConsent(_:)`, `updateMarketingConsent(_:)` | Merge a partial map and record it |
| `showSheet()`, `hideSheet()`, `dismissSheet()` | Open, close silently, or close as a visitor back-out |
| `showPrivacyChoices()` | Open the visitor's choices: the TCF screens when TCF is active, otherwise the sheet |
| `resetConsent()` | Clear the local cache, any decision waiting to be resent, and the subject id, and return to defaults |
| `presentSheet(from:)`, `presentPrivacyChoices(from:)` | UIKit presentation of the same choices |

Every write updates local state and the local copy first, then posts to ConsentIQ, and calls
`onConsentChange` once it is recorded. The local copy belongs to the subject id it was written for;
another subject never inherits it. When the post gets no answer, a `5xx`, `429 Too many requests` or
a challenge left unanswered, the decision is kept and sent once more on each of the next launches,
without a captcha, until it is recorded, three attempts have been made, seven days have passed, or
the banner's notice or categories changed. It carries the notice version it was made under. A `400`,
`403`, `404`, `409` or `422` answer, or any failure on a property that requires a captcha on every
submit, is final: the decision and its local copy are dropped, `onError` is called, and the next
launch asks again with nothing granted rather than restoring an older choice. A decision is resent
only for the same subject id, property and API URL, a newer decision replaces it, and a newer
record on ConsentIQ for that person wins over it. A restore refused with `403` drops the local copy
too, calls `onError`, and shows the sheet.

`FormConsent` mirrors the marketing consent form helper: `toggle(_:)`, `set(_:_:)`, `submit()`
(posts `marketingConsents` with `subjectType: user` and `consentMethod: form`) and `reset()`. Set
its `identityToken` to send your server's signature with the form, and `identityFor` to the
identifier it was signed for: when the subject id is that identifier written differently (an
email's case, a phone's spacing) the signed form is sent, and any other subject goes unsigned.
Build one with `FormConsent(consentIQ: .shared)` after initialization, or with an explicit
`propertyKey` and `subjectId`.

`ConsentSheetContent` is the sheet body if you want to host it yourself; `ConsentGate` renders
its content only when a category is granted and can show a placeholder while loading. Each category in
the sheet carries the organization's Essential or Non-essential label, the same ones its consent pages
show; a cleared label shows no tag.

## Page consent

Cookie consent (everything above) is an anonymous choice of categories. Page consent is a named
person, by email or phone, agreeing to a ConsentIQ consent page's items under its privacy notice.
It needs the token of a consent page attached to your iOS property, from the dashboard. It does not
need `ConsentIQ.shared` to be configured.

The ready-made form loads the page and draws it: the company and logo, the intro, every item with
a toggle, the consent statement, the privacy notice link, the email or phone field (with a country
picker for a phone, starting at the page's default country), Accept, and Reject when the page
records refusals. Every toggle starts off, required items included (they are tagged); Accept with a
required item off asks the person to select it and sends nothing. Its wording, language and text
direction come from the page. An `identifier` you pass is shown locked, or not at all, when the
page's identifier field mode says so; otherwise the person can change it. A locked phone number
keeps its country picker usable, and a hidden one is sent with no country, since nobody saw one;
picking "-" sends none either.

A change of `token`, `apiURL`, `identifier`, `identityToken` or `propertyKey` starts the form over
with nothing kept, so the next person never sees the previous one's choices. A change of `language`
reloads the page and keeps the choices, and the latest callbacks you pass are always the ones called.

```swift
PageConsentForm(
    token: "YOUR_CONSENT_PAGE_TOKEN",
    identifier: user.email,
    propertyKey: "YOUR_IOS_PROPERTY_KEY",
    onRecorded: { consent in print("Recorded", consent.consentId) },
    onError: { error in print("Page consent failed:", error.code) }
)
```

In UIKit, present `PageConsentViewController` with the same arguments; make a new one for each page
or person.

To draw your own form, use `PageConsent`:

```swift
let pageConsent = PageConsent(token: "YOUR_CONSENT_PAGE_TOKEN", propertyKey: "YOUR_IOS_PROPERTY_KEY")
let page = try await pageConsent.load(language: "en")
if page.requiresHostedPage {
    await UIApplication.shared.open(page.hostedPageURL)
} else {
    // `choices` is what the person ticked in your form; never fill it from `isRequired`.
    let recorded = try await pageConsent.submit(
        page: page,
        identifier: "person@example.com",
        consents: choices,
        noticeOpenedAt: noticeOpenedAt
    )
}
```

- `load(language:)` returns a `ConsentPage`: its `items` (`id`, `label`, `description`,
  `dataItems`, `isRequired`), `identifierType`, `noticeURL`, `labels` (every label the page shows,
  in its language), `languages`, `isRTL`, `brandColor`, `requireNoticeView`, `recordRefusals` and
  more. A language is asked for by its base code (`hi-IN` asks for `hi`). Without one the page opens
  in the device's language when it follows the browser language. A language the page does not offer
  opens in its default language instead, which takes a second request.
- `submit(page:identifier:consents:noticeOpenedAt:phoneCountry:)` sends every item on the page, a
  missing one as not granted, and refuses to send when a required item is not granted. A phone number
  without a leading `+` is sent with `phoneCountry`, the ISO2 country the person chose. Left out, the
  page's default country (the visitor's IP country) is sent, so show it to them; an empty string
  sends none, and ConsentIQ reads the number in your organization's country. `refuse` takes the same
  `phoneCountry`. Pass `noticeOpenedAt` when the person opened
  the notice: with `requireNoticeView` on, a submit without it, or with a time more than a day old
  or more than a minute ahead of the device clock, throws `notice_not_opened` and sends nothing, so
  keep your submit button off until the notice was opened, as the form does. Elsewhere such a time is
  not sent.
- `submit` and `refuse` on a page whose `requiresHostedPage` is true throw `hosted_page_required` and
  send nothing: such a page is completed on the hosted page.
- `refuse(page:identifier:)` records that the person refused every item; it needs no notice. A page
  that does not record refusals throws `refusals_not_recorded` without sending anything; just close
  your form.
- `identityToken` is your server's signature for the person, passed through unchanged.
- `propertyKey` is the iOS property the page is delivered on. With it each submit carries your app's
  App Attest proof, shared with the SDK's registration for that property; without it no proof is
  sent and ConsentIQ treats the submit as it would a browser's.
- Nothing is queued or resent: a failed submit throws `PageConsentError`, whose `code` is one of
  `notice_not_opened`, `hosted_page_required`, `required_consent_missing`, `invalid_identifier`,
  `captcha_failed`, `delivery_disabled`, `refusals_not_recorded`, `identity_not_verified`,
  `not_found`, `rate_limited`, `refused`, `server` or `network`. Decide on the code, never on
  `message`.

**Hosted page.** The native form draws adult consent for the page's main identifier. A page that
needs more goes to the hosted page instead, and `hostedPageReasons` says why: `child_page` (a child
consent page), `guardian_gate` (the page asks who the consent is for, and a parent or guardian may
need to verify) or `required_fields` (a required additional field). The form opens `hostedPageURL`
in the browser itself, or calls `onHostedPage` when you pass one. Optional additional fields are
neither shown nor sent.

**No browser.** The form counts the notice as opened only once the system opened its link. When no
app can open the notice or the hosted page, the form shows the link as a code to scan and as text,
leaves the notice unopened, and calls `onError` with `browser_unavailable`.

**Captcha.** A page with Require CAPTCHA solves one before the first submit, unless an
`identityToken` is passed, which stands in for it. Otherwise a submit is sent without one, and when
ConsentIQ asks for a captcha (a `428`, or `CAPTCHA_FAILED` from a page that turned Require CAPTCHA on
after it loaded) it is solved once and the same decision sent once more. Apple TV shows no captcha,
and the notice link and the hosted page are shown as codes to scan with a phone. Showing the notice
code never counts as opening it, so a page that requires the notice to be opened, or Require CAPTCHA
without an identity token, shows the hosted page's code instead, and the person consents on their
phone.

## Callbacks

All callbacks are optional fields on `ConsentIQConfig` and run on the main actor.

| Callback | When |
| --- | --- |
| `onConsentChange(consent, marketing)` | After a successful write |
| `onOpen()` | The sheet opened, at launch or via `showSheet()` |
| `onAccept(outcome)` | Accept all; `outcome.scope` is `.all` |
| `onReject(outcome)` | Reject all |
| `onSave(outcome)` | Save from the category list |
| `onClose()` | The visitor swiped the sheet away without choosing; never after accept, reject, save or `hideSheet()` |
| `onError(error)` | A TCF screen failed (`TcfError`, with a `code`); the native sheet is used instead |

## IAB TCF

When a property has IAB TCF turned on in the dashboard, the SDK follows the IAB in-app spec:

- At start-up it writes `IABTCF_CmpSdkID` and `IABTCF_CmpSdkVersion` to `UserDefaults.standard`.
  Where GDPR does not apply to the visitor it writes `IABTCF_gdprApplies = 0` and uses the native
  sheet as usual.
- Otherwise it loads ConsentIQ's TCF screens from consent.iqworks.ai in a hidden web view. If the
  stored decision still stands, nothing is shown. If the visitor must choose, the screens are
  presented full-screen over your app; you do not need to present anything yourself.
- A decision writes every `IABTCF_*` key to `UserDefaults.standard`, removes publisher restriction
  keys that no longer apply, updates `consent` and calls `onAccept`, `onReject` or `onSave`, then
  `onConsentChange`. ConsentIQ has already recorded the consent, so it is not sent again.
- Where the property works with Google ad partners, a decision also carries Google's Additional
  Consent string, `IABTCF_AddtlConsent`. A later decision without it removes the stored value.
- Call `showPrivacyChoices()` (or `presentPrivacyChoices(from:)` in UIKit) from your privacy
  settings to reopen the screens. A reopened screen has its own close button, which reports
  `onClose`.
- With `autoShow: false` the screens open only when you call `showPrivacyChoices()`.
- If the screens cannot load within 15 seconds, or answer within 45 seconds of starting, the SDK
  calls `onError` and shows the native sheet. The next `showPrivacyChoices()` tries the TCF screens
  again. A choice made in that native sheet removes the TCF decision keys the SDK wrote, so an older
  TC string never outlives it.
- If another CMP's `IABTCF_CmpSdkID` is already on the device, the SDK leaves its keys alone until
  the visitor makes a choice in ConsentIQ's screens.

`resetConsent()`, or consent the server reports as expired, removes the TCF decision keys the SDK
wrote, so vendor SDKs stop reading the old choices. `IABTCF_CmpSdkID`, `IABTCF_CmpSdkVersion` and
`IABTCF_gdprApplies` stay, and keys another CMP wrote are left alone. If the property later turns
TCF off, the next start-up removes every `IABTCF_*` key the SDK wrote, `IABTCF_CmpSdkID` included.

The `IABTCF_*` keys always go to `UserDefaults.standard`, even when you pass `ConsentStorage` a
different suite, because that is where vendor SDKs read them.

## Apple TV

The same package builds for tvOS 17.0 and later, with the same API. Add `.consentSheet()` to your
root view (or call `presentSheet(from:)` in UIKit) exactly as on iPhone; on Apple TV the sheet is
full-screen and its notice link is shown as a code to scan with a phone, since tvOS opens no browser.

**Property.** An Apple TV app uses an iOS property, matched by its bundle ID. If your tvOS app has a
bundle ID of its own, separate from your iPhone app, it needs a property of its own with that
bundle ID; a tvOS app that shares the iPhone app's bundle ID can use the iPhone app's property.
Every consent the SDK records carries the device type (`tv` on Apple TV, `mobile` or `tablet` on
iPhone and iPad), so reports can tell the two apart.

**IAB TCF.** tvOS has no web view, so the SDK draws the TCF screens itself in SwiftUI. ConsentIQ
supplies their content (IAB's standard texts, your vendors, Google ad partners and your own
categories, in the visitor's language) and encodes the TC string on its server with IAB's own
library; the SDK then records the consent with the same submission as every other choice, and
writes the same `IABTCF_*` keys. The layers match the web and mobile screens:

- The first layer names the purposes, special features and partner count, with Accept all, Reject
  all and Customize at equal size and weight, and links to the partner list and legitimate interest.
- Manage your choices: a switch for each purpose and special feature, the special purposes and
  features with their descriptions, and your app's own categories.
- Our partners: each vendor with its details (purposes by legal basis, data collected, retention,
  device storage), and Google's other ad partners.
- Legitimate interest, with Object to all.

The focus engine moves through every block of text, so long text scrolls with the remote. The Menu
button goes back one layer, and on the bottom layer closes the screens. A first prompt closed with
Menu records nothing and writes no TC string: like the consent sheet dismissed on Apple TV, it is
shown again on the next launch and reports `onClose`. A screen reopened with `showPrivacyChoices()`
reads Withdraw all consent in place of Reject all. While a decision is being recorded Menu is ignored. A privacy policy or legitimate interest link is shown as a code to
scan with a phone, beside its address.

If the screens cannot load, or a decision cannot be encoded, the SDK calls `onError` with a
`TcfError` and shows the consent sheet, as on iPhone.

**Captcha and App Attest.** Apple TV cannot show a captcha. Submissions are signed with App Attest,
which tvOS supports, so add the App Attest capability to your tvOS target and enter its bundle ID in
the property's settings. A property with Require CAPTCHA on records a submission from an Apple TV
only when App Attest proves it; one without that proof is refused, the decision is not kept, and the
SDK logs why. Apple TV HD may not support App Attest, so a Require CAPTCHA property cannot record
consent from it; leave Require CAPTCHA off for a tvOS property that must serve those devices. The
simulator never supports App Attest.

**Storage.** The `IABTCF_*` keys go to `UserDefaults.standard` as on iPhone. A decision naming
1,500 vendors, every publisher restriction and 1,000 Google ad partners takes under 64 KB, a small
part of the local storage tvOS gives an app.

`Example/tvOS` is a sample app with Privacy choices and Reset buttons and a panel of the `IABTCF_*`
keys. Run it with the launch argument `-ConsentIQDemo YES` to see the TCF screens with canned
content before your property is set up.

## Limitations

**Captcha.** If "Require CAPTCHA" is turned on for the property and ConsentIQ can verify your app's
App Attest proof (the property has your Team ID and bundle ID), a submission from an install with a
registered key goes with its proof and no captcha first; a captcha is solved only if ConsentIQ refuses
it, then the submission is sent once more. Otherwise the SDK runs Cloudflare
Turnstile before each submission, in a web view that loads from consent.iqworks.ai and
challenges.cloudflare.com. ConsentIQ may also ask for a captcha on any property when a submission
looks automated; the SDK then solves one and sends the submission once more. The check runs
invisibly. If it has not finished within a few seconds, it is shown over your app with a Cancel
button, so a visitor Cloudflare wants to click can do so. Nothing is loaded until the first
submission that needs it. If the check fails, times out, or is cancelled, the submission is not
sent, local state is kept (`FormConsent.submit()` returns `nil`), and the SDK logs:

```
[ConsentIQ] Captcha check failed; consent not submitted
```

List Cloudflare Turnstile in your app's privacy disclosures.

**App Attest.** Each submission proves it comes from your app with Apple's App Attest: once per
install the SDK generates a key and registers it with ConsentIQ, then signs each submission's body.
Enter your Team ID and bundle ID in the property's settings, and add the App Attest capability to
your app target (entitlement `com.apple.developer.devicecheck.appattest-environment`, `production`
for App Store builds). Where App Attest is unavailable, such as the simulator, nothing is signed
and ConsentIQ asks for the captcha above instead.

**Geo.** The applicable regulation is resolved on the server from the request's network location.
The SDK does not send device location.

## License

MIT. See [LICENSE](LICENSE).
