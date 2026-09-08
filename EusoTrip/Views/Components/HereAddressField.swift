//
//  HereAddressField.swift
//  EusoTrip — autocomplete-aware address input.
//
//  Wraps a `TextField` with HERE Geocoding integration so the user
//  gets typeahead suggestions as they type AND can paste raw
//  coordinates ("32.7767,-96.7970") in lieu of an address — the way
//  truckers actually capture pickup/delivery locations when an
//  address is unknown (oilfield pad, agricultural site, port slip).
//
//  Responsibilities:
//    1. Debounced calls to `hereMaps.autosuggest` (300ms idle gap)
//       so we don't burn the HERE quota per keystroke.
//    2. Suggestion list rendered inline; tap fills `text` + sets
//       `lat`/`lng` (via the suggest result, or a follow-up
//       `hereMaps.geocode` if HERE returned a categorical hit
//       without coordinates).
//    3. "lat,lng" / "lat lng" / "lat;lng" raw-coord parser. When
//       both numbers parse cleanly into the lat/lng ranges we set
//       `lat`/`lng` directly + suppress the autosuggest dropdown.
//    4. Disposable Task per debounce — typing fast cancels the
//       in-flight HERE call so suggestions reflect the latest text.
//
//  Caller contract:
//    HereAddressField(text: $draft.origin,
//                     lat:  $draft.originLat,
//                     lng:  $draft.originLng,
//                     placeholder: "City, ST or lat,lng")
//
//  When the user clears the field manually, lat/lng are also reset
//  to nil so a stale geocode doesn't ride along with a half-typed
//  re-edit.
//

import SwiftUI
import CoreLocation

@MainActor
struct HereAddressField: View {
    @Binding var text: String
    @Binding var lat: Double?
    @Binding var lng: Double?
    var placeholder: String = "City, ST or lat,lng"
    /// Anchor for the autosuggest call. Defaults to a continental-US
    /// centroid (Lebanon, KS) so US lookups bias toward US results
    /// without requiring location authorization.
    var anchor: (lat: Double, lng: Double) = (39.5, -98.0)
    /// Live HERE alpha-3 filter. nil means unfiltered, not a default jurisdiction.
    var country: @MainActor () -> String? = { nil }
    /// Keep the selected ISO country distinct from the optional provider filter.
    var declaredCountryCode: @MainActor () -> String? = { nil }
    /// A complete endpoint replacement is not a manual edit or background fix.
    var replacementID: @MainActor () -> UUID? = { nil }

    @Environment(\.palette) private var palette
    @State private var suggestions: [HereSuggestion] = []
    @State private var isLoading: Bool = false
    @State private var debounceTask: Task<Void, Never>? = nil
    @State private var selectionTask: Task<Void, Never>? = nil
    @State private var activeRequestID = UUID()
    @State private var appliedSelectionText: String? = nil
    @State private var observedText: String? = nil
    @State private var observedInputContext: InputContext? = nil
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: parsedBindingCoordinate != nil ? "checkmark.circle.fill" : "magnifyingglass")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(parsedBindingCoordinate != nil ? AnyShapeStyle(LinearGradient.diagonal) : AnyShapeStyle(palette.textTertiary))
                TextField(placeholder, text: editableText)
                    .textFieldStyle(.plain)
                    .font(EType.body)
                    .autocorrectionDisabled(true)
                    .textInputAutocapitalization(.words)
                    .focused($focused)
                    .onChange(of: text) { _, newValue in
                        handleTextChange(newValue)
                    }
                if isLoading {
                    ProgressView().scaleEffect(0.7)
                } else if !text.isEmpty {
                    Button {
                        editableText.wrappedValue = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(palette.textTertiary)
                    }.buttonStyle(.plain)
                }
            }

            if focused, !suggestions.isEmpty {
                suggestionList
            }
            if let coordHint = LatLongParser.parse(text) {
                coordChip(coordHint)
            }
        }
        .onAppear { _ = synchronizeInputContext() }
        .onChange(of: inputContext) { _, _ in _ = synchronizeInputContext() }
        .onDisappear { invalidateAddressRequests() }
    }

    // MARK: - Suggestion list

    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(suggestions.prefix(6)) { s in
                suggestionRow(s)
            }
        }
        .background(palette.bgCard)
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(palette.borderFaint))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    /// Extracted into its own builder to keep `suggestionList` simple
    /// enough for the SwiftUI type checker. Inlining a Button + nested
    /// HStack + foreach modifiers triggered "compiler is unable to
    /// type-check this expression in reasonable time."
    @ViewBuilder
    private func suggestionRow(_ s: HereSuggestion) -> some View {
        Button {
            selectSuggestion(s)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "mappin.circle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LinearGradient.diagonal)
                Text(s.title)
                    .font(EType.caption)
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        Divider().overlay(palette.borderFaint)
    }

    private func coordChip(_ coordinate: CLLocationCoordinate2D) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "scope")
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(LinearGradient.diagonal)
            Text("Coordinates · \(LatLongParser.displayString(coordinate))")
                .font(EType.caption)
                .foregroundStyle(palette.textSecondary)
        }
    }

    // MARK: - Behavior

    private struct InputContext: Equatable {
        let country: String?
        let declaredCountryCode: String?
        let replacementID: UUID?
        let anchorLat: Double
        let anchorLng: Double
    }

    private struct AddressRequest {
        let id: UUID
        let text: String
        let context: InputContext
    }

    private var inputContext: InputContext {
        InputContext(country: country(), declaredCountryCode: declaredCountryCode(),
                     replacementID: replacementID(), anchorLat: anchor.lat, anchorLng: anchor.lng)
    }

    private func synchronizeInputContext() -> Bool {
        let current = inputContext
        guard current != observedInputContext else { return false }
        let replaced = current.replacementID != observedInputContext?.replacementID
        observedInputContext = current
        invalidateAddressRequests()
        if replaced { observedText = text }
        return replaced
    }

    private var editableText: Binding<String> {
        Binding(get: { self.text }, set: { value in
            guard value != self.text else { return }
            _ = self.synchronizeInputContext()
            self.appliedSelectionText = nil
            // Binding edits are synchronous; the selection's observer may
            // still be pending when the user returns to the previous text.
            self.observedText = nil
            self.text = value
            self.handleTextChange(value)
        })
    }

    private func currentAddressRequest() -> AddressRequest {
        AddressRequest(id: activeRequestID, text: text, context: inputContext)
    }

    private func ownsAddressRequest(_ request: AddressRequest) -> Bool {
        request.id == activeRequestID && request.text == text
            && request.context == inputContext
            && !Task.isCancelled
    }

    private func invalidateAddressRequests() {
        activeRequestID = UUID()
        debounceTask?.cancel()
        debounceTask = nil
        selectionTask?.cancel()
        selectionTask = nil
        isLoading = false
        suggestions = []
        appliedSelectionText = nil
    }

    private func handleTextChange(_ newValue: String) {
        guard newValue == text else { return }
        if synchronizeInputContext() { return }
        guard observedText != newValue else { return }
        observedText = newValue
        if appliedSelectionText == newValue {
            appliedSelectionText = nil
            return
        }
        invalidateAddressRequests()

        // Coord paste — short-circuit autosuggest entirely so the user
        // gets a clean confirmation chip without a bogus dropdown.
        if let coordinate = LatLongParser.parse(newValue) {
            lat = coordinate.latitude
            lng = coordinate.longitude
            suggestions = []
            return
        }

        // Manual edit invalidates the previous geocode pin. Don't keep
        // a stale lat/lng paired with new text — the server-side
        // geocode fallback will rebuild it on submit if needed.
        if lat != nil || lng != nil {
            lat = nil; lng = nil
        }

        let q = newValue.trimmingCharacters(in: .whitespaces)
        if q.count < 2 { suggestions = []; return }

        let request = currentAddressRequest()
        debounceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard ownsAddressRequest(request) else { return }
            await fetchAutosuggest(q, request: request)
        }
    }

    private func fetchAutosuggest(_ q: String, request: AddressRequest) async {
        struct Anchor: Encodable { let lat: Double; let lng: Double }
        struct In: Encodable { let query: String; let anchor: Anchor; let limit: Int; let country: String? }
        struct Item: Decodable, Identifiable {
            let id: String; let title: String
            let lat: Double?; let lng: Double?
            // Optional structured hints — present when the server proc passes
            // HERE's address admin through; nil-tolerant if it doesn't. The
            // confirming geocode in `acceptSuggestion` uses these to pin the
            // right same-named place across states.
            let city: String?; let state: String?; let resultType: String?
        }

        defer { if request.id == activeRequestID { isLoading = false } }
        guard ownsAddressRequest(request) else { return }
        isLoading = true

        do {
            let items: [Item] = try await EusoTripAPI.shared.query(
                "hereMaps.autosuggest",
                input: In(
                    query: q,
                    anchor: Anchor(lat: request.context.anchorLat, lng: request.context.anchorLng),
                    limit: 8,
                    country: request.context.country
                )
            )
            guard ownsAddressRequest(request) else { return }
            suggestions = items.map {
                HereSuggestion(id: $0.id, title: $0.title, lat: $0.lat, lng: $0.lng,
                               city: $0.city, stateCode: $0.state, resultType: $0.resultType)
            }
        } catch {
            guard ownsAddressRequest(request) else { return }
            // Silent — suggestion list disappears on error so the user
            // can still type a free-form address. Server-side geocode
            // fallback runs at submit time so submission isn't blocked.
            suggestions = []
        }
    }

    private func selectSuggestion(_ s: HereSuggestion) {
        _ = synchronizeInputContext()
        invalidateAddressRequests()
        lat = nil
        lng = nil
        focused = false
        isLoading = true
        let request = currentAddressRequest()
        selectionTask = Task { await acceptSuggestion(s, request: request) }
    }

    private func acceptSuggestion(_ s: HereSuggestion, request: AddressRequest) async {
        // Context can change without a new task (for example, draft restore).
        // Only this request's UUID may retire its spinner, never a newer owner.
        defer { if request.id == activeRequestID { isLoading = false; selectionTask = nil } }
        guard ownsAddressRequest(request) else { return }

        // CONFIRMING RESOLVE — do NOT trust the suggestion's ride-along
        // coordinate or its raw title. The autosuggest `at=` hint can drag a
        // same-named place 1,000+ mi to another state (Houston "Barbours Cut"
        // → "Barbour Ct, San Pedro CA"; "Terminal Island" → Miami FL). We
        // forward-geocode the chosen title with NO `at=` bias and lock onto
        // the result whose admin (city/state) matches — so origin AND
        // destination each resolve to their TRUE coordinate independently,
        // and the stored label is rebuilt from structured fields, never the
        // raw "Part near (of) …" title.
        let suggestionCoordinate = LatLongParser.validatedCoordinate(
            latitude: s.lat,
            longitude: s.lng
        )
        let hint = HereGeocodeItem(
            id: s.id,
            title: s.title,
            address: HereAddress(
                label: s.title, countryCode: request.context.country, countryName: nil,
                stateCode: s.stateCode, state: nil, county: nil,
                city: s.city, district: nil, street: nil,
                postalCode: nil, houseNumber: nil
            ),
            position: suggestionCoordinate.map {
                HerePlace.Coord(lat: $0.latitude, lng: $0.longitude)
            },
            mapView: nil,
            resultType: s.resultType
        )

        let resolved = await HereGeocodingClient.shared.resolve(hint)
        guard ownsAddressRequest(request) else { return }
        isLoading = false
        selectionTask = nil
        activeRequestID = UUID()
        if let resolved,
           let coordinate = LatLongParser.validatedCoordinate(
               latitude: resolved.coordinate.latitude,
               longitude: resolved.coordinate.longitude
           ) {
            appliedSelectionText = resolved.label
            text = resolved.label
            self.lat = coordinate.latitude
            self.lng = coordinate.longitude
            return
        }

        // Keep editable text after a failed confirmation, never a confirmed pin.
        appliedSelectionText = s.title
        text = s.title
        lat = nil
        lng = nil
    }

    private var parsedBindingCoordinate: CLLocationCoordinate2D? {
        LatLongParser.validatedCoordinate(latitude: lat, longitude: lng)
    }
}

private struct HereSuggestion: Identifiable {
    let id: String
    let title: String
    let lat: Double?
    let lng: Double?
    /// Structured admin from the autosuggest hit (nil when the server proc
    /// doesn't forward it). Seeds the confirming geocode's admin match so the
    /// right same-named place wins across states.
    var city: String? = nil
    var stateCode: String? = nil
    var resultType: String? = nil
}
