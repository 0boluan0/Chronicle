# Chronicle UI Architecture

Chronicle opens on Overview. Product boundaries are defined by [docs/product-constitution.md](docs/product-constitution.md), domain terms by [CONTEXT.md](CONTEXT.md), and durable product decisions by [docs/adr](docs/adr).

## Application shell

Chronicle is a native macOS SwiftUI application with AppKit integration where the platform requires it.

- `AppDelegate` owns the menu-bar status item, transient controller popover, tracking lifecycle, and AppKit menus.
- SwiftUI window scenes provide the main window, Settings, onboarding, and quick capture.
- `AppWindowRouter` is the single routing boundary for opening those surfaces.
- `AppActivationCoordinator` changes the activation policy dynamically: Chronicle behaves as a menu-bar accessory when no standard window is visible and presents a Dock presence while a standard window is open.
- Window sizes, restoration, and localized titles are centralized in `AppWindowScenes.swift`.

The menu bar shows today’s study total, recording status, pending reviews and quick actions. A single click on the total opens Overview.

## Primary information architecture

The main window uses a `NavigationSplitView` with six destinations. Keyboard shortcuts run from ⌘0 to ⌘5.

1. **[Overview](docs/time-estimates.md)** — the default view with daily learning, deep work, activity categories, subjects, time by period, source intervals, corrections and report notes.
2. **Pending Review** — optional review of proposed work blocks after the latest checkpoint. Users may correct titles, tags, boundaries, splits, and merges before completing an immutable review snapshot.
3. **Timeline** — searchable reviewed work-block history. Raw activity is subordinate, expandable evidence.
4. **Notes** — point notes, interval notes, manual work blocks, and note history.
5. **Work Patterns** — descriptive time, distribution, switching, and trend views. It does not score or judge the user.
6. **Export** — one-way Markdown/CSV export, managed-block settings, destinations, and export history.

The corresponding view boundaries are `TimeOverviewView`, `PendingReviewView`, `WorkBlockTimelineView`, `NotesLibraryView`, `WorkBlockInsightsView`, and `ExportIntegrationsView`. `DashboardView` is the main-window container for these six destinations.

## Secondary surfaces

### Quick capture

`QuickMarkerPanelView` and `QuickMarkerEntryView` support point notes, interval notes, and manual work blocks. Quick capture is reachable from the menu bar, app commands, and the main-window toolbar.

### Settings

`PreferencesView` uses a sidebar with General, Privacy, Categories, and Support. Debug-only controls may appear in development builds. Settings holds collection policy, the window-title allowlist, local counters, app/tag classification, archive health, diagnostics, and destructive data controls. The Export page owns file destinations and templates.

### Onboarding

`OnboardingView` explains local ownership, tracking, optional login launch, window-title permission and the automatic overview. Explain Accessibility access when the user chooses to record window titles for specific apps.

## Interaction and content rules

- Separate observed **Activity Evidence** from user-confirmed **Work Blocks** in labels and hierarchy.
- Keep Pending Review usable without requiring notes, tags, or export.
- Treat a completed review snapshot as immutable. Revision must be an explicit preview-and-re-review flow.
- Show raw evidence as supporting detail, never as a claim about intent or productivity.
- Capture window titles only for applications on the explicit allowlist. App names and timing are the default.
- Make export state and partial success visible, but never make review completion depend on export.
- Keep managed Markdown ownership explicit and warn that files outside the Chronicle archive are plaintext.
- Surface archive startup failures with a retry/recovery path. Never replace an unreadable archive with an empty UI state.
- Use confirmation for destructive actions, especially raw-evidence deletion and archive wipe.

## Visual and accessibility system

### Start with the time

[Overview](Chronicle/Views/Time/TimeBreakdown.swift) gives study and practice the largest numerals. Project work and the combined total share the same baseline. Smaller units stay attached to their numbers. The dark blue field and sunrise frame the time. Decoration stays clear of the figures and outside the accessibility tree.

The chart and lists use the same category order and colors. [TimeTrend](Chronicle/Views/Time/TimeTrend.swift) gives each bar a description with its period, total and breakdown. Hover and accessibility use the same text. With Differentiate Without Color, patterns distinguish categories. The leading totals overlap, so the chart stacks the individual activities only.

### Use space to show relationships

[DesignSystem](Chronicle/DesignSystem/DesignSystem.swift) owns colors for both appearances, type, spacing and status treatments. [PageComponents](Chronicle/DesignSystem/PageComponents.swift) holds the shared sidebar, heading, search field, empty state and adaptive layouts. Use a divider between adjacent groups. Reserve a background for a selection, a related set of controls or an important status.

The app icon, the sunrise and the menu bar use the same open arc or amber dot. The menu uses a monochrome template at 18 points so macOS can adjust its contrast.

### Write for the next action

In English and Simplified Chinese, use the same name for a destination in the sidebar, menu, button and help text. Use a verb for an action. For an empty list, explain what will appear and when. For an error, say what was saved and how to continue. Keep the consequences of replacement or deletion next to the confirmation.

Allow labels to wrap and actions to move to another row in a narrow window. Preserve native keyboard controls, stable accessibility identifiers and readable labels. Keep fixed action groups eager so assistive tools can discover every child. Give report headings and paragraphs their own place in the reading order.

## State and service boundaries

- `AppState` exposes user-visible runtime and preference state.
- `DatabaseService` and its domain extensions own SQLCipher-backed persistence; views do not bypass that boundary.
- `TimeEstimate`, `TimeClassifier` and `TimeContext` classify retained activity independently of the optional review workflow.
- `WorkBlockBuilder`, `WorkBlockProjectionService`, and `ReviewCompletionService` implement the evidence → work-block → review-snapshot flow.
- `ReportService`, `ReviewMarkdownExportService`, and `CoordinatedFileWriter` implement ordinary and reviewed exports.
- Notifications refresh UI after tracking, projection, review, or archive-recovery events.

The encrypted Chronicle archive is authoritative. UI state may cache or project archive data, but exported files and view-local state must not become an alternative source of truth.

## Verification

- Run unit tests with `./script/run_unit_tests.sh`.
- Run the bilingual public UI path with `./script/run_ui_smoke.sh all`.
- Run the full bilingual suite on disposable Macs with `gh workflow run ci.yml --ref <branch> -f run_ui_smoke=true -f ui_smoke_scope=full`. The equivalent `./script/run_ui_smoke.sh full` requires a dedicated GUI session. XCTest takes control of input during UI automation.

For targeted checks on both hosted Macs, dispatch the same workflow with `-f ui_smoke_scope=focused -f "focus_tests=testTimeOverviewSmoke testProductionLikeRuntimeReviewJourney"`. Only shared tests in the UI manifest are accepted. Focused artifacts are kept separate from release evidence.

The UI runner uses isolated Application Support, export, database-key, and preferences fixtures. Passing a build-only check is not equivalent to passing runtime UI automation.
