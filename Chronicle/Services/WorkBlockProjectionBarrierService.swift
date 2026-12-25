//
//  WorkBlockProjectionBarrierService.swift
//  Chronicle
//

import Foundation

enum WorkBlockProjectionActivityBoundary {
    case checkpointForRead
    case rolloverForReview
}

struct PreparedWorkBlockProjection {
    let cutoff: Int64
    let rollover: SessionNormalizer.RolloverResult?
    let completedProjection: CompletedWorkBlockProjection
}

/// Makes a fixed-cutoff projection observe every activity Chronicle accepted
/// before the request. Ordinary reads checkpoint the open session without
/// splitting it; review completion rolls it over to freeze the review boundary.
@MainActor
final class WorkBlockProjectionBarrierService {
    static let shared = WorkBlockProjectionBarrierService(
        activityTracker: .shared,
        projection: .shared
    )

    private let activityTracker: ActivityTracker
    private let projection: WorkBlockProjectionService

    init(
        activityTracker: ActivityTracker,
        projection: WorkBlockProjectionService
    ) {
        self.activityTracker = activityTracker
        self.projection = projection
    }

    #if DEBUG
    static func makeTestInstance(
        activityTracker: ActivityTracker,
        projection: WorkBlockProjectionService
    ) -> WorkBlockProjectionBarrierService {
        WorkBlockProjectionBarrierService(
            activityTracker: activityTracker,
            projection: projection
        )
    }
    #endif

    func prepareProjection(
        through cutoff: Date = Date(),
        boundary: WorkBlockProjectionActivityBoundary,
        completion: @escaping (Result<PreparedWorkBlockProjection, Error>) -> Void
    ) {
        let cutoffEpoch = Int64(cutoff.timeIntervalSince1970)
        guard cutoffEpoch > 0 else {
            DispatchQueue.main.async {
                completion(.failure(WorkBlockProjectionError.invalidCutoff))
            }
            return
        }

        prepareActivityBoundary(through: cutoff, boundary: boundary) { [projection] boundaryResult in
            DispatchQueue.main.async {
                switch boundaryResult {
                case .failure(let error):
                    completion(.failure(error))
                case .success(let rollover):
                    projection.refreshNowWithReceipt(through: cutoffEpoch) { projectionResult in
                        completion(projectionResult.map { receipt in
                            PreparedWorkBlockProjection(
                                cutoff: cutoffEpoch,
                                rollover: rollover,
                                completedProjection: receipt.completedProjection
                            )
                        })
                    }
                }
            }
        }
    }

    private func prepareActivityBoundary(
        through cutoff: Date,
        boundary: WorkBlockProjectionActivityBoundary,
        completion: @escaping (Result<SessionNormalizer.RolloverResult?, Error>) -> Void
    ) {
        switch boundary {
        case .checkpointForRead:
            activityTracker.checkpointCurrentSessionForRead(at: cutoff) { result in
                completion(result.map { _ in nil })
            }
        case .rolloverForReview:
            activityTracker.rolloverCurrentSession(at: cutoff) { result in
                switch result {
                case .success(let rollover):
                    completion(.success(rollover))
                case .failure(let error as ActivityRolloverError)
                    where error == .cutoffPrecedesSessionStart:
                    // Reaching this callback still forms the tracker barrier;
                    // the current half-open session contributes nothing before
                    // this fixed review cutoff.
                    completion(.success(nil))
                case .failure(let error):
                    completion(.failure(error))
                }
            }
        }
    }
}
