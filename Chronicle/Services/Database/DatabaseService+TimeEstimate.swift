import Foundation
import SQLCipher

nonisolated enum TimeCorrection: Sendable {
    case set(TimeKind, String, remember: Bool)
    case automatic
}

nonisolated enum TimeCorrectionError: Error {
    case stale, frozen, invalid, conflictingRule
}

extension DatabaseService {
    /// Take one serialized read of the encrypted archive. Classification runs off both
    /// the main thread and the capture queue. No projection, checkpoint or manual block
    /// is needed and an estimate never writes inferred labels back into history.
    func fetchTimeEstimate(start: Int64, end: Int64, includeReading: Bool,
                           completion: @escaping (Result<TimeEstimate, Error>) -> Void) {
        queue.async { [self] in
            do {
                guard start < end else { throw ReviewDomainError.invalidRange }
                try openDatabaseIfNeeded()
                let bounds = TimeEstimate.evidenceBounds(start: start, end: end)
                let rows = try fetchActivitiesOverlappingRangeInternal(start: bounds.start, end: bounds.end,
                                                                      limit: nil, offset: nil)
                let tags = try fetchTagsInternal()
                let boundaries = try fetchTrackingPauseBoundariesInternal(start: bounds.start, end: bounds.end)
                let checkpoint = try latestReviewCheckpointForMutationInternal()
                DispatchQueue.global(qos: .userInitiated).async {
                    completion(.success(TimeEstimate.calculate(
                        activities: rows, tags: tags, start: start, end: end,
                        boundaries: boundaries, includeReading: includeReading, reviewCheckpoint: checkpoint
                    )))
                }
            } catch { completion(.failure(error)) }
        }
    }
}

extension DatabaseService {
    /// Corrections reuse the archive's tags, overrides and optional exact-match rules.
    /// Compare the complete source, not a clipped interval which might now represent
    /// another row after replay, compaction, a review or an archive restore.
    func correctTime(_ source: ActivityRow, edit: TimeCorrection,
                     completion: @escaping (Result<Void, Error>) -> Void) {
        queue.async { [self] in
            do {
                try openDatabaseIfNeeded()
                try execute(sql: "BEGIN IMMEDIATE TRANSACTION;")
                do {
                    guard !source.isIdle, source.endTime > source.startTime else { throw TimeCorrectionError.invalid }
                    if let cutoff = try latestReviewCheckpointForMutationInternal(), source.startTime < cutoff {
                        throw TimeCorrectionError.frozen
                    }
                    guard try currentTimeSource(id: source.id) == source else { throw TimeCorrectionError.stale }
                    switch edit {
                    case .automatic:
                        try restoreAutomaticTimeTag(source)
                    case let .set(kind, label, remember):
                        let subject = label.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard kind != .idle, subject.count <= 80,
                              subject.rangeOfCharacter(from: .controlCharacters) == nil else {
                            throw TimeCorrectionError.invalid
                        }
                        let name = kind.rawValue.capitalized + (subject.isEmpty ? "" : " / " + subject)
                        let tag = try fetchTagIdByName(name) ?? insertTagInternal(name: name, color: nil)
                        if remember { try rememberExactTimeMatch(source, tag: tag, name: name) }
                        try updateActivityUserOverrideInternal(id: source.id, userTagOverrideId: tag)
                    }
                    try execute(sql: "COMMIT;")
                } catch {
                    try? execute(sql: "ROLLBACK;")
                    throw error
                }
                AggregationService.shared.recordDatabaseChange(rangeStart: source.startTime, rangeEnd: source.endTime)
                completion(.success(()))
            } catch { completion(.failure(error)) }
        }
    }

    private func currentTimeSource(id: Int64) throws -> ActivityRow? {
        let sql = "SELECT \(activitySelectColumns) FROM Activities WHERE id = ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw DatabaseError.prepareFailed(sqliteErrorMessage(db), sql: sql)
        }
        defer { sqlite3_finalize(statement) }
        try bind(sql: sql, result: sqlite3_bind_int64(statement, 1, id), detail: "id")
        return try readActivityRows(statement: statement, sql: sql).first
    }

    private func restoreAutomaticTimeTag(_ row: ActivityRow) throws {
        let tags = try resolveTagIdsForActivityInternal(bundleId: row.bundleId, appName: row.appName,
                                                       windowTitle: row.windowTitle)
        let sql = """
        UPDATE Activities SET user_tag_override_id = NULL, rule_tag_id = ?,
            effective_tag_id = ?, tag_id = ? WHERE id = ?;
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw DatabaseError.prepareFailed(sqliteErrorMessage(db), sql: sql)
        }
        defer { sqlite3_finalize(statement) }
        for (index, value) in [tags.ruleTagId, tags.autoTagId, tags.autoTagId, row.id].enumerated() {
            let slot = Int32(index + 1)
            let rc = value.map { sqlite3_bind_int64(statement, slot, $0) } ?? sqlite3_bind_null(statement, slot)
            try bind(sql: sql, result: rc, detail: "restore activity classification")
        }
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(sqliteErrorMessage(db), sql: sql)
        }
    }

    private func rememberExactTimeMatch(_ row: ActivityRow, tag: Int64, name: String) throws {
        // A missing or redacted title must never silently broaden a window rule to a whole app.
        guard let title = row.windowTitle, title == TimeClassifier.readable(title),
              !row.appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TimeCorrectionError.invalid
        }
        let active = try resolveTagIdsForActivityInternal(bundleId: row.bundleId, appName: row.appName, windowTitle: title)
        if active.ruleTagId == tag { return }
        _ = try insertRuleInternal(name: name, enabled: true, matchBundleId: row.bundleId,
                                   matchAppName: row.appName, matchWindowTitle: title,
                                   matchMode: .equals, tagId: tag, priority: 10)
        let updated = try resolveTagIdsForActivityInternal(bundleId: row.bundleId, appName: row.appName, windowTitle: title)
        guard updated.ruleTagId == tag else { throw TimeCorrectionError.conflictingRule }
    }
}
