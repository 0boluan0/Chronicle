//
//  WorkBlockProjectionService.swift
//  Chronicle
//

import Foundation

enum WorkBlockProjectionError: Error, LocalizedError, Equatable {
    case invalidCutoff
    case stopped

    var errorDescription: String? {
        switch self {
        case .invalidCutoff:
            return "The work-block projection cutoff is invalid."
        case .stopped:
            return "The work-block projection service is stopped."
        }
    }
}

nonisolated struct CompletedWorkBlockProjection: Equatable, Sendable {
    let cutoff: Int64
    let revision: UInt64
}

struct WorkBlockProjectionRefreshResult {
    let workBlocks: [WorkBlockRow]
    let completedProjection: CompletedWorkBlockProjection
}

@MainActor
final class WorkBlockProjectionService {
    static let shared = WorkBlockProjectionService(database: .shared) {
        AppState.shared.isPopoverShown || AppState.shared.dailyReviewReminderEnabled
    }
    nonisolated static let didRefreshNotification = Notification.Name("ChronicleWorkBlocksDidRefresh")
    nonisolated static let completedCutoffUserInfoKey = "completedCutoff"
    nonisolated static let completedRevisionUserInfoKey = "completedRevision"

    private let database: DatabaseService
    private let needsBackgroundProjection: () -> Bool
    private var liveReaders = Set<UUID>()
    private var activityObserver: NSObjectProtocol?
    private var refreshWorkItem: DispatchWorkItem?
    private var isRefreshing = false
    private var acceptsRefreshes = true
    private var nextRefreshToken: UInt64 = 0
    private var activeRefreshToken: UInt64?
    private var activeRefreshCutoff: Int64?
    private var activeRefreshCompletions: [((Result<WorkBlockProjectionRefreshResult, Error>) -> Void)] = []
    private var queuedRefreshCutoff: Int64?
    private var queuedRefreshCompletions: [((Result<WorkBlockProjectionRefreshResult, Error>) -> Void)] = []

    private init(database: DatabaseService, needsBackgroundProjection: @escaping () -> Bool = { false }) {
        self.database = database
        self.needsBackgroundProjection = needsBackgroundProjection
    }

    // A projection replaces *all* unreviewed work blocks. Do not rebuild months of
    // drafts on each checkpoint for someone who only uses the time overview.
    // Consumers prepare their initial snapshot using the existing read barrier.
    func setLiveReader(_ reader: UUID, active: Bool) {
        if active { liveReaders.insert(reader) } else { liveReaders.remove(reader) }
    }

    private var hasAutomaticConsumer: Bool {
        !liveReaders.isEmpty || needsBackgroundProjection()
    }

    #if DEBUG
    static func makeTestInstance(database: DatabaseService) -> WorkBlockProjectionService {
        WorkBlockProjectionService(database: database)
    }
    #endif

    func start() {
        guard activityObserver == nil else { return }
        acceptsRefreshes = true
        nextRefreshToken &+= 1
        activityObserver = NotificationCenter.default.addObserver(
            forName: ActivityTracker.didRecordSessionNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.hasAutomaticConsumer else { return }
                self.scheduleRefresh()
            }
        }
        if hasAutomaticConsumer { scheduleRefresh(delay: 0) }
    }

    func stop() {
        acceptsRefreshes = false
        nextRefreshToken &+= 1
        activeRefreshToken = nil
        activeRefreshCutoff = nil
        isRefreshing = false
        let cancelledCompletions = activeRefreshCompletions + queuedRefreshCompletions
        activeRefreshCompletions = []
        queuedRefreshCutoff = nil
        queuedRefreshCompletions = []
        if let activityObserver {
            NotificationCenter.default.removeObserver(activityObserver)
            self.activityObserver = nil
        }
        refreshWorkItem?.cancel()
        refreshWorkItem = nil
        cancelledCompletions.forEach {
            $0(.failure(WorkBlockProjectionError.stopped))
        }
    }

    private func scheduleRefresh(delay: TimeInterval = 1) {
        guard acceptsRefreshes else { return }
        refreshWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.refreshWorkItem = nil
            guard self.hasAutomaticConsumer else { return }
            self.refreshNow()
        }
        refreshWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: workItem)
    }

    func refreshNow(completion: ((Result<[WorkBlockRow], Error>) -> Void)? = nil) {
        refreshNow(
            through: Int64(Date().timeIntervalSince1970),
            completion: completion
        )
    }

    func refreshNow(
        through cutoff: Int64,
        completion: ((Result<[WorkBlockRow], Error>) -> Void)? = nil
    ) {
        enqueueRefresh(
            through: cutoff,
            completion: completion.map { legacyCompletion in
                { result in
                    legacyCompletion(result.map(\.workBlocks))
                }
            }
        )
    }

    func refreshNowWithReceipt(
        through cutoff: Int64,
        completion: @escaping (Result<WorkBlockProjectionRefreshResult, Error>) -> Void
    ) {
        enqueueRefresh(through: cutoff, completion: completion)
    }

    private func enqueueRefresh(
        through cutoff: Int64,
        completion: ((Result<WorkBlockProjectionRefreshResult, Error>) -> Void)?
    ) {
        guard acceptsRefreshes else {
            completion?(.failure(WorkBlockProjectionError.stopped))
            return
        }
        guard cutoff > 0 else {
            completion?(.failure(WorkBlockProjectionError.invalidCutoff))
            return
        }
        refreshWorkItem?.cancel()
        refreshWorkItem = nil
        if isRefreshing {
            // A request that arrives mid-flight may correspond to activity persisted
            // after the active refresh fetched its inputs. Always queue one follow-up
            // pass instead of claiming that the in-flight result covers the request.
            queuedRefreshCutoff = max(queuedRefreshCutoff ?? cutoff, cutoff)
            if let completion { queuedRefreshCompletions.append(completion) }
            return
        }

        beginRefresh(
            through: cutoff,
            completions: completion.map { [$0] } ?? []
        )
    }

    private func beginRefresh(
        through cutoff: Int64,
        completions: [((Result<WorkBlockProjectionRefreshResult, Error>) -> Void)]
    ) {
        isRefreshing = true
        nextRefreshToken &+= 1
        let refreshToken = nextRefreshToken
        activeRefreshToken = refreshToken
        activeRefreshCutoff = cutoff
        activeRefreshCompletions = completions

        database.latestReviewCheckpoint { [weak self] checkpointResult in
            DispatchQueue.main.async {
                guard let self, self.activeRefreshToken == refreshToken else { return }
                switch checkpointResult {
                case .failure(let error):
                    self.finish(.failure(error), token: refreshToken)
                case .success(let checkpoint):
                    guard (checkpoint ?? 0) < cutoff else {
                        self.finish(.success([]), token: refreshToken)
                        return
                    }
                    self.fetchInputsAndReplace(
                        rangeStart: checkpoint ?? 0,
                        rangeEnd: cutoff,
                        token: refreshToken
                    )
                }
            }
        }
    }

    private func fetchInputsAndReplace(
        rangeStart: Int64,
        rangeEnd: Int64,
        token: UInt64
    ) {
        database.fetchTags { [weak self] tagsResult in
            DispatchQueue.main.async {
                guard let self, self.activeRefreshToken == token else { return }
                switch tagsResult {
                case .failure(let error):
                    self.finish(.failure(error), token: token)
                case .success(let tags):
                    self.database.fetchActivitiesOverlappingRange(start: rangeStart, end: rangeEnd) { [weak self] activitiesResult in
                        DispatchQueue.main.async {
                            guard let self, self.activeRefreshToken == token else { return }
                            switch activitiesResult {
                            case .failure(let error):
                                self.finish(.failure(error), token: token)
                            case .success(let activities):
                                self.database.fetchTrackingPauseBoundaries(
                                    start: rangeStart,
                                    end: rangeEnd
                                ) { [weak self] boundariesResult in
                                    DispatchQueue.main.async {
                                        guard let self, self.activeRefreshToken == token else { return }
                                        switch boundariesResult {
                                        case .failure(let error):
                                            self.finish(.failure(error), token: token)
                                        case .success(let boundaries):
                                            DispatchQueue.global(qos: .userInitiated).async {
                                                let drafts = WorkBlockBuilder.build(
                                                    activities: activities,
                                                    tags: tags,
                                                    rangeStart: rangeStart,
                                                    rangeEnd: rangeEnd,
                                                    hardSplitBoundaries: boundaries
                                                )
                                                DispatchQueue.main.async {
                                                    guard self.activeRefreshToken == token else { return }
                                                    self.replace(
                                                        drafts: drafts,
                                                        rangeStart: rangeStart,
                                                        rangeEnd: rangeEnd,
                                                        token: token
                                                    )
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func replace(
        drafts: [InferredWorkBlockDraft],
        rangeStart: Int64,
        rangeEnd: Int64,
        token: UInt64
    ) {
        database.replaceDraftWorkBlocks(
            rangeStart: rangeStart,
            rangeEnd: rangeEnd,
            drafts: drafts
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.activeRefreshToken == token else { return }
                self.finish(result, token: token)
            }
        }
    }

    private func finish(
        _ result: Result<[WorkBlockRow], Error>,
        token: UInt64
    ) {
        guard activeRefreshToken == token else { return }
        let completions = activeRefreshCompletions
        let completedCutoff = activeRefreshCutoff
        let nextCutoff = queuedRefreshCutoff
        let nextCompletions = queuedRefreshCompletions
        activeRefreshCompletions = []
        queuedRefreshCutoff = nil
        queuedRefreshCompletions = []
        activeRefreshToken = nil
        activeRefreshCutoff = nil
        isRefreshing = false

        // Claim the queued pass before invoking observers or completions. A
        // callback that asks for another refresh will then join the queue
        // behind this pass instead of starting a competing pipeline.
        if let nextCutoff {
            beginRefresh(through: nextCutoff, completions: nextCompletions)
        }

        let receiptResult: Result<WorkBlockProjectionRefreshResult, Error> = result.flatMap { workBlocks in
            guard let completedCutoff else {
                return .failure(WorkBlockProjectionError.invalidCutoff)
            }
            return .success(WorkBlockProjectionRefreshResult(
                workBlocks: workBlocks,
                completedProjection: CompletedWorkBlockProjection(
                    cutoff: completedCutoff,
                    revision: token
                )
            ))
        }

        if case .success(let receipt) = receiptResult {
            let userInfo: [AnyHashable: Any] = [
                Self.completedCutoffUserInfoKey: receipt.completedProjection.cutoff,
                Self.completedRevisionUserInfoKey: receipt.completedProjection.revision
            ]
            NotificationCenter.default.post(
                name: Self.didRefreshNotification,
                object: nil,
                userInfo: userInfo
            )
        } else if case .failure(let error) = receiptResult {
            AppLogger.log("Work block projection failed: \(error.localizedDescription)", category: "work-blocks")
        }
        completions.forEach { $0(receiptResult) }
    }

    nonisolated static func completedCutoff(from notification: Notification) -> Int64? {
        if let cutoff = notification.userInfo?[completedCutoffUserInfoKey] as? Int64 {
            return cutoff
        }
        return (notification.userInfo?[completedCutoffUserInfoKey] as? NSNumber)?.int64Value
    }

    nonisolated static func completedProjection(
        from notification: Notification
    ) -> CompletedWorkBlockProjection? {
        guard let cutoff = completedCutoff(from: notification), cutoff > 0 else {
            return nil
        }
        let revision: UInt64?
        if let value = notification.userInfo?[completedRevisionUserInfoKey] as? UInt64 {
            revision = value
        } else if let number = notification.userInfo?[completedRevisionUserInfoKey] as? NSNumber,
                  number.int64Value > 0 {
            revision = number.uint64Value
        } else {
            revision = nil
        }
        guard let revision, revision > 0 else { return nil }
        return CompletedWorkBlockProjection(cutoff: cutoff, revision: revision)
    }
}
