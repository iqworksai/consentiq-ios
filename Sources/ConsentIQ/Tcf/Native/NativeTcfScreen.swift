#if os(tvOS)
import SwiftUI
import UIKit

/// The banner's colors when the property set them, else the system's light or dark look.
struct TcfLook {
    let background: Color
    let text: Color
    let muted: Color
    let primary: Color
    let onPrimary: Color
    let isDark: Bool

    init(banner: BannerConfig?, colorScheme: ColorScheme) {
        let palette = SheetPalette(banner: banner)
        let dark = palette?.isDark ?? (colorScheme == .dark)
        let background = palette?.background
            ?? (dark ? HexColor(red: 0x09, green: 0x09, blue: 0x0B) : HexColor(red: 0xFF, green: 0xFF, blue: 0xFF))
        let text = palette?.text ?? (dark ? HexColor(red: 0xF4, green: 0xF4, blue: 0xF5) : HexColor(red: 0x27, green: 0x27, blue: 0x2A))
        let primary = HexColor.parse(banner?.primaryColor) ?? .defaultPrimary
        self.background = background.color
        self.text = text.color
        muted = text.color.opacity(0.72)
        self.primary = primary.color
        onPrimary = primary.isDark ? .white : .black
        isDark = dark
    }
}

enum TcfFocus: Hashable {
    case top
    case row(String)
    case toggle(String)
}

/// The native TCF layers for the Apple TV remote. Every block of text can take focus, so the focus
/// engine scrolls through long text; Menu goes back a layer, and on the bottom layer closes the screens.
struct NativeTcfScreen: View {
    @ObservedObject var model: NativeTcfViewModel
    let banner: BannerConfig?
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focus: TcfFocus?
    @State private var focusMemory: [TcfFocus?] = []
    @State private var scrollTarget: String?

    var body: some View {
        let look = TcfLook(banner: banner, colorScheme: colorScheme)
        VStack(spacing: 0) {
            // The scroll view does not clip on tvOS, so the chrome sits above it on the page's own color.
            header(look)
                .background(look.background)
                .zIndex(1)
                .focusSection()
            ScrollViewReader { proxy in
                ScrollView {
                    layerContent(look)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 60)
                        .padding(.vertical, 24)
                }
                .id(model.stack.count)
                // Back from a vendor in a long list: the row is built and scrolled to before it takes focus.
                .onChange(of: scrollTarget) { _, target in
                    guard let target else { return }
                    proxy.scrollTo(target, anchor: .center)
                }
            }
            .focusSection()
            footer(look)
                .background(look.background)
                .zIndex(1)
                .focusSection()
        }
        .padding(.vertical, 40)
        .foregroundStyle(look.text)
        .background(look.background.ignoresSafeArea())
        .environment(\.colorScheme, look.isDark ? .dark : .light)
        .environment(\.layoutDirection, Self.isRTL(model.screen.language) ? .rightToLeft : .leftToRight)
        .overlay {
            if model.isDeciding {
                ProgressView().scaleEffect(1.5)
            }
        }
        .onExitCommand { goBack() }
        .defaultFocus($focus, .top)
        .onAppear { focus = .top }
    }

    static func isRTL(_ language: String) -> Bool {
        ["ar", "he", "fa", "ur"].contains(PropertyConfig.baseTag(language))
    }

    // MARK: Navigation

    private func go(_ layer: NativeTcfViewModel.Layer) {
        guard !model.isDeciding, layer != model.layer else { return }
        focusMemory.append(focus)
        model.open(layer)
        DispatchQueue.main.async { focus = .top }
    }

    private func goBack() {
        guard model.canGoBack else {
            model.exit()
            return
        }
        guard !model.isDeciding else { return }
        let restore = focusMemory.popLast() ?? nil
        model.back()
        let row: String?
        switch restore {
        case .row(let key), .toggle(let key): row = "row:\(key)"
        default: row = nil
        }
        DispatchQueue.main.async {
            scrollTarget = row
            DispatchQueue.main.async {
                focus = restore ?? .top
                scrollTarget = nil
            }
        }
    }

    // MARK: Chrome

    private func header(_ look: TcfLook) -> some View {
        HStack(spacing: 32) {
            if model.canGoBack {
                Button(model.label("back")) { goBack() }
                    .buttonStyle(TcfLinkButtonStyle(look: look))
                    .accessibilityIdentifier("tcf.back")
            }
            Text(model.title)
                .font(.title2.weight(.bold))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("tcf.title")
            if model.reopen {
                Button(model.label("close")) { model.close() }
                    .buttonStyle(TcfLinkButtonStyle(look: look))
                    .accessibilityIdentifier("tcf.close")
            }
        }
        .padding(.horizontal, 80)
        .padding(.bottom, 12)
    }

    // Accept all and Reject all are the same size, style and weight on every layer (IAB Policies App. B).
    private func footer(_ look: TcfLook) -> some View {
        HStack(spacing: 40) {
            footerButton(model.label("acceptAll"), id: "tcf.accept", look: look) { model.acceptAll() }
            footerButton(model.rejectLabel, id: "tcf.reject", look: look) { model.rejectAll() }
            if model.layer == .first {
                footerButton(model.label("customize"), id: "tcf.customize", look: look) { go(.purposes) }
            } else {
                footerButton(model.label("save"), id: "tcf.save", look: look) { model.save() }
            }
        }
        .padding(.horizontal, 80)
        .padding(.top, 24)
    }

    private func footerButton(_ title: String, id: String, look: TcfLook, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(TcfFilledButtonStyle(look: look))
        .accessibilityIdentifier(id)
    }

    // MARK: Layers

    @ViewBuilder
    private func layerContent(_ look: TcfLook) -> some View {
        switch model.layer {
        case .first: firstLayer(look)
        case .purposes: purposesLayer(look)
        case .vendors: vendorsLayer(look)
        case .legitimateInterest: legitimateInterestLayer(look)
        case .item(let kind, let id): itemLayer(kind, id, look: look)
        case .category(let code): categoryLayer(code, look: look)
        case .vendor(let id): vendorLayer(id, look: look)
        case .link(_, let url): linkLayer(url, look: look)
        }
    }

    private func firstLayer(_ look: TcfLook) -> some View {
        let first = model.screen.firstLayer
        return VStack(alignment: .leading, spacing: 16) {
            block(look, focusKey: .top) { Text(first.intro) }
            block(look) { bulletList(lead: first.purposesLead, first.purposes) }
            if !first.specialFeatures.isEmpty {
                block(look) { bulletList(lead: first.specialFeaturesLead ?? "", first.specialFeatures) }
            }
            if let note = first.legitimateInterestNote, !note.isEmpty {
                block(look) { Text(note) }
            }
            if let own = first.ownCookiesLead, !own.isEmpty {
                block(look) { Text(own) }
            }
            block(look) { Text(first.scopeAndWithdrawal) }
            HStack(spacing: 40) {
                Button(first.partnersLink) { go(.vendors) }
                    .buttonStyle(TcfLinkButtonStyle(look: look))
                    .accessibilityIdentifier("tcf.link.vendors")
                if let link = first.legitimateInterestLink, model.hasLegitimateInterest {
                    Button(link) { go(.legitimateInterest) }
                        .buttonStyle(TcfLinkButtonStyle(look: look))
                        .accessibilityIdentifier("tcf.link.legint")
                }
            }
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .focusSection()
        }
    }

    private func layerLinks(_ look: TcfLook) -> some View {
        HStack(spacing: 40) {
            Button(model.screen.firstLayer.partnersLink) { go(.vendors) }
                .buttonStyle(TcfLinkButtonStyle(look: look))
                .focused($focus, equals: .top)
                .accessibilityIdentifier("tcf.link.vendors")
            if model.hasLegitimateInterest {
                Button(model.screen.firstLayer.legitimateInterestLink ?? model.label("legitimateInterestLink")) { go(.legitimateInterest) }
                    .buttonStyle(TcfLinkButtonStyle(look: look))
                    .accessibilityIdentifier("tcf.link.legint")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
    }

    private func purposesLayer(_ look: TcfLook) -> some View {
        let screen = model.screen
        return VStack(alignment: .leading, spacing: 12) {
            layerLinks(look)
            if !model.consentPurposes.isEmpty {
                section(model.label("purposesTitle"))
                ForEach(model.consentPurposes) { item in
                    row(look, key: "p\(item.id)", title: item.name, meta: item.partnerCountLabel, toggle: .purpose(item.id)) {
                        go(.item(.purpose, item.id))
                    }
                }
            }
            if !screen.specialFeatures.isEmpty {
                section(model.label("specialFeaturesTitle"))
                ForEach(screen.specialFeatures) { item in
                    row(look, key: "sf\(item.id)", title: item.name, toggle: .specialFeature(item.id)) {
                        go(.item(.specialFeature, item.id))
                    }
                }
            }
            if !screen.specialPurposes.isEmpty {
                section(model.label("specialPurposesTitle"))
                block(look) { Text(model.label("specialPurposesNote")).foregroundStyle(look.muted) }
                ForEach(screen.specialPurposes) { item in
                    row(look, key: "sp\(item.id)", title: item.name) { go(.item(.specialPurpose, item.id)) }
                }
            }
            if !screen.features.isEmpty {
                section(model.label("featuresTitle"))
                ForEach(screen.features) { item in
                    row(look, key: "f\(item.id)", title: item.name) { go(.item(.feature, item.id)) }
                }
            }
            if !screen.categories.isEmpty {
                section(model.label("ownCookiesTitle"))
                ForEach(screen.categories) { category in
                    let hasText = !(category.description ?? "").isEmpty
                    row(
                        look,
                        key: "c\(category.code)",
                        title: category.name,
                        meta: category.isRequired ? model.label("required") : nil,
                        toggle: .category(category.code),
                        locked: category.isRequired,
                        open: hasText ? { go(.category(category.code)) } : nil
                    )
                }
            }
        }
    }

    private func vendorsLayer(_ look: TcfLook) -> some View {
        let vendors = model.sortedVendors
        let atps = model.sortedAtps
        return LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(Array(vendors.enumerated()), id: \.element.id) { index, vendor in
                row(
                    look,
                    key: "v\(vendor.id)",
                    title: vendor.name,
                    toggle: vendor.consentPurposes.isEmpty ? nil : .vendor(vendor.id),
                    isTop: index == 0
                ) { go(.vendor(vendor.id)) }
            }
            if !atps.isEmpty {
                section(model.label("atpTitle"))
                block(look, focusKey: vendors.isEmpty ? .top : nil) { Text(model.label("atpIntro")).foregroundStyle(look.muted) }
                ForEach(atps) { atp in
                    let url = NativeTcfViewModel.linkURL(atp.policyUrl)
                    row(
                        look,
                        key: "a\(atp.id)",
                        title: atp.name,
                        meta: url == nil ? nil : model.label("privacyPolicy"),
                        toggle: .atp(atp.id),
                        open: url.map { url in { go(.link(title: "\(atp.name): \(model.label("privacyPolicy"))", url: url)) } }
                    )
                }
            }
        }
    }

    private func legitimateInterestLayer(_ look: TcfLook) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            block(look, focusKey: .top) { Text(model.label("legitimateInterestIntro")) }
            let disclosure = model.screen.labels["storageDisclosureApp"] ?? model.screen.labels["storageDisclosure"] ?? ""
            if !disclosure.isEmpty {
                block(look) { Text(disclosure).foregroundStyle(look.muted) }
            }
            HStack {
                Button(model.label("objectAll")) { model.objectToAll() }
                    .buttonStyle(TcfLinkButtonStyle(look: look))
                    .accessibilityIdentifier("tcf.objectAll")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .focusSection()
            if !model.legIntPurposes.isEmpty {
                section(model.label("purposesTitle"))
                ForEach(model.legIntPurposes) { item in
                    row(look, key: "lp\(item.id)", title: item.name, meta: item.partnerCountLabel, toggle: .purposeLegInt(item.id)) {
                        go(.item(.purpose, item.id))
                    }
                }
            }
            let vendors = model.legIntVendors
            if !vendors.isEmpty {
                section(model.label("vendorsTitle"))
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(vendors) { vendor in
                        row(look, key: "lv\(vendor.id)", title: vendor.name, toggle: .vendorLegInt(vendor.id)) {
                            go(.vendor(vendor.id))
                        }
                    }
                }
            }
        }
    }

    private func itemLayer(_ kind: NativeTcfViewModel.ItemKind, _ id: Int, look: TcfLook) -> some View {
        let item = model.item(kind, id)
        return VStack(alignment: .leading, spacing: 12) {
            block(look, focusKey: .top) { Text(item?.description ?? "") }
            ForEach(Array((item?.illustrations ?? []).enumerated()), id: \.offset) { _, illustration in
                block(look) { bullet(illustration) }
            }
        }
    }

    private func categoryLayer(_ code: String, look: TcfLook) -> some View {
        let category = model.screen.categories.first { $0.code == code }
        return block(look, focusKey: .top) { Text(category?.description ?? "") }
    }

    private func vendorLayer(_ id: Int, look: TcfLook) -> some View {
        let vendor = model.vendor(id)
        let privacy = NativeTcfViewModel.linkURL(vendor?.policyUrl)
        let claim = NativeTcfViewModel.linkURL(vendor?.legIntClaimUrl)
        let name = vendor?.name ?? ""
        return VStack(alignment: .leading, spacing: 12) {
            if privacy != nil || claim != nil {
                HStack(spacing: 40) {
                    if let privacy {
                        let title = "\(name): \(model.label("privacyPolicy"))"
                        Button(model.label("privacyPolicy")) { go(.link(title: title, url: privacy)) }
                            .buttonStyle(TcfLinkButtonStyle(look: look))
                            .focused($focus, equals: .top)
                            .accessibilityIdentifier("tcf.vendor.privacy")
                    }
                    if let claim {
                        let title = "\(name): \(model.label("legitimateInterestClaim"))"
                        Button(model.label("legitimateInterestClaim")) { go(.link(title: title, url: claim)) }
                            .buttonStyle(TcfLinkButtonStyle(look: look))
                            .focused($focus, equals: privacy == nil ? .top : .row("claim"))
                            .accessibilityIdentifier("tcf.vendor.claim")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusSection()
            }
            if let vendor {
                let hasChoice = !vendor.consentPurposes.isEmpty || model.screen.legIntVendors.contains(vendor.id)
                vendorChoices(vendor, look: look, isTop: privacy == nil && claim == nil)
                vendorFacts(vendor, look: look, isTop: privacy == nil && claim == nil && !hasChoice)
            }
        }
    }

    @ViewBuilder
    private func vendorChoices(_ vendor: TcfVendor, look: TcfLook, isTop: Bool) -> some View {
        let consent = !vendor.consentPurposes.isEmpty
        let legInt = model.screen.legIntVendors.contains(vendor.id)
        if consent {
            row(look, key: "vc", title: model.label("consent"), toggle: .vendor(vendor.id), isTop: isTop)
        }
        if legInt {
            row(look, key: "vl", title: model.label("legitimateInterest"), toggle: .vendorLegInt(vendor.id), isTop: isTop && !consent)
        }
    }

    @ViewBuilder
    private func vendorFacts(_ vendor: TcfVendor, look: TcfLook, isTop: Bool) -> some View {
        let purposes = model.label("purposesTitle")
        let lists: [(String, [String])] = [
            ("\(purposes) (\(model.label("consent")))", vendor.consentPurposes.map(model.purposeName)),
            ("\(purposes) (\(model.label("legitimateInterest")))", vendor.legIntPurposes.map(model.purposeName)),
            (model.label("specialPurposesTitle"), vendor.specialPurposes.map(model.specialPurposeName)),
            (model.label("featuresTitle"), vendor.features.map(model.featureName)),
            (model.label("specialFeaturesTitle"), vendor.specialFeatures.map(model.specialFeatureName)),
            (model.label("dataCategories"), vendor.dataCategories),
        ]
        let shown = lists.filter { !$0.1.isEmpty }
        ForEach(Array(shown.enumerated()), id: \.element.0) { index, list in
            let (title, entries) = list
            block(look, focusKey: isTop && index == 0 ? .top : nil) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.headline)
                    ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in bullet(entry) }
                }
            }
        }
        let facts = [vendor.retentionText, vendor.cookieText, vendor.usesNonCookieAccess ? model.label("nonCookieAccess") : nil]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        ForEach(facts, id: \.self) { fact in
            block(look) { Text(fact) }
        }
        if vendor.hasDeviceStorage, let state = model.storage[vendor.id] {
            block(look) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.label("storageTitle")).font(.headline)
                    switch state {
                    case .loading:
                        Text(model.label("storageLoading")).foregroundStyle(look.muted)
                    case .unavailable:
                        Text(model.label("storageUnavailable")).foregroundStyle(look.muted)
                    case .loaded(let entries) where entries.isEmpty:
                        Text(model.label("storageNone")).foregroundStyle(look.muted)
                    case .loaded(let entries):
                        ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in bullet(model.storageLine(entry)) }
                    }
                }
            }
        }
    }

    private func linkLayer(_ url: URL, look: TcfLook) -> some View {
        block(look, focusKey: .top) {
            LinkCodeView(url: url, caption: model.label("scanToOpen"), side: 360)
        }
        .accessibilityIdentifier("tcf.linkCode")
    }

    // MARK: Building blocks

    private func section(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .padding(.top, 24)
            .padding(.horizontal, 20)
    }

    private func bulletList(lead: String, _ entries: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !lead.isEmpty { Text(lead) }
            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in bullet(entry) }
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("•")
            Text(text)
        }
    }

    @ViewBuilder
    private func block<Content: View>(_ look: TcfLook, focusKey: TcfFocus? = nil, @ViewBuilder content: () -> Content) -> some View {
        if let focusKey {
            TcfTextBlock(look: look, content: content())
                .focusable()
                .focused($focus, equals: focusKey)
        } else {
            TcfTextBlock(look: look, content: content())
                .focusable()
        }
    }

    private func row(
        _ look: TcfLook,
        key: String,
        title: String,
        meta: String? = nil,
        toggle: NativeTcfViewModel.Toggle? = nil,
        locked: Bool = false,
        isTop: Bool = false,
        open: (() -> Void)? = nil
    ) -> some View {
        // A row is one focus section, so Up and Down from a switch reach a row that has none.
        HStack(spacing: 24) {
            let label = VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                if let meta, !meta.isEmpty {
                    Text(meta).font(.caption).foregroundStyle(look.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let open {
                Button(action: open) { label }
                    .buttonStyle(TcfRowButtonStyle(look: look))
                    .focused($focus, equals: isTop ? .top : .row(key))
                    .accessibilityIdentifier("tcf.row.\(key)")
            } else {
                TcfTextBlock(look: look, content: label)
                    .focusable(toggle == nil)
                    .focused($focus, equals: isTop && toggle == nil ? .top : .row(key))
            }
            if let toggle {
                let isOn = model.isOn(toggle)
                Button { model.flip(toggle) } label: { TcfSwitch(isOn: isOn, look: look) }
                    .buttonStyle(TcfSwitchButtonStyle())
                    .disabled(locked)
                    .focused($focus, equals: isTop && open == nil ? .top : .toggle(key))
                    .accessibilityIdentifier("tcf.toggle.\(key)")
                    .accessibilityValue(isOn ? "1" : "0")
            }
        }
        .id("row:\(key)")
        .focusSection()
    }
}

#endif
