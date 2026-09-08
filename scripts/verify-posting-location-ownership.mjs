import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync, writeFileSync, mkdirSync, mkdtempSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";

const root = fileURLToPath(new URL("../", import.meta.url));
const address = readFileSync(join(root, "EusoTrip/Views/Components/HereAddressField.swift"), "utf8");
const post = readFileSync(join(root, "EusoTrip/Views/Shipper/204_ShipperPostLoad.swift"), "utf8");
const lane = readFileSync(join(root, "EusoTrip/Views/Shipper/250_PostLoadStep1Lane.swift"), "utf8");
const draft = readFileSync(join(root, "EusoTrip/Views/Shipper/PostLoadDraft.swift"), "utf8");
const picker = readFileSync(join(root, "EusoTrip/Views/Shipper/256_PostLoadAddressPicker.swift"), "utf8");
const templates = readFileSync(join(root, "EusoTrip/Views/Shipper/259_PostLoadTemplates.swift"), "utf8");
const mode = process.argv[2] ?? "normal";
assert(["normal", "--negative-address", "--negative-endpoint", "--negative-restart", "--negative-transfer", "--negative-replacement-writer"].includes(mode));
function between(source, start, end) {
  const first = source.indexOf(start);
  const last = source.indexOf(end, first + start.length);
  assert(first >= 0 && last > first, `missing exact source boundary: ${start}`);
  return source.slice(first, last).replaceAll("private ", "");
}
assert(address.includes('TextField(placeholder, text: editableText)'));
assert(address.includes(".onChange(of: inputContext) { _, _ in _ = synchronizeInputContext() }"));
assert(address.includes(".onAppear { _ = synchronizeInputContext() }"));
assert(address.includes(".onDisappear { invalidateAddressRequests() }"));
assert(address.includes("selectSuggestion(s)"));
assert(!address.includes("suppressNextSuggest"));
assert(post.includes("country: { hereCountryFilter(countryCode.wrappedValue) }"));
assert(post.includes("declaredCountryCode: { countryCode.wrappedValue }"));
assert(post.includes("replacementID: { replacementID.wrappedValue }"));
assert(lane.includes("country: { draft.originCountry.hereCountryCode }"));
assert(lane.includes("country: { draft.destinationCountry.hereCountryCode }"));
assert(lane.includes("declaredCountryCode: { draft.originCountry.rawValue }"));
assert(lane.includes("declaredCountryCode: { draft.destinationCountry.rawValue }"));
assert(lane.includes("replacementID: { draft.originReplacementID }"));
assert(lane.includes("replacementID: { draft.destinationReplacementID }"));
assert(post.includes('Picker("Country", selection: countrySelection('));
assert(post.includes("private func tearDownTransientPostLoadWork() {\n        invalidateEndpointResolution()"));
assert(post.includes(".onAppear {\n            hydrateDraftOnFirstAppearanceIfNeeded()"));
assert(post.includes("draftHydrationTask = nil\n            }\n            recomputeETAIfReady()"));
const restore = between(post, "    private func applyStoredDraft(", "        cargoType =");
assert(restore.includes("invalidateEndpointResolution()"));
assert(restore.includes("defer { recomputeETAIfReady() }"));
let applyTemplate = between(post, "    private func applyTemplate(", "    // MARK: - Doc-router classifier pre-fill");
if (mode === "--negative-restart") {
  assert(applyTemplate.includes("defer { recomputeETAIfReady() }"));
  applyTemplate = applyTemplate.replace("defer { recomputeETAIfReady() }", "");
}
function countryReaction(country) {
  const body = between(post, `.onChange(of: ${country}CountryCode) { _, _ in`, "        }");
  return `func ${country}CountryDidChange() {${body.slice(body.indexOf("\n"))}}`;
}
let behavior = between(address, "    // MARK: - Behavior", "    private var parsedBindingCoordinate:");
let sharedReplacement = between(draft, "    func replaceOrigin(", "    // MARK: - Step 2");
if (mode === "--negative-transfer") {
  assert(behavior.includes("replacementID: replacementID()"));
  behavior = behavior.replace("replacementID: replacementID()", "replacementID: nil");
}
if (mode === "--negative-replacement-writer") {
  for (const endpoint of ["origin", "destination"]) {
    const identity = `${endpoint}ReplacementID = UUID()`;
    assert(sharedReplacement.includes(identity));
    sharedReplacement = sharedReplacement.replace(identity, "");
  }
}
let endpoint = between(post, "    private var endpointResolutionKey:", "    private var endpointsResolved:");
if (mode === "--negative-address") {
  const gate = "request.id == activeRequestID && request.text == text\n            && request.context == inputContext\n            && !Task.isCancelled";
  assert.equal(behavior.split(gate).length, 2);
  behavior = behavior.replace(gate, "true");
}
if (mode === "--negative-endpoint") {
  const gate = "endpointResolutionID == id && endpointResolutionKey == key && !Task.isCancelled";
  assert.equal(endpoint.split(gate).length, 2);
  endpoint = endpoint.replace(gate, "true");
}
const template = readFileSync(join(root, "scripts/fixtures/posting-location-ownership.swift"), "utf8");
const source = template
  .replace("// ADDRESS_BEHAVIOR", behavior)
  .replace("// ENDPOINT_BEHAVIOR", endpoint)
  .replace("// COUNTRY_BEHAVIOR", between(post, "    private func hereCountryFilter(", "    /// Bespoke mode-aware endpoint preview."))
  .replace("// TEMPLATE_BEHAVIOR", applyTemplate)
  .replace("// SWAP_BEHAVIOR", between(post, "    private func swapEndpoints()", "    private func hereCountryFilter("))
  .replace("// HYDRATION_BEHAVIOR", between(post, "    private func hydrateDraftOnFirstAppearanceIfNeeded()", "    private func tearDownTransientPostLoadWork()"))
  .replace("// COUNTRY_VALIDITY", between(post, "    private var countrySelectionIsValid:", "    private var portIntelligenceIsRequired:"))
  .replace("// COUNTRY_REACTIONS", countryReaction("origin") + "\n" + countryReaction("destination"))
  .replace("// RESTORE_ENDPOINT_PREFIX", restore + "    }\n")
  .replace("// SHARED_REPLACEMENT_METHODS", sharedReplacement)
  .replace("// SHARED_RESTORE_PREFIX", between(draft, "    private func apply(serverDraft", "        pickupDate =") + "    }\n")
  .replace("// SHARED_RESET_PREFIX", between(draft, "    func reset()", "        stops =") + "    }\n")
  .replace("// PICKER_APPLY", between(picker, "    private func apply(address:", "    private func loadAddresses()"))
  .replace("// SHARED_TEMPLATE_APPLY", between(templates, "    private func apply(_ tpl:", "    private func loadTemplates()"));
const evidenceRoot = join(dirname(root.replace(/\/$/, "")), ".qa-posting-location-20260908");
mkdirSync(evidenceRoot, { recursive: true });
const output = mkdtempSync(join(evidenceRoot, "run-"));
const file = join(output, "PostingOwnership.swift");
const binary = join(output, "posting-ownership");
writeFileSync(file, source);
const compile = spawnSync("/Library/Developer/CommandLineTools/usr/bin/swiftc", [
  "-sdk", "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk",
  "-swift-version", "6", "-strict-concurrency=complete", "-warnings-as-errors",
  "-parse-as-library", file, "-o", binary,
], { encoding: "utf8", timeout: 120_000 });
const result = compile.status === 0
  ? spawnSync(binary, [], { encoding: "utf8", timeout: 30_000 })
  : { status: null, stdout: "", stderr: "not run: compile failed" };
const receipt = {
  tier: "host-Swift6-exact-methods-fixture-providers",
  mode, compileExit: compile.status, testExit: result.status,
  addressSHA256: createHash("sha256").update(address).digest("hex"),
  postSHA256: createHash("sha256").update(post).digest("hex"),
  laneSHA256: createHash("sha256").update(lane).digest("hex"),
  draftSHA256: createHash("sha256").update(draft).digest("hex"),
  pickerSHA256: createHash("sha256").update(picker).digest("hex"),
  templatesSHA256: createHash("sha256").update(templates).digest("hex"),
  generatedSHA256: createHash("sha256").update(source).digest("hex"),
  output: result.stdout.trim(),
  compileError: compile.stderr + (compile.error?.message ?? ""),
  testError: result.stderr + (result.error?.message ?? ""),
  restoreCoverage: "endpoint-prefix-only; full snapshot and SwiftUI lifecycle not executed",
  nativeBuild: false, device: false, providerCalls: 0,
};
writeFileSync(join(output, "receipt.json"), JSON.stringify(receipt, null, 2));
console.log(JSON.stringify({ ...receipt, evidence: output }));
assert.equal(compile.status, 0, compile.stdout + compile.stderr + (compile.error?.message ?? ""));
if (mode === "normal") {
  assert.equal(result.status, 0, result.stdout + result.stderr + (result.error?.message ?? ""));
} else {
  assert.equal(result.status, 1, `negative control must fail by assertion, not crash: ${result.stdout}${result.stderr}`);
  const expected = mode === "--negative-address" ? "late selection overwrote edit"
    : mode === "--negative-endpoint" ? "old endpoint proceeded after replacement"
    : mode === "--negative-restart" ? "unchanged endpoint did not restart: template"
    : mode === "--negative-transfer" ? "record transfer was treated as manual text editing"
    : "identical-value replacement reused an identity";
  assert(result.stdout.includes(expected), result.stdout);
}
