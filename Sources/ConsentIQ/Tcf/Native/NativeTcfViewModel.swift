import Foundation
import Combine

/// The state behind the native TCF screens: which layer is showing, and the visitor's toggles.
@MainActor
final class NativeTcfViewModel: ObservableObject {
    enum Layer: Hashable {
        case first
        case purposes
        case vendors
        case legitimateInterest
        case item(ItemKind, Int)
        case category(String)
        case vendor(Int)
        case link(title: String, url: URL)
    }

    enum ItemKind: Hashable {
        case purpose, specialFeature, specialPurpose, feature
    }

    enum Toggle: Hashable {
        case purpose(Int)
        case purposeLegInt(Int)
        case specialFeature(Int)
        case vendor(Int)
        case vendorLegInt(Int)
        case atp(Int)
        case category(String)
    }

    enum StorageState: Equatable {
        case loading
        case loaded([TcfDeviceStorage])
        case unavailable
    }

    @Published private(set) var screen: TcfScreenModel
    let reopen: Bool
    @Published private(set) var stack: [Layer]
    @Published private(set) var choices: TcfChoices
    @Published private(set) var consent: ConsentState
    @Published private(set) var isDeciding = false
    @Published private(set) var storage: [Int: StorageState] = [:]

    var onDecide: ((TcfScope, Int) -> Void)?
    var onClose: (() -> Void)?
    var loadStorage: ((Int) async throws -> [TcfDeviceStorage])?

    init(screen: TcfScreenModel, reopen: Bool, consent: ConsentState) {
        self.screen = screen
        self.reopen = reopen
        // A re-opened screen starts on the detail layer, as the hosted page does.
        stack = [reopen ? .purposes : .first]
        choices = screen.initialChoices
        // The app's saved categories apply only on reopen, as on the server; a first prompt starts from its defaults.
        var initial = reopen ? screen.initialConsent.merging(consent) { _, current in current } : screen.initialConsent
        for category in screen.categories where category.isRequired {
            initial[category.code] = true
        }
        self.consent = initial.forcingNecessary()
    }

    var layer: Layer { stack.last ?? .first }
    var canGoBack: Bool { stack.count > 1 }

    func label(_ key: String) -> String {
        screen.labels[key] ?? Self.fallbackLabels[key] ?? ""
    }

    var rejectLabel: String { label(reopen ? "withdrawAll" : "rejectAll") }

    var title: String {
        switch layer {
        case .first: return label("title")
        case .purposes: return label("choicesTitle")
        case .vendors: return label("vendorsTitle")
        case .legitimateInterest: return label("legitimateInterestTitle")
        case .item(let kind, let id): return item(kind, id)?.name ?? ""
        case .category(let code): return screen.categories.first { $0.code == code }?.name ?? ""
        case .vendor(let id): return vendor(id)?.name ?? ""
        case .link(let title, _): return title
        }
    }

    // MARK: Navigation

    func open(_ next: Layer) {
        guard !isDeciding, next != layer else { return }
        stack.append(next)
        if case .vendor(let id) = next {
            loadStorageIfNeeded(vendorId: id)
        }
    }

    @discardableResult
    func back() -> Bool {
        guard !isDeciding, canGoBack else { return false }
        stack.removeLast()
        return true
    }

    /// The remote's Menu button: back one layer; on the bottom layer it closes the screens. A first
    /// prompt closed this way records nothing and is asked again on the next launch.
    func exit() {
        guard !isDeciding else { return }
        if back() { return }
        close()
    }

    /// Menu is swallowed only while a decision is being recorded.
    var menuIsHandled: Bool { !isDeciding }

    func close() {
        guard !isDeciding else { return }
        onClose?()
    }

    // MARK: Decisions

    func acceptAll() { decide(.all) }
    func rejectAll() { decide(.none) }
    func save() { decide(.custom) }

    private func decide(_ scope: TcfScope) {
        guard !isDeciding else { return }
        isDeciding = true
        onDecide?(scope, layer == .first ? 1 : 2)
    }

    func decisionFailed() {
        isDeciding = false
    }

    /// The vendor list changed under a decision: the refreshed screen is shown from its start, keeping
    /// the viewer's switches for what is still offered.
    func refresh(with fresh: TcfScreenModel) {
        func kept(_ chosen: Set<Int>, _ offered: [Int]) -> Set<Int> { chosen.intersection(offered) }
        let vendorIds = fresh.vendors.map(\.id)
        choices = TcfChoices(
            purposeConsents: kept(choices.purposeConsents, fresh.purposes.map(\.id)),
            purposeLegInts: kept(choices.purposeLegInts, fresh.legIntPurposes),
            specialFeatureOptins: kept(choices.specialFeatureOptins, fresh.specialFeatures.map(\.id)),
            vendorConsents: kept(choices.vendorConsents, vendorIds),
            vendorLegInts: kept(choices.vendorLegInts, fresh.legIntVendors),
            atpConsents: kept(choices.atpConsents, fresh.atps.map(\.id))
        )
        screen = fresh
        stack = [reopen ? .purposes : .first]
        storage = [:]
        isDeciding = false
    }

    // MARK: Toggles

    func isOn(_ toggle: Toggle) -> Bool {
        switch toggle {
        case .purpose(let id): return choices.purposeConsents.contains(id)
        case .purposeLegInt(let id): return choices.purposeLegInts.contains(id)
        case .specialFeature(let id): return choices.specialFeatureOptins.contains(id)
        case .vendor(let id): return choices.vendorConsents.contains(id)
        case .vendorLegInt(let id): return choices.vendorLegInts.contains(id)
        case .atp(let id): return choices.atpConsents.contains(id)
        case .category(let code): return isRequired(code) || consent[code] == true
        }
    }

    func flip(_ toggle: Toggle) {
        guard !isDeciding else { return }
        let on = !isOn(toggle)
        func set(_ ids: inout Set<Int>, _ id: Int) {
            if on { ids.insert(id) } else { ids.remove(id) }
        }
        switch toggle {
        case .purpose(let id): set(&choices.purposeConsents, id)
        case .purposeLegInt(let id): set(&choices.purposeLegInts, id)
        case .specialFeature(let id): set(&choices.specialFeatureOptins, id)
        case .vendor(let id): set(&choices.vendorConsents, id)
        case .vendorLegInt(let id): set(&choices.vendorLegInts, id)
        case .atp(let id): set(&choices.atpConsents, id)
        case .category(let code):
            guard !isRequired(code) else { return }
            consent[code] = on
        }
    }

    func objectToAll() {
        guard !isDeciding else { return }
        choices.purposeLegInts.removeAll()
        choices.vendorLegInts.removeAll()
    }

    private func isRequired(_ code: String) -> Bool {
        code == ConsentCategory.necessary || screen.categories.contains { $0.code == code && $0.isRequired }
    }

    // MARK: Content

    /// Purposes asked for by consent; one asked for only under legitimate interest is on the LI layer.
    var consentPurposes: [TcfItem] {
        let used = Set(screen.vendors.flatMap(\.consentPurposes))
        guard !screen.vendors.isEmpty else { return screen.purposes }
        return screen.purposes.filter { used.contains($0.id) }
    }

    var legIntPurposes: [TcfItem] {
        screen.legIntPurposes.map { id in
            screen.legIntPurposeItems.first { $0.id == id }
                ?? screen.purposes.first { $0.id == id }
                ?? TcfItem(id: id, name: purposeName(id))
        }
    }

    /// Every purpose the screen describes, from either list.
    private var allPurposes: [TcfItem] {
        screen.purposes + screen.legIntPurposeItems.filter { item in !screen.purposes.contains { $0.id == item.id } }
    }

    var sortedVendors: [TcfVendor] {
        screen.vendors.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var legIntVendors: [TcfVendor] {
        let ids = Set(screen.legIntVendors)
        return sortedVendors.filter { ids.contains($0.id) }
    }

    var sortedAtps: [TcfAtp] {
        screen.atps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var hasLegitimateInterest: Bool { !screen.legIntPurposes.isEmpty }

    func vendor(_ id: Int) -> TcfVendor? {
        screen.vendors.first { $0.id == id }
    }

    func item(_ kind: ItemKind, _ id: Int) -> TcfItem? {
        let list: [TcfItem]
        switch kind {
        case .purpose: list = allPurposes
        case .specialFeature: list = screen.specialFeatures
        case .specialPurpose: list = screen.specialPurposes
        case .feature: list = screen.features
        }
        return list.first { $0.id == id }
    }

    func purposeName(_ id: Int) -> String { name(allPurposes, id) }
    func specialPurposeName(_ id: Int) -> String { name(screen.specialPurposes, id) }
    func featureName(_ id: Int) -> String { name(screen.features, id) }
    func specialFeatureName(_ id: Int) -> String { name(screen.specialFeatures, id) }

    private func name(_ items: [TcfItem], _ id: Int) -> String {
        items.first { $0.id == id }?.name ?? "#\(id)"
    }

    /// Only an http(s) address is ever shown as a code to scan.
    static func linkURL(_ raw: String?) -> URL? {
        guard let raw, let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host != nil else { return nil }
        return url
    }

    func storageLine(_ entry: TcfDeviceStorage) -> String {
        let type: String
        switch entry.type {
        case "web": type = label("storageTypeWeb")
        case "app": type = label("storageTypeApp")
        default: type = label("storageTypeCookie")
        }
        var duration = ""
        if entry.type == "cookie" {
            if let seconds = entry.maxAgeSeconds, seconds > 0 {
                let days = max(1, Int((Double(seconds) / 86_400).rounded()))
                let template = days == 1 ? (screen.labels["lasts.one"] ?? label("lasts")) : label("lasts")
                duration = template.replacingOccurrences(of: "{d}", with: String(days))
            } else {
                duration = label("session")
            }
        }
        let parts = [type, duration, entry.domains.joined(separator: ", ")].filter { !$0.isEmpty }
        return "\(entry.identifier) · \(parts.joined(separator: " · "))"
    }

    private func loadStorageIfNeeded(vendorId: Int) {
        guard let loadStorage, vendor(vendorId)?.hasDeviceStorage == true, storage[vendorId] == nil else { return }
        storage[vendorId] = .loading
        Task { [weak self] in
            let state: StorageState
            do {
                state = .loaded(try await loadStorage(vendorId))
            } catch {
                state = .unavailable
            }
            self?.storage[vendorId] = state
        }
    }

    // swiftlint:disable line_length
    /// Used only where the server sent no label, such as a server older than a label the SDK knows.
    static let fallbackLabels: [String: String] = [
        "title": "We value your privacy",
        "acceptAll": "Accept all",
        "rejectAll": "Reject all",
        "withdrawAll": "Withdraw all consent",
        "customize": "Customize",
        "save": "Save choices",
        "close": "Close",
        "back": "Back",
        "purposesTitle": "Purposes",
        "choicesTitle": "Manage your choices",
        "specialFeaturesTitle": "Special features",
        "specialPurposesTitle": "Special purposes",
        "featuresTitle": "Features",
        "specialPurposesNote": "Partners may process data for these purposes without your choice. Your choices about partners do not cover them.",
        "ownCookiesTitle": "This app's own data use",
        "vendorsTitle": "Our partners",
        "legitimateInterestTitle": "Legitimate interest",
        "legitimateInterestIntro": "These partners process data for the purposes below without asking for consent, relying on legitimate interest. You have the right to object.",
        "objectAll": "Object to all",
        "consent": "Consent",
        "legitimateInterest": "Legitimate interest",
        "privacyPolicy": "Privacy policy",
        "legitimateInterestClaim": "Legitimate interest claim",
        "dataCategories": "Data collected",
        "nonCookieAccess": "Also uses other ways to store or access information on your device",
        "required": "Always on",
        "storageTitle": "Storage details",
        "storageLoading": "Loading storage details…",
        "storageUnavailable": "This partner's storage details are unavailable right now.",
        "storageNone": "This partner declares no storage on your device.",
        "session": "Until you close the browser",
        "lasts": "Up to {d} days",
        "storageTypeCookie": "Cookie",
        "storageTypeWeb": "Browser storage",
        "storageTypeApp": "App storage",
        "atpTitle": "Other Google ad partners",
        "atpIntro": "Google works with these ad partners outside the IAB framework. Allowing one counts only if you also allow storing and/or accessing information on a device.",
        "scanToOpen": "Scan with your phone to open",
    ]
    // swiftlint:enable line_length
}
