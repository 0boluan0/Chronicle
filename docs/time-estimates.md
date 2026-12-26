# How Chronicle counts time

Chronicle answers two questions about the Mac you use. How long did you study or work, and which subjects or projects took that time? Open **Overview** with ⌘0. Choose **Day**, **Week**, **Month** or **Year**, then select a number, a subject or a bar to see the intervals behind it.

## Set up once

- Keep Chronicle running in the menu bar. Choose **Open Chronicle at login** during setup if you want it to resume on login. macOS may ask you to allow the login item.
- For app-level totals, no additional access is needed. Anki can indicate practice. Mail suggests routine work. A browser by itself says little about a particular tab.
- To recognize subjects in a browser or document reader, open **Settings → Privacy**. Add only the apps you trust, enable **Record titles for selected apps**, select **Full title** and allow Accessibility access. Titles can contain private information. The other modes retain only a length or a fingerprint. They cannot recover a previously hidden name.
- Leave idle detection enabled. Check your keep-active list, especially after an upgrade. Keeping a browser or terminal active while you are away can overstate time.

Closing the main window is fine. Quitting, pausing or sleeping the Mac leaves gaps. Chronicle cannot reconstruct earlier computer use it never recorded. It does not watch your phone, infer sleep, record the screen or read document contents.

## What happens when you step away

With the default five-minute idle threshold, leaving an unlocked Mac for eight minutes can count the first five against the current app and the next three as idle. Media playback and keep-active apps can extend the active period. The menu bar explains when one of these rules is in effect. Lock your Mac or pause tracking to end a session immediately.

A clean quit writes an end time so a later manual rebuild cannot extend the last app across the break. After a forced shutdown, a failed write or an upgrade from an older version, the raw history may lack this boundary. If you rebuild such a range, check the last interval before the gap. Opening Overview reads the stored intervals without rebuilding them.

## One hour, seven possible categories

Each recorded second has one category. The headline numbers answer overlapping questions, so adding the headlines together would count some time twice.

| Category | Example | Minutes in a sample hour |
| --- | --- | ---: |
| Study & research | Two windows for ST447 and a machine learning lecture | 30 |
| Practice | Flashcards in Anki | 5 |
| Project work | An Xcode project called Atlas | 10 |
| Routine work | A message about ST447 in Mail | 5 |
| Leisure | A comedy video | 10 |
| Unclassified | A browser with no subject evidence | 0 |
| Idle | Time away from the keyboard | 0 |

In this example, **Study & practice** adds up to 35 minutes. **Deep work** combines study and projects for 40 minutes. **Combined** includes the 5 minutes of practice as well, bringing the total to 45 minutes. Deep work describes the kind of activity. Chronicle cannot measure attention, mastery or whether an assignment was finished.

## Reading the charts

Move the pointer or keyboard focus from **Study & practice** to **Deep work**. Study stays highlighted. Practice gives way to project work. Select either total to open the corresponding records.

The bar under a course or project compares its time with **Combined**. A subject can have more than one color. For example, a course with 40 minutes of lectures and 20 minutes of practice has two segments. When you point to **Deep work**, only the 40-minute segment stays highlighted. The number next to the course is still its full hour.

The strip beside **Recorded** divides all recorded time among activities, including idle time. Select the strip or **All records** for the entire period. Time with no record leaves a gap.

Daily charts always use a 60-minute scale. A dot marks activity too short to draw as a bar. Hover over the mark or use VoiceOver for the duration. Select an hour to see its records. In a week or month, select a day to open that day. In a year, select a month to open that month.

Records are grouped by date. For a visit shorter than a minute you see seconds on both clocks. If a session crosses midnight, the end time includes the date. During a clock change, the UTC offset distinguishes repeated local times.

## What counts as evidence

Chronicle uses local rules. It reads the retained activity records in the encrypted archive on demand. It makes no remote model calls. Daily approval, a review checkpoint and hand-labeled examples are optional.

1. A correction or a recognized personal tag can specify a category and subject. Legacy browser defaults such as *Study/Research* are too broad to establish that a tab is a lesson.
2. Mail, chats and meetings take precedence over course names mentioned there. Readable titles can identify course codes such as ST447 or IC447, subjects such as machine learning and quantum mechanics, and some repository or editor project names. Other titles and apps can still give a broad category.
3. Two matching observations can connect unnamed course material for up to 12 minutes. A calculator or other supporting tool can take up to 3 minutes within that interval. A different subject, an interruption or a missing stretch breaks the connection.
4. **Likely reading** can include a single recorded idle interval of at most 16 minutes. The same study document must be visible in the same supported app on both sides, with at least a minute of study immediately before the interval. A final idle stretch has no return evidence. Switch off **Include estimated reading in study time** under **How the totals work** to keep these intervals idle.

The overview identifies time inferred from nearby records and likely reading. A new record can settle a recent estimate when you return to a document. No gaps are filled. Overlapping records count once, with explicit idle taking priority before the reading rule. Local calendar boundaries preserve short and long daylight-saving days. Totals use seconds before formatting, so summing the displayed minutes can differ slightly from the combined time.

## Correcting a record

Select a total, choose **Edit** on an unreviewed interval and set a category. Add an optional course or project name. Saving changes the whole original record, even if this page shows only part of it. **Use automatic category** removes that individual override.

If a readable title recurs, **Use this category for future matches** saves a local rule for the same app and exact title. Remove or change that rule in **Settings → Categories → Rules**. Returning one record to automatic classification keeps your rules in effect. Existing tags such as `Study / IC447`, `Project / Atlas`, `Practice / English`, `浅度工作 / 邮件` and `休闲 / 视频` also work.

## Weekly report notes

Overview and Weekly notes use the first day of the week configured on your Mac. Weekly Summary in Export uses Monday through Sunday. Compare the dates on the two previews before comparing totals.

Choose **Week → Weekly notes**. The preview groups recorded time by subject and day. A day with just email still has a routine work total. Enable **Include leisure, idle and unclassified time** for a personal log. Both formats omit raw titles and journal notes. Course, project and app names can still be sensitive. Review the preview before copying it to the system clipboard. Add your own outcomes and decisions before sharing it.

The separate journal can include manual or offline work. Completing a review freezes its work blocks and notes. The overview continues to count retained Mac records only. Deleting source records removes their time from this estimate, even when a reviewed snapshot survives.

## A reproducible month

[An automated test](../ChronicleTests/ChronicleTests.swift) called `testMonthWithoutReviewUsesRecordedActivityInsteadOfDefaultBrowserTags` replays 30 days of simulated foreground and pause or screen-off events without any reviews. Three different tabs follow one another in Safari. The overnight gaps contribute zero seconds. The expected 30 recorded hours divide into 5 hours of ST447, 15 of projects, 5 of leisure and 5 without a known category. [The time tests](../ChronicleTests/TimeEstimateTests.swift) cover overlapping records, breaks, corrections, bilingual labels and privacy modes. These are known examples. Accuracy on your own titles depends on what they reveal.

[Privacy and permissions](privacy-and-permissions.md) · [Backup and recovery](data-safety.md) · [Home](../README.md)
