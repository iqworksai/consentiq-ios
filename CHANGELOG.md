# Changelog

## Unreleased

- Cookie preferences show the organization's Essential and Non-essential labels beside each category,
  in the visitor's language. A cleared label shows no tag, and a server that does not send them leaves
  the sheet as before. New `TranslationSet.essentialLabel` and `TranslationSet.nonEssentialLabel`.
- `PageConsentForm` tags its items with the same labels. It showed "Required" on a required item
  whatever the organization had set, and nothing on the others.

## 1.3.0

1.2.0 was never published. 1.3.0 is the first release after 1.0.0 and also carries its changes.

- Page consent: `PageConsent` loads a ConsentIQ consent page (`load(language:)`, from
  `GET /api/public/consent-point/{token}`) and records a named person's consent to its items
  (`submit(page:identifier:consents:noticeOpenedAt:)`) or refusal (`refuse(page:identifier:)`)
  through `POST /api/public/collect`, with `mode: "api"`, a fresh nonce per decision, the device
  type, the identity token when given, and the App Attest proof when a `propertyKey` is given.
  Failures throw `PageConsentError` with a stable `code`; nothing is queued or resent. A submit on a
  page that requires the notice to be opened, without `noticeOpenedAt` or with one more than a day
  old or more than a minute ahead, throws `notice_not_opened` (elsewhere such a time is not sent),
  and a submit or refusal on a page that needs the hosted page throws `hosted_page_required`, both
  without sending. A language is asked for by its base code; without one the page loads in the
  device's language, and a language the page does not offer loads in its default language.
- `PageConsentForm` (SwiftUI) and `PageConsentViewController` (UIKit) draw the page natively:
  items that all start off, required ones included, the notice link (with "must open the notice"
  enforced), the email or phone field with a country picker for a phone (a passed identifier is shown
  locked or hidden when the page asks; a locked phone keeps its picker usable, and a hidden one, or
  the "-" choice, sends no country), Accept, Reject when the page records refusals, the page's
  own wording and
  language, right-to-left text and its brand color. Child pages, pages that ask who the consent is
  for, and pages with a required additional field go to the hosted page instead, reported through
  `hostedPageReasons` and `onHostedPage`. The notice counts as opened only once the system opened
  it; a notice or hosted page no app can open is shown as a code and text, and `onError` gets
  `browser_unavailable`. A new token, API URL, identifier, identity token or property key starts the
  form over; a new language reloads it and keeps the choices; the latest callbacks are always used; a
  load that lands late, or after a recorded consent, is ignored, and Accept and Reject wait for it.
  Each opening of the notice takes a fresh time, and one more than a day old turns Accept off again.
  On Apple TV a page that requires the notice, or Require CAPTCHA without an identity token, shows the
  hosted page's code, since a shown notice code never counts as opened and no captcha can be drawn.
  The person's "-" country choice is kept when the page reloads in another language.
- `submit` and `refuse` take an optional `phoneCountry`, the ISO2 country the person chose for a
  phone typed without `+`; left out, the page's default country is sent, and an empty string sends
  none.
- A page with Require CAPTCHA solves a captcha before the first submit, unless an identity token is
  passed; otherwise one is solved only when ConsentIQ asks (a `428`, or `CAPTCHA_FAILED` from a page
  that turned Require CAPTCHA on after it loaded), and the decision is sent once more. The captcha page is bound by the consent
  page's token.

## 1.2.0

1.0.1 and 1.1.0 were never published. 1.2.0 is the first release after 1.0.0 and also carries
their changes.

- Apple TV: the package builds for tvOS 17.0 and later (`Package.swift` and the podspec). The consent
  sheet is full-screen on tvOS and shows its notice link as a code to scan, and App Attest signs
  submissions on tvOS as on iOS.
- On tvOS, where there is no web view, the IAB TCF screens are native SwiftUI for the Siri Remote:
  the first layer, purposes with the app's own categories, partners with vendor details and Google
  ad partners, and legitimate interest with Object to all. Their content comes from ConsentIQ's
  `POST /api/public/tcf/{key}/screen` and the TC string from `POST /api/public/tcf/{key}/encode`;
  the decision is recorded with the usual consent submission and writes the same `IABTCF_*` keys.
  A vendor list that changes between the two is fetched again and the choice sent once more. Menu
  goes back a layer; on the bottom layer it closes the screens, and a first prompt closed that way
  records nothing, writes no TC string and is shown again on the next launch. A vendor list that
  changes into something the viewer was not shown is shown again rather than encoded. Links are
  shown as QR codes.
- `ConsentSubmission` gains optional `tcString`, `addtlConsent`, `language` and `context`
  (`ConsentSubmissionContext`, with a `deviceType`). Every submission the SDK makes reports
  `deviceType`: `tv` on Apple TV, `mobile` on iPhone, `tablet` on iPad, and the in-app TCF page is
  given it as the `deviceType` start option so its own record carries it too.
- `TcfError.decisionFailed` (`decision-failed`): the native TCF screens could not turn a choice into
  a TC string; the SDK shows the consent sheet instead.
- An App Attest key ConsentIQ refuses three times in a row is replaced and registered again; a
  `400 CAPTCHA_FAILED` counts only for a submission sent with its proof in place of the captcha.
- `ConsentIQAPIError` gains `errorCode`, the server's machine-readable code such as `CAPTCHA_FAILED`.
- Behavior change, captcha: on a property with Require CAPTCHA whose config says
  `captchaProofAccepted` (the property can verify the app's App Attest proof), an install with a
  registered App Attest key now sends each submission with its proof and no captcha first, and
  solves a captcha only when ConsentIQ refuses it (`400 CAPTCHA_FAILED` or `428 CAPTCHA_REQUIRED`),
  then retries once. `FormConsent.submit()` does the same. Without that field, or without a
  registered key, the captcha is solved first as before. Where no captcha can be shown (tvOS) such a
  refusal is final: the decision is dropped, `onError` is called and the SDK logs why.
- `PropertyConfig` gains `captchaProofAccepted` (false when the server does not send it).
- `ConsentIQAPIError` equality still compares only `statusCode` and `message`.
- The warning logged when a property requires a captcha the platform cannot show now says that
  only submissions App Attest proves can be recorded.
- A TCF decision writes Google's Additional Consent string, `IABTCF_AddtlConsent`, to `UserDefaults.standard` when the consent page sends it. A later decision without it removes the stored value, and `resetConsent()`, expired consent and turning TCF off remove it with the other TCF decision keys.
- A property config that cannot be fetched (offline, DNS, a server error) calls `onError` with the new `ConfigLoadError`, whose `underlying` is the `ConsentIQAPIError` or `URLError`. It was only logged before.
- A subject id containing `/` is looked up as one path segment, as on Android and Flutter.
- A decision ConsentIQ has not recorded is kept for a later resend on no answer, a `5xx`, `429` or
  an unanswered challenge, not only on `429`, and a newer decision replaces it. A `400`, `403`,
  `404`, `409` or `422`, or any failure on a property that requires a captcha on every submit, drops
  it with its local copy, calls `onError`, and the next launch asks again with nothing granted. A
  kept decision carries the notice version it was made under and is dropped when the notice or the
  categories change.
- The local copy is written before the post and belongs to its subject id; a different subject id
  shows the sheet again.
- `identityToken` is sent only with a subject id you supply. `FormConsent` takes `identityFor`, and
  sends the signed identifier when the subject is that identifier written differently.
- A restore refused with `403` drops the local copy, calls `onError` and shows the sheet.
- The in-app TCF page receives the `identityToken` for a subject id you supply.
- A TCF decision the in-app page could not record with ConsentIQ (`recorded: false`) applies for the session, but is not kept: the local copy and the stored TC string are dropped, the next launch asks again with nothing granted, and `onError` receives a `ConsentIQAPIError` with the record's HTTP status (0 when the server never answered).

- A subject id you supply (`ConsentIQConfig.subjectId`, `FormConsent`) is sent with
  `subjectSource: "site"` on every write, and to the in-app TCF page, so ConsentIQ stores it apart
  from the ids the SDK generates. A supplied id containing `:` is refused: `initialize` reports an
  `InvalidSubjectIdError` through `onError` and keeps consent local, and `FormConsent.submit()`
  returns `nil`. Its stored consent is restored with `POST /api/public/consent/{key}/{subjectId}` and
  the `identityToken`, which reads only records ConsentIQ verified; without a token the SDK does not
  look it up and relies on the copy on the device. Generated ids are still restored with the open
  lookup.
- When ConsentIQ answers a submission with `428 captcha_required`, which it can do on any property
  when a submission looks automated, the SDK solves one Cloudflare Turnstile challenge and sends
  the submission once more. `FormConsent.submit()` does the same.
- The captcha page is loaded with the property key, so a token is accepted only for that property.
- A challenge stays hidden unless Cloudflare asks for interaction; then it is shown over the app
  with a Cancel button. Once shown it waits up to 2 minutes. Cancelling, a failure or a
  timeout sends nothing more, keeps local state and logs the usual captcha warning.
- App Attest: once per install and property the SDK generates an App Attest key and registers it
  with ConsentIQ, then sends `X-ConsentIQ-Attest-Key` and `X-ConsentIQ-Assertion`, an assertion over
  the exact request body, with every submission. Where App Attest is unsupported, or registration
  fails, nothing is sent and ConsentIQ asks for a captcha instead; a refused key is replaced on the
  next launch. Apps add the App Attest capability. The podspec links DeviceCheck and CryptoKit.
- A submission ConsentIQ answers with `429` is kept and sent once more on the next launch, without a
  captcha; it is dropped once recorded, after three attempts, or after seven days. A `400`, `404`,
  `409` or `422` answer drops it. A `403` (an identity token that did not verify, or one the property
  requires) goes to `ConsentIQConfig.onError` and is not retried.
  It is resent only for the same subject id, property and API URL; a newer decision replaces it; a
  newer record on ConsentIQ wins over it; and a `429` that arrives after `resetConsent()` is ignored.
- App Attest keys are kept per API URL and property. A property without app identifiers (`409`)
  is retried after three days, and a key challenged on three attested submissions in a row is
  registered again.
- `ConsentIQConfig.identityToken`, `FormConsent.identityToken` and `ConsentSubmission.identityToken`
  send your server's signature for the person with each submission, unread by the SDK.
- IAB TCF in-app support. When a property has TCF turned on and ConsentIQ's CMP ID is issued, the
  SDK writes `IABTCF_CmpSdkID` and `IABTCF_CmpSdkVersion` at start-up and shows ConsentIQ's hosted
  TCF screens full-screen in a web view instead of the native sheet. Each decision writes the
  `IABTCF_*` keys to `UserDefaults.standard`, where vendor SDKs read them, and updates `consent`
  without a second submission. Where GDPR does not apply, `IABTCF_gdprApplies` is `0` and the
  native sheet is used.
- `showPrivacyChoices()` and `presentPrivacyChoices(from:)` reopen the TCF screens, or the native
  sheet when TCF is off. `showSheet()` and `presentSheet(from:)` route the same way.
- `isTcfActive` is published, and `PropertyConfig.tcf` exposes the config's TCF switch and CMP ID.
- `ConsentIQConfig.onError` reports a TCF screen that could not load or answer; the SDK shows the
  native sheet instead and tries the TCF screens again on the next open. A choice made in that
  native sheet removes the TCF decision keys this SDK wrote.
- Keys written by another CMP are left alone until the visitor decides in ConsentIQ's screens.
- The consent sheet uses the banner background and text colors set in the dashboard, when the
  server sends them, with secondary text and controls following that background's light or dark.
- `ConsentStorage.clearAll()` also clears the stored TCF decision (`consentiq_tcf`).
- `resetConsent()`, and consent the server reports as expired, remove the TCF decision keys this
  SDK wrote from `UserDefaults.standard`. `IABTCF_CmpSdkID`, `IABTCF_CmpSdkVersion` and
  `IABTCF_gdprApplies` stay, and keys written by another CMP are never touched.
- When a property turns TCF off, the next start-up removes every `IABTCF_*` key this SDK wrote,
  `IABTCF_CmpSdkID` included, so vendor SDKs stop reading the old consent.

## 1.1.0

- Properties with "Require CAPTCHA" turned on now work. Before each submission the SDK gets a fresh
  Cloudflare Turnstile token in a hidden web view and sends it with the consent. The web view
  loads only when a submission first needs a token.
- If the captcha check fails, times out, or needs visitor interaction, nothing is sent: local
  state is kept, `FormConsent.submit()` returns `nil`, and a warning is logged.
- `ConsentSubmission` has a new optional `captchaToken`.
- The startup warning that mobile SDKs cannot satisfy a captcha is no longer logged on iOS.
- The podspec links WebKit.

## 1.0.1

- Debug log lines are logged with private privacy, so the device log redacts them unless a
  debugger is attached.
- Debug logs no longer include the subject id or the consent id.
- The example app turns on debug logging in debug builds only.
- README: a caller-supplied `subjectId` must be random and unguessable.

## 1.0.0

First release.

- `ConsentIQ` shared state with `@Published` consent, marketing consent, config, loading, sheet
  visibility, language and regulation.
- Property config, consent lookup, consent submission and verification against the ConsentIQ
  public API, with tolerant `Codable` models.
- Pseudonymous subject id and consent cache in `UserDefaults`.
- SwiftUI consent sheet (`.consentSheet()`), `ConsentGate`, and a UIKit
  `ConsentSheetViewController` with `presentSheet(from:)`.
- Server-served sheet labels for every supported language, right-to-left layout, and a cookie
  notice link.
- `FormConsent` helper for marketing channel forms.
- Swift Package Manager and CocoaPods podspec; iOS 16.0 or later.
