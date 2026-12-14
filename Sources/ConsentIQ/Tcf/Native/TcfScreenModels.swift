import Foundation

/// What the visitor chose, as IAB ids; the server turns it into a TC string.
struct TcfChoices: Codable, Equatable, Sendable {
    var purposeConsents: Set<Int>
    var purposeLegInts: Set<Int>
    var specialFeatureOptins: Set<Int>
    var vendorConsents: Set<Int>
    var vendorLegInts: Set<Int>
    var atpConsents: Set<Int>

    static let none = TcfChoices(
        purposeConsents: [], purposeLegInts: [], specialFeatureOptins: [],
        vendorConsents: [], vendorLegInts: [], atpConsents: []
    )

    enum CodingKeys: String, CodingKey {
        case purposeConsents, purposeLegInts, specialFeatureOptins, vendorConsents, vendorLegInts, atpConsents
    }

    init(
        purposeConsents: Set<Int>, purposeLegInts: Set<Int>, specialFeatureOptins: Set<Int>,
        vendorConsents: Set<Int>, vendorLegInts: Set<Int>, atpConsents: Set<Int>
    ) {
        self.purposeConsents = purposeConsents
        self.purposeLegInts = purposeLegInts
        self.specialFeatureOptins = specialFeatureOptins
        self.vendorConsents = vendorConsents
        self.vendorLegInts = vendorLegInts
        self.atpConsents = atpConsents
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func ids(_ key: CodingKeys) throws -> Set<Int> {
            Set(try container.decodeIfPresent([Int].self, forKey: key) ?? [])
        }
        purposeConsents = try ids(.purposeConsents)
        purposeLegInts = try ids(.purposeLegInts)
        specialFeatureOptins = try ids(.specialFeatureOptins)
        vendorConsents = try ids(.vendorConsents)
        vendorLegInts = try ids(.vendorLegInts)
        atpConsents = try ids(.atpConsents)
    }

    // Sorted, so the same choices always encode to the same body.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(purposeConsents.sorted(), forKey: .purposeConsents)
        try container.encode(purposeLegInts.sorted(), forKey: .purposeLegInts)
        try container.encode(specialFeatureOptins.sorted(), forKey: .specialFeatureOptins)
        try container.encode(vendorConsents.sorted(), forKey: .vendorConsents)
        try container.encode(vendorLegInts.sorted(), forKey: .vendorLegInts)
        try container.encode(atpConsents.sorted(), forKey: .atpConsents)
    }
}

/// A purpose, special purpose, feature or special feature with IAB's standard text.
struct TcfItem: Decodable, Equatable, Sendable, Identifiable {
    let id: Int
    let name: String
    let description: String
    let illustrations: [String]
    let partnerCountLabel: String?

    enum CodingKeys: String, CodingKey {
        case id, name, description, illustrations, partnerCountLabel
    }

    init(id: Int, name: String, description: String = "", illustrations: [String] = [], partnerCountLabel: String? = nil) {
        self.id = id
        self.name = name
        self.description = description
        self.illustrations = illustrations
        self.partnerCountLabel = partnerCountLabel
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
        illustrations = try container.decodeIfPresent([String].self, forKey: .illustrations) ?? []
        partnerCountLabel = try container.decodeIfPresent(String.self, forKey: .partnerCountLabel)
    }
}

/// An IAB vendor as the property lists it, its legal bases already narrowed by publisher restrictions.
struct TcfVendor: Decodable, Equatable, Sendable, Identifiable {
    let id: Int
    let name: String
    let consentPurposes: [Int]
    let legIntPurposes: [Int]
    let flexiblePurposes: [Int]
    let specialPurposes: [Int]
    let features: [Int]
    let specialFeatures: [Int]
    let dataCategories: [String]
    let retentionText: String?
    let cookieText: String?
    let usesNonCookieAccess: Bool
    let policyUrl: String?
    let legIntClaimUrl: String?
    let hasDeviceStorage: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, consentPurposes, legIntPurposes, flexiblePurposes, specialPurposes, features, specialFeatures
        case dataCategories, retentionText, cookieText, usesNonCookieAccess, policyUrl, legIntClaimUrl, hasDeviceStorage
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func ids(_ key: CodingKeys) throws -> [Int] { try container.decodeIfPresent([Int].self, forKey: key) ?? [] }
        id = try container.decode(Int.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        consentPurposes = try ids(.consentPurposes)
        legIntPurposes = try ids(.legIntPurposes)
        flexiblePurposes = try ids(.flexiblePurposes)
        specialPurposes = try ids(.specialPurposes)
        features = try ids(.features)
        specialFeatures = try ids(.specialFeatures)
        dataCategories = try container.decodeIfPresent([String].self, forKey: .dataCategories) ?? []
        retentionText = try container.decodeIfPresent(String.self, forKey: .retentionText)
        cookieText = try container.decodeIfPresent(String.self, forKey: .cookieText)
        usesNonCookieAccess = try container.decodeIfPresent(Bool.self, forKey: .usesNonCookieAccess) ?? false
        policyUrl = try container.decodeIfPresent(String.self, forKey: .policyUrl)
        legIntClaimUrl = try container.decodeIfPresent(String.self, forKey: .legIntClaimUrl)
        hasDeviceStorage = try container.decodeIfPresent(Bool.self, forKey: .hasDeviceStorage) ?? false
    }
}

/// One of Google's Additional Consent providers.
struct TcfAtp: Decodable, Equatable, Sendable, Identifiable {
    let id: Int
    let name: String
    let policyUrl: String?
}

/// One of the app's own consent categories, shown beside the IAB purposes.
struct TcfCategory: Decodable, Equatable, Sendable, Identifiable {
    let code: String
    let name: String
    let description: String?
    let isRequired: Bool

    var id: String { code }

    enum CodingKeys: String, CodingKey {
        case code, name, description, isRequired
    }

    init(code: String, name: String, description: String? = nil, isRequired: Bool = false) {
        self.code = code
        self.name = name
        self.description = description
        self.isRequired = isRequired
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = try container.decode(String.self, forKey: .code)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? code
        description = try container.decodeIfPresent(String.self, forKey: .description)
        isRequired = try container.decodeIfPresent(Bool.self, forKey: .isRequired) ?? false
    }
}

/// The first layer's text, written by the server from IAB's required content.
struct TcfFirstLayer: Decodable, Equatable, Sendable {
    let intro: String
    let purposesLead: String
    let purposes: [String]
    let specialFeaturesLead: String?
    let specialFeatures: [String]
    let legitimateInterestNote: String?
    let ownCookiesLead: String?
    let scopeAndWithdrawal: String
    let partnersLink: String
    let legitimateInterestLink: String?

    enum CodingKeys: String, CodingKey {
        case intro, purposesLead, purposes, specialFeaturesLead, specialFeatures, legitimateInterestNote
        case ownCookiesLead, scopeAndWithdrawal, partnersLink, legitimateInterestLink
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        intro = try container.decode(String.self, forKey: .intro)
        purposesLead = try container.decodeIfPresent(String.self, forKey: .purposesLead) ?? ""
        purposes = try container.decodeIfPresent([String].self, forKey: .purposes) ?? []
        specialFeaturesLead = try container.decodeIfPresent(String.self, forKey: .specialFeaturesLead)
        specialFeatures = try container.decodeIfPresent([String].self, forKey: .specialFeatures) ?? []
        legitimateInterestNote = try container.decodeIfPresent(String.self, forKey: .legitimateInterestNote)
        ownCookiesLead = try container.decodeIfPresent(String.self, forKey: .ownCookiesLead)
        scopeAndWithdrawal = try container.decode(String.self, forKey: .scopeAndWithdrawal)
        partnersLink = try container.decode(String.self, forKey: .partnersLink)
        legitimateInterestLink = try container.decodeIfPresent(String.self, forKey: .legitimateInterestLink)
    }
}

/// Everything the native TCF screens show, in one language, from `POST /api/public/tcf/{key}/screen`.
struct TcfScreenModel: Decodable, Equatable, Sendable {
    let language: String
    let vendorListVersion: Int
    let tcfPolicyVersion: Int?
    let labels: [String: String]
    let firstLayer: TcfFirstLayer
    let purposes: [TcfItem]
    /// The legitimate interest layer's purposes; one used on no consent basis is missing from `purposes`.
    let legIntPurposeItems: [TcfItem]
    let specialFeatures: [TcfItem]
    let specialPurposes: [TcfItem]
    let features: [TcfItem]
    let vendors: [TcfVendor]
    let legIntPurposes: [Int]
    let legIntVendors: [Int]
    let atps: [TcfAtp]
    let categories: [TcfCategory]
    let initialChoices: TcfChoices
    let initialConsent: ConsentState

    enum CodingKeys: String, CodingKey {
        case language, vendorListVersion, tcfPolicyVersion, labels, firstLayer, purposes, legIntPurposeItems, specialFeatures
        case specialPurposes, features, vendors, legIntPurposes, legIntVendors, atps, categories
        case initialChoices, initialConsent
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? "en"
        vendorListVersion = try container.decode(Int.self, forKey: .vendorListVersion)
        tcfPolicyVersion = try container.decodeIfPresent(Int.self, forKey: .tcfPolicyVersion)
        // A count label the server could not pre-fill is no reason to fail the whole screen.
        labels = (try container.decodeIfPresent([String: JSONValue].self, forKey: .labels) ?? [:])
            .compactMapValues { if case .string(let text) = $0 { return text } else { return nil } }
        firstLayer = try container.decode(TcfFirstLayer.self, forKey: .firstLayer)
        purposes = try container.decodeIfPresent([TcfItem].self, forKey: .purposes) ?? []
        legIntPurposeItems = try container.decodeIfPresent([TcfItem].self, forKey: .legIntPurposeItems) ?? []
        specialFeatures = try container.decodeIfPresent([TcfItem].self, forKey: .specialFeatures) ?? []
        specialPurposes = try container.decodeIfPresent([TcfItem].self, forKey: .specialPurposes) ?? []
        features = try container.decodeIfPresent([TcfItem].self, forKey: .features) ?? []
        vendors = try container.decodeIfPresent([TcfVendor].self, forKey: .vendors) ?? []
        legIntPurposes = try container.decodeIfPresent([Int].self, forKey: .legIntPurposes) ?? []
        legIntVendors = try container.decodeIfPresent([Int].self, forKey: .legIntVendors) ?? []
        atps = try container.decodeIfPresent([TcfAtp].self, forKey: .atps) ?? []
        categories = try container.decodeIfPresent([TcfCategory].self, forKey: .categories) ?? []
        initialChoices = try container.decodeIfPresent(TcfChoices.self, forKey: .initialChoices) ?? .none
        initialConsent = try container.decodeIfPresent(ConsentState.self, forKey: .initialConsent) ?? [:]
    }
}

extension TcfScreenModel {
    /// The same vendors, purposes, features and providers, whatever the vendor list's version.
    func describesSameChoices(as other: TcfScreenModel) -> Bool {
        vendors == other.vendors && purposes == other.purposes && legIntPurposeItems == other.legIntPurposeItems
            && specialFeatures == other.specialFeatures && specialPurposes == other.specialPurposes
            && features == other.features && atps == other.atps && categories == other.categories
    }
}

/// The `/screen` answer: the stored decision stands, or the screens to show.
enum TcfScreenResponse: Decodable, Equatable, Sendable {
    case current
    case show(TcfScreenModel)

    enum CodingKeys: String, CodingKey { case state, screen }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .state) {
        case "current":
            self = .current
        case "show":
            self = .show(try container.decode(TcfScreenModel.self, forKey: .screen))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .state, in: container, debugDescription: "Unknown state \(other)")
        }
    }
}

struct TcfScreenRequest: Encodable, Sendable {
    let stored: JSONValue?
    let reopen: Bool
    let langs: [String]
    /// The app's saved category choices, sent on reopen so the screen starts from them.
    var consent: ConsentState?

    enum CodingKeys: String, CodingKey { case stored, reopen, langs, consent }

    // `stored` is sent as null rather than left out, as the contract asks.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(stored ?? .null, forKey: .stored)
        try container.encode(reopen, forKey: .reopen)
        try container.encode(langs, forKey: .langs)
        try container.encodeIfPresent(consent, forKey: .consent)
    }
}

enum TcfScope: String, Codable, Sendable {
    case all
    case none
    case custom
}

struct TcfEncodeRequest: Encodable, Sendable {
    let scope: TcfScope
    /// 1 when decided on the first layer, 2 in the detail layers (the TC string's ConsentScreen).
    let screen: Int
    let vendorListVersion: Int
    let choices: TcfChoices?
    let consent: ConsentState?
    /// The screen's language, which becomes the TC string's ConsentLanguage.
    var language: String?
}

/// The `/encode` answer, the same shapes the hosted page's `decision` message carries.
struct TcfEncodeResponse: Decodable, Sendable {
    let tcString: String
    let addtlConsent: String?
    let keys: [String: JSONValue]
    let stored: JSONValue?
    let consent: ConsentState

    enum CodingKeys: String, CodingKey { case tcString, addtlConsent, keys, stored, consent }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tcString = try container.decode(String.self, forKey: .tcString)
        addtlConsent = try container.decodeIfPresent(String.self, forKey: .addtlConsent)
        keys = try container.decode([String: JSONValue].self, forKey: .keys)
        stored = try container.decodeIfPresent(JSONValue.self, forKey: .stored)
        consent = try container.decodeIfPresent(ConsentState.self, forKey: .consent) ?? [:]
    }
}

/// A vendor's device storage disclosure, from `GET /api/public/tcf/{key}/device-storage/{id}`.
struct TcfDeviceStorage: Decodable, Equatable, Sendable {
    let identifier: String
    let type: String
    let maxAgeSeconds: Int?
    let domains: [String]

    enum CodingKeys: String, CodingKey { case identifier, type, maxAgeSeconds, domains }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        identifier = try container.decode(String.self, forKey: .identifier)
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? "cookie"
        maxAgeSeconds = try? container.decodeIfPresent(Int.self, forKey: .maxAgeSeconds)
        domains = try container.decodeIfPresent([String].self, forKey: .domains) ?? []
    }
}
