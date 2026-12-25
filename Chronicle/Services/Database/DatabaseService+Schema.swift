//
//  DatabaseService+Schema.swift
//  Chronicle
//

import Foundation
import SQLCipher

private struct ArchiveContentRevisionMutation {
    let suffix: String
    let sql: String
}

/// Sanitized failure metadata returned across the pre-defaults async boundary. The underlying
/// operational error remains on the database queue and must never become recovery UI or persisted
/// diagnostics text.
nonisolated struct ArchiveStartupPreparationFailure: Error, Equatable, Sendable {
    let portableArchiveRecoveryOffered: Bool
}

private struct ArchiveContentRevisionTriggerBinding: Hashable {
    let name: String
    let table: String
}

// MARK: - Schema DAO

extension DatabaseService {
    /// Performs the storage-heavy bootstrap on the database queue. The completion always returns
    /// to the main queue so the caller can authorize defaults-backed UI state without blocking
    /// SwiftUI/AppKit startup on migrations, recovery, or integrity validation.
    func prepareArchiveForLocalStateInitialization(
        stableMarkerData: Data?,
        completion: @escaping (
            Result<ArchiveStartupPreparationResult, ArchiveStartupPreparationFailure>
        ) -> Void
    ) {
        queue.async { [self] in
            let result: Result<
                ArchiveStartupPreparationResult,
                ArchiveStartupPreparationFailure
            >
            do {
                result = .success(try prepareArchiveForLocalStateInitialization(
                    stableMarkerData: stableMarkerData
                ))
            } catch {
                // The synchronous preparation path has already attempted to close SQLite, reset
                // schema state, and release its lifecycle lease. Offer unavailable-archive restore
                // only when that cleanup is now fully proven and fresh independent authority says
                // no wipe is pending. This is advisory UI eligibility; restore revalidates the
                // same authority again under its own lifecycle lock before any mutation.
                let portableArchiveRecoveryOffered =
                    canOfferPortableRecoveryAfterStartupFailure(
                        error,
                        stableMarkerData: stableMarkerData
                    )
                result = .failure(
                    ArchiveStartupPreparationFailure(
                        portableArchiveRecoveryOffered: portableArchiveRecoveryOffered
                    )
                )
            }
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    private func canOfferPortableRecoveryAfterStartupFailure(
        _ error: Error,
        stableMarkerData: Data?
    ) -> Bool {
        guard stableMarkerData == nil,
              db == nil,
              !isInitialized,
              context.archiveLifecycleLock == nil,
              !context.archiveAccessDisabledAfterWipe,
              !(error is ArchiveWipeControlStoreError) else {
            return false
        }
        if let databaseError = error as? DatabaseError {
            switch databaseError {
            case .archiveAccessDisabledAfterWipe, .archiveInUse:
                return false
            default:
                break
            }
        }
        do {
            guard try archiveWipeControlStore.loadArchiveWipeMarker() == nil,
                  try !SQLCipherDatabase.hasArchiveWipeIntent(
                    for: databaseURL,
                    trustedRoots: databasePathScope
                  ) else {
                return false
            }
            return true
        } catch {
            return false
        }
    }

    /// Establishes the process-wide ordering boundary required before any local settings may be
    /// observed. The caller has already performed the first Keychain marker probe without
    /// constructing DatabaseService. A clean launch retains this shared lease through the full
    /// database lifetime; a pending wipe completes under exclusive ownership and stays terminal.
    func prepareArchiveForLocalStateInitialization(
        stableMarkerData: Data?
    ) throws -> ArchiveStartupPreparationResult {
        guard db == nil, !isInitialized else {
            throw DatabaseError.openFailed(
                "Archive startup preparation was requested after the database was opened."
            )
        }
        let observedMarkerData = try archiveWipeControlStore.loadArchiveWipeMarker()
        guard observedMarkerData == stableMarkerData else {
            throw ArchiveWipeControlStoreError.stateChanged
        }
        if let stableMarkerData {
            try completeInterruptedArchiveWipe(stableMarkerData: stableMarkerData)
            return .interruptedWipeCompleted
        }

        if let retainedLock = context.archiveLifecycleLock {
            guard retainedLock.mode == .shared else {
                throw DatabaseError.archiveInUse
            }
            try SQLCipherDatabase.validateArchiveLifecycleLock(
                retainedLock,
                for: databaseURL,
                trustedRoots: databasePathScope
            )
            guard try archiveWipeControlStore.loadArchiveWipeMarker() == nil else {
                throw ArchiveWipeControlStoreError.stateChanged
            }
            return .ready
        }

        try SQLCipherDatabase.ensureTrustedDirectory(
            at: appSupportURL,
            trustedRoots: databasePathScope
        )
        try SQLCipherDatabase.ensureTrustedDirectory(
            at: databaseURL.deletingLastPathComponent(),
            trustedRoots: databasePathScope
        )
        let sharedLock = try SQLCipherDatabase.acquireArchiveLifecycleLock(
            for: databaseURL,
            mode: .shared,
            trustedRoots: databasePathScope
        )
        context.archiveLifecycleLock = sharedLock
        do {
            try SQLCipherDatabase.validateArchiveLifecycleLock(
                sharedLock,
                for: databaseURL,
                trustedRoots: databasePathScope
            )
            if let racedMarkerData = try archiveWipeControlStore.loadArchiveWipeMarker() {
                context.archiveLifecycleLock = nil
                sharedLock.release()
                try completeInterruptedArchiveWipe(stableMarkerData: racedMarkerData)
                return .interruptedWipeCompleted
            }
            if try SQLCipherDatabase.hasArchiveWipeIntent(
                for: databaseURL,
                trustedRoots: databasePathScope
            ) {
                throw DatabaseError.migrationFailed(
                    "A local archive wipe receipt exists without its stable control marker. Chronicle preserved the receipt and archive state."
                )
            }
            #if DEBUG
            if AppRuntime.uiTestForcesPreDefaultsStartupFailure {
                // The request is accepted only by AppRuntime's exact production-like workspace
                // allowlist. Throw inside the real shared-lock preparation scope so the ordinary
                // catch path must close/reset/release successfully before recovery can be offered.
                throw DatabaseError.openFailed(
                    "Deterministic pre-defaults archive-startup failure."
                )
            }
            #endif
            // Portable-restore recovery and post-validation cleanup may temporarily promote the
            // lifecycle lease. Complete all of that before defaults-backed runtime state exists;
            // only the final open SQLite handle plus shared lease authorizes local settings.
            try openDatabaseIfNeeded()
            guard isInitialized,
                  db != nil,
                  let finalLock = context.archiveLifecycleLock,
                  finalLock.mode == .shared else {
                throw DatabaseError.openFailed(
                    "Archive startup did not retain its final shared lifecycle lease."
                )
            }
            try SQLCipherDatabase.validateArchiveLifecycleLock(
                finalLock,
                for: databaseURL,
                trustedRoots: databasePathScope
            )
            guard try archiveWipeControlStore.loadArchiveWipeMarker() == nil else {
                throw ArchiveWipeControlStoreError.stateChanged
            }
            return .ready
        } catch {
            let startupError = error
            if let connection = db {
                let closeResult = sqlite3_close(connection)
                guard closeResult == SQLITE_OK else {
                    // Retain the lifecycle lock when SQLite cannot close. This process must quit;
                    // releasing the lock around a still-open handle would make an in-process retry
                    // unsafe and expose the archive to a competing destructive transition.
                    throw DatabaseError.openFailed(
                        "Could not close the archive after startup validation changed: \(sqliteErrorMessage(connection))"
                    )
                }
                db = nil
            }
            context.resetSchemaState()
            let retainedLock = context.archiveLifecycleLock
            context.archiveLifecycleLock = nil
            retainedLock?.release()
            sharedLock.release()
            throw startupError
        }
    }

    func openDatabaseIfNeeded() throws {
        try openDatabaseIfNeeded(allowHealthyRestoreRollbackRetry: true)
    }

    /// Opens at most two archive generations: the installed healthy-replacement
    /// candidate, then (only if its first full validation fails) the exact
    /// receipt-bound previous archive. A terminal rollback control prevents a
    /// later launch from oscillating back to the rejected candidate.
    private func openDatabaseIfNeeded(
        allowHealthyRestoreRollbackRetry: Bool
    ) throws {
        if isInitialized {
            return
        }
        // This Keychain-backed probe must be the first storage observation. In
        // particular, do not create application-support directories or copy
        // legacy support data until old receipt-bound authority has either been
        // resumed or rejected read-only.
        let stableWipeMarker = try archiveWipeControlStore.loadArchiveWipeMarker()
        if context.archiveAccessDisabledAfterWipe, stableWipeMarker == nil {
            throw DatabaseError.archiveAccessDisabledAfterWipe
        }
        if let stableWipeMarker {
            try reconcileInterruptedArchiveWipeIfNeeded(
                stableMarkerData: stableWipeMarker
            )
        }
        try SQLCipherDatabase.ensureTrustedDirectory(
            at: appSupportURL,
            trustedRoots: databasePathScope
        )
        try SQLCipherDatabase.ensureTrustedDirectory(
            at: databaseURL.deletingLastPathComponent(),
            trustedRoots: databasePathScope
        )
        if try SQLCipherDatabase.hasArchiveWipeIntent(
            for: databaseURL,
            trustedRoots: databasePathScope
        ) {
            throw DatabaseError.migrationFailed(
                "A local archive wipe receipt exists without its stable control marker. Chronicle preserved the receipt and archive state."
            )
        }
        try reconcilePendingPortableRestoreIfNeeded()
        try reconcileStagedPortableRestoreIfNeeded()

        var validationLease: SQLCipherDatabase.PortableRestoreValidationLease?
        var validationDeviceKey: Data?

        // Observe validation work while retaining a shared lock. If none is
        // present, that same lock prevents another process from publishing a
        // new validation candidate in the gap before SQLite opens. Work is
        // claimed only after dropping shared and acquiring exclusive.
        validationSearch: while validationLease == nil {
            if context.archiveLifecycleLock == nil {
                context.archiveLifecycleLock = try SQLCipherDatabase.acquireArchiveLifecycleLock(
                    for: databaseURL,
                    mode: .shared,
                    trustedRoots: databasePathScope
                )
            }
            guard let observedLock = context.archiveLifecycleLock else {
                throw DatabaseError.openFailed("The archive lifecycle lock was not retained.")
            }
            try SQLCipherDatabase.validateArchiveLifecycleLock(
                observedLock,
                for: databaseURL,
                trustedRoots: databasePathScope
            )
            guard try SQLCipherDatabase.hasPendingHealthyPortableRestoreValidation(
                for: databaseURL,
                lifecycleLock: observedLock,
                trustedRoots: databasePathScope
            ) else {
                break validationSearch
            }

            context.archiveLifecycleLock = nil
            observedLock.release()
            let exclusiveLock = try SQLCipherDatabase.acquireArchiveLifecycleLock(
                for: databaseURL,
                mode: .exclusive,
                trustedRoots: databasePathScope
            )
            context.archiveLifecycleLock = exclusiveLock
            let deviceKey: Data
            do {
                deviceKey = try databaseKeyProvider(false)
            } catch {
                context.archiveLifecycleLock = nil
                exclusiveLock.release()
                throw DatabaseError.keyManagementFailed(error.localizedDescription)
            }

            let startResult: SQLCipherDatabase.PortableRestoreValidationStartResult
            do {
                startResult = try SQLCipherDatabase.beginHealthyPortableRestoreValidation(
                    for: databaseURL,
                    deviceKey: deviceKey,
                    lifecycleLock: exclusiveLock,
                    trustedRoots: databasePathScope
                )
            } catch {
                context.archiveLifecycleLock = nil
                exclusiveLock.release()
                throw error
            }
            switch startResult {
            case .none:
                context.archiveLifecycleLock = nil
                exclusiveLock.release()
                continue validationSearch
            case .validate(let lease):
                validationLease = lease
                validationDeviceKey = deviceKey
            case .rolledBack(let transactionID):
                context.portableRestoreRollbackNoticeTransactionIDs.insert(transactionID)
                context.archiveLifecycleLock = nil
                exclusiveLock.release()
                guard allowHealthyRestoreRollbackRetry else {
                    throw DatabaseError.openFailed(
                        "Portable restore rollback repeated while the previous archive was being reopened."
                    )
                }
                AppLogger.log(
                    "Recovered the previous healthy archive after interrupted portable-restore validation \(transactionID).",
                    category: "db"
                )
                try openDatabaseIfNeeded(allowHealthyRestoreRollbackRetry: false)
                return
            }
        }
        guard let lifecycleLock = context.archiveLifecycleLock else {
            throw DatabaseError.openFailed("The archive lifecycle lock was not retained.")
        }
        try SQLCipherDatabase.validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: databasePathScope
        )

        var validationWasCommitted = false
        do {
            try performDatabaseOpen(
                lifecycleLock: lifecycleLock,
                validationLease: validationLease,
                validationDeviceKey: validationDeviceKey,
                validationWasCommitted: &validationWasCommitted
            )
            return
        } catch {
            let candidateOpenError = error
            guard let validationLease,
                  !validationWasCommitted else {
                if validationWasCommitted,
                   lifecycleLock.mode == .exclusive,
                   db == nil,
                   context.archiveLifecycleLock === lifecycleLock {
                    context.archiveLifecycleLock = nil
                    lifecycleLock.release()
                }
                throw candidateOpenError
            }
            guard allowHealthyRestoreRollbackRetry else {
                throw candidateOpenError
            }
            guard db == nil else {
                throw DatabaseError.openFailed(
                    "The failed restored archive could not be closed, so automatic rollback was not attempted. Error: \(candidateOpenError.localizedDescription)"
                )
            }
            guard lifecycleLock.mode == .exclusive,
                  context.archiveLifecycleLock === lifecycleLock else {
                throw DatabaseError.openFailed(
                    "The exclusive archive lock was lost before the failed restore could be rolled back. Error: \(candidateOpenError.localizedDescription)"
                )
            }
            let rollbackKey: Data
            if let validationDeviceKey {
                rollbackKey = validationDeviceKey
            } else {
                do {
                    rollbackKey = try databaseKeyProvider(false)
                } catch {
                    context.archiveLifecycleLock = nil
                    lifecycleLock.release()
                    throw DatabaseError.keyManagementFailed(error.localizedDescription)
                }
            }
            do {
                try SQLCipherDatabase.rollbackHealthyPortableRestoreValidation(
                    validationLease,
                    for: databaseURL,
                    deviceKey: rollbackKey,
                    lifecycleLock: lifecycleLock,
                    trustedRoots: databasePathScope
                )
                context.portableRestoreRollbackNoticeTransactionIDs.insert(
                    validationLease.transactionID
                )
            } catch {
                context.archiveLifecycleLock = nil
                lifecycleLock.release()
                throw DatabaseError.openFailed(
                    "The restored archive failed its first full validation and automatic rollback paused safely. Validation error: \(candidateOpenError.localizedDescription). Rollback error: \(error.localizedDescription)"
                )
            }
            context.archiveLifecycleLock = nil
            lifecycleLock.release()
            AppLogger.log(
                "The restored archive failed its first full validation; Chronicle restored the previous healthy archive. Candidate error: \(candidateOpenError.localizedDescription)",
                category: "db"
            )
            do {
                try openDatabaseIfNeeded(allowHealthyRestoreRollbackRetry: false)
            } catch {
                throw DatabaseError.openFailed(
                    "The restored archive failed validation and the previous archive was restored, but that previous archive also failed to open. Candidate error: \(candidateOpenError.localizedDescription). Previous archive error: \(error.localizedDescription)"
                )
            }
        }
    }

    private func performDatabaseOpen(
        lifecycleLock: ArchiveLifecycleLock,
        validationLease: SQLCipherDatabase.PortableRestoreValidationLease?,
        validationDeviceKey: Data?,
        validationWasCommitted: inout Bool
    ) throws {
        try preOpenPreparation()
        try SQLCipherDatabase.validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: databasePathScope
        )

        var inspectedPath = try SQLCipherDatabase.inspectPathState(
            at: databaseURL,
            trustedRoots: databasePathScope
        )
        let databaseFormat = inspectedPath.format
        if databaseFormat == .empty {
            throw DatabaseError.openFailed(
                "The Chronicle database file exists but is empty. It was not replaced or initialized; restore a verified backup or move the empty file aside explicitly."
            )
        }
        if databaseFormat == .missing {
            // A canonical sidecar can contain committed encrypted pages even when the primary is
            // temporarily absent. Reject it before key lookup so a missing Keychain item cannot
            // be replaced and SQLite cannot create a new primary beside unowned recovery state.
            try SQLCipherDatabase.requireNoCanonicalDatabaseSidecars(
                for: databaseURL,
                trustedRoots: databasePathScope
            )
        }

        let encryptionKey: Data
        if let validationDeviceKey {
            encryptionKey = validationDeviceKey
        } else {
            do {
                // Never create a replacement key beside an existing encrypted/unknown archive.
                // Pending migration artifacts are also key-bound recovery state. In particular, a
                // pre-swap receipt can coexist with a plaintext canonical leaf, and a damaged
                // namespace can leave the canonical leaf missing. Creating a new key in either state
                // would poison recovery of the receipt-owned encrypted candidate.
                let hasPendingMigrationArtifacts = try SQLCipherDatabase.hasMigrationArtifacts(
                    for: databaseURL,
                    trustedRoots: databasePathScope
                )
                encryptionKey = try databaseKeyProvider(
                    !hasPendingMigrationArtifacts
                        && (databaseFormat == .missing || databaseFormat == .plaintextSQLite)
                )
            } catch {
                throw DatabaseError.keyManagementFailed(error.localizedDescription)
            }
        }

        if databaseFormat == .missing {
            // Key lookup may create or unlock durable key state and can run arbitrary Keychain
            // interaction. Close the observation gap before proceeding toward primary creation:
            // a sidecar or recovery artifact that appeared during that call belongs to an
            // unverified archive state. In particular, never create an empty database beside a
            // staging/formal receipt, candidate, completed manifest, or control-file temporary.
            try SQLCipherDatabase.requireNoCanonicalDatabaseSidecars(
                for: databaseURL,
                trustedRoots: databasePathScope
            )
            guard try !SQLCipherDatabase.hasMigrationArtifacts(
                for: databaseURL,
                trustedRoots: databasePathScope
            ) else {
                throw DatabaseError.openFailed(
                    "Recovery or migration state appeared while the missing archive was being prepared; no empty archive was created."
                )
            }
        }

        try SQLCipherDatabase.requirePathState(
            inspectedPath,
            at: databaseURL,
            trustedRoots: databasePathScope
        )
        try SQLCipherDatabase.validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: databasePathScope
        )

        if databaseFormat == .plaintextSQLite {
            try SQLCipherDatabase.migratePlaintextDatabaseInPlace(
                at: databaseURL,
                key: encryptionKey,
                trustedRoots: databasePathScope
            )
            inspectedPath = try SQLCipherDatabase.inspectPathState(
                at: databaseURL,
                trustedRoots: databasePathScope
            )
            guard inspectedPath.format == .encryptedOrUnknown else {
                throw DatabaseError.openFailed(
                    "The migrated archive did not remain bound to an encrypted database leaf."
                )
            }
        }

        let initialCandidateURL: URL? = databaseFormat == .missing
            ? databaseURL.deletingLastPathComponent().appendingPathComponent(
                ".\(databaseURL.lastPathComponent).initial-create-\(UUID().uuidString)"
            )
            : nil
        var initialCandidateIdentity: SQLCipherDatabase.FileIdentity?
        var initialCandidateWasPublished = false
        var initializationSucceeded = false
        defer {
            if !initializationSucceeded {
                if let db {
                    if initialCandidateURL != nil {
                        try? execute(sql: "PRAGMA wal_checkpoint(TRUNCATE);")
                        try? execute(sql: "PRAGMA journal_mode=DELETE;")
                    }
                    if sqlite3_close(db) == SQLITE_OK {
                        self.db = nil
                    }
                }
                if let initialCandidateURL,
                   let initialCandidateIdentity,
                   !initialCandidateWasPublished {
                    try? SQLCipherDatabase.removeVerifiedInitialDatabaseCandidate(
                        at: initialCandidateURL,
                        expectedIdentity: initialCandidateIdentity,
                        trustedRoots: databasePathScope
                    )
                }
                context.resetSchemaState()
            }
        }

        let opened = try SQLCipherDatabase.openEncryptedDatabase(
            at: initialCandidateURL ?? databaseURL,
            key: encryptionKey,
            createIfMissing: initialCandidateURL != nil,
            expectedPathState: initialCandidateURL == nil ? inspectedPath : nil,
            afterSecureLeafCreated: { identity in
                initialCandidateIdentity = identity
            },
            beforeSQLiteOpen: initialCandidateURL == nil
                ? nil
                : beforeInitialDatabaseCandidateSQLiteOpen,
            reconcilePendingInPlaceMigrationArtifacts: initialCandidateURL == nil,
            trustedRoots: databasePathScope
        )
        let connection = opened.handle
        db = connection
        AppLogger.log(
            "Encrypted database opened at \((initialCandidateURL ?? databaseURL).path) with SQLCipher \(opened.cipherVersion)",
            category: "db"
        )
        try SQLCipherDatabase.validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: databasePathScope
        )
        try execute(sql: "PRAGMA journal_mode=WAL;")
        try createTablesIfNeeded()
        try cleanupStaleMigrationTableIfNeeded()
        if try needsWindowTitleMigration() {
            try migrateActivitiesWindowTitleNullable()
        }
        try execute(sql: "PRAGMA foreign_keys=ON;")
        try runMigrationsIfNeeded()
        try ensureArchiveContentIdentityTracking()
        hasBundleIdColumn = (try? activitiesColumnExists("bundle_id")) ?? false
        hasRuleTagColumn = (try? activitiesColumnExists("rule_tag_id")) ?? false
        hasUserTagOverrideColumn = (try? activitiesColumnExists("user_tag_override_id")) ?? false
        hasEffectiveTagColumn = (try? activitiesColumnExists("effective_tag_id")) ?? false
        hasRulesBundleIdColumn = (try? rulesColumnExists("match_bundle_id")) ?? false
        hasAppMappingsTaggingModeColumn = (try? appMappingsColumnExists("tagging_mode")) ?? false
        try createActivityIndexes()
        try createMarkerIndexes()
        try createMarkerSpanIndexes()
        if (try? tableExists("RawEvents")) ?? false {
            try createRawEventIndexes()
        }
        try ensureDefaultTagsIfNeeded()
        try ensureDefaultAppMappingsIfNeeded()
        try SQLCipherDatabase.removeVerifiedMigrationArtifacts(
            for: databaseURL,
            trustedRoots: databasePathScope
        )
        try SQLCipherDatabase.validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: databasePathScope
        )
        if let validationLease {
            try beforeCompletedPortableRestoreValidationCommit()
            let currentIdentity = try SQLCipherDatabase.archiveContentIdentity(
                on: connection
            )
            try SQLCipherDatabase.completeHealthyPortableRestoreValidation(
                validationLease,
                for: databaseURL,
                currentInstallationID: currentIdentity.installationID,
                lifecycleLock: lifecycleLock,
                trustedRoots: databasePathScope
            )
            validationWasCommitted = true
        }
        try reconcileCompletedPortableRestoreCleanupAfterValidation(
            deviceKey: encryptionKey,
            lifecycleLock: lifecycleLock
        )
        if let currentLock = context.archiveLifecycleLock,
           let currentConnection = db {
            do {
                let currentIdentity = try SQLCipherDatabase.archiveContentIdentity(
                    on: currentConnection
                )
                let noticeTransactionIDs = try SQLCipherDatabase
                    .healthyPortableRestoreRollbackNoticeTransactionIDs(
                        for: databaseURL,
                        currentInstallationID: currentIdentity.installationID,
                        lifecycleLock: currentLock,
                        trustedRoots: databasePathScope
                    )
                context.portableRestoreRollbackNoticeTransactionIDs.formUnion(
                    noticeTransactionIDs
                )
            } catch {
                // Presentation metadata must never make a safely recovered,
                // usable archive unavailable. A rollback performed in this
                // process remains in the queue-confined outcome above; older
                // unreadable diagnostic state is logged and left untouched.
                AppLogger.log(
                    "Portable-restore recovery notice inspection paused: \(error.localizedDescription)",
                    category: "db"
                )
            }
        }
        if let initialCandidateURL {
            guard let initialCandidateIdentity else {
                throw DatabaseError.openFailed(
                    "The first-run archive candidate lost its creation identity."
                )
            }
            try execute(sql: "PRAGMA wal_checkpoint(TRUNCATE);")
            try execute(sql: "PRAGMA journal_mode=DELETE;")
            let closeResult = sqlite3_close(connection)
            guard closeResult == SQLITE_OK else {
                throw DatabaseError.openFailed(
                    "The initialized first-run archive could not be closed before publication."
                )
            }
            db = nil
            try SQLCipherDatabase.publishInitialDatabaseCandidate(
                at: initialCandidateURL,
                to: databaseURL,
                key: encryptionKey,
                expectedCandidateIdentity: initialCandidateIdentity,
                lifecycleLock: lifecycleLock,
                afterAtomicInstall: {
                    initialCandidateWasPublished = true
                },
                trustedRoots: databasePathScope
            )
            let publishedState = try SQLCipherDatabase.inspectPathState(
                at: databaseURL,
                trustedRoots: databasePathScope
            )
            guard publishedState.format == .encryptedOrUnknown,
                  publishedState.identity == initialCandidateIdentity else {
                throw DatabaseError.openFailed(
                    "The published first-run archive changed before Chronicle reopened it."
                )
            }
            let reopened = try SQLCipherDatabase.openEncryptedDatabase(
                at: databaseURL,
                key: encryptionKey,
                createIfMissing: false,
                expectedPathState: publishedState,
                reconcilePendingInPlaceMigrationArtifacts: false,
                trustedRoots: databasePathScope
            )
            db = reopened.handle
            try execute(sql: "PRAGMA journal_mode=WAL;")
            try execute(sql: "PRAGMA foreign_keys=ON;")
            try SQLCipherDatabase.validateArchiveLifecycleLock(
                lifecycleLock,
                for: databaseURL,
                trustedRoots: databasePathScope
            )
        }
        isInitialized = true
        initializationSucceeded = true
    }

    private func reconcileInterruptedArchiveWipeIfNeeded(
        stableMarkerData: Data
    ) throws {
        try completeInterruptedArchiveWipe(stableMarkerData: stableMarkerData)
        throw DatabaseError.archiveAccessDisabledAfterWipe
    }

    private func completeInterruptedArchiveWipe(
        stableMarkerData: Data
    ) throws {
        guard let criticalOperation = archiveCriticalOperationCoordinator.begin(
            .archiveWipe
        ) else {
            throw DatabaseError.archiveAccessDisabledAfterWipe
        }
        context.interruptedWipeRecoveryAttempted = true
        do {
            try performPersistedDatabaseWipe(stableMarkerData: stableMarkerData)
        } catch {
            criticalOperation.finish()
            throw error
        }
        context.completedInterruptedWipe = true
        criticalOperation.finish(requiresUnconditionalTermination: true)
    }

    private func reconcilePendingPortableRestoreIfNeeded() throws {
        guard try SQLCipherDatabase.hasPendingPortableRestoreReceipt(
            for: databaseURL,
            trustedRoots: databasePathScope
        ) else { return }

        // A previous failed open can retain a shared lifecycle holder. Release
        // it before taking the exclusive recovery lock; no SQLite handle is
        // retained when initialization has not succeeded.
        guard db == nil, !isInitialized else {
            throw DatabaseError.archiveInUse
        }
        context.archiveLifecycleLock = nil
        context.archiveLifecycleLock = try SQLCipherDatabase.acquireArchiveLifecycleLock(
            for: databaseURL,
            mode: .exclusive,
            trustedRoots: databasePathScope
        )
        // Recovery needs exclusivity only while reconciling the durable
        // receipt. Release it on every success and failure exit so the normal
        // open path can acquire a shared lifetime lock and other processes are
        // never stranded behind a failed finalization check.
        defer { context.archiveLifecycleLock = nil }
        guard let lifecycleLock = context.archiveLifecycleLock,
              lifecycleLock.mode == .exclusive else {
            throw DatabaseError.archiveInUse
        }
        try SQLCipherDatabase.validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: databasePathScope
        )
        // The preflight observation is not recovery authority. A peer may have
        // completed and promoted that receipt while this process waited for
        // exclusivity, or a later transaction may now occupy the namespace.
        // Reload the sole current descriptor under the held lock before any
        // Keychain read or mutation. Absence means the peer completed safely.
        guard let keyDescriptor = try SQLCipherDatabase
            .pendingPortableRestoreKeyDescriptor(
                for: databaseURL,
                trustedRoots: databasePathScope
            ) else { return }

        let recoveryKey: Data
        do {
            recoveryKey = try portableRestoreKeyManager
                .resumePortableRestoreKey(keyDescriptor)
        } catch {
            throw DatabaseError.keyManagementFailed(error.localizedDescription)
        }
        try SQLCipherDatabase.installPendingPortableRestore(
            for: databaseURL,
            deviceKey: recoveryKey,
            lifecycleLock: lifecycleLock,
            trustedRoots: databasePathScope
        )
        do {
            try portableRestoreKeyManager.finalizePortableRestoreKey(keyDescriptor)
        } catch {
            throw DatabaseError.keyManagementFailed(error.localizedDescription)
        }
        try SQLCipherDatabase.finalizePendingPortableRestore(
            for: databaseURL,
            deviceKey: recoveryKey,
            lifecycleLock: lifecycleLock,
            trustedRoots: databasePathScope
        )
    }

    /// A staging receipt is a rollback journal, never commit authority. It may
    /// remove only its identity-bound disposable candidate and exact pending
    /// key; it must never resume/activate a key or install an archive. Formal
    /// receipt reconciliation above always gets the first opportunity to
    /// finish a transaction that crossed the commit boundary.
    private func reconcileStagedPortableRestoreIfNeeded() throws {
        guard try SQLCipherDatabase.hasPortableRestoreStagingArtifacts(
            for: databaseURL,
            trustedRoots: databasePathScope
        ) else { return }
        guard db == nil, !isInitialized else {
            throw DatabaseError.archiveInUse
        }
        context.archiveLifecycleLock = nil
        context.archiveLifecycleLock = try SQLCipherDatabase.acquireArchiveLifecycleLock(
            for: databaseURL,
            mode: .exclusive,
            trustedRoots: databasePathScope
        )
        defer { context.archiveLifecycleLock = nil }
        guard let lifecycleLock = context.archiveLifecycleLock,
              lifecycleLock.mode == .exclusive else {
            throw DatabaseError.archiveInUse
        }
        guard let keyDescriptor = try SQLCipherDatabase
            .rollbackUnavailablePortableRestoreStagingFiles(
                for: databaseURL,
                lifecycleLock: lifecycleLock,
                trustedRoots: databasePathScope
            ) else { return }
        do {
            try portableRestoreKeyManager.cancelStagedPortableRestoreKey(
                keyDescriptor
            )
        } catch {
            throw DatabaseError.keyManagementFailed(error.localizedDescription)
        }
        try SQLCipherDatabase.finalizeUnavailablePortableRestoreStagingRollback(
            for: databaseURL,
            transactionID: keyDescriptor.transactionID,
            lifecycleLock: lifecycleLock,
            trustedRoots: databasePathScope
        )
    }

    /// A healthy-archive replacement retains the prior archive through one
    /// complete open, schema migration, index/default repair, and identity
    /// validation of the restored database. Only then do we close SQLite,
    /// use (or acquire) the exclusive lifetime lock and remove the exact old
    /// inodes. A first-validation launch already owns exclusive and must be
    /// downgraded to the normal shared lifetime lock before returning.
    /// Unavailable recovery keeps its prior unreadable set for support.
    private func reconcileCompletedPortableRestoreCleanupAfterValidation(
        deviceKey: Data,
        lifecycleLock: ArchiveLifecycleLock
    ) throws {
        guard let connection = db else {
            throw DatabaseError.openFailed(
                "The restored archive closed before post-validation cleanup."
            )
        }
        let currentIdentity = try SQLCipherDatabase.archiveContentIdentity(
            on: connection
        )
        let cleanupIsPending = try SQLCipherDatabase.hasPendingCompletedPortableRestoreCleanup(
            for: databaseURL,
            currentInstallationID: currentIdentity.installationID,
            trustedRoots: databasePathScope
        )
        guard cleanupIsPending || lifecycleLock.mode == .exclusive else { return }

        try execute(sql: "PRAGMA wal_checkpoint(TRUNCATE);")
        try execute(sql: "PRAGMA journal_mode=DELETE;")
        let closeResult = sqlite3_close(connection)
        guard closeResult == SQLITE_OK else {
            throw DatabaseError.openFailed(
                "Could not close the validated restored archive before cleanup."
            )
        }
        db = nil

        func reopenValidatedArchive() throws {
            let replacementSharedLock = try SQLCipherDatabase.acquireArchiveLifecycleLock(
                for: databaseURL,
                mode: .shared,
                trustedRoots: databasePathScope
            )
            context.archiveLifecycleLock = replacementSharedLock
            do {
                let inspected = try SQLCipherDatabase.inspectPathState(
                    at: databaseURL,
                    trustedRoots: databasePathScope
                )
                guard inspected.format == .encryptedOrUnknown else {
                    throw DatabaseError.openFailed(
                        "The validated restored archive changed during cleanup."
                    )
                }
                let reopened = try SQLCipherDatabase.openEncryptedDatabase(
                    at: databaseURL,
                    key: deviceKey,
                    createIfMissing: false,
                    expectedPathState: inspected,
                    trustedRoots: databasePathScope
                )
                db = reopened.handle
                try execute(sql: "PRAGMA journal_mode=WAL;")
                try execute(sql: "PRAGMA foreign_keys=ON;")
                let reopenedIdentity = try SQLCipherDatabase.archiveContentIdentity(
                    on: reopened.handle
                )
                guard reopenedIdentity.installationID == currentIdentity.installationID else {
                    throw DatabaseError.openFailed(
                        "The restored archive identity changed while old recovery files were cleaned."
                    )
                }
                try SQLCipherDatabase.validateArchiveLifecycleLock(
                    replacementSharedLock,
                    for: databaseURL,
                    trustedRoots: databasePathScope
                )
            } catch {
                if let connection = db {
                    sqlite3_close(connection)
                    db = nil
                }
                context.archiveLifecycleLock = nil
                replacementSharedLock.release()
                throw error
            }
        }

        if lifecycleLock.mode == .exclusive {
            try SQLCipherDatabase.validateArchiveLifecycleLock(
                lifecycleLock,
                for: databaseURL,
                trustedRoots: databasePathScope
            )
            if cleanupIsPending {
                do {
                    try SQLCipherDatabase.finalizeCompletedPortableRestoreCleanup(
                        for: databaseURL,
                        deviceKey: deviceKey,
                        currentInstallationID: currentIdentity.installationID,
                        lifecycleLock: lifecycleLock,
                        trustedRoots: databasePathScope
                    )
                } catch {
                    // The candidate is already durably validated. Preserve
                    // every uncertain recovery inode and defer maintenance,
                    // but still downgrade so this launch remains usable.
                    AppLogger.log(
                        "Validated portable-restore cleanup paused safely: \(error.localizedDescription)",
                        category: "db"
                    )
                }
            }
            context.archiveLifecycleLock = nil
            lifecycleLock.release()
            try reopenValidatedArchive()
            return
        }

        context.archiveLifecycleLock = nil
        lifecycleLock.release()

        let exclusiveLock: ArchiveLifecycleLock
        do {
            exclusiveLock = try SQLCipherDatabase.acquireArchiveLifecycleLock(
                for: databaseURL,
                mode: .exclusive,
                trustedRoots: databasePathScope
            )
        } catch {
            // Cleanup is maintenance after a successful full database open.
            // Another healthy process may still hold a shared lifetime lock;
            // keep this launch usable and retry exact cleanup later.
            AppLogger.log(
                "Validated portable-restore cleanup was deferred: \(error.localizedDescription)",
                category: "db"
            )
            try reopenValidatedArchive()
            return
        }
        context.archiveLifecycleLock = exclusiveLock
        do {
            try SQLCipherDatabase.finalizeCompletedPortableRestoreCleanup(
                for: databaseURL,
                deviceKey: deviceKey,
                currentInstallationID: currentIdentity.installationID,
                lifecycleLock: exclusiveLock,
                trustedRoots: databasePathScope
            )
        } catch {
            // Identity checks fail closed before deleting an unowned file. The
            // canonical archive has already passed full initialization, so a
            // deferred or partial cleanup must not make the product unusable.
            AppLogger.log(
                "Validated portable-restore cleanup paused safely: \(error.localizedDescription)",
                category: "db"
            )
            context.archiveLifecycleLock = nil
            exclusiveLock.release()
            try reopenValidatedArchive()
            return
        }
        context.archiveLifecycleLock = nil
        exclusiveLock.release()
        try reopenValidatedArchive()
    }

    func createTablesIfNeeded() throws {
        let createActivities = """
        CREATE TABLE IF NOT EXISTS Activities (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            start_time INTEGER NOT NULL,
            end_time INTEGER NOT NULL,
            app_name TEXT NOT NULL,
            bundle_id TEXT,
            window_title TEXT,
            is_idle INTEGER NOT NULL DEFAULT 0,
            tag_id INTEGER,
            rule_tag_id INTEGER,
            user_tag_override_id INTEGER,
            effective_tag_id INTEGER
        );
        """

        let createMarkers = """
        CREATE TABLE IF NOT EXISTS Markers (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            timestamp INTEGER NOT NULL,
            text TEXT NOT NULL
        );
        """

        let createMarkerSpans = """
        CREATE TABLE IF NOT EXISTS MarkerSpans (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            start_time INTEGER NOT NULL,
            end_time INTEGER,
            text TEXT NOT NULL
        );
        """

        let createTags = """
        CREATE TABLE IF NOT EXISTS Tags (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL UNIQUE,
            color TEXT
        );
        """

        let createRules = """
        CREATE TABLE IF NOT EXISTS Rules (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            enabled INTEGER NOT NULL DEFAULT 1,
            match_bundle_id TEXT,
            match_app_name TEXT,
            match_window_title TEXT,
            match_mode TEXT NOT NULL DEFAULT 'contains',
            tag_id INTEGER,
            priority INTEGER NOT NULL DEFAULT 0
        );
        """

        let createAppMappings = """
        CREATE TABLE IF NOT EXISTS AppMappings (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            bundle_id TEXT NOT NULL UNIQUE,
            app_name TEXT NOT NULL,
            tag_id INTEGER,
            updated_at INTEGER NOT NULL,
            tagging_mode TEXT NOT NULL DEFAULT 'auto'
        );
        """

        try execute(sql: createActivities)
        try execute(sql: createMarkers)
        try execute(sql: createMarkerSpans)
        try execute(sql: createTags)
        try execute(sql: createRules)
        try execute(sql: createAppMappings)
        try createRuleIndexes()
        try createAppMappingIndexes()
    }

    func createActivityIndexes() throws {
        let indexStartTime = "CREATE INDEX IF NOT EXISTS idx_activities_start_time ON Activities(start_time);"
        let indexEndTime = "CREATE INDEX IF NOT EXISTS idx_activities_end_time ON Activities(end_time);"
        let indexStartEnd = "CREATE INDEX IF NOT EXISTS idx_activities_start_end ON Activities(start_time, end_time);"
        let indexAppName = "CREATE INDEX IF NOT EXISTS idx_activities_app_name ON Activities(app_name);"
        let indexTagId = "CREATE INDEX IF NOT EXISTS idx_activities_tag_id ON Activities(tag_id);"
        let indexIsIdle = "CREATE INDEX IF NOT EXISTS idx_activities_is_idle ON Activities(is_idle);"
        let indexIsIdleStart = "CREATE INDEX IF NOT EXISTS idx_activities_is_idle_start ON Activities(is_idle, start_time);"
        try execute(sql: indexStartTime)
        try execute(sql: indexEndTime)
        try execute(sql: indexStartEnd)
        try execute(sql: indexAppName)
        try execute(sql: indexTagId)
        try execute(sql: indexIsIdle)
        try execute(sql: indexIsIdleStart)
        if hasRuleTagColumn {
            let indexRuleTag = "CREATE INDEX IF NOT EXISTS idx_activities_rule_tag_id ON Activities(rule_tag_id);"
            try execute(sql: indexRuleTag)
        }
        if hasUserTagOverrideColumn {
            let indexUserTag = "CREATE INDEX IF NOT EXISTS idx_activities_user_tag_override_id ON Activities(user_tag_override_id);"
            try execute(sql: indexUserTag)
        }
        if hasEffectiveTagColumn {
            let indexEffectiveTag = "CREATE INDEX IF NOT EXISTS idx_activities_effective_tag_id ON Activities(effective_tag_id);"
            try execute(sql: indexEffectiveTag)
            let indexEffectiveTagStart = "CREATE INDEX IF NOT EXISTS idx_activities_effective_tag_id_start ON Activities(effective_tag_id, start_time);"
            try execute(sql: indexEffectiveTagStart)
        }
        if hasBundleIdColumn {
            let indexBundleId = "CREATE INDEX IF NOT EXISTS idx_activities_bundle_id ON Activities(bundle_id);"
            try execute(sql: indexBundleId)
            let indexBundleIdStart = "CREATE INDEX IF NOT EXISTS idx_activities_bundle_id_start ON Activities(bundle_id, start_time);"
            try execute(sql: indexBundleIdStart)
        }
    }

    func createRuleIndexes() throws {
        let indexTag = "CREATE INDEX IF NOT EXISTS idx_rules_tag_id ON Rules(tag_id);"
        let indexEnabled = "CREATE INDEX IF NOT EXISTS idx_rules_enabled ON Rules(enabled);"
        let indexPriority = "CREATE INDEX IF NOT EXISTS idx_rules_priority ON Rules(priority);"
        try execute(sql: indexTag)
        try execute(sql: indexEnabled)
        try execute(sql: indexPriority)
    }

    func createAppMappingIndexes() throws {
        let indexTag = "CREATE INDEX IF NOT EXISTS idx_app_mappings_tag_id ON AppMappings(tag_id);"
        try execute(sql: indexTag)
    }

    func createRawEventsTableIfNeeded() throws {
        let sql = """
        CREATE TABLE IF NOT EXISTS RawEvents (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            ts INTEGER NOT NULL,
            type TEXT NOT NULL,
            bundle_id TEXT,
            app_name TEXT,
            window_title TEXT,
            payload TEXT
        );
        """
        try execute(sql: sql)
    }

    func createRawEventIndexes() throws {
        let idxTs = "CREATE INDEX IF NOT EXISTS idx_rawevents_ts ON RawEvents(ts);"
        let idxType = "CREATE INDEX IF NOT EXISTS idx_rawevents_type ON RawEvents(type);"
        let idxTypeTs = "CREATE INDEX IF NOT EXISTS idx_rawevents_type_ts ON RawEvents(type, ts);"
        try execute(sql: idxTs)
        try execute(sql: idxType)
        try execute(sql: idxTypeTs)
    }

    func createMarkerIndexes() throws {
        let idxTimestamp = "CREATE INDEX IF NOT EXISTS idx_markers_timestamp ON Markers(timestamp);"
        try execute(sql: idxTimestamp)
    }

    func createMarkerSpanIndexes() throws {
        let idxStart = "CREATE INDEX IF NOT EXISTS idx_marker_spans_start_time ON MarkerSpans(start_time);"
        let idxEnd = "CREATE INDEX IF NOT EXISTS idx_marker_spans_end_time ON MarkerSpans(end_time);"
        let idxText = "CREATE INDEX IF NOT EXISTS idx_marker_spans_text ON MarkerSpans(text);"
        try execute(sql: idxStart)
        try execute(sql: idxEnd)
        try execute(sql: idxText)
    }

    struct SchemaMigration {
        let id: String
        let apply: () throws -> Void
    }

    func runMigrationsIfNeeded() throws {
        try ensureSchemaMigrationsTable()
        let applied = try fetchAppliedMigrationIds()
        let migrations: [SchemaMigration] = [
            SchemaMigration(id: "2026_01_add_bundle_id") { [self] in
                try migrateAddBundleIdColumnIfNeeded()
            },
            SchemaMigration(id: "2026_02_raw_events") { [self] in
                try createRawEventsTableIfNeeded()
                try createRawEventIndexes()
            },
            SchemaMigration(id: "2026_03_effective_tag_columns") { [self] in
                try migrateAddEffectiveTagColumnsIfNeeded()
            },
            SchemaMigration(id: "2026_04_rules_match_bundle_id") { [self] in
                try migrateAddRulesBundleIdColumnIfNeeded()
            },
            SchemaMigration(id: "2026_05_app_mappings_tagging_mode") { [self] in
                try migrateAddAppMappingsTaggingModeIfNeeded()
            },
            SchemaMigration(id: "2026_06_review_domain") { [self] in
                try createReviewDomainTablesIfNeeded()
            },
            SchemaMigration(id: "2026_07_review_revision_leaf") { [self] in
                try createReviewRevisionIndexesIfNeeded()
            },
            SchemaMigration(id: "2026_08_export_history") { [self] in
                try createExportHistoryTableIfNeeded()
            },
            SchemaMigration(id: "2026_09_review_snapshot_tag_name") { [self] in
                try migrateReviewSnapshotTagNameIfNeeded()
            },
            SchemaMigration(id: "2026_10_activity_split_aliases") { [self] in
                try createActivitySplitAliasesTableIfNeeded()
            },
            SchemaMigration(id: "2026_11_work_block_structural_edits") { [self] in
                try createWorkBlockStructuralEditsTableIfNeeded()
            },
            // Keep 13 before 12 even though the identifiers are not numerically sorted:
            // archive-content identity enumerates every user table, including
            // ReviewSnapshotNotes. Archives that already recorded 12 are repaired again by
            // migration 13 and by the final startup invariant below.
            SchemaMigration(id: "2026_13_review_snapshot_notes") { [self] in
                try migrateReviewSnapshotNotesIfNeeded()
            },
            SchemaMigration(id: "2026_12_archive_content_identity") { [self] in
                try ensureArchiveContentIdentityTracking()
            }
        ]

        for migration in migrations where !applied.contains(migration.id) {
            do {
                try migration.apply()
                try recordMigration(id: migration.id)
                AppLogger.log("Migration applied: \(migration.id)", category: "db")
            } catch {
                AppLogger.log("Migration failed: \(migration.id) - \(error.localizedDescription)", category: "db")
                throw error
            }
        }
    }

    func ensureSchemaMigrationsTable() throws {
        let sql = """
        CREATE TABLE IF NOT EXISTS SchemaMigrations (
            name TEXT PRIMARY KEY,
            applied_at INTEGER NOT NULL
        );
        """
        try execute(sql: sql)
    }

    /// Maintains an opaque singleton identity for backup-freshness receipts.
    /// Triggers cover every persisted user-data table, including derived
    /// history that a portable archive promises to preserve. Internal schema
    /// bookkeeping and portable-transfer metadata are intentionally excluded.
    func ensureArchiveContentIdentityTracking() throws {
        guard db != nil else {
            throw DatabaseError.openFailed(
                "The encrypted archive handle was unavailable for content identity setup."
            )
        }

        // A healthy archive needs no writer reservation just to prove that its
        // backup-freshness plumbing is present. This matters when another
        // Chronicle process is already committing capture data in WAL mode.
        if try archiveContentIdentityTrackingIsComplete() {
            return
        }

        try execute(sql: "BEGIN IMMEDIATE TRANSACTION;")
        do {
            // A peer may have repaired the schema while this connection waited
            // for the writer reservation. Recheck under the transaction before
            // performing any DDL.
            if try archiveContentIdentityTrackingIsComplete() {
                try execute(sql: "COMMIT;")
                return
            }

            try execute(sql: """
            CREATE TABLE IF NOT EXISTS \(SQLCipherDatabase.archiveContentIdentityTable) (
                singleton INTEGER NOT NULL PRIMARY KEY CHECK (singleton = 1),
                installation_id TEXT NOT NULL CHECK (
                    typeof(installation_id) = 'text'
                    AND length(installation_id) = 32
                    AND installation_id NOT GLOB '*[^0-9a-f]*'
                ),
                revision_token TEXT NOT NULL CHECK (
                    typeof(revision_token) = 'text'
                    AND length(revision_token) = 32
                    AND revision_token NOT GLOB '*[^0-9a-f]*'
                )
            );
            INSERT OR IGNORE INTO \(SQLCipherDatabase.archiveContentIdentityTable) (
                singleton, installation_id, revision_token
            ) VALUES (
                1, lower(hex(randomblob(16))), lower(hex(randomblob(16)))
            );
            """)

            // Repair only bindings this build is missing. A newer Chronicle may
            // have added triggers for tables this build does not know about, or
            // evolved the body of an otherwise valid known binding; an older
            // concurrent process must not erase either one.
            let existingBindings = try archiveContentRevisionTriggerBindings()
            for table in SQLCipherDatabase.archiveContentTrackedTables {
                for mutation in archiveContentRevisionMutations {
                    let binding = ArchiveContentRevisionTriggerBinding(
                        name: "ChronicleArchiveRevision_\(table)_\(mutation.suffix)",
                        table: table
                    )
                    guard !existingBindings.contains(binding) else { continue }
                    // Trigger names are schema-global. Removing the expected
                    // name first repairs a trigger that was rebound to the
                    // wrong table before recreating its exact binding.
                    try execute(
                        sql: "DROP TRIGGER IF EXISTS \(quotedSQLiteIdentifier(binding.name));"
                    )
                    try execute(sql: """
                    CREATE TRIGGER IF NOT EXISTS \(binding.name)
                    AFTER \(mutation.sql) ON \(table)
                    BEGIN
                        UPDATE \(SQLCipherDatabase.archiveContentIdentityTable)
                        SET revision_token = lower(hex(randomblob(16)))
                        WHERE singleton = 1;
                        SELECT CASE WHEN changes() != 1 THEN
                            RAISE(ABORT, 'Chronicle archive content identity is unavailable')
                        END;
                    END;
                    """)
                }
            }
            guard try archiveContentIdentityTrackingIsComplete() else {
                throw DatabaseError.openFailed(
                    "The archive content identity trigger schema could not be repaired."
                )
            }
            try execute(sql: "COMMIT;")
        } catch {
            try? execute(sql: "ROLLBACK;")
            throw error
        }
    }

    private var archiveContentRevisionMutations: [ArchiveContentRevisionMutation] {
        [
            ArchiveContentRevisionMutation(suffix: "insert", sql: "INSERT"),
            ArchiveContentRevisionMutation(suffix: "update", sql: "UPDATE"),
            ArchiveContentRevisionMutation(suffix: "delete", sql: "DELETE"),
        ]
    }

    private func archiveContentIdentityTrackingIsComplete() throws -> Bool {
        guard let db else {
            throw DatabaseError.openFailed(
                "The encrypted archive handle was unavailable for content identity validation."
            )
        }
        guard try tableExists(SQLCipherDatabase.archiveContentIdentityTable),
              (try? SQLCipherDatabase.archiveContentIdentity(on: db)) != nil else {
            return false
        }
        let expectedBindings = expectedArchiveContentRevisionTriggerBindings()
        let actualBindings = try archiveContentRevisionTriggerBindings()
        return expectedBindings.isSubset(of: actualBindings)
    }

    private func expectedArchiveContentRevisionTriggerBindings()
        -> Set<ArchiveContentRevisionTriggerBinding> {
        Set(SQLCipherDatabase.archiveContentTrackedTables.flatMap { table in
            archiveContentRevisionMutations.map { mutation in
                ArchiveContentRevisionTriggerBinding(
                    name: "ChronicleArchiveRevision_\(table)_\(mutation.suffix)",
                    table: table
                )
            }
        })
    }

    private func archiveContentRevisionTriggerBindings() throws
        -> Set<ArchiveContentRevisionTriggerBinding> {
        let sql = """
        SELECT name, tbl_name
        FROM sqlite_master
        WHERE type = 'trigger'
          AND name GLOB 'ChronicleArchiveRevision_*';
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "prepare", sql: sql, message: message)
            throw DatabaseError.prepareFailed(message, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        var bindings = Set<ArchiveContentRevisionTriggerBinding>()
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE {
                return bindings
            }
            guard result == SQLITE_ROW,
                  sqlite3_column_type(statement, 0) == SQLITE_TEXT,
                  sqlite3_column_type(statement, 1) == SQLITE_TEXT,
                  let nameBytes = sqlite3_column_text(statement, 0),
                  let tableBytes = sqlite3_column_text(statement, 1) else {
                let message = sqliteErrorMessage(db)
                logSQLiteError(operation: "step", sql: sql, message: message)
                throw DatabaseError.stepFailed(message, sql: sql)
            }
            bindings.insert(ArchiveContentRevisionTriggerBinding(
                name: String(cString: nameBytes),
                table: String(cString: tableBytes)
            ))
        }
    }

    private func quotedSQLiteIdentifier(_ identifier: String) -> String {
        "\"\(identifier.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    func createReviewDomainTablesIfNeeded() throws {
        try execute(sql: "BEGIN IMMEDIATE TRANSACTION;")
        do {
            try execute(sql: """
            CREATE TABLE IF NOT EXISTS ReviewSnapshots (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                range_start INTEGER NOT NULL,
                range_end INTEGER NOT NULL,
                completed_at INTEGER NOT NULL,
                overall_note TEXT,
                checkpoint_after INTEGER NOT NULL,
                revision_of_id INTEGER,
                evidence_deleted_at INTEGER,
                notes_capture_version INTEGER,
                CHECK (range_end > range_start),
                CHECK (checkpoint_after >= range_end),
                CHECK (notes_capture_version IS NULL OR notes_capture_version = 1),
                FOREIGN KEY (revision_of_id) REFERENCES ReviewSnapshots(id) ON DELETE SET NULL
            );
            """)

            try execute(sql: """
            CREATE TABLE IF NOT EXISTS WorkBlocks (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                start_time INTEGER NOT NULL,
                end_time INTEGER NOT NULL,
                source TEXT NOT NULL,
                algorithm_version TEXT NOT NULL,
                inferred_title TEXT NOT NULL,
                inferred_tag_id INTEGER,
                primary_app_name TEXT,
                reviewed_snapshot_id INTEGER,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                CHECK (end_time > start_time),
                CHECK (source IN ('inferred', 'manual')),
                FOREIGN KEY (inferred_tag_id) REFERENCES Tags(id) ON DELETE SET NULL,
                FOREIGN KEY (reviewed_snapshot_id) REFERENCES ReviewSnapshots(id) ON DELETE RESTRICT
            );
            """)

            try execute(sql: """
            CREATE TABLE IF NOT EXISTS WorkBlockOverrides (
                work_block_id INTEGER PRIMARY KEY,
                user_title TEXT,
                user_start_time INTEGER,
                user_end_time INTEGER,
                tag_override_mode TEXT NOT NULL DEFAULT 'inherit',
                user_tag_id INTEGER,
                updated_at INTEGER NOT NULL,
                CHECK (
                    (user_start_time IS NULL AND user_end_time IS NULL)
                    OR (user_start_time IS NOT NULL AND user_end_time IS NOT NULL AND user_end_time > user_start_time)
                ),
                CHECK (tag_override_mode IN ('inherit', 'set', 'cleared')),
                CHECK (
                    (tag_override_mode = 'set' AND user_tag_id IS NOT NULL)
                    OR (tag_override_mode IN ('inherit', 'cleared') AND user_tag_id IS NULL)
                ),
                FOREIGN KEY (work_block_id) REFERENCES WorkBlocks(id) ON DELETE CASCADE,
                FOREIGN KEY (user_tag_id) REFERENCES Tags(id) ON DELETE RESTRICT
            );
            """)

            try createWorkBlockStructuralEditsTableIfNeeded()

            try execute(sql: """
            CREATE TABLE IF NOT EXISTS WorkBlockEvidence (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                work_block_id INTEGER NOT NULL,
                activity_id INTEGER,
                contribution_start INTEGER NOT NULL,
                contribution_end INTEGER NOT NULL,
                ordinal INTEGER NOT NULL,
                CHECK (contribution_end > contribution_start),
                UNIQUE (work_block_id, ordinal),
                FOREIGN KEY (work_block_id) REFERENCES WorkBlocks(id) ON DELETE CASCADE,
                FOREIGN KEY (activity_id) REFERENCES Activities(id) ON DELETE SET NULL
            );
            """)

            try execute(sql: """
            CREATE TABLE IF NOT EXISTS ReviewSnapshotBlocks (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                snapshot_id INTEGER NOT NULL,
                ordinal INTEGER NOT NULL,
                source_work_block_id INTEGER,
                start_time INTEGER NOT NULL,
                end_time INTEGER NOT NULL,
                title TEXT NOT NULL,
                tag_id INTEGER,
                tag_name TEXT,
                source TEXT NOT NULL,
                algorithm_version TEXT NOT NULL,
                evidence_summary_json TEXT NOT NULL DEFAULT '[]',
                CHECK (end_time > start_time),
                CHECK (source IN ('inferred', 'manual')),
                UNIQUE (snapshot_id, ordinal),
                FOREIGN KEY (snapshot_id) REFERENCES ReviewSnapshots(id) ON DELETE CASCADE,
                FOREIGN KEY (source_work_block_id) REFERENCES WorkBlocks(id) ON DELETE SET NULL,
                FOREIGN KEY (tag_id) REFERENCES Tags(id) ON DELETE SET NULL
            );
            """)

            try createReviewSnapshotNotesTableIfNeeded()

            try execute(sql: "CREATE INDEX IF NOT EXISTS idx_work_blocks_range ON WorkBlocks(start_time, end_time);")
            try execute(sql: "CREATE INDEX IF NOT EXISTS idx_work_blocks_review_range ON WorkBlocks(reviewed_snapshot_id, start_time, end_time);")
            try execute(sql: "CREATE INDEX IF NOT EXISTS idx_work_blocks_source ON WorkBlocks(source);")
            try execute(sql: "CREATE INDEX IF NOT EXISTS idx_work_block_overrides_updated_at ON WorkBlockOverrides(updated_at);")
            try execute(sql: "CREATE INDEX IF NOT EXISTS idx_work_block_evidence_activity_id ON WorkBlockEvidence(activity_id);")
            try execute(sql: "CREATE INDEX IF NOT EXISTS idx_work_block_evidence_block_ordinal ON WorkBlockEvidence(work_block_id, ordinal);")
            try execute(sql: "CREATE INDEX IF NOT EXISTS idx_review_snapshots_checkpoint ON ReviewSnapshots(checkpoint_after DESC);")
            try execute(sql: "CREATE INDEX IF NOT EXISTS idx_review_snapshots_range ON ReviewSnapshots(range_start, range_end);")
            try createReviewRevisionIndexesIfNeeded()
            try execute(sql: "CREATE INDEX IF NOT EXISTS idx_review_snapshot_blocks_snapshot_ordinal ON ReviewSnapshotBlocks(snapshot_id, ordinal);")

            try execute(sql: "COMMIT;")
        } catch {
            try? execute(sql: "ROLLBACK;")
            throw error
        }
    }

    /// A row in this table records user-authored block structure independently
    /// from optional title, boundary, and tag overrides. Projection must never
    /// erase or recombine a block carrying this marker.
    func createWorkBlockStructuralEditsTableIfNeeded() throws {
        try execute(sql: """
        CREATE TABLE IF NOT EXISTS WorkBlockStructuralEdits (
            work_block_id INTEGER PRIMARY KEY,
            updated_at INTEGER NOT NULL,
            FOREIGN KEY (work_block_id) REFERENCES WorkBlocks(id) ON DELETE CASCADE
        );
        """)
    }

    func createReviewRevisionIndexesIfNeeded() throws {
        try execute(sql: """
        CREATE UNIQUE INDEX IF NOT EXISTS idx_review_snapshots_revision_parent
        ON ReviewSnapshots(revision_of_id)
        WHERE revision_of_id IS NOT NULL;
        """)
    }

    /// Immutable copies of point and interval notes captured by a completed
    /// review. No foreign key targets the live marker tables: deleting a note
    /// from the Notes library must never rewrite confirmed history.
    func createReviewSnapshotNotesTableIfNeeded() throws {
        try execute(sql: """
        CREATE TABLE IF NOT EXISTS ReviewSnapshotNotes (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            snapshot_id INTEGER NOT NULL,
            ordinal INTEGER NOT NULL,
            kind TEXT NOT NULL,
            source_id INTEGER NOT NULL,
            source_start_time INTEGER NOT NULL,
            source_end_time INTEGER,
            start_time INTEGER NOT NULL,
            end_time INTEGER,
            text TEXT NOT NULL,
            CHECK (ordinal >= 0),
            CHECK (source_id > 0),
            CHECK (kind IN ('point', 'interval')),
            CHECK (
                (kind = 'point'
                 AND source_start_time = start_time
                 AND source_end_time IS NULL
                 AND end_time IS NULL)
                OR
                (kind = 'interval'
                 AND (source_end_time IS NULL OR source_end_time > source_start_time)
                 AND start_time >= source_start_time
                 AND end_time IS NOT NULL
                 AND end_time > start_time
                 AND (source_end_time IS NULL OR end_time <= source_end_time))
            ),
            UNIQUE (snapshot_id, ordinal),
            UNIQUE (snapshot_id, kind, source_id),
            FOREIGN KEY (snapshot_id) REFERENCES ReviewSnapshots(id) ON DELETE CASCADE
        );
        """)
        try execute(sql: "CREATE INDEX IF NOT EXISTS idx_review_snapshot_notes_snapshot_ordinal ON ReviewSnapshotNotes(snapshot_id, ordinal);")
        try execute(sql: "CREATE INDEX IF NOT EXISTS idx_review_snapshot_notes_range ON ReviewSnapshotNotes(start_time, end_time);")
    }

    func createExportHistoryTableIfNeeded() throws {
        try execute(sql: "BEGIN IMMEDIATE TRANSACTION;")
        do {
            try execute(sql: """
            CREATE TABLE IF NOT EXISTS ExportRecords (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                snapshot_id INTEGER,
                format TEXT NOT NULL,
                destination_path TEXT NOT NULL,
                file_count INTEGER NOT NULL,
                exported_at INTEGER NOT NULL,
                status TEXT NOT NULL,
                error_message TEXT,
                CHECK (file_count >= 0),
                CHECK (status IN ('succeeded', 'failed')),
                FOREIGN KEY (snapshot_id) REFERENCES ReviewSnapshots(id) ON DELETE SET NULL
            );
            """)
            try execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_export_records_exported_at
            ON ExportRecords(exported_at DESC, id DESC);
            """)
            try execute(sql: "COMMIT;")
        } catch {
            try? execute(sql: "ROLLBACK;")
            throw error
        }
    }

    /// Keeps a durable edge for every evidence-preserving Activity split.
    ///
    /// The ids intentionally are not foreign keys. A frozen review snapshot can
    /// retain the id of an Activity row after that row is deleted, and resolving
    /// it must still be able to walk through the historical edge to a surviving
    /// descendant segment.
    func createActivitySplitAliasesTableIfNeeded() throws {
        try execute(sql: "BEGIN IMMEDIATE TRANSACTION;")
        do {
            try execute(sql: """
            CREATE TABLE IF NOT EXISTS ActivitySplitAliases (
                source_activity_id INTEGER NOT NULL,
                child_activity_id INTEGER NOT NULL PRIMARY KEY,
                split_at INTEGER NOT NULL,
                created_at INTEGER NOT NULL,
                CHECK (source_activity_id != child_activity_id)
            );
            """)
            try execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_activity_split_aliases_source
            ON ActivitySplitAliases(source_activity_id, split_at, child_activity_id);
            """)
            try execute(sql: "COMMIT;")
        } catch {
            try? execute(sql: "ROLLBACK;")
            throw error
        }
    }

    func fetchAppliedMigrationIds() throws -> Set<String> {
        let column = try schemaMigrationsColumnName()
        let sql = "SELECT \(column) FROM SchemaMigrations;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "prepare", sql: sql, message: message)
            throw DatabaseError.prepareFailed(message, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        var ids = Set<String>()
        while true {
            let stepResult = sqlite3_step(statement)
            if stepResult == SQLITE_ROW {
                if let idText = sqlite3_column_text(statement, 0) {
                    ids.insert(String(cString: idText))
                }
            } else if stepResult == SQLITE_DONE {
                break
            } else {
                let message = sqliteErrorMessage(db)
                logSQLiteError(operation: "step", sql: sql, message: message)
                throw DatabaseError.stepFailed(message, sql: sql)
            }
        }
        return ids
    }

    func recordMigration(id: String) throws {
        let column = try schemaMigrationsColumnName()
        let sql = "INSERT OR REPLACE INTO SchemaMigrations (\(column), applied_at) VALUES (?, ?);"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "prepare", sql: sql, message: message)
            throw DatabaseError.prepareFailed(message, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        let nowEpoch = Int64(Date().timeIntervalSince1970)
        try bindText(statement, index: 1, value: id, sql: sql, detail: "id")
        try bind(sql: sql, result: sqlite3_bind_int64(statement, 2, nowEpoch), detail: "applied_at")

        let stepResult = sqlite3_step(statement)
        guard stepResult == SQLITE_DONE else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "step", sql: sql, message: message)
            throw DatabaseError.stepFailed(message, sql: sql)
        }
    }

    func schemaMigrationsColumnName() throws -> String {
        let sql = "PRAGMA table_info(SchemaMigrations);"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "prepare", sql: sql, message: message)
            throw DatabaseError.prepareFailed(message, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        var hasName = false
        var hasId = false
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let nameC = sqlite3_column_text(statement, 1) else { continue }
            let name = String(cString: nameC)
            if name == "name" { hasName = true }
            if name == "id" { hasId = true }
        }
        if hasName { return "name" }
        if hasId { return "id" }
        return "name"
    }

    func needsWindowTitleMigration() throws -> Bool {
        let sql = "PRAGMA table_info(Activities);"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "prepare", sql: sql, message: message)
            throw DatabaseError.prepareFailed(message, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        while sqlite3_step(statement) == SQLITE_ROW {
            guard let nameC = sqlite3_column_text(statement, 1) else { continue }
            let name = String(cString: nameC)
            if name == "window_title" {
                let notNull = sqlite3_column_int(statement, 3)
                if notNull != 0 {
                    AppLogger.log("Migration needed: Activities.window_title is NOT NULL", category: "db")
                    return true
                }
                return false
            }
        }

        return false
    }

    func activitiesColumnExists(_ name: String) throws -> Bool {
        let sql = "PRAGMA table_info(Activities);"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "prepare", sql: sql, message: message)
            throw DatabaseError.prepareFailed(message, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        while sqlite3_step(statement) == SQLITE_ROW {
            guard let nameC = sqlite3_column_text(statement, 1) else { continue }
            let columnName = String(cString: nameC)
            if columnName == name {
                return true
            }
        }
        return false
    }

    func rulesColumnExists(_ name: String) throws -> Bool {
        let sql = "PRAGMA table_info(Rules);"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "prepare", sql: sql, message: message)
            throw DatabaseError.prepareFailed(message, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        while sqlite3_step(statement) == SQLITE_ROW {
            guard let nameC = sqlite3_column_text(statement, 1) else { continue }
            let columnName = String(cString: nameC)
            if columnName == name {
                return true
            }
        }

        return false
    }

    func appMappingsColumnExists(_ name: String) throws -> Bool {
        let sql = "PRAGMA table_info(AppMappings);"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "prepare", sql: sql, message: message)
            throw DatabaseError.prepareFailed(message, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        while sqlite3_step(statement) == SQLITE_ROW {
            guard let nameC = sqlite3_column_text(statement, 1) else { continue }
            let columnName = String(cString: nameC)
            if columnName == name {
                return true
            }
        }
        return false
    }

    func reviewSnapshotBlocksColumnExists(_ name: String) throws -> Bool {
        let sql = "PRAGMA table_info(ReviewSnapshotBlocks);"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "prepare", sql: sql, message: message)
            throw DatabaseError.prepareFailed(message, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        while sqlite3_step(statement) == SQLITE_ROW {
            guard let nameC = sqlite3_column_text(statement, 1) else { continue }
            if String(cString: nameC) == name {
                return true
            }
        }
        return false
    }

    func reviewSnapshotsColumnExists(_ name: String) throws -> Bool {
        let sql = "PRAGMA table_info(ReviewSnapshots);"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "prepare", sql: sql, message: message)
            throw DatabaseError.prepareFailed(message, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        while sqlite3_step(statement) == SQLITE_ROW {
            guard let nameC = sqlite3_column_text(statement, 1) else { continue }
            if String(cString: nameC) == name {
                return true
            }
        }
        return false
    }

    func migrateAddBundleIdColumnIfNeeded() throws {
        if try activitiesColumnExists("bundle_id") {
            hasBundleIdColumn = true
            return
        }
        AppLogger.log("Migration: adding Activities.bundle_id", category: "db")
        try execute(sql: "ALTER TABLE Activities ADD COLUMN bundle_id TEXT;")
        hasBundleIdColumn = true
    }

    func migrateAddEffectiveTagColumnsIfNeeded() throws {
        var didAlter = false
        if !(try activitiesColumnExists("rule_tag_id")) {
            AppLogger.log("Migration: adding Activities.rule_tag_id", category: "db")
            try execute(sql: "ALTER TABLE Activities ADD COLUMN rule_tag_id INTEGER;")
            didAlter = true
        }
        if !(try activitiesColumnExists("user_tag_override_id")) {
            AppLogger.log("Migration: adding Activities.user_tag_override_id", category: "db")
            try execute(sql: "ALTER TABLE Activities ADD COLUMN user_tag_override_id INTEGER;")
            didAlter = true
        }
        if !(try activitiesColumnExists("effective_tag_id")) {
            AppLogger.log("Migration: adding Activities.effective_tag_id", category: "db")
            try execute(sql: "ALTER TABLE Activities ADD COLUMN effective_tag_id INTEGER;")
            didAlter = true
        }
        if didAlter {
            try execute(sql: "UPDATE Activities SET rule_tag_id = tag_id, effective_tag_id = tag_id WHERE tag_id IS NOT NULL AND rule_tag_id IS NULL;")
        }
        if didAlter {
            hasRuleTagColumn = true
            hasUserTagOverrideColumn = true
            hasEffectiveTagColumn = true
        } else {
            hasRuleTagColumn = (try? activitiesColumnExists("rule_tag_id")) ?? false
            hasUserTagOverrideColumn = (try? activitiesColumnExists("user_tag_override_id")) ?? false
            hasEffectiveTagColumn = (try? activitiesColumnExists("effective_tag_id")) ?? false
        }
    }

    func migrateAddRulesBundleIdColumnIfNeeded() throws {
        if try rulesColumnExists("match_bundle_id") {
            hasRulesBundleIdColumn = true
            return
        }
        AppLogger.log("Migration: adding Rules.match_bundle_id", category: "db")
        try execute(sql: "ALTER TABLE Rules ADD COLUMN match_bundle_id TEXT;")
        hasRulesBundleIdColumn = true
    }

    func migrateAddAppMappingsTaggingModeIfNeeded() throws {
        if try appMappingsColumnExists("tagging_mode") {
            hasAppMappingsTaggingModeColumn = true
            return
        }
        AppLogger.log("Migration: adding AppMappings.tagging_mode", category: "db")
        try execute(sql: "ALTER TABLE AppMappings ADD COLUMN tagging_mode TEXT NOT NULL DEFAULT 'auto';")
        hasAppMappingsTaggingModeColumn = true
    }

    /// Adds the denormalized label that makes a reviewed block semantically
    /// immutable. Existing rows get the best available label from the current
    /// tag table; future rows always write the label at snapshot time.
    func migrateReviewSnapshotTagNameIfNeeded() throws {
        try execute(sql: "BEGIN IMMEDIATE TRANSACTION;")
        do {
            if !(try reviewSnapshotBlocksColumnExists("tag_name")) {
                AppLogger.log(
                    "Migration: adding ReviewSnapshotBlocks.tag_name",
                    category: "db"
                )
                try execute(sql: "ALTER TABLE ReviewSnapshotBlocks ADD COLUMN tag_name TEXT;")
            }
            try execute(sql: """
            UPDATE ReviewSnapshotBlocks
            SET tag_name = (
                SELECT Tags.name
                FROM Tags
                WHERE Tags.id = ReviewSnapshotBlocks.tag_id
            )
            WHERE tag_name IS NULL AND tag_id IS NOT NULL;
            """)
            try execute(sql: "COMMIT;")
        } catch {
            try? execute(sql: "ROLLBACK;")
            throw error
        }
    }

    /// Existing snapshots remain explicitly legacy (`notes_capture_version`
    /// is NULL) because live notes cannot be reconstructed honestly after the
    /// fact. New reviews write version 1 and freeze even an empty note set.
    func migrateReviewSnapshotNotesIfNeeded() throws {
        if !(try reviewSnapshotsColumnExists("notes_capture_version")) {
            AppLogger.log(
                "Migration: adding ReviewSnapshots.notes_capture_version",
                category: "db"
            )
            try execute(sql: "ALTER TABLE ReviewSnapshots ADD COLUMN notes_capture_version INTEGER CHECK (notes_capture_version IS NULL OR notes_capture_version = 1);")
        }
        try createReviewSnapshotNotesTableIfNeeded()
        // The content-identity migration predates this table on upgraded
        // archives. Repair the three revision triggers before opening the
        // archive to normal writes.
        try ensureArchiveContentIdentityTracking()
    }

    func ensureDefaultTagsIfNeeded() throws {
        let sql = "SELECT COUNT(*) FROM Tags;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "prepare", sql: sql, message: message)
            throw DatabaseError.prepareFailed(message, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        let stepResult = sqlite3_step(statement)
        guard stepResult == SQLITE_ROW else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "step", sql: sql, message: message)
            throw DatabaseError.stepFailed(message, sql: sql)
        }
        let count = sqlite3_column_int(statement, 0)
        if count > 0 {
            return
        }

        AppLogger.log("Inserting default tags", category: "db")
        for tag in Self.defaultTags {
            _ = try insertTagInternal(name: tag.name, color: tag.color)
        }
    }

    func ensureDefaultAppMappingsIfNeeded() throws {
        let nowEpoch = Int64(Date().timeIntervalSince1970)
        for (bundleId, details) in Self.defaultAppMappings {
            if try fetchAppMappingInternal(bundleId: bundleId) != nil {
                continue
            }
            let tagId = try fetchTagIdByName(details.tagName)
            _ = try insertAppMappingInternal(
                bundleId: bundleId,
                appName: details.name,
                tagId: tagId,
                taggingMode: .auto,
                updatedAt: nowEpoch
            )
        }
    }

    func migrateActivitiesWindowTitleNullable() throws {
        AppLogger.log("Migrating Activities.window_title to NULLABLE", category: "db")
        try execute(sql: "BEGIN IMMEDIATE TRANSACTION;")
        do {
            let hasBundleId = try activitiesColumnExists("bundle_id")
            let ruleTagExpression = try activitiesColumnExists("rule_tag_id") ? "rule_tag_id" : "tag_id"
            let userTagExpression = try activitiesColumnExists("user_tag_override_id") ? "user_tag_override_id" : "NULL"
            let effectiveTagExpression = try activitiesColumnExists("effective_tag_id") ? "effective_tag_id" : "tag_id"
            let createActivities = """
            CREATE TABLE Activities_new (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                start_time INTEGER NOT NULL,
                end_time INTEGER NOT NULL,
                app_name TEXT NOT NULL,
                bundle_id TEXT,
                window_title TEXT,
                is_idle INTEGER NOT NULL DEFAULT 0,
                tag_id INTEGER,
                rule_tag_id INTEGER,
                user_tag_override_id INTEGER,
                effective_tag_id INTEGER
            );
            """
            let copyActivities: String
            if hasBundleId {
                copyActivities = """
                INSERT INTO Activities_new (id, start_time, end_time, app_name, bundle_id, window_title, is_idle, tag_id, rule_tag_id, user_tag_override_id, effective_tag_id)
                SELECT id,
                       start_time,
                       COALESCE(end_time, start_time),
                       app_name,
                       bundle_id,
                       window_title,
                       COALESCE(is_idle, 0),
                       tag_id,
                       \(ruleTagExpression),
                       \(userTagExpression),
                       \(effectiveTagExpression)
                FROM Activities;
                """
            } else {
                copyActivities = """
                INSERT INTO Activities_new (id, start_time, end_time, app_name, bundle_id, window_title, is_idle, tag_id, rule_tag_id, user_tag_override_id, effective_tag_id)
                SELECT id,
                       start_time,
                       COALESCE(end_time, start_time),
                       app_name,
                       NULL,
                       window_title,
                       COALESCE(is_idle, 0),
                       tag_id,
                       \(ruleTagExpression),
                       \(userTagExpression),
                       \(effectiveTagExpression)
                FROM Activities;
                """
            }
            try execute(sql: createActivities)
            try execute(sql: copyActivities)
            try execute(sql: "DROP TABLE Activities;")
            try execute(sql: "ALTER TABLE Activities_new RENAME TO Activities;")
            try createActivityIndexes()
            try execute(sql: "COMMIT;")
            AppLogger.log("Migration completed successfully", category: "db")
        } catch {
            try? execute(sql: "ROLLBACK;")
            AppLogger.log("Migration failed: \(error.localizedDescription)", category: "db")
            throw error
        }
    }

    func cleanupStaleMigrationTableIfNeeded() throws {
        let hasActivities = try tableExists("Activities")
        let hasActivitiesNew = try tableExists("Activities_new")
        if hasActivities && hasActivitiesNew {
            AppLogger.log("Stale Activities_new detected; dropping before migration", category: "db")
            try execute(sql: "DROP TABLE Activities_new;")
        }
    }

    func tableExists(_ name: String) throws -> Bool {
        let sql = "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = sqliteErrorMessage(db)
            logSQLiteError(operation: "prepare", sql: sql, message: message)
            throw DatabaseError.prepareFailed(message, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        try bindText(statement, index: 1, value: name, sql: sql, detail: "name")

        let stepResult = sqlite3_step(statement)
        if stepResult == SQLITE_ROW {
            return true
        }
        if stepResult == SQLITE_DONE {
            return false
        }

        let message = sqliteErrorMessage(db)
        logSQLiteError(operation: "step", sql: sql, message: message)
        throw DatabaseError.stepFailed(message, sql: sql)
    }

}
