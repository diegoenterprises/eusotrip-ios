# Posting location ownership

Task1; OPEN. Previous goal turn was progress: it recovered deeper unintegrated posting work, checkpointed notification revision repair and identified source-backed country/location gaps. This continuation repairs native endpoint ownership without changing the full production goal.

## Source isolation and pre-mortem

Original Desktop and capture worktrees remain untouched. This sparse worktree is not a runnable combined app or a replacement for native production integration. Recovery commit 6635f8b preserved exact current Desktop 204/HereAddressField bytes; f68da4d added exact current 250 bytes. Their base is native HEAD 68de2a9d. Only the later repair delta may be integrated after dependency/owner review; do not replay the old ancestor branch or treat recovery commits as complete integration.

Original SHA-256: 204 `63b668d3410b86867f7897be6c179b2fc82612f5b9c6df924930b2302c5b0722`; HereAddressField `0eed4bebb948c8211ba42b1ad963a3fbbfa44141e28e2665055dc99c485c5931`; 250 `303180a35cee9dd4f338ca5bb07f944f8c0356a7f838b58bb6911ec7708c5649`.

Pre-mortem: a cancelled provider can still return; old success, failure or cleanup cannot mutate a newer selection, even if the text returns to its earlier value. A closure must read live country authority, not the country captured in an obsolete SwiftUI view value. User country changes must synchronously invalidate the selected endpoint without destroying valid draft restoration or atomic endpoint swaps. Template country absence stays unselected. A failed suggestion confirmation must not retain a confirmed-looking coordinate. Teardown invalidates work. Existing policy receipts, industry/classification, detention and draft-resume contracts remain intact.

## Verification boundary

The new host harness compiles the exact changed behavior methods from current isolated source using Swift 6 strict concurrency. SwiftUI property storage and HERE/API responses are test adapters; no application, simulator or provider is launched. It must exercise deliberate late callbacks and a negative mutation of each ownership gate. Source wiring and parser checks supplement behavioral tests, not replace native typecheck/runtime acceptance.

Full app integration/build, browser parity, current-country reverse-geocode confirmation, complete corridor/subdivision policy binding, actual policy corpus and physical device acceptance remain OPEN. The current HereGeocodingClient can still produce a coordinate without confirmed country evidence; this repair does not call finite coordinates proof of jurisdiction. No release, schema mutation or production posting is authorized by these tests.

## First repair checkpoint: 366fee0

- Shared address queries/selections capture a request UUID, exact text and live country getters before awaiting. The declared ISO country is independent of the optional HERE alpha-3 filter, so two unsupported filters cannot conceal a country change. Old results/errors cannot overwrite a newer request; cleanup can retire only its matching UUID. Typed edits invalidate the prior pin synchronously. An unavailable confirming result retains editable text without a confirmed-looking coordinate. External same-label pin replacement is not closed; see composition findings below.
- Both posting callers supply live country getters. A user country change in 204 clears only that endpoint's address, coordinates and subdivision; template application restores an explicit supported country or leaves it unselected. Nine HERE country filters replace the old US/CA/MX-only mapping.
- Endpoint verification captures both coordinate pairs before its first await and checks admission before calling the provider. Its owner includes mode, both countries, text and coordinates. Teardown invalidates it; templates, restored drafts, swaps and reappearance explicitly restart eligible work even if observed field values did not change. Missing/invalid declared countries cannot start verification. Restored subdivisions are cleared pending re-verification.
- The independent reviewer found a selection-to-edit ABA gap plus country-only restore and identical-template/reappearance restart gaps in the initial patch. Added the ABA regression before fixing it: runner exit 1, tool receipt `84711f`, assertion `selection-to-edit ABA retained the selected pin`. The earlier 23-case pass was insufficient and is superseded.
- Further tests first reproduced cancelled-before-admission work calling a provider (`0686a2`, `run-FVo2yu`) and a changed declared country hidden by a nil HERE filter (`8e4c1d`, `run-Dz5qcz`). Both had compile exit 0 and test/runner exit 1 before fixes and are now covered by the passing suite.
- Current normal run: 37 host cases, compile exit 0 and test exit 0, receipt `83ee66`; evidence `/Users/diegousoro/worktrees/.qa-posting-location-20260908/run-Sk2Wpn/receipt.json`. Earlier 23/33/34/35/36-case passes are superseded.
- Negative controls remove the address ownership gate, endpoint ownership gate, and template restart respectively. Each compiled exit 0 and the test executable failed its intended assertion exit 1; the negative-control runner exited 0. Receipts `f0267b`, `1d5442`, `aa0156`; evidence directories `run-q4Dsj0`, `run-YZWz9z`, `run-hxGuzj` under the same QA root. These failures demonstrate test sensitivity, not application failures.
- Three changed Swift sources parsed exit 0 (`ca5dff`). Parsing is not native SwiftUI typechecking. The strict Swift 6 host runner uses fixture providers, property-storage adapters, extracted methods/observer bodies, and only the endpoint prefix of snapshot restoration. It does not execute the full snapshot, SwiftUI lifecycle, authenticated API, real HERE responses, simulator or device.

Current test freeze: HereAddressField `27f54294fba9bbaab4a9f2903d714d77419b14eabbb79bffc896eed41375e893`; 204 `1c00675677dc54b79290c36e5b457a781454e5c9c0f9bd07b5d1854fdf71a32c`; 250 `4451166ab2d249e7f6dadfcf372dfab7e62a4b57b940f03e09172610f2bb48f9`. Rerun the gates if these bytes change. Original Desktop 204/HereAddressField/250 hashes still match recovery; shared PostLoadDraft remains `702475756c7024cbb6586dbea734d9028a5f3ca4874dbbf26bb968487952cde2` (correct-path check `641e9e`; an earlier Models-path check returned no such file, not a hash failure).

## Composition findings at 366fee0

Independent re-review identified a regression in an interim attempt to reject all in-flight coordinate changes. The parent wizard legitimately populates coordinates in the background; comparing those raw bindings suppressed the user's explicit selection and suggestions. Reproduced RED (`2f236f`, `run-MA1274`), then removed that newly added equality guard. Two passing host cases now cover background endpoint writes competing with selection and autocomplete. UUID/text/declared-country ownership remains. The prior same-label external-pin fixture (`29c8c1`, `run-e1j6jU`) could not distinguish a true restored record from those background writes, so its assumed precedence is not accepted as product proof. This gap needs an explicit parent/child mutation-ownership contract, not value-based guessing.

The reviewer also identified pre-existing changed-text restore/swap behavior: the child's external text observer can clear transferred coordinates because it cannot distinguish record transfer from text editing. The actual changed-text SwiftUI composition remains OPEN despite the method-level restore/swap tests. Identical-value replacement ABA also needs explicit record ownership. Do not mark native draft/selection integration accepted or promote this sparse tree. Next integration work must preserve plain external edits while separating draft/template/swap authority, user selection, and background geocoding, including the shared PostLoadDraft owner.

Final independent narrow review confirmed the interim P1 guard was removed, all three source freeze hashes matched, and no new finding arose from that check. P2 transfer/same-label limitations remain. The reviewer did not rerun the tests or perform native acceptance. Staged whitespace gate passed exit 0 (`a8da06`).

The design lane requested exact animation sources for a bounded Fable5.1 anatomy/motion brief. Task1 saved `/Users/diegousoro/Desktop/_the_oath_reports/_THE_OATH_2026-09-08_POST_LOAD_ANIMATION_DESIGN_HANDOFF.md`; thread messaging returned unavailable. No delivered-message or animation-work claim is made. No animation/wizard presentation asset was changed by this location repair.

## Transfer ownership continuation

Previous goal turn: progress, with repair `366fee07ff24381c7499dccceb0bcebac9b31b6b` pushed. This continuation closes the two known transfer issues at the source/host-composition tier, not at native/device or full jurisdiction tier. The full Task1 production goal remains ACTIVE.

Recovery-only commit `2bf56ba3` preserves the current dirty shared PostLoadDraft before repair. Its SHA-256 matched Desktop `702475756c7024cbb6586dbea734d9028a5f3ca4874dbbf26bb968487952cde2`. The additional 256/259 source snapshots matched `aee9a24926aec991590739f10b98db35e0549e6b5b22f83fe6949a30c02aba56` / `e8bd246cbd40930e335e4e30597bfd95239fb8ec6788e454c1f4d6963870af13`. Original Desktop files/indexes were not edited. Integration must take the reviewed repair deltas after `f68da4d` and `2bf56ba3`, not wholesale replay either recovery commit or this sparse tree.

The new regression first reproduced changed-text record transfer being treated as manual editing: compile 0, test/runner 1, `07b6e4`, evidence `run-MsJohY`. The repair introduces explicit whole-record replacement identities. They advance for local/server draft restore, template application, swap, classified-document endpoint replacement, reset and country/mode clearing, never for a background geocoder fix. Shared `replaceOrigin` / `replaceDestination` helpers clear old coordinates when the replacement carries text only. Missing server/template country evidence becomes unselected rather than inheriting a previous draft's declaration.

HereAddressField compares a live structured input context containing the replacement ID and both country identities. It synchronizes that context before user edits/selections and on either observer order. A tagged replacement preserves transferred coordinates; an ordinary text edit still clears an obsolete pin. An identical-value replacement or replacement ABA rejects an older callback even before observers run. The main endpoint resolver also includes both replacement identities. Newer selections are not cancelled by an already-consumed deferred context observer.

Focused verification on the frozen six-file patch:

- `node scripts/verify-posting-location-ownership.mjs`: 52 cases, strict Swift 6 compile 0, test 0, tool receipt `77f767`, evidence `run-jz5JDP/receipt.json`.
- Five negative-control modes: address ownership (`fba139`, `run-ZHTAei`), endpoint ownership (`1f2e23`, `run-dHZBAG`), explicit restart (`68fc6a`, `run-U3vMzr`), replacement context (`66612d`, `run-vsV65w`), and shared replacement writer (`69ae2e`, `run-Rts9Jx`). Every mutated executable failed the intended assertion with exit 1; every negative-control runner exited 0. All compiled with exit 0. The QA root is `/Users/diegousoro/worktrees/.qa-posting-location-20260908`.
- Six Swift source parser check: exit 0, `eee656`. `git diff --check`: exit 0, `f60d3b`.
- Independent read-only review by Mendel found no actionable issue in the six-file patch. It confirmed both observer orders, synchronous input before observers, identical-value replacement ABA, all scoped replacement writers and no background-geocoder identity advancement. It did not execute tests or perform native acceptance.

The host harness now connects parent storage bindings to the shared field and executes actual extracted restore/swap/template/replacement methods. It explicitly tests background fix versus user selection, both observer orders, partial templates, exact same-value/ABA replacements, missing-country server restore, text-only picker/template clearing, reset, manual input before observers and selection before observers. SwiftUI storage, Combine publication, real provider/API calls, complete server/local snapshot hydration, app navigation and physical runtime remain outside this harness. Restore/reset prefixes are identified as partial coverage in every receipt. The negative controls prove regression sensitivity, not production readiness.

Current source SHA-256:

| File | SHA-256 |
| --- | --- |
| HereAddressField.swift | `09892cc2ae949dca288e298abf6865cc84dfb3830204397313f8d0ac10e971f2` |
| 204_ShipperPostLoad.swift | `0c33795ced2be10beb104e3f2f34c06409d1399c22fb6925c20756dfdddc23d5` |
| 250_PostLoadStep1Lane.swift | `5f666f35d005d950f25eb33fe2bc75befa40d60faac332da5d5dedce61e29754` |
| PostLoadDraft.swift | `f59840f341e4ee73ec6f54c61c73cdd294628185ad92202545e0fcb56df6f55c` |
| 256_PostLoadAddressPicker.swift | `be6b7eee664b0b72466542d185792b14236284e178a64f7a01d1889ea3476a51` |
| 259_PostLoadTemplates.swift | `0599bca09d9de812454c25406da6c4cc68c3cf8f7688e445fdb24fa703f04725` |

Remaining integration gates: the replacement invariant is caller-enforced because endpoint properties remain individually writable; verify all future writers and native scheduling against this contract. The older saved-address/template screens still need their actual API/decoder and complete workflow acceptance; this repair changes their endpoint writes, not their service contract or design. The broader existing country/lifecycle and draft-resume scripts were inspected but not run against an incomplete or stale sparse dependency estate. Their checks are source assertions, not native/device proof. No SwiftUI app build, simulator, production mutation, archive or deployment was performed by Task1. A sibling capture-tree Xcode process was observed while host checks ran; it was not stopped, restarted or treated as this repair's build evidence.

Next product work remains one server-owned country/coordinate/corridor/policy contract across native and web create writers; actual subdivision and intermediate/transit context; missing/stale/conflicting evidence refusals; authenticated commit, SQL persistence and reopened-load proof. Newer policy, pricing, industry, mode, compliance and draft-resume work must be integrated without discarding it. No country-law completeness is inferred from a selector or these tests.
