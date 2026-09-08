//
//  250_PostLoadStep1Lane.swift
//  EusoTrip — Shipper · Post-a-Load · Step 1 LANE.
//
//  First step of the wizard. Origin + destination + pickup window.
//  Bound to the shared `PostLoadDraft`. "Continue" advances to 251
//  Equipment via NotificationCenter screen-swap.
//

import SwiftUI

struct PostLoadStep1LaneScreen: View {
    let theme: Theme.Palette
    @StateObject private var ownedDraft: PostLoadDraft
    private let injectedDraft: PostLoadDraft?
    let resumeDraftId: String?

    @MainActor
    init(
        theme: Theme.Palette,
        draft: PostLoadDraft? = nil,
        resumeDraftId: String? = nil
    ) {
        self.theme = theme
        self.injectedDraft = draft
        _ownedDraft = StateObject(wrappedValue: draft ?? PostLoadDraft())
        self.resumeDraftId = resumeDraftId
    }

    private var draft: PostLoadDraft { injectedDraft ?? ownedDraft }

    var body: some View {
        Shell(theme: theme) {
            PostLoadStep1Body(draft: draft, resumeDraftId: resumeDraftId)
        } nav: {
            shipperLifecycleNav()
        }
    }
}

private struct PostLoadStep1Body: View {
    @Environment(\.palette) private var palette
    @ObservedObject var draft: PostLoadDraft
    let resumeDraftId: String?

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: Space.s4) {
                header
                hydrateStatus
                fieldsCard
                ctaRow
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, 14)
            .padding(.top, 56)
        }
        .task(id: resumeDraftId ?? "") {
            guard let resumeDraftId, !resumeDraftId.isEmpty else { return }
            await draft.hydrateFromServerDraft(id: resumeDraftId)
        }
        .onDisappear {
            draft.cancelServerDraftHydration(for: resumeDraftId)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                EusoTripBrandMark(size: 12).font(.system(size: 9, weight: .heavy)).foregroundStyle(LinearGradient.diagonal)
                Text("POST A LOAD · STEP 1 · LANE")
                    .font(.system(size: 9, weight: .heavy)).tracking(1.0)
                    .foregroundStyle(LinearGradient.diagonal)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Text("Where is the freight going?")
                .font(.system(size: 22, weight: .heavy))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
            Text("Enter origin, destination and the pickup window.")
                .font(EType.body).foregroundStyle(palette.textSecondary)
                .lineLimit(2).minimumScaleFactor(0.85)
        }
    }

    @ViewBuilder
    private var hydrateStatus: some View {
        if draft.isHydratingDraft {
            LifecycleCard(accentGradient: true) {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.8)
                    Text("Resuming saved draft...")
                        .font(EType.caption)
                        .foregroundStyle(palette.textSecondary)
                    Spacer(minLength: 0)
                }
            }
        } else if let error = draft.hydrateError {
            LifecycleCard(accentDanger: true) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Could not resume that draft")
                        .font(EType.bodyStrong)
                        .foregroundStyle(Brand.danger)
                    Text(error)
                        .font(EType.caption)
                        .foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let resumeDraftId {
                        Button {
                            Task { await draft.hydrateFromServerDraft(id: resumeDraftId) }
                        } label: {
                            Text("Retry")
                                .font(.system(size: 11, weight: .heavy))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(LinearGradient.diagonal)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        } else if let id = draft.hydratedDraftId, id == resumeDraftId {
            LifecycleCard(accentGradient: true) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(LinearGradient.diagonal)
                    Text("Saved draft resumed.")
                        .font(EType.caption)
                        .foregroundStyle(palette.textSecondary)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var fieldsCard: some View {
        LifecycleCard {
            // ── Mode picker (T-002 · 2026-05-20) ────────────────────
            // Drives the entire wizard. Picking Rail surfaces rail
            // equipment chips on Step 2 (251_PostLoadStep2Equipment.swift
            // already switches on draft.mode at line 24). Picking Vessel
            // does the same for vessel chips. Clearing equipmentType on
            // change prevents a stale truck selection from carrying into
            // a rail/vessel load — every mode has its own equipment list.
            //
            // Bound to `draft.mode` (PostLoadDraft.Mode, 3 cases:
            // truck/rail/vessel). The canonical `TransportMode` enum from
            // `Models/Multimodal/MultiModalCore.swift` adds a 4th case
            // (.barge); migrating `draft.mode` to the canonical type is
            // tracked separately so every existing exhaustive switch in
            // 251 / 253 / 257 stays valid.
            LifecycleSection(label: "MODE", icon: "shippingbox.and.arrow.backward")
            Picker("Mode", selection: $draft.mode) {
                ForEach(PostLoadDraft.Mode.allCases) { m in
                    Text(m.label).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: draft.mode) { oldMode, newMode in
                let allowedCountries = countries(for: newMode)
                if !allowedCountries.contains(draft.originCountry) {
                    draft.originCountry = .unselected
                    draft.origin = ""
                    draft.originLat = nil
                    draft.originLng = nil
                }
                if !allowedCountries.contains(draft.destinationCountry) {
                    draft.destinationCountry = .unselected
                    draft.destination = ""
                    draft.destLat = nil
                    draft.destLng = nil
                }
                draft.reconcileCountrySensitiveRequirements()
                // T-031 · 2026-05-20 — Canonical cross-track auto-snap.
                // When the user flips truck → rail (or any combo), look
                // up the equivalent equipment in the new mode via
                // `EquipmentEquivalency.equivalent(of:in:)` from T-001's
                // foundation. The existing trailer (TrailerCode) is the
                // only structured source today; PostLoadDraft will grow
                // `railCar: RailCarKind?` and `vesselClass: VesselClassKind?`
                // in T-031b so the suggestion can actually be stored —
                // until then this surfaces the suggestion via the
                // existing `equipmentType: String` field as a label
                // hint, and clears `trailer` (TrailerCode is truck-only).
                guard let truckTrailer = draft.trailer else {
                    // No canonical trailer set yet → standard clear.
                    draft.equipmentType = ""
                    return
                }
                let source = AnyEquipment.truck(truckTrailer)
                let targetMode: TransportMode = {
                    switch newMode {
                    case .truck:  return .truck
                    case .rail:   return .rail
                    case .vessel: return .vessel
                    }
                }()
                let equivalent = EquipmentEquivalency.equivalent(of: source, in: targetMode)
                switch equivalent {
                case .truck(let t):
                    // truck → truck (no change really, but the equivalency
                    // map can return a same-mode result for completeness).
                    draft.trailer = t
                    draft.equipmentType = t.rawValue
                case .rail(let r):
                    // Rail-mode pick. Wizard doesn't yet have a railCar
                    // field, so we hint via equipmentType and clear
                    // trailer (canonically truck-only).
                    draft.trailer = nil
                    draft.equipmentType = r.rawValue
                case .vessel(let v):
                    draft.trailer = nil
                    draft.equipmentType = v.rawValue
                case .none:
                    // No canonical equivalent (e.g., livestock → rail/vessel
                    // has no match). Fall back to clearing so Step 2 surfaces
                    // its full mode list and the user picks fresh.
                    draft.trailer = nil
                    draft.equipmentType = ""
                }
                _ = oldMode    // silenced — oldMode reserved for future undo/redo
            }

            // Exact country selection drives server-owned jurisdiction,
            // registration, commercial and dangerous-goods policy. Truck and
            // Rail expose only governed ground countries; Vessel remains
            // worldwide. No country inherits another country's rules or fee.
            LifecycleSection(label: "COUNTRIES", icon: "globe")
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("ORIGIN").font(.system(size: 9, weight: .heavy)).tracking(0.8).foregroundStyle(palette.textTertiary)
                    Picker("Origin country", selection: originCountrySelection) {
                        ForEach(countries(for: draft.mode)) { c in
                            Text(countryPickerLabel(c)).tag(c)
                        }
                    }
                    .pickerStyle(.menu)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(palette.bgCard.opacity(0.6))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(palette.borderFaint, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                Image(systemName: "arrow.right")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(palette.textTertiary)
                VStack(alignment: .leading, spacing: 4) {
                    Text("DESTINATION").font(.system(size: 9, weight: .heavy)).tracking(0.8).foregroundStyle(palette.textTertiary)
                    Picker("Destination country", selection: destinationCountrySelection) {
                        ForEach(countries(for: draft.mode)) { c in
                            Text(countryPickerLabel(c)).tag(c)
                        }
                    }
                    .pickerStyle(.menu)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(palette.bgCard.opacity(0.6))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(palette.borderFaint, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            if draft.isCrossBorder {
                HStack(spacing: 6) {
                    Image(systemName: draft.isUSMCA ? "checkmark.seal.fill" : "exclamationmark.shield.fill")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(LinearGradient.diagonal)
                    Text(draft.isUSMCA ? "USMCA lane - preferential treatment eligible" : "Cross-border lane - customs broker required")
                        .font(.system(size: 10, weight: .heavy)).tracking(0.4)
                        .foregroundStyle(palette.textPrimary)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background { LinearGradient.diagonal.opacity(0.10) }
                .clipShape(Capsule())
            }

            LifecycleSection(label: "LANE", icon: "map")
            // Origin / destination use HereAddressField so the user gets
            // typeahead suggestions from the HERE Geocoding API and can
            // also paste raw coordinates ("32.7767,-96.7970") — the way
            // truckers capture pickup/delivery for unaddressed sites
            // (oilfield pads, agricultural lots, port slips). Coords
            // ride along to `shippers.create` so distance + map render
            // without a second-pass server geocode.
            field(label: "Origin") {
                HereAddressField(
                    text: $draft.origin,
                    lat:  $draft.originLat,
                    lng:  $draft.originLng,
                    placeholder: "City, ST or lat,lng",
                    country: { draft.originCountry.hereCountryCode },
                    declaredCountryCode: { draft.originCountry.rawValue }
                )
            }
            field(label: "Destination") {
                HereAddressField(
                    text: $draft.destination,
                    lat:  $draft.destLat,
                    lng:  $draft.destLng,
                    placeholder: "City, ST or lat,lng",
                    country: { draft.destinationCountry.hereCountryCode },
                    declaredCountryCode: { draft.destinationCountry.rawValue }
                )
            }
            field(label: "Pickup window") {
                DatePicker("", selection: Binding(
                    get: { draft.pickupDate ?? Date() },
                    set: { draft.pickupDate = $0 }
                ), displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
            }
            field(label: "Delivery window (optional)") {
                DatePicker("", selection: Binding(
                    get: { draft.deliveryDate ?? Date().addingTimeInterval(86400) },
                    set: { draft.deliveryDate = $0 }
                ), displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
            }
        }
    }

    private func countries(for mode: PostLoadDraft.Mode) -> [PostLoadDraft.Country] {
        switch mode {
        case .truck, .rail:
            return [.unselected] + PostLoadDraft.Country.supportedGroundCases
        case .vessel:
            return PostLoadDraft.Country.allCases
        }
    }

    private var originCountrySelection: Binding<PostLoadDraft.Country> {
        Binding(
            get: { draft.originCountry },
            set: { country in
                guard country != draft.originCountry else { return }
                draft.originCountry = country
                draft.origin = ""
                draft.originLat = nil
                draft.originLng = nil
                draft.reconcileCountrySensitiveRequirements()
            }
        )
    }

    private var destinationCountrySelection: Binding<PostLoadDraft.Country> {
        Binding(
            get: { draft.destinationCountry },
            set: { country in
                guard country != draft.destinationCountry else { return }
                draft.destinationCountry = country
                draft.destination = ""
                draft.destLat = nil
                draft.destLng = nil
                draft.reconcileCountrySensitiveRequirements()
            }
        )
    }

    private func countryPickerLabel(_ country: PostLoadDraft.Country) -> String {
        guard country.isExactISO else { return country.label }
        return "\(country.flag) \(country.rawValue) · \(country.label)"
    }

    @ViewBuilder
    private func field<Inner: View>(label: String, @ViewBuilder content: () -> Inner) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(.system(size: 9, weight: .heavy)).tracking(0.8).foregroundStyle(palette.textTertiary)
            content()
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.bgCard.opacity(0.6))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(palette.borderFaint, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private var ctaRow: some View {
        HStack(spacing: 10) {
            Button {
                // T-004 · 2026-05-20: routed to 255 (MultiStop builder),
                // not 256 (AddressPicker). The audit caught a typo where
                // the multi-stop affordance was opening the single-address
                // picker, which had no multi-stop UX. Address-book lookup
                // stays available via the individual Origin/Destination
                // HereAddressField suggestions above.
                NotificationCenter.default.post(name: .eusoShipperNavSwap, object: nil, userInfo: ["screenId": "255"])
            } label: {
                Text("Multi-stop builder").font(.system(size: 11, weight: .heavy)).tracking(0.4).foregroundStyle(palette.textPrimary)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(palette.tintNeutral).clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!canAdvance)
            .opacity(canAdvance ? 1 : 0.48)
            Spacer(minLength: 0)
            Button {
                NotificationCenter.default.post(name: .eusoShipperNavSwap, object: nil, userInfo: ["screenId": "251"])
            } label: {
                Text("Continue").font(.system(size: 13, weight: .heavy)).tracking(0.4).foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(LinearGradient.diagonal)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!canAdvance)
            .opacity(canAdvance ? 1 : 0.48)
        }
    }

    private var canAdvance: Bool {
        guard let resumeDraftId,
              !resumeDraftId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return true
        }
        return !draft.isHydratingDraft
            && draft.hydrateError == nil
            && draft.hydratedDraftId == resumeDraftId.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

#Preview("250 · Lane · Night") {
    PostLoadStep1LaneScreen(theme: Theme.dark).environmentObject(EusoTripSession()).preferredColorScheme(.dark)
}
#Preview("250 · Lane · Afternoon") {
    PostLoadStep1LaneScreen(theme: Theme.light).environmentObject(EusoTripSession()).preferredColorScheme(.light)
}
