<p align="center">
  <img src="Chronicle/Assets.xcassets/Journal.appiconset/Journal-256.png" width="76" height="76" alt="">
</p>
<h1 align="center">Chronicle</h1>
<p align="center"><strong>How much did I study today? Which course took the most time?</strong></p>
<p align="center">A private time journal for macOS. Chronicle runs in the menu bar and groups your time by course and project.<br>No timers to start or daily check-ins to remember.</p>
<p align="center">
  <a href="https://github.com/0boluan0/Chronicle/releases/latest"><strong>Download for Mac</strong></a>
  &nbsp; · &nbsp; <a href="README.zh-CN.md">简体中文</a>
  &nbsp; · &nbsp; <a href="docs/releases/v1.2.2.md">What’s new</a>
  &nbsp; · &nbsp; <a href="docs/time-estimates.md">How it counts</a>
  &nbsp; · &nbsp; <a href="docs/privacy-and-permissions.md">Privacy</a>
</p>

> **Before installing** · [Version 1.2.2](https://github.com/0boluan0/Chronicle/releases/tag/v1.2.2) is signed with Developer ID and has no Apple notarization ticket. Gatekeeper blocked the app in testing. Read the release checks and [Apple’s safety guidance](https://support.apple.com/en-us/102445).

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="docs/images/overview-en-light.png">
    <img src="docs/images/overview-en.png" width="804" alt="Overview shows 3 hours 40 minutes of study and practice, 2 hours 10 minutes of project work, a course list, time by activity and an hourly chart.">
  </picture>
</p>
<p align="center"><sub>Sample day &nbsp; · &nbsp; Tuesday, April 14 &nbsp; · &nbsp; 7h 05m recorded, including 10 minutes idle</sub></p>

## Where did those 3 hours and 40 minutes go?

Start the morning with **90 minutes of ST447** lecture notes and an hour of machine learning. Come back in the afternoon for 40 minutes of quantum mechanics and 30 minutes of flashcards in Anki. That adds up to **3h 40m** of study and practice.

You also spent 2h 10m on a project called Atlas. To include that time, look at **Study + projects**.

| In Overview | What counts on this day | Time |
| --- | --- | ---: |
| Study & practice | Study and research, plus Anki | **3h 40m** |
| Project work | Atlas | 2h 10m |
| Study + projects | Study and research, plus Anki and Atlas | **5h 50m** |
| Deep work | Study and research, plus Atlas | 5h 20m |

The ring counts each recorded second once. It also includes routine work like email, leisure, unclassified activity and idle time. The totals above overlap. Reading lecture notes counts toward both study and deep work. Deep work describes the activity and can’t measure concentration.

<details>
<summary><strong>See the three records behind Study &amp; research</strong></summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="docs/images/records-en-light.png">
    <img src="docs/images/records-en.png" width="660" alt="Three course records with the apps, titles, intervals, durations and reasons for each category.">
  </picture>
</p>

Press **⌘0** in the main window to open **Overview**. Select a course, a total or an hourly bar to see its records. Click the center of the ring for the full list.

Choose **Edit** on an unreviewed record to correct its category. To reuse the correction whenever the exact same title appears in that app, select **Apply this category next time**.

</details>

## Set up once, come back in a month

1. **Keep Chronicle in the menu bar.** Choose **Open Chronicle at login** during setup. Closing the window keeps recording active. Quitting the app stops it.
2. **Choose what to record.** App names and timing are enough to start. To separate ST447 from other pages in Safari, add your browser in **Settings → Privacy**, enable **Record titles for selected apps**, select **Full title** and grant Accessibility access. Titles can contain private text. Choose only apps you trust. **Fingerprint** can match an identical title. Chronicle needs readable text to recognize a new course name.
3. **Check your time when you like.** Click the menu bar icon for today’s study time. Open **Overview** to explore a day, week, month or year. **Week → Weekly notes** gives a breakdown by subject and day. It omits window titles and personal notes. Check course, project and app names before sharing.

<details>
<summary><strong>Breaks, quiet reading and weekly totals</strong></summary>

**Stepping away.** If you leave an unlocked Mac for eight minutes, the first five can count toward the current app and the last three as idle. Media playback and keep-active rules can extend the active period. Lock your Mac or pause tracking to end a session immediately.

**Reading without typing.** A short idle period between visits to the same study document can count as reading. You can turn this off under **How the totals work**.

**Working away from the Mac.** Use **Add Offline Time** and organize those sessions in **Pending Review**. The automatic totals in Overview count only recorded Mac activity. Gaps stay blank.

**Where the week starts.** Overview and Weekly notes use your Mac’s first day of the week. A Weekly Summary in Export covers Monday through Sunday. Check the dates above both previews before comparing them.

</details>

## Installation and storage

Chronicle runs on macOS 14 or later on Apple silicon and Intel. Download the DMG and its matching `.sha256` file from [GitHub Releases](https://github.com/0boluan0/Chronicle/releases/latest). Run this command in the folder containing both files.

```sh
shasum -a 256 -c Chronicle-v1.2.2.dmg.sha256
```

The checksum confirms that the download matches the published file. Read the installation notice above. Back up your history and quit Chronicle before upgrading. To install, open the disk image and drag Chronicle into Applications.

Activity data is stored locally. Chronicle does not sync or upload your history, take screenshots, record keystrokes or index documents. Its SQLCipher database lives in `~/Library/Application Support/Chronicle`. The key stays in the Mac’s Keychain. Before moving to another Mac, create and verify a portable archive in **Settings → Privacy** and keep the passphrase separately. Markdown and CSV exports are ordinary files in the folder you choose.

[Permissions and removal](docs/privacy-and-permissions.md) · [Backup and recovery](docs/data-safety.md) · [Upgrade notes](docs/migrations-and-upgrades.md)

## Build and contribute

Current source version: `1.2.2` (build `11`).

Open `Chronicle.xcodeproj` in Xcode and run the **Chronicle** scheme. [CI](https://github.com/0boluan0/Chronicle/actions/workflows/ci.yml) uses Xcode 26.2 and the checked-in Swift package resolution. The unit suite runs with isolated preferences.

```sh
./script/run_unit_tests.sh
python3 -m unittest discover -s scripts/csv-analysis -p 'test_*.py'
```

[Contributing](CONTRIBUTING.md) · [Product principles](docs/product-constitution.md) · [UI map](UI-design.md) · [CSV tools](scripts/csv-analysis/README.md) · [Release process](docs/stable-release-checklist.md) · [Security](SECURITY.md)

[MIT license](LICENSE) · [SQLCipher and SQLite notices](Chronicle/Resources/ThirdPartyNotices.md)
