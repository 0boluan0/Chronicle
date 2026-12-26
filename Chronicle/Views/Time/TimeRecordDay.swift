import Foundation

struct TimeRecordDay: Identifiable {
    let id: Date
    private(set) var rows: [TimeSlice]

    /// The rows are already in reverse order. Use the visible start (after
    /// cropping to the requested period), not the original activity's date.
    static func group(_ records: some Sequence<TimeSlice>, calendar: Calendar) -> [Self] {
        var days: [Self] = []
        for row in records {
            let start = Date(timeIntervalSince1970: TimeInterval(row.start))
            let day = calendar.startOfDay(for: start)
            if days.last?.id != day { days.append(Self(id: day, rows: [])) }
            days[days.count - 1].rows.append(row)
        }
        return days
    }
}

/// Display the day once per group, unless an end time belongs to another
/// day. Rows shorter than a minute need seconds to keep both ends distinct.
struct TimeRecordClock {
    let calendar: Calendar
    private let day: DateFormatter
    private let minute: DateFormatter
    private let second: DateFormatter

    init(locale: Locale, calendar: Calendar = .current) {
        self.calendar = calendar
        func formatter(_ template: String) -> DateFormatter {
            let value = DateFormatter()
            value.locale = AppLanguageLocale.intervalLocale(locale)
            value.calendar = calendar
            value.timeZone = calendar.timeZone
            value.setLocalizedDateFormatFromTemplate(template)
            return value
        }
        day = formatter("yMMMEd")
        minute = formatter("jm")
        second = formatter("jms")
    }

    func dayTitle(_ date: Date) -> String { day.string(from: date) }

    func stamps(for item: TimeSlice) -> (start: String, end: String) {
        let a = Date(timeIntervalSince1970: TimeInterval(item.start))
        let b = Date(timeIntervalSince1970: TimeInterval(item.end))
        let zone = calendar.timeZone
        let changes = zone.secondsFromGMT(for: a) != zone.secondsFromGMT(for: b)
        let formatter = item.seconds < 60 ? second : minute
        let start = TimeText.instant(a, using: formatter, showOffset: changes)
        let end = TimeText.instant(b, using: formatter, showOffset: changes)
        let suffix = calendar.isDate(a, inSameDayAs: b) ? "" : "\n" + dayTitle(b)
        return (start, end + suffix)
    }
}
