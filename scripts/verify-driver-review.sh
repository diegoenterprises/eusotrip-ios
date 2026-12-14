#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
{
  echo 'import Foundation'
  sed -n '/^struct DocumentManagementAPI {/,/^    struct GetDocumentsResponse:/p' EusoTrip/Services/EusoTripAPI.swift | sed -n '/^    struct Document: Decodable, Identifiable, Equatable {/,/^    }/p'
  sed -n '/^private enum DriverDocumentReview:/,/^}/p' EusoTrip/Views/Driver/083_MeDocumentsHub.swift
  cat <<'SWIFT'
private func check(_ record: String, _ review: String?, expired: Bool = false, expected: DriverDocumentReview) throws {
    var row: [String: Any] = ["id":"23", "name":"TWIC card", "type":"other","status":record,
        "extraction":["status":"read","fieldsExtracted":5,"grounded":true,"requiresHumanConfirmation":false]]
    if let review { row["reviewStatus"] = review }
    let doc = try JSONDecoder().decode(Document.self, from: JSONSerialization.data(withJSONObject: row))
    precondition(DriverDocumentReview.resolve(record: doc.status, review: doc.reviewStatus, expired: expired) == expected)
}
try check("active", nil, expected: .unavailable)
try check("active", "PENDING_REVIEW", expected: .pending)
try check("active", "VERIFIED", expected: .verified)
try check("active", "REJECTED", expected: .rejected)
try check("rejected", nil, expected: .rejected)
try check("rejected", "VERIFIED", expected: .rejected)
try check("active", "VERIFIED", expired: true, expected: .expired)
try check("expired", "VERIFIED", expected: .expired)
try check("active", "SUPERSEDED", expected: .unavailable)
try check("active", "REJECTED", expired: true, expected: .rejected)
print("Driver document review checks passed")
SWIFT
} | xcrun swift -
