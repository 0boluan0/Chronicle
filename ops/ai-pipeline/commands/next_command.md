# Tasks JOURNEY-001 + ERASE-001 + REC-001 + RUNTIME-001 — Full-Xcode Verification

## Objective

Execute the immutable reviewed-Notes journey, archive-output wipe barrier regressions, pre-Defaults recovery, and production-like capture journeys under a full Xcode environment, then bind the results to one unchanged source state.

## Why This Is Next

All four journeys are implemented with supplemental local gates, but Command Line Tools cannot load XCTest or run XCUI. None can close until the exact unit and bilingual release plans execute against the current source.

## Scope

- Select a full Xcode developer directory with XCTest and macOS UI-testing support.
- Run `./script/run_unit_tests.sh` and require all `465` declared tests to execute and pass.
- Require the JOURNEY-001 coverage embedded in existing tests:
  - `testReviewCompletionFailureDoesNotAdvanceCheckpoint`
  - `testCompleteReviewFreezesEffectiveSnapshotAndAdvancesCheckpointAtomically`
  - `testCompleteReviewRejectsInboxChangedAfterPreviewWithoutAdvancingCheckpoint`
  - `testReviewRevisionPreviewCommitPreservesAncestorAndSupportsSplitMerge`
  - `testReviewedTagMeaningSurvivesRenameAndDeletionInSnapshotHistoryAndMarkdown`
  - `testPortableArchiveRoundTripUsesPassphraseAndNewDeviceKey`
- Require the ERASE-001 regressions:
  - `testArchiveWipeAtomicallyTakesOverOutputLeasesDefersQuitAndAllowsOnlyRetry`
  - `testReportCSVCommitWindowDrainsBeforeWipeAndRejectsNewExports`
  - `testFeedbackCancellationDrainsWriterLeaseBeforeWipeAndStaleDiagnosticsCannotRecreateOutput`
- Run `./script/run_ui_smoke.sh full` without editing release inputs during execution.
- Require 24 English and 24 Simplified Chinese tests, including:
  - `testArchiveStartupFailureRecoverySurfaceSmoke`
  - `testProductionLikeRuntimeReviewJourney`
  - `testPendingReviewCaptureFailureEmptyStateSmoke`
- Preserve the `.xcresult` bundles and record their source commit/fingerprint with the release evidence.
- Re-run `REQUIRE_CLT_RUNTIME_SMOKE=1 ./script/run_release_preflight.sh` against the same unchanged source.

## Acceptance

- Unit execution reports exactly `465/465` passed tests with no failures, skips, or expected failures.
- JOURNEY-001 proves note-only review, stale-preview rejection, immutable revision/Timeline/Markdown copies, optimistic live editing, live deletion retention, portable migration compatibility, and bilingual restart persistence.
- ERASE-001 proves that wipe closes all new archive-output admission, drains final commits and queued cancellation cleanup, atomically takes the wipe lease, defers Quit, and prevents stale feedback work from recreating output.
- Both full-language UI plans report exactly 24 passed tests and no SwiftUI runtime warnings.
- REC-001 proves four recovery actions before AppState/Defaults surfaces exist, a strict diagnostics JSON allowlist with no private sentinel, safe invalid-archive rejection, a still-blocked retry, and real Quit termination.
- RUNTIME-001 proves exact capture/self RawEvents, a closed Activity, projected Pending Review work, completed Timeline review, relaunch persistence, and truthful failure recovery with no recording claim.
- Commenting any reviewed-Notes, erase, recovery, or runtime test, persistence boundary, query, fixture wiring, bilingual invocation, or language wiring makes release preflight or guard fixtures fail closed.
- The final source-bound CLT receipt and receipt-required preflight remain current after XCTest and UI execution.

## Out of Scope

- Signing, notarization, or publication
- Accessing real foreground-app or window-title data in tests
- Marking JOURNEY-001, ERASE-001, REC-001, or RUNTIME-001 done from source parsing or CLT evidence alone
