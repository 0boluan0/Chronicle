<p align="center">
  <img src="Chronicle/Assets.xcassets/Journal.appiconset/Journal-128.png" width="72" height="72" alt="">
</p>
<h1 align="center">Chronicle</h1>
<p align="center"><strong>How much time did I spend studying today? Which projects took up my week?</strong></p>
<p align="center">A private, automatic time journal for macOS. No account, timer or daily review required.</p>
<p align="center">
  <a href="https://github.com/0boluan0/Chronicle/releases/latest"><strong>Download for Mac</strong></a>
  &nbsp; · &nbsp; <a href="README.zh-CN.md">简体中文</a>
  &nbsp; · &nbsp; <a href="docs/time-estimates.md">How it counts</a>
  &nbsp; · &nbsp; <a href="docs/privacy-and-permissions.md">Privacy</a>
  &nbsp; · &nbsp; <a href="https://github.com/0boluan0/Chronicle/actions/workflows/ci.yml">CI</a>
</p>

> **Installing 1.2.0** · Signed with Developer ID. Apple notarization is incomplete. Gatekeeper blocked the app in our check. Verify the [release checksum](https://github.com/0boluan0/Chronicle/releases/tag/v1.2.0) and read [Apple’s safety guidance](https://support.apple.com/en-us/102445) before opening.

<p align="center">
  <img src="docs/images/overview-en.png" width="804" alt="Time overview showing 3 hours 40 minutes of study and practice, 2 hours 10 minutes of projects, an hourly chart and a breakdown by course">
</p>
<p align="center"><sub>Native macOS interface with sample records. In this example, study includes 30 minutes of practice.</sub></p>

## Start once, come back in a month

1. **Install.** Download the DMG and its matching checksum from [GitHub Releases](https://github.com/0boluan0/Chronicle/releases/latest). Read the release's signing and notarization status. Drag Chronicle into Applications and open it.
2. **Keep it running.** Finish setup and select **Start Chronicle when I sign in**. Closing the main window leaves recording in the menu bar. Quitting stops it.
3. **Choose the detail.** App names work immediately. To distinguish a lecture from another tab in the same browser, add that browser or reader in **Settings → Privacy**, enable title capture, choose **Full title**, and grant Accessibility access. Full titles can contain private text.
4. **Check your time.** Click the menu bar for today's learning total. Open **Time overview** with ⌘0 from Chronicle. Switch between day, week, month and year. Select a total, bar or subject to see its underlying intervals.

Chronicle runs on macOS 14 or later, on Apple silicon and Intel. To check a download, place both files in the same folder and run `shasum -a 256 -c Chronicle-v1.2.1.dmg.sha256` there, substituting the version you downloaded.

## What the numbers mean

| Question | What Chronicle counts |
| --- | --- |
| How long did I study? | Course and research time plus practice. A course mentioned in an email stays under routine work. |
| Where did that time go? | Recognised course codes, subjects, project names and practice apps. Select a label to inspect the source, change a category or remember an exact match. |
| How much was deep work? | Study and research plus project work. This describes the kind of activity, without measuring attention. |
| What can I use in my weekly report? | Select **Week → Weekly report notes** for daily totals and time by subject. Preview before copying. Leisure, idle and unclassified time are hidden by default. Raw titles and personal notes stay out of both versions. |

These totals overlap. Each recorded second belongs to one activity category. Gaps stay blank, idle time is separate, and uncertain browsing remains unclassified. A short return to the same study document can count as likely reading. Turn that estimate off under **How time is estimated**.

**Stepping away?** The first five minutes without input can still count toward the current app by default. Media playback and keep-active rules may extend that time. Lock your Mac or pause tracking to end the interval immediately.

The optional journal keeps a separate record of confirmed work. Add a note, include offline work manually, or refine a block in **Pending Review**. Reviewed snapshots keep the context you confirmed. Export to Markdown or CSV when useful.

## Your Mac, your archive

Activity data is stored locally. Chronicle does not sync or upload your history. It records foreground apps and timing, without screenshots, keystrokes or document indexing. Window titles are off by default. The default private fingerprint cannot reveal a new course name. You can still apply [local tags and rules](docs/time-estimates.md#teaching-chronicle-your-labels).

The SQLCipher database lives in `~/Library/Application Support/Chronicle`. Its key is stored in the Mac’s Keychain. Before moving to another Mac, create and verify a **passphrase-protected portable archive** in Privacy. Keep the passphrase separately. Text reports and CSVs are ordinary files wherever you choose to save them.

[Permissions and removal](docs/privacy-and-permissions.md) · [Backup and recovery](docs/data-safety.md) · [Upgrade notes](docs/migrations-and-upgrades.md)

## Build and contribute

Current source version: `1.2.1` (build `10`).

Open `Chronicle.xcodeproj` in Xcode and run the **Chronicle** scheme. CI uses Xcode 26.2 and the checked-in Swift package resolution. The script below runs the unit suite using isolated preferences.

```sh
./script/run_unit_tests.sh
python3 -m unittest discover -s scripts/csv-analysis -p 'test_*.py'
```

[Contributing](CONTRIBUTING.md) · [Product principles](docs/product-constitution.md) · [UI map](UI-design.md) · [CSV tools](scripts/csv-analysis/README.md) · [Release process](docs/stable-release-checklist.md) · [Security](SECURITY.md)

[MIT license](LICENSE) · [SQLCipher and SQLite notices](Chronicle/Resources/ThirdPartyNotices.md)
