import Foundation

@MainActor
enum TimeText {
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
