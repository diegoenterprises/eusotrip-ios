#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
view=${1:-EusoTrip/Views/Shipper/437_ShipperInvoices.swift}
{
  echo 'import Foundation'
  echo 'import CryptoKit'
  echo 'enum InvoicesAPI {'
  sed -n '/^struct InvoicesAPI {/,/^    struct InvoiceList:/p' EusoTrip/Services/EusoTripAPI.swift | sed -n '/^    static func flexDoubleOpt/,/^    struct InvoiceList:/{ /^    struct InvoiceList:/!p; }'
  sed -n '/^    struct IssueResult: Decodable {/,/^    }/p; /^    struct SendResult: Decodable {/,/^    }/p' EusoTrip/Services/EusoTripAPI.swift
  echo '}'
  sed -n '/^struct InvoiceAttempt: Codable/,/^@MainActor/{ /^@MainActor/!p; }' "$view"
  sed -n '/^private enum InvoiceIssuePolicy {/,/^}/p; /^private func invoiceCurrency(/,/^}/p' "$view"
  echo 'enum EusoTripAPIError: Error { case empty, forbidden(String), httpStatus(Int,String) }'
  sed -n '/^private struct InvoiceRegisterPages {/,/^}/p' "$view"
  cat <<'SWIFT'
@MainActor final class EusoTripAPI {
    static let shared = EusoTripAPI()
    var invoices: EusoTripAPI { self }
    enum Mode { case draft, timeout, forbidden, changedAccount, wrongReceipt, success }
    var read: Mode = .draft
    var write: Mode = .timeout
    var sends: [UUID] = []
    var account = 1
    func getIssueResult(id: Int, requestId: UUID) async throws -> InvoicesAPI.IssueResult {
        switch read {
        case .timeout: throw EusoTripAPIError.empty
        case .forbidden: throw EusoTripAPIError.forbidden("denied")
        case .changedAccount: account += 1
        default: break
        }
        return .init(id:id, requestId:requestId, status:read == .success ? "sent" : "draft",
                     confirmed:read == .success, canRetry:read != .success)
    }
    func sendInvoice(id: Int, requestId: UUID) async throws -> InvoicesAPI.SendResult {
        sends.append(requestId)
        switch write {
        case .timeout: throw EusoTripAPIError.empty
        case .forbidden: throw EusoTripAPIError.httpStatus(403,"denied")
        default: break
        }
        return .init(requestId:write == .wrongReceipt ? UUID() : requestId, id:id, invoiceNumber:"-",
                     status:"sent",sent:true,documentUrl:nil,storageDegraded:false)
    }
}
@MainActor final class Harness {
    struct Detail { let header: InvoicesAPI.InvoiceRow }
    let invoiceId = 7
    let detail: Detail?
    var issueLog: Harness { self }
    var pending = [Int: InvoiceRequest]()
    var running = Set<Int>()
    var sending = false, loading = false, storageFailed = false, reviewing = false, permitted = true
    var actionError: String?, loadError: String?
    var sameAccount: Bool { EusoTripAPI.shared.account == 1 }
    var changes = 0
    init(_ row: InvoicesAPI.InvoiceRow) { detail = Detail(header:row) }
    func load() async {}
    func onChanged() { changes += 1 }
    func save(_ record:InvoiceRequest, for id:Int) -> Bool { pending[id] = record; return true }
    func run(_ action:InvoiceAttempt.Action) async { await attempt(action) }
SWIFT
  sed -n '/^    private var request: InvoiceRequest?/,/^    private func attemptText/{ /private var sameAccount:/d; /private func attemptText/!p; }' "$view"
  cat <<'SWIFT'
}
func decode(_ json: String) throws -> InvoicesAPI.InvoiceRow {
    try JSONDecoder().decode(InvoicesAPI.InvoiceRow.self, from: Data(json.utf8))
}
let row = try decode(#"{"id":7,"canIssue":true,"status":"draft","currency":"cad","total":"18.45"}"#)
precondition(row.total == 18.45 && row.canIssue && invoiceCurrency(row.currency) == "CAD")
let incomplete = try decode(#"{"id":8}"#)
precondition(!incomplete.canIssue && incomplete.status == "unknown" && invoiceCurrency(incomplete.currency) == "Currency unavailable")
for bad in ["{}", #"{"id":0}"#, #"{"id":-1}"#] {
    precondition((try? decode(bad)) == nil)
}
func may(_ id: Int? = 7, _ state: String? = "draft", permitted: Bool = true,
         busy: Bool = false, failed: Bool = false) -> Bool {
    InvoiceIssuePolicy.allowed(permitted: permitted, expected: row.id, actual: id,
        status: state, busy: busy, failed: failed)
}
precondition(may() && !may(8) && !may(nil) && !may(failed: true) && !may(busy: true))
precondition(!may(permitted: false))
for s in ["unknown","void","cancelled",""] {
    precondition(!may(7,s) && !InvoiceIssuePolicy.issued(s))
}
var original = InvoiceRequest(row)
original.history.append(.init(action: .issue, time: Date()))
precondition(!original.canResend && original.matches(row) && !original.matches(incomplete))
let changed = try decode(#"{"id":7,"currency":"cad","total":"18.46"}"#)
precondition(!original.matches(changed))
func result(_ state: String, confirmed: Bool = true, retry: Bool = false, id: Int = 7, key: UUID? = nil) -> InvoiceAttempt.Outcome {
    original.result(.init(id: id, requestId: key ?? original.key, status: state, confirmed: confirmed, canRetry: retry))
}
for s in ["sent","paid","overdue","partial"] {
    precondition(!may(7,s) && result(s) == .confirmed)
    precondition(result(s,confirmed:false) == .changed)
    precondition(result(s,id:8) == .unknown && result(s,key:UUID()) == .unknown)
    precondition(result(s,retry:true) == .unknown)
}
precondition(result("void") == .changed && result("draft") == .unknown)
precondition(result("draft",confirmed:false,retry:true) == .draft)
precondition(result("draft",confirmed:false) == .unknown)
let malformed = Data(#"{"id":7,"status":"sent","confirmed":true}"#.utf8)
precondition((try? JSONDecoder().decode(InvoicesAPI.IssueResult.self, from:malformed)) == nil)
let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: directory) }
func store(_ user: String = "23", _ company: String? = "7", _ role: String = "SHIPPER") throws -> InvoiceRequestStore {
    let key = try InvoiceRequestStore.name(user: user, company: company, role: role)
    return InvoiceRequestStore(file: directory.appendingPathComponent(key))
}
let firstStore = try store()
try firstStore.write([7:original], replacing:[:])
var restored = try store().read()
precondition(restored[7] == original && restored[7]?.key == original.key)
for other in [try store("24"), try store("23","8"), try store("23",nil), try store("23","7","ADMIN")] {
    let rows = try other.read()
    precondition(rows.isEmpty)
}
var held = original
held.history.append(.init(action:.check, outcome:.draft, time:Date()))
precondition(held.canResend && !held.confirmed)
held.history.append(.init(action:.resend, outcome:.denied, time:Date()))
held.history.append(.init(action:.check, outcome:.draft, time:Date()))
precondition(held.sendHeld && !held.checkHeld && !held.canResend)
try firstStore.write([7:held], replacing:restored)
precondition((try? firstStore.write([:], replacing:restored)) == nil)
restored = try store().read()
precondition(restored[7] == held)
var refused = original
refused.history.append(.init(action:.check, outcome:.denied, time:Date()))
precondition(refused.checkHeld && refused.canResend)
refused.history.append(.init(action:.resend, outcome:.denied, time:Date()))
precondition(refused.checkHeld && refused.sendHeld && !refused.canResend)
try Data("unreadable".utf8).write(to:firstStore.file)
precondition((try? firstStore.read()) == nil && (try? firstStore.write([:], replacing:[:])) == nil)
print("Verified exact receipt, recovery, scope, storage failure, refusal and retry checks.")
private var pages = InvoiceRegisterPages()
let first = try (1...250).map { try decode("{\"id\":\($0)}") }
let firstDone = try pages.append(first, total: 251)
precondition(!firstDone)
let finalDone = try pages.append([decode(#"{"id":251}"#)], total: 251)
precondition(finalDone && pages.rows.count == 251)
private var invalid = InvoiceRegisterPages()
_ = try invalid.append([row], total: 2)
precondition((try? invalid.append([],total:2)) == nil)
precondition((try? invalid.append([incomplete],total:3)) == nil)
precondition((try? invalid.append([row],total:2)) == nil)
let api = EusoTripAPI.shared
let h = Harness(row)
api.read = .changedAccount
await h.run(.issue)
precondition(api.sends.isEmpty && h.pending.isEmpty)
api.account = 1
api.read = .timeout
await h.run(.issue)
precondition(api.sends.isEmpty && h.pending.isEmpty)
api.read = .draft
await h.run(.issue)
let key = h.pending[7]!.key
await h.run(.issue)
await h.run(.resend)
precondition(api.sends == [key] && h.changes == 0)
await h.run(.check)
await h.run(.resend)
precondition(api.sends == [key])
h.reviewing = true
api.write = .wrongReceipt
await h.run(.resend)
precondition(h.pending[7]?.confirmed == false && api.sends == [key,key])
api.read = .forbidden
await h.run(.check)
api.write = .forbidden
await h.run(.resend)
precondition(h.pending[7]?.sendHeld == true && h.pending[7]?.checkHeld == true)
api.read = .draft
api.write = .success
await h.run(.check)
await h.run(.resend)
precondition(api.sends == [key,key,key] && h.changes == 0)
let restoredScreen = Harness(row)
restoredScreen.pending = restored
api.read = .success
await restoredScreen.run(.check)
precondition(restoredScreen.changes == 1 && restoredScreen.pending[7]?.confirmed == true)
precondition(api.sends.count == 3)
print("Verified send, account change, lost response, review, denied actions and recovery.")
print("Invoice decoding, currency, identity, permission, retry and status checks passed.")
SWIFT
} | xcrun swift -
