# Chronicle Data Safety Guide

This guide explains where your data lives, how to back it up, and how to validate upgrades safely.

## Where data is stored

- Current unsandboxed app data folder: `~/Library/Application Support/Chronicle`
- v1.0.5 sandbox-era app data folder: `~/Library/Containers/com.Chronicle.Chronicle/Data/Library/Application Support/Chronicle`
- v1.0.5 sandbox-era preferences: `~/Library/Containers/com.Chronicle.Chronicle/Data/Library/Preferences/com.Chronicle.Chronicle.plist`
- Current unsandboxed preferences: `~/Library/Preferences/com.Chronicle.Chronicle.plist`
- Current main DB file: SQLCipher-encrypted `activity.sqlite`; the v1.0.5 sandbox-era database is the plaintext migration source
- SQLite side files (normal): encrypted database pages in `activity.sqlite-wal` and coordination metadata in `activity.sqlite-shm`
- Encryption key: a random 256-bit Keychain item marked `AfterFirstUnlockThisDeviceOnly`; it is not synchronized to other devices
- Chronicle is offline-first and does not sync your database to cloud services.
- Chronicle has no remote telemetry transport. Optional local usage counters leave the app only when you explicitly export a JSON snapshot.
- The active foreground session is checkpointed every 30 seconds and flushed on normal quit. A forced process or system termination can omit only the uncheckpointed tail, rather than the full active session. A checkpoint advances Pending Review only after the database confirms that the durable end time moved forward; an open unsaved review draft keeps its current source boundary until the edit is resolved, then applies the newest waiting projection revision. If that inbox read fails, Chronicle retains the update for an explicit retry instead of claiming it was applied.

## What may contain sensitive context

- App names and bundle IDs
- Window titles for applications explicitly placed on the allowlist (if enabled)
- Point and interval Notes entered by you. Notes Library rows remain editable and deletable.
- Work blocks, immutable review snapshots, the point/interval Note copies frozen with those reviews, overall review notes, and checkpoints. Editing or deleting a live Notes Library row does not rewrite a saved review copy.
- Export-history destination paths and failure details
- Diagnostics package snapshots (settings and runtime metadata)
- Markdown, CSV, diagnostics, and telemetry exports are plaintext ordinary files outside Chronicle and may be synced by the folder or app you choose. Normal diagnostics contain health/configuration metadata but omit observed app names, observed application bundle IDs, window titles, notes, and work-block titles.

## Backup recommendations

Quit every Chronicle version before copying data. For a v1.0.5 → current-version upgrade, make one dated backup set containing every item below that exists:

1. The complete current folder: `~/Library/Application Support/Chronicle`
2. The complete v1.0.5 sandbox folder: `~/Library/Containers/com.Chronicle.Chronicle/Data/Library/Application Support/Chronicle`
3. The v1.0.5 sandbox preferences file: `~/Library/Containers/com.Chronicle.Chronicle/Data/Library/Preferences/com.Chronicle.Chronicle.plist`
4. The current preferences file: `~/Library/Preferences/com.Chronicle.Chronicle.plist`

Use Finder or another metadata-preserving copy tool and retain the directory structure. Copy whole directories; an `activity.sqlite` file without its matching side files and migration metadata is not a complete safety backup. Keep the untouched backup until the candidate has passed launch, relaunch, historical-data, bookmark, last-run, and export checks.

These copies do not contain the Keychain key. An encrypted current-version Application Support backup can be restored only for the same macOS user on the same Mac while Chronicle's matching Keychain item remains present. Copying only Application Support to another Mac, or restoring after the device-only key is lost, will leave that copy unreadable.

### Portable encrypted archives

For Mac replacement or off-device recovery, open **Settings → Privacy → Create Portable Archive…** and create a `.chroniclearchive` while the source archive is healthy. Choose a passphrase of at least 12 characters and store it separately: Chronicle does not save it and cannot recover it. The portable file contains the complete encrypted Chronicle database, including history, reviews, notes, categories, and rules. It does not include UserDefaults settings, Keychain items, or ordinary files already exported outside Chronicle.

After the file has been fully verified and synchronized, Privacy remembers a local verification receipt containing only a version, random installation identifier, random content-revision identifier, and completion time. It never stores the portable file's path, filename, bookmark, passphrase, content counts, or encrypted hash. The status changes as soon as newer database content is committed and gives additional emphasis once those newer changes have remained uncovered for a week. A matching old receipt remains current when the database has not changed. Because Chronicle deliberately does not retain the destination, a green status means only that no newer Chronicle database revision has been recorded; it cannot prove that the saved file still exists or remains readable.

To restore, install a compatible Chronicle build on the destination Mac, open the same Privacy section, and choose **Restore Archive**. Chronicle first performs a read-only passphrase, format, known-schema, relationship, SQLCipher, and SQLite integrity check while the current archive and recording remain untouched. It then shows the selected file, archive creation time, recorded-history range, and activity/work-block/completed-review/note-and-interval counts. Review that summary before acknowledging replacement; the final destructive action is a separate explicit click and is not triggered by Return. Chronicle binds that confirmation to the same encrypted source snapshot and refuses the restore if the file is replaced or modified afterward. Privacy reports verification, candidate preparation, runtime shutdown, and commit as distinct in-progress phases rather than presenting them as completed work.

After confirmation, Chronicle re-verifies the source before any Keychain or runtime change, re-encrypts it with the destination Mac's device-only database key, rotates its installation and revision identifiers, and records both the exact candidate SHA-256 and its random installation identifier in a durable formal receipt. Healthy replacement and unavailable-archive recovery use the same owner-only staging receipt, exact candidate-inode claim, receipt-bound atomic install, and restart reconciliation. A healthy database reuses the key that actually opened it; a missing or invalid key is staged separately and is activated only after the formal receipt exists. If the process stops before that formal boundary, the next launch removes only the uniquely claimed disposable candidate, strict abandoned control temporaries, and exact pending Keychain item; it never installs from staging state. If it stops after the formal boundary, the receipt resumes the same content-bound transaction. Ambiguous links, permissions, side files, identities, content digests, or control records fail closed.

For a healthy replacement, the previous primary and side files remain at receipt-owned recovery names until the restore candidate completes its first full launch validation, including schema migrations, index/default repair, and encrypted installation-identity validation. If any part of that validation fails, Chronicle atomically restores the exact previously usable archive, records a terminal rollback state so later launches do not retry the failed replacement, and retains the failed candidate under its hidden receipt-owned name for diagnostics. After the previous archive reopens successfully, Chronicle presents a warning until you acknowledge it and offers direct routes to Timeline and App Health; following either route also acknowledges the notice. A support package may record only the non-content recovery count, observation time, and whether the notice is pending—it never includes the recovery transaction ID, archive path, failed candidate, validation error text, or database contents. Only after validation succeeds does Chronicle take an exclusive maintenance lock, remove the exact old inodes, and reopen the validated database; if another Chronicle process is using the archive, cleanup is deferred without failing the launch.

When recovery replaces an unreadable or otherwise unavailable local archive, the prior database and side files remain under hidden recovery names for support until you delete local data. Because that prior archive was not verified as usable, Chronicle does not promise to restore it automatically if the candidate fails its first full validation. Reopen Chronicle and verify Timeline, Notes, Work Patterns, and Pending Review before deleting the portable copy. Restoring replaces the in-app database but preserves current settings and external exports.

### Recovery before local settings start

If the encrypted archive cannot pass startup validation, Chronicle stops before initializing its local settings, activity capture, or background services. The dedicated startup-recovery window offers Retry, Export Startup Diagnostics, conditionally available portable-archive recovery, and Quit. Portable recovery is shown only when a fresh check finds no wipe intent or conflicting archive lifecycle lock; it uses the same passphrase, read-only inspection, explicit acknowledgement, source-binding, receipt-bound installation, and mandatory post-install termination described above.

Startup diagnostics are a separate minimal JSON format. They contain only the generation time, Chronicle version/build/bundle identifier, macOS version, sandbox status, a safe failure-stage code, the attempt count, and whether portable recovery was available. They contain no filesystem paths, usernames, keys, archive content, observed app names, observed application bundle IDs, window titles, notes, or work-block titles. Chronicle creates a new owner-only (`0600`) regular file at the location you select; it does not overwrite an existing entry or follow a symbolic link. The file is plaintext after export, so inspect and protect it before sharing.

Markdown and CSV are useful human-readable exports, but they are plaintext and cannot be imported as a full Chronicle archive.

For CSV and Timesheet exports, **Update unedited Chronicle exports** never authorizes replacing an arbitrary same-name file. Chronicle keeps a local, path-free ownership receipt only after its coordinated writer commits a file, binding a unique receipt token, the destination directory, artifact type, filename, exact file identity, and SHA-256 of the installed bytes. A later update must still hold that exact token and match every field. If another export records a newer token, a stale operation cannot adopt or delete it. If the receipt is missing or corrupt, the file was edited or replaced, the target is a hard link or another unsupported type, or another process wins a filename race, Chronicle leaves every conflicting entry unchanged and atomically reserves a numbered copy such as `2025-01-15 (1).csv`. Turning the setting off always keeps both. These receipts are local settings and are not part of a portable encrypted archive; losing one only disables automatic replacement.

Chronicle persists only neutral last-export state for CSV and Timesheet: the artifact filename, whether it created a new file, updated a verified Chronicle file, or saved a numbered copy, and whether other conflicting files were preserved. It does not persist the localized success sentence or a destination path. Immediate and post-relaunch status therefore describe the same result in the currently selected language without replaying stale text or exposing a local path.

## Legacy plaintext migration

On first launch with a recognized plaintext SQLite database, Chronicle:

1. Checkpoints committed WAL contents and takes an exclusive migration lock.
2. Creates unique temporary and backup files with owner-only (`0600`) permissions.
3. Uses `sqlcipher_export` to build a separately encrypted database.
4. Runs SQLCipher and SQLite integrity checks and confirms the replacement no longer has a plaintext header.
5. Atomically installs the verified encrypted database and immediately removes the temporary plaintext backup before normal schema initialization continues.

If conversion fails before the verified replacement is installed, Chronicle leaves a recoverable source or backup and fails closed. After installation, the encrypted replacement itself is the recoverable source. A corrupt, unknown, or wrongly keyed file is not silently treated as plaintext and is not replaced with an empty database.

The sandbox-to-unsandboxed move also fails closed if a canonical destination side file already exists before installation: `activity.sqlite-wal`, `activity.sqlite-shm`, or `activity.sqlite-journal`. Chronicle does not assume such a file is stale and does not delete or overwrite it. The source, destination, side files, and any authenticated cross-directory migration receipt are preserved for recovery.

## Validate an upgrade (quick path)

1. Confirm app launches normally.
2. Open Pending Review, Timeline, Notes, Work Patterns, and Export. Verify that historical work blocks and review snapshots appear.
3. Complete a disposable review range containing a point or interval Note and confirm the immutable Note copy is visible in Timeline without exporting. Then edit the live Note in Notes and confirm the saved-review text is unchanged.
4. Export one reviewed Markdown snapshot and one CSV file; confirm the Markdown attempt appears in export history.
5. Confirm applications outside the window-title allowlist have app-level evidence only. If the privacy mode is not `Raw`, confirm ad-hoc activity exports do not contain raw titles; separately inspect reviewed Markdown because it intentionally preserves the exact title text confirmed in the immutable snapshot.
6. Run Health Check from Debug panel (if available).

## Deleting reviewed raw evidence

After completing a review, you can permanently remove RawEvents and Activity evidence for the reviewed time range from the Export page. The immutable review snapshot, its titles, tags, boundaries, frozen point/interval Notes, overall review note, and any ordinary exported files remain available.

If one Activity crosses both the deleted range and an adjacent retained range, Chronicle keeps the outside segment and records a small structural lineage edge (opaque source/child IDs plus the split timestamp). That edge contains no app name or window-title text; it exists only so raw evidence belonging to an adjacent, non-deleted snapshot can still be expanded. Deleting the middle review does not rewrite frozen snapshot JSON or erase evidence outside the selected half-open range.

## Validate on a safe copy

Before testing a beta build or release candidate against real data:

1. Quit every Chronicle version.
2. Create the complete same-Mac backup set described above, including both the current and v1.0.5 sandbox locations and the legacy preferences file when present. Also create and verify a portable encrypted archive when cross-Mac recovery matters.
3. Keep the original backup untouched until the candidate passes launch, relaunch, data, bookmark, last-run, and export checks.
4. When running automated UI smoke, prefer the repo script `./script/run_ui_smoke.sh`, which uses isolated temporary app-support and export directories instead of your live data.

## If something looks wrong

1. Quit every Chronicle version, including any menu-bar instance, and confirm no Chronicle process is still running.
2. Preserve the complete current state before attempting recovery: copy both the current and v1.0.5 sandbox Application Support directories plus the legacy and current preferences files when present.
3. Do not separately delete, move, rename, or splice `activity.sqlite`, its canonical `-wal`, `-shm`, or `-journal` side files, cross-directory migration state, or Chronicle-created hidden portable-restore candidates, receipts, manifests, recovery files, and write temporaries. A side file may contain committed work, and receipts or markers establish which files belong to one verified transaction. Preserve the whole set and use Chronicle's recovery or Wipe Data flow instead of deleting individual artifacts.
4. On the same user account and Mac, restore one complete, known-good backup set to its original paths. For a current encrypted Application Support backup, retain the matching Chronicle Keychain item. For cross-Mac recovery, use Chronicle's in-app portable-archive restore instead of copying database files by hand. For a v1.0.5 rollback, restore the complete pre-upgrade sandbox folder and legacy preferences together and launch v1.0.5; never give v1.0.5 the current SQLCipher archive or a newer portable archive.
5. If you cannot identify a complete known-good set, keep both the old and new sets unchanged for manual forensic recovery instead of experimenting with individual files. If Chronicle is still at its startup-recovery window, use **Export Startup Diagnostics**; after a normal launch, use the fuller support-package flow. Neither export modifies the encrypted archive.

## Release artifact safety

- Chronicle release artifacts are distributed through GitHub Releases.
- Development builds may ship as unsigned or notarization-free DMGs for internal testing.
- Public beta builds should include a checksum, and signed builds should also be notarized and stapled before distribution.

## Data removal

- In-app path: Settings → Privacy → Delete Chronicle Local Data…
- Chronicle first offers to create a passphrase-protected portable archive and warns that deleting the device-only Keychain key makes ordinary Application Support copies unreadable; only the second confirmation exposes the permanent delete action.
- This removes current and known legacy Chronicle database files, sidecars, migration and portable-recovery remnants, Chronicle's database-key service family (primary, pending, and previous/recovery items), persisted local settings (including folder bookmarks and local usage counters), and support packages stored in Chronicle's current or legacy Application Support folder. Keychain items are removed only after the database and other app-owned local files have been removed.
- If a filesystem or Keychain step fails, Chronicle keeps ordinary archive access disabled in that process but leaves the wipe action available for a safe retry.
- This does not remove or retract ordinary files previously exported outside Chronicle, support packages moved elsewhere, macOS-managed permissions, or Chronicle's Login Item registration.
- Operation is irreversible. Always backup first if unsure.
