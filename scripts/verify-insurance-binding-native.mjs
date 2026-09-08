import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { execFileSync } from "node:child_process";

const root = path.resolve(import.meta.dirname, "..");
const output = path.resolve(process.argv[2] ?? path.join(root, ".qa/insurance-binding"));
const files = ["Shipper/297_ShipperCargoInsurance.swift", "Rail/606_RailCargoInsurance.swift", "Vessel/733_VesselCargoInsurance.swift"]
  .map(file => path.join(root, "EusoTrip/Views", file));
const [shipper, rail, vessel] = files.map(file => fs.readFileSync(file, "utf8"));
fs.mkdirSync(output, { recursive: true });
let checks = 0;
function check(condition, message) { assert(condition, message); checks++; }
check(!rail.includes("isBound = true"), "Platform records cannot establish binding");
check(!rail.includes('certStatus:   "Active"') && !rail.includes('amount: "issued"'), "No fabricated issued COI");
check(rail.includes("recordedAmount(p.deductible)"), "Deductible must be read, not calculated");
check(rail.includes('Binding confirmation: Not established'), "Export is non-certifying");
check(!shipper.includes('case "active":  badgeText("ACTIVE"'), "Legacy history is not active coverage");
check(shipper.includes("perLoadHistoryError = error"), "Failed history is distinct from empty");
check(shipper.includes("Currency not recorded."), "Legacy money must not acquire currency");
check(!vessel.includes("active > 0 ? active : certs.count"), "Do not invent active certificates");
check(vessel.includes("certificateReadError = error.eusoUserCopy"), "Failed certificate read is not empty");
check(!vessel.includes("180_000") && vessel.includes("Value not entered"), "Do not predeclare cargo value");
for (const source of [shipper, rail, vessel]) check(source.includes("not insurer binding confirmation"), "A decoded purchase result is not binding");

function capture(source, expression) {
  const match = source.match(expression);
  assert(match, `Missing source extraction: ${expression}`);
  return match[0];
}
const declarations = [
  capture(shipper, /private struct PerLoadPolicy: [\s\S]*?\n}/),
  capture(rail, /private struct PerLoadPolicy_606: [\s\S]*?\n}/),
  capture(vessel, /private struct CertRow733: [\s\S]*?\n}/),
].join("\n");
const amountMethod = capture(rail, /    private func recordedAmount\([\s\S]*?\n    }/).replace("private func", "func");
const certificateProperty = capture(vessel, /    private var certSubtitle: String \{[\s\S]*?\n    }/).replace("private var", "var");
const host = `import Foundation
${declarations}
private struct AmountProbe {
${amountMethod}
}
private struct CertificateProbe {
    let certs: [CertRow733]
    var certificateReadError: String? = nil
${certificateProperty}
}
do {
let wire = #"[{"id":"5","policyNumber":"FIXTURE","coverageAmount":null,"premium":0,"deductible":2500.5,"status":"review_required","currency":null,"bindingStatus":"not_established"}]"#.data(using: .utf8)!
let shipperRows = try JSONDecoder().decode([PerLoadPolicy].self, from: wire)
let railRows = try JSONDecoder().decode([PerLoadPolicy_606].self, from: wire)
assert(shipperRows[0].coverageAmount == nil && shipperRows[0].premium == 0)
assert(railRows[0].coverageAmount == nil && railRows[0].deductible == 2500.5)
let amounts = AmountProbe()
assert(amounts.recordedAmount(nil) == "—")
assert(amounts.recordedAmount(-1) == "—")
assert(amounts.recordedAmount(.nan) == "—")
assert(amounts.recordedAmount(.infinity) == "—")
assert(amounts.recordedAmount(0) != "—")
assert(!amounts.recordedAmount(5000000).contains("$"))
let empty = CertificateProbe(certs: [])
assert(empty.certSubtitle == "no certificates on file yet")
let certificateWire = #"[{"id":1,"status":"expired"},{"id":2,"status":"revoked"}]"#.data(using: .utf8)!
let records = try JSONDecoder().decode([CertRow733].self, from: certificateWire)
let certificates = CertificateProbe(certs: records)
assert(certificates.certSubtitle.contains("2 certificate records on file"))
assert(!certificates.certSubtitle.contains("active"))
var unavailable = certificates
unavailable.certificateReadError = "Fixture failure"
assert(unavailable.certSubtitle.contains("unavailable"))
print("12 extracted-source Foundation assertions passed; no SwiftUI or device proof")
}
`;
const hostFile = path.join(output, "InsuranceBindingHost.swift");
fs.writeFileSync(hostFile, host);
for (const file of files) execFileSync("xcrun", ["swiftc", "-frontend", "-parse", file], { stdio: "pipe" });
const binary = path.join(output, "InsuranceBindingHost");
execFileSync("xcrun", ["swiftc", "-module-cache-path", path.join(output, "module-cache"), hostFile, "-o", binary], { stdio: "pipe" });
const result = execFileSync(binary, [], { encoding: "utf8" });
const evidence = { tier: "Swift parse plus extracted-source Foundation host and static guards", parsedFiles: files, staticChecks: checks, hostAssertions: 12, swiftUITypecheck: false, nativeVisual: false, device: false, result };
fs.writeFileSync(path.join(output, "native-results.json"), JSON.stringify(evidence, null, 2) + "\n");
console.log(JSON.stringify(evidence, null, 2));
