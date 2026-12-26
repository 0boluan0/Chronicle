import AppKit
import SwiftUI
import XCTest
@testable import Chronicle

final class TimeEstimateTests: XCTestCase {
    private func row(_ id: Int64, _ start: Int64, _ end: Int64,
                     _ app: String = "Safari", _ title: String? = nil,
                     tag: Int64? = nil, idle: Bool = false) -> ActivityRow {
        ActivityRow(id: id, startTime: start, endTime: end, appName: app, bundleId: nil,
                    windowTitle: title, isIdle: idle, tagId: tag, ruleTagId: nil,
                    userTagOverrideId: nil, effectiveTagId: tag)
    }

    func testUnreviewedTimeFollowsTheCourseAcrossAppsWithoutChargingMailOrEntertainment() {
        let result = TimeEstimate.calculate(activities: [
            row(1, 0, 900, "Safari", "ST447 · Introduction to bootstrap — Moodle"),
            row(2, 900, 1_500, "Preview", "ST447-Lecture4.pdf"),
            row(3, 1_500, 1_800, "Mail", "Re: ST447 lecture"),
            row(4, 1_800, 2_400, "Safari", "Funny cats - YouTube"),
            row(5, 2_400, 2_700, "Safari", "Machine Learning lecture 1 | YouTube"),
            row(6, 2_700, 3_000, "Anki"),
            row(7, 3_000, 3_600, "Xcode", "ProjectAtlas — Main.swift")
        ], tags: [], start: 0, end: 3_600)
        XCTAssertEqual(result.seconds(.study), 1_800)
        XCTAssertEqual(result.seconds(.practice), 300)
        XCTAssertEqual(result.seconds(.project), 600)
        XCTAssertEqual(result.seconds(.light), 300)
        XCTAssertEqual(result.seconds(.leisure), 600)
        XCTAssertEqual(result.invested, 2_700)
        XCTAssertEqual(result.learning, 2_100)
        XCTAssertEqual(result.subjects.first?.subject, .named("ST447"))
        XCTAssertEqual(result.subjects.first?.seconds, 1_500)
        XCTAssertTrue(result.subjects.contains { $0.subject == .named("ProjectAtlas") && $0.seconds == 600 })
        XCTAssertEqual(result.observed, 3_600)
    }
}

extension TimeEstimateTests {
    func testEverySecondHasOneOwnerEvenWithOverlapsGapsAndIdle() {
        let rows = [row(1, 0, 600, "Safari", "ST447 — Lecture"),
                    row(2, 50, 200, "Mail"),
                    row(3, 100, 150, idle: true), row(4, 120, 130, "Anki"),
                    row(5, 200, 200), row(6, 400, 300),
                    row(7, 800, 1_200, "Xcode"), row(8, 800, 1_200, "Anki")]
        for input in [rows, Array(rows.reversed())] {
            let value = TimeEstimate.calculate(activities: input, tags: [], start: 10, end: 900)
            XCTAssertEqual(value.observed, 690)
            XCTAssertEqual(value.active, 640)
            XCTAssertEqual(value.seconds(.study), 440)
            XCTAssertEqual(value.seconds(.light), 100)
            XCTAssertEqual(value.seconds(.practice), 100)
            XCTAssertEqual(value.seconds(.idle), 50)
            XCTAssertTrue(zip(value.slices, value.slices.dropFirst()).allSatisfy { $0.end <= $1.start })
        }
    }

    func testAnUnattendedAgentIsNotCountedDuringIdle() {
        let result = TimeEstimate.calculate(activities: [
            row(1, 0, 300, "Codex"), row(2, 300, 11_000, "Idle", idle: true),
            row(3, 11_000, 11_050, "Codex")
        ], tags: [], start: 0, end: 11_050)
        XCTAssertEqual(result.seconds(.project), 350)
        XCTAssertEqual(result.seconds(.idle), 10_700)
    }
}

extension TimeEstimateTests {
    func testTitleAndTagSignalsWorkWithChineseEnglishAndPrivacyModes() {
        let samples: [(String, String?, String?, TimeKind, TimeSubject?)] = [
            ("Safari", "ST 447 — Moodle", nil, .study, .named("ST447")),
            ("预览", "ic447-lecture-2.pdf", nil, .study, .named("IC447")),
            ("Chrome", "量子力学公开课 - 哔哩哔哩", nil, .study, .topic(.quantum)),
            ("Safari", "第八讲 机器学习 | YouTube", nil, .study, .topic(.machineLearning)),
            ("Safari", "Calculus lecture 5 - YouTube", nil, .study, .topic(.course)),
            ("Safari", "Inbox (4) - Gmail", nil, .light, .topic(.mail)),
            ("Safari", "Re: ST447 review - Gmail", nil, .light, .topic(.mail)),
            ("Safari", "Quantum of Solace • Netflix", nil, .leisure, nil),
            ("Safari", "An evening walk | 哔哩哔哩", nil, .leisure, nil),
            ("Safari", "HTTP 404", nil, .other, nil),
            ("Safari", "IMG_602.jpeg", nil, .other, nil),
            ("Safari", "ISO 9001", nil, .other, nil),
            ("Safari", "sha256:ST447 — Machine Learning", nil, .other, nil),
            ("Safari", "length:447", nil, .other, nil),
            ("Safari", nil, "ST445", .study, .named("ST445")),
            ("Safari", "YouTube", "Study / Econometrics", .study, .named("Econometrics")),
            ("Safari", "ST447", "休闲 / 球赛", .leisure, .named("球赛")),
            ("Safari", nil, "实务 / 报销", .light, .named("报销")),
            ("Preview", nil, nil, .other, nil),
            ("Code", "index.ts — Atlas — Visual Studio Code", nil, .project, .named("Atlas")),
            ("Safari", "Issue #42 · acme/Orbit · GitHub", nil, .project, .named("acme/Orbit")),
            ("Safari", "Neural networks | arXiv.org", nil, .study, .topic(.machineLearning)),
            ("开口练", nil, nil, .practice, nil),
            ("Safari", "LeetCode - Two Sum", nil, .practice, nil),
            ("微信", nil, nil, .light, nil),
            ("Safari", "ST447 exercises | Moodle", "Browsing", .study, .named("ST447")),
            ("Unknown", nil, nil, .other, nil)
        ]
        for (app, title, tag, kind, subject) in samples {
            let label = TimeClassifier.label(for: row(1, 0, 30, app, title), tag: tag)
            XCTAssertEqual(label.kind, kind, "Unexpected activity kind for \(app), \(title ?? tag ?? "—")")
            if let subject { XCTAssertEqual(label.subject, subject, "Unexpected subject for \(app)") }
        }
    }
}

extension TimeEstimateTests {
    func testReadingRequiresMatchingTitlesOnBothSidesAndAReasonableInterval() {
        let rows = [row(1, 0, 300, "Preview", "ST447 lecture 4.pdf"),
                    row(2, 300, 1_200, "Idle", idle: true),
                    row(3, 1_200, 1_300, "Preview", "ST447 lecture 4.pdf")]
        let time = TimeEstimate.calculate(activities: rows, tags: [], start: 0, end: 1_300)
        XCTAssertEqual(time.seconds(.study), 1_300)
        XCTAssertEqual(time.slices.filter { $0.label.basis == .reading }.first?.seconds, 900)
        for last in [row(3, 1_200, 1_300, "Preview", "ST447 another.pdf"),
                     row(3, 1_200, 1_300, "Safari", "ST447 lecture 4.pdf"),
                     row(3, 1_300, 1_400, "Preview", "ST447 lecture 4.pdf")] {
            let different = TimeEstimate.calculate(activities: Array(rows.prefix(2)) + [last],
                                                   tags: [], start: 0, end: 1_400)
            XCTAssertEqual(different.seconds(.idle), 900)
        }
        let open = TimeEstimate.calculate(activities: Array(rows.prefix(2)), tags: [], start: 0, end: 1_200)
        XCTAssertEqual(open.seconds(.idle), 900)
        let dayPart = TimeEstimate.calculate(activities: rows, tags: [], start: 650, end: 1_200)
        XCTAssertEqual(dayPart.seconds(.study), 550)
        let away = TimeEstimate.calculate(activities: [rows[0], row(2, 300, 3_600, idle: true),
            row(3, 3_600, 3_660, "Preview", "ST447 lecture 4.pdf")], tags: [], start: 0, end: 3_660)
        XCTAssertEqual(away.seconds(.idle), 3_300)
    }

    func testContextJoinsBriefToolsButRespectsMailIdleMissingTimeAndProjectChanges() {
        let rows = [
            row(1, 0, 600, "Safari", "ST447 lecture 1"),
            row(2, 600, 650, "Calculator"), row(3, 650, 690, "Codex"),
            row(4, 690, 1_200, "Preview", "ST447 lecture 1.pdf"),
            row(5, 1_200, 1_260, "Mail"), row(6, 1_260, 1_330, "Safari", "ST447"),
            row(7, 1_330, 1_399, "Calculator"), row(8, 1_400, 1_500, "Safari", "ST447"),
            row(9, 1_500, 1_550, "Calculator"), row(10, 1_550, 1_620, "Safari", "ST445")
        ]
        let result = TimeEstimate.calculate(activities: rows, tags: [], start: 0, end: 1_620)
        XCTAssertEqual(result.slices.filter { $0.label.basis == .context }.map(\.source.id), [2, 3])
        XCTAssertEqual(result.seconds(.light), 60)
        XCTAssertEqual(result.seconds(.other), 119)
        XCTAssertEqual(result.seconds(.study), 1_440)
        XCTAssertEqual(result.subjects.first?.seconds, 1_370)
    }
}

extension TimeEstimateTests {
    func testPauseInvalidatesReadingAndStrictModeKeepsRecordedIdle() {
        let rows = [row(1, 0, 300, "Preview", "ST447 - Lecture.pdf"),
                    row(2, 300, 900, idle: true),
                    row(3, 900, 1_000, "Preview", "ST447 - Lecture.pdf")]
        for value in [
            TimeEstimate.calculate(activities: rows, tags: [], start: 0, end: 1_000, boundaries: [650]),
            TimeEstimate.calculate(activities: rows, tags: [], start: 0, end: 1_000, includeReading: false)
        ] {
            XCTAssertEqual(value.reading, 0)
            XCTAssertEqual(value.seconds(.idle), 600)
        }
    }

    func testDayAndMonthTotalsConserveSecondsThroughLondonDaylightSaving() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 1)))
        let start = Int64(date.timeIntervalSince1970)
        let end = start + 31 * 86_400 - 3_600
        let result = TimeEstimate.calculate(activities: [row(1, start - 60, end + 10, "Xcode")],
                                            tags: [], start: start, end: end)
        let days = result.buckets(by: .day, calendar: calendar)
        XCTAssertEqual(days.count, 31)
        XCTAssertEqual(days[28].invested, 23 * 3_600)
        XCTAssertEqual(days.reduce(0) { $0 + $1.invested }, result.invested)
        XCTAssertEqual(result.buckets(by: .month, calendar: calendar).map(\.invested), [end - start])
        let empty = TimeEstimate.calculate(activities: [], tags: [], start: start, end: end)
        XCTAssertTrue(empty.buckets(by: .day, calendar: calendar).allSatisfy { $0.observed == 0 })
    }
}

extension TimeEstimateTests {
    @MainActor
    func testReportContainsTimeAndSubjectsButOmitsPrivateEvidence() {
        let time = TimeEstimate.calculate(activities: [
            row(1, 0, 3_600, "Safari", "ST447 - lecture - PRIVATE WINDOW"),
            row(2, 3_600, 3_615, "Mail", "PRIVATE SUBJECT"),
            row(3, 3_615, 3_700, "Safari", "https://hidden.example/PRIVATE"),
            row(4, 3_700, 3_760, "PersonalApp", "PRIVATE WINDOW", tag: 3)
        ], tags: [TagRow(id: 3, name: "Project / Atlas\n- Injected heading", color: nil)],
           start: 0, end: 86_400)
        let report = TimeText.report(time, dateLabel: "Selected week", mode: .week)
        XCTAssertTrue(report.contains("Selected week"))
        XCTAssertTrue(report.contains("ST447"))
        XCTAssertTrue(report.contains("ST447  1h\n"))
        XCTAssertFalse(report.contains("1h 00m"))
        XCTAssertFalse(report.contains("PRIVATE"))
        XCTAssertFalse(report.contains("hidden.example"))
        XCTAssertFalse(report.contains("\n- Injected heading"))
        XCTAssertFalse(report.contains("PersonalApp"))
        XCTAssertNotEqual(TimeText.duration(15), TimeText.duration(0))
    }
}

extension TimeEstimateTests {
    @MainActor
    func testEveryDrillDownMatchesItsHeadlineEvenForSharedSubjects() {
        let tags = ["Study / Atlas", "Project / Atlas", "Practice / Atlas"].enumerated().map {
            TagRow(id: Int64($0.offset + 1), name: $0.element, color: nil)
        }
        let data = TimeEstimate.calculate(activities: [
            row(1, 0, 600, "Safari", tag: 1), row(2, 600, 740, "Safari", tag: 2),
            row(3, 740, 930, "Safari", tag: 3), row(4, 930, 950, "Mail"),
            row(5, 950, 995, "Idle", idle: true), row(6, 995, 1_200, "Safari")
        ], tags: tags, start: 0, end: 1_200)
        let items: [(TimeRecordFilter, Int64)] = [
            (.all, data.observed), (.learning, data.learning), (.deep, data.deep),
            (.invested, data.invested), (.active, data.active), (.subject(.named("Atlas")), 930)
        ]
        for (filter, amount) in items {
            XCTAssertEqual(data.slices.compactMap(filter.match).reduce(0) { $0 + $1.seconds }, amount)
        }
        XCTAssertEqual(data.subjects.count, 1)
        XCTAssertEqual(data.subjects[0].byKind, [.study: 600, .project: 140, .practice: 190])
        XCTAssertEqual(data.seconds(.other), 205)
    }

    func testCourseMarkersAndProductNamesRespectWordAndSiteBoundaries() {
        let samples: [(String, TimeKind, TimeSubject?)] = [
            ("Discourse Meta", .other, nil),
            ("Of course I will | YouTube", .leisure, nil),
            ("TEDx Talks - YouTube", .leisure, nil),
            ("Revision history — Google Docs", .project, nil),
            ("Office slides - Google Slides", .project, nil),
            ("PROJ-447: Update course selector · acme/Atlas · GitHub", .project, .named("acme/Atlas")),
            ("Gmail - IC447 assignment", .light, .topic(.mail)),
            ("ST447 | Outlook", .light, .topic(.mail)),
            ("ST447 – WhatsApp", .light, .topic(.messaging)),
            ("IC447 Lecture 03 - Google Slides", .study, .named("IC447")),
            ("Coursework 1 – Moodle", .study, .topic(.course)),
            ("Week 4 slides.pdf", .study, .topic(.course)),
            ("edX | Introduction", .study, .topic(.course)),
            ("机器学习课件", .study, .topic(.machineLearning)),
            ("Quantum computing - YouTube", .study, .topic(.quantum)),
            ("Quantum information theory — arXiv", .study, .topic(.quantum)),
            ("ML Lecture 4 - YouTube", .study, .topic(.machineLearning)),
            ("intro_to_machine_learning.ipynb", .study, .topic(.machineLearning)),
            ("mlb highlights - YouTube", .leisure, .topic(.video)),
            ("Filling a 500 mL flask - YouTube", .leisure, .topic(.video)),
            ("order447_shipping.pdf", .other, nil),
            ("st447_l04.pdf", .study, .named("ST447")),
            ("ic447-S02.R", .study, .named("IC447")),
            ("cs229-pset3.ipynb", .study, .named("CS229")),
            ("Re: st447_l04.pdf - Gmail", .light, .topic(.mail))
        ]
        for (title, kind, subject) in samples {
            let item = TimeClassifier.label(for: row(1, 0, 60, "Safari", title), tag: nil)
            XCTAssertEqual(item.kind, kind, title)
            if let subject { XCTAssertEqual(item.subject, subject, title) }
        }
    }

    func testCourseEvidenceDoesNotSwallowTicketsFilesFlightsOrPersonalMessages() {
        let distractions = ["PR-123 Fix sidebar — GitHub", "BUG-789 • Site migration", "BA123 flight tracker",
                            "IMG_2024.jpg", "SEC 404 error", "GET 502 Bad Gateway",
                            "ST447 homework - WhatsApp", "ST447 — Slack", "Inbox (ST447) - Gmail"]
        for title in distractions {
            let item = TimeClassifier.label(for: row(1, 0, 60, "Safari", title), tag: nil)
            XCTAssertFalse(item.kind.isLearning, title)
        }
        for title in ["PDF 123 | ST447 Lecture 5", "st447_week04_notes.pdf", "ST447-L04",
                      "ST447 讲义", "ST447: Bootstrap | YouTube", "ST 447 — Moodle"] {
            let item = TimeClassifier.label(for: row(1, 0, 60, "Safari", title), tag: nil)
            XCTAssertEqual(item.subject, .named("ST447"), title)
        }
    }
}

extension TimeEstimateTests {
    @MainActor
    func testRepeatedClockTimesStayDistinctInChartAndActivityLabels() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 25)))
        let midnight = Int64(day.timeIntervalSince1970)
        let data = TimeEstimate.calculate(activities: [
            row(1, midnight + 3_600, midnight + 10_800, "Safari", "ST447")
        ], tags: [], start: midnight, end: midnight + 25 * 3_600)
        let language = AppLanguageManager.shared
        let saved = language.currentLanguage
        defer { language.currentLanguage = saved }
        for id in ["en", "zh-Hans"] {
            language.currentLanguage = id
            let chart = TimeTrend(data: data, mode: .day, plotHeight: 98, calendar: calendar,
                                  inspect: { _ in }, openReport: {}, drill: { _ in })
            XCTAssertEqual(chart.buckets.count, 25)
            XCTAssertEqual(chart.buckets[1].observed, 3_600)
            XCTAssertEqual(chart.buckets[2].observed, 3_600)
            XCTAssertNotEqual(chart.tooltip(1), chart.tooltip(2))

            let first = day.addingTimeInterval(3_600)
            let second = day.addingTimeInterval(7_200)
            let point = language.makeDateFormatter()
            point.timeZone = calendar.timeZone
            point.setLocalizedDateFormatFromTemplate("jm")
            let span = language.makeDateIntervalFormatter()
            span.timeZone = calendar.timeZone
            let a = TimeText.instant(first, using: point)
            let b = TimeText.instant(second, using: point)
            XCTAssertNotEqual(a, b)
            let range = TimeText.interval(from: first, to: second, using: span)
            XCTAssertTrue(range.contains(a) && range.contains(b), range)
            let session = TimeText.sessionRange(from: Int64(first.timeIntervalSince1970),
                                                to: Int64(second.timeIntervalSince1970), calendar: calendar)
            XCTAssertEqual(session, range)
            XCTAssertNotEqual(
                TimeText.interval(from: first, to: first.addingTimeInterval(300), using: span),
                TimeText.interval(from: second, to: second.addingTimeInterval(300), using: span)
            )

            // Keep the standard, compact presentation everywhere else.
            let later = second.addingTimeInterval(3_600)
            XCTAssertEqual(TimeText.instant(later, using: point), point.string(from: later))
            XCTAssertEqual(TimeText.interval(from: day, to: day.addingTimeInterval(300), using: span),
                           span.string(from: day, to: day.addingTimeInterval(300)))
        }
    }

    @MainActor
    func testRecordDaysPreserveOrderAndClocksRemainClearAtMidnightAndOnShortVisits() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 25)))
        let start = Int64(day.timeIntervalSince1970)
        let sample = TimeEstimate.calculate(activities: [
            row(1, start - 60, start + 5, "Mail"),
            row(2, start + 10, start + 17, "Safari", "ST447"),
            row(3, start + 3_600, start + 7_200, "Anki")
        ], tags: [], start: start - 300, end: start + 8_000)
        let days = TimeRecordDay.group(sample.slices.reversed(), calendar: calendar)
        XCTAssertEqual(days.map { $0.rows.count }, [2, 1])
        XCTAssertEqual(days.first?.id, day)
        XCTAssertEqual(days.flatMap(\.rows).map(\.start), sample.slices.reversed().map(\.start))
        XCTAssertEqual(TimeRecordDay.group(sample.slices.reversed().prefix(2), calendar: calendar).count, 1)
        let notes = [start + 7_200, start + 3_600, start, start - 1, start - 24 * 3_600]
        let journal = JournalDay.group(notes, by: \.self, calendar: calendar)
        XCTAssertEqual(journal.map(\.rows), [Array(notes.prefix(3)), Array(notes.suffix(2))])
        XCTAssertTrue(JournalDay.group([Int64](), by: \.self, calendar: calendar).isEmpty)
        let tiny = TimeText.sessionRange(from: start + 10, to: start + 17, calendar: calendar)
        XCTAssertTrue(tiny.contains("10") && tiny.contains("17"), tiny)
        let full = TimeText.sessionRange(from: start + 10, to: start + 17, calendar: calendar, includingDay: true)
        XCTAssertTrue(full.contains("2026") && full.contains("10") && full.contains("17"), full)
        let differentDays = TimeText.sessionRange(from: start - 60, to: start + 5, calendar: calendar)
        XCTAssertTrue(differentDays.contains("24") && differentDays.contains("25"), differentDays)
        for identifier in ["en_GB", "en_US", "zh_Hans_CN"] {
            let clock = TimeRecordClock(locale: Locale(identifier: identifier), calendar: calendar)
            XCTAssertNotEqual(clock.time(notes[0]), clock.time(notes[1]), "Repeated hour in a note list")
            XCTAssertTrue(clock.time(start, includingDay: true).contains(clock.dayTitle(day)))
            let short = clock.stamps(for: sample.slices[1])
            XCTAssertNotEqual(short.start, short.end, identifier)
            XCTAssertTrue(short.end.contains("17"), short.end)
            let midnight = clock.stamps(for: sample.slices[0])
            XCTAssertTrue(midnight.end.contains(clock.dayTitle(day)), midnight.end)
            let repeatHour = clock.stamps(for: sample.slices[2])
            XCTAssertNotEqual(repeatHour.start, repeatHour.end)
            XCTAssertTrue(repeatHour.start.contains("+1"), repeatHour.start)
        }
    }

    @MainActor
    func testChartDescriptionsAccountForEveryVisibleSegmentAndDistinguishMissingTime() throws {
        let language = AppLanguageManager.shared
        let saved = language.currentLanguage
        defer { language.currentLanguage = saved }
        let date = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 4, day: 14)))
        let start = DateRangeMode.day.bounds(for: date).start
        let data = TimeEstimate.calculate(activities: [
            row(1, start, start + 1_200, "Mail"),
            row(2, start + 1_200, start + 1_800, "Idle", idle: true),
            row(3, start + 3_600, start + 4_800, "Safari", "ST447"),
            row(4, start + 4_800, start + 5_700, "Mail")
        ], tags: [], start: start, end: start + 3 * 3_600)
        for id in ["en", "zh-Hans"] {
            language.currentLanguage = id
            let chart = TimeTrend(data: data, mode: .day, plotHeight: 98,
                                  inspect: { _ in }, openReport: {}, drill: { _ in })
            let observed = L("time.observed")
            let invested = L("time.invested")
            let routine = chart.tooltip(0)
            let routineRecorded = "\(observed) \(TimeText.duration(1_800, compact: true))"
            XCTAssertTrue(routine.split(separator: "\n").first?.contains(routineRecorded) == true, routine)
            XCTAssertTrue(routine.contains(TimeText.kind(.light)))
            XCTAssertTrue(routine.contains(TimeText.kind(.idle)))
            XCTAssertFalse(routine.contains(invested))
            let mixed = chart.tooltip(1)
            let mixedRecorded = "\(observed) \(TimeText.duration(2_100, compact: true))"
            XCTAssertTrue(mixed.split(separator: "\n").first?.contains(mixedRecorded) == true, mixed)
            XCTAssertTrue(mixed.contains("\(invested) \(TimeText.duration(1_200, compact: true))"), mixed)
            XCTAssertTrue(chart.tooltip(2).contains(L("time.range.noData")))
        }
    }

    @MainActor
    func testMenuBarMarkFitsAtNativeSizeInBothAppearances() throws {
        let mark = try XCTUnwrap(NSImage(named: "StatusBarIcon"))
        XCTAssertEqual(mark.size, NSSize(width: 18, height: 18))
        XCTAssertTrue(mark.isTemplate, "macOS should tint the recording mark for the current menu bar")
        for topic in TimeTopic.allCases {
            let symbol = SubjectSymbol.name(.topic(topic), primary: .study)
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), symbol)
        }
        for kind in TimeKind.allCases {
            let symbol = SubjectSymbol.name(.named("ST447"), primary: kind)
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), symbol)
        }
        // The system resolves the named icon. The in-window mark draws the
        // bundled artwork directly so that it never gets a second icon plate.
        let name = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleIconName") as? String)
        XCTAssertEqual(name, "Journal")
        let catalog = try XCTUnwrap(Bundle.main.image(forResource: name))
        XCTAssertTrue(catalog.representations.contains { $0.pixelsWide == 1_024 && $0.pixelsHigh == 1_024 })
        let url = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "icns"))
        let artwork = try XCTUnwrap(NSImage(contentsOf: url))
        XCTAssertTrue(artwork.representations.contains { $0.pixelsWide >= 128 && $0.pixelsHigh >= 128 })
        for dark in [false, true] {
            let symbols = HStack(spacing: 20) {
                ForEach([16, 32, 54, 128] as [CGFloat], id: \.self) { size in
                    JournalMark(side: size)
                }
                Image(nsImage: mark).renderingMode(.template)
                Image(nsImage: mark).renderingMode(.template).resizable().frame(width: 54, height: 54)
            }
            .foregroundStyle(DesignSystem.Colors.primaryText)
            .frame(width: 470, height: 156)
            .background(DesignSystem.Colors.paper)
            .environment(\.colorScheme, dark ? .dark : .light)
            try capture(symbols, name: dark ? "mark-dark" : "mark-light", dark: dark, width: 470, heights: 156...156)
        }
    }

    @MainActor
    func testLabelsAndChartMarksRemainLegibleInBothAppearances() throws {
        typealias Colors = DesignSystem.Colors
        func luminance(_ color: Color) -> CGFloat {
            guard let rgb = NSColor(color).usingColorSpace(.sRGB) else {
                XCTFail("Expected a resolved sRGB color")
                return 0
            }
            func linear(_ component: CGFloat) -> CGFloat {
                component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
                + 0.0722 * linear(rgb.blueComponent)
        }
        func contrast(_ a: Color, _ b: Color) -> CGFloat {
            let x = luminance(a), y = luminance(b)
            return (max(x, y) + 0.05) / (min(x, y) + 0.05)
        }
        for dark in [false, true] {
            let appearance = try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua))
            appearance.performAsCurrentDrawingAppearance {
                for tone in DesignSystem.StatusTone.allCases {
                    let fill = tone.buttonFill
                    XCTAssertGreaterThanOrEqual(contrast(.white, fill), 4.5, "Button label on \(tone)")
                    for background in [Colors.paper, Colors.cardBackground] {
                        XCTAssertGreaterThanOrEqual(contrast(fill, background), 3, "Button boundary for \(tone)")
                    }
                }
                for label in [Colors.primaryText, Colors.secondaryText, Colors.accentSkyBlue] {
                    XCTAssertGreaterThanOrEqual(contrast(label, LakeScene.sky), 4.5)
                }
                for surface in [Colors.paper, Colors.inset, Colors.background, Colors.cardBackground, Colors.accentWash] {
                    for label in [Colors.primaryText, Colors.secondaryText, Colors.mutedText, Colors.accentSkyBlue,
                                  Colors.positive, Colors.caution, Colors.danger] {
                        XCTAssertGreaterThanOrEqual(contrast(label, surface), 4.5, "\(label) on \(surface)")
                    }
                }
                for kind in TimeKind.allCases {
                    XCTAssertGreaterThanOrEqual(contrast(kind.chartEdge, Colors.paper), 3, kind.rawValue)
                }
            }
            let key = HStack(spacing: 10) {
                ForEach(TimeKind.allCases) { kind in
                    VStack {
                        kind.tint.overlay { TimeKindPattern(kind: kind) }
                            .frame(width: 44, height: 50)
                        Text(kind.rawValue).font(DesignSystem.Typography.caption)
                            .foregroundStyle(Colors.primaryText)
                    }
                    .frame(width: 68)
                }
            }
            .padding(10)
            .background(Colors.paper)
            .environment(\.colorScheme, dark ? .dark : .light)
            try capture(key, name: dark ? "key-dark" : "key-light", dark: dark, width: 556, heights: 80...120)
        }
    }

    @MainActor
    func testEmphasisedCategoriesMatchTheRecordsOpenedByEachTotal() throws {
        let emphasis = TimeEmphasis()
        let a = UUID(), b = UUID(), k = UUID()
        let filters: [(TimeRecordFilter, Set<TimeKind>)] = [
            (.learning, [.study, .practice]), (.deep, [.study, .project]),
            (.invested, [.study, .practice, .project]), (.active, Set(TimeKind.allCases).subtracting([.idle])),
            (.all, Set(TimeKind.allCases))
        ] + TimeKind.allCases.map { (.kind($0), Set([$0])) }
        for (filter, kinds) in filters {
            emphasis.set(filter, id: a, input: .pointer, active: true)
            for kind in TimeKind.allCases {
                XCTAssertEqual(emphasis.state(for: kind), kinds.contains(kind) ? .selected : .secondary)
            }
        }
        XCTAssertNil(TimeRecordFilter.hour(Date()).includes(.study))
        XCTAssertNil(TimeRecordFilter.subject(.named("ST447")).includes(.study))
        emphasis.set(.learning, id: k, input: .keyboard, active: true)
        emphasis.set(.deep, id: b, input: .pointer, active: true)
        emphasis.set(.kind(.idle), id: a, input: .pointer, active: false)
        XCTAssertEqual(emphasis.state(for: .project), .selected)
        XCTAssertEqual(emphasis.state(for: .practice), .secondary)
        let mixed = SubjectTotal(subject: .named("ST447"), byKind: [.practice: 3_600, .study: 1_200])
        XCTAssertEqual(emphasis.visibleKind(primary: .practice, amounts: mixed.byKind), .study)
        XCTAssertNil(emphasis.visibleKind(primary: .practice, amounts: [.study: 0, .practice: 400]))
        XCTAssertEqual(TimeText.subjectBreakdown(mixed),
                       "\(TimeText.kind(.study)) \(TimeText.duration(1_200)) · \(TimeText.kind(.practice)) \(TimeText.duration(3_600))")
        XCTAssertEqual(TimeText.subjectBreakdown(SubjectTotal(subject: .named("ST447"), byKind: [.study: 360])), "")
        emphasis.set(.deep, id: b, input: .pointer, active: false)
        XCTAssertEqual(emphasis.visibleKind(primary: .practice, amounts: mixed.byKind), .practice)
        XCTAssertEqual(emphasis.state(for: .practice), .selected)
        XCTAssertEqual(emphasis.state(for: .project), .secondary)
        emphasis.clear()
        XCTAssertTrue(TimeKind.allCases.allSatisfy { emphasis.state(for: $0) == .normal })
    }

    @MainActor
    func testSubjectDurationColumnFitsMixedUnitsInBothLanguages() {
        let language = AppLanguageManager.shared
        let saved = language.currentLanguage
        defer { language.currentLanguage = saved }
        let items = [Int64(7), 2_880, 3_600, 3_660, 53_820, 1_284_180, 14_222_200].map {
            SubjectTotal(subject: .named("ST447"), byKind: [.study: $0])
        }
        for id in ["en", "zh-Hans"] {
            language.currentLanguage = id
            for count in 1...items.count {
                let column = SubjectMeasure.durationWidth(for: items.prefix(count))
                let display = Text(verbatim: TimeText.duration(items[count - 1].seconds, compact: true))
                    .font(.system(size: 14, weight: .medium).monospacedDigit())
                    .fixedSize()
                let width = NSHostingView(rootView: display).fittingSize.width
                XCTAssertGreaterThanOrEqual(column, width, "\(id) \(count)")
                XCTAssertLessThan(column, 136)
            }
        }
    }

    @MainActor
    func testActivitySharesUseEveryRecordedSecondExactlyOnce() throws {
        let start: Int64 = 1_790_000_000
        let data = TimeEstimate.calculate(activities: [
            row(1, start, start + 3_600, "Safari", "ST447"),
            row(2, start + 4_200, start + 6_000, "Anki"),
            row(3, start + 6_000, start + 6_599, "Mail"),
            row(4, start + 6_599, start + 6_600, "Idle", idle: true)
        ], tags: [], start: start, end: start + 7_200)
        let parts = ActivityShare.segments(in: data)
        XCTAssertEqual(parts.map(\.kind), [.study, .practice, .light, .idle])
        XCTAssertEqual(data.observed, 6_000)
        XCTAssertEqual(parts.first?.start, 0)
        XCTAssertEqual(parts.last?.end, 1)
        for (a, b) in zip(parts, parts.dropFirst()) {
            XCTAssertEqual(a.end, b.start)
        }
        for part in parts {
            XCTAssertEqual((part.end - part.start) * Double(data.observed),
                           Double(data.seconds(part.kind)), accuracy: 0.0001)
        }
        let solo = TimeEstimate.calculate(activities: [row(5, start, start + 1, "Mail")],
                                          tags: [], start: start, end: start + 100)
        let only = try XCTUnwrap(ActivityShare.segments(in: solo).first)
        XCTAssertEqual(only.start, 0)
        XCTAssertEqual(only.end, 1)
        let empty = TimeEstimate.calculate(activities: [], tags: [], start: start, end: start + 100)
        XCTAssertTrue(ActivityShare.segments(in: empty).isEmpty)
    }

    @MainActor
    func testBriefActivityHasAnInkMarkWithoutChangingItsScale() {
        let mark = { (seconds: Int64) in
            TimeTrend.mark(seconds: seconds, peak: 3_600, height: 90)
        }
        XCTAssertEqual(mark(0), .empty)
        XCTAssertEqual(mark(1), .trace)
        XCTAssertEqual(mark(7), .trace)
        XCTAssertEqual(mark(1_800), .bar(45))
        XCTAssertEqual(mark(3_600), .bar(90))
        XCTAssertEqual(TimeTrend.mark(seconds: 0, peak: 0, height: 90), .empty)
        XCTAssertEqual(TimeTrend.mark(seconds: 7, peak: 7, height: 90), .bar(90))
    }

    /// The short main window, variable month lengths and sparse days exercise
    /// different layouts than the large, fully populated Overview fixture.
    @MainActor
    func testEmptyOverviewDistinguishesCurrentAndPastPeriodsAtBothSizes() throws {
        let language = AppLanguageManager.shared
        let saved = language.currentLanguage
        defer { language.currentLanguage = saved }
        for id in ["en", "zh-Hans"] {
            language.currentLanguage = id
            for width: CGFloat in [340, 744] {
                let dark = (id == "en") == (width > 400)
                let board = VStack(spacing: 21) {
                    EmptyTimeOverview(mode: .day, current: true, recording: true, edge: .window)
                    Divider()
                    EmptyTimeOverview(mode: .month, current: false, recording: false)
                }
                .frame(width: width)
                .fixedSize(horizontal: false, vertical: true)
                .padding(24)
                .background(DesignSystem.Colors.paper)
                .environment(\.locale, language.currentLocale)
                .environment(\.colorScheme, dark ? .dark : .light)
                try capture(board, name: "\(id)-quiet-\(Int(width))", dark: dark, width: width + 48, heights: 511...678)
            }
        }
    }

    @MainActor
    func testShortOverviewKeepsSparseAndMultiDayTotalsVisible() throws {
        let language = AppLanguageManager.shared
        let saved = language.currentLanguage
        defer { language.currentLanguage = saved }
        let date = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 7, day: 16)))
        let inputs: [(mode: DateRangeMode, width: CGFloat, count: Int, dark: Bool)] = [
            (.day, 382, 1, true), (.day, 630, 1, false), (.week, 716, 7, false), (.month, 534, 31, true)
        ]
        for (mode, width, count, dark) in inputs {
            let bounds = mode.bounds(for: date)
            var events = [ActivityRow]()
            for day in 0..<count where day % 5 != 3 {
                let start = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: day, to: Date(timeIntervalSince1970: TimeInterval(bounds.start))))
                let hour = Int64(start.timeIntervalSince1970) + 9 * 3_600
                let index = Int64(day * 5)
                events.append(row(index + 1, hour, hour + 7, "Mail"))
                if mode == .day { continue }
                events.append(row(index + 2, hour + 120, hour + 3_600 * Int64(1 + day % 3),
                                  "Preview", day % 2 == 0 ? "ST447" : "Machine Learning"))
                events.append(row(index + 3, hour + 14_400, hour + 16_800, "Anki"))
                if day.isMultiple(of: 2) {
                    events.append(row(index + 4, hour + 18_000, hour + 25_800, "Xcode", "Atlas — AtlasApp.swift"))
                }
                events.append(row(index + 5, hour + 28_800, hour + 30_600, "Idle", idle: true))
            }
            let data = TimeEstimate.calculate(activities: events, tags: [], start: bounds.start, end: bounds.end)
            if mode == .day {
                XCTAssertTrue(data.subjects.isEmpty)
                XCTAssertEqual(data.observed, 7)
            }
            for id in ["en", "zh-Hans"] {
                language.currentLanguage = id
                let board = VStack(alignment: .leading, spacing: 14) {
                    TimeOverviewHeader(mode: .constant(mode), date: .constant(date), loading: false, reload: {})
                    TimeBreakdown(data: data, mode: mode, showAll: .constant(false),
                                  inspect: { _ in }, openReport: {}, drill: { _ in }, compactHeight: true)
                }
                .frame(width: width, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(18)
                .background(DesignSystem.Colors.paper)
                .environment(\.locale, language.currentLocale)
                .environment(\.colorScheme, dark ? .dark : .light)
                try capture(board, name: "\(id)-\(Int(width))", dark: dark,
                            width: width + 36, heights: 420...(width < 600 ? 1_120 : 685))
            }
        }
    }

    @MainActor
    func testReportStylingPreservesPlainTextAndLongTitlesFitInTheNarrowSheet() throws {
        let language = AppLanguageManager.shared
        let saved = language.currentLanguage
        defer { language.currentLanguage = saved }
        let date = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 4, day: 14)))
        let bounds = DateRangeMode.week.bounds(for: date)
        let noon = bounds.start + 43_200
        let project = "Café · 项目 A — " + String(repeating: "Design and research ", count: 4) + "2026"
        let data = TimeEstimate.calculate(activities: [
            row(1, noon, noon + 5_400, "Safari", "ST447 • Lecture notes"),
            row(2, noon + 6_000, noon + 7_800, "Preview", "PRIVATE TITLE • " + project, tag: 7),
            row(3, noon + 8_000, noon + 8_600, "Safari", "Concert - YouTube"),
            row(4, noon + 9_000, noon + 9_023, "Mail"),
            row(5, noon + 86_400, noon + 88_200, "Anki")
        ], tags: [TagRow(id: 7, name: "Project / " + project, color: nil)], start: bounds.start, end: bounds.end)
        for id in ["en", "zh-Hans"] {
            language.currentLanguage = id
            let dateLabel = id == "en" ? "Apr 13–19, 2026" : "2026年4月13日–19日"
            for all in [false, true] {
                let text = TimeText.report(data, dateLabel: dateLabel, mode: .week, includeAll: all)
                let preview = TimeReportTypography.style(text)
                XCTAssertEqual(Array(String(preview.characters).utf8), Array(text.utf8))
                XCTAssertFalse(text.contains("PRIVATE TITLE"))
                XCTAssertEqual(text.contains(TimeText.kind(.leisure)), all)
                XCTAssertNotNil(preview.runs.first?.font)
            }
            let dark = id == "en"
            let sheet = TimeReportView(data: data, dateLabel: dateLabel, mode: .week)
                .frame(width: 490, height: 510)
                .environment(\.locale, language.currentLocale)
                .environment(\.colorScheme, dark ? .dark : .light)
            try capture(sheet, name: "\(id)-report-490", dark: dark, width: 490, heights: 510...510)
            let records = TimeRecordsView(data: data, filter: .all)
                .frame(width: 530, height: 510)
                .environment(\.locale, language.currentLocale)
                .environment(\.colorScheme, dark ? .dark : .light)
            try capture(records, name: "\(id)-records-530", dark: dark, width: 530, heights: 510...510)
            let original = try XCTUnwrap(data.slices.first)
            let filter = TimeRecordFilter.hour(Date(timeIntervalSince1970: TimeInterval(noon)))
            let part = try XCTUnwrap(filter.match(original))
            XCTAssertLessThan(part.seconds, original.seconds)
            XCTAssertEqual(part.source.endTime, original.end)
            for item in [part, try XCTUnwrap(data.slices.dropFirst().first)] {
                let editor = TimeCorrectionView(item: item, onSave: {})
                    .fixedSize()
                    .environment(\.locale, language.currentLocale)
                    .environment(\.colorScheme, dark ? .dark : .light)
                try capture(editor, name: "\(id)-correction-\(item.seconds)", dark: dark,
                            width: 488, heights: 270...490)
            }
        }
    }

    @MainActor
    func testOverviewColumnsKeepLocalizedKeysAndTheDividerInsideTheAvailableWidth() {
        for key: CGFloat in [252, 279.5, 375] {
            for gap: CGFloat in [44, 54] {
                let threshold = 260 + gap + key
                for width: CGFloat in [348, threshold - 0.5, threshold, threshold + 1, 740.5, 1_048] {
                    let layout = TimePairLayout.frames(width: width, keyWidth: key, gap: gap) { left, right in
                        (left < 360 ? 244 : 216, right < 310 ? 287 : 255)
                    }
                    let bounds = CGRect(origin: .zero, size: layout.size)
                    XCTAssertTrue(bounds.contains(layout.subjects))
                    XCTAssertTrue(bounds.contains(layout.activities))
                    XCTAssertTrue(bounds.contains(layout.rule))
                    XCTAssertFalse(layout.subjects.intersects(layout.activities))
                    XCTAssertFalse(layout.subjects.intersects(layout.rule))
                    XCTAssertFalse(layout.activities.intersects(layout.rule))
                    if width < threshold {
                        XCTAssertEqual(layout.activities.minY, layout.subjects.height + gap)
                        XCTAssertEqual(layout.activities.width, width)
                        XCTAssertEqual(layout.rule.height, 1)
                    } else {
                        XCTAssertGreaterThanOrEqual(layout.subjects.width, 260)
                        XCTAssertGreaterThanOrEqual(layout.activities.width, key)
                        XCTAssertEqual(layout.activities.maxX, width, accuracy: 0.01)
                        XCTAssertEqual(layout.rule.width, 1)
                    }
                }
            }
        }
    }

    @MainActor
    func testNewWindowFramesFitACompactDesktopAndPreserveThePreferredSizeOnLargeScreens() {
        for (standard, minimum) in [
            (AppWindowMetrics.welcomeDefault, AppWindowMetrics.welcomeMinimum),
            (AppWindowMetrics.dashboardDefault, AppWindowMetrics.dashboardMinimum),
            (AppWindowMetrics.preferencesDefault, AppWindowMetrics.preferencesMinimum)
        ] {
            let large = CGSize(width: 1440, height: 820)
            XCTAssertEqual(AppWindowMetrics.initialFrameSize(standard, minimum: minimum, visible: large), standard)
            let small = CGSize(width: 1024, height: 677)
            let size = AppWindowMetrics.initialFrameSize(standard, minimum: minimum, visible: small)
            XCTAssertLessThanOrEqual(size.width, 992)
            XCTAssertLessThanOrEqual(size.height, 677)
            XCTAssertEqual(AppWindowMetrics.initialFrameSize(standard, minimum: minimum, visible: .zero), minimum)
        }
    }

    @MainActor
    func testMenuStatusFitsWithoutTruncatingTheSaveWarning() throws {
        let language = AppLanguageManager.shared
        let saved = language.currentLanguage
        defer { language.currentLanguage = saved }
        let states: [CaptureRuntimePresentationState] = [
            .recording, .paused, .setupRequired, .archivePreparing, .archiveUnavailable, .captureSaveFailed
        ]
        let inset = DesignSystem.Spacing.lg
        for id in ["en", "zh-Hans"] {
            language.currentLanguage = id
            let locale = language.currentLocale
            for state in states {
                // A constrained frame can pass even with an ellipsis. Measure
                // the uncompressed header, then render it at both real sizes.
                let header = MenuStatusHeader(state: state, openCaptureHealth: {}, openSettings: {})
                    .fixedSize()
                    .environment(\.locale, locale)
                let width = NSHostingView(rootView: header).fittingSize.width
                XCTAssertLessThanOrEqual(width + inset * 2, AppWindowMetrics.popoverMinimum.width,
                                         "Menu status \(state) in \(id) needs \(width) points before insets")
            }
            for width in [AppWindowMetrics.popoverMinimum.width, AppWindowMetrics.popoverDefault.width] {
                let dark = (id == "en") == (width == AppWindowMetrics.popoverDefault.width)
                let sample = VStack(spacing: 14) {
                    ForEach(states.indices, id: \.self) { index in
                        MenuStatusHeader(state: states[index], openCaptureHealth: {}, openSettings: {})
                    }
                }
                .padding(inset)
                .frame(width: width)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(DesignSystem.Colors.primaryText)
                .background(DesignSystem.Colors.paper)
                .environment(\.locale, locale)
                .environment(\.colorScheme, dark ? .dark : .light)
                try capture(sample, name: "\(id)-status-\(Int(width))", dark: dark,
                            width: width, heights: 265...310)
            }
        }
    }

    @MainActor
    func testWelcomeExampleFitsBothWindowWidthsAndMatchesTheStudyTotal() throws {
        let language = AppLanguageManager.shared
        let saved = language.currentLanguage
        defer { language.currentLanguage = saved }
        XCTAssertEqual(WelcomeGuide.sample.reduce(0) { $0 + $1.seconds }, 3 * 3_600 + 40 * 60)
        XCTAssertTrue(WelcomeGuide.sample.allSatisfy { $0.byKind.keys.allSatisfy(\.isLearning) })
        for id in ["en", "zh-Hans"] {
            language.currentLanguage = id
            for size in [AppWindowMetrics.welcomeMinimum, AppWindowMetrics.welcomeDefault] {
                let small = size.width < 800
                let dark = (id == "en") != small
                let rail = max(172, size.width / 4)
                let inset = CGFloat(small ? 20 : 36)
                let guide = WelcomeGuide()
                    .padding(.horizontal, inset)
                    .frame(width: size.width - rail)
                    .fixedSize(horizontal: false, vertical: true)
                    .environment(\.locale, language.currentLocale)
                XCTAssertLessThanOrEqual(NSHostingView(rootView: guide).fittingSize.height, small ? 620 : 457)
                let view = HStack(spacing: 0) {
                    WelcomeSidebar(selected: .constant(.value), visited: [.value],
                                   focusTitle: "onboarding.v2.focus.value.title",
                                   focusDetail: "onboarding.v2.focus.value.detail")
                        .frame(width: rail)
                    VStack(spacing: small ? 14 : 24) {
                        WelcomeHeading(title: "onboarding.v2.value.title", summary: "onboarding.v2.value.summary",
                                       compact: small)
                            .padding(.horizontal, inset)
                        ScrollView { guide }
                    }
                    .padding(.top, inset)
                }
                .frame(width: size.width, height: size.height)
                .background(DesignSystem.Colors.paper)
                .environment(\.colorScheme, dark ? .dark : .light)
                .environment(\.locale, language.currentLocale)
                try capture(view, name: "\(id)-welcome-\(Int(size.width))", dark: dark, width: size.width,
                            heights: size.height...size.height)
            }
        }
    }

    @MainActor
    func testQuickCaptureUsesOneHeaderAndWrapsOnlyTheSideColumn() throws {
        let language = AppLanguageManager.shared
        let saved = language.currentLanguage
        defer { language.currentLanguage = saved }
        let gap = DesignSystem.Spacing.md
        let padding = DesignSystem.Spacing.lg
        let minimum = AppWindowMetrics.quickMarkerMinimum.width
        let standard = AppWindowMetrics.quickMarkerDefault.width

        for id in ["en", "zh-Hans"] {
            language.currentLanguage = id
            for mode in QuickMarkerMode.allCases {
                let dark = mode == .interval
                let header = QuickCaptureHeader(mode: .constant(mode), isSubmitting: false, onClose: {})
                    .environment(\.locale, language.currentLocale)
                let ideal = NSHostingView(rootView: header.fixedSize()).fittingSize
                XCTAssertLessThanOrEqual(ideal.width, minimum - padding * 2, "\(id) \(mode)")
                let page = header
                    .frame(width: minimum - padding * 2)
                    .padding(padding)
                    .background(DesignSystem.Colors.paper)
                    .environment(\.colorScheme, dark ? .dark : .light)
                try capture(page, name: "\(id)-capture-\(mode.rawValue)-\(Int(minimum))", dark: dark,
                            width: minimum, heights: 70...72)
            }
        }
        for width in [minimum, standard] {
            let example = QuickCaptureColumns {
                Color.clear.frame(height: 110)
            } context: {
                Color.clear.frame(height: 184)
            }
            .frame(width: width - padding * 2)
            .fixedSize(horizontal: false, vertical: true)
            let measured = NSHostingView(rootView: example).fittingSize
            XCTAssertEqual(measured.width, width - padding * 2, accuracy: 1)
            XCTAssertEqual(measured.height, width == minimum ? 110 + gap + 184 : 184, accuracy: 1)
        }
    }

    @MainActor
    func testJournalEmptyStatesFitNarrowColumnsInEachAppearance() throws {
        let language = AppLanguageManager.shared
        let saved = language.currentLanguage
        defer { language.currentLanguage = saved }
        let asset = try XCTUnwrap(NSImage(named: "Vignettes"))
        XCTAssertEqual(asset.size.width, asset.size.height)
        for id in ["en", "zh-Hans"] {
            language.currentLanguage = id
            for dark in [false, true] {
                let page = Grid(horizontalSpacing: 22, verticalSpacing: 14) {
                    GridRow {
                        PagePlaceholder(title: "notes.library.empty", detail: "notes.library.empty_detail",
                                        icon: "note.text", vignette: .notebook)
                        PagePlaceholder(title: "timeline.work_blocks.empty", detail: "timeline.work_blocks.empty_detail",
                                        icon: "clock", vignette: .watch)
                    }
                    GridRow {
                        PagePlaceholder(title: "pending_review.empty.title", detail: "pending_review.empty.paused_detail",
                                        icon: "pause.circle", tone: .warning, vignette: .postcards)
                        PagePlaceholder(title: "insights.work_blocks.empty", detail: "insights.work_blocks.empty_detail",
                                        icon: "chart.xyaxis.line", vignette: .telescope)
                    }
                }
                .frame(width: 636)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .background(DesignSystem.Colors.paper)
                .environment(\.colorScheme, dark ? .dark : .light)
                .environment(\.locale, language.currentLocale)
                try capture(page, name: "\(id)-empty-\(dark ? "dark" : "light")", dark: dark, width: 660,
                            heights: 405...562)
            }
        }
    }

    @MainActor
    func testIllustratedSettingsHeadersAndSupportActionsWrapWithThePane() throws {
        for height in [AppWindowMetrics.preferencesMinimum.height, AppWindowMetrics.preferencesDefault.height, 900] {
            let limit = HealthCheckDetailsView.heightLimit(in: height)
            XCTAssertGreaterThanOrEqual(limit, 400)
            XCTAssertLessThanOrEqual(limit, height - 60)
        }
        XCTAssertEqual(HealthCheckDetailsView.heightLimit(in: 0), 400)
        let language = AppLanguageManager.shared
        let saved = language.currentLanguage
        defer { language.currentLanguage = saved }
        let atlas = try XCTUnwrap(NSImage(named: "Navigation"))
        XCTAssertEqual(atlas.size.width, atlas.size.height)
        XCTAssertGreaterThanOrEqual(atlas.size.width / 2, 128)
        for id in ["en", "zh-Hans"] {
            language.currentLanguage = id
            for width: CGFloat in [304, 596] {
                let dark = (id == "en") == (width > 400)
                let sample = VStack(alignment: .leading, spacing: 20) {
                    PreferencesPageLayout(titleKey: "preferences.general", descriptionKey: "preferences.general.description",
                                          illustration: .compass) {}
                    PreferencesPageLayout(titleKey: "preferences.privacy", descriptionKey: "privacy.page.description",
                                          illustration: .lock) {}
                    PreferencesPageLayout(titleKey: "preferences.tags", descriptionKey: "preferences.tags.description",
                                          illustration: .index, statusText: L("preferences.sidebar.tags"),
                                          statusSystemImage: "tag") {}
                    PreferencesPageLayout(titleKey: "preferences.support", descriptionKey: "support.page.description",
                                          illustration: .lighthouse) {
                        JournalSection(title: "support.identity.title") {
                            MetadataLine(spacing: 10, lineSpacing: 10) {
                                Button(L("support.actions.check_updates"), systemImage: "arrow.down.circle") {}
                                Button(L("support.identity.open_upgrade_guide"), systemImage: "book") {}
                                Button(L("support.identity.copy_summary"), systemImage: "doc.on.doc") {}
                                Button(L("support.actions.open_app_support"), systemImage: "folder") {}
                            }
                        }
                    }
                }
                .frame(width: width)
                .fixedSize(horizontal: false, vertical: true)
                .padding(20)
                .background(DesignSystem.Colors.paper)
                .environment(\.colorScheme, dark ? .dark : .light)
                .environment(\.locale, language.currentLocale)
                try capture(sample, name: "\(id)-preferences-\(Int(width))", dark: dark, width: width + 40,
                            heights: width < 400 ? 490...755 : 414...552)
            }
        }
    }

    @MainActor
    func testCategoryKeyUsesTheSavedSwatchAndKeepsMissingPresetsDistinct() throws {
        let tags = [
            TagRow(id: 3, name: "CODING", color: "#375B22"),
            TagRow(id: 5, name: "Reading", color: nil),
            TagRow(id: 8, name: "Study/Research", color: "#7D356D")
        ]
        let key = StarterCategoryPreview(tags: tags)
        let coding = try XCTUnwrap(key.items.first { $0.preset == "Coding" })
        XCTAssertEqual(coding.name, "CODING")
        XCTAssertEqual(coding.colorHex, "#375B22")
        let reading = try XCTUnwrap(key.items.first { $0.preset == "Reading" })
        XCTAssertTrue(reading.isReady)
        XCTAssertNil(reading.colorHex)
        let missing = try XCTUnwrap(key.items.first { $0.preset == "Meetings" })
        XCTAssertFalse(missing.isReady)
        XCTAssertEqual(missing.colorHex, DatabaseService.defaultTags.first { $0.name == "Meetings" }?.color)
        XCTAssertEqual(key.items.filter(\.isReady).count, 3)
        let language = AppLanguageManager.shared
        let saved = language.currentLanguage
        defer { language.currentLanguage = saved }
        for id in ["en", "zh-Hans"] {
            language.currentLanguage = id
            for width: CGFloat in [352, 610] {
                let dark = (width > 400) == (id == "en")
                let sample = JournalSection(title: "tags.review.title", summary: {
                    JournalCount(title: "tags.review.total", value: "108")
                    JournalCount(title: "tags.review.starters", value: "3", tone: .warning)
                    JournalCount(title: "tags.review.custom", value: "105")
                }) {
                    key
                    MetadataLine(spacing: 8, lineSpacing: 8) {
                        Button(L("tags.review.restore_starters"), systemImage: "arrow.clockwise") {}
                        Button(L("tags.review.add_custom"), systemImage: "plus") {}
                    }
                }
                .frame(width: width)
                .fixedSize(horizontal: false, vertical: true)
                .padding(20)
                .background(DesignSystem.Colors.paper)
                .environment(\.colorScheme, dark ? .dark : .light)
                .environment(\.locale, language.currentLocale)
                try capture(sample, name: "\(id)-key-\(Int(width))", dark: dark, width: width + 40,
                            heights: width < 400 ? 270...464 : 175...328)
            }
        }
    }

    @MainActor
    func testReportComposerWrapsAndKeepsBothTemplatesAndTheFullFolderPath() throws {
        let language = AppLanguageManager.shared
        let saved = language.currentLanguage
        defer { language.currentLanguage = saved }
        XCTAssertEqual(ReportFolderKind.allCases.map(\.locationID), ["daily", "weekly", "csv"])
        let path = "/Users/Example/Library/Mobile Documents/Research/Field notes/Logs/课程与项目 🛶"
        for location in [path, "/", "/空 格/😀/🛶", "/tmp/\u{0301}.md", L("reports.folder.not_set")] {
            XCTAssertEqual(String(ExportFolderLabel(location: location).displayText.characters), location)
            XCTAssertEqual(String(ExportFolderLabel(location: location, hasIssue: true).displayText.characters), location)
        }
        for id in ["en", "zh-Hans"] {
            language.currentLanguage = id
            for width: CGFloat in [312, 698] {
                let dark = (id == "en") == (width > 400)
                let kind: ReportKind = (id == "zh-Hans") == dark ? .weekly : .daily
                let preset = ReportTemplatePreset.retrospective
                let template = kind == .daily
                    ? preset.dailyTemplate(languageIdentifier: id)
                    : preset.weeklyTemplate(languageIdentifier: id)
                let variables = L(kind == .daily ? "reports.template_variables.daily" : "reports.template_variables.weekly")
                XCTAssertEqual(variables.split(separator: " ").count, 14)
                XCTAssertTrue(variables.contains("{{notes}}"))
                XCTAssertTrue(variables.contains(kind == .daily ? "{{date}}" : "{{week_range}}"))
                let sample = VStack(alignment: .leading, spacing: 18) {
                    ExportFolderChoices { _ in }
                    ExportFolderLabel(location: path)
                    ReportComposer(kind: kind, templateText: .constant(template), notes: .constant(""),
                                   selectedPreset: .constant(preset), presetPreview: template,
                                   resetTemplate: {}, applyPreset: {})
                }
                .frame(width: width)
                .fixedSize(horizontal: false, vertical: true)
                .padding(20)
                .background(DesignSystem.Colors.paper)
                .environment(\.colorScheme, dark ? .dark : .light)
                .environment(\.locale, language.currentLocale)
                try capture(sample, name: "\(id)-composer-\(Int(width))", dark: dark, width: width + 40,
                            heights: width < 400 ? 926...1_110 : 599...759)
            }
        }
    }

    @MainActor
    func testReportComposerRetainsTheActiveEditorsAndSelectionsAcrossTheColumnBreak() throws {
        let template = "## {{date}}\nProject notes"
        let notes = "读完了 §2，下一步是练习"
        let editor = ReportComposer(kind: .daily, templateText: .constant(template), notes: .constant(notes),
                                    selectedPreset: .constant(.retrospective), presetPreview: "{{date}}",
                                    resetTemplate: {}, applyPreset: {})
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 1030), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: editor)
        host.sizingOptions = []
        window.contentView = host
        host.layoutSubtreeIfNeeded()

        func fields(in view: NSView) -> [NSTextView] {
            if let field = view as? NSTextView, field.isEditable { return [field] }
            return view.subviews.flatMap { fields(in: $0) }
        }
        let originals = fields(in: host)
        XCTAssertEqual(originals.count, 2)
        let source = try XCTUnwrap(originals.first { $0.string == template })
        let memo = try XCTUnwrap(originals.first { $0.string == notes })
        let selection = NSRange(location: 3, length: 8)
        let insertion = NSRange(location: 5, length: 0)
        source.setSelectedRange(selection)
        memo.setSelectedRange(insertion)
        let originalWidth = source.visibleRect.width
        for width in [CGFloat(312), 631, 632, 700] {
            window.setContentSize(NSSize(width: width, height: 1030))
            host.layoutSubtreeIfNeeded()
            let current = fields(in: host)
            XCTAssertFalse(window.isVisible)
            XCTAssertEqual(current.count, 2)
            XCTAssertTrue(current.contains { $0 === source } && current.contains { $0 === memo })
            XCTAssertEqual(source.string, template)
            XCTAssertEqual(memo.string, notes)
            XCTAssertEqual(source.selectedRange(), selection)
            XCTAssertEqual(memo.selectedRange(), insertion)
            if width == 312 { XCTAssertLessThan(source.visibleRect.width, originalWidth) }
            if width == 700 { XCTAssertEqual(source.visibleRect.width, originalWidth, accuracy: 1) }
        }
    }

    @MainActor
    func testWorkPatternNavigationAndSessionLabelsFitShortAndWideRows() throws {
        let language = AppLanguageManager.shared
        let saved = language.currentLanguage
        defer { language.currentLanguage = saved }
        let day = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 4, day: 14)))
        let start = Int64(day.timeIntervalSince1970) + 54_000
        for id in ["en", "zh-Hans"] {
            language.currentLanguage = id
            for width: CGFloat in [352, 710] {
                let dark = (id == "en") == (width < 500)
                let content = VStack(alignment: .leading, spacing: 18) {
                    DateNavigationHeader(
                        title: "insights.work_blocks.title", subtitle: DateRangeMode.week.displaySubtitle(for: day),
                        dateRangeMode: .constant(.week), selectedDate: .constant(day), isLoading: false,
                        isTodaySelected: false, accessibilityPrefix: "insights.workBlocks",
                        onPreviousDay: {}, onNextDay: {}, onToday: {}, onRefresh: {}
                    )
                    JournalDayHeading(title: TimeRecordClock(locale: language.currentLocale).dayTitle(day))
                    JournalRow(highlighted: true) {
                        HStack(alignment: .top, spacing: 12) {
                            SessionTimeLabel(range: TimeText.sessionRange(from: start, to: start + 5_400),
                                             seconds: 5_400)
                            VStack(alignment: .leading, spacing: 5) {
                                Text("ST447 · Lecture notes").font(.headline)
                                MetadataLine {
                                    Label("pending_review.source.automatic", systemImage: "sparkles")
                                    Label("ST447", systemImage: "tag")
                                    Label("timeline.work_blocks.reviewed", systemImage: "checkmark.seal")
                                }
                                .font(DesignSystem.Typography.caption)
                                .foregroundStyle(DesignSystem.Colors.secondaryText)
                            }
                        }
                    }
                }
                .frame(width: width)
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
                .background(DesignSystem.Colors.paper)
                .environment(\.locale, language.currentLocale)
                .environment(\.colorScheme, dark ? .dark : .light)
                try capture(content, name: "\(id)-sessions-\(Int(width))", dark: dark,
                            width: width + 32, heights: 170...325)
                let figures = VStack(spacing: 16) {
                    SessionFigures(seconds: 25_000, count: 8, context: .history(average: 3_125, reviewed: 5))
                    SessionFigures(seconds: 10_593_400, count: 12_547, context: .review(days: 243, notes: 18))
                }
                .frame(width: width)
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
                .background(DesignSystem.Colors.paper)
                .environment(\.locale, language.currentLocale)
                .environment(\.colorScheme, dark ? .dark : .light)
                let compact = width < 500
                try capture(figures, name: "\(id)-figures-\(Int(width))", dark: dark,
                            width: width + 32, heights: compact ? 300...382 : 170...238)
            }
        }
    }

    /// Render the real overview without ordering a window on screen or sending input.
    @MainActor
    func testTimeOverviewFitsNarrowAndWideWindowsInBothLanguages() throws {
        let language = AppLanguageManager.shared
        let saved = language.currentLanguage
        defer { language.currentLanguage = saved }
        let date = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 4, day: 14)))
        let bounds = DateRangeMode.day.bounds(for: date)
        let morning = bounds.start + 9 * 3_600
        let data = TimeEstimate.calculate(activities: [
            row(1, morning, morning + 5_400, "Safari", "ST447 • Lecture notes"),
            row(2, morning + 5_400, morning + 6_600, "Mail"),
            row(3, morning + 7_200, morning + 10_800, "Preview", "Machine Learning"),
            row(4, morning + 10_800, morning + 12_300, "Safari", "Concert - YouTube"),
            row(5, morning + 12_300, morning + 12_900, "Idle", idle: true),
            row(6, morning + 14_400, morning + 22_200, "Xcode", "Atlas — AtlasApp.swift"),
            row(7, morning + 22_800, morning + 25_200, "Safari", "Quantum Mechanics"),
            row(8, morning + 25_200, morning + 27_000, "Anki"),
            row(9, morning + 27_600, morning + 28_800, "Safari")
        ], tags: [], start: bounds.start, end: bounds.end)
        let filter = TimeRecordFilter.kind(.study)
        let courses = data.slices.compactMap(filter.match)
        XCTAssertEqual(courses.count, 3)
        XCTAssertEqual(courses.reduce(0) { $0 + $1.seconds }, 3 * 3_600 + 10 * 60)
        let year = DateRangeMode.year.bounds(for: date)
        // Force all secondary metrics to display minutes as well as four-digit hours.
        let studyEnd = year.start + 3_950 * 3_600 + 48 * 60
        let idleStart = year.end - 1_000 * 3_600 - 21 * 60
        let annual = TimeEstimate.calculate(activities: [
            row(1, year.start, studyEnd, "Safari", "ST447"),
            row(2, studyEnd, idleStart, "Xcode", "Atlas — Main.swift"),
            row(3, idleStart, year.end, "Idle", idle: true)
        ], tags: [], start: year.start, end: year.end)
        for id in ["en", "zh-Hans"] {
            language.currentLanguage = id
            let english = id == "en"
            XCTAssertEqual(TimeText.duration(3_600), english ? "1h" : "1 小时")
            XCTAssertEqual(TimeText.duration(3_900, compact: true), english ? "1h 05m" : "1 小时 05 分")
            XCTAssertEqual(TimeText.duration(0), english ? "0m" : "0 分")
            XCTAssertEqual(TimeText.duration(42), english ? "42s" : "42 秒")
            for width: CGFloat in [348, 368, 448, 768, 1_000] {
                let selectedMode: DateRangeMode = width == 348 ? .year : .day
                let dark = (width == 768 || width == 368) == english
                let board = VStack(alignment: .leading, spacing: 16) {
                    TimeOverviewHeader(mode: .constant(selectedMode), date: .constant(date), loading: false, reload: {})
                    TimeBreakdown(data: selectedMode == .year ? annual : data, mode: selectedMode, showAll: .constant(false),
                                  inspect: { _ in }, openReport: {}, drill: { _ in })
                }
                .frame(width: width, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(18)
                .background(DesignSystem.Colors.paper)
                .environment(\.locale, language.currentLocale)

                let size = try capture(board.environment(\.colorScheme, dark ? .dark : .light),
                                       name: "\(id)-\(Int(width))", dark: dark, width: width + 36, heights: 450...1_250)
                if width == 768 {
                    let emphasis = TimeEmphasis()
                    let focus: TimeRecordFilter = english ? .deep : .learning
                    emphasis.set(focus, id: UUID(), input: .keyboard, active: true)
                    let highlighted = board.environment(emphasis)
                        .environment(\.colorScheme, dark ? .dark : .light)
                    let focusedSize = try capture(highlighted, name: "\(id)-emphasis-768", dark: dark,
                                                  width: width + 36, heights: 450...1_250)
                    XCTAssertEqual(size, focusedSize, "Emphasis may not move the chart or the lists")
                    let selected = data.slices.compactMap(focus.match).reduce(Int64(0)) { $0 + $1.seconds }
                    XCTAssertEqual(selected, english ? data.deep : data.learning)
                    let alternate = try capture(board.environment(\.colorScheme, dark ? .light : .dark),
                                                name: "\(id)-768-\(dark ? "light" : "dark")",
                                                dark: !dark, width: width + 36, heights: 450...1_250)
                    XCTAssertEqual(size, alternate, "Switching appearance should not move the chart or the lists")
                }
            }
            for dark in [false, true] {
                let records = TimeRecordsView(data: data, filter: filter)
                    .fixedSize()
                    .environment(\.locale, language.currentLocale)
                    .environment(\.colorScheme, dark ? .dark : .light)
                try capture(records, name: "\(id)-records-\(dark ? "dark" : "light")", dark: dark,
                            width: 660, heights: 460...560)
            }
            let menu = VStack(spacing: 12) {
                MenuStudySummary(learning: nil)
                MenuStudySummary(learning: 0)
                MenuStudySummary(learning: 3_600 * 18 + 59 * 60)
            }
            .frame(width: AppWindowMetrics.popoverMinimum.width - 32)
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)
            .background(DesignSystem.Colors.paper)
            .environment(\.locale, language.currentLocale)
            .environment(\.colorScheme, english ? .dark : .light)
            try capture(menu, name: "\(id)-menu", dark: english, width: AppWindowMetrics.popoverMinimum.width,
                        heights: 280...360)
        }
    }

    @MainActor
    @discardableResult
    private func capture(_ view: some View, name: String, dark: Bool, width: CGFloat,
                         heights: ClosedRange<CGFloat>) throws -> NSSize {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let size = host.fittingSize
        XCTAssertEqual(size.width, width, accuracy: 1)
        XCTAssertTrue(heights.contains(size.height), "Unexpected size for \(name): \(size)")
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(window.isVisible)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let shot = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        shot.name = "Chronicle-Time-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
        return size
    }
}

extension TimeEstimateTests {
    func testGenericCourseMaterialUsesOnlyConsistentNearbyCourseNames() {
        let material = [
            row(1, 0, 460, "Safari", "IC447 · Moodle"),
            row(2, 460, 980, "Preview", "Lecture 2 • Part 1.pdf"),
            row(3, 980, 1_010, "Calculator")
        ]
        func estimate(_ next: String, boundary: [Int64] = []) -> TimeEstimate {
            TimeEstimate.calculate(activities: material + [row(4, 1_010, 1_200, "Safari", next)],
                                   tags: [], start: 0, end: 1_200, boundaries: boundary)
        }
        let same = estimate("IC447 · problem set")
        XCTAssertEqual(same.subjects.first?.seconds, 1_200)
        XCTAssertEqual(same.contextual, 550)
        XCTAssertEqual(estimate("ST445 · problem set").contextual, 0)
        XCTAssertEqual(estimate("IC447 · problem set", boundary: [700]).contextual, 0)
        XCTAssertEqual(estimate("Unrelated page").contextual, 0)
        let interrupted = material.prefix(2) + [row(3, 980, 1_010, "Mail"), row(4, 1_010, 1_200, "Safari", "IC447")]
        XCTAssertEqual(TimeEstimate.calculate(activities: Array(interrupted), tags: [], start: 0, end: 1_200).contextual, 0)
    }
}

extension TimeEstimateTests {
    @MainActor
    func testWeeklyReportDistinguishesRoutineOnlyDaysFromMissingDays() throws {
        let calendar = Calendar.current
        let midnight = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 4, day: 13)))
        let t = Int64(midnight.timeIntervalSince1970)
        let next = t + 86_400
        let estimate = TimeEstimate.calculate(activities: [
            row(1, t, t + 3_600, "Mail", "Re: private"),
            row(2, next, next + 600, "Anki"),
            row(3, next + 600, next + 2_400, "Safari", "IC447"),
            row(4, next + 2_400, next + 3_000, "Xcode", "Atlas — Main.swift"),
            row(5, next + 86_400, next + 90_000, "Safari", "Private video — YouTube"),
            row(6, next + 90_000, next + 91_000, "Idle", idle: true),
            row(7, next + 91_000, next + 92_000, "Some app")
        ], tags: [], start: t, end: t + 7 * 86_400)
        let report = TimeText.report(estimate, dateLabel: "Week", mode: .week)
        let details = try XCTUnwrap(report.components(separatedBy: L("time.report.day") + "\n").last)
        let lines = details.split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines.first?.contains(TimeText.kind(.light) + " " + TimeText.duration(3_600)) == true)
        XCTAssertTrue(lines.last?.contains(L("time.learning") + " " + TimeText.duration(2_400)) == true)
        XCTAssertTrue(lines.last?.contains(TimeText.kind(.project) + " " + TimeText.duration(600)) == true)
        XCTAssertTrue(report.contains(L("time.deep") + "  " + TimeText.duration(2_400)))
        XCTAssertFalse(report.contains("private"))
        let full = TimeText.report(estimate, dateLabel: "Week", mode: .week, includeAll: true)
        for kind in [TimeKind.idle, .leisure, .other] {
            XCTAssertFalse(report.contains(TimeText.kind(kind)))
            XCTAssertTrue(full.contains(TimeText.kind(kind)))
        }
        XCTAssertFalse(full.contains("Private video"))
        XCTAssertEqual(full.components(separatedBy: L("time.report.day") + "\n").last?.split(separator: "\n").count, 3)
    }

    func testManyUnreviewedTabChangesKeepDailyAndMonthlyTotalsConsistent() {
        // One tab switch every 30 seconds for eight hours a day, across thirty days.
        // Include unique page titles to exercise more than the per-query label cache.
        var rows = [ActivityRow]()
        for day in 0..<30 {
            for event in 0..<960 {
                let id = Int64(day * 960 + event)
                let start = Int64(day) * 86_400 + id % 960 * 30
                switch event % 4 {
                case 0: rows.append(row(id, start, start + 30, "Safari", "IC447 Lecture page \(id)"))
                case 1: rows.append(row(id, start, start + 30, "Safari", "Message \(id) - Gmail"))
                case 2: rows.append(row(id, start, start + 30, "Safari", "Episode \(id) • Netflix"))
                default: rows.append(row(id, start, start + 30, "Xcode", "Atlas — File\(id).swift"))
                }
            }
        }
        let time = TimeEstimate.calculate(activities: rows, tags: [], start: 0, end: 30 * 86_400)
        XCTAssertEqual(time.observed, 30 * 8 * 3_600)
        XCTAssertEqual(time.learning, 30 * 2 * 3_600)
        XCTAssertEqual(time.seconds(.project), 30 * 2 * 3_600)
        XCTAssertEqual(time.seconds(.light), 30 * 2 * 3_600)
        XCTAssertEqual(time.seconds(.leisure), 30 * 2 * 3_600)
        XCTAssertEqual(time.subjects.count, 2)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let buckets = time.buckets(by: .day, calendar: calendar)
        XCTAssertEqual(buckets.count, 30)
        XCTAssertTrue(buckets.allSatisfy { $0.invested == 4 * 3_600 })
    }
}
