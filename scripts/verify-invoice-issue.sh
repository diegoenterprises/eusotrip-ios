#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
view=${1:-EusoTrip/Views/Shipper/437_ShipperInvoices.swift}
{
  echo 'import Foundation'
  echo 'enum InvoicesAPI {'
  sed -n '/^struct InvoicesAPI {/,/^    struct InvoiceList:/p' EusoTrip/Services/EusoTripAPI.swift | sed -n '/^    static func flexDoubleOpt/,/^    struct InvoiceList:/{ /^    struct InvoiceList:/!p; }'
  echo '}'
  sed -n '/^private enum InvoiceIssuePolicy {/,/^}/p; /^private func invoiceCurrency(/,/^}/p' "$view"
  echo 'enum EusoTripAPIError: Error { case empty }'
  sed -n '/^private struct InvoiceRegisterPages {/,/^}/p' "$view"
  cat <<'SWIFT'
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
let request = Date(timeIntervalSince1970: 7)
func may(_ id: Int? = 7, _ state: String? = "draft", permitted: Bool = true,
         busy: Bool = false, failed: Bool = false, checked: Date? = nil, pending: Date? = request) -> Bool {
    InvoiceIssuePolicy.allowed(permitted: permitted, expected: row.id, actual: id,
        status: state, busy: busy, failed: failed, pending: pending, checked: checked)
}
precondition(may(pending: nil) && !may() && may(checked: request))
precondition(!may(8, checked: request) && !may(nil, checked: request))
precondition(!may(checked: request.addingTimeInterval(-10)))
precondition(!may(failed: true, checked: request) && !may(busy: true, checked: request))
precondition(!may(permitted: false, checked: request))
for s in ["unknown","void","cancelled",""] {
    precondition(!may(7,s,checked:request) && !InvoiceIssuePolicy.issued(s))
}
for s in ["sent","paid","overdue","partial"] {
    precondition(!may(7,s,checked:request) && InvoiceIssuePolicy.issued(s))
}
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
print("Invoice decoding, currency, identity, permission, retry and status checks passed.")
SWIFT
} | xcrun swift -
