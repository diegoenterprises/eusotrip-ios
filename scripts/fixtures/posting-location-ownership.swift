import Foundation

struct Failure: Error, CustomStringConvertible {
    let description: String
}

func check(_ value: @autoclosure () -> Bool, _ message: String) throws {
    if !value() { throw Failure(description: message) }
}

@MainActor
func eventually(_ condition: () -> Bool) async throws {
    for _ in 0..<10_000 {
        if condition() { return }
        await Task.yield()
    }
    throw Failure(description: "provider request did not start")
}

@MainActor
struct Binding<Value> {
    let get: () -> Value
    let set: (Value) -> Void
    var wrappedValue: Value {
        get { get() }
        nonmutating set { set(newValue) }
    }
}

@MainActor
final class Pending<Value: Sendable> {
    var calls: [String] = []
    var waiting: [String: [CheckedContinuation<Value, any Error>]] = [:]
    func next(_ key: String) async throws -> Value {
        calls.append(key)
        return try await withCheckedThrowingContinuation { waiting[key, default: []].append($0) }
    }
    func has(_ key: String) -> Bool { !(waiting[key]?.isEmpty ?? true) }
    func complete(_ key: String, _ result: Result<Value, any Error>) throws {
        guard var queue = waiting[key], !queue.isEmpty else {
            throw Failure(description: "no pending provider request: \(key)")
        }
        let continuation = queue.removeFirst()
        waiting[key] = queue
        continuation.resume(with: result)
    }
}

struct Coordinate: Sendable { let latitude: Double; let longitude: Double }
enum LatLongParser {
    static func validatedCoordinate(latitude: Double?, longitude: Double?) -> Coordinate? {
        guard let latitude, let longitude, latitude.isFinite, longitude.isFinite,
              (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        return Coordinate(latitude: latitude, longitude: longitude)
    }
    static func parse(_ text: String) -> Coordinate? {
        let values = text.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        return values.count == 2 ? validatedCoordinate(latitude: values[0], longitude: values[1]) : nil
    }
}

struct HereAddress: Sendable {
    let label: String; let countryCode: String?; let countryName: String?
    let stateCode: String?; let state: String?; let county: String?
    let city: String?; let district: String?; let street: String?
    let postalCode: String?; let houseNumber: String?
}
enum HerePlace { struct Coord: Sendable { let lat: Double; let lng: Double } }
struct HereGeocodeItem: Sendable {
    let id: String; let title: String; let address: HereAddress
    let position: HerePlace.Coord?; let mapView: String?; let resultType: String?
}
struct HereSuggestion {
    let id: String; let title: String; let lat: Double?; let lng: Double?
    var city: String? = nil; var stateCode: String? = nil; var resultType: String? = nil
}
struct ResolvedPlace: Sendable { let coordinate: Coordinate; let label: String }

@MainActor
final class HereGeocodingClient {
    static let shared = HereGeocodingClient()
    let pending = Pending<ResolvedPlace?>()
    func resolve(_ hit: HereGeocodeItem) async -> ResolvedPlace? {
        (try? await pending.next(hit.id)) ?? nil
    }
}

@MainActor
final class EusoTripAPI {
    static let shared = EusoTripAPI()
    let pending = Pending<Data>()
    func query<Output: Decodable, Input: Encodable>(_ name: String, input: Input) async throws -> Output {
        try check(name == "hereMaps.autosuggest", "unexpected provider procedure")
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(input)) as! [String: Any]
        let data = try await pending.next(object["query"] as! String)
        return try JSONDecoder().decode(Output.self, from: data)
    }
}

@MainActor
final class AddressHarness {
    var storedText = "A"
    var storedLat: Double? = 10
    var storedLng: Double? = 20
    var textBinding: Binding<String>?
    var latBinding: Binding<Double?>?
    var lngBinding: Binding<Double?>?
    var text: String {
        get { if let textBinding { return textBinding.wrappedValue }; return storedText }
        set { if let textBinding { textBinding.wrappedValue = newValue } else { storedText = newValue } }
    }
    var lat: Double? {
        get { if let latBinding { return latBinding.wrappedValue }; return storedLat }
        set { if let latBinding { latBinding.wrappedValue = newValue } else { storedLat = newValue } }
    }
    var lng: Double? {
        get { if let lngBinding { return lngBinding.wrappedValue }; return storedLng }
        set { if let lngBinding { lngBinding.wrappedValue = newValue } else { storedLng = newValue } }
    }
    var declaredCountry: String? = "USA"
    var declaredISO: String? = "US"
    var replacementRevision: UUID?
    var countrySource: (() -> String?)?
    var isoSource: (() -> String?)?
    var replacementSource: (() -> UUID?)?
    var country: @MainActor () -> String? { { if let source = self.countrySource { return source() }; return self.declaredCountry } }
    var declaredCountryCode: @MainActor () -> String? { { if let source = self.isoSource { return source() }; return self.declaredISO } }
    var replacementID: @MainActor () -> UUID? { { if let source = self.replacementSource { return source() }; return self.replacementRevision } }
    var anchor: (lat: Double, lng: Double) = (39.5, -98)
    var suggestions: [HereSuggestion] = []
    var isLoading = false
    var debounceTask: Task<Void, Never>?
    var selectionTask: Task<Void, Never>?
    var activeRequestID = UUID()
    var appliedSelectionText: String?
    var observedText: String?
    var observedInputContext: InputContext?
    var focused = true
    // ADDRESS_BEHAVIOR
}

enum Mode: String { case truck, rail, vessel, barge }
enum EquipmentChoice: String { case dryVan }
enum MeasurementUnit: String { case kg }
enum ShipperAPI { enum CargoType: String { case general } }
struct PostLoadCountry { let code: String }
enum LoadTemplatesAPI {
    struct Template {
        struct Location { let countryCode: String?; let address: String }
        var origin: Location?; var destination: Location?
        var cargoType: String?; var equipmentType: String?
        var weight: String?; var weightUnit: String?; var rate: String?
        var unNumber: String?; var hazmatClass: String?; var description: String?
        var name: String = "Fixture"
    }
}
struct Animation { static func spring(response: Double, dampingFraction: Double) -> Animation { Animation() } }
@MainActor func withAnimation(_ animation: Animation, _ action: () -> Void) { action() }
struct ResolvedAddress: Sendable { let coord: Coordinate; let stateCode: String? }
struct PostLoadDraftSnapshot {
    var origin: String, destination: String
    var originLat: Double?, originLng: Double?, destLat: Double?, destLng: Double?
    var originCountryCode: String?, destinationCountryCode: String?
}

@MainActor
final class PostingHarness {
    static let postLoadCountries = ["US", "CA", "MX", "GH", "BD", "IN", "NG", "DO", "GB", "FR"].map { PostLoadCountry(code: $0) }
    var origin = "Origin A", destination = "Destination A"
    var originLat: Double? = nil, originLng: Double? = nil
    var destLat: Double? = nil, destLng: Double? = nil
    var originCountryCode = "US", destinationCountryCode = "CA"
    var originReplacementID = UUID(), destinationReplacementID = UUID()
    var originStateCode: String? = "TX", destStateCode: String? = "ON"
    var transportMode: Mode = .truck
    var lastRoutedKey = ""
    var endpointResolutionID = UUID()
    var endpointResolutionTask: Task<Void, Never>?
    var isRouting = false
    var routingError: String?
    var routeDistanceMeters: Double?, routeDurationSeconds: Double?
    var rateRefreshes = 0, authorityInvalidations = 0
    let pending = Pending<ResolvedAddress>()
    var captured: [(String, Double?, Double?)] = []
    var cargoType: ShipperAPI.CargoType = .general
    var equipmentType: EquipmentChoice = .dryVan
    var weightText = "", rateText = "", unNumber = "", hazmatClass = "", notes = ""
    var weightUnit: MeasurementUnit = .kg
    var showTemplatePicker = true
    var templateSaveAck = ""
    enum Step { case lane }
    var step: Step = .lane
    var didHydrateDraft = true
    var draftHydrationTask: Task<Void, Never>?
    var hydrationStarts = 0
    var countriesAvailableForPosting: [PostLoadCountry] { Self.postLoadCountries }
    func hydrateDraftIfPresent() { hydrationStarts += 1 }
    func reconcileCountrySensitiveRequirements() {}
    func locationDisplay(_ place: LoadTemplatesAPI.Template.Location) -> String { place.address }
    func invalidateCommitAuthority() { authorityInvalidations += 1 }
    func recomputeRateCompareIfReady() { rateRefreshes += 1 }
    func humanEndpointMessage(for error: any Error) -> String { String(describing: error) }
    func ensureResolved(text: String, cachedLat: Double?, cachedLng: Double?) async throws -> ResolvedAddress {
        captured.append((text, cachedLat, cachedLng))
        return try await pending.next(text)
    }
    var originBinding: Binding<String> { Binding(get: { self.origin }, set: { self.origin = $0 }) }
    var originLatBinding: Binding<Double?> { Binding(get: { self.originLat }, set: { self.originLat = $0 }) }
    var originLngBinding: Binding<Double?> { Binding(get: { self.originLng }, set: { self.originLng = $0 }) }
    var originCountryBinding: Binding<String> { Binding(get: { self.originCountryCode }, set: { self.originCountryCode = $0 }) }
    var originStateBinding: Binding<String?> { Binding(get: { self.originStateCode }, set: { self.originStateCode = $0 }) }
    var originReplacementBinding: Binding<UUID> { Binding(get: { self.originReplacementID }, set: { self.originReplacementID = $0 }) }
    // COUNTRY_BEHAVIOR
    // ENDPOINT_BEHAVIOR
    // TEMPLATE_BEHAVIOR
    // SWAP_BEHAVIOR
    // HYDRATION_BEHAVIOR
    // COUNTRY_VALIDITY
    // COUNTRY_REACTIONS
    // RESTORE_ENDPOINT_PREFIX
}

@MainActor
final class SharedDraftHarness {
    typealias CargoType = ShipperAPI.CargoType
    struct Country {
        let rawValue: String
        static let unselected = Country(rawValue: "")
        init(rawValue: String) { self.rawValue = rawValue }
        init?(serverCountryCode: String) {
            guard ["US", "CA", "MX"].contains(serverCountryCode) else { return nil }
            self.rawValue = serverCountryCode
        }
    }
    struct ServerDraft {
        struct Location { let displayText: String; let lat: Double?; let lng: Double? }
        var origin: Location?, destination: Location?
        var originCountry: String?, destinationCountry: String?
    }
    var origin = "Old origin", destination = "Old destination"
    var originLat: Double? = 10, originLng: Double? = 20
    var destLat: Double? = 40, destLng: Double? = 50
    var originCountry = Country(rawValue: "US"), destinationCountry = Country(rawValue: "CA")
    var originReplacementID = UUID(), destinationReplacementID = UUID()
    var mode: Mode = .truck
    var pickupDate: Date?, deliveryDate: Date?
    var equipmentType = "", notes = ""
    var weight: Double?, rate: Double?
    var cargoType: ShipperAPI.CargoType = .general
    func cancelServerDraftHydration() {}
    // SHARED_REPLACEMENT_METHODS
    // SHARED_RESTORE_PREFIX
    // SHARED_RESET_PREFIX
}

typealias PostLoadDraft = SharedDraftHarness
struct LoadTemplate {
    var origin: String?, destination: String?, equipmentType: String?
    var weight: Double?, rate: Double?, notes: String?, cargoType: String?
}
extension Notification.Name { static let eusoShipperNavSwap = Notification.Name("fixture-navigation") }
@MainActor final class PickerHarness {
    let draft: SharedDraftHarness
    let slot: String
    init(draft: SharedDraftHarness, slot: String) { self.draft = draft; self.slot = slot }
    // PICKER_APPLY
}
@MainActor final class TemplateHarness {
    let draft: SharedDraftHarness
    init(draft: SharedDraftHarness) { self.draft = draft }
    // SHARED_TEMPLATE_APPLY
}

@MainActor
func suggestion(_ id: String) -> HereSuggestion {
    HereSuggestion(id: id, title: "Place \(id)", lat: 30, lng: -97)
}

@main
struct Verification {
    @MainActor
    static func main() async {
        do {
            var passed = 0
            try await verifyAddress(&passed)
            try await verifyEndpoints(&passed)
            try await verifyRestarts(&passed)
            try await verifyTransfers(&passed)
            print("PASS \(passed) exact-method host cases; fixture providers, no app/device run")
        } catch {
            print("FAIL: \(error)")
            exit(1)
        }
    }

    @MainActor
    static func verifyAddress(_ passed: inout Int) async throws {
        let provider = HereGeocodingClient.shared.pending
        let resolved = ResolvedPlace(coordinate: Coordinate(latitude: 30, longitude: -97), label: "Resolved A")
        let transfer = AddressHarness()
        transfer.handleTextChange("A")
        transfer.replacementRevision = UUID()
        transfer.text = "Restored address"
        transfer.lat = 40; transfer.lng = -80
        transfer.handleTextChange(transfer.text)
        try check(transfer.lat == 40 && transfer.lng == -80, "record transfer was treated as manual text editing")
        transfer.invalidateAddressRequests()
        passed += 1
        for kind in ["edit", "aba", "live-country", "clear", "disappear", "coordinates"] {
            let h = AddressHarness()
            let id = "late-\(kind)"
            h.selectSuggestion(suggestion(id))
            let task = h.selectionTask!
            try await eventually { provider.has(id) }
            switch kind {
            case "edit": h.editableText.wrappedValue = "B"
            case "aba": h.editableText.wrappedValue = "B"; h.editableText.wrappedValue = "A"
            case "live-country": h.declaredCountry = "CAN"
            case "clear": h.editableText.wrappedValue = ""
            case "disappear": h.invalidateAddressRequests()
            default: h.editableText.wrappedValue = "31,-98"
            }
            let retained = h.text
            try provider.complete(id, .success(resolved))
            await task.value
            try check(h.text == retained, "late selection overwrote edit: \(kind)")
            try check(h.lat == (kind == "coordinates" ? 31 : nil), "late selection overwrote coordinate: \(kind)")
            h.invalidateAddressRequests()
            passed += 1
        }

        for fails in [false, true] {
            let h = AddressHarness()
            let a = "replace-a-\(fails)", b = "replace-b-\(fails)"
            h.selectSuggestion(suggestion(a)); let old = h.selectionTask!
            try await eventually { provider.has(a) }
            h.selectSuggestion(suggestion(b)); let fresh = h.selectionTask!
            try await eventually { provider.has(b) }
            try provider.complete(a, fails ? .failure(Failure(description: "old failure")) : .success(resolved))
            await old.value
            try check(h.isLoading && h.selectionTask != nil && h.lat == nil, "old selection cleared new loading state")
            try provider.complete(b, .success(resolved))
            await fresh.value
            h.handleTextChange(h.text)
            try check(h.text == resolved.label && h.lat == 30 && !h.isLoading, "current selection did not commit")
            h.editableText.wrappedValue = "C"
            try check(h.lat == nil, "programmatic text marker suppressed a manual edit")
            h.invalidateAddressRequests()
            passed += 1
        }

        let rapidEdit = AddressHarness()
        rapidEdit.handleTextChange("A")
        rapidEdit.selectSuggestion(suggestion("selection-edit-aba"))
        let rapidSelection = rapidEdit.selectionTask!
        try await eventually { provider.has("selection-edit-aba") }
        try provider.complete("selection-edit-aba", .success(resolved))
        await rapidSelection.value
        // SwiftUI has not delivered the selection's text observer yet.
        rapidEdit.editableText.wrappedValue = "A"
        try check(rapidEdit.lat == nil && rapidEdit.lng == nil, "selection-to-edit ABA retained the selected pin")
        let editID = rapidEdit.activeRequestID
        rapidEdit.handleTextChange(resolved.label)
        try check(rapidEdit.activeRequestID == editID && rapidEdit.observedText == "A", "deferred observer replaced the current edit")
        rapidEdit.invalidateAddressRequests()
        passed += 1

        let global = AddressHarness()
        global.declaredCountry = nil
        global.declaredISO = "FR"
        global.selectSuggestion(suggestion("global-country-change"))
        let globalTask = global.selectionTask!
        try await eventually { provider.has("global-country-change") }
        global.declaredISO = "DE"
        try provider.complete("global-country-change", .success(resolved))
        await globalTask.value
        try check(global.text == "A" && global.lat == nil, "nil HERE filter hid a changed declared country")
        global.invalidateAddressRequests()
        passed += 1

        let concurrentFallback = AddressHarness()
        concurrentFallback.selectSuggestion(suggestion("selection-over-parent-fallback"))
        let explicitSelection = concurrentFallback.selectionTask!
        try await eventually { provider.has("selection-over-parent-fallback") }
        // The parent also resolves coordinates in the background. A coordinate
        // write alone is not proof of an authoritative draft replacement.
        concurrentFallback.lat = 40; concurrentFallback.lng = -80
        try provider.complete("selection-over-parent-fallback", .success(resolved))
        await explicitSelection.value
        try check(concurrentFallback.text == resolved.label && concurrentFallback.lat == 30, "background endpoint resolution suppressed explicit selection")
        concurrentFallback.invalidateAddressRequests()
        passed += 1

        let failed = AddressHarness()
        failed.selectSuggestion(suggestion("current-failure")); let task = failed.selectionTask!
        try await eventually { provider.has("current-failure") }
        try provider.complete("current-failure", .success(nil)); await task.value
        try check(failed.lat == nil && failed.lng == nil && !failed.isLoading, "failed confirmation retained a pin")
        failed.handleTextChange(failed.text)
        failed.invalidateAddressRequests()
        passed += 1

        let api = EusoTripAPI.shared.pending
        let rows = Data("[{\"id\":\"fixture\",\"title\":\"Fixture\"}]".utf8)
        let background = AddressHarness()
        let backgroundRequest = background.currentAddressRequest()
        let backgroundQuery = Task { await background.fetchAutosuggest("background-endpoint-query", request: backgroundRequest) }
        try await eventually { api.has("background-endpoint-query") }
        background.lat = 30; background.lng = -97
        try api.complete("background-endpoint-query", .success(rows))
        await backgroundQuery.value
        try check(background.suggestions.count == 1 && !background.isLoading, "background endpoint resolution suppressed suggestions")
        background.invalidateAddressRequests()
        passed += 1
        for fails in [false, true] {
            let h = AddressHarness()
            let a = "query-a-\(fails)", b = "query-b-\(fails)"
            let request = h.currentAddressRequest()
            let old = Task { await h.fetchAutosuggest(a, request: request) }
            try await eventually { api.has(a) }
            h.editableText.wrappedValue = "B"
            let next = h.currentAddressRequest()
            let fresh = Task { await h.fetchAutosuggest(b, request: next) }
            try await eventually { api.has(b) }
            try api.complete(a, fails ? .failure(Failure(description: "old query failure")) : .success(rows))
            await old.value
            try check(h.isLoading && h.suggestions.isEmpty, "old query mutated newer query state")
            try api.complete(b, .success(rows)); await fresh.value
            try check(!h.isLoading && h.suggestions.count == 1, "current suggestions did not commit")
            h.invalidateAddressRequests()
            passed += 1
        }
        let restored = AddressHarness()
        restored.declaredCountry = "CAN"
        restored.invalidateAddressRequests()
        try check(restored.lat == 10 && restored.lng == 20, "context observer destroyed an atomic restored endpoint")
        passed += 1
    }

    @MainActor
    static func verifyEndpoints(_ passed: inout Int) async throws {
        let point = ResolvedAddress(coord: Coordinate(latitude: 30, longitude: -97), stateCode: "TX")
        for kind in ["replacement", "aba", "country", "teardown"] {
            let h = PostingHarness()
            h.recomputeETAIfReady(); let old = h.endpointResolutionTask!
            try await eventually { h.pending.has("Origin A") }
            switch kind {
            case "replacement":
                h.origin = "Origin B"; h.recomputeETAIfReady()
            case "aba":
                h.origin = "Origin B"; h.recomputeETAIfReady()
                h.origin = "Origin A"; h.recomputeETAIfReady()
            case "country": h.originCountryCode = "CA"
            default: h.invalidateEndpointResolution()
            }
            let fresh = h.endpointResolutionTask
            try h.pending.complete("Origin A", .success(point))
            // A broken gate would proceed into a second provider call. Yield
            // until completion or that forbidden call, then fail deterministically.
            for _ in 0..<100 { await Task.yield() }
            try check(!h.pending.has("Destination A"), "old endpoint proceeded after replacement: \(kind)")
            await old.value
            try check(h.originLat == nil, "stale endpoint committed coordinates")
            h.invalidateEndpointResolution()
            for key in ["Origin A", "Origin B"] {
                while h.pending.has(key) { try h.pending.complete(key, .failure(Failure(description: "test cleanup"))) }
            }
            await fresh?.value
            passed += 1
        }

        let fresh = PostingHarness()
        fresh.recomputeETAIfReady(); let complete = fresh.endpointResolutionTask!
        try await eventually { fresh.pending.has("Origin A") }
        try fresh.pending.complete("Origin A", .success(point))
        try await eventually { fresh.pending.has("Destination A") }
        try fresh.pending.complete("Destination A", .success(point)); await complete.value
        try check(fresh.originLat == 30 && fresh.destLng == -97 && !fresh.isRouting && fresh.rateRefreshes == 1, "current endpoint failed")
        passed += 1

        let moved = PostingHarness()
        moved.recomputeETAIfReady(); let old = moved.endpointResolutionTask!
        try await eventually { moved.pending.has("Origin A") }
        try moved.pending.complete("Origin A", .success(point))
        try await eventually { moved.pending.has("Destination A") }
        moved.destLat = 40; moved.destLng = -80
        try moved.pending.complete("Destination A", .success(point)); await old.value
        try check(moved.destLat == 40 && moved.originLat == nil, "in-flight destination overwrote newer coordinates")
        moved.invalidateEndpointResolution()
        passed += 1

        let errors = PostingHarness()
        errors.recomputeETAIfReady(); let first = errors.endpointResolutionTask!
        try await eventually { errors.pending.has("Origin A") }
        errors.origin = "Origin B"; errors.recomputeETAIfReady(); let second = errors.endpointResolutionTask!
        try await eventually { errors.pending.has("Origin B") }
        try errors.pending.complete("Origin A", .failure(Failure(description: "old error"))); await first.value
        try check(errors.isRouting && errors.routingError == nil, "old endpoint error cleared replacement")
        errors.invalidateEndpointResolution()
        try errors.pending.complete("Origin B", .failure(Failure(description: "test cleanup"))); await second.value
        passed += 1

        let h = PostingHarness()
        h.originLat = 10; h.originLng = 20; h.destLat = 40; h.destLng = 50
        let binding = h.countrySelection(text: h.originBinding, lat: h.originLatBinding, lng: h.originLngBinding,
                                         countryCode: h.originCountryBinding, stateCode: h.originStateBinding,
                                         replacementID: h.originReplacementBinding)
        binding.wrappedValue = "US"
        try check(h.originLat == 10 && h.authorityInvalidations == 0, "same-country selection cleared endpoint")
        binding.wrappedValue = "CA"
        try check(h.origin.isEmpty && h.originLat == nil && h.originStateCode == nil && h.originCountryCode == "CA", "country change kept old endpoint")
        try check(h.destLat == 40 && h.destLng == 50 && h.authorityInvalidations == 1, "country change destroyed opposite endpoint")
        passed += 1

        for code in ["US", "CA", "MX", "GH", "BD", "IN", "NG", "DO", "GB"] {
            try check(h.hereCountryFilter(code)?.count == 3, "missing HERE country filter: \(code)")
        }
        try check(h.hereCountryFilter("") == nil && h.hereCountryFilter("ZZ") == nil, "unknown country got a filter")
        passed += 1

        h.origin = "Original"; h.originCountryCode = "US"; h.originLat = 10; h.originLng = 20
        h.destination = "Destination"; h.destinationCountryCode = "CA"; h.destLat = 40; h.destLng = 50
        h.swapEndpoints()
        try check(h.originCountryCode == "CA" && h.originLat == 40 && h.destinationCountryCode == "US" && h.destLat == 10, "swap broke endpoint record")
        h.invalidateEndpointResolution()
        passed += 1

        let t = LoadTemplatesAPI.Template(origin: .init(countryCode: " us ", address: "Template origin"), destination: .init(countryCode: nil, address: "Template destination"))
        h.applyTemplate(t)
        try check(h.originCountryCode == "US" && h.destinationCountryCode.isEmpty && h.originLat == nil && h.destLat == nil, "template kept stale country/coordinates")
        try check(h.originStateCode == nil && h.destStateCode == nil, "template kept stale subdivisions")
        try check(h.templateCountry("EU") == "" && h.templateCountry("CA") == "CA", "template accepted a non-country region")
        passed += 1
    }

    @MainActor
    static func verifyRestarts(_ passed: inout Int) async throws {
        let point = ResolvedAddress(coord: Coordinate(latitude: 30, longitude: -97), stateCode: "TX")
        let cancelled = PostingHarness()
        cancelled.recomputeETAIfReady()
        let cancelledTask = cancelled.endpointResolutionTask!
        cancelled.invalidateEndpointResolution()
        var cancellationFinished = false
        let completion = Task { @MainActor in
            await cancelledTask.value
            cancellationFinished = true
        }
        try await eventually { cancellationFinished || !cancelled.pending.calls.isEmpty }
        try check(cancelled.pending.calls.isEmpty, "cancelled endpoint called provider before admission check")
        await completion.value
        passed += 1
        for kind in ["template", "origin-country", "destination-country", "restore-country", "restore-identical", "reappear", "identical-swap"] {
            let h = PostingHarness()
            if kind == "identical-swap" {
                h.destination = h.origin
                h.destinationCountryCode = h.originCountryCode
            }
            h.recomputeETAIfReady()
            let old = h.endpointResolutionTask!
            try await eventually { h.pending.has(h.origin) }
            let oldID = h.endpointResolutionID
            switch kind {
            case "template":
                h.applyTemplate(.init(origin: .init(countryCode: "US", address: h.origin), destination: .init(countryCode: "CA", address: h.destination)))
            case "origin-country":
                h.originCountryCode = "CA"
                h.originCountryDidChange()
            case "destination-country":
                h.destinationCountryCode = "US"
                h.destinationCountryDidChange()
            case "restore-country", "restore-identical":
                // Executes the production snapshot's endpoint replacement
                // prefix only; unrelated cargo/date restoration is not modeled.
                h.applyStoredDraft(.init(origin: h.origin, destination: h.destination,
                    originCountryCode: kind == "restore-country" ? "CA" : "US", destinationCountryCode: "CA"))
                try check(h.originStateCode == nil && h.destStateCode == nil, "restored endpoint kept old subdivisions")
            case "identical-swap": h.swapEndpoints()
            default:
                h.invalidateEndpointResolution()
                h.hydrateDraftOnFirstAppearanceIfNeeded()
                try check(h.hydrationStarts == 0, "reappearance overwrote the current draft")
            }
            try check(h.endpointResolutionID != oldID && h.endpointResolutionTask != nil && h.isRouting, "unchanged endpoint did not restart: \(kind)")
            let current = h.endpointResolutionTask!
            try h.pending.complete(h.origin, .success(point))
            await old.value
            try check(h.isRouting && h.originLat == nil, "old callback ended restarted verification: \(kind)")
            try await eventually { h.pending.has(h.origin) }
            try h.pending.complete(h.origin, .success(point))
            try await eventually { h.pending.has(h.destination) }
            try h.pending.complete(h.destination, .success(point))
            await current.value
            try check(!h.isRouting && h.originLat == 30 && h.destLng == -97, "restarted verification did not complete: \(kind)")
            passed += 1
        }
        let missing = PostingHarness()
        missing.originCountryCode = ""
        missing.recomputeETAIfReady()
        try check(!missing.isRouting && missing.endpointResolutionTask == nil, "unselected country started endpoint verification")
        missing.originCountryCode = "EU"
        missing.recomputeETAIfReady()
        try check(!missing.isRouting && missing.endpointResolutionTask == nil, "region was accepted as a country")
        passed += 1

        let firstAppearance = PostingHarness()
        firstAppearance.didHydrateDraft = false
        firstAppearance.hydrateDraftOnFirstAppearanceIfNeeded()
        try check(firstAppearance.hydrationStarts == 1 && !firstAppearance.isRouting, "first appearance skipped stored draft hydration")
        firstAppearance.draftHydrationTask = Task {}
        firstAppearance.hydrateDraftOnFirstAppearanceIfNeeded()
        try check(firstAppearance.hydrationStarts == 1, "appearance duplicated an in-flight hydration")
        passed += 1
    }

    @MainActor
    static func mainField(_ parent: PostingHarness, origin: Bool) -> AddressHarness {
        let field = AddressHarness()
        field.textBinding = Binding(get: { origin ? parent.origin : parent.destination }, set: {
            if origin { parent.origin = $0 } else { parent.destination = $0 }
        })
        field.latBinding = Binding(get: { origin ? parent.originLat : parent.destLat }, set: {
            if origin { parent.originLat = $0 } else { parent.destLat = $0 }
        })
        field.lngBinding = Binding(get: { origin ? parent.originLng : parent.destLng }, set: {
            if origin { parent.originLng = $0 } else { parent.destLng = $0 }
        })
        field.isoSource = { origin ? parent.originCountryCode : parent.destinationCountryCode }
        field.countrySource = { parent.hereCountryFilter(origin ? parent.originCountryCode : parent.destinationCountryCode) }
        field.replacementSource = { origin ? parent.originReplacementID : parent.destinationReplacementID }
        _ = field.synchronizeInputContext()
        return field
    }

    @MainActor
    static func sharedField(_ parent: SharedDraftHarness, origin: Bool) -> AddressHarness {
        let field = AddressHarness()
        field.textBinding = Binding(get: { origin ? parent.origin : parent.destination }, set: {
            if origin { parent.origin = $0 } else { parent.destination = $0 }
        })
        field.latBinding = Binding(get: { origin ? parent.originLat : parent.destLat }, set: {
            if origin { parent.originLat = $0 } else { parent.destLat = $0 }
        })
        field.lngBinding = Binding(get: { origin ? parent.originLng : parent.destLng }, set: {
            if origin { parent.originLng = $0 } else { parent.destLng = $0 }
        })
        field.isoSource = { origin ? parent.originCountry.rawValue : parent.destinationCountry.rawValue }
        field.countrySource = { nil }
        field.replacementSource = { origin ? parent.originReplacementID : parent.destinationReplacementID }
        _ = field.synchronizeInputContext()
        return field
    }

    @MainActor
    static func verifyTransfers(_ passed: inout Int) async throws {
        let provider = HereGeocodingClient.shared.pending
        let resolved = ResolvedPlace(coordinate: Coordinate(latitude: 30, longitude: -97), label: "Late selected place")
        for changedText in [false, true] {
            for contextFirst in [false, true] {
                let parent = PostingHarness()
                let field = mainField(parent, origin: true)
                let id = "composed-restore-\(changedText)-\(contextFirst)"
                field.selectSuggestion(suggestion(id)); let pending = field.selectionTask!
                try await eventually { provider.has(id) }
                parent.applyStoredDraft(.init(origin: changedText ? "Restored origin" : parent.origin,
                    destination: parent.destination, originLat: 40, originLng: -80, destLat: 45, destLng: -81,
                    originCountryCode: "US", destinationCountryCode: "CA"))
                parent.invalidateEndpointResolution()
                if contextFirst { _ = field.synchronizeInputContext() }
                field.handleTextChange(parent.origin)
                _ = field.synchronizeInputContext()
                try provider.complete(id, .success(resolved)); await pending.value
                try check(parent.originLat == 40 && parent.originLng == -80, "composed restore lost its pin")
                try check(parent.origin == (changedText ? "Restored origin" : "Origin A"), "old selection replaced restored record")
                try check(parent.destLat == 45 && field.suggestions.isEmpty && !field.isLoading, "restore mutated opposite endpoint or left stale query")
                field.invalidateAddressRequests()
                passed += 1
            }
        }

        let swapped = PostingHarness()
        swapped.originLat = 10; swapped.originLng = 20; swapped.destLat = 40; swapped.destLng = 50
        let originField = mainField(swapped, origin: true)
        let destinationField = mainField(swapped, origin: false)
        swapped.swapEndpoints()
        swapped.invalidateEndpointResolution()
        originField.handleTextChange(swapped.origin)
        _ = destinationField.synchronizeInputContext()
        destinationField.handleTextChange(swapped.destination)
        try check(swapped.originLat == 40 && swapped.destLat == 10, "composed swap lost transferred pins")
        try check(swapped.originCountryCode == "CA" && swapped.destinationCountryCode == "US", "composed swap lost country declarations")
        originField.invalidateAddressRequests(); destinationField.invalidateAddressRequests()
        passed += 1

        let partiallyTemplated = PostingHarness()
        partiallyTemplated.originLat = 10; partiallyTemplated.originLng = 20
        partiallyTemplated.destLat = 40; partiallyTemplated.destLng = 50
        let partialField = mainField(partiallyTemplated, origin: true)
        let retainedDestinationID = partiallyTemplated.destinationReplacementID
        partiallyTemplated.applyTemplate(.init(origin: .init(countryCode: nil, address: partiallyTemplated.origin)))
        partialField.handleTextChange(partiallyTemplated.origin)
        try check(partiallyTemplated.originLat == nil && partiallyTemplated.originCountryCode.isEmpty, "partial template retained origin evidence")
        try check(partiallyTemplated.destLat == 40 && partiallyTemplated.destinationReplacementID == retainedDestinationID, "partial template replaced an absent destination")
        partialField.invalidateAddressRequests()
        passed += 1

        let parent = SharedDraftHarness()
        let field = sharedField(parent, origin: true)
        field.selectSuggestion(suggestion("same-value-record-aba")); let old = field.selectionTask!
        try await eventually { provider.has("same-value-record-aba") }
        let before = parent.originReplacementID
        parent.replaceOrigin(text: "Intermediate", country: .init(rawValue: "CA"))
        parent.replaceOrigin(text: "Old origin", country: .init(rawValue: "US"))
        try check(parent.originReplacementID != before, "identical-value replacement reused an identity")
        // No SwiftUI observer has run. The live replacement getter must win.
        try provider.complete("same-value-record-aba", .success(resolved)); await old.value
        try check(parent.origin == "Old origin" && parent.originLat == nil && !field.isLoading, "record ABA accepted an obsolete callback")
        _ = field.synchronizeInputContext()
        passed += 1

        parent.replaceOrigin(text: "Restored", lat: 40, lng: -80, country: .init(rawValue: "CA"))
        field.editableText.wrappedValue = "C"
        let editedID = field.activeRequestID
        _ = field.synchronizeInputContext()
        field.handleTextChange("Restored")
        try check(field.text == "C" && field.lat == nil && field.activeRequestID == editedID, "delayed transfer observer undid a manual edit")
        passed += 1

        parent.replaceOrigin(text: "Restored again", lat: 40, lng: -80, country: .init(rawValue: "US"))
        field.selectSuggestion(suggestion("selection-after-transfer")); let latest = field.selectionTask!
        try await eventually { provider.has("selection-after-transfer") }
        let selectionID = field.activeRequestID
        _ = field.synchronizeInputContext()
        field.handleTextChange("Restored again")
        try check(field.activeRequestID == selectionID && field.isLoading, "delayed transfer observer cancelled a newer selection")
        try provider.complete("selection-after-transfer", .success(resolved)); await latest.value
        field.handleTextChange(field.text)
        try check(parent.origin == resolved.label && parent.originLat == 30, "post-transfer selection failed")
        field.invalidateAddressRequests()
        passed += 1

        let originID = parent.originReplacementID, destinationID = parent.destinationReplacementID
        parent.apply(serverDraft: .init(origin: .init(displayText: "Server origin", lat: 12, lng: 13),
            destination: .init(displayText: "Server destination", lat: 14, lng: 15)))
        field.handleTextChange(parent.origin)
        try check(parent.originLat == 12 && parent.destLat == 14, "shared server draft lost coordinates")
        try check(parent.originCountry.rawValue.isEmpty && parent.destinationCountry.rawValue.isEmpty, "missing server countries inherited previous draft")
        try check(parent.originReplacementID != originID && parent.destinationReplacementID != destinationID, "server restore did not replace both identities")
        passed += 1

        for isOrigin in [true, false] {
            let d = SharedDraftHarness()
            let f = sharedField(d, origin: isOrigin)
            let oldID = isOrigin ? d.originReplacementID : d.destinationReplacementID
            PickerHarness(draft: d, slot: isOrigin ? "origin" : "destination").apply(address: f.text)
            _ = f.synchronizeInputContext()
            try check(f.lat == nil && f.lng == nil, "same-label picker kept old coordinates")
            try check(f.replacementID() != oldID, "picker reused replacement identity")
            try check(isOrigin ? d.destLat == 40 : d.originLat == 10, "picker destroyed opposite endpoint")
            passed += 1
        }

        let templated = SharedDraftHarness()
        let templateField = sharedField(templated, origin: true)
        TemplateHarness(draft: templated).apply(.init(origin: templated.origin, destination: templated.destination))
        templateField.handleTextChange(templated.origin)
        try check(templated.originLat == nil && templated.destLat == nil, "text-only template kept old pins")
        try check(templated.originCountry.rawValue.isEmpty && templated.destinationCountry.rawValue.isEmpty, "text-only template invented country evidence")
        passed += 1

        let resetID = parent.originReplacementID
        parent.reset()
        _ = field.synchronizeInputContext()
        try check(parent.origin.isEmpty && parent.originLat == nil && parent.destLat == nil && parent.originReplacementID != resetID, "reset retained previous endpoint identity")
        passed += 1
    }
}
