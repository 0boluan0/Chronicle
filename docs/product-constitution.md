# Chronicle product constitution

Chronicle is a fully offline macOS automatic work log. It turns application and explicitly permitted window-level activity into auditable work blocks so people can review a day or week without reconstructing it from memory.

## Non-negotiable shape

- Single-user, native macOS software with no account requirement.
- The encrypted local Chronicle archive is the source of truth.
- Users can create a complete passphrase-protected portable archive for recovery on another Mac; Chronicle never stores the passphrase, and portability does not introduce sync or a remote service.
- Activity data never leaves the Mac; there is no remote telemetry, cloud sync, remote AI, or team monitoring.
- Activity evidence supports work blocks but never claims to know the user's goal or productivity.
- Work blocks, user-authored Notes, and completed review snapshots are the core domain. A completed snapshot is immutable; already reviewed history is not silently rebuilt from live activity or live Notes.
- Window titles are captured only for applications the user explicitly allows. App-level capture remains a useful privacy-degraded mode.
- The menu bar is a light controller. Review, history, notes, insights, and integrations belong in the main window.
- Export is optional and independent of review. Markdown integration is one way and modifies only a clearly delimited managed block. The reviewed projection owns canonical `YYYY-MM-DD.md` / `daily-YYYY-MM-DD`; template-based daily reports use `YYYY-MM-DD-report.md` / `report-daily-YYYY-MM-DD` and never share that namespace.
- Insights describe patterns; they do not score, rank, coach, or judge the user.
- Every actionable Insights claim must remain traceable to the recorded work blocks in Timeline; labels such as “long block” or “transition hotspot” describe explicit duration and adjacency thresholds, not inferred focus or intent.

## Product hierarchy

1. **Pending Review** — the default destination, grouped by day from the latest checkpoint onward.
2. **Timeline** — searchable work-block and frozen-context history; raw activity appears only as expandable evidence.
3. **Notes** — editable user-authored point/interval notes and manual work blocks. Editing or deleting a live Note never rewrites a saved review.
4. **Insights** — descriptive time, distribution, switching, and trend views.
5. **Export & Integrations** — formats, templates, folders, and export history.

## Review contract

A review may correct titles, tags, boundaries, splits, and merges; an overall review note and categories remain optional. Pending Review presents every point Note inside the half-open review range and every overlapping interval Note. Completing a review atomically copies the effective work blocks and that exact visible Note set into an immutable snapshot before advancing the checkpoint. A Note-only range is reviewable. If a visible work block or Note changes after preview, completion must refresh instead of silently confirming unseen content. Unreviewed blocks may be regenerated transparently; reviewed blocks require an explicit preview and re-review flow. Review revisions inherit frozen Notes without consulting the mutable Notes Library, and legacy snapshots remain explicitly “Notes unknown” rather than being backfilled. The user may delete raw evidence for a reviewed range after a warning, while the review snapshot and its frozen Notes remain available.

## Community boundary

Chronicle is an open-source, personal-origin community project licensed under the root MIT License. Community priorities are welcome inside this constitution; requests that turn it into cloud project management, employee monitoring, team analytics, or productivity scoring are out of scope.
