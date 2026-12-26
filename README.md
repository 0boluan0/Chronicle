<p align="center">
  <img src="Chronicle/Assets.xcassets/Journal.appiconset/Journal-256.png" width="80" height="80" alt="">
</p>
<h1 align="center">Chronicle</h1>
<p align="center"><strong>How much did I study today? Which project took up my week?</strong></p>
<p align="center">A private time journal for macOS. It runs in the menu bar, with no timers to start and no daily review required.</p>
<p align="center">
  <a href="https://github.com/0boluan0/Chronicle/releases/latest"><strong>Download for Mac</strong></a>
  &nbsp; · &nbsp; <a href="README.zh-CN.md">简体中文</a>
  &nbsp; · &nbsp; <a href="docs/releases/v1.2.1.md">What’s new</a>
  &nbsp; · &nbsp; <a href="docs/time-estimates.md">How it counts</a>
  &nbsp; · &nbsp; <a href="docs/privacy-and-permissions.md">Privacy</a>
</p>

> **Before you install** · [Version 1.2.1](https://github.com/0boluan0/Chronicle/releases/tag/v1.2.1) is signed with Developer ID and has not been notarized by Apple. Gatekeeper blocked the app in testing. Verify the checksum and read [Apple’s safety guidance](https://support.apple.com/en-us/102445).

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="docs/images/overview-en-light.png">
    <img src="docs/images/overview-en.png" width="804" alt="Overview shows 3 hours 40 minutes of study and practice and 2 hours 10 minutes of project work, followed by an hourly chart and time by subject and activity.">
  </picture>
</p>
<p align="center"><sub>Sample day · 1h 30m on ST447 and 2h 10m on the Atlas project.</sub></p>

## Where did those 3 hours and 40 minutes go?

From 9 to 10:30 you read **ST447** lecture notes. At 11 you spend an hour on **machine learning**. Another 40 minutes of **quantum mechanics** brings the total to 3h 10m of study and research. The last 30 minutes come from practicing with Anki.

| In Overview | What it counts | Sample day |
| --- | --- | ---: |
| Study & practice | Study and research, plus practice | **3h 40m** |
| Project work | Time on Atlas | 2h 10m |
| Study + projects | Study and practice, plus project work | **5h 50m** |
| Deep work | Study and research, plus project work | 5h 20m |

Each recorded second belongs to one activity. The totals overlap because they group activities differently. Deep work describes the kind of work you did. It can’t measure concentration. You’ll find email under Routine work, alongside separate totals for leisure, idle time and unclassified activity.

<details>
<summary>See the three records behind Study &amp; research</summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="docs/images/records-en-light.png">
    <img src="docs/images/records-en.png" width="660" alt="Sample course records with the apps, window titles, time intervals and reasons for each category">
  </picture>
</p>

In the main window, press **⌘0** for Overview. Select a total, bar or subject to inspect the intervals. Choose **Edit** on an unreviewed record to correct it once or remember that exact title in the same app.
</details>

## Set up once, come back in a month

1. **Leave Chronicle in the menu bar.** Select **Open Chronicle at login** during setup. Closing the window keeps recording active. Quitting the app stops it.
2. **Choose what to record.** App names and timing are enough to start. To tell two courses in the same browser apart, add trusted apps in **Settings → Privacy**. Enable **Record window titles for selected apps**, choose **Full title** and grant Accessibility access. Titles can contain private text. **Fingerprint** lets Chronicle recognize a title it has seen before, but it can’t read a new course name.
3. **Check your time when you like.** Click the Chronicle icon in the menu bar for today’s study total. Open **Overview** to explore a day, week, month or year. **Week → Weekly notes** gives you a breakdown by subject and day. It leaves out raw window titles and personal notes. Check course, project and app names before sharing.

**Which week?** Overview follows your Mac’s first day of the week. A Weekly Summary in Export always covers Monday through Sunday. Check the dates above the preview when comparing them.

**Stepping away?** By default the first five minutes without input can still count toward the current app. Media playback and keep-active rules may extend that time. Lock your Mac or pause recording to end the interval immediately. A short pause followed by a return to the same study document can count as reading. You can turn this off under **How the totals work**.

**Working offline?** Use **Add Offline Time** and organize those sessions with your notes in **Pending Review**. The automatic totals in Overview count only recorded Mac activity. Gaps stay blank.

## Installation and storage

Chronicle runs on macOS 14 or later on Apple silicon and Intel. Download the DMG and its matching `.sha256` file from [GitHub Releases](https://github.com/0boluan0/Chronicle/releases/latest). To check that the download matches the published file, run this command in the folder containing both files.

```sh
shasum -a 256 -c Chronicle-v1.2.1.dmg.sha256
```

Back up your history and quit Chronicle before upgrading. Once you’ve checked the source and reviewed the installation warning, open the disk image and drag Chronicle into Applications.

Activity data is stored locally. Chronicle does not sync or upload your history, take screenshots, record keystrokes or index documents. The SQLCipher database lives in `~/Library/Application Support/Chronicle`. Its key stays in the Mac’s Keychain. Before moving to another Mac, create and verify a portable archive in **Settings → Privacy** and keep the passphrase separately. Markdown and CSV exports are ordinary files in the folder you choose.

[Permissions and removal](docs/privacy-and-permissions.md) · [Backup and recovery](docs/data-safety.md) · [Upgrade notes](docs/migrations-and-upgrades.md)

## Build and contribute

Current source version: `1.2.1` (build `10`).

Open `Chronicle.xcodeproj` in Xcode and run the **Chronicle** scheme. [CI](https://github.com/0boluan0/Chronicle/actions/workflows/ci.yml) uses Xcode 26.2 and the checked-in Swift package resolution. The unit suite runs with isolated preferences.

```sh
./script/run_unit_tests.sh
python3 -m unittest discover -s scripts/csv-analysis -p 'test_*.py'
```

[Contributing](CONTRIBUTING.md) · [Product principles](docs/product-constitution.md) · [UI map](UI-design.md) · [CSV tools](scripts/csv-analysis/README.md) · [Release process](docs/stable-release-checklist.md) · [Security](SECURITY.md)

[MIT license](LICENSE) · [SQLCipher and SQLite notices](Chronicle/Resources/ThirdPartyNotices.md)
