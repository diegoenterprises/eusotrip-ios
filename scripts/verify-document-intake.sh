#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
api=EusoTrip/Services/EusoTripAPI.swift
rail=EusoTrip/Views/Rail/590_RailDocumentIngest.swift
{
  echo 'import Foundation'
  sed -n '/^struct DocumentManagementAPI {/,/^    struct GetDocumentsResponse:/p' "$api" | sed -n '/^    struct Document: Decodable, Identifiable, Equatable {/,/^    }/p'
  sed -n '/^    struct ClassifyDocumentResponse: Decodable, Equatable {/,/^    }/p' "$api"
  sed -n '/^private struct AnyCodable:/,/^}/p;/^private struct DocumentExtractionWire590:/,/^}/p' "$rail"
  cat <<'SWIFT'
func run() throws {
    let decoder = JSONDecoder()
    func decode<T:Decodable>(_ t:T.Type,_ obj:[String:Any]) throws -> T {
        try decoder.decode(t,from: JSONSerialization.data(withJSONObject:obj))
    }
    var file:[String:Any] = ["name":"Waybill","id":"17","type":"other","status":"active"]
    let fresh = try decode(Document.self,file)
    precondition(fresh.extraction == nil)
    file["extraction"] = ["status":"read","fieldConfidence":0.73,"requiresHumanConfirmation":true,"grounded":true,"fieldsExtracted":1]
    let doc = try decode(Document.self,file)
    precondition(doc.extraction?.fieldConfidence == 0.73 && doc.extraction?.requiresHumanConfirmation == true)
    var result:[String:Any] = ["documentId":"17","status":"read","success":true,"classification":["type":"rail_waybill","confidence":0.95]]
    let valid = try decode(ClassifyDocumentResponse.self,result)
    precondition(valid.confirmedType(for:"17") == "rail waybill")
    precondition(valid.confirmedType(for:"18") == nil)
    for change:[String:Any] in [["success":false],["status":"scanner_unavailable"],["classification":["type":"unknown","confidence":0.99]],["classification":["type":"rail_waybill","confidence":1.5]]] {
        let response = try decode(ClassifyDocumentResponse.self,result.merging(change){ _,new in new })
        precondition(response.confirmedType(for:"17") == nil)
    }
    result.merge(["extractedData":["cars":8],"fieldsExtracted":1,"confidence":0.73,"regulatedFields":[],"grounded":true,"requiresHumanConfirmation":true,"warnings":[]]) { _,new in new }
    let proposal = try decode(DocumentExtractionWire590.self,result)
    precondition(proposal.extractedData?["cars"]?.displayValue == "8")
    result.removeValue(forKey:"requiresHumanConfirmation")
    precondition((try? decode(DocumentExtractionWire590.self,result)) == nil)
}
try run()
print("Document intake response checks passed")
SWIFT
} | xcrun swift -
