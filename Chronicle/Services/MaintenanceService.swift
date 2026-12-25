//
//  MaintenanceService.swift
//  Chronicle
//
//  Created by Chronicle on 2026/2/02.
//

import Foundation
import Combine

enum MaintenanceJobType: String {
    case rebuildSessions
    case recomputeTags
    case compaction

    var title: String {
        switch self {
        case .rebuildSessions:
            return L("maintenance.job.rebuild.title")
        case .recomputeTags:
            return L("maintenance.job.recompute.title")
        case .compaction:
            return L("maintenance.job.compaction.title")
        }
    }
}

enum MaintenanceJobStatus: String {
    case queued
    case running
    case succeeded
    case failed

    var title: String {
        L("maintenance.status.\(rawValue)")
    }
}

struct MaintenanceJob: Identifiable {
    let id: UUID
    let type: MaintenanceJobType
    let rangeStart: Int64?
    let rangeEnd: Int64?
    let days: Int?
    let minDurationSeconds: Int64?
    let mergeGapSeconds: Int64?
    var status: MaintenanceJobStatus
    var progress: Double
    var message: String?
    var errorMessage: String?
    let createdAt: Date
    var finishedAt: Date?

    var title: String {
        type.title
    }
}

enum MaintenanceRebuildError: Error, Equatable {
    case invalidRange
}

/// Rebuilds may replace Activity row identities. Split the live session at a
/// fixed "now" boundary first so the tracker holds a continuation outside the
/// rebuilt half-open range, then clamp any future-facing UI range to that same
/// boundary.
struct MaintenanceRebuildCoordinator {
    typealias BoundaryPreparer = (
        _ boundary: Date,
        _ completion: @escaping (Result<Void, Error>) -> Void
    ) -> Void
    typealias SessionRebuilder = (
        _ rangeStart: Int64,
        _ rangeEnd: Int64,
        _ completion: @escaping (Result<SessionNormalizer.ReplaySummary, Error>) -> Void
    ) -> Void

    private let now: () -> Date
    private let prepareLiveBoundary: BoundaryPreparer
    private let rebuildSessions: SessionRebuilder

    init(
        now: @escaping () -> Date,
        prepareLiveBoundary: @escaping BoundaryPreparer,
        rebuildSessions: @escaping SessionRebuilder
    ) {
        self.now = now
        self.prepareLiveBoundary = prepareLiveBoundary
        self.rebuildSessions = rebuildSessions
    }

    func run(
        rangeStart: Int64,
        rangeEnd: Int64,
        completion: @escaping (Result<SessionNormalizer.ReplaySummary, Error>) -> Void
    ) {
        let boundary = now()
        let boundaryEpoch = Int64(boundary.timeIntervalSince1970)
        let safeRangeEnd = min(rangeEnd, boundaryEpoch)
        guard rangeStart < safeRangeEnd else {
            completion(.failure(MaintenanceRebuildError.invalidRange))
            return
        }

        prepareLiveBoundary(boundary) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success:
                rebuildSessions(rangeStart, safeRangeEnd, completion)
            }
        }
    }
}

final class MaintenanceService: ObservableObject {
    static let shared = MaintenanceService()

    @Published private(set) var currentJob: MaintenanceJob?
    @Published private(set) var queuedJobs: [MaintenanceJob] = []
    @Published private(set) var lastFinishedJob: MaintenanceJob?
    @Published private(set) var lastError: String?
    @Published private(set) var lastCompletedAt: Date?
    @Published var needsRecomputePrompt: Bool = false

    private let queue = DispatchQueue(label: "chronicle.maintenance.queue")
    /// Queue-confined source of truth. Published state is a main-queue view of
    /// this value and must never be read back by maintenance work.
    private var activeJob: MaintenanceJob?
    private var pendingJobs: [MaintenanceJob] = []
    private let rebuildCoordinator: MaintenanceRebuildCoordinator

    private init() {
        rebuildCoordinator = MaintenanceRebuildCoordinator(
            now: Date.init,
            prepareLiveBoundary: { boundary, completion in
                DispatchQueue.main.async {
                    ActivityTracker.shared.rolloverCurrentSession(at: boundary) { result in
                        switch result {
                        case .success:
                            completion(.success(()))
                        case .failure(let error as ActivityRolloverError)
                            where error == .cutoffPrecedesSessionStart:
                            // A current session beginning after the fixed boundary cannot
                            // intersect the range being rebuilt.
                            completion(.success(()))
                        case .failure(let error):
                            completion(.failure(error))
                        }
                    }
                }
            },
            rebuildSessions: { rangeStart, rangeEnd, completion in
                DatabaseService.shared.rebuildSessionsFromRawEvents(
                    rangeStart: rangeStart,
                    rangeEnd: rangeEnd,
                    completion: completion
                )
            }
        )
    }

    func enqueueRebuild(rangeStart: Int64, rangeEnd: Int64) {
        enqueue(job: MaintenanceJob(
            id: UUID(),
            type: .rebuildSessions,
            rangeStart: rangeStart,
            rangeEnd: rangeEnd,
            days: nil,
            minDurationSeconds: nil,
            mergeGapSeconds: nil,
            status: .queued,
            progress: 0,
            message: L("maintenance.message.queued"),
            errorMessage: nil,
            createdAt: Date(),
            finishedAt: nil
        ))
    }

    func enqueueRecompute(rangeStart: Int64, rangeEnd: Int64) {
        enqueue(job: MaintenanceJob(
            id: UUID(),
            type: .recomputeTags,
            rangeStart: rangeStart,
            rangeEnd: rangeEnd,
            days: nil,
            minDurationSeconds: nil,
            mergeGapSeconds: nil,
            status: .queued,
            progress: 0,
            message: L("maintenance.message.queued"),
            errorMessage: nil,
            createdAt: Date(),
            finishedAt: nil
        ))
    }

    func enqueueCompaction(days: Int) {
        let minDurationSeconds = Int64(AppState.shared.minSessionDurationSeconds)
        let mergeGapSeconds = Int64(AppState.shared.mergeGapSeconds)
        enqueue(job: MaintenanceJob(
            id: UUID(),
            type: .compaction,
            rangeStart: nil,
            rangeEnd: nil,
            days: days,
            minDurationSeconds: minDurationSeconds,
            mergeGapSeconds: mergeGapSeconds,
            status: .queued,
            progress: 0,
            message: L("maintenance.message.queued"),
            errorMessage: nil,
            createdAt: Date(),
            finishedAt: nil
        ))
    }

    /// Database maintenance operations are transactional but not interruptible.
    /// Only work that has not started can be removed honestly.
    func clearQueuedJobs() {
        queue.async {
            self.pendingJobs.removeAll()
            self.updateQueue([])
        }
    }

    func suggestRecomputeTags() {
        DispatchQueue.main.async {
            self.needsRecomputePrompt = true
        }
    }

    private func enqueue(job: MaintenanceJob) {
        queue.async {
            self.pendingJobs.append(job)
            self.updateQueue(self.pendingJobs)
            self.startNextIfNeeded()
        }
    }

    private func startNextIfNeeded() {
        guard activeJob == nil else { return }
        guard !pendingJobs.isEmpty else { return }
        var next = pendingJobs.removeFirst()
        updateQueue(pendingJobs)
        next.status = .running
        next.progress = 0.05
        next.message = L("maintenance.message.preparing")
        activeJob = next
        updateCurrent(next)
        AppLogger.log("Maintenance job started: \(next.title)", category: "maintenance")
        run(job: next)
    }

    private func run(job: MaintenanceJob) {
        switch job.type {
        case .rebuildSessions:
            guard let start = job.rangeStart, let end = job.rangeEnd else {
                finishCurrentJob(status: .failed, message: L("maintenance.message.invalid_range"))
                return
            }
            updateProgress(0.2, message: L("maintenance.message.rebuilding"))
            rebuildCoordinator.run(rangeStart: start, rangeEnd: end) { result in
                self.queue.async {
                    switch result {
                    case .success(let summary):
                        self.updateProgress(0.9, message: L("maintenance.message.finalizing"))
                        self.finishCurrentJob(
                            status: .succeeded,
                            message: String(
                                format: L("maintenance.message.rebuild_succeeded"),
                                summary.insertedCount,
                                summary.mergedCount,
                                summary.droppedCount
                            )
                        )
                    case .failure(let error):
                        if let rebuildError = error as? MaintenanceRebuildError,
                           rebuildError == .invalidRange {
                            self.finishCurrentJob(
                                status: .failed,
                                message: L("maintenance.message.invalid_range")
                            )
                        } else {
                            self.finishCurrentJob(
                                failedBy: error,
                                context: "Rebuild sessions maintenance job failed"
                            )
                        }
                    }
                }
            }

        case .recomputeTags:
            guard let start = job.rangeStart, let end = job.rangeEnd else {
                finishCurrentJob(status: .failed, message: L("maintenance.message.invalid_range"))
                return
            }
            updateProgress(0.2, message: L("maintenance.message.recomputing"))
            DatabaseService.shared.recomputeTags(rangeStart: start, rangeEnd: end) { result in
                self.queue.async {
                    switch result {
                    case .success(let count):
                        self.updateProgress(0.9, message: L("maintenance.message.finalizing"))
                        self.finishCurrentJob(
                            status: .succeeded,
                            message: String(format: L("maintenance.message.recompute_succeeded"), count)
                        )
                    case .failure(let error):
                        self.finishCurrentJob(
                            failedBy: error,
                            context: "Recompute categories maintenance job failed"
                        )
                    }
                }
            }

        case .compaction:
            guard let days = job.days,
                  let minDurationSeconds = job.minDurationSeconds,
                  let mergeGapSeconds = job.mergeGapSeconds else {
                finishCurrentJob(status: .failed, message: L("maintenance.message.invalid_range"))
                return
            }
            updateProgress(0.2, message: L("maintenance.message.compacting"))
            DatabaseService.shared.compactRecentActivities(
                days: days,
                minDurationSeconds: minDurationSeconds,
                mergeGapSeconds: mergeGapSeconds
            ) { result in
                self.queue.async {
                    switch result {
                    case .success(let summary):
                        self.updateProgress(0.9, message: L("maintenance.message.finalizing"))
                        self.finishCurrentJob(
                            status: .succeeded,
                            message: String(
                                format: L("maintenance.message.compaction_succeeded"),
                                summary.mergedCount,
                                summary.droppedCount
                            )
                        )
                    case .failure(let error):
                        self.finishCurrentJob(
                            failedBy: error,
                            context: "Compaction maintenance job failed"
                        )
                    }
                }
            }
        }
    }

    private func finishCurrentJob(status: MaintenanceJobStatus, message: String?) {
        guard var current = activeJob else { return }
        current.status = status
        current.progress = status == .succeeded ? 1.0 : current.progress
        current.message = message
        current.finishedAt = Date()

        if status == .failed {
            current.errorMessage = message
            updateLastError(message)
        } else {
            updateLastError(nil)
        }

        activeJob = nil
        updateCurrent(nil)
        updateLastFinishedJob(current)
        if status == .succeeded {
            updateLastCompletedAt(current.finishedAt)
            if let start = current.rangeStart, let end = current.rangeEnd {
                AggregationService.shared.recordDatabaseChange(rangeStart: start, rangeEnd: end)
            } else {
                AggregationService.shared.recordDatabaseChange(rangeStart: 0, rangeEnd: Int64.max)
            }
            NotificationCenter.default.post(name: ActivityTracker.didRecordSessionNotification, object: nil)
        }

        AppLogger.log("Maintenance job finished: \(current.title) status=\(status.rawValue)", category: "maintenance")
        startNextIfNeeded()
    }

    private func finishCurrentJob(failedBy error: Error, context: String) {
        let safeMessage = UserFacingErrorMessage.loggedMessage(
            for: error,
            context: context,
            category: "maintenance"
        )
        finishCurrentJob(status: .failed, message: safeMessage)
    }

    private func updateProgress(_ value: Double, message: String?) {
        guard var current = activeJob else { return }
        current.progress = value
        current.message = message
        activeJob = current
        updateCurrent(current)
    }

    private func updateCurrent(_ job: MaintenanceJob?) {
        DispatchQueue.main.async {
            self.currentJob = job
        }
    }

    private func updateQueue(_ queue: [MaintenanceJob]) {
        DispatchQueue.main.async {
            self.queuedJobs = queue
        }
    }

    private func updateLastFinishedJob(_ job: MaintenanceJob?) {
        DispatchQueue.main.async {
            self.lastFinishedJob = job
        }
    }

    private func updateLastError(_ error: String?) {
        DispatchQueue.main.async {
            self.lastError = error
        }
    }

    private func updateLastCompletedAt(_ date: Date?) {
        DispatchQueue.main.async {
            self.lastCompletedAt = date
        }
    }

}
