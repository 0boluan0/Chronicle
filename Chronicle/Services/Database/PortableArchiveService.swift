//
//  PortableArchiveService.swift
//  Chronicle
//

import Foundation
import SQLCipher

enum ArchiveCriticalOperation: String, Equatable {
    case archiveStartup
    case startupDiagnosticsExport
    case portableArchiveCreate
    case portableArchiveRestore
    case reportExport
    case reviewMarkdownExport
    case diagnosticsExport
    case telemetryExport
    case feedbackBundleCreation
    case archiveWipe
}

/// Keeps user-initiated archive transitions alive through the exact database
/// completion boundary and gives AppDelegate one race-free way to defer Quit.
/// The process activity also opts out of macOS sudden/automatic termination
/// while an operation owns a lease.
final class ArchiveCriticalOperationCoordinator: @unchecked Sendable {
    private final class IdleCallback: @unchecked Sendable {
        let invoke: () -> Void

        init(_ invoke: @escaping () -> Void) {
            self.invoke = invoke
        }
    }

    private final class ArchiveWipeCallback: @unchecked Sendable {
        let invoke: (Lease) -> Void

        init(_ invoke: @escaping (Lease) -> Void) {
            self.invoke = invoke
        }
    }

    final class Lease: @unchecked Sendable {
        private weak var coordinator: ArchiveCriticalOperationCoordinator?
        private let identifier: UUID

        fileprivate init(
            coordinator: ArchiveCriticalOperationCoordinator,
            identifier: UUID
        ) {
            self.coordinator = coordinator
            self.identifier = identifier
        }

        func finish(requiresUnconditionalTermination: Bool = false) {
            coordinator?.finish(
                identifier: identifier,
                requiresUnconditionalTermination: requiresUnconditionalTermination
            )
        }

        deinit { finish() }
    }

    static let shared = ArchiveCriticalOperationCoordinator()

    private let lock = NSLock()
    private var operations: [UUID: ArchiveCriticalOperation] = [:]
    private var idleCallbacks: [IdleCallback] = []
    private var processActivity: NSObjectProtocol?
    private var terminationRequested = false
    private var unconditionalTerminationRequired = false
    /// A user-authorized wipe closes ordinary operation admission permanently for
    /// the lifetime of this coordinator, even when a destructive step fails and
    /// the user must retry. This is intentionally separate from a cancellable Quit.
    private var archiveWipeAdmissionClosed = false
    private var archiveWipeRequestPending = false
    private var pendingArchiveWipeCallback: ArchiveWipeCallback?

    func begin(_ operation: ArchiveCriticalOperation) -> Lease? {
        lock.lock()
        guard !terminationRequested,
              !unconditionalTerminationRequired,
              !archiveWipeAdmissionClosed else {
            lock.unlock()
            return nil
        }
        let lease = makeLeaseLocked(for: operation)
        lock.unlock()
        return lease
    }

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !operations.isEmpty
    }

    var requiresUnconditionalTermination: Bool {
        lock.lock()
        defer { lock.unlock() }
        return unconditionalTerminationRequired
    }

    /// Terminal state is immediately actionable only after every lease has
    /// drained. In particular, an already-requested wipe must retain process
    /// lifetime authority from same-lock promotion through its final finish.
    var permitsImmediateUnconditionalTermination: Bool {
        lock.lock()
        defer { lock.unlock() }
        return unconditionalTerminationRequired
            && operations.isEmpty
            && !archiveWipeRequestPending
    }

    func requireUnconditionalTermination() {
        lock.lock()
        unconditionalTerminationRequired = true
        terminationRequested = true
        lock.unlock()
    }

    /// Atomically closes admission for new archive operations and registers an
    /// idle callback if existing work must drain first. Returning false means
    /// termination may proceed immediately and no callback was retained.
    @discardableResult
    func requestTerminationWhenIdle(_ callback: @escaping () -> Void) -> Bool {
        lock.lock()
        terminationRequested = true
        guard !operations.isEmpty else {
            lock.unlock()
            return false
        }
        idleCallbacks.append(IdleCallback(callback))
        lock.unlock()
        return true
    }

    /// Reopens archive-operation admission when a draft confirmation or other
    /// application-level guard cancels the pending Quit request.
    func cancelTerminationRequest() {
        lock.lock()
        terminationRequested = false
        idleCallbacks.removeAll()
        lock.unlock()
    }

    /// Atomically turns the coordinator into a terminal wipe barrier. The first
    /// accepted request closes every ordinary `begin` admission immediately. If
    /// work is active, the final draining lease is replaced by the wipe lease
    /// under this same lock, so there is no externally observable idle window.
    ///
    /// Returning false rejects a duplicate/concurrent wipe, an attempt after an
    /// unconditional terminal result, a Quit that already crossed its idle
    /// boundary, or an invalid retry while work is active.
    /// A failed wipe leaves admission closed but may be retried once its lease has
    /// finished and the coordinator is idle.
    @discardableResult
    func requestArchiveWipeWhenIdle(
        _ callback: @escaping (Lease) -> Void
    ) -> Bool {
        var dispatch: (callback: ArchiveWipeCallback, lease: Lease)?
        lock.lock()
        guard !unconditionalTerminationRequired,
              !archiveWipeRequestPending,
              !operations.values.contains(.archiveWipe),
              !terminationRequested || !operations.isEmpty,
              !archiveWipeAdmissionClosed || operations.isEmpty else {
            lock.unlock()
            return false
        }

        archiveWipeAdmissionClosed = true
        archiveWipeRequestPending = true
        pendingArchiveWipeCallback = ArchiveWipeCallback(callback)
        if operations.isEmpty {
            dispatch = promotePendingArchiveWipeLocked()
        }
        lock.unlock()

        dispatchArchiveWipe(dispatch)
        return true
    }

    private func finish(
        identifier: UUID,
        requiresUnconditionalTermination: Bool
    ) {
        var callbacks: [IdleCallback] = []
        var activity: NSObjectProtocol?
        var archiveWipeDispatch: (callback: ArchiveWipeCallback, lease: Lease)?
        lock.lock()
        guard let completedOperation = operations.removeValue(forKey: identifier) else {
            lock.unlock()
            return
        }
        if completedOperation == .archiveWipe, archiveWipeRequestPending {
            archiveWipeRequestPending = false
        }
        if requiresUnconditionalTermination {
            unconditionalTerminationRequired = true
            terminationRequested = true
        }
        if operations.isEmpty {
            if archiveWipeRequestPending {
                archiveWipeDispatch = promotePendingArchiveWipeLocked()
            } else {
                callbacks = idleCallbacks
                idleCallbacks.removeAll()
                activity = processActivity
                processActivity = nil
            }
        }
        lock.unlock()

        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
        }
        dispatchArchiveWipe(archiveWipeDispatch)
        for callback in callbacks {
            DispatchQueue.main.async {
                callback.invoke()
            }
        }
    }

    /// Must be called with `lock` held.
    private func makeLeaseLocked(for operation: ArchiveCriticalOperation) -> Lease {
        let identifier = UUID()
        if operations.isEmpty, processActivity == nil {
            processActivity = ProcessInfo.processInfo.beginActivity(
                options: [.suddenTerminationDisabled, .automaticTerminationDisabled],
                reason: "Chronicle is completing a user-requested archive operation."
            )
        }
        operations[identifier] = operation
        return Lease(coordinator: self, identifier: identifier)
    }

    /// Must be called with `lock` held and only when all prior work is drained.
    private func promotePendingArchiveWipeLocked() -> (
        callback: ArchiveWipeCallback,
        lease: Lease
    )? {
        guard operations.isEmpty,
              archiveWipeRequestPending,
              let callback = pendingArchiveWipeCallback else { return nil }
        pendingArchiveWipeCallback = nil
        return (callback, makeLeaseLocked(for: .archiveWipe))
    }

    private func dispatchArchiveWipe(
        _ dispatch: (callback: ArchiveWipeCallback, lease: Lease)?
    ) {
        guard let dispatch else { return }
        DispatchQueue.main.async {
            dispatch.callback.invoke(dispatch.lease)
        }
    }
}

enum PortableArchiveError: Error, Equatable {
    case passphraseTooShort(minimumCharacters: Int)
    case passphraseTooLong(maximumUTF8Bytes: Int)
    case invalidPassphrase
    case destinationAlreadyExists
    case sourceIsNotRegularFile
    case sourceChangedAfterInspection
    case restoreRequiresRestart
    case applicationTerminationInProgress
    case dashboardDismissalCancelled
    case dashboardDismissalBlocked
}

enum PortableRestoreIntent: Equatable {
    case replaceAvailableArchive
    case recoverUnavailableArchive
}

enum PortableRestoreProgress: Equatable {
    case verifyingSource
    case preparingCandidate
    case awaitingDashboardDismissal
    case stoppingRuntime
    case committingArchive
}

nonisolated struct PortableArchiveSourceToken: Equatable, Sendable {
    let identity: SQLCipherDatabase.FileIdentity
    let encryptedSHA256: String
    let byteCount: Int64
}

nonisolated struct PortableArchiveContentSummary: Equatable, Sendable {
    let activityRecordCount: Int64
    let workBlockCount: Int64
    let completedReviewCount: Int64
    let noteCount: Int64
    let earliestContentAt: Int64?
    let latestContentAt: Int64?
}

nonisolated struct PortableArchiveInspection: Equatable, Sendable {
    let sourceToken: PortableArchiveSourceToken
    let createdAt: Int64
    let archiveFormatVersion: Int64
    let content: PortableArchiveContentSummary
}

/// A content identity lives inside the encrypted Chronicle archive. The
/// installation identifier distinguishes restored/replaced databases, while a
/// fresh random revision token is generated by SQLite triggers after every
/// user-data mutation.
nonisolated struct ArchiveContentIdentity: Codable, Equatable, Sendable {
    let installationID: String
    let revisionToken: String

    var isValid: Bool {
        Self.isLowercaseHexIdentifier(installationID)
            && Self.isLowercaseHexIdentifier(revisionToken)
    }

    private static func isLowercaseHexIdentifier(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        return bytes.count == 32 && bytes.allSatisfy { byte in
            (48...57).contains(byte) || (97...102).contains(byte)
        }
    }
}

nonisolated enum PortableArchiveBackupFreshness: Equatable, Sendable {
    case checking
    case unavailable
    case unrecorded
    case current(verifiedAt: Int64)
    case changed(verifiedAt: Int64)
    case overdue(verifiedAt: Int64)
}

/// Stores only an opaque database identity and verification time. In
/// particular, this advisory receipt never persists a backup path, filename,
/// passphrase, source token, or archive content statistics.
final class PortableArchiveBackupReceiptStore {
    static let defaultsKey = "privacy.portableArchive.verifiedBackupReceipt.v1"
    static let freshnessInterval: Int64 = 7 * 24 * 60 * 60

    private struct Receipt: Codable, Equatable {
        let version: Int
        let installationID: String
        let revisionToken: String
        let verifiedAt: Int64
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = AppRuntime.configuredDefaults()) {
        self.defaults = defaults
    }

    func recordVerifiedBackup(
        identity: ArchiveContentIdentity,
        verifiedAt: Int64
    ) {
        guard identity.isValid, verifiedAt >= 0 else {
            defaults.removeObject(forKey: Self.defaultsKey)
            return
        }
        let receipt = Receipt(
            version: 1,
            installationID: identity.installationID,
            revisionToken: identity.revisionToken,
            verifiedAt: verifiedAt
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(receipt) else {
            defaults.removeObject(forKey: Self.defaultsKey)
            return
        }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    func freshness(
        for currentIdentity: ArchiveContentIdentity,
        now: Int64 = Int64(Date().timeIntervalSince1970)
    ) -> PortableArchiveBackupFreshness {
        guard currentIdentity.isValid, now >= 0 else {
            return .unavailable
        }
        guard defaults.object(forKey: Self.defaultsKey) != nil else {
            return .unrecorded
        }
        guard let receipt = loadReceipt() else { return .unavailable }
        guard receipt.installationID == currentIdentity.installationID else {
            return .unrecorded
        }

        // A materially future-dated advisory receipt is not trustworthy. A
        // five-minute allowance avoids false invalidation during small clock
        // corrections without presenting a fabricated backup age.
        guard receipt.verifiedAt <= now + 5 * 60 else {
            return .unavailable
        }
        let hasChanges = receipt.revisionToken != currentIdentity.revisionToken
        if !hasChanges {
            return .current(verifiedAt: receipt.verifiedAt)
        }
        let age = max(0, now - receipt.verifiedAt)
        if age >= Self.freshnessInterval {
            return .overdue(verifiedAt: receipt.verifiedAt)
        }
        return .changed(verifiedAt: receipt.verifiedAt)
    }

    func clear() {
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    private func loadReceipt() -> Receipt? {
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
              receipt.version == 1,
              receipt.verifiedAt >= 0,
              ArchiveContentIdentity(
                installationID: receipt.installationID,
                revisionToken: receipt.revisionToken
              ).isValid else {
            return nil
        }
        return receipt
    }
}

nonisolated final class PortableArchiveInspectionCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func checkCancellation() throws {
        if isCancelled { throw CancellationError() }
    }
}

private enum PortableArchiveInspectionWorker {
    static let queue = DispatchQueue(
        label: "com.Chronicle.portable-archive-inspection",
        qos: .userInitiated
    )
}

enum PortableArchivePolicy {
    static let minimumPassphraseCharacters = 12
    static let maximumPassphraseUTF8Bytes = 1_024

    static func validatedPassphrase(_ value: String) throws -> String {
        let normalized = value.precomposedStringWithCanonicalMapping
        guard !normalized.utf8.contains(0),
              !normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PortableArchiveError.invalidPassphrase
        }
        guard normalized.count >= minimumPassphraseCharacters else {
            throw PortableArchiveError.passphraseTooShort(
                minimumCharacters: minimumPassphraseCharacters
            )
        }
        guard normalized.utf8.count <= maximumPassphraseUTF8Bytes else {
            throw PortableArchiveError.passphraseTooLong(
                maximumUTF8Bytes: maximumPassphraseUTF8Bytes
            )
        }
        return normalized
    }
}

extension DatabaseService {
    /// Authenticates and summarizes a user-selected portable archive without
    /// opening the live Chronicle database, consulting its Keychain key, or
    /// stopping capture. The returned source token binds a later restore to the
    /// exact encrypted bytes the user reviewed.
    @discardableResult
    func inspectPortableArchive(
        at sourceURL: URL,
        passphrase: String,
        completion: @escaping (Result<PortableArchiveInspection, Error>) -> Void
    ) -> PortableArchiveInspectionCancellation {
        let cancellation = PortableArchiveInspectionCancellation()
        let validatedPassphrase: String
        do {
            validatedPassphrase = try PortableArchivePolicy.validatedPassphrase(passphrase)
        } catch {
            completion(.failure(error))
            return cancellation
        }

        PortableArchiveInspectionWorker.queue.async {
            let transferScope = SQLCipherDatabase.TrustedPathScope(
                trustedRoots: [sourceURL.deletingLastPathComponent()]
            )
            do {
                try cancellation.checkCancellation()
                let inspection = try SQLCipherDatabase.inspectPortableArchive(
                    at: sourceURL,
                    passphrase: validatedPassphrase,
                    cancellation: cancellation,
                    trustedRoots: transferScope
                )
                try cancellation.checkCancellation()
                completion(.success(inspection))
            } catch {
                completion(.failure(error))
            }
        }
        return cancellation
    }

    /// Writes a complete, passphrase-keyed SQLCipher snapshot. The destination
    /// must be a new leaf selected by the user; Chronicle never overwrites an
    /// existing backup path implicitly.
    func createPortableArchive(
        at destinationURL: URL,
        passphrase: String,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        let validatedPassphrase: String
        do {
            validatedPassphrase = try PortableArchivePolicy.validatedPassphrase(passphrase)
        } catch {
            completion(.failure(error))
            return
        }

        guard let criticalOperation = ArchiveCriticalOperationCoordinator.shared.begin(
            .portableArchiveCreate
        ) else {
            completion(.failure(PortableArchiveError.applicationTerminationInProgress))
            return
        }
        queue.async { [self] in
            defer { criticalOperation.finish() }
            do {
                try openDatabaseIfNeeded()
                guard let connection = db else {
                    throw DatabaseError.openFailed(
                        "The encrypted archive handle was unavailable for portable export."
                    )
                }
                var coordinationError: NSError?
                var creationResult: Result<ArchiveContentIdentity, Error>?
                let coordinator = NSFileCoordinator(filePresenter: nil)
                coordinator.coordinate(
                    writingItemAt: destinationURL,
                    options: [],
                    error: &coordinationError
                ) { coordinatedURL in
                    do {
                        guard coordinatedURL.standardizedFileURL.path
                                == destinationURL.standardizedFileURL.path else {
                            throw DatabaseError.encryptionFailed(
                                "The coordinated portable archive destination changed unexpectedly."
                            )
                        }
                        let transferScope = SQLCipherDatabase.TrustedPathScope(
                            trustedRoots: [coordinatedURL.deletingLastPathComponent()]
                        )
                        guard try SQLCipherDatabase.fileFormat(
                            at: coordinatedURL,
                            trustedRoots: transferScope
                        ) == .missing else {
                            throw PortableArchiveError.destinationAlreadyExists
                        }
                        let createdAt = Int64(Date().timeIntervalSince1970)
                        creationResult = .success(
                            try SQLCipherDatabase.createPortableArchive(
                                from: connection,
                                to: coordinatedURL,
                                passphrase: validatedPassphrase,
                                createdAt: createdAt,
                                trustedRoots: transferScope
                            )
                        )
                    } catch {
                        creationResult = .failure(error)
                    }
                }
                if let coordinationError { throw coordinationError }
                guard let creationResult else {
                    throw DatabaseError.encryptionFailed(
                        "The portable archive file coordination ended without creating a snapshot."
                    )
                }
                let contentIdentity = try creationResult.get()
                portableArchiveReceiptStore.recordVerifiedBackup(
                    identity: contentIdentity,
                    verifiedAt: Int64(Date().timeIntervalSince1970)
                )
                completion(.success(destinationURL))
            } catch {
                completion(.failure(error))
            }
        }
    }

    func portableArchiveBackupFreshness(
        now: Int64 = Int64(Date().timeIntervalSince1970),
        completion: @escaping (Result<PortableArchiveBackupFreshness, Error>) -> Void
    ) {
        queue.async { [self] in
            do {
                try openDatabaseIfNeeded()
                guard let connection = db else {
                    throw DatabaseError.openFailed(
                        "The encrypted archive handle was unavailable for backup status."
                    )
                }
                let currentIdentity = try SQLCipherDatabase.archiveContentIdentity(
                    on: connection
                )
                completion(
                    .success(
                        portableArchiveReceiptStore.freshness(
                            for: currentIdentity,
                            now: now
                        )
                    )
                )
            } catch {
                completion(.failure(error))
            }
        }
    }

    /// Replaces the live archive with a verified portable snapshot. Verification
    /// runs first without disturbing capture. Chronicle then stops runtime
    /// producers on the main thread, lets their final database writes drain, and
    /// queues the lifecycle-locked replacement behind those writes. Once that
    /// destructive boundary begins this service remains terminal even when a
    /// later step fails, so stale runtime work cannot reopen either archive.
    func restorePortableArchive(
        from sourceURL: URL,
        passphrase: String,
        intent: PortableRestoreIntent = .replaceAvailableArchive,
        expectedInspection: PortableArchiveInspection? = nil,
        terminateOnSuccess: Bool = false,
        authorizeCommit: @escaping (
            @escaping (Result<Void, PortableArchiveError>) -> Void
        ) -> Void = { completion in completion(.success(())) },
        progress: @escaping (PortableRestoreProgress) -> Void = { _ in },
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        let validatedPassphrase: String
        do {
            validatedPassphrase = try PortableArchivePolicy.validatedPassphrase(passphrase)
        } catch {
            completion(.failure(error))
            return
        }

        guard let criticalOperation = ArchiveCriticalOperationCoordinator.shared.begin(
            .portableArchiveRestore
        ) else {
            completion(.failure(PortableArchiveError.applicationTerminationInProgress))
            return
        }
        let complete: (Result<Void, Error>) -> Void = { result in
            if case .success = result, terminateOnSuccess {
                ArchiveCriticalOperationCoordinator.shared
                    .requireUnconditionalTermination()
            }
            criticalOperation.finish()
            completion(result)
        }
        queue.async { [self] in
            let transactionID = UUID()
            let candidateURL = databaseURL.deletingLastPathComponent().appendingPathComponent(
                ".\(databaseURL.lastPathComponent).portable-restore-candidate-\(transactionID.uuidString)"
            )
            let transferScope = SQLCipherDatabase.TrustedPathScope(
                trustedRoots: [
                    sourceURL.deletingLastPathComponent(),
                    databaseURL.deletingLastPathComponent(),
                ]
            )
            do {
                progress(.verifyingSource)
                let sourceState = try SQLCipherDatabase.inspectPathState(
                    at: sourceURL,
                    trustedRoots: transferScope
                )
                if let expectedInspection,
                   sourceState.identity != expectedInspection.sourceToken.identity {
                    throw PortableArchiveError.sourceChangedAfterInspection
                }
                guard sourceState.format == .encryptedOrUnknown,
                      sourceState.identity?.linkCount == 1 else {
                    throw PortableArchiveError.sourceIsNotRegularFile
                }
                // Fully authenticate and validate the portable source before
                // touching the primary Keychain item, runtime, or local archive.
                // When the UI displayed an inspection summary, bind this restore
                // to the exact encrypted bytes represented by that summary.
                let verifiedSourceIdentity: SQLCipherDatabase.FileIdentity
                if let expectedInspection {
                    let currentInspection = try SQLCipherDatabase.inspectPortableArchive(
                        at: sourceURL,
                        passphrase: validatedPassphrase,
                        trustedRoots: transferScope
                    )
                    guard currentInspection == expectedInspection else {
                        throw PortableArchiveError.sourceChangedAfterInspection
                    }
                    verifiedSourceIdentity = currentInspection.sourceToken.identity
                } else {
                    verifiedSourceIdentity = try SQLCipherDatabase.verifyPortableArchive(
                        at: sourceURL,
                        passphrase: validatedPassphrase,
                        trustedRoots: transferScope
                    )
                }

                progress(.preparingCandidate)
                switch intent {
                case .replaceAvailableArchive:
                    try openDatabaseIfNeeded()
                    let deviceKey: Data
                    do {
                        deviceKey = try databaseKeyProvider(false)
                    } catch {
                        throw DatabaseError.keyManagementFailed(error.localizedDescription)
                    }
                    let keyTransaction: PortableRestoreKeyTransaction
                    do {
                        keyTransaction = try portableRestoreKeyManager
                            .planPortableRestoreKey(transactionID: transactionID)
                    } catch {
                        throw DatabaseError.keyManagementFailed(error.localizedDescription)
                    }
                    guard keyTransaction.descriptor.mode == .reusePrimary,
                          keyTransaction.targetKey == deviceKey else {
                        throw DatabaseError.keyManagementFailed(
                            DatabaseKeyStoreError.portableRestoreStateChanged.localizedDescription
                        )
                    }
                    let stagedCandidate: SQLCipherDatabase.PortableRestoreStagingCandidate
                    let candidateContent: SQLCipherDatabase.PortableRestoreCandidateContent
                    do {
                        try retainSharedPortableRestorePreparationLock(
                            intent: intent,
                            trustedRoots: transferScope
                        )
                        guard let lifecycleLock = context.archiveLifecycleLock else {
                            throw DatabaseError.archiveInUse
                        }
                        let stagingPlan = try SQLCipherDatabase
                            .beginUnavailablePortableRestoreStaging(
                                at: databaseURL,
                                keyTransaction: keyTransaction,
                                lifecycleLock: lifecycleLock,
                                trustedRoots: transferScope
                            )
                        stagedCandidate = try SQLCipherDatabase
                            .bindUnavailablePortableRestoreStagingCandidate(
                                stagingPlan,
                                for: databaseURL,
                                lifecycleLock: lifecycleLock,
                                trustedRoots: transferScope
                            )
                        // Reuse-primary persistence is a no-op for the real
                        // Keychain, but it revalidates that the staged receipt
                        // still describes the key that opened the live archive.
                        try portableRestoreKeyManager
                            .persistPlannedPortableRestoreKey(keyTransaction)
                        try retainSharedPortableRestorePreparationLock(
                            intent: intent,
                            trustedRoots: transferScope
                        )
                        candidateContent = try SQLCipherDatabase.materializePortableArchive(
                            at: sourceURL,
                            passphrase: validatedPassphrase,
                            to: stagedCandidate.candidateURL,
                            deviceKey: keyTransaction.targetKey,
                            restoreTransactionID: transactionID,
                            expectedCandidateIdentity: stagedCandidate.candidateIdentity,
                            expectedCandidateSeedSHA256: stagedCandidate.candidateSeedSHA256,
                            expectedSourceIdentity: verifiedSourceIdentity,
                            expectedInspection: expectedInspection,
                            trustedRoots: transferScope
                        )
                        try retainSharedPortableRestorePreparationLock(
                            intent: intent,
                            trustedRoots: transferScope
                        )
                    } catch {
                        let rolledBack = rollbackPortableRestoreStagingIfOwned(
                            keyDescriptor: keyTransaction.descriptor,
                            preserveSharedLifecycleLock: true,
                            trustedRoots: transferScope
                        )
                        if !rolledBack {
                            AppLogger.log(
                                "Available portable-restore staging could not be proven clean; restart is required before another archive transition.",
                                category: "db"
                            )
                            throw PortableArchiveError.restoreRequiresRestart
                        }
                        throw error
                    }
                    schedulePortableRestoreCommit(
                        progress: progress,
                        authorizeCommit: authorizeCommit,
                        cancel: { authorizationError in
                            let rolledBack = self.rollbackPortableRestoreStagingIfOwned(
                                keyDescriptor: keyTransaction.descriptor,
                                preserveSharedLifecycleLock: true,
                                trustedRoots: transferScope
                            )
                            complete(
                                .failure(
                                    rolledBack
                                        ? authorizationError
                                        : PortableArchiveError.restoreRequiresRestart
                                )
                            )
                        }
                    ) {
                        self.commitReceiptBoundPortableArchive(
                            candidateURL: stagedCandidate.candidateURL,
                            candidateContent: candidateContent,
                            keyTransaction: keyTransaction,
                            currentArchiveWasAvailable: true,
                            progress: progress,
                            trustedRoots: transferScope,
                            completion: complete
                        )
                    }

                case .recoverUnavailableArchive:
                    try retainSharedPortableRestorePreparationLock(
                        intent: intent,
                        trustedRoots: transferScope
                    )
                    let keyTransaction: PortableRestoreKeyTransaction
                    let candidateContent: SQLCipherDatabase.PortableRestoreCandidateContent
                    do {
                        keyTransaction = try portableRestoreKeyManager
                            .planPortableRestoreKey(transactionID: transactionID)
                    } catch {
                        context.archiveLifecycleLock = nil
                        throw DatabaseError.keyManagementFailed(error.localizedDescription)
                    }
                    do {
                        try retainSharedPortableRestorePreparationLock(
                            intent: intent,
                            trustedRoots: transferScope
                        )
                        guard let lifecycleLock = context.archiveLifecycleLock else {
                            throw DatabaseError.archiveInUse
                        }
                        let stagingPlan = try SQLCipherDatabase
                            .beginUnavailablePortableRestoreStaging(
                                at: databaseURL,
                                keyTransaction: keyTransaction,
                                lifecycleLock: lifecycleLock,
                                trustedRoots: transferScope
                            )
                        let stagingCandidate = try SQLCipherDatabase
                            .bindUnavailablePortableRestoreStagingCandidate(
                                stagingPlan,
                                for: databaseURL,
                                lifecycleLock: lifecycleLock,
                                trustedRoots: transferScope
                            )
                        // The pending Keychain item is the first durable secret
                        // mutation. Both immutable disk authorities must already
                        // exist and bind the exact candidate inode before it.
                        try portableRestoreKeyManager
                            .persistPlannedPortableRestoreKey(keyTransaction)
                        try retainSharedPortableRestorePreparationLock(
                            intent: intent,
                            trustedRoots: transferScope
                        )
                        candidateContent = try SQLCipherDatabase.materializePortableArchive(
                            at: sourceURL,
                            passphrase: validatedPassphrase,
                            to: stagingCandidate.candidateURL,
                            deviceKey: keyTransaction.targetKey,
                            restoreTransactionID: transactionID,
                            expectedCandidateIdentity: stagingCandidate.candidateIdentity,
                            expectedCandidateSeedSHA256: stagingCandidate.candidateSeedSHA256,
                            expectedSourceIdentity: verifiedSourceIdentity,
                            expectedInspection: expectedInspection,
                            trustedRoots: transferScope
                        )
                        try retainSharedPortableRestorePreparationLock(
                            intent: intent,
                            trustedRoots: transferScope
                        )
                    } catch {
                        let rolledBack = rollbackPortableRestoreStagingIfOwned(
                            keyDescriptor: keyTransaction.descriptor,
                            trustedRoots: transferScope
                        )
                        if !rolledBack {
                            AppLogger.log(
                                "Portable staging rollback could not be proven; its files and staged key were preserved for startup recovery.",
                                category: "db"
                            )
                            throw PortableArchiveError.restoreRequiresRestart
                        }
                        context.archiveLifecycleLock = nil
                        throw error
                    }
                    schedulePortableRestoreCommit(
                        progress: progress,
                        authorizeCommit: authorizeCommit,
                        cancel: { authorizationError in
                            let rolledBack = self.rollbackPortableRestoreStagingIfOwned(
                                keyDescriptor: keyTransaction.descriptor,
                                trustedRoots: transferScope
                            )
                            complete(
                                .failure(
                                    rolledBack
                                        ? authorizationError
                                        : PortableArchiveError.restoreRequiresRestart
                                )
                            )
                        }
                    ) {
                        self.commitReceiptBoundPortableArchive(
                            candidateURL: candidateURL,
                            candidateContent: candidateContent,
                            keyTransaction: keyTransaction,
                            currentArchiveWasAvailable: false,
                            progress: progress,
                            trustedRoots: transferScope,
                            completion: complete
                        )
                    }
                }
            } catch {
                complete(.failure(error))
            }
        }
    }

    /// Rolls back only the singleton staging transaction whose key descriptor
    /// the caller still owns. Files disappear and the directory is synced
    /// before the exact pending key is cancelled; the staging receipt is the
    /// final retry anchor removed. No primary/previous key can be activated or
    /// changed by this path.
    @discardableResult
    private func rollbackPortableRestoreStagingIfOwned(
        keyDescriptor: PortableRestoreKeyDescriptor,
        preserveSharedLifecycleLock: Bool = false,
        trustedRoots: SQLCipherDatabase.TrustedPathScope
    ) -> Bool {
        do {
            let canRetainSharedLock = preserveSharedLifecycleLock
                && keyDescriptor.mode == .reusePrimary
                && context.archiveLifecycleLock?.mode == .shared
            if !canRetainSharedLock,
               context.archiveLifecycleLock?.mode != .exclusive {
                context.archiveLifecycleLock = nil
                context.archiveLifecycleLock = try SQLCipherDatabase
                    .acquireArchiveLifecycleLock(
                        for: databaseURL,
                        mode: .exclusive,
                        trustedRoots: trustedRoots
                    )
            }
            defer {
                if !canRetainSharedLock {
                    context.archiveLifecycleLock = nil
                }
            }
            guard let lifecycleLock = context.archiveLifecycleLock else {
                throw DatabaseError.archiveInUse
            }
            guard let stagedDescriptor = try SQLCipherDatabase
                .rollbackUnavailablePortableRestoreStagingFiles(
                    for: databaseURL,
                    expectedKeyPlan: keyDescriptor,
                    lifecycleLock: lifecycleLock,
                    trustedRoots: trustedRoots
                ), stagedDescriptor == keyDescriptor else {
                throw DatabaseError.migrationFailed(
                    "The staged portable-recovery key plan no longer matches the caller's transaction."
                )
            }
            try portableRestoreKeyManager.cancelStagedPortableRestoreKey(
                stagedDescriptor
            )
            try SQLCipherDatabase.finalizeUnavailablePortableRestoreStagingRollback(
                for: databaseURL,
                transactionID: stagedDescriptor.transactionID,
                lifecycleLock: lifecycleLock,
                trustedRoots: trustedRoots
            )
            return true
        } catch {
            AppLogger.log(
                "Portable staging rollback paused safely: \(error.localizedDescription)",
                category: "db"
            )
            return false
        }
    }

    /// Preparation mutates only staged Keychain/candidate state, but it must
    /// still serialize with cross-process wipe. A failed archive open does not
    /// reliably leave a shared lock behind (receipt reconciliation deliberately
    /// releases its temporary exclusive holder), so unavailable recovery must
    /// establish this invariant explicitly before either mutation.
    private func retainSharedPortableRestorePreparationLock(
        intent: PortableRestoreIntent,
        trustedRoots: SQLCipherDatabase.TrustedPathScope
    ) throws {
        guard !context.archiveAccessDisabledAfterWipe else {
            throw DatabaseError.archiveAccessDisabledAfterWipe
        }
        switch intent {
        case .replaceAvailableArchive:
            guard db != nil, isInitialized else {
                throw DatabaseError.archiveInUse
            }
        case .recoverUnavailableArchive:
            guard db == nil, !isInitialized else {
                throw DatabaseError.archiveInUse
            }
        }
        if context.archiveLifecycleLock == nil {
            context.archiveLifecycleLock = try SQLCipherDatabase.acquireArchiveLifecycleLock(
                for: databaseURL,
                mode: .shared,
                trustedRoots: trustedRoots
            )
        }
        guard let lifecycleLock = context.archiveLifecycleLock,
              lifecycleLock.mode == .shared else {
            throw DatabaseError.archiveInUse
        }
        try SQLCipherDatabase.validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        if intent == .recoverUnavailableArchive {
            do {
                // The marker observed by archive startup is no longer fresh after the user has
                // spent time choosing and verifying a portable archive. Re-read the independent
                // wipe authority while this recovery owns a validated shared lifecycle lock. A
                // compliant wipe must acquire the exclusive lock before publishing its marker,
                // so observing nil here closes the race before any candidate or Keychain mutation.
                guard try archiveWipeControlStore.loadArchiveWipeMarker() == nil else {
                    throw DatabaseError.archiveAccessDisabledAfterWipe
                }
            } catch {
                // Unavailable recovery has no live SQLite handle and owns this shared lease only
                // for its pending transition. Do not strand the archive behind that lease when
                // wipe authority is present or cannot be observed reliably.
                context.archiveLifecycleLock = nil
                lifecycleLock.release()
                throw error
            }
        }
    }

    private func schedulePortableRestoreCommit(
        progress: @escaping (PortableRestoreProgress) -> Void,
        authorizeCommit: @escaping (
            @escaping (Result<Void, PortableArchiveError>) -> Void
        ) -> Void,
        cancel: @escaping (PortableArchiveError) -> Void,
        _ commit: @escaping () -> Void
    ) {
        // Leave the database queue before stopping runtime producers.
        // ActivityTracker's stop path waits for its final database write;
        // synchronously entering the main queue here would deadlock that drain.
        DispatchQueue.main.async { [self] in
            progress(.awaitingDashboardDismissal)
            let resolutionLock = NSLock()
            var resolved = false
            authorizeCommit { result in
                let resolve = {
                    resolutionLock.lock()
                    guard !resolved else {
                        resolutionLock.unlock()
                        return
                    }
                    resolved = true
                    resolutionLock.unlock()

                    switch result {
                    case .success:
                        progress(.stoppingRuntime)
                        NotificationCenter.default.post(
                            name: .chroniclePrepareForArchiveWipe,
                            object: nil
                        )
                        self.queue.async(execute: commit)
                    case .failure(let error):
                        self.queue.async {
                            cancel(error)
                        }
                    }
                }
                if Thread.isMainThread {
                    resolve()
                } else {
                    DispatchQueue.main.async(execute: resolve)
                }
            }
        }
    }

    private func commitReceiptBoundPortableArchive(
        candidateURL: URL,
        candidateContent: SQLCipherDatabase.PortableRestoreCandidateContent,
        keyTransaction: PortableRestoreKeyTransaction,
        currentArchiveWasAvailable: Bool,
        progress: @escaping (PortableRestoreProgress) -> Void,
        trustedRoots: SQLCipherDatabase.TrustedPathScope,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        do {
            context.archiveAccessDisabledAfterWipe = true
            if let connection = db {
                if currentArchiveWasAvailable {
                    try execute(sql: "PRAGMA wal_checkpoint(TRUNCATE);")
                    try execute(sql: "PRAGMA journal_mode=DELETE;")
                }
                let closeResult = sqlite3_close(connection)
                guard closeResult == SQLITE_OK else {
                    throw DatabaseError.openFailed(
                        "Could not close the encrypted archive before portable restore."
                    )
                }
                db = nil
            }
            context.resetSchemaState()
            context.archiveLifecycleLock = nil
            context.archiveLifecycleLock = try SQLCipherDatabase.acquireArchiveLifecycleLock(
                for: databaseURL,
                mode: .exclusive,
                trustedRoots: trustedRoots
            )
            guard let lifecycleLock = context.archiveLifecycleLock,
                  lifecycleLock.mode == .exclusive else {
                throw DatabaseError.archiveInUse
            }
            try SQLCipherDatabase.validateArchiveLifecycleLock(
                lifecycleLock,
                for: databaseURL,
                trustedRoots: trustedRoots
            )
            progress(.committingArchive)
            guard let transactionID = UUID(
                uuidString: keyTransaction.descriptor.transactionID
            ) else {
                throw DatabaseKeyStoreError.invalidPortableRestoreTransaction
            }
            try SQLCipherDatabase.prepareUnavailablePortableRestore(
                from: candidateURL,
                at: databaseURL,
                transactionID: transactionID,
                keyPlan: keyTransaction.descriptor,
                origin: currentArchiveWasAvailable
                    ? .knownHealthyReplacement
                    : .unavailableRecovery,
                deviceKey: keyTransaction.targetKey,
                expectedCandidateContent: candidateContent,
                lifecycleLock: lifecycleLock,
                trustedRoots: trustedRoots
            )
            try portableRestoreKeyManager.activatePortableRestoreKey(keyTransaction)
            try SQLCipherDatabase.installPendingPortableRestore(
                for: databaseURL,
                deviceKey: keyTransaction.targetKey,
                lifecycleLock: lifecycleLock,
                trustedRoots: trustedRoots
            )
            try portableRestoreKeyManager.finalizePortableRestoreKey(
                keyTransaction.descriptor
            )
            try SQLCipherDatabase.finalizePendingPortableRestore(
                for: databaseURL,
                deviceKey: keyTransaction.targetKey,
                lifecycleLock: lifecycleLock,
                trustedRoots: trustedRoots
            )
            completion(.success(()))
        } catch {
            let receiptOwnsTransaction: Bool
            do {
                receiptOwnsTransaction = try SQLCipherDatabase
                    .pendingPortableRestoreKeyDescriptor(
                    for: databaseURL,
                    trustedRoots: trustedRoots
                )?.transactionID == keyTransaction.descriptor.transactionID
            } catch {
                // A malformed or ambiguous receipt namespace is recovery state.
                // Preserve every key/file rather than guessing which item is safe.
                receiptOwnsTransaction = true
            }
            if !receiptOwnsTransaction {
                if !rollbackPortableRestoreStagingIfOwned(
                    keyDescriptor: keyTransaction.descriptor,
                    trustedRoots: trustedRoots
                ) {
                    AppLogger.log(
                        "Portable staging rollback remained pending; restart Chronicle to retry it.",
                        category: "db"
                    )
                }
            }
            AppLogger.log(
                "Portable archive recovery paused safely: \(error.localizedDescription)",
                category: "db"
            )
            completion(.failure(PortableArchiveError.restoreRequiresRestart))
        }
    }
}
