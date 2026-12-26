# Chronicle UI Architecture

Chronicle opens on Overview. Product boundaries are defined by [docs/product-constitution.md](docs/product-constitution.md), domain terms by [CONTEXT.md](CONTEXT.md), and durable product decisions by [docs/adr](docs/adr).

## Application shell

Chronicle is a native macOS SwiftUI application with AppKit integration where the platform requires it.

- `AppDelegate` owns the menu-bar status item, transient controller popover, tracking lifecycle, and AppKit menus.
- SwiftUI window scenes provide the main window, Settings, onboarding, and quick capture.
- `AppWindowRouter` is the single routing boundary for opening those surfaces.
- `AppActivationCoordinator` changes the activation policy dynamically: Chronicle behaves as a menu-bar accessory when no standard window is visible and presents a Dock presence while a standard window is open.
- Window sizes, restoration, and localized titles are centralized in `AppWindowScenes.swift`. Keep first-open frames inside the screen’s visible area. Preserve a user’s saved frame.

The menu bar shows today’s study total, recording status, pending reviews and quick actions. A single click on the total opens Overview.

## Primary information architecture

The main window uses a `NavigationSplitView` with six destinations. Keyboard shortcuts run from ⌘0 to ⌘5. The main window and Settings share [JournalSidebar](Chronicle/DesignSystem/JournalSidebar.swift). Arrow keys and clicks use the same navigation request so an unsaved edit can still stop a transition.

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

### Read the day in order

[Overview](Chronicle/Views/Time/TimeBreakdown.swift) starts with the time spent studying and practicing. Smaller units stay attached to the numbers. Project time and Combined sit below the main figure and wrap when the window narrows. [LakeScene](Chronicle/DesignSystem/LakeScene.swift) keeps its own space on the right. When long annual totals need the space, the numbers take priority. The same scene appears in setup and in the menu bar, with a separate image for Dark Mode.

[TimeTrend](Chronicle/Views/Time/TimeTrend.swift) sits directly below the totals. Daily bars reach one hour and other ranges use their largest bucket. An interval too short to draw at scale gets a dot. An empty period has no mark. Hover and VoiceOver give the full period, total and category breakdown. With Differentiate Without Color, charts and legends share distinct patterns.

[TimePairLayout](Chronicle/Views/Time/TimePairLayout.swift) measures the translated legend before placing the lists side by side or in a single column. Every course bar uses the same scale and the same width for the duration column. Its full length represents Combined. The strip beside Recorded divides all recorded time, including idle time. Select it for the full list.

[TimeEmphasis](Chronicle/Views/Time/TimeEmphasis.swift) highlights the categories that a total opens. It shares the filter with the record sheet. Pointer and keyboard focus affect only the marks. Preserve text, scale and button bounds, including on mixed subjects. Suppress transitions when Reduce Motion is on.

### Follow an entry through the journal

[Records](Chronicle/Views/Time/TimeRecordsView.swift) groups intervals by date and aligns their times, names and durations. Show seconds for short visits, the next date across midnight and the offset when two local times could mean different instants. Keep a matching window title selectable once. A name edited by the user keeps its spelling.

[JournalRows](Chronicle/DesignSystem/JournalRows.swift) shares date dividers, time labels and writing surfaces across Timeline, Pending Review, Notes and Quick Capture. Reserve a filled row for the entry in focus. Keep a visible focus ring around the editor. Use the small book, watch, postcards or telescope to identify empty pages without taking space away from records.

Keep related controls together on a continuous page. Use `JournalSection` for a new topic, `JournalCount` for a short count and `MetadataLine` to move whole labels and controls to the next line. `AdaptiveRow` changes placement without replacing the underlying fields. In the report editor, move the preset preview below the template as space runs out. Preserve the native text view and selection throughout.

### Color, type and controls

[DesignSystem](Chronicle/DesignSystem/DesignSystem.swift) defines type, surface colors and status tones for both appearances. Serif type introduces a page or a total. Use the system sans serif for lists, units and controls. Align changing times with monospaced digits. A tinted text label and a prominent button with a white label need different colors in Dark Mode. Use `StatusTone.color` for the former and `StatusTone.buttonFill` for the latter.

[PageComponents](Chronicle/DesignSystem/PageComponents.swift) holds shared page headings, search fields, empty states and adaptive layouts. Preserve native focus, keyboard actions and labels when rows wrap. Decorative art stays outside the accessibility tree. The menu bar uses an 18-point template icon so macOS can adjust its contrast.

The Dock and Finder use [Journal.icon](Chronicle/Journal.icon/icon.json). Icon Composer fills the mask with the lake illustration. Keep its [source](Chronicle/Journal.icon/Assets/Reflection.png) in sync with the [1,024 px artwork](Chronicle/Assets.xcassets/Journal.appiconset/Journal-1024.png) in the legacy catalog. The sidebar uses the compiled `Journal.icns` directly. When reviewing a new icon, check the built app at 48 and 64 points as well as the full-size artwork. A second background around the mark is easiest to spot at those sizes.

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

The UI runner isolates Application Support, exports, the database key and preferences. The English plan uses Dark Mode and Simplified Chinese uses Light Mode in the test app only. The offscreen layout tests in [TimeEstimateTests](ChronicleTests/TimeEstimateTests.swift) also render both languages in both appearances. Check captures at full size, including a sparse day, a small window and four-digit annual totals.
