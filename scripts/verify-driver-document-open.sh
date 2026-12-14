#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
hub=EusoTrip/Views/Driver/083_MeDocumentsHub.swift
# Compile the actual request and response policy without simulator dependencies.
{
  echo 'import Foundation'
  sed -n '/^enum DriverDocumentFile {/,/^}/p' "$hub"
  cat <<'SWIFT'
let host = URL(string:"https://example.invalid")!
let endpoint = DriverDocumentFile.endpoint(host,id:"123")!
precondition(endpoint.absoluteString == "https://example.invalid/api/documents/123/file")
for invalid in ["", "0", "01", "1.0", "1 ", "-2", "7/1", "9007199254740992"] {
    precondition(DriverDocumentFile.endpoint(host,id:invalid) == nil)
}
for base in ["http://example.invalid", "https://example.invalid/?old=1", "file:///tmp"] {
    precondition(DriverDocumentFile.endpoint(URL(string:base), id:"123") == nil)
}
func check(_ status:Int, _ mime:String, _ count:Int = 4, _ url:URL = endpoint) -> String? {
    let response = HTTPURLResponse(url:url,statusCode:status,httpVersion:nil,
        headerFields:["Content-Type":mime,"Content-Length":"4"])!
    return try? DriverDocumentFile.fileExtension(response,requested:endpoint,data:Data(count:count))
}
for failure in [204,206,302,401,403,404,410,503] {
    precondition(check(failure,"application/pdf") == nil)
}
precondition(check(200,"text/html") == nil)
precondition(check(200,"application/json") == nil)
precondition(check(200,"image/jpeg",0) == nil)
precondition(check(200,"image/jpeg",2) == nil)
precondition(check(200,"image/jpeg",4,host) == nil)
precondition(check(200,"application/pdf") == "pdf")
precondition(check(200,"image/jpeg") == "jpg")
precondition(check(200,"image/heic") == "heic")
print("Driver document request and response checks passed.")
SWIFT
} | xcrun swift -
