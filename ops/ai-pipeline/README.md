# Chronicle AI Pipeline (V2)

This folder records the completed V2 stabilization and Quick Marker delivery workflow plus the active post-release maturity backlog. Current local maturity status lives in `status_board.md`, `backlog.yaml`, and `commands/next_command.md`; published release status remains in the repository README and `docs/releases/`.

The two-AI workflow remains available for a future explicitly defined backlog:

- `AI1 Builder`: implements only the command from `commands/next_command.md`.
- `AI2 QA Commander`: runs baseline checks, updates failures/status/report, then dispatches next command.

## Workflow

1. Run baseline:
   - `ops/ai-pipeline/scripts/run_baseline_and_extract.sh`
2. Update and review:
   - `failures/open_failures.yaml`
   - `baseline/test_baseline.md`
   - `status_board.md`
   - `reports/cycle-<N>.md`
3. Dispatch next task:
   - write `commands/next_command.md`
   - enforce highest-priority-open-failure rule
   - direct-dispatch to Codex:
     - `ops/ai-pipeline/scripts/dispatch_to_codex.sh`

## Artifacts

- Persistent artifacts are tracked in git (backlog, status, command, reports, failures, baseline summary).
- Raw per-run logs are written to `baseline/runs/` and intentionally git-ignored.

## Stage Gate

- Feature track remains blocked while any blocking stabilization failure is open.
- Unlock condition is defined in `backlog.yaml` (`STAB-001`, `STAB-002`, `STAB-003` all done).
- The original V2 backlog is complete. Newly scoped maturity and trusted-distribution tasks now follow it; do not reuse the historical `FEAT-001` command.
