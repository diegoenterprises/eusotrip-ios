# Native Insurance Binding Truth

Task1 repair, September 8, 2026. Not integrated, native-built, visually approved or deployed.

Exact current Desktop native insurance sources were recovered before editing. Recovery commit `61fabc0f34a2d674644d45736162dcb5341ece5c` is distinct from this repair. Parent `ade79090056ade1feaf0cce6bf06517e9d029337` carries separately checkpointed posting work; do not merge the entire branch as one insurance change.

| Source | Recovered SHA-256 |
| --- | --- |
| `EusoTrip/Views/Shipper/297_ShipperCargoInsurance.swift` | `52a4a9675b9298bb210f41e8166ba7662c5f6dc6f419e6618a552f82cb334ef7` |
| `EusoTrip/Views/Rail/606_RailCargoInsurance.swift` | `ba44946d00c1d79d437c8c42833591cd36288dc216b91fc6a56154276e4ef875` |
| `EusoTrip/Views/Vessel/733_VesselCargoInsurance.swift` | `1422b0154337fc07cdb429c70ded0fb639057a2aff49bb42a35f5529170989f5` |

297: historical entries require review, missing currency is explicit, genuine zero is retained, failed history is not empty, purchase responses cannot claim insurance or payment completion. 606: no historical row becomes bound, no synthetic COI/ICC(A), no calculated deductible, non-certifying record export, failed refresh clears the cached basis. 733: declared value starts unentered, no synthetic all-risk/ICC(A)/MET/active certificate labels, certificate failure is distinct from empty, decoded purchase results never imply binding. Existing design compositions are retained, not newly approved.

Backend companion: `/Users/diegousoro/worktrees/eusotrip-insurance-evidence-authority-20260908/INSURANCE_BINDING_TRUTH_20260908.md`. The backend blocks unsupported quote/purchase and returns tenant/actor-scoped non-certifying history. BACKEND FIRST: these clients still call legacy mutations; their copy fixes alone cannot prevent an older backend from charging. Do not deploy native first and describe the safety repair as live.

Verification: `scripts/verify-insurance-binding-native.mjs` parses all three files, then tests extracted current decoder/formatter/certificate logic in a Foundation executable: 13 static guards and 12 host assertions pass. Evidence: `/Users/diegousoro/worktrees/.qa-insurance-evidence-20260908/binding-native-final/native-results.json`. No whole SwiftUI typecheck, simulator, device, Watch, native visual acceptance or archive proof. Independent reviewer rechecked the stale history and certificate error fixes at source level.

Open: shared load insurance admission, issuer binding, currency and mode-specific policy context, document authenticity, primary/excess/exclusions, annual policy fallbacks, all remaining consumers and physical notification proof. Broad backend E6 remains red. Full production goal stays active. No wizard, renderer, Fable asset, source project registration or shared design ownership changed.
