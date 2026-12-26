import Foundation

@MainActor
enum TimeText {
    /// A repeated local time has a second instant with the same wall clock.
    /// Use the actual offset change so a half-hour transition also works.
    private static func repeats(_ date: Date, in zone: TimeZone) -> Bool {
        let before = zone.secondsFromGMT(for: date.addingTimeInterval(-86_400))
        let after = zone.secondsFromGMT(for: date.addingTimeInterval(86_400))
        guard before > after else { return false }
        let current = zone.secondsFromGMT(for: date)
        let other = current == before ? after : before
        let candidate = date.addingTimeInterval(TimeInterval(current - other))
        return zone.secondsFromGMT(for: candidate) == other
    }

    static func instant(_ date: Date, using formatter: DateFormatter, showOffset: Bool = false) -> String {
        let text = formatter.string(from: date)
        let zone = formatter.timeZone ?? .current
        guard showOffset || repeats(date, in: zone) else { return text }
        return text + " " + offset(for: date, in: zone, locale: formatter.locale)
    }

    private static func offset(for date: Date, in zone: TimeZone, locale: Locale) -> String {
        let offset = DateFormatter()
        offset.locale = locale
        offset.timeZone = zone
        offset.dateFormat = "O"
        return offset.string(from: date)
    }

    static func interval(from start: Date, to end: Date, using formatter: DateIntervalFormatter) -> String {
        let zone = formatter.timeZone ?? .current
        guard zone.secondsFromGMT(for: start) != zone.secondsFromGMT(for: end)
                || repeats(start, in: zone) || repeats(end, in: zone) else {
            return formatter.string(from: start, to: end)
        }

        // DateIntervalFormatter collapses e.g. the two occurrences of 01:00
        // to a single timestamp, even when a zone is present in its template.
        var calendar = formatter.calendar ?? .current
        calendar.timeZone = zone
        let stamp = DateFormatter()
        stamp.locale = formatter.locale
        stamp.calendar = calendar
        stamp.timeZone = zone
        stamp.setLocalizedDateFormatFromTemplate("yMMMd")
        let first = stamp.string(from: start) + " · "
        let last = calendar.isDate(start, inSameDayAs: end) ? "" : stamp.string(from: end) + " · "
        stamp.setLocalizedDateFormatFromTemplate("jm")
        func clock(_ date: Date) -> String {
            stamp.string(from: date) + " " + offset(for: date, in: zone, locale: stamp.locale)
        }
        return first + clock(start) + " – " + last + clock(end)
    }

    /// Day groups already supply a date. Keep the date when a session
    /// crosses midnight and both clock readings for a sub-minute session.
    static func sessionRange(from start: Int64, to end: Int64, calendar: Calendar = .current,
                             includingDay: Bool = false) -> String {
        let a = Date(timeIntervalSince1970: TimeInterval(start))
        let b = Date(timeIntervalSince1970: TimeInterval(end))
        let omitDates = !includingDay && calendar.isDate(a, inSameDayAs: b)
        if b.timeIntervalSince(a) < 60 {
            let point = AppLanguageManager.shared.makeDateFormatter()
            point.calendar = calendar
            point.timeZone = calendar.timeZone
            point.setLocalizedDateFormatFromTemplate(omitDates ? "jms" : "yMMMdjms")
            let changes = calendar.timeZone.secondsFromGMT(for: a) != calendar.timeZone.secondsFromGMT(for: b)
            return instant(a, using: point, showOffset: changes) + "–" + instant(b, using: point, showOffset: changes)
        }
        let formatter = AppLanguageManager.shared.makeDateIntervalFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        if omitDates { formatter.dateTemplate = "jm" }
        return interval(from: a, to: b, using: formatter)
    }

    static func duration(_ seconds: Int64, compact: Bool = false) -> String {
        if seconds >= 3_600 {
            if seconds % 3_600 < 60 {
                return String(format: L("time.duration.hours"), seconds / 3_600)
            }
            return String(format: L(compact ? "time.duration.compact" : "time.duration.long"),
                          seconds / 3_600, (seconds % 3_600) / 60)
        }
        if seconds > 0 && seconds < 60 { return String(format: L("time.duration.seconds"), seconds) }
        return String(format: L("time.duration.short"), seconds / 60)
    }

    static func subject(_ subject: TimeSubject) -> String {
        switch subject {
        case .named(let name), .application(let name):
            return name.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
        case .topic(let topic):
            return L("time.topic.\(topic.rawValue)")
        }
    }

    static func kind(_ kind: TimeKind) -> String { L("time.kind.\(kind.rawValue)") }

    /// The bar alone can't tell VoiceOver how a mixed subject adds up.
    static func subjectBreakdown(_ item: SubjectTotal) -> String {
        let parts = TimeKind.allCases.compactMap { activity -> String? in
            guard let seconds = item.byKind[activity], seconds > 0 else { return nil }
            return "\(kind(activity)) \(duration(seconds))"
        }
        return parts.count > 1 ? parts.joined(separator: " · ") : ""
    }
    static func reason(_ basis: EstimateBasis) -> String { L("time.basis.\(basis.rawValue)") }

    /// Deliberately accepts aggregate labels only. Never include raw titles, individual
    /// timestamps or the contents of a user's Notes in material intended to be shared.
    static func report(_ time: TimeEstimate, dateLabel: String, mode: DateRangeMode,
                       includeAll: Bool = false) -> String {
        var lines = [dateLabel, L("time.report.header"), "",
                     "\(L("time.learning"))  \(duration(time.learning))",
                     "\(L("time.deep"))  \(duration(time.deep))",
                     "\(L("time.invested"))  \(duration(time.invested))"]
        if includeAll { lines.append("\(L("time.observed"))  \(duration(time.observed))") }
        lines += ["", L("time.breakdown")]
        let categories = TimeKind.allCases.filter { includeAll || $0.isInvested || $0 == .light }
        let recorded = categories.filter { time.seconds($0) > 0 }
        if recorded.isEmpty { lines.append(L("time.report.empty")) }
        for kind in recorded {
            lines.append("• \(self.kind(kind))  \(duration(time.seconds(kind)))")
        }
        if time.reading > 0 { lines.append(String(format: L("time.report.reading"), duration(time.reading))) }
        if time.contextual > 0 { lines.append(String(format: L("time.report.context"), duration(time.contextual))) }
        if !time.subjects.isEmpty {
            lines += ["", L("time.subjects")]
            for item in time.subjects {
                lines.append("• \(subject(item.subject))  \(duration(item.seconds))")
            }
        }
        if mode != .day {
            let year = mode == .year
            let formatter = AppLanguageManager.shared.makeDateFormatter()
            formatter.setLocalizedDateFormatFromTemplate(year ? "MMM yyyy" : "EEE MMM d")
            var breakdown = [String]()
            for bucket in time.buckets(by: year ? .month : .day) where bucket.observed > 0 {
                var entries = [String]()
                let learning = bucket.byKind[.study, default: 0] + bucket.byKind[.practice, default: 0]
                if learning > 0 { entries.append("\(L("time.learning")) \(duration(learning))") }
                for kind in categories where !kind.isLearning {
                    if let seconds = bucket.byKind[kind], seconds > 0 {
                        entries.append("\(self.kind(kind)) \(duration(seconds))")
                    }
                }
                guard !entries.isEmpty else { continue }
                breakdown.append("• \(formatter.string(from: bucket.date))  \(entries.joined(separator: " · "))")
            }
            if !breakdown.isEmpty {
                lines += ["", L(year ? "time.report.month" : "time.report.day")] + breakdown
            }
        }
        return lines.joined(separator: "\n")
    }
}
