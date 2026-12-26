<p align="center">
  <img src="Chronicle/Assets.xcassets/Journal.appiconset/Journal-256.png" width="80" height="80" alt="">
</p>
<h1 align="center">Chronicle</h1>
<p align="center"><strong>How long did you study today? Which course took the most time?</strong></p>
<p align="center">A private time journal for macOS. Chronicle runs in the menu bar and groups your time by course and project.<br>No timers to start or daily check-ins to remember.</p>
<p align="center">
  <a href="https://github.com/0boluan0/Chronicle/releases/latest"><strong>Download for Mac</strong></a>
  &nbsp; · &nbsp; <a href="README.zh-CN.md">简体中文</a>
  &nbsp; · &nbsp; <a href="docs/releases/v1.2.3.md">What’s new</a>
  &nbsp; · &nbsp; <a href="docs/time-estimates.md">How it counts</a>
  &nbsp; · &nbsp; <a href="docs/privacy-and-permissions.md">Privacy</a>
</p>

> **Before installing** · [Version 1.2.3](https://github.com/0boluan0/Chronicle/releases/tag/v1.2.3) is signed with Developer ID and has no Apple notarization ticket. The app failed Gatekeeper assessment. Read the release checks and [Apple’s safety guidance](https://support.apple.com/en-us/102445).

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="docs/images/v1.2.3/overview-en-light.png">
    <img src="docs/images/v1.2.3/overview-en.png" width="804" alt="A day in Overview. Study and practice took 3h 40m and project work took 2h 10m. Hourly activity sits above the course list and the breakdown by activity.">
  </picture>
</p>
<p align="center"><sub>Sample day &nbsp; · &nbsp; Tuesday, April 14 &nbsp; · &nbsp; 6h 55m active &nbsp; · &nbsp; 10m idle</sub></p>

## Where did those 3 hours and 40 minutes go?

At 9:00 you open your **ST447** lecture notes. At 10:30 you switch to Mail. Chronicle counts **90 minutes** toward ST447. The next 20 minutes go under **Routine work**.

Add an hour of machine learning, 40 minutes of quantum mechanics and half an hour of flashcards in Anki. That’s your study time for the day. You also spent 2h 10m on a project called Atlas.

| In Overview | What counts on this day | Time |
| --- | --- | ---: |
| Study & practice | Three courses and Anki | **3h 40m** |
| Project work | Atlas | 2h 10m |
| Combined | Three courses, Anki and Atlas | **5h 50m** |
| Deep work | Three courses and Atlas | 5h 20m |

Hover over **Study & practice**, then **Deep work**. The same lecture time lights up twice. Use **Combined** to count each minute of study, practice and project work once. Deep work describes the type of activity. It can’t tell how focused you were.

<details>
<summary><strong>See the intervals and sources for all three courses</strong></summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="docs/images/v1.2.3/records-en-light.png">
    <img src="docs/images/v1.2.3/records-en.png" width="660" alt="Three study records totalling 3h 10m, with start and end times, apps, window titles and the reason for each category.">
  </picture>
</p>

Press **⌘0** in the main window to open **Overview**. Select **Study & research** for the three intervals above. You can also open a single course, a total or an hourly bar to inspect its records.

The strip beside **Recorded** covers all **7h 05m**. Each second appears once. Select that strip or **All records** to include leisure, unclassified activity and idle time.

Choose **Edit** on an unreviewed record to correct its category. **Use this category for future matches** applies the correction to the same app and exact window title.

</details>

## Set up once, come back in a month

1. **Keep Chronicle in the menu bar.** Choose **Open Chronicle at login** during setup. Closing the window keeps recording active. Quitting the app stops it.
2. **Choose what to record.** App names and timing are enough to start. To separate ST447 from other pages in Safari, add your browser in **Settings → Privacy**, enable **Record titles for selected apps**, choose **Full title** and grant Accessibility access. Titles can contain private text. Choose only apps you trust. **Fingerprint** can match identical titles. Chronicle needs readable text to recognize a new course name.
3. **Check your time when you like.** Click the menu bar icon for today’s study time. Open **Overview** to explore a day, week, month or year. **Week → Weekly notes** gives a breakdown by subject and day. It omits window titles and personal notes. Check course, project and app names before sharing.

<details>
<summary><strong>Breaks, quiet reading and weekly totals</strong></summary>

**Stepping away.** With the default settings, leaving an unlocked Mac for eight minutes can count the first five toward the current app and the last three as idle. Media playback and keep-active rules can extend the active period. Lock your Mac or pause tracking to end a session immediately.

**Reading without typing.** After at least a minute of study in a supported browser or reader, up to 16 idle minutes can count toward reading if you return to the same app and window title. Turn this off under **How the totals work**.

**Working away from the Mac.** Use **Add Offline Time** and organize those sessions in **Pending Review**. Overview counts only automatic activity recorded on this Mac. Gaps stay blank.

**Where the week starts.** Overview and Weekly notes use your Mac’s first day of the week. A Weekly Summary in Export covers Monday through Sunday. Check the dates above both previews before comparing them.

</details>

## Installation and storage

Chronicle runs on macOS 14 or later on Apple silicon and Intel. Download the DMG and its matching `.sha256` file from [GitHub Releases](https://github.com/0boluan0/Chronicle/releases/tag/v1.2.3). Run this command in the folder containing both files.

```sh
shasum -a 256 -c Chronicle-v1.2.3.dmg.sha256
```

The checksum confirms that the download matches the published file. Read the installation notice above. Back up your history and quit Chronicle before upgrading. To install, open the disk image and drag Chronicle into Applications.

Activity data is stored locally. Chronicle does not sync or upload your history, take screenshots, record keystrokes or index documents. Its SQLCipher database lives in `~/Library/Application Support/Chronicle`. The key stays in the Mac’s Keychain. Before moving to another Mac, create and verify a portable archive in **Settings → Privacy** and keep the passphrase separately. Markdown and CSV exports are plain text in the folder you choose.

[Permissions and removal](docs/privacy-and-permissions.md) · [Backup and recovery](docs/data-safety.md) · [Upgrade notes](docs/migrations-and-upgrades.md)

## Build and contribute

Current source version: `1.2.3` (build `12`).

Open `Chronicle.xcodeproj` in Xcode and run the **Chronicle** scheme. [CI](https://github.com/0boluan0/Chronicle/actions/workflows/ci.yml) uses Xcode 26.2 and the checked-in Swift package resolution. The unit suite runs with isolated preferences.

```sh
./script/run_unit_tests.sh
python3 -B -m unittest discover -s scripts/csv-analysis -p 'test_*.py'
```

[Contributing](CONTRIBUTING.md) · [Product principles](docs/product-constitution.md) · [UI map](UI-design.md) · [CSV tools](scripts/csv-analysis/README.md) · [Release process](docs/stable-release-checklist.md) · [Security](SECURITY.md)

[MIT license](LICENSE) · [SQLCipher and SQLite notices](Chronicle/Resources/ThirdPartyNotices.md)
