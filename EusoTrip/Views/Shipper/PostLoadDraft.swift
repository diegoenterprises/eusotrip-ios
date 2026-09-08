//
//  PostLoadDraft.swift
//  EusoTrip — Shipper · Post-a-Load wizard shared state.
//
//  Threaded through 250–259 wizard steps. The 4-step canonical flow
//  (Lane → Equipment → Pricing → Review) reads + writes one draft;
//  sub-forms (multi-stop · hazmat · reefer) bind to the same draft so
//  there's one source of truth and one final `shippers.create` call.
//
//  No mocks: all field defaults are nil / empty so a partially-filled
//  draft renders em-dash sentinels until the shipper supplies the
//  field. Validation runs on each Next-button press and surfaces a
//  real inline error per field.
//

import SwiftUI

/// One machine-evaluable operational fact for an industry workflow.
///
/// Mirrors the server's `IndustryOperationalFactRequirement.valueType`
/// (`server/services/industryVerticalRegistry.ts`): a fact is a string, a
/// positive number, or a boolean, and the server checks the TYPE, not just
/// presence — a `"true"` string never satisfies a boolean determination.
///
/// The same value set travels on BOTH `industryVerticals.assessDraft`
/// (`operationalFacts`) and `shippers.create` (`verticalData`), because
/// `validateIndustryVerticalAssessmentForLoad` compares the two JSON objects
/// and rejects the assessment as stale when they differ.
enum IndustryOperationalFact: Encodable, Hashable {
    case text(String)
    case texts([String])
    case number(Double)
    case flag(Bool)

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .text(let value):   try container.encode(value)
        case .texts(let value):  try container.encode(value)
        case .number(let value): try container.encode(value)
        case .flag(let value):   try container.encode(value)
        }
    }
}

struct IndustryWorkflowHandoff {
    let sectorId: String
    let ruleSetId: Int
    let workflowId: String
    let productName: String?
    let cargoType: String?
    let trailerCode: String?
    let requiredEndorsements: [String]
    let specialEquipment: [String]
    let accessorialAllowList: [String]
    let hazmatAuthRequired: Bool
    let preCoolRequired: Bool
    let continuousMonitoring: Bool
}

@MainActor
final class PostLoadDraft: ObservableObject {

    // MARK: - Step 0 · Mode + country

    /// Logistics mode. Drives the entire wizard's equipment list,
    /// regulatory checklist, and downstream compliance routing.
    /// `truck` covers all 12 truck-vertical roles; `rail` covers
    /// the 6 rail-vertical roles; `vessel` covers the 6 maritime
    /// roles. Drives `TripVertical` everywhere downstream.
    enum Mode: String, CaseIterable, Identifiable {
        case truck, rail, vessel
        var id: String { rawValue }
        var label: String {
            switch self { case .truck: return "Truck"; case .rail: return "Rail"; case .vessel: return "Vessel" }
        }
        var symbol: String {
            switch self { case .truck: return "truck.box"; case .rail: return "tram.fill"; case .vessel: return "ferry" }
        }
    }

    /// Exact ISO-3166 country pair. It identifies the movement geography;
    /// only the server-issued jurisdiction policy may decide which rules,
    /// records, documents, units, or authorizations apply.
    struct Country: Hashable, Identifiable, Sendable {
        let rawValue: String

        static let unselected = Country(rawValue: "")
        static let US = Country(rawValue: "US")
        static let CA = Country(rawValue: "CA")
        static let MX = Country(rawValue: "MX")
        static let GH = Country(rawValue: "GH")
        static let BD = Country(rawValue: "BD")
        static let IN = Country(rawValue: "IN")
        static let NG = Country(rawValue: "NG")
        static let DO = Country(rawValue: "DO")
        static let UK = Country(rawValue: "GB")
        // Legacy coarse values can still be compared while an unfinished
        // local draft is inspected, but they are not exact countries and can
        // never post.
        static let EU = Country(rawValue: "EU")
        static let Asia = Country(rawValue: "ASIA")

        private static let exactISOCodes: Set<String> = Set(
            Locale.Region.isoRegions
                .map(\.identifier)
                .filter { $0.count == 2 }
                .map { $0.uppercased() }
        )

        static let supportedGroundCases: [Country] = [
            .US, .CA, .MX, .GH, .BD, .IN, .NG, .DO,
        ]

        static let allCases: [Country] = [.unselected] + exactISOCodes
            .map(Country.init(rawValue:))
            .sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }

        init(rawValue: String) {
            self.rawValue = rawValue
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
        }

        var id: String { rawValue.isEmpty ? "unselected" : rawValue }

        var isExactISO: Bool { Self.exactISOCodes.contains(rawValue) }

        init?(serverCountryCode: String) {
            let code = serverCountryCode
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            let canonical = code == "UK" ? "GB" : code
            guard Self.exactISOCodes.contains(canonical) else { return nil }
            self.init(rawValue: canonical)
        }

        var label: String {
            if self == .unselected { return "Choose country" }
            if self == .EU { return "European Union" }
            if self == .Asia { return "Asia (other)" }
            return Locale.current.localizedString(forRegionCode: rawValue) ?? rawValue
        }

        var flag: String {
            guard isExactISO else { return "" }
            return rawValue.unicodeScalars.compactMap { scalar in
                UnicodeScalar(127397 + scalar.value).map(String.init)
            }.joined()
        }

        /// HERE ISO-3166 alpha-3 code for autosuggest country-bias; nil for
        /// countries without an authored conversion. An unbiased lookup is
        /// preferable to silently searching the wrong country.
        var hereCountryCode: String? {
            [
                "US": "USA", "CA": "CAN", "MX": "MEX", "GH": "GHA",
                "BD": "BGD", "IN": "IND", "NG": "NGA", "DO": "DOM",
                "GB": "GBR",
            ][rawValue]
        }
    }

    @Published var mode: Mode = .truck
    @Published var originCountry: Country = .unselected
    @Published var destinationCountry: Country = .unselected

    /// Cross-border = origin and destination differ. Drives a
    /// "Customs broker" sub-form on Step 2 + USMCA / VUCEM / CARM
    /// indicator chips on the Review screen.
    var isCrossBorder: Bool {
        originCountry.isExactISO && destinationCountry.isExactISO
            && originCountry != destinationCountry
    }

    /// USMCA-eligible lanes (US-CA-MX). Drives a verbatim chip on
    /// Review.
    var isUSMCA: Bool {
        let usmca: Set<Country> = [.US, .CA, .MX]
        return usmca.contains(originCountry) && usmca.contains(destinationCountry)
            && originCountry != destinationCountry
    }

    /// U.S. road credentials are only meaningful when a Truck lane enters
    /// U.S. jurisdiction. Other countries and modes are governed by their
    /// exact server-issued country/mode policy receipt.
    var laneUsesUSRoadRules: Bool {
        mode == .truck && (originCountry == .US || destinationCountry == .US)
    }

    /// AAR terminology is retained only for Rail lanes touching the North
    /// American interchange network. Other Rail lanes collect neutral operator
    /// and car-class identifiers instead of relabeling them as AAR evidence.
    var laneUsesNorthAmericanRailIdentity: Bool {
        let northAmericanRail: Set<Country> = [.US, .CA, .MX]
        return mode == .rail
            && (northAmericanRail.contains(originCountry)
                || northAmericanRail.contains(destinationCountry))
    }

    func reconcileCountrySensitiveRequirements() {
        guard !laneUsesUSRoadRules else { return }
        requiredEndorsements.removeAll()
        minSafetyRating = ""
    }

    // MARK: - Step 1 · Lane

    @Published var origin: String = ""
    @Published var destination: String = ""
    @Published private(set) var originReplacementID = UUID()
    @Published private(set) var destinationReplacementID = UUID()
    /// Geocoded coordinates captured by `HereAddressField` (HERE
    /// autosuggest selection or "lat,lng" paste). Sent with
    /// `shippers.create` so the load detail map renders the lane and
    /// the server can route distance directly without re-geocoding.
    /// Falls back to server-side geocode on shippers.create when nil.
    @Published var originLat: Double? = nil
    @Published var originLng: Double? = nil
    @Published var destLat: Double? = nil
    @Published var destLng: Double? = nil
    @Published var pickupDate: Date? = nil
    @Published var deliveryDate: Date? = nil
    @Published var stops: [Stop] = []   // optional intermediate stops

    // Replace a whole endpoint explicitly, even when its label is unchanged.
    // Background coordinate resolution must not advance these identities.
    func replaceOrigin(text: String, lat: Double? = nil, lng: Double? = nil, country: Country) {
        originReplacementID = UUID()
        origin = text
        originLat = lat
        originLng = lng
        originCountry = country
    }

    func replaceDestination(text: String, lat: Double? = nil, lng: Double? = nil, country: Country) {
        destinationReplacementID = UUID()
        destination = text
        destLat = lat
        destLng = lng
        destinationCountry = country
    }

    // MARK: - Step 2 · Equipment + cargo

    /// Server enum (loads.create accepts these literals only).
    enum CargoType: String, CaseIterable, Identifiable {
        case general, hazmat, refrigerated, oversized, liquid, gas, chemicals, petroleum
        var id: String { rawValue }
        var label: String {
            switch self {
            case .general:      return "General freight"
            case .hazmat:       return "Hazmat"
            case .refrigerated: return "Refrigerated"
            case .oversized:    return "Oversized"
            case .liquid:       return "Liquid (tanker)"
            case .gas:          return "Gas (tanker)"
            case .chemicals:    return "Chemicals"
            case .petroleum:    return "Petroleum"
            }
        }
    }

    @Published var cargoType: CargoType = .general
    @Published var equipmentType: String = ""
    @Published var weight: Double? = nil
    /// Explicit mass unit for `weight`. Country never selects this silently;
    /// the poster declares the unit and the exact same token travels through
    /// classification, industry assessment, persistence, and readback.
    @Published var weightUnit: String = ""
    @Published var commodity: String = ""

    // ── T-005 / T-006 (canonical lock-in, 2026-05-20) ──
    // Canonical industry vertical (from Models/Vertical.swift) and trailer
    // code (Models/TrailerCode.swift). Replaces the old free-form
    // `equipmentType: String` for the truck-mode happy path; rail / vessel
    // modes still write the legacy String until T-034 lands the
    // RailCarKind + VesselClassKind UI. Both nullable so a partially-built
    // draft (no vertical chosen yet) renders the full TrailerCode list.
    /// Selected industry vertical (12 canonical buckets). Drives the
    /// trailer filter on Step 2 and the document requirements on Step 4.
    @Published var vertical: Vertical? = nil
    @Published var industrySectorId: String? = nil
    @Published var industryRuleSetId: Int? = nil
    @Published var industryAssessmentId: String? = nil
    @Published var industryAssessmentStatus: String? = nil
    @Published var industryAssessmentWarnings: [String] = []
    @Published var industryAssessmentError: String? = nil
    @Published var isAssessingIndustry: Bool = false
    @Published var industryReviewAcknowledged: Bool = false
    /// Operational facts the POSTER supplied for the selected workflow, keyed
    /// by the server's fact key (`productType`, `vehicleCount`, `dscsaCovered`
    /// …). Nine of the twelve canonical workflows — and five sectors — require
    /// at least one, and the assessment returns `needs_input` until they are
    /// present, which blocks the post.
    ///
    /// Facts the wizard already owns are derived in `derivedOperationalFacts`;
    /// anything set here wins, because a poster's answer outranks a mapping.
    /// Nothing is ever defaulted: a sector's boolean determinations
    /// (`dscsaCovered`, `fsmaCovered`, `coveredInterstateMove`,
    /// `veterinaryMovementDocumentRequired`) are legal calls only the poster
    /// can make, so they are never derived.
    @Published var operationalFacts: [String: IndustryOperationalFact] = [:]
    private var industryAssessmentRequestId = UUID()
    /// Selected trailer code. When set, `equipmentType` is kept synced
    /// to `trailer.rawValue` so legacy server-side parsers keep working.
    /// Server payload `shippers.create.trailer` reads this when present.
    @Published var trailer: TrailerCode? = nil

    // T-034 · 2026-05-20 — Cross-track identifier fields.
    // Rendered conditionally on the Step 2 equipment screen by mode:
    //   rail   → operator / wagon mark + car class (AAR only when applicable)
    //   vessel → BIC + ISO 6346 + IMO + MMSI
    // All optional/empty when unused. Stuffed into composedNotes() at
    // submit time as `[RAIL] MARKS=BNSF AAR=C113` or `[VESSEL] BIC=...`
    // blocks until `shippers.create` gains structured columns
    // (T-034b platform backlog).

    /// Rail mode — AAR reporting marks (e.g., "BNSF", "UP", "CSXT").
    @Published var reportingMarks: String = ""
    /// Rail mode — AAR car class code (e.g., "C113" for covered hopper,
    /// "T108" for tank car). Disambiguates equipment beyond the
    /// canonical RailCarKind enum which only captures families.
    @Published var aarClass: String = ""
    /// Vessel mode — BIC code (Bureau International des Containers).
    /// Standard 11-char container ID e.g., "MSCU1234567".
    @Published var bicCode: String = ""
    /// Vessel mode — ISO 6346 size + type code, 4 chars (e.g., "45G1"
    /// for 40' high-cube general-purpose container).
    @Published var isoCode: String = ""
    /// Vessel mode — IMO number (7-digit International Maritime
    /// Organization vessel identifier, e.g., "9123456").
    @Published var imoNumber: String = ""
    /// Vessel mode — MMSI (Maritime Mobile Service Identity), 9 digits.
    @Published var mmsi: String = ""

    /// T-009 · 2026-05-20 — canonical attached-documents set. Step 4
    /// Review surfaces every required document for the (vertical,
    /// isCrossBorder) tuple via `DocumentRequirements.forShipment(...)`
    /// and lets the shipper mark each one as on-file. The submit gate
    /// blocks Post when any document required at DRAFT / POSTED with
    /// `blocking == true` isn't in this set — later-state docs (LOADED /
    /// DELIVERED) ride along so the catalyst's load detail shows the
    /// full checklist, but they don't block the marketplace post.
    @Published var attachedDocuments: Set<DocumentType> = []

    // Hazmat sub-fields (only relevant when cargoType == .hazmat or
    // when equipmentType is a tanker spec'd for UN-coded cargo).
    @Published var unNumber: String = ""
    @Published var hazmatClass: String = ""
    @Published var packingGroup: String = ""
    @Published var properShippingName: String = ""
    @Published var ergGuide: Int? = nil
    @Published var chemtrecPhone: String = ""

    // ─── 2026-08-07 · cargo-classification attestation ────────────────
    // The poster's determination + evidence, on the ONE shared primitive
    // (Views/Components/CargoClassificationAttestation). Required by
    // `shippers.create` AND `industryVerticals.assessDraft`. Starts empty
    // — no determination, no source, no evidence reference. The fields
    // above may SUGGEST an identity to the control; they never establish
    // one, and they are never submitted as the attestation.
    @Published var classification = CargoClassificationAttestation()

    // Reefer sub-fields.
    @Published var reeferTempLow: Double? = nil
    @Published var reeferTempHigh: Double? = nil
    /// Explicit F/C declaration. No locale or country implies a temperature
    /// unit because contracts can use either even within one jurisdiction.
    @Published var reeferTemperatureUnit: String = ""
    @Published var preCoolRequired: Bool = false
    @Published var continuousMode: Bool = true

    // MARK: - Step 2.5 · Catalyst / load requirements (web parity)
    //
    // Mirrors the web `LoadCreationWizard.tsx` step-4 fields the iOS
    // wizard was previously missing. Founder report 2026-05-06 —
    // "shipper post load wizard is missing some details, theres no
    // options for adding escort or escort requirement. or equipment
    // requirement thers a few key things missing."
    //
    // Each field threads into `shippers.create` so the load lands
    // server-side with the same metadata web posters set, and
    // downstream surfaces (driver eligibility filter, escort
    // marketplace, rate-board minimum-tier filter) light up
    // immediately.

    /// True when the load needs a lead/chase escort (oversized,
    /// hazmat-9, certain UN-coded chemicals). Drives the canonical
    /// EscortJobMarketplace inclusion + auto-routes the load to
    /// escort dispatch when posted.
    @Published var requiresEscort: Bool = false
    /// Optional escort headcount — 1 lead, 2 lead+chase, 3+ for
    /// permitted oversized convoys. nil = "router decides".
    @Published var escortCount: Int? = nil
    /// U.S. CDL / port credentials the assigned Truck driver must hold.
    /// Canonical values: "TWIC", "Hazmat", "Tanker", "DoublesTriples",
    /// "Passenger", "School Bus". Multi-select on the wizard step.
    @Published var requiredEndorsements: [String] = []
    /// Special equipment the trailer must carry — "tarps",
    /// "chains", "straps", "edge_protectors", "load_locks",
    /// "liftgate", "ramps", "pallet_jack". Multi-select.
    @Published var specialEquipment: [String] = []
    /// Optional explicit minimum insurance amount and ISO currency. It starts
    /// empty because country, mode, cargo and contract authority must not be
    /// replaced by a U.S.-dollar default.
    @Published var minInsuranceCoverage: String = ""
    /// Optional FMCSA safety rating gate for U.S. Truck lanes. Canonical values:
    /// "satisfactory" | "conditional" | "unrated" | "any". The
    /// scheduler / book-now flow rejects bidders whose rating is
    /// below this floor.
    @Published var minSafetyRating: String = ""
    /// Hazmat operating-authority required on the catalyst's
    /// MC docket. Auto-true when `cargoType == .hazmat`.
    @Published var hazmatAuthRequired: Bool = false
    /// Allowlist of catalyst userIds that can see / bid on this load.
    /// Empty = open marketplace.
    @Published var preferredCatalystIds: [Int] = []
    /// Blocklist of catalyst userIds. Bids from these carriers are
    /// auto-rejected.
    @Published var blockedCatalystIds: [Int] = []
    /// True = only catalysts with an active contract for this lane
    /// can bid. False = open spot market.
    @Published var contractOnly: Bool = false
    /// Requests a funded-payment prerequisite before award. The server's
    /// current award, banking-instrument and settlement policy remains the
    /// authority; this client flag never proves funds are present.
    @Published var escrowRequired: Bool = false
    /// Optional appointment window enforcement. When true, the driver
    /// can't depart pickup until the EusoTicket appointment slot
    /// matches.
    @Published var appointmentRequired: Bool = false

    // MARK: - Step 3 · Pricing

    @Published var rate: Double? = nil
    @Published var fuelSurchargeRate: Double? = nil
    @Published var accessorialsAllowed: [String] = []
    @Published var contractTier: String = ""
    @Published var notes: String = ""

    /// Pricing strategy — matches the web wizard's step-6 enum.
    /// "auction" | "book_now" | "target".
    @Published var pricingStrategy: String = "auction"
    @Published var bookNowRate: Double? = nil
    @Published var minimumBid:   Double? = nil
    @Published var targetRate:   Double? = nil
    /// Auction window in hours (web default = 24).
    @Published var biddingDurationHours: Int = 24
    /// Explicit ISO 4217 commercial currency. Geography never chooses it.
    @Published var currencyCode: String = ""
    /// Explicit pricing basis accepted by the server for the selected mode.
    @Published var rateUnit: String = ""
    /// Worldscale-100 flat reference supplied with a Worldscale proposal.
    /// It is never guessed from a route or market table on-device.
    @Published var worldscaleFlatReference: Double? = nil

    struct RateUnitOption: Identifiable, Hashable {
        let id: String
        let label: String
    }

    /// Exact server wire values for the selected mode. The labels are
    /// currency-neutral because `currencyCode` carries the negotiated ISO 4217
    /// currency independently; the legacy `usd_` token must never make a GHS,
    /// BDT, INR, NGN, or DOP transaction look like U.S. dollars.
    var rateUnitOptions: [RateUnitOption] {
        let options: [(String, String)]
        switch mode {
        case .truck:
            options = [
                ("usd_per_mile", "Per mile"),
                ("usd_per_ton_mile", "Per ton-mile"),
                ("usd_per_metric_ton", "Per metric tonne"),
                ("usd_per_short_ton", "Per short ton"),
                ("usd_per_bbl", "Per barrel"),
                ("usd_per_hour", "Per hour"),
                ("flat", "Flat amount"),
                ("usd_total", "Total amount"),
            ]
        case .rail:
            options = [
                ("usd_per_car_mile", "Per car-mile"),
                ("usd_per_ton_mile", "Per ton-mile"),
                ("usd_per_metric_ton", "Per metric tonne"),
                ("usd_per_short_ton", "Per short ton"),
                ("usd_per_feu", "Per FEU"),
                ("usd_per_teu", "Per TEU"),
                ("flat", "Flat amount"),
                ("usd_total", "Total amount"),
            ]
        case .vessel:
            options = [
                ("worldscale", "Worldscale"),
                ("usd_per_metric_ton", "Per metric tonne"),
                ("usd_per_short_ton", "Per short ton"),
                ("usd_per_feu", "Per FEU"),
                ("usd_per_teu", "Per TEU"),
                ("usd_per_bbl", "Per barrel"),
                ("usd_per_hour", "Per hour"),
                ("flat", "Flat amount"),
                ("usd_total", "Total amount"),
            ]
        }
        return options.map { RateUnitOption(id: $0.0, label: $0.1) }
    }

    var selectedRateUnitLabel: String? {
        rateUnitOptions.first(where: { $0.id == rateUnit })?.label
    }

    var hasValidCommercialBasis: Bool {
        let currency = currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return currency.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil
            && rateUnitOptions.contains(where: { $0.id == rateUnit })
    }
    /// Explicit, negotiated commercial authority required for every truck
    /// load. Starts empty; no market-rate or grace-period defaults are applied.
    @Published var truckDetentionTermsDraft = TruckDetentionTermsDraft()

    // MARK: - Server-owned jurisdiction policy

    @Published var jurisdictionPolicy: JurisdictionPolicySnapshot? = nil
    @Published var jurisdictionPolicyError: String? = nil
    @Published var isResolvingJurisdictionPolicy: Bool = false

    // MARK: - Submit state

    @Published var isPosting: Bool = false
    @Published var postError: String? = nil
    @Published var postedLoadNumber: String? = nil
    @Published var postedLoadId: String? = nil
    @Published var isHydratingDraft: Bool = false
    @Published var hydrateError: String? = nil
    @Published var hydratedDraftId: String? = nil

    private var serverDraftHydrationTask: Task<ServerDraft, Error>? = nil
    private var serverDraftHydrationId: String? = nil
    private var serverDraftHydrationGeneration: UInt64 = 0

    /// Server-emitted `LD-` number once the load lands. Cleared when
    /// the user starts a new draft.
    func reset() {
        cancelServerDraftHydration()
        mode = .truck
        replaceOrigin(text: "", country: .unselected)
        replaceDestination(text: "", country: .unselected)
        pickupDate = nil; deliveryDate = nil
        stops = []; cargoType = .general; equipmentType = ""
        vertical = nil; trailer = nil
        industrySectorId = nil; industryRuleSetId = nil
        industryAssessmentId = nil; industryAssessmentStatus = nil
        industryAssessmentWarnings = []; industryAssessmentError = nil
        isAssessingIndustry = false; industryReviewAcknowledged = false
        operationalFacts = [:]; submittedOperationalFacts = [:]
        industryAssessmentRequestId = UUID()
        attachedDocuments = []
        reportingMarks = ""; aarClass = ""
        bicCode = ""; isoCode = ""; imoNumber = ""; mmsi = ""
        ePodLockOverride = nil
        weight = nil; weightUnit = ""; commodity = ""
        unNumber = ""; hazmatClass = ""; packingGroup = ""
        properShippingName = ""; ergGuide = nil; chemtrecPhone = ""
        reeferTempLow = nil; reeferTempHigh = nil; reeferTemperatureUnit = ""
        preCoolRequired = false; continuousMode = true
        // Web-parity catalyst-requirement fields
        requiresEscort = false; escortCount = nil
        requiredEndorsements = []; specialEquipment = []
        minInsuranceCoverage = ""; minSafetyRating = ""
        hazmatAuthRequired = false
        preferredCatalystIds = []; blockedCatalystIds = []
        contractOnly = false; escrowRequired = false
        appointmentRequired = false
        rate = nil; fuelSurchargeRate = nil
        accessorialsAllowed = []; contractTier = ""; notes = ""
        pricingStrategy = "auction"
        bookNowRate = nil; minimumBid = nil; targetRate = nil
        biddingDurationHours = 24
        currencyCode = ""; rateUnit = ""; worldscaleFlatReference = nil
        truckDetentionTermsDraft = TruckDetentionTermsDraft()
        jurisdictionPolicy = nil; jurisdictionPolicyError = nil
        isResolvingJurisdictionPolicy = false
        isPosting = false; postError = nil
        postedLoadNumber = nil; postedLoadId = nil
        isHydratingDraft = false; hydrateError = nil; hydratedDraftId = nil
    }

    func applyIndustryWorkflow(_ handoff: IndustryWorkflowHandoff) {
        industrySectorId = handoff.sectorId
        industryRuleSetId = handoff.ruleSetId
        industryAssessmentId = nil
        industryAssessmentStatus = nil
        industryAssessmentWarnings = []
        industryAssessmentError = nil
        industryReviewAcknowledged = false
        // Facts are keyed per workflow; a new workflow asks new questions, so
        // the previous answers are dropped rather than carried into a
        // requirement set they were never answers to.
        operationalFacts = [:]; submittedOperationalFacts = [:]
        industryAssessmentRequestId = UUID()

        vertical = Vertical(rawValue: handoff.workflowId)
        if let rawCargo = handoff.cargoType,
           let resolvedCargo = CargoType(rawValue: rawCargo) {
            cargoType = resolvedCargo
        }
        if let rawTrailer = handoff.trailerCode,
           let resolvedTrailer = TrailerCode(rawValue: rawTrailer) {
            trailer = resolvedTrailer
            equipmentType = resolvedTrailer.rawValue
        }
        if let productName = handoff.productName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !productName.isEmpty {
            commodity = productName
        }
        requiredEndorsements = handoff.requiredEndorsements
        specialEquipment = handoff.specialEquipment
        accessorialsAllowed = handoff.accessorialAllowList
        hazmatAuthRequired = handoff.hazmatAuthRequired
        preCoolRequired = handoff.preCoolRequired
        continuousMode = handoff.continuousMonitoring
    }

    struct ServerDraft: Decodable {
        struct Location: Decodable {
            let address: String?
            let city: String?
            let state: String?
            let zipCode: String?
            let lat: Double?
            let lng: Double?

            private enum CodingKeys: String, CodingKey {
                case address, city, state, zipCode, lat, lng
            }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                address = try c.decodeIfPresent(String.self, forKey: .address)
                city = try c.decodeIfPresent(String.self, forKey: .city)
                state = try c.decodeIfPresent(String.self, forKey: .state)
                zipCode = try c.decodeIfPresent(String.self, forKey: .zipCode)
                lat = Self.decodeDouble(c, .lat)
                lng = Self.decodeDouble(c, .lng)
            }

            var displayText: String {
                let cityState = [city, state]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: ", ")
                if let address = address?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !address.isEmpty {
                    if !cityState.isEmpty, !address.localizedCaseInsensitiveContains(cityState) {
                        return "\(address), \(cityState)"
                    }
                    return address
                }
                return cityState
            }

            private static func decodeDouble<K: CodingKey>(
                _ c: KeyedDecodingContainer<K>,
                _ key: K
            ) -> Double? {
                if let d = try? c.decodeIfPresent(Double.self, forKey: key) { return d }
                if let i = try? c.decodeIfPresent(Int.self, forKey: key) { return Double(i) }
                if let s = try? c.decodeIfPresent(String.self, forKey: key) { return Double(s) }
                return nil
            }
        }

        let id: String
        let loadNumber: String?
        let origin: Location?
        let destination: Location?
        let cargoType: String?
        let rate: Double?
        let currency: String?
        let rateUnit: String?
        let weight: Double?
        let weightUnit: String?
        let tempMin: Double?
        let tempMax: Double?
        let tempUnit: String?
        let notes: String?
        let pickupDate: String?
        let deliveryDate: String?
        let transportMode: String?
        let originCountry: String?
        let destinationCountry: String?
        let trailer: String?
        let vertical: String?
        let attachedDocuments: [String]?
        let ePodLockEnabled: Bool?
        let truckDetentionTerms: TruckDetentionNegotiatedTerms?

        private enum CodingKeys: String, CodingKey {
            case id, loadNumber, origin, destination, cargoType, rate, currency, rateUnit
            case weight, weightUnit, tempMin, tempMax, tempUnit, notes
            case pickupDate, deliveryDate, transportMode, trailer, vertical
            case originCountry, destinationCountry
            case attachedDocuments, ePodLockEnabled, truckDetentionTerms
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            loadNumber = try c.decodeIfPresent(String.self, forKey: .loadNumber)
            origin = try c.decodeIfPresent(Location.self, forKey: .origin)
            destination = try c.decodeIfPresent(Location.self, forKey: .destination)
            cargoType = try c.decodeIfPresent(String.self, forKey: .cargoType)
            rate = Self.decodeDouble(c, .rate)
            currency = try c.decodeIfPresent(String.self, forKey: .currency)
            rateUnit = try c.decodeIfPresent(String.self, forKey: .rateUnit)
            weight = Self.decodeDouble(c, .weight)
            weightUnit = try c.decodeIfPresent(String.self, forKey: .weightUnit)
            tempMin = Self.decodeDouble(c, .tempMin)
            tempMax = Self.decodeDouble(c, .tempMax)
            tempUnit = try c.decodeIfPresent(String.self, forKey: .tempUnit)
            notes = try c.decodeIfPresent(String.self, forKey: .notes)
            pickupDate = try c.decodeIfPresent(String.self, forKey: .pickupDate)
            deliveryDate = try c.decodeIfPresent(String.self, forKey: .deliveryDate)
            transportMode = try c.decodeIfPresent(String.self, forKey: .transportMode)
            originCountry = try c.decodeIfPresent(String.self, forKey: .originCountry)
            destinationCountry = try c.decodeIfPresent(String.self, forKey: .destinationCountry)
            trailer = try c.decodeIfPresent(String.self, forKey: .trailer)
            vertical = try c.decodeIfPresent(String.self, forKey: .vertical)
            attachedDocuments = try c.decodeIfPresent([String].self, forKey: .attachedDocuments)
            truckDetentionTerms = try c.decodeIfPresent(
                TruckDetentionNegotiatedTerms.self,
                forKey: .truckDetentionTerms
            )
            if let decodedBool = try c.decodeIfPresent(Bool.self, forKey: .ePodLockEnabled) {
                ePodLockEnabled = decodedBool
            } else if let decodedInt = try c.decodeIfPresent(Int.self, forKey: .ePodLockEnabled) {
                ePodLockEnabled = decodedInt != 0
            } else if let decodedString = try c.decodeIfPresent(String.self, forKey: .ePodLockEnabled) {
                ePodLockEnabled = decodedString == "1" || decodedString.lowercased() == "true"
            } else {
                ePodLockEnabled = nil
            }
        }

        private static func decodeDouble<K: CodingKey>(
            _ c: KeyedDecodingContainer<K>,
            _ key: K
        ) -> Double? {
            if let d = try? c.decodeIfPresent(Double.self, forKey: key) { return d }
            if let i = try? c.decodeIfPresent(Int.self, forKey: key) { return Double(i) }
            if let s = try? c.decodeIfPresent(String.self, forKey: key) { return Double(s) }
            return nil
        }
    }

    func hydrateFromServerDraft(id draftId: String) async {
        let canonicalId = draftId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !canonicalId.isEmpty else {
            hydrateError = "That saved draft has no usable identifier. Return to Drafts and refresh."
            return
        }
        if hydratedDraftId == canonicalId { return }

        let generation: UInt64
        let request: Task<ServerDraft, Error>
        if serverDraftHydrationId == canonicalId,
           let inFlight = serverDraftHydrationTask {
            // Concurrent Retry / SwiftUI `.task` callers await the one network
            // request. The request closure never calls this method, so this is
            // coalescing rather than a task awaiting itself.
            generation = serverDraftHydrationGeneration
            request = inFlight
        } else {
            cancelServerDraftHydration()
            serverDraftHydrationGeneration &+= 1
            generation = serverDraftHydrationGeneration
            serverDraftHydrationId = canonicalId
            isHydratingDraft = true
            hydrateError = nil

            struct In: Encodable { let id: String }
            let started = Task<ServerDraft, Error> {
                try Task.checkCancellation()
                let row: ServerDraft = try await EusoTripAPI.shared.query(
                    "loads.getDraft",
                    input: In(id: canonicalId)
                )
                try Task.checkCancellation()
                return row
            }
            serverDraftHydrationTask = started
            request = started
        }

        do {
            let row = try await request.value
            try Task.checkCancellation()
            guard generation == serverDraftHydrationGeneration,
                  serverDraftHydrationId == canonicalId else { return }
            guard row.id == canonicalId else {
                throw DraftHydrationError.identityMismatch(
                    expected: canonicalId,
                    received: row.id
                )
            }
            try validateSupportedValues(in: row)
            // A second waiter may resume after the first already applied and
            // cleared this generation. Apply once, and only while still current.
            guard hydratedDraftId != canonicalId else { return }
            apply(serverDraft: row)
            hydratedDraftId = canonicalId
            hydrateError = nil
        } catch is CancellationError {
            // Leaving Step 1 is not a user-visible load failure. A new resume
            // starts a fresh generation and cannot be overwritten by this one.
        } catch {
            guard generation == serverDraftHydrationGeneration,
                  serverDraftHydrationId == canonicalId else { return }
            hydrateError = error.eusoUserCopy
        }

        if generation == serverDraftHydrationGeneration,
           serverDraftHydrationId == canonicalId {
            serverDraftHydrationTask = nil
            serverDraftHydrationId = nil
            isHydratingDraft = false
        }
    }

    func cancelServerDraftHydration(for draftId: String? = nil) {
        if let draftId,
           serverDraftHydrationId != draftId.trimmingCharacters(in: .whitespacesAndNewlines) {
            return
        }
        serverDraftHydrationGeneration &+= 1
        serverDraftHydrationTask?.cancel()
        serverDraftHydrationTask = nil
        serverDraftHydrationId = nil
        isHydratingDraft = false
        hydrateError = nil
    }

    private enum DraftHydrationError: LocalizedError {
        case identityMismatch(expected: String, received: String)
        case unsupportedValue(field: String, value: String)

        var errorDescription: String? {
            switch self {
            case .identityMismatch:
                return "EusoTrip returned a different saved draft. Nothing was applied; return to Drafts and refresh."
            case .unsupportedValue(let field, let value):
                return "This saved draft uses an unsupported \(field) (\(value)). Nothing was applied; update EusoTrip or edit the draft on the web platform."
            }
        }
    }

    private func validateSupportedValues(in row: ServerDraft) throws {
        if let rawCargo = row.cargoType?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawCargo.isEmpty,
           CargoType(rawValue: rawCargo) == nil {
            throw DraftHydrationError.unsupportedValue(field: "cargo type", value: rawCargo)
        }
        if let rawMode = row.transportMode?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawMode.isEmpty,
           Mode(rawValue: rawMode) == nil {
            throw DraftHydrationError.unsupportedValue(field: "transport mode", value: rawMode)
        }
        for (field, rawCountry) in [
            ("origin country", row.originCountry),
            ("destination country", row.destinationCountry),
        ] {
            if let rawCountry = rawCountry?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawCountry.isEmpty,
               Country(serverCountryCode: rawCountry) == nil {
                throw DraftHydrationError.unsupportedValue(field: field, value: rawCountry)
            }
        }
        if let unit = row.tempUnit?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
           !unit.isEmpty,
           !["F", "C"].contains(unit) {
            throw DraftHydrationError.unsupportedValue(field: "temperature unit", value: unit)
        }
    }

    private func apply(serverDraft row: ServerDraft) {
        replaceOrigin(text: row.origin?.displayText ?? "", lat: row.origin?.lat, lng: row.origin?.lng,
                      country: row.originCountry.flatMap(Country.init(serverCountryCode:)) ?? .unselected)
        replaceDestination(text: row.destination?.displayText ?? "", lat: row.destination?.lat, lng: row.destination?.lng,
                           country: row.destinationCountry.flatMap(Country.init(serverCountryCode:)) ?? .unselected)
        pickupDate = row.pickupDate.flatMap(Self.parseISODate)
        deliveryDate = row.deliveryDate.flatMap(Self.parseISODate)
        cargoType = row.cargoType.flatMap(CargoType.init(rawValue:)) ?? .general
        rate = row.rate
        currencyCode = row.currency?.uppercased() ?? ""
        rateUnit = row.rateUnit ?? ""
        weight = row.weight
        weightUnit = row.weightUnit ?? ""
        reeferTempLow = row.tempMin
        reeferTempHigh = row.tempMax
        reeferTemperatureUnit = row.tempUnit?.uppercased() ?? ""
        notes = row.notes ?? ""
        if let resolvedMode = row.transportMode.flatMap(Mode.init(rawValue:)) {
            mode = resolvedMode
        }
        trailer = nil
        equipmentType = ""
        if let trailer = row.trailer,
           let resolved = TrailerCode(rawValue: trailer) {
            self.trailer = resolved
            equipmentType = resolved.rawValue
        }
        vertical = row.vertical.flatMap(Vertical.init(rawValue:))
        attachedDocuments = Set((row.attachedDocuments ?? []).compactMap(DocumentType.init(rawValue:)))
        ePodLockOverride = row.ePodLockEnabled
        truckDetentionTermsDraft = row.truckDetentionTerms.map(TruckDetentionTermsDraft.init(terms:))
            ?? TruckDetentionTermsDraft()
    }

    private static func parseISODate(_ raw: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return fractional.date(from: raw) ?? plain.date(from: raw)
    }

    // MARK: - Validation

    enum ValidationError: Error, LocalizedError {
        case missingOrigin, missingDestination, missingPickup
        case exactCountryRequired
        case currencyRequired
        case rateUnitRequired
        case worldscaleReferenceRequired
        case hazmatFieldsRequired
        case weightUnitRequired
        case reeferTempRequired
        case reeferTemperatureUnitRequired
        case truckDetentionTermsRequired(String)
        var errorDescription: String? {
            switch self {
            case .missingOrigin:       return "Origin is required."
            case .missingDestination:  return "Destination is required."
            case .missingPickup:       return "Pickup date is required."
            case .exactCountryRequired: return "Choose an exact origin and destination country."
            case .currencyRequired: return "Enter the negotiated three-letter settlement currency."
            case .rateUnitRequired: return "Choose a pricing basis supported by this mode."
            case .worldscaleReferenceRequired: return "Enter the exact Worldscale-100 flat reference."
            case .hazmatFieldsRequired: return "Hazmat loads require UN, class and proper shipping name."
            case .weightUnitRequired: return "Choose the unit for the declared cargo weight."
            case .reeferTempRequired:  return "Reefer loads require a setpoint range."
            case .reeferTemperatureUnitRequired: return "Choose Fahrenheit or Celsius for the reefer range."
            case .truckDetentionTermsRequired(let reason): return reason
            }
        }
    }

    func validate() throws {
        if origin.trimmingCharacters(in: .whitespaces).isEmpty {
            throw ValidationError.missingOrigin
        }
        if destination.trimmingCharacters(in: .whitespaces).isEmpty {
            throw ValidationError.missingDestination
        }
        if pickupDate == nil {
            throw ValidationError.missingPickup
        }
        guard exactCountryCode(originCountry) != nil,
              exactCountryCode(destinationCountry) != nil else {
            throw ValidationError.exactCountryRequired
        }
        let normalizedCurrency = currencyCode
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        guard normalizedCurrency.range(
            of: #"^[A-Z]{3}$"#,
            options: .regularExpression
        ) != nil else {
            throw ValidationError.currencyRequired
        }
        guard rateUnitOptions.contains(where: { $0.id == rateUnit }) else {
            throw ValidationError.rateUnitRequired
        }
        if rateUnit == "worldscale", rate != nil {
            guard let worldscaleFlatReference,
                  worldscaleFlatReference.isFinite,
                  worldscaleFlatReference > 0 else {
                throw ValidationError.worldscaleReferenceRequired
            }
        }
        if cargoType == .hazmat {
            if unNumber.isEmpty || hazmatClass.isEmpty || properShippingName.isEmpty {
                throw ValidationError.hazmatFieldsRequired
            }
        }
        if let weight, weight.isFinite, weight > 0,
           weightUnit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ValidationError.weightUnitRequired
        }
        if cargoType == .refrigerated {
            if reeferTempLow == nil || reeferTempHigh == nil {
                throw ValidationError.reeferTempRequired
            }
            if !["F", "C"].contains(reeferTemperatureUnit.uppercased()) {
                throw ValidationError.reeferTemperatureUnitRequired
            }
        }
        if mode == .truck, let reason = truckDetentionTermsDraft.validationMessage {
            throw ValidationError.truckDetentionTermsRequired(reason)
        }
    }

    // MARK: - Submit

    private struct IndustryAssessmentInput: Encodable {
        let clientRequestId: String
        let sectorId: String
        let ruleSetId: Int
        let workflowId: String
        let transportMode: String
        let originCountryCode: String
        let destinationCountryCode: String
        let productName: String?
        let cargoType: String
        // Same three attestation fields the create call carries — the
        // assessor keys its regulatory workflow off the poster's
        // determination, not off a derived guess.
        let dangerousGoodsStatus: String
        let classificationSource: String?
        let classificationEvidenceRef: String?
        let unNumber: String?
        let properShippingName: String?
        let hazmatClass: String?
        let packingGroupStatus: String?
        let packingGroup: String?
        let technicalName: String?
        let emergencyPhone: String?
        let subsidiaryHazards: [String]?
        let packagingType: String?
        let equipmentType: String?
        // The classification quantity + unit the create call will resolve.
        // `validateIndustryVerticalAssessmentForLoad` compares the assessed
        // draft against the create payload field by field, so omitting these
        // made EVERY assessed post fail with "the cargo details changed after
        // industry assessment" the moment a weight was entered.
        let quantity: Double?
        let quantityUnit: String?
        let temperatureMin: Double?
        let temperatureMax: Double?
        let temperatureUnit: String?
        /// Workflow + sector operational facts. Nine of the twelve canonical
        /// workflows require at least one; without them the assessment is
        /// permanently `needs_input`.
        let operationalFacts: [String: IndustryOperationalFact]?
    }

    private struct IndustryAssessmentOutput: Decodable {
        struct Result: Decodable {
            let requiredInputs: [String]
            let blockingReasons: [String]
            let warnings: [String]
        }

        let assessmentId: String
        let status: String
        let result: Result
    }

    // REMOVED 2026-08-07 — `suggestedDangerousGoodsStatus`, which derived a
    // determination from `cargoType == .hazmat`.
    //
    // It had zero call sites, and its own comment described it as a value "the
    // control may open on" — which is exactly what the attestation must never
    // do. Nothing is pre-selected; the shipper attests and the app records. A
    // live inference helper sitting one call away from the wire is a trap: the
    // next person to wire it up reintroduces cargoType inference without ever
    // touching a rule that says not to. The determination now comes only from
    // `classification`, which only the poster can complete.

    /// The equipment the server will classify against.
    ///
    /// `shippers.create` resolves it as `equipmentType ?? trailer`, so the
    /// assessment has to be made against the same resolution — assessing
    /// against a bare `equipmentType` while the create call falls through to
    /// the trailer code is exactly the drift that makes the assessment stale.
    var resolvedEquipmentType: String? {
        let typed = equipmentType.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        return trailer?.rawValue
    }

    /// The load facts the server's classification assessor needs that the
    /// attestation does not own.
    var classificationContext: CargoClassificationAttestation.CargoContext {
        CargoClassificationAttestation.CargoContext(
            productName: commodity.trimmingCharacters(in: .whitespacesAndNewlines),
            equipmentType: resolvedEquipmentType ?? "",
            transportMode: mode.rawValue,
            quantity: classificationQuantity,
            // The unit the mirror reports is the unit the wire carries — read
            // from the same stored value, never restated as a literal.
            quantityUnit: classificationQuantity != nil ? weightUnit : ""
        )
    }

    /// The quantity the server will classify against.
    ///
    /// `shippers.create` resolves it as `quantity ?? weight`; this wizard has
    /// only `weight`, so that is the quantity — but only when it is a real
    /// positive figure. A zero or absent weight is NOT a quantity, and saying
    /// otherwise would make the local mirror disagree with the server.
    var classificationQuantity: Double? {
        guard let weight, weight.isFinite, weight > 0 else { return nil }
        return weight
    }

    /// The unit that travels with `classificationQuantity`. Sent as
    /// `weightUnit` on `shippers.create` and as `quantityUnit` on
    /// `industryVerticals.assessDraft`, so the two payloads agree — the
    /// assessment is rejected as stale when they do not.
    var classificationQuantityUnit: String? {
        guard classificationQuantity != nil else { return nil }
        let trimmed = weightUnit.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Operational facts this wizard genuinely owns, mapped onto the server's
    /// fact keys for the selected workflow. Every value here is something the
    /// poster typed on a wizard field that means exactly this — nothing is
    /// inferred, and a workflow whose facts the wizard does not collect
    /// contributes nothing, so the assessment says `needs_input` and names
    /// them instead of the post failing for an unexplained reason.
    private var derivedOperationalFacts: [String: IndustryOperationalFact] {
        guard let workflow = vertical else { return [:] }
        var facts: [String: IndustryOperationalFact] = [:]
        let product = commodity.trimmingCharacters(in: .whitespacesAndNewlines)
        let containerNumber = bicCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let containerSize = isoCode.trimmingCharacters(in: .whitespacesAndNewlines)
        switch workflow {
        case .refrigerated:
            if !product.isEmpty { facts["productType"] = .text(product) }
        case .dryBulkPneumatic:
            if !product.isEmpty { facts["commodity"] = .text(product) }
        case .heavyHaulSpecialized:
            if let quantity = classificationQuantity { facts["grossWeight"] = .number(quantity) }
        case .householdGoods:
            if let quantity = classificationQuantity { facts["estimatedWeight"] = .number(quantity) }
        case .intermodalContainer:
            if !containerNumber.isEmpty { facts["containerNumber"] = .text(containerNumber) }
            if !containerSize.isEmpty { facts["containerSize"] = .text(containerSize) }
        case .generalFreight, .hazmat, .tankerLiquidBulk,
             .flatbedOpenDeck, .autoTransport, .ltlPartial, .livestock:
            break
        }
        return facts
    }

    /// The exact operational-fact object sent to BOTH `assessDraft` and
    /// `shippers.create`. Poster-supplied answers override derived ones.
    var resolvedOperationalFacts: [String: IndustryOperationalFact] {
        var facts = derivedOperationalFacts
        for (key, value) in operationalFacts { facts[key] = value }
        return facts
    }

    /// The fact set the CURRENT assessment was actually made against. The post
    /// sends this one, not a freshly-resolved set, so the two payloads cannot
    /// diverge between the assessment and the create call.
    private(set) var submittedOperationalFacts: [String: IndustryOperationalFact] = [:]

    /// Honest reason the wizard cannot post yet, or nil when the poster has
    /// completed the attestation.
    var classificationBlockReason: String? {
        classification.blockReason(context: classificationContext)
    }

    /// Mirror the regulated identity the poster typed on the wizard's hazmat
    /// sub-form into the attestation (one way — the wizard owns those three
    /// fields, the attestation owns the wire). `properShippingName` is only a
    /// proper shipping name on hazmat cargo; on anything else it is the plain
    /// commodity and must not travel as a regulated identifier.
    func mirrorIdentityIntoClassification() {
        classification.unNumber = unNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        classification.hazmatClass = hazmatClass.trimmingCharacters(in: .whitespacesAndNewlines)
        classification.properShippingName = cargoType == .hazmat
            ? properShippingName.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
    }

    private func exactCountryCode(_ country: Country) -> String? {
        country.isExactISO ? country.rawValue : nil
    }

    private func jurisdictionPolicyRequest() throws -> JurisdictionPolicyResolveRequest {
        guard let originCode = exactCountryCode(originCountry),
              let destinationCode = exactCountryCode(destinationCountry) else {
            throw ValidationError.exactCountryRequired
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let equipment = resolvedEquipmentType.map { [$0] } ?? []
        let trimmedHazardClass = hazmatClass.trimmingCharacters(in: .whitespacesAndNewlines)
        let productName = commodity.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUNNumber = unNumber.trimmingCharacters(in: .whitespacesAndNewlines)

        return JurisdictionPolicyResolveRequest(
            context: JurisdictionPolicyRequestContext(
                origin: JurisdictionPolicyLocationRequest(countryCode: originCode),
                destination: JurisdictionPolicyLocationRequest(countryCode: destinationCode),
                corridor: [],
                routeKeys: [],
                nodeIds: [],
                mode: mode.rawValue,
                participantRoles: [],
                vertical: vertical?.rawValue,
                productName: productName.isEmpty ? nil : productName,
                productFamily: industrySectorId ?? vertical?.rawValue ?? cargoType.rawValue,
                unNumber: trimmedUNNumber.isEmpty ? nil : trimmedUNNumber,
                hazardClasses: trimmedHazardClass.isEmpty ? [] : [trimmedHazardClass],
                hsCode: nil,
                stccCode: nil,
                equipmentTypes: mode == .truck ? equipment : [],
                vesselTypes: mode == .vessel ? equipment : [],
                railCarTypes: mode == .rail ? equipment : [],
                facilityTypes: [],
                authorizations: [],
                // The old checklist is not an upload receipt. Until a real
                // artifact-backed writer is wired, no local toggle is allowed
                // to satisfy jurisdiction evidence.
                documents: [],
                effectiveAt: iso.string(from: pickupDate ?? Date())
            )
        )
    }

    private func refreshJurisdictionPolicy() async throws {
        let request = try jurisdictionPolicyRequest()
        let policy = try await JurisdictionPolicyAuthorityClient.resolve(request)
        jurisdictionPolicy = policy
        guard jurisdictionPolicyReady else {
            throw NSError(
                domain: "EusoTrip.JurisdictionPolicy",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: jurisdictionPolicyBlockReason]
            )
        }
    }

    func prepareJurisdictionPolicyForReview() async {
        isResolvingJurisdictionPolicy = true
        jurisdictionPolicyError = nil
        do {
            try await refreshJurisdictionPolicy()
        } catch {
            jurisdictionPolicyError = (error as? EusoTripAPIError)?.errorDescription
                ?? error.localizedDescription
        }
        isResolvingJurisdictionPolicy = false
    }

    var jurisdictionPolicyReady: Bool {
        guard let policy = jurisdictionPolicy,
              let originCode = exactCountryCode(originCountry),
              let destinationCode = exactCountryCode(destinationCountry) else {
            return false
        }
        return policy.hasCompleteEvidenceEnvelope
            && policy.mode.lowercased() == mode.rawValue
            && policy.originCountry.uppercased() == originCode
            && policy.destinationCountry.uppercased() == destinationCode
    }

    var jurisdictionPolicyBlockReason: String {
        if isResolvingJurisdictionPolicy {
            return "Checking current jurisdiction authority."
        }
        if let jurisdictionPolicyError, !jurisdictionPolicyError.isEmpty {
            return jurisdictionPolicyError
        }
        guard let policy = jurisdictionPolicy else {
            return "A current jurisdiction policy receipt is required before posting."
        }
        let reasons = (policy.reasonCodes ?? [])
            .compactMap(EusoDisplayText.token)
            .joined(separator: ", ")
        if !reasons.isEmpty {
            return "Country policy \(policy.resolutionState.displayName.lowercased()): \(reasons)."
        }
        return "The current country, mode, and cargo policy is not fully evidenced."
    }

    private func refreshIndustryAssessment(requireReviewAcknowledgement: Bool = true) async throws {
        guard let sectorId = industrySectorId,
              let ruleSetId = industryRuleSetId,
              let workflowId = vertical?.rawValue else {
            industryAssessmentId = nil
            industryAssessmentStatus = nil
            industryAssessmentWarnings = []
            submittedOperationalFacts = [:]
            return
        }
        guard let originCode = exactCountryCode(originCountry),
              let destinationCode = exactCountryCode(destinationCountry) else {
            throw NSError(
                domain: "EusoTrip.IndustryVertical",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Choose an exact origin and destination country before applying this industry workflow."
                ]
            )
        }

        let product = commodity.trimmingCharacters(in: .whitespacesAndNewlines)
        // Keep the attestation's regulated identity in step with what the
        // poster typed on the hazmat sub-form before it goes on the wire.
        mirrorIdentityIntoClassification()
        // Resolved ONCE, then sent on both calls, so the assessed draft and
        // the create payload cannot drift within a single post.
        let facts = resolvedOperationalFacts
        submittedOperationalFacts = facts
        let response: IndustryAssessmentOutput = try await EusoTripAPI.shared.mutation(
            "industryVerticals.assessDraft",
            input: IndustryAssessmentInput(
                clientRequestId: industryAssessmentRequestId.uuidString.lowercased(),
                sectorId: sectorId,
                ruleSetId: ruleSetId,
                workflowId: workflowId,
                transportMode: mode.rawValue,
                originCountryCode: originCode,
                destinationCountryCode: destinationCode,
                productName: product.isEmpty ? nil : product,
                cargoType: cargoType.rawValue,
                dangerousGoodsStatus: classification.wireStatus,
                classificationSource: classification.wireSource,
                classificationEvidenceRef: classification.wireEvidenceRef,
                unNumber: classification.wireUnNumber,
                properShippingName: classification.wireProperShippingName,
                hazmatClass: classification.wireHazmatClass,
                packingGroupStatus: classification.wirePackingGroupStatus,
                packingGroup: classification.wirePackingGroup,
                technicalName: classification.wireTechnicalName,
                emergencyPhone: classification.wireEmergencyPhone,
                subsidiaryHazards: classification.wireSubsidiaryHazards,
                packagingType: classification.wirePackagingType,
                equipmentType: resolvedEquipmentType,
                quantity: classificationQuantity,
                quantityUnit: classificationQuantityUnit,
                temperatureMin: reeferTempLow,
                temperatureMax: reeferTempHigh,
                temperatureUnit: (reeferTempLow != nil || reeferTempHigh != nil)
                    ? reeferTemperatureUnit.uppercased()
                    : nil,
                operationalFacts: facts.isEmpty ? nil : facts
            )
        )

        industryAssessmentId = response.assessmentId
        industryAssessmentStatus = response.status
        industryAssessmentWarnings = response.result.warnings
        if response.status == "blocked" {
            let detail = response.result.blockingReasons.joined(separator: " ")
            throw NSError(
                domain: "EusoTrip.IndustryVertical",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: detail.isEmpty ? "This industry workflow is blocked." : detail]
            )
        }
        if response.status == "needs_input" {
            let fields = response.result.requiredInputs.joined(separator: ", ")
            throw NSError(
                domain: "EusoTrip.IndustryVertical",
                code: 3,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        fields.isEmpty ? "Complete the industry workflow inputs." : "Complete: \(fields)."
                ]
            )
        }
        if requireReviewAcknowledgement
            && response.status == "requires_review"
            && !industryReviewAcknowledged {
            throw NSError(
                domain: "EusoTrip.IndustryVertical",
                code: 4,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Review and acknowledge the jurisdiction coverage before posting."
                ]
            )
        }
    }

    func prepareIndustryAssessmentForReview() async {
        guard industrySectorId != nil else { return }
        isAssessingIndustry = true
        industryAssessmentError = nil
        do {
            try await refreshIndustryAssessment(requireReviewAcknowledgement: false)
        } catch {
            industryAssessmentError = (error as? EusoTripAPIError)?.errorDescription
                ?? error.localizedDescription
        }
        isAssessingIndustry = false
    }

    func submit() async {
        do {
            try validate()
        } catch {
            postError = (error as? ValidationError)?.errorDescription
                     ?? error.localizedDescription
            return
        }
        // 2026-08-07 — cargo classification. Mirror the identity the poster
        // typed, then refuse with the exact missing inputs. No derived
        // determination is ever submitted on the poster's behalf.
        mirrorIdentityIntoClassification()
        if let reason = classificationBlockReason {
            postError = reason
            return
        }
        isPosting = true; postError = nil
        do {
            try await refreshIndustryAssessment()
            try await refreshJurisdictionPolicy()
            guard let originCountryCode = exactCountryCode(originCountry),
                  let destinationCountryCode = exactCountryCode(destinationCountry) else {
                throw ValidationError.exactCountryRequired
            }
            guard let jurisdictionPolicyExpectation = jurisdictionPolicy?.commitExpectation else {
                throw NSError(
                    domain: "EusoTrip.JurisdictionPolicy",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "A current jurisdiction policy receipt is required before posting."]
                )
            }
            let normalizedCurrency = currencyCode
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime]
            // Hit `shippers.create` directly with a strict Zod payload.
            // The string-literal cargoType matches the server enum and
            // the existing typed wrapper at line 9755.
            //
            // originLat/originLng/destLat/destLng are sent when the user
            // picked a HERE autosuggest result or pasted "lat,lng" in
            // the address field. Server uses these to skip re-geocoding
            // and route distance directly. When nil the server geocodes
            // both ends as a fallback.
            // Hazmat cargo type auto-implies the hazmat-auth gate so a
            // shipper can't accidentally post UN-coded freight to a
            // non-hazmat catalyst.
            let resolvedHazmatAuth = hazmatAuthRequired || cargoType == .hazmat
            // L09-1 · reefer band is only meaningful on the refrigerated
            // path — matches composedNotes()'s `[REEFER]` gate so a dry-van
            // post never ships a temperature band.
            let isReefer = cargoType == .refrigerated

            struct In: Encodable {
                let origin: String; let destination: String; let cargoType: String
                let productName: String?; let category: String?
                // Cargo-classification attestation — REQUIRED by
                // `shippers.create`; the post is refused without it.
                let dangerousGoodsStatus: String
                let classificationSource: String?
                let classificationEvidenceRef: String?
                let properShippingName: String?
                let packingGroupStatus: String?
                let packingGroup: String?
                let technicalName: String?
                let emergencyPhone: String?
                let packagingType: String?
                let subsidiaryHazards: [String]?
                let unNumber: String?; let hazmatClass: String?
                let rate: Double?; let currency: String
                let weight: Double?; let notes: String?; let pickupDate: String?
                // `shippers.create` classifies against `quantity ?? weight`
                // with `quantityUnit ?? weightUnit`. This wizard's cargo
                // figure is a WEIGHT, so it travels as weight + weightUnit —
                // `quantity`/`quantityUnit` are deliberately not sent, because
                // the server writes `quantityUnit` into the load's VOLUME unit
                // column and a mass would be the wrong fact there.
                let weightUnit: String?
                let transportMode: String
                let originCountry: String; let destinationCountry: String
                let jurisdictionPolicyExpectation: JurisdictionPolicyExpectation
                let isCrossBorder: Bool?
                let originLat: Double?; let originLng: Double?
                let destLat:   Double?; let destLng:   Double?
                // Web-parity catalyst requirements (`LoadCreationWizard.tsx` step 4)
                let requiresEscort: Bool?
                let escortCount:    Int?
                let requiredEndorsements: [String]?
                let specialEquipment:     [String]?
                let minInsuranceCoverage: String?
                let minSafetyRating:      String?
                let hazmatAuthRequired:   Bool?
                let preferredCatalystIds: [Int]?
                let blockedCatalystIds:   [Int]?
                let contractOnly:         Bool?
                let escrowRequired:       Bool?
                let appointmentRequired:  Bool?
                // Pricing strategy block (web step 6)
                let pricingStrategy:      String?
                let bookNowRate:          Double?
                let minimumBid:           Double?
                let targetRate:           Double?
                let biddingDurationHours: Int?
                let worldscalePct: Double?
                let worldscaleFlat: Double?
                let rateUnit: String
                let equipmentType:        String?
                // T-005 · canonical lock-in 2026-05-20:
                // Server now receives the canonical TrailerCode + Vertical
                // raw values alongside the legacy `equipmentType` string.
                // Both fields are optional so an older client without
                // T-005 can still post. Server-side validators round-trip
                // through TrailerCode.RawValue / Vertical.RawValue when
                // present; equipmentType remains the fallback path until
                // every consumer migrates.
                let trailer:              String?
                let vertical:             String?
                /// The operational facts the assessment was made against. The
                /// server re-normalizes both objects and refuses the post when
                /// they differ, so this must be byte-for-byte the same set
                /// sent to `industryVerticals.assessDraft`.
                let verticalData:         [String: IndustryOperationalFact]?
                let industrySectorId:     String?
                let industryVerticalAssessmentId: String?
                let industryVerticalReviewAcknowledged: Bool?
                // T-009 · 2026-05-20 — attached document set as raw values.
                // Server stores against the load row + uses them as the
                // initial "documents on file" set; future doc uploads
                // append. Empty array elided to nil so older servers
                // ignore the field.
                let attachedDocuments:    [String]?
                // T-011 · 2026-05-20 — ePOD evidence-lock request. The server's
                // award and settlement policy decides whether verified delivery
                // evidence is sufficient; this client flag never releases funds.
                let ePodLockEnabled:      Bool?
                // L09-1 · 2026-07-09 — reefer setpoint band (web PR #144:
                // `shippers.create` now persists the temperature band).
                // STRUCTURED fields alongside the existing `[REEFER]`
                // composedNotes() line, not a replacement. Sent ONLY on the
                // refrigerated cargo path (mirrors composedNotes()'s
                // `cargoType == .refrigerated` gate); nil on every other path
                // so a dry-van / hazmat / tanker post omits them. `tempUnit`
                // is the explicit poster declaration; the server accepts F or C.
                let tempMin:              Double?
                let tempMax:              Double?
                let tempUnit:             String?
                let preCoolRequired:      Bool?
                let continuousMonitoring: Bool?
                let truckDetentionTerms: TruckDetentionNegotiatedTerms?
            }
            struct Out: Decodable {
                let success: Bool; let id: Int; let loadNumber: String
            }
            let result: Out = try await EusoTripAPI.shared.mutation(
                "shippers.create",
                input: In(
                    origin: origin,
                    destination: destination,
                    cargoType: cargoType.rawValue,
                    productName: commodity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? nil
                        : commodity.trimmingCharacters(in: .whitespacesAndNewlines),
                    category: industrySectorId ?? vertical?.rawValue,
                    dangerousGoodsStatus: classification.wireStatus,
                    classificationSource: classification.wireSource,
                    classificationEvidenceRef: classification.wireEvidenceRef,
                    properShippingName: classification.wireProperShippingName,
                    packingGroupStatus: classification.wirePackingGroupStatus,
                    packingGroup: classification.wirePackingGroup,
                    technicalName: classification.wireTechnicalName,
                    emergencyPhone: classification.wireEmergencyPhone,
                    packagingType: classification.wirePackagingType,
                    subsidiaryHazards: classification.wireSubsidiaryHazards,
                    unNumber: classification.wireUnNumber,
                    hazmatClass: classification.wireHazmatClass,
                    rate: rate,
                    currency: normalizedCurrency,
                    weight: weight,
                    notes: composedNotes().isEmpty ? nil : composedNotes(),
                    pickupDate: pickupDate.map { iso.string(from: $0) },
                    weightUnit: classificationQuantityUnit,
                    transportMode: mode.rawValue,
                    originCountry: originCountryCode,
                    destinationCountry: destinationCountryCode,
                    jurisdictionPolicyExpectation: jurisdictionPolicyExpectation,
                    isCrossBorder: isCrossBorder ? true : nil,
                    originLat: originLat, originLng: originLng,
                    destLat:   destLat,   destLng:   destLng,
                    requiresEscort:        requiresEscort ? true : nil,
                    escortCount:           escortCount,
                    requiredEndorsements:  requiredEndorsements.isEmpty ? nil : requiredEndorsements,
                    specialEquipment:      specialEquipment.isEmpty ? nil : specialEquipment,
                    minInsuranceCoverage:  minInsuranceCoverage.isEmpty ? nil : minInsuranceCoverage,
                    minSafetyRating:       minSafetyRating.isEmpty ? nil : minSafetyRating,
                    hazmatAuthRequired:    resolvedHazmatAuth ? true : nil,
                    preferredCatalystIds:  preferredCatalystIds.isEmpty ? nil : preferredCatalystIds,
                    blockedCatalystIds:    blockedCatalystIds.isEmpty ? nil : blockedCatalystIds,
                    contractOnly:          contractOnly ? true : nil,
                    escrowRequired:        escrowRequired ? true : nil,
                    appointmentRequired:   appointmentRequired ? true : nil,
                    pricingStrategy:       pricingStrategy.isEmpty ? nil : pricingStrategy,
                    bookNowRate:           bookNowRate,
                    minimumBid:            minimumBid,
                    targetRate:            targetRate,
                    biddingDurationHours:  biddingDurationHours > 0 ? biddingDurationHours : nil,
                    worldscalePct:          rateUnit == "worldscale" ? rate : nil,
                    worldscaleFlat:         rateUnit == "worldscale" ? worldscaleFlatReference : nil,
                    rateUnit:               rateUnit,
                    equipmentType:         equipmentType.isEmpty ? nil : equipmentType,
                    trailer:               trailer?.rawValue,
                    vertical:              vertical?.rawValue,
                    verticalData:          submittedOperationalFacts.isEmpty
                        ? nil
                        : submittedOperationalFacts,
                    industrySectorId:      industrySectorId,
                    industryVerticalAssessmentId: industryAssessmentId,
                    industryVerticalReviewAcknowledged:
                        industryAssessmentStatus == "requires_review"
                            ? industryReviewAcknowledged
                            : nil,
                    attachedDocuments:     attachedDocuments.isEmpty ? nil : attachedDocuments.map(\.rawValue),
                    ePodLockEnabled:       ePodLockEnabled ? true : nil,
                    tempMin:               isReefer ? reeferTempLow  : nil,
                    tempMax:               isReefer ? reeferTempHigh : nil,
                    tempUnit:              isReefer ? reeferTemperatureUnit.uppercased() : nil,
                    preCoolRequired:       isReefer ? preCoolRequired : nil,
                    continuousMonitoring:  isReefer ? continuousMode : nil,
                    truckDetentionTerms:   mode == .truck
                        ? truckDetentionTermsDraft.negotiatedTerms
                        : nil
                )
            )
            postedLoadNumber = result.loadNumber
            postedLoadId = String(result.id)
        } catch {
            postError = (error as? EusoTripAPIError)?.errorDescription
                     ?? error.localizedDescription
        }
        isPosting = false
    }

    /// Compose hazmat / reefer / multi-stop sub-form output into the
    /// `notes` field the server accepts today. When the server adds
    /// dedicated columns for these (multi-stop schema is in §5 of the
    /// plan), this seam goes away — the wizard mutation accepts the
    /// fields directly.
    private func composedNotes() -> String {
        var lines: [String] = []
        if !notes.isEmpty { lines.append(notes) }
        if cargoType == .hazmat {
            var hz: [String] = []
            if !unNumber.isEmpty           { hz.append("UN \(unNumber)") }
            if !hazmatClass.isEmpty        { hz.append("Class \(hazmatClass)") }
            if !packingGroup.isEmpty       { hz.append("PG \(packingGroup)") }
            if !properShippingName.isEmpty { hz.append("PSN: \(properShippingName)") }
            if let g = ergGuide            { hz.append("ERG #\(g)") }
            if !chemtrecPhone.isEmpty      { hz.append("CHEMTREC \(chemtrecPhone)") }
            if !hz.isEmpty { lines.append("[HAZMAT] " + hz.joined(separator: " · ")) }
        }
        if cargoType == .refrigerated, let lo = reeferTempLow, let hi = reeferTempHigh {
            var rf = ["Setpoint \(Int(lo))-\(Int(hi))°\(reeferTemperatureUnit.uppercased())"]
            if preCoolRequired { rf.append("pre-cool required") }
            if continuousMode  { rf.append("continuous mode") }
            lines.append("[REEFER] " + rf.joined(separator: " · "))
        }
        if !stops.isEmpty {
            let r = stops.map { stop in
                "\(stop.sequence). \(stop.address)\(stop.appointmentISO.map { " @ \($0)" } ?? "")"
            }.joined(separator: " | ")
            lines.append("[STOPS] " + r)
        }
        // T-034 · 2026-05-20 — Cross-track identifier serialization.
        // Until shippers.create grows structured rail/vessel columns,
        // these ride in the notes block so the catalyst's dispatcher
        // sees the equipment IDs at dispatch time. Server-side parsers
        // already accept this overflow pattern (see CARGO + STOPS).
        if mode == .rail, !reportingMarks.isEmpty || !aarClass.isEmpty {
            var parts: [String] = []
            if !reportingMarks.isEmpty {
                let key = laneUsesNorthAmericanRailIdentity ? "MARKS" : "OPERATOR_OR_WAGON_MARK"
                parts.append("\(key)=\(reportingMarks)")
            }
            if !aarClass.isEmpty {
                let key = laneUsesNorthAmericanRailIdentity ? "AAR" : "CAR_CLASS"
                parts.append("\(key)=\(aarClass)")
            }
            lines.append("[RAIL] " + parts.joined(separator: " · "))
        }
        if mode == .vessel,
           !bicCode.isEmpty || !isoCode.isEmpty || !imoNumber.isEmpty || !mmsi.isEmpty {
            var parts: [String] = []
            if !bicCode.isEmpty   { parts.append("BIC=\(bicCode)") }
            if !isoCode.isEmpty   { parts.append("ISO=\(isoCode)") }
            if !imoNumber.isEmpty { parts.append("IMO=\(imoNumber)") }
            if !mmsi.isEmpty      { parts.append("MMSI=\(mmsi)") }
            lines.append("[VESSEL] " + parts.joined(separator: " · "))
        }
        return lines.joined(separator: "\n")
    }

    /// Derive isHazmat from the strongest available signal: explicit cargo
    /// type, the trailer's intrinsic hazmat eligibility, or the vertical.
    var isHazmatComputed: Bool {
        if cargoType == .hazmat { return true }
        if trailer?.isHazmatEligible == true { return true }
        if vertical == .hazmat { return true }
        if vertical == .tankerLiquidBulk { return true }
        return false
    }

    // MARK: - T-011 · ePOD lock (2026-05-20)
    //
    // ePOD lock requests verified delivery evidence from the server-owned
    // award and settlement policy. Auto-enabled for product conditions that
    // require stronger delivery evidence:
    // cross-border, dangerous goods, and heavy haul. Monetary thresholds are
    // intentionally absent because an amount has no comparable meaning without
    // a server-owned currency, FX date, and risk policy.

    /// User override — when nil, auto-derive from `requiresEpodLock`.
    /// When set, takes precedence (true = force on, false = force off).
    @Published var ePodLockOverride: Bool? = nil

    /// True when this load's declared product profile requires an automatic
    /// lock. Monetary risk is resolved separately by server policy.
    var requiresEpodLock: Bool {
        if isCrossBorder { return true }
        if isHazmatComputed { return true }
        if vertical == .heavyHaulSpecialized { return true }
        return false
    }

    /// Final ePOD-lock decision sent to the server. Honors any explicit
    /// override; falls back to the auto-derived value.
    var ePodLockEnabled: Bool { ePodLockOverride ?? requiresEpodLock }

    // MARK: - Stop type for multi-stop builder

    struct Stop: Identifiable, Hashable {
        let id = UUID()
        var sequence: Int
        var address: String
        var contactName: String = ""
        var contactPhone: String = ""
        var appointmentISO: String? = nil
        var notes: String = ""
    }
}
