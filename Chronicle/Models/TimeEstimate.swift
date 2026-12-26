import Foundation

/// Mutually exclusive uses of *observed Mac time*. Focus is an activity estimate, never
/// a measure of concentration. The study and project subtotals share no seconds.
nonisolated enum TimeKind: String, CaseIterable, Identifiable, Sendable {
    case study, project, practice, light, leisure, other, idle

    var id: String { rawValue }
    var isLearning: Bool { self == .study || self == .practice }
    var isInvested: Bool { isLearning || self == .project }
}

nonisolated enum TimeTopic: String, CaseIterable, Sendable {
    case machineLearning, quantum, statistics, programming, research, reading
    case writing, course, practice, mail, meeting, messaging, video, music, social, games
}

nonisolated enum TimeSubject: Hashable, Sendable {
    case named(String)
    case topic(TimeTopic)
    case application(String)

    var sortKey: String {
        switch self {
        case .named(let value): return "0:" + value
        case .topic(let topic): return "1:" + topic.rawValue
        case .application(let value): return "2:" + value
        }
    }
}

nonisolated enum EstimateBasis: String, Sendable {
    case tag, title, app, context, reading, unclear, idle
}

nonisolated struct TimeLabel: Equatable, Sendable {
    let kind: TimeKind
    let subject: TimeSubject
    let basis: EstimateBasis
}

nonisolated struct TimeSlice: Identifiable, Sendable {
    let source: ActivityRow
    let start: Int64
    var end: Int64
    var label: TimeLabel
    var id: Int64 { start }
    var seconds: Int64 { end - start }
}

nonisolated struct SubjectTotal: Identifiable, Sendable {
    let subject: TimeSubject
    let byKind: [TimeKind: Int64]
    var seconds: Int64 { byKind.values.reduce(0, +) }
    var id: TimeSubject { subject }
}

nonisolated struct TimeEstimate: Sendable {
    let start: Int64
    let end: Int64
    let slices: [TimeSlice]
    let subjects: [SubjectTotal]
    private let totals: [TimeKind: Int64]
    let observed: Int64
    let reading: Int64
    let contextual: Int64
    let reviewCheckpoint: Int64?

    static let contextSeconds: Int64 = 1_200

    static func evidenceBounds(start: Int64, end: Int64) -> (start: Int64, end: Int64) {
        (max(start, Int64.min + contextSeconds) - contextSeconds,
         min(end, Int64.max - contextSeconds) + contextSeconds)
    }

    func seconds(_ kind: TimeKind) -> Int64 { totals[kind, default: 0] }
    var learning: Int64 { seconds(.study) + seconds(.practice) }
    var deep: Int64 { seconds(.study) + seconds(.project) }
    var invested: Int64 { learning + seconds(.project) }
    var active: Int64 { observed - seconds(.idle) }

    static func calculate(activities: [ActivityRow], tags: [TagRow], start: Int64, end: Int64,
                          boundaries: [Int64] = [], includeReading: Bool = true,
                          reviewCheckpoint: Int64? = nil) -> Self {
        let names = Dictionary(tags.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        // Interpret before clipping so that midnight is not mistaken for an interruption.
        let bounds = evidenceBounds(start: start, end: end)
        var evidence = partition(activities, names: names, start: bounds.start, end: bounds.end)
        TimeContext.resolve(&evidence, boundaries: boundaries, includeReading: includeReading)
        var slices = [TimeSlice]()
        var reading: Int64 = 0, contextual: Int64 = 0
        var byKind = [TimeKind: Int64]()
        var bySubject = [TimeSubject: [TimeKind: Int64]]()
        for item in evidence {
            let lower = max(item.start, start), upper = min(item.end, end)
            guard upper > lower else { continue }
            let slice = TimeSlice(source: item.source, start: lower, end: upper, label: item.label)
            slices.append(slice)
            if slice.label.basis == .reading { reading += slice.seconds }
            if slice.label.basis == .context { contextual += slice.seconds }
            byKind[slice.label.kind, default: 0] += slice.seconds
            if slice.label.kind.isInvested {
                bySubject[slice.label.subject, default: [:]][slice.label.kind, default: 0] += slice.seconds
            }
        }
        let subjects = bySubject.map { SubjectTotal(subject: $0.key, byKind: $0.value) }.sorted {
            $0.seconds == $1.seconds ? $0.subject.sortKey < $1.subject.sortKey : $0.seconds > $1.seconds
        }
        return Self(start: start, end: end, slices: slices, subjects: subjects,
                    totals: byKind, observed: byKind.values.reduce(0, +),
                    reading: reading, contextual: contextual, reviewCheckpoint: reviewCheckpoint)
    }

    private nonisolated struct ClassificationKey: Hashable {
        let app, bundle, title: String?
        let tag: Int64?
        let isExplicit, isIdle: Bool

        init(_ row: ActivityRow) {
            app = row.appName
            bundle = row.bundleId
            title = row.windowTitle
            tag = row.userTagOverrideId ?? row.effectiveTagId ?? row.tagId ?? row.ruleTagId
            isExplicit = row.userTagOverrideId != nil || row.ruleTagId != nil
            isIdle = row.isIdle
        }
    }

    /// Sweep in start order. Within each stack the latest observation owns the time
    /// until it ends, then the previous one can resume. Explicit idle always wins.
    /// No interpolation across unobserved gaps. Equal starts use the database row ID.
    private static func partition(_ input: [ActivityRow], names: [Int64: String],
                                  start: Int64, end: Int64) -> [TimeSlice] {
        guard start < end else { return [] }
        let rows = input.filter {
            $0.startTime < end && $0.endTime > start && $0.startTime < $0.endTime
        }.sorted {
            $0.startTime == $1.startTime ? $0.id < $1.id : $0.startTime < $1.startTime
        }
        var active = [ActivityRow](), idle = [ActivityRow]()
        var result = [TimeSlice]()
        // Repeated titles are common when switching between a browser and notes. Keep
        // the cache local to the request, bounded, and separate for manual and seeded tags.
        var labels = [ClassificationKey: TimeLabel]()
        var index = 0
        var time = start
        while time < end {
            while index < rows.count, rows[index].startTime <= time {
                let row = rows[index]
                if row.isIdle { idle.append(row) } else { active.append(row) }
                index += 1
            }
            while let row = active.last, row.endTime <= time { active.removeLast() }
            while let row = idle.last, row.endTime <= time { idle.removeLast() }
            let next = index < rows.count ? rows[index].startTime : end
            guard let row = idle.last ?? active.last else { time = next; continue }
            let upper = min(row.endTime, next)
            if let last = result.last, last.source.id == row.id, last.end == time {
                result[result.count - 1].end = upper
            } else {
                let key = ClassificationKey(row)
                let label: TimeLabel
                if let cached = labels[key] {
                    label = cached
                } else {
                    label = TimeClassifier.label(for: row, tag: key.tag.flatMap { names[$0] })
                    if labels.count < 2_048 { labels[key] = label }
                }
                result.append(TimeSlice(source: row, start: time, end: upper, label: label))
            }
            time = upper
        }
        return result
    }
}

nonisolated struct TimeBucket: Identifiable, Sendable {
    let date: Date
    fileprivate(set) var byKind = [TimeKind: Int64]()
    var id: Date { date }
    var observed: Int64 { byKind.values.reduce(0, +) }
    var invested: Int64 { byKind.reduce(0) { $0 + ($1.key.isInvested ? $1.value : 0) } }
}

nonisolated extension TimeEstimate {
    /// Use calendar boundaries even for hours. Repeated local hours on a fall-back day
    /// have different absolute starts. Empty buckets keep missing dates visible.
    func buckets(by unit: Calendar.Component, calendar: Calendar = .current) -> [TimeBucket] {
        guard start < end, [.hour, .day, .month].contains(unit) else { return [] }
        var result = [TimeBucket]()
        var index = 0, cursor = start
        while cursor < end {
            let date = Date(timeIntervalSince1970: TimeInterval(cursor))
            guard let interval = calendar.dateInterval(of: unit, for: date) else { break }
            let upper = min(end, Int64(interval.end.timeIntervalSince1970))
            guard upper > cursor else { break }
            var bucket = TimeBucket(date: interval.start)
            while index < slices.count, slices[index].start < upper {
                let item = slices[index]
                let seconds = min(item.end, upper) - max(cursor, item.start)
                if seconds > 0 { bucket.byKind[item.label.kind, default: 0] += seconds }
                if item.end > upper { break }
                index += 1
            }
            result.append(bucket)
            cursor = upper
        }
        return result
    }
}
