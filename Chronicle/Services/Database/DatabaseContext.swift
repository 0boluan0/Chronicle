//
//  DatabaseContext.swift
//  Chronicle
//

import Darwin
import Foundation
import SQLCipher

nonisolated final class ArchiveLifecycleLock {
    enum Mode: Equatable {
        case shared
        case exclusive
    }

    private let releaseLock = NSLock()
    private(set) var descriptor: Int32
    let mode: Mode

    init(descriptor: Int32, mode: Mode) {
        self.descriptor = descriptor
        self.mode = mode
    }

    /// Releases a lifecycle lock before the wrapper itself leaves scope. Most
    /// callers rely on `deinit`; database startup uses this explicit boundary
    /// only after closing its SQLite handle so it can promote a shared lock to
    /// an exclusive, post-validation cleanup lock without retaining a stale
    /// descriptor through the rest of the initialization stack frame.
    func release() {
        releaseLock.lock()
        let descriptorToClose = descriptor
        descriptor = -1
        releaseLock.unlock()
        guard descriptorToClose >= 0 else { return }
        _ = ChronicleFileUnlock(descriptorToClose)
        _ = Darwin.close(descriptorToClose)
    }

    deinit {
        release()
    }
}

final class DatabaseContext {
    let queue = DispatchQueue(label: "com.chronicle.database")
    var db: OpaquePointer?
    var isInitialized = false
    var hasBundleIdColumn = false
    var hasRuleTagColumn = false
    var hasUserTagOverrideColumn = false
    var hasEffectiveTagColumn = false
    var hasRulesBundleIdColumn = false
    var hasAppMappingsTaggingModeColumn = false
    // Queue-confined terminal gate. Once a wipe begins, this service instance must
    // never recreate the device key or archive before the process terminates.
    var archiveAccessDisabledAfterWipe = false
    var interruptedWipeRecoveryAttempted = false
    var completedInterruptedWipe = false
    // Shared for the whole archive-open lifetime; upgraded to a terminal exclusive
    // lock before any wipe side effect. The wrapper releases the descriptor on teardown.
    var archiveLifecycleLock: ArchiveLifecycleLock?
    // Queue-confined, opaque IDs for authenticated automatic rollbacks that
    // still describe the archive at the canonical path. AppState owns the
    // separate acknowledgement state; keeping it out of the database avoids
    // turning presentation into recovery authority.
    var portableRestoreRollbackNoticeTransactionIDs: Set<String> = []

    let appSupportURL: URL
    let databaseURL: URL

    init(databaseURL: URL, appSupportURL: URL) {
        self.databaseURL = databaseURL
        self.appSupportURL = appSupportURL
    }

    nonisolated deinit {}

    func resetSchemaState() {
        isInitialized = false
        hasBundleIdColumn = false
        hasRuleTagColumn = false
        hasUserTagOverrideColumn = false
        hasEffectiveTagColumn = false
        hasRulesBundleIdColumn = false
        hasAppMappingsTaggingModeColumn = false
        portableRestoreRollbackNoticeTransactionIDs = []
    }
}
