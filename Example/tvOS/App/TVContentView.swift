import SwiftUI
import ConsentIQ

struct TVContentView: View {
    @ObservedObject var app: ExampleApp
    @ObservedObject private var consentIQ: ConsentIQ
    @State private var keys: [(String, String)] = []

    init(app: ExampleApp) {
        self.app = app
        consentIQ = app.consentIQ
    }

    var body: some View {
        HStack(alignment: .top, spacing: 60) {
            VStack(alignment: .leading, spacing: 30) {
                Text("ConsentIQ on Apple TV").font(.title2.bold())
                if isDemo {
                    Text("Demo mode: canned answers, nothing is recorded").foregroundStyle(.secondary)
                }
                LabeledContent("Status", value: consentIQ.isLoading ? "Loading" : "Ready")
                LabeledContent("TCF", value: consentIQ.isTcfActive ? "On" : "Off")
                LabeledContent("Analytics", value: consentIQ.hasConsent(ConsentCategory.analytics) ? "Granted" : "Denied")
                Button("Privacy choices") { consentIQ.showPrivacyChoices() }
                    .accessibilityIdentifier("example.privacyChoices")
                Button("Reset") {
                    app.reset()
                    refresh()
                }
                .accessibilityIdentifier("example.reset")
                Spacer()
            }
            .frame(width: 640)

            VStack(alignment: .leading, spacing: 12) {
                Text("IABTCF_ keys").font(.headline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if keys.isEmpty {
                            Text("None yet").foregroundStyle(.secondary)
                        }
                        ForEach(keys, id: \.0) { key, value in
                            Text("\(key) = \(value)")
                                .font(.system(size: 22, design: .monospaced))
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .focusable()
                        }
                    }
                }
                .accessibilityIdentifier("example.keys")
            }
        }
        .padding(60)
        .onAppear(perform: refresh)
        .onReceive(consentIQ.objectWillChange) { _ in
            DispatchQueue.main.async(execute: refresh)
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            refresh()
        }
    }

    /// Every IABTCF_ key as a vendor SDK would read it from the standard store.
    private func refresh() {
        keys = UserDefaults.standard.dictionaryRepresentation()
            .filter { $0.key.hasPrefix("IABTCF_") }
            .map { ($0.key, "\($0.value)") }
            .sorted { $0.0 < $1.0 }
    }
}
