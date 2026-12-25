# Chronicle AI Pipeline Status Board

Updated: 2026-08-08

## Now

- Stage: `Post-release Maturity / Next Trusted Release Hardening`
- Active Task: `JOURNEY-001 — Freeze Notes from Pending Review through Timeline and reviewed export`
- Current Source of Truth: this board, `backlog.yaml`, and the fresh source-bound CLT receipt under `build/clt-runtime-smoke/`
- Latest Local Evidence: JOURNEY-001 production, migration, Notes Library, Timeline, reviewed-Markdown, unit-test, bilingual XCUI, and fail-closed guard wiring are implemented; all production and test Swift sources parse, the full release-guard mutation suite passes, and a fresh receipt-bound `46/46` CLT runtime smoke plus receipt-required release preflight pass for `114` production sources and `465` declared XCTest methods without claiming to execute XCTest
- Candidate State: local `main` remains at `b7b076e` with a dirty user-owned worktree and no remote/upstream. No current local change is an immutable release candidate.

## Blocked

- `CAND-001`: candidate scope cannot be committed, tagged, or published safely until the user-owned dirty worktree is reviewed and the intended remote/publication authority is configured.
- `DIST-001`: trusted public distribution requires a full Xcode release environment, Apple Developer ID credentials, notarization access, the release public key, and clean-account Gatekeeper verification.
- Authoritative release gates unavailable in the current Command Line Tools environment: XCTest execution (`0/465` executed here), bilingual `24 + 24` release UI execution (`0/48` executed here), Release Analyze, DMG dry-run, and a current previous-release upgrade drill.

## In Verification

- `JOURNEY-001` treats point and interval Notes as first-class Pending Review context, re-reads the exact visible set inside the completion transaction, and supports valid note-only reviews
- Completed reviews freeze Note kind, source identity, original and visible bounds, order, and text in `ReviewSnapshotNotes`; revisions copy only the immutable parent set, while Timeline and reviewed Markdown read current-leaf frozen rows rather than mutable Notes Library rows
- Notes Library now supports optimistic point/interval editing, saved-review reference badges, departure protection, and explicit edit/delete copy explaining that saved reviews remain unchanged; deleting reviewed raw evidence also preserves frozen Note context
- Migration 13 is additive: legacy snapshots remain explicitly unknown instead of being reconstructed from mutable Notes, older portable archives remain accepted, and an archive that claims migration 13 must contain both schema additions
- Existing focused tests now cover note-only review, stale add/edit/delete rejection, optimistic edit failures, revision inheritance, live deletion, Markdown escaping, portable migration compatibility, and bilingual edit/delete/relaunch behavior without increasing the 465-test inventory
- `ERASE-001` closes ordinary archive-output admission as soon as wipe is accepted, drains report, reviewed-Markdown, diagnostics, telemetry, and feedback-bundle leases, then promotes wipe under the same coordinator lock so no new plaintext output can enter between drain and deletion
- Output leases cover final file commits, history callbacks, user completion delivery, and queued feedback cancellation cleanup; a failed wipe keeps ordinary output admission terminally closed while allowing only an idle wipe retry
- Three deterministic XCTest regressions cover atomic handoff and Quit ordering, a blocked CSV commit/completion window, and feedback cancellation after the writer passes its active-ID check. The persisted-wipe suite also submits an idempotent retry synchronously from the failure completion. They are declared but require full Xcode execution
- The fresh 46-case CLT receipt and receipt-required release preflight pass, including duplicate/live wipe rejection, terminal Quit drain, completion-held output leases, ERASE source mutations, bilingual localization parity, and exact 465-test inventory checks
- `REC-001` now presents a dedicated bilingual recovery window before AppState or Chronicle defaults are initialized, with Retry, minimal diagnostics export, conditionally safe portable-archive recovery, and Quit
- Startup diagnostics have a fixed metadata/context schema, omit private paths and activity content, create only a new owner-only file, and reject existing or symbolic-link destinations
- Portable recovery is offered only after fresh wipe-intent and lifecycle-lock checks; inspection and installation retain source binding and receipt authority, and success forces process termination
- The shared bilingual journey exercises the real production-like pre-Defaults failure, all four actions, safe JSON, invalid-archive rejection, blocked retry, absence of post-Defaults surfaces, and actual Quit; full Xcode execution remains outstanding
- `RUNTIME-001` implementation is locally complete: a fixed allowlist enables real archive/defaults/runtime ordering only inside an exact ChronicleUITests workspace, while SQLCipher walks from the user-home authority and rejects linked child paths
- NSWorkspace and the deterministic provider share one foreground-observation ingest, pause is checked before any AX title read, and the production-like process applies real aggregation/pause/compaction configuration without registering NSWorkspace, idle, AX, or global-hot-key producers
- The success gate now proves exact editor/self RawEvents, a 60-second closed Activity, inferred WorkBlock projection, live Pending Review, immutable review completion, Timeline handoff, full first-process exit, and relaunch persistence
- The failure gate injects one fault inside the instrumented RawEvents write path and proves zero RawEvents, Activities, and WorkBlocks plus truthful App Health recovery UI
- Release preflight parses only active Bash manifest entries and active bilingual/language wiring; release guards comment-mutate the runtime test plus all six execution/wiring lines and require every mutation to fail closed
- Final closure still requires the full Xcode `24 + 24` XCUI run on this unchanged source; CLT evidence explicitly does not execute the DEBUG fixture or XCTest

## Done

- Stabilization tasks `STAB-001` through `STAB-003`
- Feature-track unlock and `FEAT-001` Quick Marker v1 end-to-end slice
- `UX-001`: Preferences classification drafts now use one departure contract across top-level and nested navigation, external routes, red-button/programmatic window close, and application quit
- Category and rule snapshots cover new and existing editors; tagging-wizard drafts, presented confirmations, database writes, starter restoration, suggested-rule creation, and recomputation expose dirty/editor/busy state
- Quick Capture, Preferences, and Dashboard application-departure approval is ordered and reversibly prepared; cancellation or a failed Quick Capture commit restores Preferences
- The duplicate SwiftUI Settings scene is removed; one custom Preferences window owns Command-comma routing
- Repeated routes to the active nested Preferences workbench no longer show false discard prompts
- Independent review found no remaining P0/P1 issue in the Preferences departure work
- Notes and report-note drafts remain protected across navigation, window close, and application quit
- Source-bound CLT coverage retains startup ordering, SQLCipher, wipe authority, Pending Review truth, CSV ownership fail-safety, and close-guard semantics

## Metrics

| Metric | Value | Notes |
|---|---:|---|
| cycle_count | 10 | Historical V2 orchestrator cycle count |
| open_failure_records | 0 | From `failures/open_failures.yaml`; maturity backlog items are tracked separately |
| published_release | unsigned | Public `v1.1.0` at `6fb0673`; signing, notarization, stapling, exact-tag UI, and clean-account gates were not claimed |
| current_local_head | `b7b076e` | Dirty `main`; not a candidate |
| current_source_fingerprint | receipt-bound | Read the exact value from the current CLT receipt; do not self-reference it from a fingerprinted status file |
| declared_unit_tests | 465 | Inventory verified; not executed authoritatively in this CLT-only environment |
| clt_runtime_smoke | passed 46/46 | Fresh source-bound receipt covers 114 production sources and records 465 declared, 0 executed XCTest methods |
| debug_production_typecheck | passed | The fresh CLT harness compiles and links all 114 prepared production sources with project concurrency settings and warnings as errors; XCTest remains separate |
| production_like_xcui | implemented / 0 of 48 executed | The existing bilingual journey now includes reviewed Notes edit/delete/frozen-history/relaunch coverage; full Xcode is required for execution |
| startup_recovery_xcui | implemented / 0 of 48 executed | The existing bilingual surface test now contains the real pre-Defaults journey |
| release_preflight | passed | `REQUIRE_CLT_RUNTIME_SMOKE=1`; current 46-case receipt verified; expected non-Final and stale upgrade-attestation warnings remain |
| release_guard_fixtures | passed | Includes JOURNEY-001 model/transaction/query/UI/runtime/localization mutations, ERASE-001 output/lease/AppDelegate mutations, REC-001, UI-plan, source-bound evidence, immutable artifact, signing-evidence, and publication-lock fixtures |
| authoritative_release_gate | blocked | Full Xcode, signing/notarization inputs, immutable candidate, and clean-account validation are unavailable |
