//
//  DatabaseService+Health.swift
//  Chronicle
//

import Foundation
import SQLCipher

// MARK: - Health Check DAO

extension DatabaseService {
    func runHealthChecksInternal() throws -> HealthCheckReport {
        var issues: [HealthCheckIssue] = []
        var metrics: [String: String] = [:]
        let checkedAt = Date()

        let cipherVersion = try fetchHealthText(sql: "PRAGMA cipher_version;")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        metrics["database_cipher"] = cipherVersion.isEmpty ? "unavailable" : "SQLCipher \(cipherVersion)"
        if cipherVersion.isEmpty {
            issues.append(HealthCheckIssue(
                severity: .error,
                message: "SQLCipher is not active for the Chronicle archive.",
                details: nil
            ))
        }

        let databaseFormat = try SQLCipherDatabase.fileFormat(
            at: databaseURL,
            trustedRoots: databasePathScope
        )
        let archiveIsEncrypted = databaseFormat == .encryptedOrUnknown
        metrics["database_encrypted"] = archiveIsEncrypted ? "true" : "false"
        if !archiveIsEncrypted {
            issues.append(HealthCheckIssue(
                severity: .error,
                message: "The Chronicle archive does not have an encrypted database header.",
                details: nil
            ))
        }

        let requiredActivityColumns: Set<String> = [
            "start_time",
            "end_time",
            "is_idle",
            "bundle_id",
            "rule_tag_id",
            "user_tag_override_id",
            "effective_tag_id"
        ]
        let requiredRawEventColumns: Set<String> = [
            "ts",
            "type",
            "bundle_id",
            "app_name",
            "window_title",
            "payload"
        ]
        let requiredActivityIndexes: Set<String> = [
            "idx_activities_start_time",
            "idx_activities_end_time",
            "idx_activities_start_end",
            "idx_activities_app_name",
            "idx_activities_tag_id",
            "idx_activities_is_idle",
            "idx_activities_is_idle_start",
            "idx_activities_bundle_id",
            "idx_activities_bundle_id_start",
            "idx_activities_rule_tag_id",
            "idx_activities_user_tag_override_id",
            "idx_activities_effective_tag_id",
            "idx_activities_effective_tag_id_start"
        ]
        let requiredRawEventIndexes: Set<String> = [
            "idx_rawevents_ts",
            "idx_rawevents_type",
            "idx_rawevents_type_ts"
        ]
        let requiredMarkerIndexes: Set<String> = [
            "idx_markers_timestamp"
        ]
        let requiredMarkerSpanIndexes: Set<String> = [
            "idx_marker_spans_start_time",
            "idx_marker_spans_end_time",
            "idx_marker_spans_text"
        ]

        if !(try tableExists("Activities")) {
            issues.append(HealthCheckIssue(severity: .error, message: "Missing table: Activities", details: nil))
        } else {
            let columns = try fetchColumnNames(table: "Activities")
            for col in requiredActivityColumns where !columns.contains(col) {
                issues.append(HealthCheckIssue(severity: .error, message: "Activities missing column: \(col)", details: nil))
            }

            let indexes = try fetchIndexNames(table: "Activities")
            for idx in requiredActivityIndexes where !indexes.contains(idx) {
                issues.append(HealthCheckIssue(severity: .warning, message: "Activities missing index: \(idx)", details: nil))
            }
        }

        if !(try tableExists("RawEvents")) {
            issues.append(HealthCheckIssue(severity: .error, message: "Missing table: RawEvents", details: nil))
        } else {
            let columns = try fetchColumnNames(table: "RawEvents")
            for col in requiredRawEventColumns where !columns.contains(col) {
                issues.append(HealthCheckIssue(severity: .error, message: "RawEvents missing column: \(col)", details: nil))
            }

            let indexes = try fetchIndexNames(table: "RawEvents")
            for idx in requiredRawEventIndexes where !indexes.contains(idx) {
                issues.append(HealthCheckIssue(severity: .warning, message: "RawEvents missing index: \(idx)", details: nil))
            }
        }

        if !(try tableExists("Markers")) {
            issues.append(HealthCheckIssue(severity: .warning, message: "Missing table: Markers", details: nil))
        } else {
            let indexes = try fetchIndexNames(table: "Markers")
            for idx in requiredMarkerIndexes where !indexes.contains(idx) {
                issues.append(HealthCheckIssue(severity: .warning, message: "Markers missing index: \(idx)", details: nil))
            }
        }

        if !(try tableExists("MarkerSpans")) {
            issues.append(HealthCheckIssue(severity: .warning, message: "Missing table: MarkerSpans", details: nil))
        } else {
            let indexes = try fetchIndexNames(table: "MarkerSpans")
            for idx in requiredMarkerSpanIndexes where !indexes.contains(idx) {
                issues.append(HealthCheckIssue(severity: .warning, message: "MarkerSpans missing index: \(idx)", details: nil))
            }
        }

        if !(try tableExists("SchemaMigrations")) {
            issues.append(HealthCheckIssue(severity: .warning, message: "Missing table: SchemaMigrations", details: nil))
        }

        let requiredReviewTables = [
            "WorkBlocks",
            "WorkBlockOverrides",
            "WorkBlockStructuralEdits",
            "WorkBlockEvidence",
            "ReviewSnapshots",
            "ReviewSnapshotBlocks",
            "ReviewSnapshotNotes",
            "ExportRecords"
        ]
        for table in requiredReviewTables where !(try tableExists(table)) {
            issues.append(HealthCheckIssue(severity: .error, message: "Missing table: \(table)", details: nil))
        }
        if try tableExists("ReviewSnapshots") {
            let columns = try fetchColumnNames(table: "ReviewSnapshots")
            if !columns.contains("notes_capture_version") {
                issues.append(HealthCheckIssue(
                    severity: .error,
                    message: "ReviewSnapshots missing column: notes_capture_version",
                    details: nil
                ))
            }
        }
        if try tableExists("ReviewSnapshotNotes") {
            let requiredIndexes: Set<String> = [
                "idx_review_snapshot_notes_snapshot_ordinal",
                "idx_review_snapshot_notes_range"
            ]
            let indexes = try fetchIndexNames(table: "ReviewSnapshotNotes")
            for index in requiredIndexes where !indexes.contains(index) {
                issues.append(HealthCheckIssue(
                    severity: .warning,
                    message: "ReviewSnapshotNotes missing index: \(index)",
                    details: nil
                ))
            }
        }

        let nullEndCount = try fetchCount(sql: "SELECT COUNT(*) FROM Activities WHERE end_time IS NULL;")
        metrics["activities_end_time_null"] = String(nullEndCount)
        if nullEndCount > 0 {
            issues.append(HealthCheckIssue(severity: .error, message: "Activities with NULL end_time: \(nullEndCount)", details: nil))
        }

        let invalidRangeCount = try fetchCount(sql: "SELECT COUNT(*) FROM Activities WHERE end_time < start_time;")
        metrics["activities_invalid_range"] = String(invalidRangeCount)
        if invalidRangeCount > 0 {
            issues.append(HealthCheckIssue(severity: .error, message: "Activities with end_time < start_time: \(invalidRangeCount)", details: nil))
        }

        let overlapCount = try fetchCount(sql: """
        SELECT COUNT(*) FROM (
            SELECT 1
            FROM Activities a
            JOIN Activities b
              ON a.id < b.id
             AND a.bundle_id IS NOT NULL
             AND a.bundle_id = b.bundle_id
             AND a.start_time < b.end_time
             AND b.start_time < a.end_time
            LIMIT 1000
        );
        """)
        metrics["activities_overlap_sample"] = String(overlapCount)
        if overlapCount > 0 {
            issues.append(HealthCheckIssue(severity: .warning, message: "Overlapping sessions for same bundle_id detected (sampled)", details: nil))
        }

        let rawEventOutOfOrderCount = try fetchCount(sql: """
        SELECT COUNT(*) FROM (
            SELECT ts, LAG(ts) OVER (ORDER BY id) AS prev_ts
            FROM RawEvents
        )
        WHERE prev_ts IS NOT NULL AND ts < prev_ts;
        """)
        metrics["rawevents_out_of_order"] = String(rawEventOutOfOrderCount)
        if rawEventOutOfOrderCount > 0 {
            issues.append(HealthCheckIssue(severity: .warning, message: "RawEvents out of order: \(rawEventOutOfOrderCount)", details: nil))
        }

        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: checkedAt)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart)
            ?? todayStart.addingTimeInterval(86_400)
        let todayStartEpoch = Int64(todayStart.timeIntervalSince1970)
        let tomorrowStartEpoch = Int64(tomorrowStart.timeIntervalSince1970)
        let todayRawEventCount = try fetchCount(sql: """
        SELECT COUNT(*)
        FROM RawEvents
        WHERE ts >= \(todayStartEpoch) AND ts < \(tomorrowStartEpoch);
        """)
        let todayActivitySessionCount = try fetchCount(sql: """
        SELECT COUNT(*)
        FROM Activities
        WHERE start_time < \(tomorrowStartEpoch) AND end_time > \(todayStartEpoch);
        """)
        metrics["today_raw_event_count"] = String(todayRawEventCount)
        metrics["today_activity_session_count"] = String(todayActivitySessionCount)

        if try tableExists("WorkBlocks") {
            let invalidWorkBlockCount = try fetchCount(
                sql: "SELECT COUNT(*) FROM WorkBlocks WHERE end_time <= start_time OR TRIM(inferred_title) = '';"
            )
            metrics["work_blocks_invalid"] = String(invalidWorkBlockCount)
            if invalidWorkBlockCount > 0 {
                issues.append(HealthCheckIssue(
                    severity: .error,
                    message: "Invalid work blocks: \(invalidWorkBlockCount)",
                    details: nil
                ))
            }

            if try tableExists("WorkBlockOverrides") {
                let hasReviewSnapshots = try tableExists("ReviewSnapshots")
                let mutablePendingPredicate = hasReviewSnapshots ? """
                          AND (
                              (SELECT MAX(checkpoint_after) FROM ReviewSnapshots) IS NULL
                              OR COALESCE(o.user_end_time, w.end_time)
                                 > (SELECT MAX(checkpoint_after) FROM ReviewSnapshots)
                          )
                """ : ""
                let pendingOverlapCount = try fetchCount(sql: """
                SELECT COUNT(*)
                FROM (
                    SELECT effective_start,
                           MAX(effective_end) OVER (
                               ORDER BY effective_start, effective_end, id
                               ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
                           ) AS previous_max_end
                    FROM (
                        SELECT w.id,
                               COALESCE(o.user_start_time, w.start_time) AS effective_start,
                               COALESCE(o.user_end_time, w.end_time) AS effective_end
                        FROM WorkBlocks w
                        LEFT JOIN WorkBlockOverrides o ON o.work_block_id = w.id
                        WHERE w.reviewed_snapshot_id IS NULL
                        \(mutablePendingPredicate)
                    )
                )
                WHERE previous_max_end > effective_start;
                """)
                metrics["pending_work_blocks_overlap"] = String(pendingOverlapCount)
                if pendingOverlapCount > 0 {
                    issues.append(HealthCheckIssue(
                        severity: .error,
                        message: "Pending work blocks overlap: \(pendingOverlapCount)",
                        details: "Open Pending Review and adjust the affected start and end times until every moment belongs to only one block."
                    ))
                }

                if hasReviewSnapshots {
                    let orphanedPendingCount = try fetchCount(sql: """
                    SELECT COUNT(*)
                    FROM WorkBlocks w
                    LEFT JOIN WorkBlockOverrides o ON o.work_block_id = w.id
                    WHERE w.reviewed_snapshot_id IS NULL
                      AND (SELECT MAX(checkpoint_after) FROM ReviewSnapshots) IS NOT NULL
                      AND COALESCE(o.user_end_time, w.end_time)
                          <= (SELECT MAX(checkpoint_after) FROM ReviewSnapshots);
                    """)
                    metrics["pending_work_blocks_before_checkpoint"] = String(orphanedPendingCount)
                    if orphanedPendingCount > 0 {
                        issues.append(HealthCheckIssue(
                            severity: .error,
                            message: "Pending work blocks exist before the latest review checkpoint: \(orphanedPendingCount)",
                            details: "Create a support package before changing local history; these blocks are outside the editable Pending Review range."
                        ))
                    }
                }
            }
        }

        if try tableExists("ReviewSnapshots") {
            let invalidSnapshotCount = try fetchCount(sql: """
            SELECT COUNT(*)
            FROM ReviewSnapshots
            WHERE range_end <= range_start OR checkpoint_after < range_end;
            """)
            metrics["review_snapshots_invalid"] = String(invalidSnapshotCount)
            if invalidSnapshotCount > 0 {
                issues.append(HealthCheckIssue(
                    severity: .error,
                    message: "Invalid review snapshots: \(invalidSnapshotCount)",
                    details: nil
                ))
            }

            if try tableExists("ReviewSnapshotNotes") {
                let invalidSnapshotNoteCount = try fetchCount(sql: """
                SELECT COUNT(*)
                FROM ReviewSnapshotNotes n
                JOIN ReviewSnapshots s ON s.id = n.snapshot_id
                WHERE s.notes_capture_version IS NOT 1
                   OR n.ordinal < 0
                   OR n.source_id <= 0
                   OR n.start_time < s.range_start
                   OR n.start_time >= s.range_end
                   OR n.kind NOT IN ('point', 'interval')
                   OR (n.kind = 'point'
                       AND (n.source_start_time != n.start_time
                            OR n.source_end_time IS NOT NULL
                            OR n.end_time IS NOT NULL))
                   OR (n.kind = 'interval'
                       AND (n.source_start_time > n.start_time
                            OR (n.source_end_time IS NOT NULL
                                AND n.source_end_time <= n.source_start_time)
                            OR n.end_time IS NULL
                            OR n.end_time <= n.start_time
                            OR n.end_time > s.range_end
                            OR (n.source_end_time IS NOT NULL
                                AND n.end_time > n.source_end_time)));
                """)
                metrics["review_snapshot_notes_invalid"] = String(invalidSnapshotNoteCount)
                if invalidSnapshotNoteCount > 0 {
                    issues.append(HealthCheckIssue(
                        severity: .error,
                        message: "Invalid review snapshot Notes: \(invalidSnapshotNoteCount)",
                        details: nil
                    ))
                }
            }
        }

        if try tableExists("WorkBlockEvidence") {
            let invalidEvidenceCount = try fetchCount(sql: """
            SELECT COUNT(*)
            FROM WorkBlockEvidence
            WHERE contribution_end <= contribution_start;
            """)
            metrics["work_block_evidence_invalid"] = String(invalidEvidenceCount)
            if invalidEvidenceCount > 0 {
                issues.append(HealthCheckIssue(
                    severity: .error,
                    message: "Invalid work-block evidence links: \(invalidEvidenceCount)",
                    details: nil
                ))
            }
        }

        return HealthCheckReport(checkedAt: checkedAt, issues: issues, metrics: metrics)
    }

    func fetchColumnNames(table: String) throws -> Set<String> {
        let sql = "PRAGMA table_info(\(table));"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "prepare", sql: sql, message: message)
            throw DatabaseError.prepareFailed(message, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        var result = Set<String>()
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let nameC = sqlite3_column_text(statement, 1) else { continue }
            result.insert(String(cString: nameC))
        }
        return result
    }

    func fetchIndexNames(table: String) throws -> Set<String> {
        let sql = "PRAGMA index_list(\(table));"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "prepare", sql: sql, message: message)
            throw DatabaseError.prepareFailed(message, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        var result = Set<String>()
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let nameC = sqlite3_column_text(statement, 1) else { continue }
            result.insert(String(cString: nameC))
        }
        return result
    }

    func fetchCount(sql: String) throws -> Int {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "prepare", sql: sql, message: message)
            throw DatabaseError.prepareFailed(message, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        guard sqlite3_step(statement) == SQLITE_ROW else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "step", sql: sql, message: message)
            throw DatabaseError.stepFailed(message, sql: sql)
        }
        return Int(sqlite3_column_int(statement, 0))
    }

    func fetchHealthText(sql: String) throws -> String {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "prepare", sql: sql, message: message)
            throw DatabaseError.prepareFailed(message, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        guard sqlite3_step(statement) == SQLITE_ROW else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "step", sql: sql, message: message)
            throw DatabaseError.stepFailed(message, sql: sql)
        }
        return sqlite3_column_text(statement, 0).map { String(cString: $0) } ?? ""
    }
}
