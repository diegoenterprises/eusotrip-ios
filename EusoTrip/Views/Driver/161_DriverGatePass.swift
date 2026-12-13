//
//  161_DriverGatePass.swift
//  EusoTrip — Driver · Arrival pass (W1CI01 CI_p_valid, CI_regular_pass; M301, M304).
//
//  One pass for one visit: the pass's state first, then the pass with its
//  code and the short code, then the visit it is for. Apple Wallet shows the
//  same pass. Checking in uses it once at the gate.
//  Contract: ARRIVAL-PASS-GATE-v1 (`arrivalPass.getDriverPass`,
//  `arrivalPass.markAppleWalletAdded`), patch h / PR #192.
//

import SwiftUI

enum ArrivalPassStatus: String, Codable, Sendable { case valid, held, used, blocked, revoked, expired }

enum GateDeclineReasonCode: String, Codable, Sendable, CaseIterable {
    case outsideAppointmentWindow = "outside_appointment_window"
    case equipmentMismatch = "equipment_mismatch"
    case driverMismatch = "driver_mismatch"
    case missingRequiredDocument = "missing_required_document"
    case safetyCondition = "safety_condition"

    var label: String {
        switch self {
        case .outsideAppointmentWindow: return "Outside the appointment window"
        case .equipmentMismatch: return "Equipment doesn't match the pass"
        case .driverMismatch: return "Driver doesn't match the pass"
        case .missingRequiredDocument: return "A required document is missing"
        case .safetyCondition: return "Safety condition"
        }
    }
}

enum GatePassEffect: String, Codable, Sendable { case staysValid = "stays_valid", blocked, revoked }

struct AppleWalletPassState: Codable, Sendable, Equatable {
    let available: Bool
    let addedAt: String?
    let passUrl: String?
}

struct GateDeclineRecord: Codable, Sendable, Equatable, Identifiable {
    var id: String { declineId }
    let declineId: String
    let passId: String
    let reasonCode: GateDeclineReasonCode
    let reasonLabel: String
    let passEffect: GatePassEffect
    let passEffectCopy: String
    let whatYouSaw: String?
    let declinedByName: String
    let declinedByRole: String
    let laneLabel: String
    let declinedAt: String
    let seenAtGate: Bool
    let isCheckin: Bool
    let custodyUnchanged: Bool
    let idempotentReplay: Bool
}

struct ArrivalPassRecord: Codable, Sendable, Equatable, Identifiable {
    var id: String { passId }
    let contractVersion: String
    let passId: String
    let passNumber: Int
    let passCode: String
    let qrPayload: String
    let status: ArrivalPassStatus
    let statusBanner: String
    let validFrom: String
    let validUntil: String
    let facilityId: Int?
    let facilityName: String
    let visitType: String
    let stopIndex: Int
    let stopTotal: Int
    let loadId: Int
    let loadNumber: String
    let appointmentId: Int?
    let appointmentCode: String?
    let appointmentWindowStart: String?
    let appointmentWindowEnd: String?
    let driverId: Int?
    let driverName: String
    let carrierName: String
    let tractorNumber: String?
    let trailerNumber: String?
    let issuedAt: String
    let issuedByName: String
    let issuedByFacility: String
    let appleWallet: AppleWalletPassState
    let decline: GateDeclineRecord?
    let heldSummary: String?
    let replaceRevokeDisabled: Bool
}


enum ArrivalPassFormat {
    static func date(_ iso: String?) -> Date? {
        guard let iso else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: iso) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: iso)
    }
    static func clock(_ iso: String?) -> String {
        guard let d = date(iso) else { return "—" }
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f.string(from: d)
    }
    static func day(_ iso: String?) -> String {
        guard let d = date(iso) else { return "—" }
        let f = DateFormatter(); f.dateFormat = "MMM d"; return f.string(from: d)
    }
}

struct ArrivalTrip: Decodable, Equatable {
    let id: String
    let status: String
    let assignmentVersion: String

    var stop: Int? {
        switch status {
        case "assigned", "confirmed", "accepted", "en_route_pickup", "at_pickup", "pickup_checkin",
             "locked", "backing_in", "brakes_set", "connecting", "loading_locked", "loading", "loading_exception":
            return 1
        case "loaded", "load_locked_filled", "in_transit", "transit_hold", "transit_exception",
             "at_delivery", "delivery_checkin", "discharging", "unloading", "unloading_exception":
            return 2
        default: return nil
        }
    }

    func matches(_ pass: ArrivalPassRecord, driver: Int) -> Bool {
        let code = pass.passCode.replacingOccurrences(of: " ", with: "")
        return driver > 0 && pass.driverId == driver && String(pass.loadId) == id &&
            pass.contractVersion == "ARRIVAL-PASS-GATE-v1" && pass.stopIndex == stop &&
            pass.stopTotal == 2 && pass.visitType == (stop == 1 ? "pickup" : "delivery") &&
            (pass.facilityId ?? 0) > 0 && !pass.passId.isEmpty &&
            code.count == 6 && code.allSatisfy { "ABCDEFGHJKLMNPQRSTUVWXYZ23456789".contains($0) } &&
            pass.qrPayload == "eusotrip:pass:v1:\(pass.passId):\(code)"
    }

    func stillCurrent(_ trip: ArrivalTrip?) -> Bool {
        guard let trip, let stop else { return false }
        return trip.id == id && trip.stop == stop && trip.assignmentVersion == assignmentVersion
            && assignmentVersion.count == 64 && assignmentVersion.utf8.allSatisfy {
                (48...57).contains($0) || (97...102).contains($0)
            }
    }
}

private struct ArrivalContext: Equatable {
    let account: String?
    let company: String?
    let role: String?
    let load: Int?
    let active: Bool
}

private struct ArrivalSnapshot {
    let context: ArrivalContext
    let record: ArrivalPassRecord
    let start: Date
    let end: Date
    let checked: Date

    func usable(at now: Date) -> Bool {
        record.status == .valid && start <= now && now < end &&
            checked <= now && now.timeIntervalSince(checked) < 60
    }
}

struct DriverArrivalPassView: View {
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var sizeClass
    @EnvironmentObject private var session: EusoTripSession
    @Environment(\.scenePhase) private var phase
    var loadId: Int? = nil
    @State private var snapshot: ArrivalSnapshot?
    @State private var generation = UUID()
    @State private var now = Date()
    private var context: ArrivalContext {
        ArrivalContext(account: session.user?.id, company: session.user?.companyId,
                       role: session.user?.role, load: loadId, active: phase == .active)
    }
    private var pass: ArrivalPassRecord? { snapshot?.context == context ? snapshot?.record : nil }
    private var usable: Bool { pass != nil && snapshot?.usable(at: now) == true }
    @State private var loadFailed = false
    @State private var loading = true


    var body: some View {
        Group {
            if sizeClass == .regular {
                // CI_regular_pass: the pass on the leading leaf; its state,
                // Apple Wallet and what checking in does on the trailing leaf.
                HStack(alignment: .top, spacing: 44) {
                    VStack(alignment: .leading, spacing: Space.s4) { header; passCard }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: Space.s4) {
                        Text("THE PASS AND THE VISIT").font(EType.mono(.micro)).tracking(1.0)
                            .foregroundStyle(palette.textSecondary)
                        stateBox; walletCard; whatCheckingInDoes
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }

            } else {
                VStack(alignment: .leading, spacing: Space.s4) {
                    header; stateBox; passCard; walletCard; whatCheckingInDoes
                }
            }
        }
        .padding(.horizontal, Space.s4)
        .padding(.top, Space.s4)
        .task(id: context) {
            await load()
            while !Task.isCancelled && phase == .active {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                now = Date()
                if let snapshot, !loading, now.timeIntervalSince(snapshot.checked) >= 55 {
                    await load()
                }
            }
        }
        .onDisappear { generation = UUID(); snapshot = nil }
        .refreshable { await load() }
    }

    @MainActor
    private func load() async {
        let request = UUID()
        generation = request
        let scope = context
        snapshot = nil
        loading = true
        loadFailed = false
        defer { if generation == request { loading = false } }
        guard scope.active, scope.role?.uppercased() == "DRIVER",
              let driver = Int(scope.account ?? ""), driver > 0 else { return }
        let api = EusoTripAPI.shared
        do {
            let current: ArrivalTrip? = try await api.queryNoInput("drivers.getCurrentLoad")
            guard let trip = current, let id = Int(trip.id), id > 0, let stop = trip.stop,
                  scope.load == nil || scope.load == id else { return }
            guard generation == request, context == scope, !Task.isCancelled else { return }
            guard trip.stillCurrent(trip) else { loadFailed = true; return }
            struct Visit: Encodable { let loadId: Int; let stopIndex: Int }
            let record: ArrivalPassRecord = try await api.query("arrivalPass.getDriverPass",
                input: Visit(loadId: id, stopIndex: stop))
            guard generation == request, context == scope, !Task.isCancelled else { return }
            let latest: ArrivalTrip? = try await api.queryNoInput("drivers.getCurrentLoad")
            guard generation == request, context == scope, !Task.isCancelled else { return }
            guard trip.stillCurrent(latest), trip.matches(record, driver: driver),
                  let start = ArrivalPassFormat.date(record.validFrom),
                  let end = ArrivalPassFormat.date(record.validUntil), start < end else {
                loadFailed = true
                return
            }
            now = Date()
            snapshot = ArrivalSnapshot(context: scope, record: record, start: start, end: end, checked: Date())
        } catch {
            guard generation == request, context == scope, !Task.isCancelled else { return }
            loadFailed = true
        }
    }

    // MARK: header

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Arrival pass").font(.system(size: 30, weight: .heavy)).foregroundStyle(palette.textPrimary)
            if let p = pass {
                Text("\(p.loadNumber) · \(p.facilityName) · \(p.visitType), stop \(p.stopIndex) of \(p.stopTotal)")
                    .font(EType.mono(.caption)).foregroundStyle(palette.textSecondary)
            }
        }
    }

    // MARK: the pass's state, first

    @ViewBuilder
    private var stateBox: some View {
        if let p = pass {
            let tone: Color = {
                switch p.status {
                case .valid: return usable ? Brand.success : Brand.warning
                case .held: return Brand.warning
                case .used: return Brand.blue
                case .blocked, .revoked, .expired: return Brand.danger
                }
            }()
            let tag: String = {
                switch p.status {
                case .valid:
                    if !usable { return now < (snapshot?.start ?? now) ? "NOT YET VALID" : "PASS UNAVAILABLE" }
                    return "VALID UNTIL \(ArrivalPassFormat.clock(p.validUntil))"
                case .held: return "HELD"
                case .used: return "USED"
                case .blocked: return "BLOCKED"
                case .revoked: return "REVOKED"
                case .expired: return "EXPIRED"
                }
            }()
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    EusoSymbol(usable ? "checkmark.circle" : "exclamationmark.triangle", size: 13)
                        .foregroundStyle(tone)
                    Text(tag).font(EType.mono(.micro)).tracking(1.0).foregroundStyle(tone)
                }
                Text(usable ? "Show this pass at the gate." : (p.status == .valid ? "Check the time on the pass. Refresh the pass at the gate." : p.statusBanner))
                    .font(.system(size: 15, weight: .medium)).foregroundStyle(palette.textPrimary)
                if let decline = p.decline {
                    Text("\(decline.reasonLabel). \(decline.passEffectCopy)")
                        .font(.system(size: 14)).foregroundStyle(palette.textSecondary)
                }
                if let held = p.heldSummary {
                    Text(held).font(.system(size: 14)).foregroundStyle(palette.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.s4)
            .eusoCard()
        } else if loadFailed {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    EusoSymbol("exclamationmark.circle", size: 14).foregroundStyle(Brand.danger)
                    Text("Cannot load the arrival pass.").font(.system(size: 17, weight: .bold)).foregroundStyle(palette.textPrimary)
                }
                Button { Task { await load() } } label: {
                    Text("Try again").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .modifier(EusoOutlinedCTA(cornerRadius: 12))
                }.buttonStyle(.plain)
            }
            .padding(Space.s4)
            .eusoCard()
        } else if !loading {
            VStack(alignment: .leading, spacing: 6) {
                Text("No pass yet").font(.system(size: 17, weight: .bold)).foregroundStyle(palette.textPrimary)
                Text("Check your current trip for the next stop.")
                    .font(.system(size: 14)).foregroundStyle(palette.textSecondary)
            }
            .padding(Space.s4)
            .eusoCard()
        }
    }

    // MARK: the pass

    @ViewBuilder
    private var passCard: some View {
        if let p = pass {
            VStack(alignment: .leading, spacing: Space.s3) {
                HStack {
                    Text("ARRIVAL PASS").font(EType.mono(.micro)).tracking(1.0).foregroundStyle(Brand.blue)
                    Spacer()
                    Text(p.status == .valid && !usable ? "UNAVAILABLE" : p.status.rawValue.uppercased()).font(EType.mono(.micro)).tracking(1.0)
                        .foregroundStyle(usable ? Brand.success : Brand.warning)
                }
                HStack {
                    Text("EusoTrip").font(.system(size: 15, weight: .bold)).foregroundStyle(palette.textPrimary)
                    Spacer()
                    Text("PASS \(p.passNumber)").font(EType.mono(.micro)).foregroundStyle(palette.textSecondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(p.facilityName) · \(p.visitType)").font(.system(size: 19, weight: .heavy)).foregroundStyle(palette.textPrimary)
                    Text("Stop \(p.stopIndex) of \(p.stopTotal) · \(ArrivalPassFormat.day(p.validFrom)) · \(p.loadNumber)")
                        .font(.system(size: 13)).foregroundStyle(palette.textSecondary)
                }
                VStack(spacing: 6) {
                    if usable {
                        QRImageView(payload: p.qrPayload, size: 180, withBrandGlyph: false)
                            .padding(10)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .accessibilityLabel("Pass code \(p.passCode)")
                        Text(p.passCode).font(.system(size: 22, weight: .semibold, design: .monospaced)).foregroundStyle(palette.textPrimary)
                        Text("PASS CODE").font(EType.mono(.micro)).foregroundStyle(palette.textSecondary)
                    }
                    Text("Valid \(ArrivalPassFormat.day(p.validFrom)), \(ArrivalPassFormat.clock(p.validFrom)) to \(ArrivalPassFormat.clock(p.validUntil))")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.textPrimary)
                }
                .frame(maxWidth: .infinity)
                if let code = p.appointmentCode {
                    passRow("APPOINTMENT", "\(code) · \(ArrivalPassFormat.clock(p.appointmentWindowStart)) to \(ArrivalPassFormat.clock(p.appointmentWindowEnd))")
                }
                passRow("DRIVER", "\(p.driverName) · \(p.carrierName)")
                passRow("EQUIPMENT", [p.tractorNumber.map { "Tractor \($0)" }, p.trailerNumber.map { "Trailer \($0)" }]
                    .compactMap { $0 }.joined(separator: " · ").ifEmpty("Not on the assignment"))
                passRow("ISSUED", "\(ArrivalPassFormat.day(p.issuedAt)), \(ArrivalPassFormat.clock(p.issuedAt)) by \(p.issuedByFacility)")
            }
            .padding(Space.s4)
            .eusoCard(intensity: .feature)
        }
    }

    private func passRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(EType.mono(.micro)).tracking(1.0).foregroundStyle(palette.textSecondary)
                .frame(width: 96, alignment: .leading)
            Text(value).font(.system(size: 14, weight: .medium)).foregroundStyle(palette.textPrimary)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .overlay(alignment: .top) { Rectangle().fill(palette.textSecondary.opacity(0.15)).frame(height: 1) }
    }

    // MARK: Apple Wallet

    @ViewBuilder
    private var walletCard: some View {
        // Opening a URL cannot confirm that Wallet saved a pass.
        if usable, let p = pass, p.appleWallet.available, let raw = p.appleWallet.passUrl,
           let url = URL(string: raw), url.scheme == "https", let host = url.host,
           host == "eusotrip.com" || host.hasSuffix(".eusotrip.com") {
            Button {
                guard snapshot?.usable(at: Date()) == true else { return }
                openURL(url)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("APPLE WALLET").font(EType.mono(.micro)).tracking(1.0).foregroundStyle(Brand.blue)
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(p.appleWallet.addedAt == nil ? "Add to Apple Wallet" : "Open in Apple Wallet")
                                .font(.system(size: 16, weight: .semibold)).foregroundStyle(palette.textPrimary)
                            Text(p.appleWallet.addedAt.map { "ADDED \(ArrivalPassFormat.clock($0)) · SAME PASS AS THIS SCREEN" }
                                 ?? "THE SAME PASS AS ON THIS SCREEN")
                                .font(EType.mono(.micro)).tracking(0.6).foregroundStyle(palette.textSecondary)
                        }
                        Spacer()
                        EusoSymbol("chevron.right", size: 14).foregroundStyle(palette.textSecondary)
                    }
                }
                .padding(Space.s4)
                .eusoCard()
            }
            .buttonStyle(.plain)
            .disabled(p.appleWallet.passUrl == nil)
        }
    }

    private var whatCheckingInDoes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("WHAT CHECKING IN DOES").font(EType.mono(.micro)).tracking(1.0).foregroundStyle(Brand.blue)
            Text("Gate staff scan this pass to check you in.")
            Text("Checking in records your arrival and the appointment.")
            Text("Unloading at a bay and handing over the load are separate steps.")
        }
        .font(.system(size: 14))
        .foregroundStyle(palette.textPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.s4)
        .eusoCard()
    }
}

private extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}

#Preview("161 · Driver · Arrival pass") {
    ScrollView { DriverArrivalPassView(loadId: 1) }
        .environmentObject(EusoTripSession())
        .preferredColorScheme(.dark)
}

private struct EusoOutlinedCTA: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var cornerRadius: CGFloat = 12

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(shape.fill(scheme == .dark ? AnyShapeStyle(EusoControlFace.dark) : AnyShapeStyle(Color.white)))
            .overlay(shape.strokeBorder(LinearGradient.primary, lineWidth: 1.5))
            .clipShape(shape)
    }
}

private func EusoSymbol(_ name: String, size: CGFloat) -> some View {
    Image(systemName: name).font(.system(size: size))
}

struct DriverArrivalPassScreen: View {
    let theme: Theme.Palette
    var body: some View {
        Shell(theme: theme) {
            DriverArrivalPassView()
        } nav: {
            BottomNav(leading: driverNavLeading_161(),
                      trailing: driverNavTrailing_161(),
                      orbState: .idle)
        }
    }
}

private func driverNavLeading_161() -> [NavSlot] {
    [NavSlot(label: "Home",  systemImage: "house",  isCurrent: false),
     NavSlot(label: "Trips", systemImage: "truck.box",   isCurrent: true)]
}
private func driverNavTrailing_161() -> [NavSlot] {
    [NavSlot(label: "Loads", systemImage: "shippingbox.fill", isCurrent: false),
     NavSlot(label: "Me",    systemImage: "person",           isCurrent: false)]
}

private enum EusoControlFace {
    static let dark = LinearGradient(
        stops: [
            .init(color: Color(hex: 0x182040), location: 0),
            .init(color: Color(hex: 0x131628), location: 0.45),
            .init(color: Color(hex: 0x131628), location: 0.7),
            .init(color: Color(hex: 0x2A1838), location: 1)
        ],
        startPoint: .topLeading, endPoint: .bottomTrailing)
}
