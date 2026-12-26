import Foundation

/// Keep the caller's ordering. A repeated hour is still part of the same
/// calendar day. A local day need not be exactly 86,400 seconds.
struct JournalDay<Row>: Identifiable {
    let id: Date
    private(set) var rows: [Row]

    static func group(_ entries: some Sequence<Row>, by timestamp: KeyPath<Row, Int64>,
                      calendar: Calendar) -> [Self] {
        var days: [Self] = []
        var interval: DateInterval?
        for entry in entries {
            let date = Date(timeIntervalSince1970: TimeInterval(entry[keyPath: timestamp]))
            if let current = interval, date >= current.start, date < current.end {
                days[days.count - 1].rows.append(entry)
            } else {
                interval = calendar.dateInterval(of: .day, for: date)
                days.append(Self(id: interval?.start ?? calendar.startOfDay(for: date), rows: [entry]))
            }
        }
        return days
    }
}

typealias TimeRecordDay = JournalDay<TimeSlice>

extension JournalDay where Row == TimeSlice {
    /// The rows are already in reverse order. Use the visible start (after
    /// cropping to the requested period), not the original activity's date.
    static func group(_ records: some Sequence<TimeSlice>, calendar: Calendar) -> [Self] {
        group(records, by: \.start, calendar: calendar)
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

    func time(_ timestamp: Int64, includingDay: Bool = false) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        let reading = TimeText.instant(date, using: minute)
        return includingDay ? dayTitle(date) + " · " + reading : reading
    }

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
