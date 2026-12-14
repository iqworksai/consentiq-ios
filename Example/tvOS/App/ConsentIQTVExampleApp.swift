import SwiftUI
import ConsentIQ

#if DEBUG
private let debugLogging = true
#else
private let debugLogging = false
#endif

/// Launch with `-ConsentIQDemo YES` to run against canned answers instead of a real property.
let isDemo = UserDefaults.standard.bool(forKey: "ConsentIQDemo")

@main
struct ConsentIQTVExampleApp: App {
    @StateObject private var app = ExampleApp()

    var body: some Scene {
        WindowGroup {
            TVContentView(app: app)
                .consentSheet(app.consentIQ)
        }
    }
}

@MainActor
final class ExampleApp: ObservableObject {
    let consentIQ: ConsentIQ

    init() {
        if isDemo {
            consentIQ = ConsentIQ(urlSessionConfiguration: DemoServer.sessionConfiguration)
        } else {
            consentIQ = .shared
        }
        start()
    }

    var config: ConsentIQConfig {
        ConsentIQConfig(
            // Your tvOS app's own property: a separate bundle ID needs a property of its own.
            propertyKey: isDemo ? DemoServer.propertyKey : "YOUR_TVOS_PROPERTY_KEY",
            apiURL: isDemo ? DemoServer.apiURL : ConsentIQConfig.defaultAPIURL,
            debug: debugLogging,
            onConsentChange: { consent, _ in print("Consent changed:", consent) },
            onError: { error in print("ConsentIQ error:", error.localizedDescription) }
        )
    }

    func start() {
        consentIQ.configure(config)
    }

    /// Forgets every choice and asks again, as a first launch would.
    func reset() {
        consentIQ.resetConsent()
        start()
    }
}
