//
//  DatabaseService+ReviewExport.swift
//  Chronicle
//

import Foundation
import SQLCipher

extension DatabaseService {
    /// Returns completed current revision leaves with an immutable block or frozen Note
    /// overlapping the requested range. Pending work and live Notes never participate.
    func fetchCurrentReviewSnapshotDetails(
        overlappingRangeStart rangeStart: Int64,
        rangeEnd: Int64,
        completion: @escaping (Result<[ReviewSnapshotDetail], Error>) -> Void
    ) {
        queue.async { [self] in
            do {
                guard rangeEnd > rangeStart else { throw ReviewDomainError.invalidRange }
                try openDatabaseIfNeeded()
                completion(.success(try fetchCurrentReviewSnapshotDetailsInternal(
                    rangeStart: rangeStart,
                    rangeEnd: rangeEnd
                )))
            } catch {
                AppLogger.log(
                    "Fetch current review snapshots for export failed: \(error.localizedDescription)",
                    category: "db"
                )
                completion(.failure(error))
            }
        }
    }
}

private extension DatabaseService {
    func fetchCurrentReviewSnapshotDetailsInternal(
        rangeStart: Int64,
        rangeEnd: Int64
    ) throws -> [ReviewSnapshotDetail] {
        let sql = """
        SELECT s.id, s.range_start, s.range_end, s.completed_at, s.overall_note,
               s.checkpoint_after, s.revision_of_id, s.evidence_deleted_at,
               s.notes_capture_version
        FROM ReviewSnapshots s
        WHERE NOT EXISTS (
            SELECT 1
            FROM ReviewSnapshots child
            WHERE child.revision_of_id = s.id
        )
          AND (
              EXISTS (
                  SELECT 1
                  FROM ReviewSnapshotBlocks block_overlap
                  WHERE block_overlap.snapshot_id = s.id
                    AND block_overlap.start_time < ?
                    AND block_overlap.end_time > ?
              )
              OR EXISTS (
                  SELECT 1
                  FROM ReviewSnapshotNotes note_overlap
                  WHERE note_overlap.snapshot_id = s.id
                    AND (
                        (note_overlap.kind = 'point'
                         AND note_overlap.start_time >= ?
                         AND note_overlap.start_time < ?)
                        OR
                        (note_overlap.kind = 'interval'
                         AND note_overlap.start_time < ?
                         AND note_overlap.end_time > ?)
                    )
              )
          )
        ORDER BY s.range_start ASC, s.completed_at ASC, s.id ASC;
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw DatabaseError.prepareFailed(sqliteErrorMessage(db), sql: sql)
        }
        defer { sqlite3_finalize(statement) }
        try bind(sql: sql, result: sqlite3_bind_int64(statement, 1, rangeEnd), detail: "range_end")
        try bind(sql: sql, result: sqlite3_bind_int64(statement, 2, rangeStart), detail: "range_start")
        try bind(sql: sql, result: sqlite3_bind_int64(statement, 3, rangeStart), detail: "point_range_start")
        try bind(sql: sql, result: sqlite3_bind_int64(statement, 4, rangeEnd), detail: "point_range_end")
        try bind(sql: sql, result: sqlite3_bind_int64(statement, 5, rangeEnd), detail: "interval_range_end")
        try bind(sql: sql, result: sqlite3_bind_int64(statement, 6, rangeStart), detail: "interval_range_start")

        var details: [ReviewSnapshotDetail] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return details }
            guard result == SQLITE_ROW else {
                throw DatabaseError.stepFailed(sqliteErrorMessage(db), sql: sql)
            }
            let snapshot = readReviewSnapshotRow(statement: statement)
            details.append(ReviewSnapshotDetail(
                snapshot: snapshot,
                blocks: try fetchReviewSnapshotBlocksInternal(snapshotId: snapshot.id),
                notes: try fetchReviewSnapshotNotesInternal(snapshotId: snapshot.id)
            ))
        }
    }
}
