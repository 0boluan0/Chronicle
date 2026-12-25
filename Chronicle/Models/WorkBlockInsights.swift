//
//  WorkBlockInsights.swift
//  Chronicle
//

import Foundation

struct WorkBlockDayInsight: Identifiable, Equatable {
    let dayStart: Int64
    let seconds: Int64

    var id: Int64 { dayStart }
}

struct WorkBlockDayCategoryInsight: Identifiable, Equatable {
    let dayStart: Int64
    let tagId: Int64?
    let tagName: String?
    let seconds: Int64

    var categoryID: String {
        WorkBlockInsightCategoryIdentity(tagId: tagId, tagName: tagName).stableID
    }

    var id: String { "\(dayStart):\(categoryID)" }
}

struct WorkBlockDayCategoryChartInsight: Identifiable, Equatable {
    let dayStart: Int64
    let categoryID: String
    let tagName: String?
    let seconds: Int64
    let isOther: Bool

    var id: String { "\(dayStart):\(categoryID)" }
}

struct WorkBlockCategoryInsight: Identifiable, Equatable {
    let tagId: Int64?
    let tagName: String?
    let seconds: Int64
    let blockCount: Int

    var id: String {
        WorkBlockInsightCategoryIdentity(tagId: tagId, tagName: tagName).stableID
    }
}

struct WorkBlockFocusInsight: Identifiable, Equatable {
    let id: String
    let title: String
    let tagName: String?
    let startTime: Int64
    let endTime: Int64
    let durationSeconds: Int64
    let isReviewed: Bool
}

struct WorkBlockSwitchingHotspotInsight: Identifiable, Equatable {
    let bucketStart: Int64
    let startTime: Int64
    let endTime: Int64
    let switchCount: Int
    let titles: [String]

    var id: Int64 { bucketStart }
}

/// A reviewed block's tag name is frozen in its immutable snapshot. Tag IDs
/// alone are therefore not a sufficient category identity: the same tag can
/// have different confirmed names across snapshots, and deleting a tag clears
/// its foreign key while preserving that frozen name.
private struct WorkBlockInsightCategoryIdentity: Hashable {
    let tagId: Int64?
    let tagName: String?

    var stableID: String {
        let tagComponent = tagId.map { "tag:\($0)" } ?? "tag:none"
        guard let tagName else { return "\(tagComponent):name:none" }
        return "\(tagComponent):name:\(tagName.utf8.count):\(tagName)"
    }
}

struct WorkBlockInsightSummary: Equatable {
    static let focusBlockMinimumSeconds: Int64 = 25 * 60
    static let hotspotMinimumSwitchCount = 2

    let totalSeconds: Int64
    let blockCount: Int
    let reviewedBlockCount: Int
    let manualBlockCount: Int
    let contextSwitchCount: Int
    let averageBlockSeconds: Int64
    let daily: [WorkBlockDayInsight]
    let dailyCategories: [WorkBlockDayCategoryInsight]
    let categories: [WorkBlockCategoryInsight]
    let focusBlocks: [WorkBlockFocusInsight]
    let switchingHotspots: [WorkBlockSwitchingHotspotInsight]

    static let empty = WorkBlockInsightSummary(
        totalSeconds: 0,
        blockCount: 0,
        reviewedBlockCount: 0,
        manualBlockCount: 0,
        contextSwitchCount: 0,
        averageBlockSeconds: 0,
        daily: [],
        dailyCategories: [],
        categories: [],
        focusBlocks: [],
        switchingHotspots: []
    )

    /// Annual review stays legible by rolling daily values into calendar
    /// months. Other ranges preserve their day-level evidence unchanged.
    func trendBuckets(
        for rangeMode: DateRangeMode,
        calendar: Calendar = .current
    ) -> [WorkBlockDayInsight] {
        guard rangeMode == .year else { return daily }

        var monthSeconds: [Int64: Int64] = [:]
        for item in daily {
            let date = Date(timeIntervalSince1970: TimeInterval(item.dayStart))
            let monthStart = calendar.dateInterval(of: .month, for: date)?.start
                ?? calendar.startOfDay(for: date)
            let monthStartEpoch = Int64(monthStart.timeIntervalSince1970)
            monthSeconds[monthStartEpoch, default: 0] += item.seconds
        }
        return monthSeconds
            .map { WorkBlockDayInsight(dayStart: $0.key, seconds: $0.value) }
            .sorted { $0.dayStart < $1.dayStart }
    }

    /// Keeps weekly charts readable without hiding untagged work. The most
    /// prominent named categories stay separate, while the remaining named
    /// categories are combined into one exact per-day remainder.
    func dailyCategoryChartBuckets(
        maxVisibleNamedCategories: Int = 5
    ) -> [WorkBlockDayCategoryChartInsight] {
        guard !dailyCategories.isEmpty else { return [] }

        let visibleNamedIDs = Set(
            categories
                .filter { $0.tagName != nil }
                .prefix(max(0, maxVisibleNamedCategories))
                .map(\.id)
        )
        let untaggedIDs = Set(categories.filter { $0.tagName == nil }.map(\.id))
        let visibleIDs = visibleNamedIDs.union(untaggedIDs)

        var values: [WorkBlockDayCategoryChartIdentity: Int64] = [:]
        for item in dailyCategories {
            let identity: WorkBlockDayCategoryChartIdentity
            if visibleIDs.contains(item.categoryID) {
                identity = WorkBlockDayCategoryChartIdentity(
                    dayStart: item.dayStart,
                    categoryID: item.categoryID,
                    tagName: item.tagName,
                    isOther: false
                )
            } else {
                identity = WorkBlockDayCategoryChartIdentity(
                    dayStart: item.dayStart,
                    categoryID: WorkBlockDayCategoryChartIdentity.otherCategoryID,
                    tagName: nil,
                    isOther: true
                )
            }
            values[identity, default: 0] += item.seconds
        }

        return values.map { identity, seconds in
            WorkBlockDayCategoryChartInsight(
                dayStart: identity.dayStart,
                categoryID: identity.categoryID,
                tagName: identity.tagName,
                seconds: seconds,
                isOther: identity.isOther
            )
        }
        .sorted {
            if $0.dayStart != $1.dayStart { return $0.dayStart < $1.dayStart }
            if $0.isOther != $1.isOther { return !$0.isOther }
            return $0.categoryID < $1.categoryID
        }
    }

    static func calculate(
        items: [WorkBlockHistoryItem],
        rangeStart: Int64,
        rangeEnd: Int64,
        calendar: Calendar = .current
    ) -> WorkBlockInsightSummary {
        guard rangeEnd > rangeStart else { return .empty }

        let clipped = items.compactMap { item -> (item: WorkBlockHistoryItem, start: Int64, end: Int64)? in
            let start = max(item.startTime, rangeStart)
            let end = min(item.endTime, rangeEnd)
            guard end > start else { return nil }
            return (item, start, end)
        }
        .sorted {
            if $0.start == $1.start { return $0.item.id < $1.item.id }
            return $0.start < $1.start
        }

        guard !clipped.isEmpty else { return .empty }

        let totalSeconds = clipped.reduce(Int64(0)) { $0 + ($1.end - $1.start) }
        let reviewedBlockCount = clipped.reduce(0) { $0 + ($1.item.isReviewed ? 1 : 0) }
        let manualBlockCount = clipped.reduce(0) { $0 + ($1.item.source == .manual ? 1 : 0) }

        var daySeconds: [Int64: Int64] = [:]
        var dayCategorySeconds: [WorkBlockDayCategoryIdentity: Int64] = [:]
        var categoryValues: [WorkBlockInsightCategoryIdentity: (seconds: Int64, blockIDs: Set<String>)] = [:]

        for value in clipped {
            let categoryIdentity = WorkBlockInsightCategoryIdentity(
                tagId: value.item.tagId,
                tagName: value.item.tagName
            )
            var cursor = value.start
            while cursor < value.end {
                let cursorDate = Date(timeIntervalSince1970: TimeInterval(cursor))
                let dayStartDate = calendar.startOfDay(for: cursorDate)
                let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStartDate)
                    ?? Date(timeIntervalSince1970: TimeInterval(value.end))
                let dayStart = Int64(dayStartDate.timeIntervalSince1970)
                let fragmentEnd = min(value.end, Int64(nextDay.timeIntervalSince1970))
                guard fragmentEnd > cursor else { break }
                daySeconds[dayStart, default: 0] += fragmentEnd - cursor
                dayCategorySeconds[
                    WorkBlockDayCategoryIdentity(
                        dayStart: dayStart,
                        category: categoryIdentity
                    ),
                    default: 0
                ] += fragmentEnd - cursor
                cursor = fragmentEnd
            }

            var category = categoryValues[categoryIdentity] ?? (seconds: 0, blockIDs: [])
            category.seconds += value.end - value.start
            category.blockIDs.insert(value.item.id)
            categoryValues[categoryIdentity] = category
        }

        var contextSwitchCount = 0
        var switchingEvidence: [SwitchingEvidence] = []
        for index in clipped.indices.dropFirst() {
            let previous = clipped[clipped.index(before: index)]
            let current = clipped[index]
            let gap = current.start - previous.end
            let changedContext = previous.item.title != current.item.title
                || WorkBlockInsightCategoryIdentity(
                    tagId: previous.item.tagId,
                    tagName: previous.item.tagName
                ) != WorkBlockInsightCategoryIdentity(
                    tagId: current.item.tagId,
                    tagName: current.item.tagName
                )
            if changedContext, gap <= 30 * 60 {
                contextSwitchCount += 1
                switchingEvidence.append(SwitchingEvidence(
                    switchTime: current.start,
                    rangeStart: min(previous.start, current.start),
                    rangeEnd: max(previous.end, current.end),
                    titles: [previous.item.title, current.item.title]
                ))
            }
        }

        let focusBlocks = clipped.compactMap { value -> WorkBlockFocusInsight? in
            let duration = value.end - value.start
            guard duration >= focusBlockMinimumSeconds else { return nil }
            return WorkBlockFocusInsight(
                id: value.item.id,
                title: value.item.title,
                tagName: value.item.tagName,
                startTime: value.start,
                endTime: value.end,
                durationSeconds: duration,
                isReviewed: value.item.isReviewed
            )
        }
        .sorted {
            if $0.durationSeconds == $1.durationSeconds {
                return $0.startTime < $1.startTime
            }
            return $0.durationSeconds > $1.durationSeconds
        }

        let switchingHotspots = Dictionary(grouping: switchingEvidence) { evidence in
            let date = Date(timeIntervalSince1970: TimeInterval(evidence.switchTime))
            let hourStart = calendar.dateInterval(of: .hour, for: date)?.start ?? date
            return Int64(hourStart.timeIntervalSince1970)
        }
        .compactMap { bucketStart, evidence -> WorkBlockSwitchingHotspotInsight? in
            guard evidence.count >= hotspotMinimumSwitchCount else { return nil }
            var seenTitles: Set<String> = []
            let titles = evidence
                .flatMap(\.titles)
                .filter { seenTitles.insert($0).inserted }
            return WorkBlockSwitchingHotspotInsight(
                bucketStart: bucketStart,
                startTime: evidence.map(\.rangeStart).min() ?? bucketStart,
                endTime: evidence.map(\.rangeEnd).max() ?? bucketStart,
                switchCount: evidence.count,
                titles: titles
            )
        }
        .sorted {
            if $0.switchCount == $1.switchCount {
                return $0.bucketStart < $1.bucketStart
            }
            return $0.switchCount > $1.switchCount
        }

        let daily = daySeconds.map { WorkBlockDayInsight(dayStart: $0.key, seconds: $0.value) }
            .sorted { $0.dayStart < $1.dayStart }
        let dailyCategories = dayCategorySeconds.map {
            WorkBlockDayCategoryInsight(
                dayStart: $0.key.dayStart,
                tagId: $0.key.category.tagId,
                tagName: $0.key.category.tagName,
                seconds: $0.value
            )
        }
        .sorted {
            if $0.dayStart != $1.dayStart { return $0.dayStart < $1.dayStart }
            return $0.categoryID < $1.categoryID
        }
        let categories = categoryValues.map {
            WorkBlockCategoryInsight(
                tagId: $0.key.tagId,
                tagName: $0.key.tagName,
                seconds: $0.value.seconds,
                blockCount: $0.value.blockIDs.count
            )
        }
        .sorted {
            if $0.seconds == $1.seconds {
                let leftName = $0.tagName ?? ""
                let rightName = $1.tagName ?? ""
                if leftName == rightName { return $0.id < $1.id }
                return leftName < rightName
            }
            return $0.seconds > $1.seconds
        }

        return WorkBlockInsightSummary(
            totalSeconds: totalSeconds,
            blockCount: clipped.count,
            reviewedBlockCount: reviewedBlockCount,
            manualBlockCount: manualBlockCount,
            contextSwitchCount: contextSwitchCount,
            averageBlockSeconds: totalSeconds / Int64(clipped.count),
            daily: daily,
            dailyCategories: dailyCategories,
            categories: categories,
            focusBlocks: focusBlocks,
            switchingHotspots: switchingHotspots
        )
    }
}

private struct WorkBlockDayCategoryIdentity: Hashable {
    let dayStart: Int64
    let category: WorkBlockInsightCategoryIdentity
}

private struct WorkBlockDayCategoryChartIdentity: Hashable {
    static let otherCategoryID = "category:other"

    let dayStart: Int64
    let categoryID: String
    let tagName: String?
    let isOther: Bool
}

private struct SwitchingEvidence {
    let switchTime: Int64
    let rangeStart: Int64
    let rangeEnd: Int64
    let titles: [String]
}
