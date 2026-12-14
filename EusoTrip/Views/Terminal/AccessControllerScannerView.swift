//
//  AccessControllerScannerView.swift
//  EusoTrip — Terminal · Access control · scan (access-controller side).
//
//  The flip side of the staff ACCESS CARD: an access controller (gate guard,
//  yard supervisor, temporary access-card scanner) scans a staff member's
//  access-card QR OR types the 6-digit code, and the screen VERIFIES it
//  against the real `staffAccessTokens` grant via the server
//  `terminals.verifyStaffAccess` proc (being built on top of that grant — the
//  same tokens the existing `POST /validate/:token` route already validates).
//
//  HONESTY DOCTRINE — the whole point of this surface:
//   • The server is the ONLY arbiter of validity. The client renders the
//     answer verbatim; it NEVER fabricates a green "valid".
//   • `StaffAccessVerification.valid` defaults to FALSE on any decode miss, so
//     a malformed response can never read as a pass.
//   • A network failure is shown as an explicit "couldn't verify" state, NOT
//     a deny and NOT a pass — the controller is told to retry, never lied to.
//   • Expired / revoked / unknown are surfaced as DENY with the server's
//     reason verbatim.
//
//  CAMERA: reuses VisionKit's DataScannerViewController (the same engine
//  VINScannerSheet uses) for the QR. Where the camera isn't available the
//  surface degrades to the honest 6-digit code-entry field — never a dead end.
//
//  Reached from 700_TerminalHome ("Access control · scan") and 703_TerminalMe
//  (Operations → "Access control · scan"). Registered in ContentView as
//  "TerminalAccessScan" (role: .terminal).
//
//  Powered by ESANG AI™.
//

import SwiftUI
import VisionKit
import AVFoundation

// MARK: - Verification outcome (honest tri-state + in-flight + retry seam)

private enum AccessVerifyState: Equatable {
    case idle
    case verifying
    case valid(EusoTripAPI.StaffAccessVerification)
    case denied(EusoTripAPI.StaffAccessVerification)
    /// Network / server failure — NOT a deny. The controller is told to retry.
    case failed(String)
}

struct AccessControllerScannerView: View {
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    @State private var state: AccessVerifyState = .idle
    @State private var manualCode: String = ""
    /// Guards against the camera firing the same payload repeatedly.
    @State private var lastScanned: String? = nil

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: Space.s4) {
                header
                scannerCard
                manualEntryCard
                resultCard
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack {
                Text("✦ TERMINAL · ACCESS CONTROL")
                    .font(.system(size: 9, weight: .heavy)).tracking(1.0)
                    .foregroundStyle(LinearGradient.diagonal)
                Spacer(minLength: Space.s2)
            }
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 18, weight: .heavy))
                    .foregroundStyle(LinearGradient.diagonal)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(LinearGradient.diagonal.opacity(0.12)))
                    .overlay(Circle().strokeBorder(LinearGradient.diagonal.opacity(0.4), lineWidth: 1))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Verify staff access")
                        .font(.system(size: 24, weight: .heavy))
                        .foregroundStyle(LinearGradient.diagonal)
                        .lineLimit(2).minimumScaleFactor(0.7)
                    Text("Scan an access card QR or enter the 6-digit code")
                        .font(EType.mono(.micro)).tracking(0.3)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.top, 4)
    }

    // MARK: - Scanner card (camera)

    @ViewBuilder
    private var scannerCard: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            sectionLabel(icon: "camera.viewfinder", title: "SCAN QR")
            if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                AccessQRScannerHostView { payload in
                    // Debounce repeated emissions of the same payload.
                    guard payload != lastScanned else { return }
                    lastScanned = payload
                    Task { await verify(token: payload, code: nil) }
                }
                .frame(height: 280)
                .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                        .strokeBorder(palette.borderFaint)
                )
                .overlay(scanReticle)
            } else {
                // Honest "scanner coming" note for devices without the camera
                // scanner — the controller still has the code-entry path below.
                cameraUnavailableNote
            }
        }
    }

    private var scanReticle: some View {
        VStack {
            Spacer()
            Text("Aim at the staff access-card QR")
                .font(EType.caption).foregroundStyle(.white.opacity(0.9))
                .padding(.vertical, 10).frame(maxWidth: .infinity)
                .background(Color.black.opacity(0.5))
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
        .allowsHitTesting(false)
    }

    private var cameraUnavailableNote: some View {
        HStack(alignment: .top, spacing: Space.s3) {
            Image(systemName: "camera.metering.unknown")
                .font(.system(size: 16, weight: .heavy))
                .foregroundStyle(palette.textTertiary)
            VStack(alignment: .leading, spacing: 3) {
                Text("Camera scanning isn't available on this device")
                    .font(EType.bodyStrong).foregroundStyle(palette.textPrimary)
                Text("Enter the staff member's 6-digit access code below — it verifies the same grant.")
                    .font(EType.caption).foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.bgCardSoft)
        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(palette.borderSoft))
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    // MARK: - Manual code entry

    private var manualEntryCard: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            sectionLabel(icon: "number", title: "OR ENTER 6-DIGIT CODE")
            HStack(spacing: 8) {
                TextField("000000", text: $manualCode)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .font(.system(size: 22, weight: .heavy, design: .monospaced))
                    .tracking(6)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(palette.bgCardSoft)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.borderSoft))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .onChange(of: manualCode) { _, newValue in
                        // Numeric-only, capped at 6.
                        let digits = String(newValue.filter(\.isNumber).prefix(6))
                        if digits != newValue { manualCode = digits }
                    }
                Button {
                    Task { await verify(token: nil, code: manualCode) }
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 30, weight: .heavy))
                        .foregroundStyle(isCodeComplete ? AnyShapeStyle(LinearGradient.diagonal)
                                                         : AnyShapeStyle(palette.textTertiary))
                }
                .buttonStyle(.plain)
                .disabled(!isCodeComplete || state == .verifying)
            }
        }
    }

    private var isCodeComplete: Bool { manualCode.filter(\.isNumber).count == 6 }

    // MARK: - Result (honest tri-state)

    @ViewBuilder
    private var resultCard: some View {
        switch state {
        case .idle:
            EmptyView()
        case .verifying:
            HStack(spacing: 10) {
                ProgressView().tint(palette.textPrimary)
                Text("Verifying with the terminal…")
                    .font(EType.bodyStrong).foregroundStyle(palette.textPrimary)
                Spacer()
            }
            .padding(Space.s3)
            .background(palette.bgCard)
            .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(palette.borderFaint))
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        case .valid(let v):
            verdictCard(
                color: Brand.success, icon: "checkmark.seal.fill", title: "ACCESS GRANTED",
                v: v, fallbackReason: "Valid temporary access.")
        case .denied(let v):
            verdictCard(
                color: Brand.danger, icon: "xmark.seal.fill", title: "ACCESS DENIED",
                v: v, fallbackReason: "This access card is expired, revoked, or not recognized.")
        case .failed(let msg):
            // NOT a deny — an honest "couldn't verify" with retry.
            HStack(alignment: .top, spacing: Space.s3) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(Brand.warning)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Couldn't verify").font(EType.bodyStrong).foregroundStyle(palette.textPrimary)
                    Text(msg).font(EType.caption).foregroundStyle(palette.textSecondary).lineLimit(3)
                    Text("This is a connection problem, not a denial. Try again.")
                        .font(EType.caption).foregroundStyle(palette.textTertiary)
                }
                Spacer(minLength: 0)
                Button("Reset") { resetScan() }
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(palette.textPrimary)
            }
            .padding(Space.s3)
            .background(palette.bgCard)
            .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(Brand.warning.opacity(0.5), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
    }

    private func verdictCard(color: Color, icon: String, title: String,
                             v: EusoTripAPI.StaffAccessVerification,
                             fallbackReason: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 18, weight: .heavy)).foregroundStyle(color)
                Text(title).font(.system(size: 14, weight: .heavy)).tracking(0.8).foregroundStyle(color)
                Spacer()
            }
            VStack(alignment: .leading, spacing: 6) {
                if let n = v.staffName, !n.isEmpty { kv("STAFF", n) }
                if let r = v.role, !r.isEmpty { kv("ROLE", r) }
                if let e = v.expiresAt, !e.isEmpty { kv("EXPIRES", e) }
                kv("RESULT", v.reason?.isEmpty == false ? v.reason! : fallbackReason)
            }
            Button { resetScan() } label: {
                Text("Scan another")
                    .font(.system(size: 13, weight: .heavy))
                    .frame(maxWidth: .infinity).padding(.vertical, 11)
                    .foregroundStyle(.white)
                    .background(LinearGradient.diagonal)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(Space.s3)
        .background(palette.bgCard)
        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(color.opacity(0.55), lineWidth: 1.5))
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private func kv(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k).font(.system(size: 9, weight: .heavy)).tracking(0.7)
                .foregroundStyle(palette.textTertiary)
                .frame(width: 84, alignment: .leading)
            Text(v).font(EType.bodyStrong).foregroundStyle(palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func sectionLabel(icon: String, title: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundStyle(LinearGradient.diagonal)
            Text(title).font(.system(size: 9, weight: .heavy)).tracking(0.8).foregroundStyle(palette.textPrimary)
            Spacer()
        }
    }

    // MARK: - Behavior

    private func resetScan() {
        state = .idle
        manualCode = ""
        lastScanned = nil
    }

    @MainActor
    private func verify(token: String?, code: String?) async {
        state = .verifying
        do {
            let result = try await EusoTripAPI.shared.verifyStaffAccess(token: token, code: code)
            // The server is the sole arbiter — render its answer verbatim.
            state = result.valid ? .valid(result) : .denied(result)
        } catch {
            let msg = (error as? EusoTripAPIError)?.errorDescription ?? error.localizedDescription
            state = .failed(msg)
        }
    }
}

// MARK: - Registered host (ScreenRegistry, role:.terminal)
//
// Wraps the scanner in the canonical `Shell` with the Terminal bottom bar so it
// slots into the registry like 700/701/702/703. Reached by id
// "TerminalAccessScan" via `.eusoTerminalNavSwap` — a horizontal push (it's not
// a tabRoot), with the back chrome supplied by `TerminalSurface`.

struct TerminalAccessScanScreen: View {
    var arrival = false
    let theme: Theme.Palette
    var body: some View {
        Shell(theme: theme) {
            if arrival { TerminalArrivalGateView() } else { AccessControllerScannerView() }
        } nav: {
            BottomNav(
                leading: [
                    NavSlot(label: "Home",      systemImage: "house.fill",       isCurrent: false),
                    NavSlot(label: "Movements", systemImage: "shippingbox.fill",  isCurrent: false),
                ],
                trailing: [
                    NavSlot(label: "Yard", systemImage: "map",    isCurrent: false),
                    NavSlot(label: "Me",   systemImage: "person", isCurrent: false),
                ],
                orbState: .idle
            )
        }
    }
}

// MARK: - DataScannerViewController wrapper (QR only)
//
// Mirrors VINScannerSheet's DataScannerHostView, narrowed to QR symbology for
// the access card. Fires the FIRST QR payload it sees, then stops scanning so a
// single card isn't verified repeatedly.

private struct AccessQRScannerHostView: UIViewControllerRepresentable {
    let onPayload: (String) -> Void

    func makeUIViewController(context: Context) -> UIViewController {
        guard DataScannerViewController.isSupported,
              DataScannerViewController.isAvailable else {
            return UIViewController()
        }
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isPinchToZoomEnabled: true,
            isGuidanceEnabled: true,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        DispatchQueue.main.async { try? scanner.startScanning() }
        return scanner
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    func makeCoordinator() -> Coord { Coord(onPayload: onPayload) }

    final class Coord: NSObject, DataScannerViewControllerDelegate {
        let onPayload: (String) -> Void
        private var fired = false
        init(onPayload: @escaping (String) -> Void) { self.onPayload = onPayload }

        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            handle(item, scanner: dataScanner)
        }
        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems where handle(item, scanner: dataScanner) { return }
        }

        @discardableResult
        private func handle(_ item: RecognizedItem, scanner: DataScannerViewController) -> Bool {
            guard !fired else { return false }
            if case .barcode(let b) = item, let payload = b.payloadStringValue, !payload.isEmpty {
                fired = true
                scanner.stopScanning()
                onPayload(payload)
                return true
            }
            return false
        }
    }
}

// MARK: - Previews

#Preview("Access Controller Scanner · Dark") {
    AccessControllerScannerView()
        .environment(\.palette, Theme.dark)
        .preferredColorScheme(.dark)
}

#Preview("Access Controller Scanner · Light") {
    AccessControllerScannerView()
        .environment(\.palette, Theme.light)
        .preferredColorScheme(.light)
}

enum StopRequirementKey: String, Codable, Sendable {
    case appointment, carrierPreclearance = "carrier_preclearance", bol, runTicket = "run_ticket", scaleWeight = "scale_weight"
}

enum StopRequirementStatus: String, Codable, Sendable {
    case onTime = "ON_TIME", cleared = "CLEARED", accepted = "ACCEPTED", recorded = "RECORDED"
    case notRequired = "NOT_REQUIRED", notMet = "NOT_MET", ended = "ENDED"
}

enum GateEffectKind: String, Codable, Sendable { case carrierNotice = "carrier_notice", shipperNotice = "shipper_notice", laneBarrier = "lane_barrier" }

enum GateEffectStatus: String, Codable, Sendable {
    case recorded, delivered, accepted, pending, failed, opened
    case noAnswer = "no_answer"
}

struct StopPolicyRequirement: Codable, Sendable, Equatable, Identifiable {
    struct Provenance: Codable, Sendable, Equatable {
        let authority: String
        let version: String?
        let observedAt: String?
    }
    var id: String { key.rawValue }
    let key: StopRequirementKey
    let label: String
    let status: StopRequirementStatus
    let statusDetail: String
    let blocking: Bool
    let provenance: Provenance
}

struct GateEffectItem: Codable, Sendable, Equatable, Identifiable {
    var id: String { kind.rawValue }
    let kind: GateEffectKind
    let label: String
    let status: GateEffectStatus
    let updatedAt: String
    let detail: String
    let retryable: Bool
}

struct ClearToUnloadRecord: Codable, Sendable, Equatable {
    let passId: String
    let receiptId: String
    let bayId: String
    let bayName: String
    let clearedAt: String
    let clearedByName: String
    let custodyUnchanged: Bool
    let custodyNote: String
    let idempotentReplay: Bool
}

struct GateChangedTogether: Codable, Sendable, Equatable {
    struct PassChange: Codable, Sendable, Equatable { let passNumber: Int; let status: String; let detail: String }
    struct ArrivalChange: Codable, Sendable, Equatable { let status: String; let recordedAt: String }
    struct AppointmentChange: Codable, Sendable, Equatable { let appointmentCode: String?; let version: Int; let status: String }
    struct LoadChange: Codable, Sendable, Equatable { let loadNumber: String; let version: Int; let assignmentVersion: Int; let status: String }
    let pass: PassChange
    let arrival: ArrivalChange
    let appointment: AppointmentChange
    let load: LoadChange
}

struct GateCheckinReceipt: Codable, Sendable, Equatable, Identifiable {
    var id: String { receiptId }
    let contractVersion: String
    let receiptId: String
    let passId: String
    let requestKey: String
    let recordedAt: String
    let sentFirstAt: String?
    let retriedAt: String?
    let recordedByName: String
    let recordedByRole: String
    let `where`: String
    let idempotentReplay: Bool
    let summary: String
    let changedTogether: GateChangedTogether
    let effects: [GateEffectItem]
    let clearToUnload: ClearToUnloadRecord?
    let custodyUnchanged: Bool
}

struct GateInspectResult: Codable, Sendable, Equatable {
    struct PolicySummary: Codable, Sendable, Equatable {
        let facilityName: String
        let policyVersion: Int
        let loadedAt: String
        let metCount: Int
        let totalRequiredCount: Int
    }
    let contractVersion: String
    let pass: ArrivalPassRecord
    let verificationMessage: String
    let canCheckIn: Bool
    let checkInBlockedReason: String?
    let policy: PolicySummary
    let requirements: [StopPolicyRequirement]
    let existingReceipt: GateCheckinReceipt?
    let latestDecline: GateDeclineRecord?
}

struct CheckinOutcomeResult: Codable, Sendable, Equatable {
    let contractVersion: String
    let passId: String
    let requestKey: String?
    let outcome: String
    let passStatus: ArrivalPassStatus
    let receipt: GateCheckinReceipt?
    let decline: GateDeclineRecord?
    let checkedAt: String
    let readOnly: Bool
}

private extension EusoTripAPI {
    var arrivalPass: ArrivalPassAPI { ArrivalPassAPI(api: self) }
}
private struct ArrivalPassAPI {
    unowned let api: EusoTripAPI
    func inspect(passCode: String? = nil, qrPayload: String? = nil, laneLabel: String) async throws -> GateInspectResult {
        struct In: Encodable { let passCode: String?; let qrPayload: String?; let laneLabel: String }
        return try await api.query("arrivalPass.inspectPass", input: In(passCode: passCode, qrPayload: qrPayload, laneLabel: laneLabel))
    }
    func checkIn(passId: String, requestKey: String, laneLabel: String, clientSentAt: String) async throws -> GateCheckinReceipt {
        struct In: Encodable { let passId: String; let requestKey: String; let laneLabel: String; let clientSentAt: String }
        return try await api.mutation("arrivalPass.checkIn", input: In(passId: passId, requestKey: requestKey, laneLabel: laneLabel, clientSentAt: clientSentAt))
    }
    func outcome(passId: String, requestKey: String?) async throws -> CheckinOutcomeResult {
        struct In: Encodable { let passId: String; let requestKey: String? }
        return try await api.query("arrivalPass.getCheckinOutcome", input: In(passId: passId, requestKey: requestKey))
    }
    func retryEffect(receiptId: String, kind: GateEffectKind, requestKey: String) async throws -> GateCheckinReceipt {
        struct In: Encodable { let receiptId: String; let effectKind: String; let requestKey: String }
        return try await api.mutation("arrivalPass.retryEffect", input: In(receiptId: receiptId, effectKind: kind.rawValue, requestKey: requestKey))
    }
    func decline(passId: String, reason: GateDeclineReasonCode, whatYouSaw: String?, laneLabel: String, requestKey: String) async throws -> GateDeclineRecord {
        struct In: Encodable { let passId: String; let reasonCode: String; let whatYouSaw: String?; let laneLabel: String; let requestKey: String }
        return try await api.mutation("arrivalPass.declineAdmission", input: In(passId: passId, reasonCode: reason.rawValue, whatYouSaw: whatYouSaw, laneLabel: laneLabel, requestKey: requestKey))
    }
    func clearToUnload(passId: String, receiptId: String, bayId: String, bayName: String, requestKey: String) async throws -> ClearToUnloadRecord {
        struct In: Encodable { let passId: String; let receiptId: String; let bayId: String; let bayName: String; let requestKey: String }
        return try await api.mutation("arrivalPass.clearToUnload", input: In(passId: passId, receiptId: receiptId, bayId: bayId, bayName: bayName, requestKey: requestKey))
    }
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

// MARK: - W1CI01 / W1MT03 · Gate (CI_v_*, CI_D_gate_*, M304 CI_regular_gate*)
//
// Scan the driver's pass or enter its code; the pass, the stop's requirements
// and where each comes from; Check in (one use, one receipt) or Decline
// admission; a check-in with no answer stays "sent · not confirmed" until
// Check the outcome reads it or the same check-in is sent again; Clear to
// unload is a separate step and does not change custody.
// Contract: ARRIVAL-PASS-GATE-v1 (patch h, PR #192).


private struct GateOperator: Hashable {
    let account: String
    let company: String
    let role: String
    init?(_ user: AuthUser?) {
        guard let user, !user.id.isEmpty else { return nil }
        account = user.id
        company = user.companyId ?? ""
        role = user.role.uppercased()
        guard ["TERMINAL_MANAGER", "ADMIN", "SUPER_ADMIN"].contains(role),
              role != "TERMINAL_MANAGER" || !company.isEmpty else { return nil }
    }
}

private struct GateAttempt: Codable, Equatable {
    let key: String
    let sent: Date
    let lane: String

    static func storage(_ actor: GateOperator, _ pass: ArrivalPassRecord) -> String {
        let parts = [actor.account, actor.company, actor.role, String(pass.facilityId ?? 0),
                     String(pass.loadId), String(pass.stopIndex), pass.passId]
        return "euso.gate.visit.v2." + parts.map { Data($0.utf8).base64EncodedString() }.joined(separator: ".")
    }

    static func read(_ name: String) -> Self? {
        guard let data = UserDefaults.standard.data(forKey: name) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func save(_ name: String) throws {
        UserDefaults.standard.set(try JSONEncoder().encode(self), forKey: name)
    }

    func clear(_ name: String) {
        guard Self.read(name)?.key == key else { return }
        UserDefaults.standard.removeObject(forKey: name)
    }

    func matches(_ receipt: GateCheckinReceipt, pass: ArrivalPassRecord) -> Bool {
        receipt.contractVersion == "ARRIVAL-PASS-GATE-v1" && receipt.passId == pass.passId &&
        receipt.requestKey == key && receipt.where == lane && !receipt.receiptId.isEmpty &&
        receipt.changedTogether.pass.passNumber == pass.passNumber &&
        receipt.changedTogether.arrival.status == "recorded"
    }
}

struct TerminalArrivalGateView: View {
    @EnvironmentObject private var session: EusoTripSession
    var body: some View {
        if let actor = GateOperator(session.user) {
            GateVisit(actor: actor).id(actor)
        } else {
            Text("Sign in with a gate account.")
        }
    }
}

private struct GateVisit: View {
    let actor: GateOperator
    @EnvironmentObject private var session: EusoTripSession
    private var current: Bool { GateOperator(session.user) == actor }

    @Environment(\.palette) private var palette
    @Environment(\.horizontalSizeClass) private var sizeClass

    var laneLabel: String = "Gate, lane 1"

    @State private var code = ""
    @State private var scanGeneration = 0
    @State private var inspecting = false
    @State private var inspectError: String?
    @State private var result: GateInspectResult?
    @State private var receipt: GateCheckinReceipt?
    @State private var decline: GateDeclineRecord?
    @State private var unconfirmedSentAt: Date?
    @State private var sending = false
    @State private var actionError: String?
    @State private var showConfirmation = false
    @State private var showDecline = false
    @State private var declineReason: GateDeclineReasonCode = .outsideAppointmentWindow
    @State private var whatYouSaw = ""
    @State private var showBay = false
    private struct Bay: Decodable, Identifiable, Equatable {
        var id: String { bayId }
        let bayId: String
        let bayName: String
        let available: Bool
    }
    @State private var choices: [Bay] = []
    @State private var selectedBay: Bay?
    @State private var bayError: String?
    @State private var bayRequest = UUID()
    @State private var readingBays = false
    @State private var clearRecord: ClearToUnloadRecord?

    var body: some View {
        Group {
            if sizeClass == .regular {
                HStack(alignment: .top, spacing: 44) {
                    VStack(alignment: .leading, spacing: Space.s4) { header; if result == nil { scanCard }; visitCard }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: Space.s4) { trailingLeaf }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }

            } else {
                VStack(alignment: .leading, spacing: Space.s4) {
                    header
                    if result == nil { scanCard }
                    trailingLeaf
                    visitCard
                }
            }
        }
        .padding(.horizontal, Space.s4)
        .padding(.top, Space.s4)
        .disabled(sending || inspecting)
        .sheet(isPresented: $showConfirmation) {
            if let visit = result, visit.canCheckIn {
                confirmation(visit.pass)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showDecline) { declineSheet.presentationDetents([.medium, .large]) }
        .sheet(isPresented: $showBay) { baySheet.presentationDetents([.medium, .large]).interactiveDismissDisabled(sending) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Gate").font(.system(size: 30, weight: .heavy)).foregroundStyle(palette.textPrimary)
            Text("\((result?.pass.facilityName ?? "This facility").uppercased()) · \(laneLabel.uppercased())")
                .font(EType.mono(.micro)).tracking(0.8).foregroundStyle(palette.textSecondary)
        }
    }

    // MARK: scan

    private var scanCard: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            HStack {
                Text("SCAN").font(EType.mono(.micro)).tracking(1.0).foregroundStyle(Brand.blue)
                Spacer()
                Text(inspecting ? "LOOKING UP" : "READY").font(EType.mono(.micro)).tracking(0.8)
                    .foregroundStyle(inspecting ? Brand.blue : Brand.success)
            }
            if result == nil && DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                AccessQRScannerHostView { payload in
                    Task { await inspect(qr: payload, code: nil) }
                }
                .id(scanGeneration)
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            } else {
                Text("Enter the code on the pass.").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                    .foregroundStyle(.white)
            }
            HStack(spacing: 10) {
                TextField("6 letters and digits", text: $code)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.system(size: 17, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 12).frame(minHeight: 48)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(palette.textSecondary.opacity(0.35), lineWidth: 1))
                Button {
                    Task { await inspect(qr: nil, code: code.replacingOccurrences(of: " ", with: "")) }
                } label: {
                    Text("Enter a pass code").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.primary)
                        .padding(.horizontal, 14).frame(minHeight: 48)
                        .modifier(EusoOutlinedCTA(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .disabled(code.trimmingCharacters(in: .whitespaces).count < 4 || inspecting)
            }
            if let inspectError {
                Text(inspectError).font(.system(size: 14)).foregroundStyle(Brand.danger)
            }
        }
        .padding(Space.s4)
        .eusoCard()
    }

    @MainActor
    private func inspect(qr: String?, code: String?) async {
        guard current, !inspecting, !sending, result == nil else { return }
        inspecting = true
        inspectError = nil
        defer { inspecting = false }
        do {
            let r = try await EusoTripAPI.shared.arrivalPass.inspect(passCode: code, qrPayload: qr, laneLabel: laneLabel)
            guard current, r.contractVersion == "ARRIVAL-PASS-GATE-v1", (r.pass.facilityId ?? 0) > 0,
                  r.existingReceipt == nil || r.existingReceipt?.passId == r.pass.passId else {
                inspectError = "Check the pass and scan it again."
                return
            }
            result = r
            receipt = r.existingReceipt
            decline = r.latestDecline
            clearRecord = r.existingReceipt?.clearToUnload
            let name = GateAttempt.storage(actor, r.pass)
            if let attempt = GateAttempt.read(name) {
                if let saved = r.existingReceipt, attempt.matches(saved, pass: r.pass) {
                    attempt.clear(name)
                } else if r.existingReceipt == nil {
                    unconfirmedSentAt = attempt.sent
                }
            }
            actionError = nil
        } catch {
            inspectError = EusoTripAPIError.bidActionMessage(for: error, noun: "pass")
        }
    }

    // MARK: the visit (leading leaf, under the scan)

    @ViewBuilder
    private var visitCard: some View {
        if let p = result?.pass {
            VStack(alignment: .leading, spacing: 0) {
                Text("VISIT").font(EType.mono(.micro)).tracking(1.0).foregroundStyle(Brand.blue).padding(.bottom, 6)
                row("MOVEMENT", "Truck load \(p.loadNumber)")
                row("STOP", "\(p.facilityName) · \(p.visitType.capitalized) · Stop \(p.stopIndex) of \(p.stopTotal)")
                row("CARRIER", p.carrierName)
                row("DRIVER", p.driverName)
                row("EQUIPMENT", [p.tractorNumber.map { "Tractor \($0)" }, p.trailerNumber.map { "Trailer \($0)" }].compactMap { $0 }.joined(separator: " · "))
            }
            .padding(Space.s4)
            .eusoCard()
        }
    }

    private func row(_ label: String, _ value: String, tone: Color? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(EType.mono(.micro)).tracking(0.8).foregroundStyle(palette.textSecondary)
                .frame(width: 104, alignment: .leading)
            Text(value.isEmpty ? "Not on file" : value).font(.system(size: 14, weight: .medium))
                .foregroundStyle(tone ?? palette.textPrimary)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }

    // MARK: trailing leaf: the pass at this lane

    @ViewBuilder
    private var trailingLeaf: some View {
        if let receipt {
            receiptView(receipt)
        } else if let sent = unconfirmedSentAt, let r = result {
            unconfirmedView(r, sent: sent)
            Button("Scan another pass") { scanNext() }
                .frame(maxWidth: .infinity, minHeight: 48)
        } else if let r = result {
            passAtLane(r)
            Button("Scan another pass") { scanNext() }
                .frame(maxWidth: .infinity, minHeight: 48)
        } else {
            Text("Scan a pass or enter its code.")
                .font(.system(size: 15)).foregroundStyle(palette.textSecondary)
                .padding(Space.s4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .eusoCard()
        }
    }

    private func passAtLane(_ r: GateInspectResult) -> some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            VStack(alignment: .leading, spacing: 4) {
                Text("PASS \(r.pass.passNumber) · \(r.pass.status.rawValue.uppercased())")
                    .font(EType.mono(.micro)).tracking(1.0)
                    .foregroundStyle(r.pass.status == .valid ? Brand.success : Brand.warning)
                Text(r.verificationMessage).font(.system(size: 15, weight: .medium)).foregroundStyle(palette.textPrimary)
            }
            .padding(Space.s4).frame(maxWidth: .infinity, alignment: .leading).eusoCard()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("REQUIREMENTS").font(EType.mono(.micro)).tracking(1.0).foregroundStyle(Brand.blue)
                    Spacer()
                    let unmet = r.policy.totalRequiredCount - r.policy.metCount
                    Text(unmet == 0 ? "\(r.policy.metCount) MET" : "\(unmet) NOT MET")
                        .font(EType.mono(.micro)).tracking(0.8).foregroundStyle(unmet == 0 ? Brand.success : Brand.danger)
                }
                Text("\(r.policy.facilityName) stop policy, version \(r.policy.policyVersion) · loaded \(ArrivalPassFormat.clock(r.policy.loadedAt))")
                    .font(.system(size: 12)).foregroundStyle(palette.textSecondary)
                ForEach(r.requirements) { q in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(q.label).font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.textPrimary)
                            Text("\(q.provenance.authority)\(q.provenance.version.map { " · version \($0)" } ?? "")\(q.provenance.observedAt.map { " · \(ArrivalPassFormat.clock($0))" } ?? "")")
                                .font(.system(size: 11)).foregroundStyle(palette.textSecondary)
                        }
                        Spacer()
                        Text(q.statusDetail.isEmpty ? q.status.rawValue.replacingOccurrences(of: "_", with: " ") : q.statusDetail.uppercased())
                            .font(EType.mono(.micro)).tracking(0.6)
                            .foregroundStyle(Self.tone(q.status))
                    }
                    .padding(.vertical, 4)
                }
            }
            .padding(Space.s4).eusoCard()

            if let d = decline {
                declineView(d)
            } else {
                Button { showConfirmation = true } label: {
                    Text(sending ? "Checking in" : "Check in").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .modifier(EusoOutlinedCTA(cornerRadius: 14))
                        .opacity(r.canCheckIn ? 1 : 0.45)
                }
                .buttonStyle(.plain)
                .disabled(!r.canCheckIn || sending)
                Button { showDecline = true } label: {
                    Text("Decline admission").font(.system(size: 16, weight: .semibold)).foregroundStyle(palette.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(palette.textSecondary.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(.plain)
                if let why = r.checkInBlockedReason {
                    Text(why).font(.system(size: 14)).foregroundStyle(palette.textSecondary)
                }
            }
            if let actionError {
                Text(actionError).font(.system(size: 14)).foregroundStyle(Brand.danger)
            }
        }
    }

    // CI_v_confirm. Show the saved visit and distinguish arrival from custody.
    private func confirmation(_ pass: ArrivalPassRecord) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s3) {
                Text("\(pass.facilityName) · \(laneLabel)".uppercased())
                    .font(EType.mono(.micro)).foregroundStyle(palette.textSecondary)
                Text("Check in \(pass.loadNumber)?")
                    .font(.system(size: 22, weight: .heavy)).foregroundStyle(palette.textPrimary)
                VStack(alignment: .leading, spacing: 0) {
                    row("DRIVER", "\(pass.driverName) · \(pass.carrierName)")
                    Divider()
                    row("EQUIPMENT", [pass.tractorNumber.map { "Tractor \($0)" },
                                      pass.trailerNumber.map { "Trailer \($0)" }].compactMap { $0 }.joined(separator: " · "))
                    Divider()
                    row("STOP", "\(pass.facilityName) · \(pass.visitType.capitalized) · \(pass.stopIndex) of \(pass.stopTotal)")
                    Divider()
                    row("PASS", "\(pass.passNumber) · Valid until \(ArrivalPassFormat.clock(pass.validUntil))")
                }
                Text("CHECK-IN RECORD").font(EType.mono(.micro)).foregroundStyle(palette.textSecondary)
                Label("Use pass \(pass.passNumber) once.", systemImage: "checkmark")
                Label("Record arrival for \(pass.loadNumber).", systemImage: "checkmark")
                if let appointment = pass.appointmentCode {
                    Label("Check in for appointment \(appointment).", systemImage: "checkmark")
                }
                Text("SEPARATE ACTIONS").font(EType.mono(.micro)).foregroundStyle(palette.textSecondary)
                Text("Check-in does not assign a bay, transfer custody or confirm that the barrier opened.")
                Button {
                    showConfirmation = false
                    Task { await checkIn(pass, replaySent: nil) }
                } label: {
                    Text("Check in").font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 52).modifier(EusoOutlinedCTA(cornerRadius: 14))
                }
                Button("Cancel") { showConfirmation = false }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(palette.textSecondary.opacity(0.35)))
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.textPrimary)
            .padding(Space.s4)
        }
    }

    private static func tone(_ s: StopRequirementStatus) -> Color {
        switch s {
        case .notMet, .ended: return Brand.danger
        case .notRequired: return .secondary
        default: return Brand.success
        }
    }

    // MARK: check in

    @MainActor
    private func checkIn(_ pass: ArrivalPassRecord, replaySent: Date?) async {
        guard current, !sending, result?.pass.passId == pass.passId, receipt == nil else { return }
        let name = GateAttempt.storage(actor, pass)
        let prior = GateAttempt.read(name)
        if replaySent != nil && prior == nil {
            actionError = "Scan the pass again to check the visit."
            return
        }
        if prior == nil && UserDefaults.standard.object(forKey: name) != nil {
            actionError = "Check the visit history before you continue."
            return
        }
        let attempt = prior ?? GateAttempt(key: UUID().uuidString.lowercased(), sent: Date(), lane: laneLabel)
        sending = true
        actionError = nil
        defer { sending = false }
        do {
            try attempt.save(name)
            guard GateAttempt.read(name)?.key == attempt.key else {
                actionError = "Check-in did not start. Check device storage."
                return
            }
            let r = try await EusoTripAPI.shared.arrivalPass.checkIn(
                passId: pass.passId, requestKey: attempt.key, laneLabel: attempt.lane,
                clientSentAt: ISO8601DateFormatter().string(from: attempt.sent))
            guard current, result?.pass.passId == pass.passId else { return }
            guard attempt.matches(r, pass: pass) else {
                unconfirmedSentAt = attempt.sent
                actionError = "The receipt does not match. Check the visit history."
                return
            }
            attempt.clear(name)
            receipt = r
            clearRecord = r.clearToUnload
            unconfirmedSentAt = nil
        } catch {
            guard current else { return }
            unconfirmedSentAt = attempt.sent
            actionError = "Check-in is unconfirmed. Check the status before you try again."
        }
    }

    private func unconfirmedView(_ r: GateInspectResult, sent: Date) -> some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    EusoSymbol("exclamationmark.triangle", size: 13).foregroundStyle(Brand.warning)
                    Text("CHECK-IN SENT · NOT CONFIRMED").font(EType.mono(.micro)).tracking(0.8).foregroundStyle(Brand.warning)
                }
                Text("Sent at \(Self.clock(sent)). Check-in not confirmed. Check status before trying again.")
                    .font(.system(size: 15)).foregroundStyle(palette.textPrimary)
            }
            .padding(Space.s4).frame(maxWidth: .infinity, alignment: .leading).eusoCard()
            Button { Task { await checkOutcome(r.pass) } } label: {
                Text("Check the outcome").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.primary)
                    .frame(maxWidth: .infinity, minHeight: 52).modifier(EusoOutlinedCTA(cornerRadius: 14))
            }.buttonStyle(.plain).disabled(sending)
            Button { Task { await checkIn(r.pass, replaySent: sent) } } label: {
                Text("Send the same check-in again").font(.system(size: 16, weight: .semibold)).foregroundStyle(palette.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.textSecondary.opacity(0.35), lineWidth: 1))
            }.buttonStyle(.plain).disabled(sending)
            Text("Check status to confirm the check-in. Sending again will not create a duplicate.")
                .font(.system(size: 14)).foregroundStyle(Brand.blue)
            Text("Check the status of pass \(r.pass.passNumber) before you admit the driver.")
                .font(.system(size: 14)).foregroundStyle(Brand.warning)
            if let actionError { Text(actionError).font(.system(size: 14)).foregroundStyle(Brand.danger) }
        }
    }

    @MainActor
    private func checkOutcome(_ pass: ArrivalPassRecord) async {
        let name = GateAttempt.storage(actor, pass)
        guard current, !sending, result?.pass.passId == pass.passId,
              let attempt = GateAttempt.read(name) else { return }
        sending = true
        defer { sending = false }
        do {
            let o = try await EusoTripAPI.shared.arrivalPass.outcome(passId: pass.passId, requestKey: attempt.key)
            guard current, result?.pass.passId == pass.passId else { return }
            guard o.readOnly, o.contractVersion == "ARRIVAL-PASS-GATE-v1",
                  o.passId == pass.passId, o.requestKey == attempt.key else {
                actionError = "The result does not match. Check the visit history."
                return
            }
            if o.outcome == "recorded", let r = o.receipt, attempt.matches(r, pass: pass) {
                attempt.clear(name)
                receipt = r
                clearRecord = r.clearToUnload
                unconfirmedSentAt = nil
                actionError = nil
            } else if o.outcome == "not_recorded" {
                // A delayed request may still commit. Reuse its original key.
                actionError = "No receipt is on file. Check again or resend this request."
            } else {
                actionError = "Check the visit history before you continue."
            }
        } catch {
            actionError = "The status is unconfirmed. Check the visit history."
        }
    }

    // MARK: the receipt

    private func receiptView(_ r: GateCheckinReceipt) -> some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    EusoSymbol("checkmark.circle", size: 13).foregroundStyle(Brand.success)
                    Text("CHECKED IN · \(r.receiptId)").font(EType.mono(.micro)).tracking(0.8).foregroundStyle(Brand.success)
                }
                Text(r.summary).font(.system(size: 15)).foregroundStyle(palette.textPrimary)
            }
            .padding(Space.s4).frame(maxWidth: .infinity, alignment: .leading).eusoCard()

            VStack(alignment: .leading, spacing: 0) {
                Text("RECEIPT").font(EType.mono(.micro)).tracking(1.0).foregroundStyle(Brand.blue).padding(.bottom, 6)
                row("BY", "\(r.recordedByName), \(r.recordedByRole)")
                row("WHERE", r.where)
                row("RECORDED", "\(ArrivalPassFormat.clock(r.recordedAt)) by EusoTrip")
                if let first = r.sentFirstAt { row("SENT FIRST", ArrivalPassFormat.clock(first)) }
                if let retried = r.retriedAt { row("RETRIED", "\(ArrivalPassFormat.clock(retried)) · recorded nothing new") }
                row("RECEIPT", r.receiptId)
            }
            .padding(Space.s4).eusoCard()

            VStack(alignment: .leading, spacing: 8) {
                Text("CHANGED TOGETHER").font(EType.mono(.micro)).tracking(1.0).foregroundStyle(Brand.blue)
                changed("Pass \(r.changedTogether.pass.passNumber)", r.changedTogether.pass.detail, r.changedTogether.pass.status)
                changed("Arrival", ArrivalPassFormat.clock(r.changedTogether.arrival.recordedAt), r.changedTogether.arrival.status)
                changed("Appointment \(r.changedTogether.appointment.appointmentCode ?? "")", "Version \(r.changedTogether.appointment.version)", r.changedTogether.appointment.status)
                changed(r.changedTogether.load.loadNumber, "Version \(r.changedTogether.load.version) · assignment \(r.changedTogether.load.assignmentVersion)", r.changedTogether.load.status)
            }
            .padding(Space.s4).eusoCard()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("EFFECTS").font(EType.mono(.micro)).tracking(1.0).foregroundStyle(Brand.blue)
                    Spacer()
                    Text("REPORTED APART").font(EType.mono(.micro)).tracking(0.8).foregroundStyle(palette.textSecondary)
                }
                ForEach(r.effects) { e in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.label).font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.textPrimary)
                            Text(e.detail).font(.system(size: 12)).foregroundStyle(palette.textSecondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text("\(e.status.rawValue.replacingOccurrences(of: "_", with: " ").uppercased()) \(ArrivalPassFormat.clock(e.updatedAt))")
                                .font(EType.mono(.micro)).tracking(0.6)
                                .foregroundStyle([.failed, .noAnswer, .pending].contains(e.status) ? Brand.warning : Brand.success)
                            if e.retryable {
                                Button("Retry") { Task { await retry(r, e) } }
                                    .font(.system(size: 13, weight: .semibold))
                            }
                        }
                    }
                }
            }
            .padding(Space.s4).eusoCard()

            if let c = clearRecord {
                VStack(alignment: .leading, spacing: 4) {
                    Text("CUSTODY").font(EType.mono(.micro)).tracking(1.0).foregroundStyle(Brand.blue)
                    Text("Clear to unload at \(c.bayName) · \(ArrivalPassFormat.clock(c.clearedAt)) by \(c.clearedByName)")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.textPrimary)
                    Text(c.custodyNote).font(.system(size: 13)).foregroundStyle(palette.textSecondary)
                }
                .padding(Space.s4).frame(maxWidth: .infinity, alignment: .leading).eusoCard()
            } else if result?.pass.visitType == "delivery" {
                Button {
                    choices = []
                    selectedBay = nil
                    bayError = nil
                    showBay = true
                } label: {
                    Text("Clear to unload").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 52).modifier(EusoOutlinedCTA(cornerRadius: 14))
                }.buttonStyle(.plain)
            }
            Button { scanNext() } label: {
                Text("Scan the next pass").font(.system(size: 16, weight: .semibold)).foregroundStyle(palette.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.textSecondary.opacity(0.35), lineWidth: 1))
            }.buttonStyle(.plain)
            if let actionError { Text(actionError).font(.system(size: 14)).foregroundStyle(Brand.danger) }
        }
    }

    private func changed(_ title: String, _ detail: String, _ status: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.textPrimary)
                Text(detail).font(.system(size: 12)).foregroundStyle(palette.textSecondary)
            }
            Spacer()
            Text(status.replacingOccurrences(of: "_", with: " ").uppercased())
                .font(EType.mono(.micro)).tracking(0.6).foregroundStyle(Brand.success)
        }
    }

    private func verifiedNotice(_ candidate: GateCheckinReceipt, for original: GateCheckinReceipt,
                                kind: GateEffectKind) -> GateEffectItem? {
        guard kind != .laneBarrier, original.contractVersion == "ARRIVAL-PASS-GATE-v1",
              candidate.contractVersion == original.contractVersion,
              candidate.passId == original.passId, candidate.receiptId == original.receiptId,
              candidate.requestKey == original.requestKey, candidate.where == original.where,
              candidate.recordedAt == original.recordedAt, candidate.changedTogether == original.changedTogether,
              candidate.custodyUnchanged, candidate.effects.filter({ $0.kind == kind }).count == 1 else { return nil }
        if let bay = candidate.clearToUnload {
            guard bay.passId == original.passId, bay.receiptId == original.receiptId, bay.custodyUnchanged else { return nil }
        }
        return candidate.effects.first { $0.kind == kind }
    }

    @MainActor
    private func retry(_ r: GateCheckinReceipt, _ e: GateEffectItem) async {
        guard current, !sending, receipt == r, e.retryable, e.kind != .laneBarrier,
              verifiedNotice(r, for: r, kind: e.kind) == e else { return }
        sending = true
        actionError = nil
        defer { sending = false }
        let api = EusoTripAPI.shared.arrivalPass
        func active() -> Bool {
            current && !Task.isCancelled && receipt == r && result?.pass.passId == r.passId
        }
        func lookup() async throws -> GateCheckinReceipt {
            let status = try await api.outcome(passId: r.passId, requestKey: nil)
            guard status.readOnly, status.contractVersion == r.contractVersion,
                  status.passId == r.passId, status.outcome == "recorded",
                  let saved = status.receipt else { throw EusoTripAPIError.empty }
            return saved
        }
        func applySaved(_ saved: GateCheckinReceipt) throws {
            guard let item = verifiedNotice(saved, for: r, kind: e.kind) else { throw EusoTripAPIError.empty }
            receipt = saved
            if let bay = saved.clearToUnload { clearRecord = bay }
            if item.status != .recorded { actionError = item.detail }
        }
        do {
            let prior = try await lookup()
            guard active() else { return }
            guard let item = verifiedNotice(prior, for: r, kind: e.kind) else { throw EusoTripAPIError.empty }
            guard item.retryable, item.status == .failed else {
                try applySaved(prior)
                return
            }
            do {
                let saved = try await api.retryEffect(receiptId: r.receiptId, kind: e.kind,
                                                       requestKey: UUID().uuidString.lowercased())
                guard active() else { return }
                try applySaved(saved)
            } catch {
                guard active() else { return }
                let recovered = try await lookup()
                guard active() else { return }
                try applySaved(recovered)
            }
        } catch {
            guard active() else { return }
            actionError = "The notice status is unconfirmed. Check the gate receipt."
        }
    }

    private func scanNext() {
        guard !sending else { return }
        choices = []; selectedBay = nil; bayError = nil; whatYouSaw = ""; declineReason = .outsideAppointmentWindow
        result = nil; receipt = nil; decline = nil; clearRecord = nil
        unconfirmedSentAt = nil; code = ""; actionError = nil
        scanGeneration += 1
    }

    // MARK: decline admission

    private func declineView(_ d: GateDeclineRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                EusoSymbol("exclamationmark.triangle", size: 13).foregroundStyle(Brand.danger)
                Text("ADMISSION DECLINED · \(ArrivalPassFormat.clock(d.declinedAt))").font(EType.mono(.micro)).tracking(0.8).foregroundStyle(Brand.danger)
            }
            Text(d.reasonLabel).font(.system(size: 16, weight: .bold)).foregroundStyle(palette.textPrimary)
            Text(d.passEffectCopy).font(.system(size: 14)).foregroundStyle(palette.textSecondary)
            if let saw = d.whatYouSaw, !saw.isEmpty {
                Text("What staff saw: \(saw)").font(.system(size: 13)).foregroundStyle(palette.textSecondary)
            }
            Text("\(d.declinedByName) declined admission at \(d.laneLabel). Custody did not change.")
                .font(.system(size: 12)).foregroundStyle(palette.textSecondary)
        }
        .padding(Space.s4).frame(maxWidth: .infinity, alignment: .leading).eusoCard()
    }

    private var declineSheet: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            Text("Decline admission").font(.system(size: 22, weight: .heavy)).foregroundStyle(palette.textPrimary)
            Text("Declining admission does not check in the driver or transfer custody.")
                .font(.system(size: 14)).foregroundStyle(palette.textSecondary)
            ForEach(GateDeclineReasonCode.allCases, id: \.self) { reason in
                Button { declineReason = reason } label: {
                    HStack {
                        Text(reason.label).font(.system(size: 15, weight: .medium)).foregroundStyle(palette.textPrimary)
                        Spacer()
                        if declineReason == reason { EusoSymbol("checkmark", size: 14).foregroundStyle(Brand.blue) }
                    }
                    .padding(.horizontal, 12).frame(minHeight: 46)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(declineReason == reason ? AnyShapeStyle(LinearGradient.diagonal) : AnyShapeStyle(palette.textSecondary.opacity(0.3)), lineWidth: 1))
                }.buttonStyle(.plain)
            }
            TextField("What you saw (optional)", text: $whatYouSaw, axis: .vertical)
                .lineLimit(2...4)
                .padding(12)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.textSecondary.opacity(0.3), lineWidth: 1))
            Button {
                guard let pass = result?.pass else { return }
                Task { @MainActor in
                    guard current, !sending else { return }
                    sending = true
                    defer { sending = false }
                    do {
                        decline = try await EusoTripAPI.shared.arrivalPass.decline(
                            passId: pass.passId, reason: declineReason,
                            whatYouSaw: whatYouSaw.isEmpty ? nil : whatYouSaw,
                            laneLabel: laneLabel, requestKey: UUID().uuidString.lowercased())
                        showDecline = false
                    } catch {
                        actionError = EusoTripAPIError.bidActionMessage(for: error, noun: "decline")
                        showDecline = false
                    }
                }
            } label: {
                Text("Decline admission").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.primary)
                    .frame(maxWidth: .infinity, minHeight: 52).modifier(EusoOutlinedCTA(cornerRadius: 14))
            }.buttonStyle(.plain)
        }
        .padding(Space.s5)
        .background(palette.bgPrimary.ignoresSafeArea())
    }

    // MARK: clear to unload

    @MainActor
    private func loadBays() async {
        struct Input: Encodable { let passId: String; let receiptId: String }
        guard current, let r = receipt, !sending else { return }
        let request = UUID()
        bayRequest = request
        choices = []
        selectedBay = nil
        bayError = nil
        readingBays = true
        defer { if bayRequest == request { readingBays = false } }
        do {
            let rows: [Bay] = try await EusoTripAPI.shared.query("arrivalPass.admissionBays",
                input: Input(passId: r.passId, receiptId: r.receiptId))
            guard current, bayRequest == request, receipt?.receiptId == r.receiptId, !Task.isCancelled else { return }
            guard !rows.isEmpty, Set(rows.map(\.id)).count == rows.count else {
                bayError = "No bay list is available. Check with the terminal."
                return
            }
            choices = rows
        } catch {
            guard current, bayRequest == request, !Task.isCancelled else { return }
            bayError = "Check the delivery status and terminal clearance. Refresh the bay list."
        }
    }

    @MainActor
    private func admit(_ bay: Bay) async {
        guard current, !sending, !readingBays, let r = receipt, bay.available,
              selectedBay == bay, choices.contains(bay), clearRecord == nil else { return }
        sending = true
        defer { sending = false }
        do {
            let saved = try await EusoTripAPI.shared.arrivalPass.clearToUnload(
                passId: r.passId, receiptId: r.receiptId, bayId: bay.bayId, bayName: bay.bayName,
                requestKey: UUID().uuidString.lowercased())
            guard current, receipt?.receiptId == r.receiptId else { return }
            guard saved.passId == r.passId, saved.receiptId == r.receiptId, saved.bayId == bay.bayId,
                  saved.bayName == bay.bayName, saved.custodyUnchanged else {
                throw EusoTripAPIError.empty
            }
            clearRecord = saved
            actionError = nil
            showBay = false
        } catch {
            guard current else { return }
            // Read the visit before allowing another selection after a lost reply.
            let outcome = try? await EusoTripAPI.shared.arrivalPass.outcome(passId: r.passId, requestKey: nil)
            guard current, receipt?.receiptId == r.receiptId else { return }
            if let outcome, outcome.readOnly, outcome.passId == r.passId,
               outcome.receipt?.receiptId == r.receiptId, let saved = outcome.receipt?.clearToUnload,
               saved.passId == r.passId, saved.receiptId == r.receiptId, saved.custodyUnchanged {
                clearRecord = saved
                actionError = nil
                showBay = false
            } else {
                choices = []
                selectedBay = nil
                bayError = "Bay assignment is unconfirmed. Check the gate receipt and refresh the bay list."
            }
        }
    }

    private var baySheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s3) {
                Text(receipt?.receiptId ?? "").font(EType.mono(.micro))
                Text("Clear to unload \(result?.pass.loadNumber ?? "")")
                    .font(.system(size: 22, weight: .heavy))
                Text("Select a bay. Custody does not change.")
                if readingBays { ProgressView("Checking bays") }
                ForEach(choices) { bay in
                    Button {
                        selectedBay = bay
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(bay.bayName).font(.headline)
                                Text(bay.available ? "Available" : "Unavailable")
                                    .foregroundStyle(palette.textSecondary)
                            }
                            Spacer()
                            if selectedBay == bay { EusoSymbol("checkmark", size: 16) }
                        }
                        .padding(14)
                        .overlay(RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(selectedBay == bay ? palette.textPrimary : palette.textSecondary.opacity(0.35)))
                    }
                    .disabled(!bay.available || sending)
                    .accessibilityAddTraits(selectedBay == bay ? .isSelected : [])
                }
                if let bayError { Text(bayError).foregroundStyle(Brand.danger) }
                Button("Refresh bays") { Task { await loadBays() } }.disabled(sending || readingBays)
                Button {
                    if let selectedBay { Task { await admit(selectedBay) } }
                } label: {
                    Text(selectedBay.map { "Clear to unload at " + $0.bayName } ?? "Select a bay")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 52).modifier(EusoOutlinedCTA(cornerRadius: 14))
                }
                .disabled(selectedBay == nil || sending || readingBays)
                Button("Cancel") { showBay = false }
                    .frame(maxWidth: .infinity, minHeight: 48).disabled(sending)
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.textPrimary)
            .padding(Space.s4)
        }
        .task { await loadBays() }
    }

    private static func clock(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f.string(from: d)
    }
}
