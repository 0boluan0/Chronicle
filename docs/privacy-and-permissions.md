# Chronicle Privacy & Permissions

Chronicle keeps activity data fully offline. Your activity database stays local on your Mac.

This page explains what Chronicle stores, what permissions it may ask for, and how to remove your data.

## What Chronicle stores (locally)

- App sessions (app name + optional bundle ID)
- Idle sessions (when idle detection is enabled)
- Proposed and reviewed work blocks
- Immutable review snapshots and review checkpoints
- Tags, tag rules, and app mappings
- Markers and marker spans (notes you enter)
- Optional window titles (only if you enable window-title capture)
- Export settings (folder bookmarks, templates, last export status)
- Reviewed Markdown export history, including destination paths, success/failure, file counts, and error details

Data lives under Application Support:

- Folder: `~/Library/Application Support/Chronicle`
- Main DB: SQLCipher-encrypted `activity.sqlite`; database pages in its WAL are encrypted, while the SHM side file contains coordination metadata
- Database key: a random 256-bit Keychain item marked `AfterFirstUnlockThisDeviceOnly`; it is cached only in app memory while Chronicle runs and is not synchronized to another device

The encrypted Chronicle archive is the in-app source of truth. An Application Support backup is readable only for the same user on the same Mac while the matching Keychain item is still present. Copying just `activity.sqlite` or the Application Support folder to another Mac is not a supported restore path. For cross-Mac recovery, **Settings → Privacy → Create Portable Archive…** creates a complete passphrase-keyed `.chroniclearchive`; Chronicle does not retain the passphrase. After a portable copy is fully verified and synchronized, Chronicle remembers only its opaque installation/revision identifiers and verification time in local preferences. The Privacy status can therefore say whether newer database content exists, but it does not save or scan for the file path and cannot claim that the copy still exists or that its passphrase remains available.

Restore verifies the selected encrypted archive's password, format, known schema, relationships, SQLCipher integrity, SQLite integrity, and exact encrypted source snapshot before opening or stopping the live database. It shows creation time, history range, and coarse content counts for review; replacement requires a separate acknowledgement and explicit destructive click. Verification, candidate preparation, runtime shutdown, and commit appear as distinct in-progress phases. The destination candidate receives a new random installation identity and is bound to a durable receipt by both that identity and its encrypted SHA-256. Healthy replacement and unavailable recovery share the same owner-only staging, exact-inode claim, formal receipt, atomic install, and restart-convergence path. A healthy archive must reuse the key that opened it. A missing or invalid key is staged separately and is not activated until the formal receipt exists. Pre-formal interruption removes only the exact disposable state; ambiguous or unsafe state fails closed.

The portable archive does not contain Keychain items, and restore preserves current settings and files already exported outside Chronicle. A healthy old database is retained under receipt-owned recovery names until the restored database completes a full normal launch and encrypted identity check; only then are those exact old files removed under an exclusive maintenance lock. Lock contention defers that cleanup without making the validated archive unavailable. When recovery replaces an unreadable local archive, Chronicle retains the prior database and side files for support or rollback until you delete local data.

## Automatic estimates and report notes

Chronicle computes the [time overview](time-estimates.md) locally from retained records. A correction stores a tag and an override in the encrypted archive. Remembering an exact match adds a rule that includes that title. Changing the capture mode does not erase old data or remove rules. The weekly report preview omits raw titles and personal notes, but can include names derived from titles. Copying the preview puts that text on the system clipboard, which may be available to other apps or devices.

Starting at login is optional. Chronicle continues to record while the menu bar app is running. Quit or pause to stop recording. Locking the session or putting the Mac to sleep ends the current observation.

## Startup recovery and diagnostics

If the encrypted archive fails startup validation, Chronicle presents a dedicated recovery window before Chronicle local defaults, AppState, activity capture, or background services are initialized. It offers Retry, Export Startup Diagnostics, Quit, and—only after fresh wipe-intent and lifecycle-lock checks—portable-archive recovery. Startup recovery keeps the portable passphrase only in memory, performs the same read-only inspection and source binding as Privacy restore, requires explicit acknowledgement before replacement, and quits Chronicle after a successful install.

Startup diagnostics use a fixed JSON allowlist: generation time, Chronicle version/build/bundle identifier, macOS version, sandbox status, a safe failure-stage code, attempt count, and available recovery options. They do not contain filesystem paths, usernames, keys, archive content, observed app names, observed application bundle IDs, window titles, notes, or work-block titles. Chronicle creates a new owner-only (`0600`) regular file at the location you choose and refuses an existing entry or symbolic link. Nothing is sent automatically; like every exported diagnostic, the JSON is plaintext and under your control after creation.

## Network behavior

- Chronicle does not sync or upload your database.
- The app can open GitHub release pages when you click "Check for Updates" or "Open Releases Page".
- Those actions hand the URL to your default browser; Chronicle does not fetch release metadata in the background.

## Permissions

### Global Quick Note shortcut

The optional global Quick Note shortcut is registered locally with macOS and does not require Accessibility permission. Chronicle receives only the configured shortcut activation. The recorder in Preferences → General listens for the next shortcut combination only while its “Press shortcut…” state is visible; it does not store subsequent typing or act as a general key logger. The shortcut can be changed, disabled, or restored to ⌥⌘M. If another app already owns a replacement combination, Chronicle keeps the previous working shortcut when possible and reports the conflict in General settings and App Health.

### Accessibility

Used for:

- Window-title capture (optional, off by default)

If you do not enable window-title capture, Chronicle should work without Accessibility permission.

### Idle detection

The time overview can treat short idle intervals between observations of the same study document as likely reading. In **Overview → How the totals work**, turn off **Count likely reading time** to keep all recorded idle time separate. Existing keep-active preferences are preserved on upgrade.

Idle detection uses local macOS activity timing and does not require an additional permission. Chronicle can temporarily keep a session active while media playback is detected, while the foreground app is on your explicit keep-active list, or briefly after you return from an away period. These heuristics can make active time look higher when playback is passive. The menu-bar panel explains every current cause, retains a same-day receipt after the suppression ends or the app relaunches, and links directly to the expanded idle settings so you can review or change the rule. That receipt stores only which of the three reason types occurred, never an application name, bundle ID, window title, or duration, and resets when the local calendar day changes.

## Window titles and privacy modes

App-level evidence does not require Accessibility permission. When window-title capture is enabled, Chronicle reads a title only when the foreground application's bundle ID is on the explicit allowlist. For those applications, you can choose a privacy mode:

- **Full title** stores the complete text.
- **Length only** stores `length:N`.
- **Fingerprint** stores `sha256:...`. This lets Chronicle match a title again without retaining its text.

Applications outside the allowlist remain app-level evidence and never have a window title read or stored. New captures and ad-hoc activity exports follow the selected privacy mode. A completed review is an immutable, user-confirmed snapshot: its title text does not change when the capture mode changes, and reviewed Markdown exports that exact snapshot after an explicit plaintext acknowledgement. Normal diagnostics contain health/configuration metadata, not observed app names, observed application bundle IDs, window titles, notes, or work-block titles; the smaller startup-diagnostics allowlist is documented above.

## No remote telemetry

Chronicle has no remote telemetry endpoint or background analytics transport. It can track anonymous usage counters locally (no content, no text).

- Default: disabled
- When enabled: counters are stored in local user defaults
- Export: you can export a local JSON snapshot at any time from Settings → Privacy

## Export boundary

Markdown, CSV, diagnostics, and local telemetry snapshots are ordinary plaintext files outside Chronicle. They are written only to a location you select, but Chronicle cannot encrypt, protect, or retract them after export. Review their contents before sharing or syncing them with another app. Structured app names, titles, tags, and marker text are escaped as plain text in generated Markdown; review notes and custom template text remain deliberate user-authored Markdown. Chronicle records reviewed Markdown attempts in the encrypted archive; if the file write completes but the history entry cannot be saved, the app reports that partial success immediately. Managed Markdown uses coordinated writes and optimistic conflict checks, but arbitrary editors may not participate in macOS file coordination, so pause other editors while exporting to the same file.

## Plaintext database upgrades

When Chronicle first encounters an exact legacy SQLite plaintext header, it checkpoints committed WAL data, holds an exclusive migration lock, and exports into a separately encrypted SQLCipher database. The temporary database is integrity-checked before an atomic replacement. A unique owner-only (`0600`) plaintext recovery copy exists only during conversion and is removed immediately after the verified encrypted replacement is installed, before normal schema initialization continues. Unknown, corrupt, or wrongly keyed files fail closed and are never treated as plaintext or silently rebuilt.

## Remove Chronicle-owned local data

In-app path:

- Settings → Privacy → Delete Chronicle Local Data…

Before the final confirmation, Chronicle offers to create a passphrase-protected portable archive and explicitly warns that removing the device-only Keychain key makes ordinary Application Support copies unreadable. Continuing deletes current and known legacy Chronicle database files, sidecars, migration and portable-recovery remnants, Chronicle's database-key service family (primary, pending, and previous/recovery items), persisted local settings (including export-folder bookmarks and local usage counters), and support packages in Chronicle's current or legacy Application Support folder. The database-key items are deleted only after app-owned local files have been removed. If a step fails, normal archive access remains disabled in that process while the wipe action remains available for a safe retry.

Chronicle does not retract plaintext files you previously exported or support packages you moved elsewhere. macOS-managed permissions and Chronicle's Login Item registration also remain. This action is irreversible.
