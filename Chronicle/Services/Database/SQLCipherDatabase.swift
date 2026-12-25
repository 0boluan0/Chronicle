//
//  SQLCipherDatabase.swift
//  Chronicle
//

import Darwin
import CryptoKit
import Foundation
import Security
import SQLCipher

enum SQLCipherDatabase {
    nonisolated final class TrustedPathScope: @unchecked Sendable {
        fileprivate struct RetainedDirectory {
            let descriptor: Int32
            let canonicalPath: String
            let device: dev_t
            let inode: ino_t
        }

        fileprivate let trustedRoots: [URL]
        fileprivate let hasUnsafeRootConfiguration: Bool
        private let lock = NSLock()
        private var retainedDirectories: [String: RetainedDirectory] = [:]

        init(trustedRoots: [URL]) {
            var seen = Set<String>()
            let standardizedRoots = trustedRoots.map(\.standardizedFileURL)
            hasUnsafeRootConfiguration = standardizedRoots.isEmpty
                || standardizedRoots.contains { $0.path == "/" }
            self.trustedRoots = standardizedRoots.filter {
                seen.insert($0.standardizedFileURL.path).inserted
            }
        }

        fileprivate func borrowedDirectory(for key: String) throws -> TrustedDirectoryHandle? {
            lock.lock()
            defer { lock.unlock() }
            guard let retained = retainedDirectories[key] else { return nil }
            let descriptor = Darwin.dup(retained.descriptor)
            guard descriptor >= 0 else { throw SQLCipherDatabase.trustedPathError("duplicate a trusted database parent") }
            guard Darwin.fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0 else {
                let errorCode = errno
                Darwin.close(descriptor)
                throw SQLCipherDatabase.trustedPathError(
                    "secure a duplicated database-parent descriptor",
                    code: errorCode
                )
            }
            return TrustedDirectoryHandle(
                descriptor: descriptor,
                canonicalPath: retained.canonicalPath,
                device: retained.device,
                inode: retained.inode
            )
        }

        fileprivate func retainDirectory(
            _ handle: TrustedDirectoryHandle,
            for key: String
        ) throws -> TrustedDirectoryHandle {
            lock.lock()
            defer { lock.unlock() }
            let retained: RetainedDirectory
            if let existing = retainedDirectories[key] {
                Darwin.close(handle.descriptor)
                retained = existing
            } else {
                retained = RetainedDirectory(
                    descriptor: handle.descriptor,
                    canonicalPath: handle.canonicalPath,
                    device: handle.device,
                    inode: handle.inode
                )
                retainedDirectories[key] = retained
            }
            let descriptor = Darwin.dup(retained.descriptor)
            guard descriptor >= 0 else { throw SQLCipherDatabase.trustedPathError("duplicate a retained database parent") }
            guard Darwin.fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0 else {
                let errorCode = errno
                Darwin.close(descriptor)
                throw SQLCipherDatabase.trustedPathError(
                    "secure a retained database-parent descriptor",
                    code: errorCode
                )
            }
            return TrustedDirectoryHandle(
                descriptor: descriptor,
                canonicalPath: retained.canonicalPath,
                device: retained.device,
                inode: retained.inode
            )
        }

        deinit {
            lock.lock()
            let descriptors = retainedDirectories.values.map(\.descriptor)
            retainedDirectories.removeAll()
            lock.unlock()
            for descriptor in descriptors { Darwin.close(descriptor) }
        }
    }

    nonisolated enum FileFormat: Equatable {
        case missing
        case empty
        case plaintextSQLite
        case encryptedOrUnknown
    }

    nonisolated struct FileIdentity: Codable, Equatable, Sendable {
        let device: UInt64
        let inode: UInt64
        let linkCount: UInt64
    }

    nonisolated struct InspectedPathState: Equatable {
        let format: FileFormat
        let identity: FileIdentity?

        static let missing = InspectedPathState(format: .missing, identity: nil)
    }

    nonisolated struct OpenedConnection {
        let handle: OpaquePointer
        let cipherVersion: String
    }

    /// SQLCipher accepts either Chronicle's random device key or a user-held
    /// passphrase. Device archives continue to use raw 256-bit material; the
    /// passphrase form is reserved for portable archives so SQLCipher can use
    /// its own per-file salt and KDF.
    nonisolated enum KeyMaterial {
        case raw(Data)
        case passphrase(String)
    }

    nonisolated private struct CrossDirectoryMigrationReceipt: Codable, Equatable {
        let version: Int
        let migrationID: String
        let sourcePath: String
        let destinationPath: String
        let sourceDevice: UInt64
        let sourceInode: UInt64
    }

    nonisolated private final class LoadedCrossDirectoryMigrationReceipt {
        let receipt: CrossDirectoryMigrationReceipt
        let receiptURL: URL
        let receiptIdentity: FileIdentity
        let receiptData: Data
        let descriptor: Int32

        init(
            receipt: CrossDirectoryMigrationReceipt,
            receiptURL: URL,
            receiptIdentity: FileIdentity,
            receiptData: Data,
            descriptor: Int32
        ) {
            self.receipt = receipt
            self.receiptURL = receiptURL
            self.receiptIdentity = receiptIdentity
            self.receiptData = receiptData
            self.descriptor = descriptor
        }

        deinit {
            Darwin.close(descriptor)
        }
    }

    nonisolated private struct HeldMigrationProcessLock {
        let databaseURL: URL
        let descriptor: Int32
    }

    nonisolated private struct InPlaceMigrationReceipt: Codable, Equatable {
        let version: Int
        let migrationID: String
        let databasePath: String
        let originalIdentity: FileIdentity
        let candidateIdentity: FileIdentity
        let backupIdentity: FileIdentity
    }

    nonisolated private struct PortableRestoreArtifact: Codable, Equatable {
        let role: String
        let originalPath: String
        let recoveryPath: String
        let identity: FileIdentity
    }

    nonisolated enum PortableRestoreOrigin: String, Codable, Equatable {
        case knownHealthyReplacement
        case unavailableRecovery
    }

    nonisolated private struct PortableRestoreReceipt: Codable, Equatable {
        let version: Int
        let transactionID: String
        let databasePath: String
        let candidatePath: String
        let candidateIdentity: FileIdentity
        // Version 2 receipts bind the post-materialization encrypted bytes and
        // the random identity stored inside that exact candidate. The digest
        // protects the short commit transaction; the installation identifier
        // remains stable across later user writes and is therefore the durable
        // authority for selecting one completed manifest after many restores.
        let candidateSHA256: String?
        let candidateInstallationID: String?
        // Version 3 healthy-replacement receipts also attest the exact archive
        // that was healthy immediately before the swap. The retained inode is
        // not sufficient on its own: these bindings let automatic rollback
        // prove that the restored canonical bytes still represent that archive.
        // Unavailable recovery cannot make this claim and leaves both nil.
        let originalPrimarySHA256: String?
        let originalPrimaryInstallationID: String?
        let originalPrimary: PortableRestoreArtifact?
        let retainedArtifacts: [PortableRestoreArtifact]
        let keyPlan: PortableRestoreKeyDescriptor
        // Optional keeps in-flight receipts from earlier Draft builds
        // decodable. Missing provenance is treated conservatively as an
        // unavailable recovery whose retained originals must not be deleted.
        let origin: PortableRestoreOrigin?
    }

    nonisolated private enum PortableRestoreValidationPhase: String, CaseIterable {
        case pending
        case active
        case passed
        case rolledBack = "rolled-back"
    }

    nonisolated private enum PortableRestoreValidationEntryKind: Equatable {
        case phase(PortableRestoreValidationPhase)
        case rollback
    }

    nonisolated private struct PortableRestoreValidationEntry {
        let transactionID: String
        let kind: PortableRestoreValidationEntryKind
        let url: URL
    }

    nonisolated private struct ValidatedPortableRestoreRollbackTerminal {
        let transactionID: String
        let originalPrimaryIdentity: FileIdentity
        let originalPrimaryInstallationID: String
    }

    /// Immutable, non-secret authority for the one launch in which a newly
    /// installed healthy replacement is allowed to become user-visible. The
    /// file's name, not mutable JSON, advances through the four phases.
    nonisolated private struct PortableRestoreValidationControl: Codable, Equatable {
        let version: Int
        let transactionID: String
        let databasePath: String
        let manifestPath: String
        let manifestIdentity: FileIdentity
        let manifestSHA256: String
        let candidatePath: String
        let candidateIdentity: FileIdentity
        let candidateInstallationID: String
        let originalPrimary: PortableRestoreArtifact
        let originalPrimarySHA256: String
        let originalPrimaryInstallationID: String
        let keyPlan: PortableRestoreKeyDescriptor
    }

    /// Written before any side file produced by the failed candidate is moved.
    /// It makes the multi-file quarantine restartable without ever presenting a
    /// candidate WAL or journal beside the restored original primary.
    nonisolated private struct PortableRestoreValidationRollbackReceipt: Codable, Equatable {
        let version: Int
        let transactionID: String
        let databasePath: String
        let manifestIdentity: FileIdentity
        let manifestSHA256: String
        let validationControlIdentity: FileIdentity
        let validationControlSHA256: String
        let candidateSidecars: [PortableRestoreArtifact]
    }

    /// Pre-commit portable recovery is intentionally split across two
    /// immutable control files. The singleton staging receipt is installed
    /// before any candidate or Keychain mutation and therefore also acts as
    /// the cross-process preparation mutex. The candidate claim is installed
    /// only after a secure seed leaf has been created and binds that exact
    /// inode before it may be truncated into SQLite pages.
    nonisolated private struct PortableRestoreStagingReceipt: Codable, Equatable {
        let version: Int
        let transactionID: String
        let databasePath: String
        let databaseParentDevice: UInt64
        let databaseParentInode: UInt64
        let candidatePath: String
        let candidateSeedSHA256: String
        let keyPlan: PortableRestoreKeyDescriptor
    }

    nonisolated private struct PortableRestoreCandidateClaim: Codable, Equatable {
        let version: Int
        let transactionID: String
        let databasePath: String
        let candidatePath: String
        let stagingReceiptIdentity: FileIdentity
        let stagingReceiptSHA256: String
        let candidateIdentity: FileIdentity
        let candidateSeedSHA256: String
    }

    nonisolated struct PortableRestoreStagingPlan: Equatable {
        let transactionID: String
        let candidateURL: URL
        let candidateSeed: Data
        let stagingReceiptIdentity: FileIdentity
        let stagingReceiptSHA256: String
        let keyPlan: PortableRestoreKeyDescriptor
    }

    nonisolated struct PortableRestoreStagingCandidate: Equatable {
        let transactionID: String
        let candidateURL: URL
        let candidateIdentity: FileIdentity
        let candidateSeedSHA256: String
    }

    nonisolated struct PortableRestoreCandidateContent: Equatable, Sendable {
        let identity: FileIdentity
        let encryptedSHA256: String
        let installationID: String
    }

    nonisolated final class PortableRestoreValidationLease: @unchecked Sendable {
        let transactionID: String
        fileprivate let manifestURL: URL
        fileprivate let manifestIdentity: FileIdentity
        fileprivate let manifestSHA256: String
        fileprivate let activeControlURL: URL
        fileprivate let activeControlIdentity: FileIdentity
        fileprivate let activeControlSHA256: String

        fileprivate init(
            transactionID: String,
            manifestURL: URL,
            manifestIdentity: FileIdentity,
            manifestSHA256: String,
            activeControlURL: URL,
            activeControlIdentity: FileIdentity,
            activeControlSHA256: String
        ) {
            self.transactionID = transactionID
            self.manifestURL = manifestURL
            self.manifestIdentity = manifestIdentity
            self.manifestSHA256 = manifestSHA256
            self.activeControlURL = activeControlURL
            self.activeControlIdentity = activeControlIdentity
            self.activeControlSHA256 = activeControlSHA256
        }
    }

    nonisolated enum PortableRestoreValidationStartResult {
        case none
        case validate(PortableRestoreValidationLease)
        case rolledBack(transactionID: String)
    }

    nonisolated private final class LoadedPortableRestoreReceipt: @unchecked Sendable {
        let receipt: PortableRestoreReceipt
        let receiptURL: URL
        let receiptIdentity: FileIdentity
        let receiptData: Data
        let descriptor: Int32

        init(
            receipt: PortableRestoreReceipt,
            receiptURL: URL,
            receiptIdentity: FileIdentity,
            receiptData: Data,
            descriptor: Int32
        ) {
            self.receipt = receipt
            self.receiptURL = receiptURL
            self.receiptIdentity = receiptIdentity
            self.receiptData = receiptData
            self.descriptor = descriptor
        }

        deinit { Darwin.close(descriptor) }
    }

    nonisolated private final class LoadedPortableRestoreValidationControl: @unchecked Sendable {
        let control: PortableRestoreValidationControl
        let phase: PortableRestoreValidationPhase
        let url: URL
        let identity: FileIdentity
        let data: Data
        let descriptor: Int32

        init(
            control: PortableRestoreValidationControl,
            phase: PortableRestoreValidationPhase,
            url: URL,
            identity: FileIdentity,
            data: Data,
            descriptor: Int32
        ) {
            self.control = control
            self.phase = phase
            self.url = url
            self.identity = identity
            self.data = data
            self.descriptor = descriptor
        }

        deinit { Darwin.close(descriptor) }
    }

    nonisolated private final class LoadedPortableRestoreValidationRollbackReceipt: @unchecked Sendable {
        let receipt: PortableRestoreValidationRollbackReceipt
        let url: URL
        let identity: FileIdentity
        let data: Data
        let descriptor: Int32

        init(
            receipt: PortableRestoreValidationRollbackReceipt,
            url: URL,
            identity: FileIdentity,
            data: Data,
            descriptor: Int32
        ) {
            self.receipt = receipt
            self.url = url
            self.identity = identity
            self.data = data
            self.descriptor = descriptor
        }

        deinit { Darwin.close(descriptor) }
    }

    nonisolated private final class LoadedPortableRestoreStagingReceipt: @unchecked Sendable {
        let receipt: PortableRestoreStagingReceipt
        let receiptURL: URL
        let receiptIdentity: FileIdentity
        let receiptData: Data
        let receiptSHA256: String
        let descriptor: Int32

        init(
            receipt: PortableRestoreStagingReceipt,
            receiptURL: URL,
            receiptIdentity: FileIdentity,
            receiptData: Data,
            receiptSHA256: String,
            descriptor: Int32
        ) {
            self.receipt = receipt
            self.receiptURL = receiptURL
            self.receiptIdentity = receiptIdentity
            self.receiptData = receiptData
            self.receiptSHA256 = receiptSHA256
            self.descriptor = descriptor
        }

        deinit { Darwin.close(descriptor) }
    }

    nonisolated private final class LoadedPortableRestoreCandidateClaim: @unchecked Sendable {
        let claim: PortableRestoreCandidateClaim
        let claimURL: URL
        let claimIdentity: FileIdentity
        let claimData: Data
        let descriptor: Int32

        init(
            claim: PortableRestoreCandidateClaim,
            claimURL: URL,
            claimIdentity: FileIdentity,
            claimData: Data,
            descriptor: Int32
        ) {
            self.claim = claim
            self.claimURL = claimURL
            self.claimIdentity = claimIdentity
            self.claimData = claimData
            self.descriptor = descriptor
        }

        deinit { Darwin.close(descriptor) }
    }

    nonisolated private struct LoadedInPlaceMigrationReceipt {
        let receipt: InPlaceMigrationReceipt
        let receiptURL: URL
        let receiptIdentity: FileIdentity
        let candidateURL: URL
        let backupURL: URL
    }

    nonisolated private struct ConditionalInstallResult {
        let displacedURL: URL?
        let displacedIdentity: FileIdentity?
    }

    nonisolated private struct WipePrimaryExpectation {
        let url: URL
        let state: InspectedPathState
    }

    nonisolated private struct WipeQuarantine {
        let url: URL
        let identity: FileIdentity
        let requiresSingleLink: Bool
    }

    nonisolated private struct WipeEntryExpectation {
        let url: URL
        let device: UInt64
        let inode: UInt64
        let linkCount: UInt64
        let fileType: mode_t
    }

    nonisolated struct ArchiveWipeTargetBinding: Codable, Equatable, Sendable {
        let databasePath: String
        let parentPath: String
        let parentDevice: UInt64?
        let parentInode: UInt64?

        var databaseURL: URL {
            URL(fileURLWithPath: databasePath)
        }

        var parentWasPresent: Bool {
            parentDevice != nil && parentInode != nil
        }
    }

    nonisolated struct ArchiveWipeIntentPlan: Equatable, Sendable {
        let markerData: Data
        let targetBindings: [ArchiveWipeTargetBinding]
    }

    nonisolated private struct ArchiveWipeIntentReceipt: Codable, Equatable {
        let version: Int
        let transactionID: String
        let canonicalDatabasePath: String
        let targets: [ArchiveWipeTargetBinding]
    }

    nonisolated fileprivate struct TrustedDirectoryHandle {
        let descriptor: Int32
        let canonicalPath: String
        let device: dev_t
        let inode: ino_t
    }

    nonisolated fileprivate struct TrustedPathParent {
        let descriptor: Int32
        let leafName: String
        let canonicalParentPath: String
        let device: dev_t
        let inode: ino_t

        var canonicalPath: String {
            URL(fileURLWithPath: canonicalParentPath, isDirectory: true)
                .appendingPathComponent(leafName)
                .path
        }
    }

    nonisolated private struct SQLiteOpenTarget {
        let path: String
        let parentURL: URL
        let leafName: String
        let parentDevice: dev_t
        let parentInode: ino_t
    }

    nonisolated private static let plaintextHeader = Data("SQLite format 3\0".utf8)
    nonisolated private static let migrationBusyTimeoutMillis: Int32 = 5_000
    nonisolated private static let crossDirectoryMigrationReceiptVersion = 1
    nonisolated private static let crossDirectoryMigrationMarkerTable = "ChronicleCrossDirectoryMigration"
    nonisolated private static let inPlaceMigrationReceiptVersion = 1
    nonisolated private static let archiveWipeIntentReceiptVersion = 1
    nonisolated private static let portableArchiveFormatVersion: Int64 = 1
    nonisolated private static let portableArchiveMetadataTable = "ChroniclePortableArchiveMetadata"
    nonisolated static let archiveContentIdentityTable = "ChronicleArchiveContentIdentity"
    nonisolated static let archiveContentTrackedTables = [
        "Activities",
        "ActivitySplitAliases",
        "AppMappings",
        "ExportRecords",
        "Markers",
        "MarkerSpans",
        "RawEvents",
        "ReviewSnapshotBlocks",
        "ReviewSnapshotNotes",
        "ReviewSnapshots",
        "Rules",
        "Tags",
        "WorkBlockEvidence",
        "WorkBlockOverrides",
        "WorkBlockStructuralEdits",
        "WorkBlocks",
    ]
    nonisolated private static let portableRestoreContentBindingVersion = 2
    nonisolated private static let portableRestoreReceiptVersion = 3
    nonisolated private static let portableRestoreStagingVersion = 1
    nonisolated private static let portableRestoreValidationVersion = 1
    nonisolated private static let portableRestoreCandidateSeedLength = 32
    nonisolated private static let portableRestoreMarkerTable = "ChroniclePortableRestoreTransaction"
    nonisolated private static let supportedSchemaMigrationIDs: Set<String> = [
        "2026_01_add_bundle_id",
        "2026_02_raw_events",
        "2026_03_effective_tag_columns",
        "2026_04_rules_match_bundle_id",
        "2026_05_app_mappings_tagging_mode",
        "2026_06_review_domain",
        "2026_07_review_revision_leaf",
        "2026_08_export_history",
        "2026_09_review_snapshot_tag_name",
        "2026_10_activity_split_aliases",
        "2026_11_work_block_structural_edits",
        "2026_12_archive_content_identity",
        "2026_13_review_snapshot_notes",
    ]

    /// Opens the stable per-archive lock inode used by every current Chronicle process.
    /// Shared holders cover preparation, migration, and the complete SQLCipher handle lifetime;
    /// wipe must replace its own shared holder with a nonblocking exclusive holder first.
    nonisolated static func acquireArchiveLifecycleLock(
        for databaseURL: URL,
        mode: ArchiveLifecycleLock.Mode,
        trustedRoots: TrustedPathScope
    ) throws -> ArchiveLifecycleLock {
        let lockURL = archiveLifecycleLockURL(for: databaseURL)
        guard let parent = try openTrustedPathParent(of: lockURL, trustedRoots: trustedRoots) else {
            throw DatabaseError.openFailed("The archive lifecycle-lock parent does not exist.")
        }
        defer { Darwin.close(parent.descriptor) }
        let descriptor = parent.leafName.withCString { name in
            Darwin.openat(
                parent.descriptor,
                name,
                O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC,
                S_IRUSR | S_IWUSR
            )
        }
        guard descriptor >= 0 else {
            throw DatabaseError.openFailed(
                "Could not open the archive lifecycle lock: \(String(cString: strerror(errno)))"
            )
        }

        var metadata = stat()
        guard Darwin.fstat(descriptor, &metadata) == 0,
              metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              metadata.st_nlink == 1 else {
            let detail = String(cString: strerror(errno))
            Darwin.close(descriptor)
            throw DatabaseError.openFailed(
                "The archive lifecycle lock is not a regular file: \(detail)"
            )
        }
        guard Darwin.fchmod(descriptor, S_IRUSR | S_IWUSR) == 0 else {
            let detail = String(cString: strerror(errno))
            Darwin.close(descriptor)
            throw DatabaseError.openFailed(
                "Could not secure the archive lifecycle lock: \(detail)"
            )
        }

        let lockResult: Int32
        switch mode {
        case .shared:
            lockResult = ChronicleFileLockSharedNonBlocking(descriptor)
        case .exclusive:
            lockResult = ChronicleFileLockExclusiveNonBlocking(descriptor)
        }
        guard lockResult == 0 else {
            let lockError = errno
            Darwin.close(descriptor)
            if lockError == EWOULDBLOCK || lockError == EAGAIN {
                throw DatabaseError.archiveInUse
            }
            throw DatabaseError.openFailed(
                "Could not acquire the archive lifecycle lock: \(String(cString: strerror(lockError)))"
            )
        }
        do {
            try validateLockDescriptor(
                descriptor,
                at: lockURL,
                trustedRoots: trustedRoots,
                label: "archive lifecycle"
            )
            return ArchiveLifecycleLock(descriptor: descriptor, mode: mode)
        } catch {
            _ = ChronicleFileUnlock(descriptor)
            _ = Darwin.close(descriptor)
            throw error
        }
    }

    nonisolated static func validateArchiveLifecycleLock(
        _ lock: ArchiveLifecycleLock,
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        try validateLockDescriptor(
            lock.descriptor,
            at: archiveLifecycleLockURL(for: databaseURL),
            trustedRoots: trustedRoots,
            label: "archive lifecycle"
        )
    }

    nonisolated static func fileFormat(
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws -> FileFormat {
        try inspectPathState(at: url, trustedRoots: trustedRoots).format
    }

    /// Inspects the database through an opened descriptor and returns the exact leaf identity
    /// that later open/install code must continue to observe. A format enum alone is not a safe
    /// authorization because the pathname can be rebound while Keychain or migration work runs.
    nonisolated static func inspectPathState(
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws -> InspectedPathState {
        guard let pathMetadata = try pathEntryMetadata(at: url, trustedRoots: trustedRoots) else {
            return .missing
        }
        guard pathMetadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            throw DatabaseError.migrationFailed(
                "Refusing to inspect a database path that is not a regular file."
            )
        }

        guard let parent = try openTrustedPathParent(of: url, trustedRoots: trustedRoots) else {
            return .missing
        }
        defer { Darwin.close(parent.descriptor) }
        let descriptor = parent.leafName.withCString { name -> Int32 in
            Darwin.openat(
                parent.descriptor,
                name,
                O_RDONLY | O_NOFOLLOW | O_CLOEXEC
            )
        }
        guard descriptor >= 0 else {
            throw DatabaseError.openFailed(
                "Could not inspect the database file without following links: \(String(cString: strerror(errno)))"
            )
        }
        defer { Darwin.close(descriptor) }

        var openedMetadata = stat()
        guard Darwin.fstat(descriptor, &openedMetadata) == 0,
              openedMetadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              openedMetadata.st_dev == pathMetadata.st_dev,
              openedMetadata.st_ino == pathMetadata.st_ino else {
            throw DatabaseError.openFailed(
                "The database path changed while its file format was being inspected."
            )
        }

        var buffer = [UInt8](repeating: 0, count: plaintextHeader.count)
        let bytesRead = buffer.withUnsafeMutableBytes { bytes -> Int in
            Darwin.read(descriptor, bytes.baseAddress, bytes.count)
        }
        guard bytesRead >= 0 else {
            throw DatabaseError.openFailed(
                "Could not inspect the database header: \(String(cString: strerror(errno)))"
            )
        }
        let prefix = Data(buffer.prefix(bytesRead))

        let identity = FileIdentity(
            device: UInt64(openedMetadata.st_dev),
            inode: UInt64(openedMetadata.st_ino),
            linkCount: UInt64(openedMetadata.st_nlink)
        )

        if prefix.isEmpty {
            return InspectedPathState(format: .empty, identity: identity)
        }
        if prefix == plaintextHeader {
            guard identity.linkCount == 1 else {
                throw DatabaseError.migrationFailed(
                    "Refusing to migrate or wipe a hard-linked plaintext database."
                )
            }
            return InspectedPathState(format: .plaintextSQLite, identity: identity)
        }
        return InspectedPathState(format: .encryptedOrUnknown, identity: identity)
    }

    nonisolated static func openEncryptedDatabase(
        at url: URL,
        key: Data,
        createIfMissing: Bool = true,
        expectedPathState: InspectedPathState? = nil,
        afterSecureLeafCreated: ((FileIdentity) throws -> Void)? = nil,
        beforeSQLiteOpen: (() throws -> Void)? = nil,
        reconcilePendingInPlaceMigrationArtifacts: Bool = true,
        trustedRoots: TrustedPathScope
    ) throws -> OpenedConnection {
        try openEncryptedDatabase(
            at: url,
            keyMaterial: .raw(key),
            createIfMissing: createIfMissing,
            expectedPathState: expectedPathState,
            afterSecureLeafCreated: afterSecureLeafCreated,
            beforeSQLiteOpen: beforeSQLiteOpen,
            reconcilePendingInPlaceMigrationArtifacts: reconcilePendingInPlaceMigrationArtifacts,
            trustedRoots: trustedRoots
        )
    }

    nonisolated static func openEncryptedDatabase(
        at url: URL,
        keyMaterial: KeyMaterial,
        createIfMissing: Bool = true,
        expectedPathState: InspectedPathState? = nil,
        afterSecureLeafCreated: ((FileIdentity) throws -> Void)? = nil,
        beforeSQLiteOpen: (() throws -> Void)? = nil,
        reconcilePendingInPlaceMigrationArtifacts: Bool = false,
        readOnly: Bool = false,
        trustedRoots: TrustedPathScope
    ) throws -> OpenedConnection {
        guard !readOnly || !createIfMissing else {
            throw DatabaseError.openFailed(
                "A read-only encrypted database open cannot create a missing archive."
            )
        }
        if reconcilePendingInPlaceMigrationArtifacts,
           try !migrationArtifactURLs(for: url, trustedRoots: trustedRoots).isEmpty {
            guard case .raw(let migrationKey) = keyMaterial else {
                throw DatabaseError.migrationFailed(
                    "Portable archive keys cannot authorize device-archive migration recovery."
                )
            }
            let processLock = try acquireMigrationProcessLock(
                for: url,
                trustedRoots: trustedRoots
            )
            defer {
                _ = ChronicleFileUnlock(processLock)
                Darwin.close(processLock)
            }
            try reconcilePendingInPlaceMigration(
                for: url,
                key: migrationKey,
                trustedRoots: trustedRoots
            )
        }
        var pathState: InspectedPathState
        if let expectedPathState {
            pathState = expectedPathState
        } else {
            pathState = try inspectPathState(at: url, trustedRoots: trustedRoots)
        }
        if pathState.format == .missing {
            guard createIfMissing else {
                throw DatabaseError.openFailed("The encrypted database does not exist.")
            }
            guard try migrationArtifactURLs(
                for: url,
                trustedRoots: trustedRoots
            ).isEmpty else {
                throw DatabaseError.openFailed(
                    "The canonical database is missing while unverified migration artifacts remain; no empty replacement was created."
                )
            }
            // SQLite's CREATE flag can open a file that raced into the pathname. Materialize the
            // empty leaf with openat(O_EXCL) first, bind its identity, then use a no-create open.
            // Recheck sidecars at the same creation boundary as a final lower-level defense for
            // callers that do not pass through DatabaseService's post-key-lookup validation.
            try requireNoCanonicalDatabaseSidecars(for: url, trustedRoots: trustedRoots)
            try createSecureEmptyFile(at: url, trustedRoots: trustedRoots)
            pathState = try inspectPathState(at: url, trustedRoots: trustedRoots)
            guard pathState.format == .empty, pathState.identity != nil else {
                throw DatabaseError.openFailed(
                    "The securely created database leaf changed before SQLite could open it."
                )
            }
            if let createdIdentity = pathState.identity {
                try afterSecureLeafCreated?(createdIdentity)
            }
        } else {
            try requirePathState(pathState, at: url, trustedRoots: trustedRoots)
        }

        var connection: OpaquePointer?
        let accessFlag = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE
        let flags = accessFlag | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW
        let openTarget = try sqliteOpenTarget(for: url, trustedRoots: trustedRoots)
        try beforeSQLiteOpen?()

        let openResult = sqlite3_open_v2(
            openTarget.path,
            &connection,
            flags,
            nil
        )
        guard openResult == SQLITE_OK, let connection else {
            let message = sqliteMessage(connection)
            sqlite3_close(connection)
            throw DatabaseError.openFailed(message)
        }

        do {
            if let expectedIdentity = pathState.identity {
                try requireOpenedDatabaseBinding(
                    connection,
                    target: openTarget,
                    expected: expectedIdentity,
                    trustedRoots: trustedRoots
                )
            }
            // SQLCipher requires keying to be the first operation on a newly opened handle.
            try applyKey(keyMaterial, to: connection)
            // Confirm that the linked implementation is SQLCipher before reading any schema page.
            let cipherVersion = try requireCipherVersion(on: connection)
            sqlite3_busy_timeout(connection, DatabaseService.busyTimeoutMillis)
            _ = try scalarInt64(on: connection, sql: "SELECT count(*) FROM sqlite_master;")
            if let expectedIdentity = pathState.identity {
                try requireOpenedDatabaseBinding(
                    connection,
                    target: openTarget,
                    expected: expectedIdentity,
                    trustedRoots: trustedRoots
                )
            }
            return OpenedConnection(handle: connection, cipherVersion: cipherVersion)
        } catch {
            sqlite3_close(connection)
            throw error
        }
    }

    nonisolated static func migratePlaintextDatabaseInPlace(
        at databaseURL: URL,
        key: Data,
        fileSynchronizer: ((URL) throws -> Void)? = nil,
        directorySynchronizer: ((URL) throws -> Void)? = nil,
        afterReceiptBeforeInstall: (() throws -> Void)? = nil,
        afterDestinationQuarantineBeforeInstall: (() throws -> Void)? = nil,
        trustedRoots: TrustedPathScope
    ) throws {
        // Serialize before inspecting or opening the canonical path. The caller may have observed
        // plaintext before a peer installed the encrypted replacement, and opening first could
        // retain a stale plaintext inode that must never be allowed to replace the peer's archive.
        let processLock = try acquireMigrationProcessLock(for: databaseURL, trustedRoots: trustedRoots)
        defer {
            _ = ChronicleFileUnlock(processLock)
            Darwin.close(processLock)
        }

        // A receipt is written before the atomic install boundary. Reconcile it while holding the
        // same process lock so a restart either finishes a committed swap or discards a verified
        // pre-swap candidate; it must never infer ownership from a filename prefix alone.
        try reconcilePendingInPlaceMigration(
            for: databaseURL,
            key: key,
            trustedRoots: trustedRoots
        )

        switch try fileFormat(at: databaseURL, trustedRoots: trustedRoots) {
        case .plaintextSQLite:
            break
        case .encryptedOrUnknown:
            // A serialized peer may have completed the same migration after the caller observed
            // plaintext. Prove that the canonical archive is valid for this key before treating
            // the operation as an idempotent success.
            try verifyEncryptedDatabase(at: databaseURL, key: key, trustedRoots: trustedRoots)
            return
        case .missing:
            throw DatabaseError.migrationFailed(
                "The plaintext source disappeared before migration could begin."
            )
        case .empty:
            throw DatabaseError.migrationFailed(
                "The plaintext source became empty before migration could begin."
            )
        }

        let directory = databaseURL.deletingLastPathComponent()
        let nonce = UUID().uuidString
        let temporaryURL = directory.appendingPathComponent(
            ".\(databaseURL.lastPathComponent).sqlcipher-migration-\(nonce)"
        )
        let backupURL = directory.appendingPathComponent(
            ".\(databaseURL.lastPathComponent).plaintext-backup-\(nonce)"
        )
        let receiptURL = inPlaceMigrationReceiptURL(
            for: databaseURL,
            migrationID: nonce
        )
        let synchronizeMigrationFile = fileSynchronizer ?? { url in
            try synchronizeFile(at: url, trustedRoots: trustedRoots)
        }
        let synchronizeMigrationDirectory = directorySynchronizer ?? { url in
            try synchronizeDirectory(at: url, trustedRoots: trustedRoots)
        }

        var source: OpaquePointer?
        var retainedCandidateDescriptor: Int32?
        var verifiedCandidateIdentity: FileIdentity?
        var durableReceiptIdentity: FileIdentity?
        var preserveCandidateForInterruptedInstall = false
        defer {
            sqlite3_close(source)
            if let retainedCandidateDescriptor {
                Darwin.close(retainedCandidateDescriptor)
            }
            // Only remove the exact verified candidate. If a hook rebound the UUID pathname,
            // preserve the unowned replacement and the plaintext recovery copy fail-closed.
            if let verifiedCandidateIdentity,
               durableReceiptIdentity == nil,
               !preserveCandidateForInterruptedInstall {
                try? unlinkTrustedRegularFile(
                    at: temporaryURL,
                    expectedIdentity: verifiedCandidateIdentity,
                    trustedRoots: trustedRoots
                )
            }
        }

        source = try openPlaintextDatabase(
            at: databaseURL,
            readOnly: false,
            trustedRoots: trustedRoots
        )
        guard let lockedSource = source else {
            throw DatabaseError.migrationFailed("The plaintext database handle was unavailable.")
        }

        let lockedSourceIdentity = try requireLockedPlaintextSourceIdentity(
            on: lockedSource,
            at: databaseURL,
            trustedRoots: trustedRoots
        )
        try acquireExclusivePlaintextLifecycleLock(on: lockedSource)
        _ = try requireLockedPlaintextSourceIdentity(
            on: lockedSource,
            at: databaseURL,
            expected: lockedSourceIdentity,
            trustedRoots: trustedRoots
        )
        do {
            try copyRegularFile(from: databaseURL, to: backupURL, trustedRoots: trustedRoots)
            try setOwnerOnlyPermissions(at: backupURL, trustedRoots: trustedRoots)
        } catch {
            throw DatabaseError.migrationFailed("Could not create a recoverable plaintext backup: \(error.localizedDescription)")
        }
        let backupIdentity = try regularFileIdentity(
            at: backupURL,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )

        try exportPlaintextDatabase(from: lockedSource, to: temporaryURL, key: key, trustedRoots: trustedRoots)
        let retainedCandidate = try openRetainedRegularFile(
            at: temporaryURL,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        retainedCandidateDescriptor = retainedCandidate.descriptor
        verifiedCandidateIdentity = retainedCandidate.identity
        try verifyEncryptedDatabase(at: temporaryURL, key: key, trustedRoots: trustedRoots)
        try requirePathIdentity(
            at: temporaryURL,
            expected: retainedCandidate.identity,
            trustedRoots: trustedRoots
        )
        try setOwnerOnlyPermissions(at: temporaryURL, trustedRoots: trustedRoots)
        try synchronizeMigrationFile(temporaryURL)
        try requirePathIdentity(
            at: temporaryURL,
            expected: retainedCandidate.identity,
            trustedRoots: trustedRoots
        )
        try validateMigrationProcessLock(processLock, for: databaseURL, trustedRoots: trustedRoots)
        _ = try requireLockedPlaintextSourceIdentity(
            on: lockedSource,
            at: databaseURL,
            expected: lockedSourceIdentity,
            trustedRoots: trustedRoots
        )
        try validateTrustedDatabaseParentsStillNamed(
            [databaseURL],
            trustedRoots: trustedRoots
        )

        let receipt = InPlaceMigrationReceipt(
            version: inPlaceMigrationReceiptVersion,
            migrationID: nonce,
            databasePath: databaseURL.standardizedFileURL.path,
            originalIdentity: lockedSourceIdentity,
            candidateIdentity: retainedCandidate.identity,
            backupIdentity: backupIdentity
        )
        durableReceiptIdentity = try writeInPlaceMigrationReceipt(
            receipt,
            to: receiptURL,
            trustedRoots: trustedRoots
        )
        try afterReceiptBeforeInstall?()

        // WAL contents were consolidated before the exclusive lock was retained. Sidecars from
        // the old plaintext database must not be left next to the replacement database.
        try removeSidecars(for: databaseURL, trustedRoots: trustedRoots)
        _ = try requireLockedPlaintextSourceIdentity(
            on: lockedSource,
            at: databaseURL,
            expected: lockedSourceIdentity,
            trustedRoots: trustedRoots
        )
        let installation = try conditionallyInstallVerifiedFile(
            at: databaseURL,
            with: temporaryURL,
            expectedSourceIdentity: retainedCandidate.identity,
            expectedDestinationIdentity: lockedSourceIdentity,
            atomicallySwapExistingDestination: true,
            afterDestinationQuarantineBeforeInstall: {
                do {
                    try afterDestinationQuarantineBeforeInstall?()
                } catch {
                    // A throwing test hook models termination immediately after the atomic swap.
                    // Keep the receipt and both recovery inodes named exactly as a crash would.
                    preserveCandidateForInterruptedInstall = true
                    throw error
                }
            },
            trustedRoots: trustedRoots
        )
        guard installation.displacedURL == temporaryURL,
              installation.displacedIdentity == lockedSourceIdentity else {
            throw DatabaseError.migrationFailed(
                "The plaintext source was not retained at the receipt-owned recovery path."
            )
        }
        try requirePathIdentity(
            at: databaseURL,
            expected: retainedCandidate.identity,
            trustedRoots: trustedRoots
        )
        try verifyEncryptedDatabase(at: databaseURL, key: key, trustedRoots: trustedRoots)
        try requirePathIdentity(
            at: databaseURL,
            expected: retainedCandidate.identity,
            trustedRoots: trustedRoots
        )
        try synchronizeMigrationDirectory(directory)
        try requirePathIdentity(
            at: databaseURL,
            expected: retainedCandidate.identity,
            trustedRoots: trustedRoots
        )
        try validateMigrationProcessLock(processLock, for: databaseURL, trustedRoots: trustedRoots)
        try validateTrustedDatabaseParentsStillNamed(
            [databaseURL],
            trustedRoots: trustedRoots
        )
        // The installed path is now the retained, integrity-checked candidate and the directory
        // entry is durable. Validate the complete receipt-owned set before deleting any member,
        // then remove the receipt last so an interrupted cleanup remains restartable.
        let loadedReceipt = try loadSoleInPlaceMigrationReceipt(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard loadedReceipt.receipt == receipt,
              loadedReceipt.receiptIdentity == durableReceiptIdentity else {
            throw DatabaseError.migrationFailed(
                "The durable in-place migration receipt changed before cleanup."
            )
        }
        try removeInstalledInPlaceMigrationArtifacts(
            loadedReceipt,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        durableReceiptIdentity = nil
        sqlite3_close(lockedSource)
        source = nil
        try synchronizeMigrationDirectory(directory)
    }

    nonisolated static func migratePlaintextDatabase(
        from sourceURL: URL,
        to destinationURL: URL,
        key: Data,
        busyTimeoutMillis: Int32 = migrationBusyTimeoutMillis,
        beforeLegacySourceRemoval: (() throws -> Void)? = nil,
        afterLegacySourceRevalidationBeforeQuarantine: (() throws -> Void)? = nil,
        beforeLegacyRemnantCleanup: (() throws -> Void)? = nil,
        beforeFinalReceiptRemoval: (() throws -> Void)? = nil,
        beforeDestinationInstall: (() throws -> Void)? = nil,
        beforeNoLegacyRemnantsReturn: (() throws -> Void)? = nil,
        afterInitialLockValidationBeforeRecovery: (() throws -> Void)? = nil,
        afterReceiptOpenBeforeRead: (() throws -> Void)? = nil,
        afterReceiptReadBeforeValidation: (() throws -> Void)? = nil,
        beforeReceiptQuarantine: (() throws -> Void)? = nil,
        afterReceiptQuarantineBeforeFinalScan: (() throws -> Void)? = nil,
        trustedRoots: TrustedPathScope
    ) throws {
        guard try fileFormat(at: sourceURL, trustedRoots: trustedRoots) == .plaintextSQLite else {
            throw DatabaseError.migrationFailed("The source database is not a recognized plaintext SQLite database.")
        }
        try reconcileCrossDirectoryPlaintextMigration(
            from: sourceURL,
            to: destinationURL,
            key: key,
            busyTimeoutMillis: busyTimeoutMillis,
            beforeLegacySourceRemoval: beforeLegacySourceRemoval,
            afterLegacySourceRevalidationBeforeQuarantine: afterLegacySourceRevalidationBeforeQuarantine,
            beforeLegacyRemnantCleanup: beforeLegacyRemnantCleanup,
            beforeFinalReceiptRemoval: beforeFinalReceiptRemoval,
            beforeDestinationInstall: beforeDestinationInstall,
            beforeNoLegacyRemnantsReturn: beforeNoLegacyRemnantsReturn,
            afterInitialLockValidationBeforeRecovery: afterInitialLockValidationBeforeRecovery,
            afterReceiptOpenBeforeRead: afterReceiptOpenBeforeRead,
            afterReceiptReadBeforeValidation: afterReceiptReadBeforeValidation,
            beforeReceiptQuarantine: beforeReceiptQuarantine,
            afterReceiptQuarantineBeforeFinalScan: afterReceiptQuarantineBeforeFinalScan,
            trustedRoots: trustedRoots
        )
    }

    nonisolated static func reconcileCrossDirectoryPlaintextMigration(
        from sourceURL: URL,
        to destinationURL: URL,
        key: Data,
        busyTimeoutMillis: Int32 = migrationBusyTimeoutMillis,
        beforeLegacySourceRemoval: (() throws -> Void)? = nil,
        afterLegacySourceRevalidationBeforeQuarantine: (() throws -> Void)? = nil,
        beforeLegacyRemnantCleanup: (() throws -> Void)? = nil,
        beforeFinalReceiptRemoval: (() throws -> Void)? = nil,
        beforeDestinationInstall: (() throws -> Void)? = nil,
        beforeNoLegacyRemnantsReturn: (() throws -> Void)? = nil,
        afterInitialLockValidationBeforeRecovery: (() throws -> Void)? = nil,
        afterReceiptOpenBeforeRead: (() throws -> Void)? = nil,
        afterReceiptReadBeforeValidation: (() throws -> Void)? = nil,
        beforeReceiptQuarantine: (() throws -> Void)? = nil,
        afterReceiptQuarantineBeforeFinalScan: (() throws -> Void)? = nil,
        trustedRoots: TrustedPathScope
    ) throws {
        try reconcileCrossDirectoryPlaintextMigration(
            from: sourceURL,
            to: destinationURL,
            keyProvider: { _ in key },
            busyTimeoutMillis: busyTimeoutMillis,
            beforeLegacySourceRemoval: beforeLegacySourceRemoval,
            afterLegacySourceRevalidationBeforeQuarantine: afterLegacySourceRevalidationBeforeQuarantine,
            beforeLegacyRemnantCleanup: beforeLegacyRemnantCleanup,
            beforeFinalReceiptRemoval: beforeFinalReceiptRemoval,
            beforeDestinationInstall: beforeDestinationInstall,
            beforeNoLegacyRemnantsReturn: beforeNoLegacyRemnantsReturn,
            afterInitialLockValidationBeforeRecovery: afterInitialLockValidationBeforeRecovery,
            afterReceiptOpenBeforeRead: afterReceiptOpenBeforeRead,
            afterReceiptReadBeforeValidation: afterReceiptReadBeforeValidation,
            beforeReceiptQuarantine: beforeReceiptQuarantine,
            afterReceiptQuarantineBeforeFinalScan: afterReceiptQuarantineBeforeFinalScan,
            trustedRoots: trustedRoots
        )
    }

    /// Reconciles the sandbox-era plaintext archive with its unsandboxed encrypted destination.
    /// A receipt is paired with a marker inside the keyed destination, so an unrelated encrypted
    /// database can never authorize plaintext deletion. Whenever the plaintext primary still
    /// exists, the source is exported again under a writer lock; this preserves rows written by an
    /// older build after a previous destination install but before cleanup completed.
    nonisolated static func reconcileCrossDirectoryPlaintextMigration(
        from sourceURL: URL,
        to destinationURL: URL,
        keyProvider: (_ createIfMissing: Bool) throws -> Data,
        busyTimeoutMillis: Int32 = migrationBusyTimeoutMillis,
        beforeLegacySourceRemoval: (() throws -> Void)? = nil,
        afterLegacySourceRevalidationBeforeQuarantine: (() throws -> Void)? = nil,
        beforeLegacyRemnantCleanup: (() throws -> Void)? = nil,
        beforeFinalReceiptRemoval: (() throws -> Void)? = nil,
        beforeDestinationInstall: (() throws -> Void)? = nil,
        beforeNoLegacyRemnantsReturn: (() throws -> Void)? = nil,
        afterInitialLockValidationBeforeRecovery: (() throws -> Void)? = nil,
        afterReceiptOpenBeforeRead: (() throws -> Void)? = nil,
        afterReceiptReadBeforeValidation: (() throws -> Void)? = nil,
        beforeReceiptQuarantine: (() throws -> Void)? = nil,
        afterReceiptQuarantineBeforeFinalScan: (() throws -> Void)? = nil,
        trustedRoots: TrustedPathScope
    ) throws {
        let destinationDirectory = destinationURL.deletingLastPathComponent()
        try ensureTrustedDirectory(at: destinationDirectory, trustedRoots: trustedRoots)

        let sourceDirectory = sourceURL.deletingLastPathComponent()
        let sourceDirectoryWasPresent = try uncachedTrustedDirectoryExists(
            at: sourceDirectory,
            trustedRoots: trustedRoots
        )
        let processLocks = try acquireMigrationProcessLocks(
            for: sourceDirectoryWasPresent
                ? [sourceURL, destinationURL]
                : [destinationURL],
            trustedRoots: trustedRoots
        )
        defer {
            releaseMigrationProcessLocks(processLocks)
        }
        func validateProcessLocks() throws {
            try validateMigrationProcessLocks(processLocks, trustedRoots: trustedRoots)
            // TrustedPathScope intentionally retains directory FDs, so validating only the lock
            // leaves would still accept a self-consistent lock inside a parent directory that had
            // been renamed away. A genuinely absent legacy parent has no lock inode to retain;
            // keep that absence as an uncached named-path invariant instead of creating legacy
            // state merely to serialize a fresh install.
            if sourceDirectoryWasPresent {
                try validateTrustedDatabaseParentsStillNamed(
                    [sourceURL, destinationURL],
                    trustedRoots: trustedRoots
                )
            } else {
                try validateTrustedDatabaseParentsStillNamed(
                    [destinationURL],
                    trustedRoots: trustedRoots
                )
                try requireTrustedDirectoryStillAbsent(
                    at: sourceDirectory,
                    trustedRoots: trustedRoots
                )
            }
        }
        try validateProcessLocks()
        try afterInitialLockValidationBeforeRecovery?()

        // An initially absent legacy parent has no source lock inode that can serialize recovery
        // or migration work. Keep this path strictly observational under the destination lock:
        // any state that appears belongs to a later attempt, which can acquire both locks.
        if !sourceDirectoryWasPresent {
            try beforeNoLegacyRemnantsReturn?()
            try validateProcessLocks()
            guard try fileFormat(at: sourceURL, trustedRoots: trustedRoots) == .missing,
                  try !hasLegacyDatabaseRemnants(
                    for: sourceURL,
                    trustedRoots: trustedRoots
                  ),
                  try !hasMigrationArtifacts(
                    for: sourceURL,
                    trustedRoots: trustedRoots
                  ) else {
                throw DatabaseError.migrationFailed(
                    "Legacy migration state appeared while an absent source was being validated."
                )
            }
            try validateProcessLocks()
            return
        }

        // A crash after the primary was moved aside for identity verification must never make the
        // quarantined plaintext look like disposable support data. Restore it without replacing
        // anything at the canonical source path, then restart the ordinary export protocol.
        try recoverQuarantinedPlaintextPrimaryIfNeeded(for: sourceURL, trustedRoots: trustedRoots)
        try recoverQuarantinedCrossDirectoryMigrationReceiptIfNeeded(
            for: sourceURL,
            trustedRoots: trustedRoots
        )

        if let sourceMetadata = try pathEntryMetadata(at: sourceURL, trustedRoots: trustedRoots) {
            guard sourceMetadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
                throw DatabaseError.migrationFailed(
                    "The legacy migration source is not a regular file."
                )
            }
        }
        if let destinationMetadata = try pathEntryMetadata(at: destinationURL, trustedRoots: trustedRoots) {
            guard destinationMetadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
                throw DatabaseError.migrationFailed(
                    "The encrypted migration destination is not a regular file."
                )
            }
        }

        let receiptURL = crossDirectoryMigrationReceiptURL(for: sourceURL)
        let sourceFormat = try fileFormat(at: sourceURL, trustedRoots: trustedRoots)
        let destinationFormat = try fileFormat(at: destinationURL, trustedRoots: trustedRoots)
        let sourceHasKeyBoundRecoveryState = try hasMigrationArtifacts(
            for: sourceURL,
            trustedRoots: trustedRoots
        )
        let destinationHasKeyBoundRecoveryState = try hasMigrationArtifacts(
            for: destinationURL,
            trustedRoots: trustedRoots
        )

        if sourceFormat == .missing {
            let hasRemnants = try hasLegacyDatabaseRemnants(
                for: sourceURL,
                trustedRoots: trustedRoots
            )
            guard hasRemnants else {
                try beforeNoLegacyRemnantsReturn?()
                try validateProcessLocks()
                guard try fileFormat(at: sourceURL, trustedRoots: trustedRoots) == .missing,
                      try !hasLegacyDatabaseRemnants(
                        for: sourceURL,
                        trustedRoots: trustedRoots
                      ),
                      try !hasMigrationArtifacts(
                        for: sourceURL,
                        trustedRoots: trustedRoots
                      ) else {
                    throw DatabaseError.migrationFailed(
                        "Legacy migration state appeared while an absent source was being validated."
                    )
                }
                try validateProcessLocks()
                return
            }
        }

        // Destination sidecars can contain committed pages from an already-used encrypted
        // archive even when its primary is temporarily missing. They are therefore key-bound
        // recovery state, not a pristine first-migration namespace. Reject them before the only
        // key-provider call; the later pre-install check remains necessary to close appearance
        // races after this observation.
        try requireNoCanonicalDatabaseSidecars(
            for: destinationURL,
            trustedRoots: trustedRoots
        )

        // This is the only key-provider call in a cross-directory attempt, and it occurs while
        // the stable migration lock is held over the inspected source/destination state. Creating
        // a key is safe only for a pristine first migration. Every recovery/retry path must load
        // the already-bound key instead of poisoning its receipt or encrypted destination.
        let mayCreateKey = sourceFormat == .plaintextSQLite
            && destinationFormat == .missing
            && !sourceHasKeyBoundRecoveryState
            && !destinationHasKeyBoundRecoveryState
        let key = try keyProvider(mayCreateKey)
        try validateProcessLocks()

        // The key provider can run arbitrary Keychain/UI code and therefore opens a race window.
        // Recheck before either source-missing receipt recovery opens the destination or a
        // plaintext migration prepares an install. Sidecars are never owned by the receipt or
        // marker and may contain committed pages from a concurrently used encrypted archive.
        try requireNoCanonicalDatabaseSidecars(for: destinationURL, trustedRoots: trustedRoots)

        switch sourceFormat {
        case .plaintextSQLite:
            break
        case .missing:
            guard let loadedReceipt = try loadCrossDirectoryMigrationReceipt(
                at: receiptURL,
                afterOpenBeforeRead: afterReceiptOpenBeforeRead,
                afterReadBeforeValidation: afterReceiptReadBeforeValidation,
                trustedRoots: trustedRoots
            ) else {
                throw DatabaseError.migrationFailed(
                    "Legacy database remnants exist without an authenticated migration receipt."
                )
            }
            try validateCrossDirectoryMigrationReceipt(
                loadedReceipt.receipt,
                sourceURL: sourceURL,
                destinationURL: destinationURL,
                requireSourceIdentity: false,
                trustedRoots: trustedRoots
            )
            try verifyCrossDirectoryMigrationDestination(
                at: destinationURL,
                key: key,
                receipt: loadedReceipt.receipt,
                trustedRoots: trustedRoots
            )
            try beforeLegacyRemnantCleanup?()
            try validateLoadedCrossDirectoryMigrationReceipt(
                loadedReceipt,
                trustedRoots: trustedRoots
            )
            try removeVerifiedLegacyDatabaseRemnants(for: sourceURL, trustedRoots: trustedRoots)
            try beforeFinalReceiptRemoval?()
            try validateProcessLocks()
            try validateLoadedCrossDirectoryMigrationReceipt(
                loadedReceipt,
                trustedRoots: trustedRoots
            )
            // Re-run the complete remnant/artifact scan at the receipt-unlink boundary. A file
            // introduced after the earlier cleanup check must preserve the receipt and fail closed.
            try removeVerifiedLegacyDatabaseRemnants(for: sourceURL, trustedRoots: trustedRoots)
            try removeCrossDirectoryMigrationReceipt(
                loadedReceipt,
                sourceURL: sourceURL,
                validateProcessLocks: validateProcessLocks,
                beforeQuarantine: beforeReceiptQuarantine,
                afterQuarantineBeforeFinalScan: afterReceiptQuarantineBeforeFinalScan,
                trustedRoots: trustedRoots
            )
            return
        case .empty, .encryptedOrUnknown:
            throw DatabaseError.migrationFailed(
                "The legacy migration source is not a recognized plaintext SQLite database."
            )
        }

        let expectedDestinationIdentity: FileIdentity?
        var loadedReceipt: LoadedCrossDirectoryMigrationReceipt?
        switch destinationFormat {
        case .missing:
            expectedDestinationIdentity = nil
        case .encryptedOrUnknown:
            let destinationIdentity = try regularFileIdentity(
                at: destinationURL,
                trustedRoots: trustedRoots
            )
            guard let existingLoadedReceipt = try loadCrossDirectoryMigrationReceipt(
                at: receiptURL,
                afterOpenBeforeRead: afterReceiptOpenBeforeRead,
                afterReadBeforeValidation: afterReceiptReadBeforeValidation,
                trustedRoots: trustedRoots
            ) else {
                throw DatabaseError.migrationFailed(
                    "Refusing to replace an encrypted destination without a matching migration receipt."
                )
            }
            try validateCrossDirectoryMigrationReceipt(
                existingLoadedReceipt.receipt,
                sourceURL: sourceURL,
                destinationURL: destinationURL,
                requireSourceIdentity: true,
                trustedRoots: trustedRoots
            )
            try verifyCrossDirectoryMigrationDestination(
                at: destinationURL,
                key: key,
                receipt: existingLoadedReceipt.receipt,
                trustedRoots: trustedRoots
            )
            try validateLoadedCrossDirectoryMigrationReceipt(
                existingLoadedReceipt,
                trustedRoots: trustedRoots
            )
            try requirePathIdentity(
                at: destinationURL,
                expected: destinationIdentity,
                trustedRoots: trustedRoots
            )
            loadedReceipt = existingLoadedReceipt
            expectedDestinationIdentity = destinationIdentity
        case .empty, .plaintextSQLite:
            throw DatabaseError.migrationFailed(
                "The encrypted migration destination exists in an unsafe format."
            )
        }

        let temporaryURL = destinationDirectory.appendingPathComponent(
            ".\(destinationURL.lastPathComponent).sqlcipher-migration-\(UUID().uuidString)"
        )
        var lockConnection: OpaquePointer?
        var retainedCandidateDescriptor: Int32?
        var verifiedCandidateIdentity: FileIdentity?
        defer {
            if let lockConnection {
                rollbackIfTransactionActive(on: lockConnection)
                sqlite3_close(lockConnection)
            }
            if let retainedCandidateDescriptor {
                Darwin.close(retainedCandidateDescriptor)
            }
            if let verifiedCandidateIdentity {
                try? unlinkTrustedRegularFile(
                    at: temporaryURL,
                    expectedIdentity: verifiedCandidateIdentity,
                    trustedRoots: trustedRoots
                )
            }
        }

        lockConnection = try openPlaintextDatabase(
            at: sourceURL,
            readOnly: false,
            busyTimeoutMillis: busyTimeoutMillis,
            trustedRoots: trustedRoots
        )
        guard let lockedSource = lockConnection else {
            throw DatabaseError.migrationFailed("The plaintext lock handle was unavailable.")
        }
        // A writer reservation alone still permits an older process to retain an idle WAL
        // connection. After the primary is unlinked, that connection can otherwise report a
        // successful commit into the unreachable inode. Consolidate WAL, switch to rollback
        // journaling, and retain SQLite's exclusive locking mode on this same connection through
        // export and primary removal. If any older connection prevents that transition, migration
        // fails closed until it exits.
        try acquireExclusivePlaintextLifecycleLock(on: lockedSource)
        let lockedSourceIdentity = try requireLockedPlaintextSourceIdentity(
            on: lockedSource,
            at: sourceURL,
            trustedRoots: trustedRoots
        )

        if let existingLoadedReceipt = try loadCrossDirectoryMigrationReceipt(
            at: receiptURL,
            afterOpenBeforeRead: afterReceiptOpenBeforeRead,
            afterReadBeforeValidation: afterReceiptReadBeforeValidation,
            trustedRoots: trustedRoots
        ) {
            if let loadedReceipt {
                guard existingLoadedReceipt.receipt == loadedReceipt.receipt,
                      existingLoadedReceipt.receiptIdentity == loadedReceipt.receiptIdentity else {
                    throw DatabaseError.migrationFailed(
                        "The cross-directory migration receipt changed during locked recovery."
                    )
                }
            }
            try validateCrossDirectoryMigrationReceipt(
                existingLoadedReceipt.receipt,
                sourceURL: sourceURL,
                destinationURL: destinationURL,
                requireSourceIdentity: false,
                trustedRoots: trustedRoots
            )
            try validateReceiptSourceIdentity(
                existingLoadedReceipt.receipt,
                expected: lockedSourceIdentity
            )
            try validateLoadedCrossDirectoryMigrationReceipt(
                existingLoadedReceipt,
                trustedRoots: trustedRoots
            )
            loadedReceipt = existingLoadedReceipt
        } else {
            guard loadedReceipt == nil else {
                throw DatabaseError.migrationFailed(
                    "The cross-directory migration receipt disappeared during locked recovery."
                )
            }
            guard destinationFormat == .missing else {
                throw DatabaseError.migrationFailed(
                    "The encrypted migration destination is not owned by this plaintext migration."
                )
            }
            let receipt = CrossDirectoryMigrationReceipt(
                version: crossDirectoryMigrationReceiptVersion,
                migrationID: UUID().uuidString,
                sourcePath: sourceURL.standardizedFileURL.path,
                destinationPath: destinationURL.standardizedFileURL.path,
                sourceDevice: lockedSourceIdentity.device,
                sourceInode: lockedSourceIdentity.inode
            )
            loadedReceipt = try writeCrossDirectoryMigrationReceipt(
                receipt,
                to: receiptURL,
                trustedRoots: trustedRoots
            )
        }
        guard let loadedReceipt else {
            throw DatabaseError.migrationFailed(
                "The cross-directory migration receipt was not retained."
            )
        }
        let receipt = loadedReceipt.receipt

        try exportPlaintextDatabase(
            from: lockedSource,
            to: temporaryURL,
            key: key,
            trustedRoots: trustedRoots
        )
        _ = try requireLockedPlaintextSourceIdentity(
            on: lockedSource,
            at: sourceURL,
            expected: lockedSourceIdentity,
            trustedRoots: trustedRoots
        )
        try writeCrossDirectoryMigrationMarker(
            receipt,
            to: temporaryURL,
            key: key,
            trustedRoots: trustedRoots
        )
        let retainedCandidate = try openRetainedRegularFile(
            at: temporaryURL,
            trustedRoots: trustedRoots
        )
        retainedCandidateDescriptor = retainedCandidate.descriptor
        verifiedCandidateIdentity = retainedCandidate.identity
        try verifyEncryptedDatabase(at: temporaryURL, key: key, trustedRoots: trustedRoots)
        try verifyCrossDirectoryMigrationMarker(
            at: temporaryURL,
            key: key,
            receipt: receipt,
            trustedRoots: trustedRoots
        )
        try setOwnerOnlyPermissions(at: temporaryURL, trustedRoots: trustedRoots)
        try synchronizeFile(at: temporaryURL, trustedRoots: trustedRoots)
        try requirePathIdentity(
            at: temporaryURL,
            expected: retainedCandidate.identity,
            trustedRoots: trustedRoots
        )
        try validateProcessLocks()
        try beforeDestinationInstall?()
        try validateProcessLocks()
        try validateLoadedCrossDirectoryMigrationReceipt(
            loadedReceipt,
            trustedRoots: trustedRoots
        )
        try requirePathIdentity(
            at: temporaryURL,
            expected: retainedCandidate.identity,
            trustedRoots: trustedRoots
        )
        try validateTrustedDatabaseParentsStillNamed(
            [sourceURL, destinationURL],
            trustedRoots: trustedRoots
        )
        try requireNoCanonicalDatabaseSidecars(for: destinationURL, trustedRoots: trustedRoots)
        let installation = try conditionallyInstallVerifiedFile(
            at: destinationURL,
            with: temporaryURL,
            expectedSourceIdentity: retainedCandidate.identity,
            expectedDestinationIdentity: expectedDestinationIdentity,
            trustedRoots: trustedRoots
        )
        try requirePathIdentity(
            at: destinationURL,
            expected: retainedCandidate.identity,
            trustedRoots: trustedRoots
        )
        // Do not open the installed primary if an unverified sidecar won the narrow check/install
        // race. Leaving the verified primary, sidecar, source, and receipt intact is recoverable;
        // opening them together could make SQLite consume or mutate the unowned sidecar.
        try requireNoCanonicalDatabaseSidecars(for: destinationURL, trustedRoots: trustedRoots)
        try verifyCrossDirectoryMigrationDestination(
            at: destinationURL,
            key: key,
            receipt: receipt,
            trustedRoots: trustedRoots
        )
        try requirePathIdentity(
            at: destinationURL,
            expected: retainedCandidate.identity,
            trustedRoots: trustedRoots
        )
        try synchronizeDirectory(at: destinationDirectory, trustedRoots: trustedRoots)
        try requirePathIdentity(
            at: destinationURL,
            expected: retainedCandidate.identity,
            trustedRoots: trustedRoots
        )
        try validateProcessLocks()
        try validateTrustedDatabaseParentsStillNamed(
            [sourceURL, destinationURL],
            trustedRoots: trustedRoots
        )
        if let displacedURL = installation.displacedURL,
           let displacedIdentity = installation.displacedIdentity {
            try unlinkTrustedRegularFile(
                at: displacedURL,
                expectedIdentity: displacedIdentity,
                trustedRoots: trustedRoots
            )
            try synchronizeDirectory(at: destinationDirectory, trustedRoots: trustedRoots)
            try requirePathIdentity(
                at: destinationURL,
                expected: retainedCandidate.identity,
                trustedRoots: trustedRoots
            )
        }

        try beforeLegacySourceRemoval?()
        try validateProcessLocks()
        try validateLoadedCrossDirectoryMigrationReceipt(
            loadedReceipt,
            trustedRoots: trustedRoots
        )
        _ = try requireLockedPlaintextSourceIdentity(
            on: lockedSource,
            at: sourceURL,
            expected: lockedSourceIdentity,
            trustedRoots: trustedRoots
        )
        try afterLegacySourceRevalidationBeforeQuarantine?()
        try validateProcessLocks()
        try validateLoadedCrossDirectoryMigrationReceipt(
            loadedReceipt,
            trustedRoots: trustedRoots
        )
        try validateTrustedDatabaseParentsStillNamed(
            [sourceURL, destinationURL],
            trustedRoots: trustedRoots
        )
        guard try migrationArtifactURLs(
            for: sourceURL,
            trustedRoots: trustedRoots
        ).isEmpty else {
            throw DatabaseError.migrationFailed(
                "Legacy migration-like recovery files are not owned by the cross-directory receipt; the plaintext source and all recovery state were preserved."
            )
        }

        // A SQLite lock belongs to the opened inode, not to this path name. Atomically quarantine
        // the current path without replacement, prove that it is the exact inode recorded in the
        // receipt, and only then unlink it. A concurrently substituted source is restored (or left
        // at the explicit recovery path) and the migration fails closed.
        try removeLockedPlaintextPrimary(
            at: sourceURL,
            expectedIdentity: lockedSourceIdentity,
            trustedRoots: trustedRoots
        )
        sqlite3_close(lockedSource)
        lockConnection = nil
        try validateProcessLocks()
        try validateTrustedDatabaseParentsStillNamed(
            [sourceURL, destinationURL],
            trustedRoots: trustedRoots
        )

        try beforeLegacyRemnantCleanup?()
        try validateProcessLocks()
        try validateLoadedCrossDirectoryMigrationReceipt(
            loadedReceipt,
            trustedRoots: trustedRoots
        )
        try removeVerifiedLegacyDatabaseRemnants(for: sourceURL, trustedRoots: trustedRoots)
        try beforeFinalReceiptRemoval?()
        try validateProcessLocks()
        try validateLoadedCrossDirectoryMigrationReceipt(
            loadedReceipt,
            trustedRoots: trustedRoots
        )
        // Final boundary scan: never discard the ownership receipt if a new recovery artifact,
        // primary, or sidecar appeared after the first cleanup validation.
        try removeVerifiedLegacyDatabaseRemnants(for: sourceURL, trustedRoots: trustedRoots)
        try removeCrossDirectoryMigrationReceipt(
            loadedReceipt,
            sourceURL: sourceURL,
            validateProcessLocks: validateProcessLocks,
            beforeQuarantine: beforeReceiptQuarantine,
            afterQuarantineBeforeFinalScan: afterReceiptQuarantineBeforeFinalScan,
            trustedRoots: trustedRoots
        )
    }

    nonisolated static func verifyEncryptedDatabase(
        at url: URL,
        key: Data,
        trustedRoots: TrustedPathScope
    ) throws {
        try verifyEncryptedDatabase(
            at: url,
            keyMaterial: .raw(key),
            trustedRoots: trustedRoots
        )
    }

    nonisolated static func verifyEncryptedDatabase(
        at url: URL,
        keyMaterial: KeyMaterial,
        trustedRoots: TrustedPathScope
    ) throws {
        let opened = try openEncryptedDatabase(
            at: url,
            keyMaterial: keyMaterial,
            createIfMissing: false,
            reconcilePendingInPlaceMigrationArtifacts: false,
            trustedRoots: trustedRoots
        )
        defer { sqlite3_close(opened.handle) }

        try requireCipherIntegrity(on: opened.handle)
        let logicalIntegrity = try scalarText(on: opened.handle, sql: "PRAGMA integrity_check;")
        guard logicalIntegrity.caseInsensitiveCompare("ok") == .orderedSame else {
            throw DatabaseError.encryptionFailed("SQLite integrity check failed: \(logicalIntegrity)")
        }
        guard try fileFormat(at: url, trustedRoots: trustedRoots) == .encryptedOrUnknown else {
            throw DatabaseError.encryptionFailed("The database still has a plaintext SQLite header.")
        }
    }

    /// Publishes a fully initialized first-run archive without ever exposing
    /// the zero-byte SQLite seed at the canonical database name.
    nonisolated static func publishInitialDatabaseCandidate(
        at candidateURL: URL,
        to databaseURL: URL,
        key: Data,
        expectedCandidateIdentity: FileIdentity,
        lifecycleLock: ArchiveLifecycleLock,
        afterAtomicInstall: () -> Void = {},
        trustedRoots: TrustedPathScope
    ) throws {
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard try pathEntryMetadata(at: databaseURL, trustedRoots: trustedRoots) == nil else {
            throw DatabaseError.openFailed(
                "A Chronicle archive appeared before the new initial archive could be published."
            )
        }
        try requireNoCanonicalDatabaseSidecars(for: databaseURL, trustedRoots: trustedRoots)
        try requireNoCanonicalDatabaseSidecars(for: candidateURL, trustedRoots: trustedRoots)
        try requirePathIdentity(
            at: candidateURL,
            expected: expectedCandidateIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )

        let opened = try openEncryptedDatabase(
            at: candidateURL,
            key: key,
            createIfMissing: false,
            reconcilePendingInPlaceMigrationArtifacts: false,
            trustedRoots: trustedRoots
        )
        do {
            try requirePortableArchiveSchemaCompatibility(on: opened.handle)
            _ = try archiveContentIdentity(on: opened.handle)
            try requireCipherIntegrity(on: opened.handle)
            let logicalIntegrity = try scalarText(
                on: opened.handle,
                sql: "PRAGMA integrity_check;"
            )
            guard logicalIntegrity.caseInsensitiveCompare("ok") == .orderedSame else {
                throw DatabaseError.encryptionFailed(
                    "Initial archive integrity check failed: \(logicalIntegrity)"
                )
            }
        } catch {
            sqlite3_close(opened.handle)
            throw error
        }
        guard sqlite3_close(opened.handle) == SQLITE_OK else {
            throw DatabaseError.openFailed(
                "The verified initial archive candidate could not be closed before publication."
            )
        }
        try synchronizeFile(at: candidateURL, trustedRoots: trustedRoots)
        try requirePathIdentity(
            at: candidateURL,
            expected: expectedCandidateIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )

        do {
            _ = try conditionallyInstallVerifiedFile(
                at: databaseURL,
                with: candidateURL,
                expectedSourceIdentity: expectedCandidateIdentity,
                expectedDestinationIdentity: nil,
                trustedRoots: trustedRoots
            )
        } catch {
            if try pathEntryMetadata(at: databaseURL, trustedRoots: trustedRoots) != nil {
                throw DatabaseError.openFailed(
                    "Another archive won initial creation; Chronicle preserved it and did not replace it."
                )
            }
            throw error
        }
        // No failure after this callback may cause the caller to remove by the
        // old candidate name: the complete inode now belongs to the canonical
        // archive, even if a later durability check asks for a retry.
        afterAtomicInstall()
        try requirePathIdentity(
            at: databaseURL,
            expected: expectedCandidateIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try requireNoCanonicalDatabaseSidecars(for: databaseURL, trustedRoots: trustedRoots)
        try synchronizeDirectory(
            at: databaseURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try requirePathIdentity(
            at: databaseURL,
            expected: expectedCandidateIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
    }

    nonisolated static func removeVerifiedInitialDatabaseCandidate(
        at candidateURL: URL,
        expectedIdentity: FileIdentity,
        trustedRoots: TrustedPathScope
    ) throws {
        try requireNoCanonicalDatabaseSidecars(for: candidateURL, trustedRoots: trustedRoots)
        try requirePathIdentity(
            at: candidateURL,
            expected: expectedIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try unlinkTrustedRegularFile(
            at: candidateURL,
            expectedIdentity: expectedIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try synchronizeDirectory(
            at: candidateURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
    }

    /// Creates a complete Chronicle database snapshot protected by a user-held
    /// passphrase rather than this Mac's non-synchronizing Keychain key.
    @discardableResult
    nonisolated static func createPortableArchive(
        from source: OpaquePointer,
        to archiveURL: URL,
        passphrase: String,
        createdAt: Int64 = Int64(Date().timeIntervalSince1970),
        afterCandidateReadyBeforeInstall: ((URL) throws -> Void)? = nil,
        afterInstallBeforeDirectorySync: (() throws -> Void)? = nil,
        trustedRoots: TrustedPathScope
    ) throws -> ArchiveContentIdentity {
        let archiveDirectory = archiveURL.deletingLastPathComponent()
        guard try pathEntryMetadata(at: archiveURL, trustedRoots: trustedRoots) == nil else {
            throw PortableArchiveError.destinationAlreadyExists
        }
        let temporaryURL = archiveDirectory.appendingPathComponent(
            ".\(archiveURL.lastPathComponent).chronicle-portable-export-\(UUID().uuidString)"
        )
        try exportEncryptedDatabase(
            from: source,
            to: temporaryURL,
            keyMaterial: .passphrase(passphrase),
            trustedRoots: trustedRoots
        )
        let exportedState = try inspectPathState(at: temporaryURL, trustedRoots: trustedRoots)
        guard let exportedIdentity = exportedState.identity,
              exportedIdentity.linkCount == 1 else {
            throw DatabaseError.encryptionFailed("The portable archive disappeared after export.")
        }
        var candidateWasInstalled = false
        defer {
            if !candidateWasInstalled {
                try? unlinkTrustedRegularFile(
                    at: temporaryURL,
                    expectedIdentity: exportedIdentity,
                    requireSingleLink: true,
                    trustedRoots: trustedRoots
                )
            }
        }

        let contentIdentity: ArchiveContentIdentity
        do {
            let opened = try openEncryptedDatabase(
                at: temporaryURL,
                keyMaterial: .passphrase(passphrase),
                createIfMissing: false,
                trustedRoots: trustedRoots
            )
            defer { sqlite3_close(opened.handle) }
            // Never publish an archive that this same build would reject at
            // preview/restore time. This also catches a damaged migration
            // ledger or foreign-key graph before adding portable metadata.
            try requirePortableArchiveSchemaCompatibility(on: opened.handle)
            try requireCipherIntegrity(on: opened.handle)
            let preMetadataIntegrity = try scalarText(
                on: opened.handle,
                sql: "PRAGMA integrity_check;"
            )
            guard preMetadataIntegrity.caseInsensitiveCompare("ok") == .orderedSame else {
                throw DatabaseError.encryptionFailed(
                    "Portable archive integrity check failed: \(preMetadataIntegrity)"
                )
            }
            try execute(
                on: opened.handle,
                sql: "DROP TABLE IF EXISTS \(portableArchiveMetadataTable);"
            )
            try execute(
                on: opened.handle,
                sql: """
                CREATE TABLE \(portableArchiveMetadataTable) (
                    format_version INTEGER NOT NULL PRIMARY KEY,
                    created_at INTEGER NOT NULL
                );
                INSERT INTO \(portableArchiveMetadataTable) (format_version, created_at)
                VALUES (\(portableArchiveFormatVersion), \(max(0, createdAt)));
                """
            )
            try requirePortableArchiveMetadata(on: opened.handle)
            contentIdentity = try archiveContentIdentity(on: opened.handle)
            try requireCipherIntegrity(on: opened.handle)
            let logicalIntegrity = try scalarText(on: opened.handle, sql: "PRAGMA integrity_check;")
            guard logicalIntegrity.caseInsensitiveCompare("ok") == .orderedSame else {
                throw DatabaseError.encryptionFailed(
                    "Portable archive integrity check failed: \(logicalIntegrity)"
                )
            }
            try execute(on: opened.handle, sql: "PRAGMA wal_checkpoint(TRUNCATE);")
            try execute(on: opened.handle, sql: "PRAGMA journal_mode=DELETE;")
        }
        try requireNoCanonicalDatabaseSidecars(for: temporaryURL, trustedRoots: trustedRoots)
        try synchronizeFile(at: temporaryURL, trustedRoots: trustedRoots)
        try requirePathIdentity(
            at: temporaryURL,
            expected: exportedIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try afterCandidateReadyBeforeInstall?(temporaryURL)
        try requirePathIdentity(
            at: temporaryURL,
            expected: exportedIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try requireNoCanonicalDatabaseSidecars(for: archiveURL, trustedRoots: trustedRoots)

        guard let parent = try openTrustedPathParent(of: archiveURL, trustedRoots: trustedRoots),
              parent.device == dev_t(exportedIdentity.device) else {
            throw DatabaseError.encryptionFailed(
                "The portable archive destination directory could not retain the verified candidate."
            )
        }
        defer { Darwin.close(parent.descriptor) }
        guard let temporaryParent = try openTrustedPathParent(
            of: temporaryURL,
            trustedRoots: trustedRoots
        ) else {
            throw DatabaseError.encryptionFailed(
                "The portable archive candidate directory disappeared before publication."
            )
        }
        defer { Darwin.close(temporaryParent.descriptor) }
        guard parent.device == temporaryParent.device,
              parent.inode == temporaryParent.inode,
              try trustedEntryMetadata(
                parentDescriptor: parent.descriptor,
                leafName: parent.leafName
              ) == nil else {
            throw PortableArchiveError.destinationAlreadyExists
        }

        let renameResult = temporaryParent.leafName.withCString { temporaryName in
            parent.leafName.withCString { archiveName in
                Darwin.renameatx_np(
                    temporaryParent.descriptor,
                    temporaryName,
                    parent.descriptor,
                    archiveName,
                    UInt32(RENAME_EXCL)
                )
            }
        }
        guard renameResult == 0 else {
            if errno == EEXIST {
                throw PortableArchiveError.destinationAlreadyExists
            }
            throw trustedPathError("publish a verified portable archive")
        }
        // The atomic rename is the publication boundary. From this point on the
        // final name always refers to a complete, synchronized candidate. If a
        // later durability check fails, preserve that useful file but do not
        // report success or record a freshness receipt.
        candidateWasInstalled = true
        guard let installedMetadata = try trustedEntryMetadata(
            parentDescriptor: parent.descriptor,
            leafName: parent.leafName
        ), installedMetadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
           identity(from: installedMetadata) == exportedIdentity,
           installedMetadata.st_nlink == 1 else {
            throw DatabaseError.encryptionFailed(
                "The published portable archive is not the verified candidate inode."
            )
        }
        try afterInstallBeforeDirectorySync?()
        guard Darwin.fsync(parent.descriptor) == 0 else {
            throw trustedPathError("synchronize the published portable archive directory")
        }
        try validateTrustedDirectoryStillNamed(
            at: archiveDirectory,
            retainedDevice: parent.device,
            retainedInode: parent.inode,
            trustedRoots: trustedRoots
        )
        try requirePathIdentity(
            at: archiveURL,
            expected: exportedIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try requireNoCanonicalDatabaseSidecars(for: archiveURL, trustedRoots: trustedRoots)
        return contentIdentity
    }

    /// Authenticates a portable archive, validates its logical contents, and
    /// returns a read-only summary plus a token for the exact encrypted bytes.
    /// This path never consults or opens the live Chronicle archive.
    nonisolated static func inspectPortableArchive(
        at archiveURL: URL,
        passphrase: String,
        cancellation: PortableArchiveInspectionCancellation? = nil,
        trustedRoots: TrustedPathScope
    ) throws -> PortableArchiveInspection {
        try cancellation?.checkCancellation()
        let inspected = try inspectPathState(at: archiveURL, trustedRoots: trustedRoots)
        guard inspected.format == .encryptedOrUnknown,
              inspected.identity?.linkCount == 1 else {
            throw PortableArchiveError.sourceIsNotRegularFile
        }
        try requireNoCanonicalDatabaseSidecars(for: archiveURL, trustedRoots: trustedRoots)
        let portable = try openEncryptedDatabase(
            at: archiveURL,
            keyMaterial: .passphrase(passphrase),
            createIfMissing: false,
            expectedPathState: inspected,
            reconcilePendingInPlaceMigrationArtifacts: false,
            readOnly: true,
            trustedRoots: trustedRoots
        )
        if let cancellation {
            sqlite3_progress_handler(
                portable.handle,
                2_000,
                { context in
                    guard let context else { return 0 }
                    let cancellation = Unmanaged<PortableArchiveInspectionCancellation>
                        .fromOpaque(context)
                        .takeUnretainedValue()
                    return cancellation.isCancelled ? 1 : 0
                },
                Unmanaged.passUnretained(cancellation).toOpaque()
            )
        }
        defer {
            if cancellation != nil {
                sqlite3_progress_handler(portable.handle, 0, nil, nil)
            }
            sqlite3_close(portable.handle)
        }
        var readTransactionOpen = false
        defer {
            if readTransactionOpen {
                sqlite3_exec(portable.handle, "ROLLBACK;", nil, nil, nil)
            }
        }

        do {
            try cancellation?.checkCancellation()
            // Portable archives are finalized in DELETE-journal mode. Holding
            // one read transaction binds the header, summary, integrity check,
            // and raw encrypted-byte token to the same SQLite snapshot and
            // prevents a cooperating writer from committing between them.
            try execute(on: portable.handle, sql: "BEGIN;")
            readTransactionOpen = true
            _ = try requirePortableArchiveMetadata(on: portable.handle)
            try requirePortableArchiveSchemaCompatibility(on: portable.handle)
            try requireCipherIntegrity(on: portable.handle)
            try cancellation?.checkCancellation()
            let logicalIntegrity = try scalarText(
                on: portable.handle,
                sql: "PRAGMA integrity_check;"
            )
            guard logicalIntegrity.caseInsensitiveCompare("ok") == .orderedSame else {
                throw DatabaseError.encryptionFailed(
                    "Portable archive integrity check failed: \(logicalIntegrity)"
                )
            }
            try cancellation?.checkCancellation()
            let inspection = try makePortableArchiveInspection(
                on: portable.handle,
                at: archiveURL,
                expectedPathState: inspected,
                cancellation: cancellation,
                trustedRoots: trustedRoots
            )
            try cancellation?.checkCancellation()
            try requireDatabaseHandleHasNotMoved(portable.handle)
            try requirePathState(inspected, at: archiveURL, trustedRoots: trustedRoots)
            try requireNoCanonicalDatabaseSidecars(for: archiveURL, trustedRoots: trustedRoots)
            try execute(on: portable.handle, sql: "COMMIT;")
            readTransactionOpen = false
            return inspection
        } catch {
            if cancellation?.isCancelled == true {
                throw CancellationError()
            }
            throw error
        }
    }

    /// Verifies a portable archive and returns the identity of the exact source
    /// that passed the same read-only checks used by the restore preview.
    @discardableResult
    nonisolated static func verifyPortableArchive(
        at archiveURL: URL,
        passphrase: String,
        trustedRoots: TrustedPathScope
    ) throws -> FileIdentity {
        try inspectPortableArchive(
            at: archiveURL,
            passphrase: passphrase,
            trustedRoots: trustedRoots
        ).sourceToken.identity
    }

    @discardableResult
    nonisolated static func materializePortableArchive(
        at archiveURL: URL,
        passphrase: String,
        to candidateURL: URL,
        deviceKey: Data,
        restoreTransactionID: UUID? = nil,
        expectedCandidateIdentity: FileIdentity? = nil,
        expectedCandidateSeedSHA256: String? = nil,
        expectedSourceIdentity: FileIdentity? = nil,
        expectedInspection: PortableArchiveInspection? = nil,
        beforeSourceBackup: (() throws -> Void)? = nil,
        trustedRoots: TrustedPathScope
    ) throws -> PortableRestoreCandidateContent {
        let sourceState = try inspectPathState(at: archiveURL, trustedRoots: trustedRoots)
        guard sourceState.format == .encryptedOrUnknown,
              let sourceIdentity = sourceState.identity,
              sourceIdentity.linkCount == 1 else {
            throw DatabaseError.encryptionFailed(
                "The portable archive changed after it was verified."
            )
        }
        if let expectedSourceIdentity, sourceIdentity != expectedSourceIdentity {
            throw PortableArchiveError.sourceChangedAfterInspection
        }
        let portable = try openEncryptedDatabase(
            at: archiveURL,
            keyMaterial: .passphrase(passphrase),
            createIfMissing: false,
            expectedPathState: sourceState,
            reconcilePendingInPlaceMigrationArtifacts: false,
            readOnly: true,
            trustedRoots: trustedRoots
        )
        defer { sqlite3_close(portable.handle) }
        var readTransactionOpen = false
        defer {
            if readTransactionOpen {
                sqlite3_exec(portable.handle, "ROLLBACK;", nil, nil, nil)
            }
        }
        try execute(on: portable.handle, sql: "BEGIN;")
        readTransactionOpen = true
        try requirePortableArchiveMetadata(on: portable.handle)
        try requirePortableArchiveSchemaCompatibility(on: portable.handle)
        try requireCipherIntegrity(on: portable.handle)
        let logicalIntegrity = try scalarText(on: portable.handle, sql: "PRAGMA integrity_check;")
        guard logicalIntegrity.caseInsensitiveCompare("ok") == .orderedSame else {
            throw DatabaseError.encryptionFailed(
                "Portable archive integrity check failed: \(logicalIntegrity)"
            )
        }
        try requireDatabaseHandleHasNotMoved(portable.handle)
        try requirePathState(sourceState, at: archiveURL, trustedRoots: trustedRoots)
        if let expectedInspection {
            let currentInspection = try makePortableArchiveInspection(
                on: portable.handle,
                at: archiveURL,
                expectedPathState: sourceState,
                trustedRoots: trustedRoots
            )
            guard currentInspection == expectedInspection else {
                throw PortableArchiveError.sourceChangedAfterInspection
            }
        }
        try beforeSourceBackup?()

        // `sqlcipher_export()` inherits the source connection's read-only open
        // flags, so it cannot create an attached destination without reopening
        // the user-selected archive read/write. Keep the source handle strictly
        // read-only and copy its decoded pages into a separately keyed writable
        // connection instead.
        try backupEncryptedDatabase(
            from: portable.handle,
            to: candidateURL,
            keyMaterial: .raw(deviceKey),
            expectedDestinationIdentity: expectedCandidateIdentity,
            expectedDestinationSeedSHA256: expectedCandidateSeedSHA256,
            trustedRoots: trustedRoots
        )
        let candidateState = try inspectPathState(at: candidateURL, trustedRoots: trustedRoots)
        guard let candidateIdentity = candidateState.identity,
              expectedCandidateIdentity == nil
                || candidateIdentity == expectedCandidateIdentity else {
            throw DatabaseError.encryptionFailed("The restored archive candidate disappeared.")
        }
        var candidateSucceeded = false
        defer {
            if !candidateSucceeded {
                // Never remove the primary while SQLite sidecars remain. A
                // crash/close failure may leave pages that belong with this
                // exact candidate inode; preserve the complete set for wipe or
                // support-led recovery instead of orphaning the sidecars.
                do {
                    try requireNoCanonicalDatabaseSidecars(
                        for: candidateURL,
                        trustedRoots: trustedRoots
                    )
                    try unlinkTrustedRegularFile(
                        at: candidateURL,
                        expectedIdentity: candidateIdentity,
                        trustedRoots: trustedRoots
                    )
                } catch {}
            }
        }

        do {
            let candidate = try openEncryptedDatabase(
                at: candidateURL,
                key: deviceKey,
                createIfMissing: false,
                trustedRoots: trustedRoots
            )
            defer { sqlite3_close(candidate.handle) }
            // The candidate is not yet receipt-owned or live. Journal-free
            // schema customization keeps an interrupted attempt self-contained
            // in its disposable primary; success is accepted only after full
            // cipher/logical verification and fsync below.
            try execute(on: candidate.handle, sql: "PRAGMA journal_mode=OFF;")
            let candidateHeader = try requirePortableArchiveMetadata(on: candidate.handle)
            try requirePortableArchiveSchemaCompatibility(on: candidate.handle)
            if let expectedInspection {
                let candidateSummary = try portableArchiveContentSummary(on: candidate.handle)
                guard candidateHeader.formatVersion == expectedInspection.archiveFormatVersion,
                      candidateHeader.createdAt == expectedInspection.createdAt,
                      candidateSummary == expectedInspection.content else {
                    throw PortableArchiveError.sourceChangedAfterInspection
                }
            }
            try execute(
                on: candidate.handle,
                sql: "DROP TABLE \(portableArchiveMetadataTable);"
            )
            try rotateArchiveContentIdentity(on: candidate.handle)
            if let restoreTransactionID {
                try execute(
                    on: candidate.handle,
                    sql: """
                    CREATE TABLE \(portableRestoreMarkerTable) (
                        transaction_id TEXT NOT NULL PRIMARY KEY
                    );
                    INSERT INTO \(portableRestoreMarkerTable) (transaction_id)
                    VALUES ('\(restoreTransactionID.uuidString)');
                    """
                )
                try requirePortableRestoreMarker(
                    on: candidate.handle,
                    transactionID: restoreTransactionID.uuidString
                )
            }
            try requireCipherIntegrity(on: candidate.handle)
            let candidateIntegrity = try scalarText(
                on: candidate.handle,
                sql: "PRAGMA integrity_check;"
            )
            guard candidateIntegrity.caseInsensitiveCompare("ok") == .orderedSame else {
                throw DatabaseError.encryptionFailed(
                    "Restored archive integrity check failed: \(candidateIntegrity)"
                )
            }
            try execute(on: candidate.handle, sql: "PRAGMA journal_mode=DELETE;")
        }
        try requireNoCanonicalDatabaseSidecars(for: candidateURL, trustedRoots: trustedRoots)
        try synchronizeFile(at: candidateURL, trustedRoots: trustedRoots)
        let candidateContent = try inspectPortableRestoreCandidateContent(
            at: candidateURL,
            deviceKey: deviceKey,
            expectedIdentity: candidateIdentity,
            transactionID: restoreTransactionID?.uuidString,
            trustedRoots: trustedRoots
        )
        try requireDatabaseHandleHasNotMoved(portable.handle)
        try requirePathState(sourceState, at: archiveURL, trustedRoots: trustedRoots)
        try requireNoCanonicalDatabaseSidecars(for: archiveURL, trustedRoots: trustedRoots)
        if let expectedInspection {
            let finalSourceToken = try portableArchiveSourceToken(
                at: archiveURL,
                expectedPathState: sourceState,
                trustedRoots: trustedRoots
            )
            guard finalSourceToken == expectedInspection.sourceToken else {
                throw PortableArchiveError.sourceChangedAfterInspection
            }
        }
        try execute(on: portable.handle, sql: "COMMIT;")
        readTransactionOpen = false
        candidateSucceeded = true
        return candidateContent
    }

    /// Attests one immutable commit candidate after materialization. The raw
    /// digest catches same-inode logical rewrites that preserve the known
    /// transaction marker, while the embedded installation identifier gives a
    /// non-reusable identity once the completed database legitimately changes.
    nonisolated private static func inspectPortableRestoreCandidateContent(
        at candidateURL: URL,
        deviceKey: Data,
        expectedIdentity: FileIdentity,
        transactionID: String?,
        trustedRoots: TrustedPathScope
    ) throws -> PortableRestoreCandidateContent {
        let inspected = try inspectPathState(at: candidateURL, trustedRoots: trustedRoots)
        guard inspected.format == .encryptedOrUnknown,
              inspected.identity == expectedIdentity,
              expectedIdentity.linkCount == 1 else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery candidate changed before content attestation."
            )
        }
        try requireNoCanonicalDatabaseSidecars(for: candidateURL, trustedRoots: trustedRoots)
        let opened = try openEncryptedDatabase(
            at: candidateURL,
            keyMaterial: .raw(deviceKey),
            createIfMissing: false,
            expectedPathState: inspected,
            reconcilePendingInPlaceMigrationArtifacts: false,
            readOnly: true,
            trustedRoots: trustedRoots
        )
        defer { sqlite3_close(opened.handle) }
        var transactionOpen = false
        defer {
            if transactionOpen {
                sqlite3_exec(opened.handle, "ROLLBACK;", nil, nil, nil)
            }
        }
        try execute(on: opened.handle, sql: "BEGIN;")
        transactionOpen = true
        try requirePortableArchiveSchemaCompatibility(on: opened.handle)
        try requireCipherIntegrity(on: opened.handle)
        let logicalIntegrity = try scalarText(
            on: opened.handle,
            sql: "PRAGMA integrity_check;"
        )
        guard logicalIntegrity.caseInsensitiveCompare("ok") == .orderedSame else {
            throw DatabaseError.encryptionFailed(
                "Restored archive integrity check failed: \(logicalIntegrity)"
            )
        }
        if let transactionID {
            try requirePortableRestoreMarker(
                on: opened.handle,
                transactionID: transactionID
            )
        }
        let contentIdentity = try archiveContentIdentity(on: opened.handle)
        try requireDatabaseHandleHasNotMoved(opened.handle)
        let sourceToken = try portableArchiveSourceToken(
            at: candidateURL,
            expectedPathState: inspected,
            trustedRoots: trustedRoots
        )
        try requireDatabaseHandleHasNotMoved(opened.handle)
        try requirePathState(inspected, at: candidateURL, trustedRoots: trustedRoots)
        try requireNoCanonicalDatabaseSidecars(for: candidateURL, trustedRoots: trustedRoots)
        try execute(on: opened.handle, sql: "COMMIT;")
        transactionOpen = false
        return PortableRestoreCandidateContent(
            identity: expectedIdentity,
            encryptedSHA256: sourceToken.encryptedSHA256,
            installationID: contentIdentity.installationID
        )
    }

    /// Commits a verified, device-keyed restore candidate. The caller must have
    /// closed every SQLite handle and hold the canonical archive's exclusive
    /// lifecycle lock. RENAME_SWAP keeps the canonical name present across a
    /// crash; if post-swap verification fails, the original inode is swapped
    /// back before the error escapes.
    nonisolated static func installRestoredArchive(
        from candidateURL: URL,
        at databaseURL: URL,
        deviceKey: Data,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws {
        guard candidateURL.standardizedFileURL.path != databaseURL.standardizedFileURL.path else {
            throw DatabaseError.migrationFailed(
                "The restore candidate and live archive paths must be different."
            )
        }
        guard lifecycleLock.mode == .exclusive else {
            throw DatabaseError.archiveInUse
        }
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try requireNoCanonicalDatabaseSidecars(for: candidateURL, trustedRoots: trustedRoots)
        try requireNoCanonicalDatabaseSidecars(for: databaseURL, trustedRoots: trustedRoots)
        try verifyEncryptedDatabase(at: candidateURL, key: deviceKey, trustedRoots: trustedRoots)
        try verifyEncryptedDatabase(at: databaseURL, key: deviceKey, trustedRoots: trustedRoots)
        let candidateState = try inspectPathState(at: candidateURL, trustedRoots: trustedRoots)
        let destinationState = try inspectPathState(at: databaseURL, trustedRoots: trustedRoots)
        guard let candidateIdentity = candidateState.identity,
              candidateIdentity.linkCount == 1,
              let destinationIdentity = destinationState.identity,
              destinationIdentity.linkCount == 1 else {
            throw DatabaseError.migrationFailed(
                "Portable restore requires two unique regular encrypted archive files."
            )
        }
        try synchronizeFile(at: candidateURL, trustedRoots: trustedRoots)

        let installation = try conditionallyInstallVerifiedFile(
            at: databaseURL,
            with: candidateURL,
            expectedSourceIdentity: candidateIdentity,
            expectedDestinationIdentity: destinationIdentity,
            atomicallySwapExistingDestination: true,
            afterDestinationQuarantineBeforeInstall: {
                try validateArchiveLifecycleLock(
                    lifecycleLock,
                    for: databaseURL,
                    trustedRoots: trustedRoots
                )
            },
            trustedRoots: trustedRoots
        )
        guard installation.displacedURL?.standardizedFileURL.path
                == candidateURL.standardizedFileURL.path,
              installation.displacedIdentity == destinationIdentity else {
            throw DatabaseError.migrationFailed(
                "The portable restore did not retain the previous archive at its recovery path."
            )
        }

        do {
            try validateArchiveLifecycleLock(
                lifecycleLock,
                for: databaseURL,
                trustedRoots: trustedRoots
            )
            try verifyEncryptedDatabase(at: databaseURL, key: deviceKey, trustedRoots: trustedRoots)
        } catch {
            let installationError = error
            do {
                try requireNoCanonicalDatabaseSidecars(
                    for: databaseURL,
                    trustedRoots: trustedRoots
                )
                let rollback = try conditionallyInstallVerifiedFile(
                    at: databaseURL,
                    with: candidateURL,
                    expectedSourceIdentity: destinationIdentity,
                    expectedDestinationIdentity: candidateIdentity,
                    atomicallySwapExistingDestination: true,
                    afterDestinationQuarantineBeforeInstall: {
                        try validateArchiveLifecycleLock(
                            lifecycleLock,
                            for: databaseURL,
                            trustedRoots: trustedRoots
                        )
                    },
                    trustedRoots: trustedRoots
                )
                guard rollback.displacedURL?.standardizedFileURL.path
                        == candidateURL.standardizedFileURL.path,
                      rollback.displacedIdentity == candidateIdentity else {
                    throw DatabaseError.migrationFailed(
                        "Portable restore rollback did not preserve the rejected candidate."
                    )
                }
                try requirePathIdentity(
                    at: databaseURL,
                    expected: destinationIdentity,
                    requireSingleLink: true,
                    trustedRoots: trustedRoots
                )
                try requirePathIdentity(
                    at: candidateURL,
                    expected: candidateIdentity,
                    requireSingleLink: true,
                    trustedRoots: trustedRoots
                )
                try verifyEncryptedDatabase(
                    at: databaseURL,
                    key: deviceKey,
                    trustedRoots: trustedRoots
                )
                try synchronizeDirectory(
                    at: databaseURL.deletingLastPathComponent(),
                    trustedRoots: trustedRoots
                )
            } catch {
                throw DatabaseError.migrationFailed(
                    "Portable restore failed after the atomic swap and rollback could not be verified; both archive states were preserved for restart recovery. Install error: \(installationError.localizedDescription). Rollback error: \(error.localizedDescription)"
                )
            }
            throw DatabaseError.encryptionFailed(
                "The restored archive failed post-install verification; the previous archive was restored and verified. Error: \(installationError.localizedDescription)"
            )
        }

        try unlinkTrustedRegularFile(
            at: candidateURL,
            expectedIdentity: destinationIdentity,
            trustedRoots: trustedRoots
        )
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try synchronizeDirectory(
            at: databaseURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
    }

    /// Installs the singleton pre-commit rollback authority before any
    /// candidate bytes or Keychain item are persisted. This fixed leaf is the
    /// preparation mutex across Chronicle processes that may all hold the
    /// archive's shared lifecycle lock.
    nonisolated static func beginUnavailablePortableRestoreStaging(
        at databaseURL: URL,
        keyTransaction: PortableRestoreKeyTransaction,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws -> PortableRestoreStagingPlan {
        try requirePortableRestorePreparationLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try DatabaseKeyStore.validatePortableRestoreKeyDescriptor(
            keyTransaction.descriptor
        )
        guard keyTransaction.targetKey.count == 32,
              sha256Hex(keyTransaction.targetKey)
                == keyTransaction.descriptor.targetKeySHA256,
              try portableRestoreReceiptURLs(
                for: databaseURL,
                trustedRoots: trustedRoots
              ).isEmpty,
              try portableRestoreStagingArtifactURLs(
                for: databaseURL,
                trustedRoots: trustedRoots
              ).isEmpty,
              try !hasPendingHealthyPortableRestoreValidation(
                for: databaseURL,
                lifecycleLock: lifecycleLock,
                trustedRoots: trustedRoots
              ) else {
            throw DatabaseError.migrationFailed(
                "Another portable-recovery transaction is already staged or pending. Existing recovery state was preserved."
            )
        }

        let identifier = keyTransaction.descriptor.transactionID
        guard let transactionID = UUID(uuidString: identifier),
              transactionID.uuidString == identifier else {
            throw DatabaseKeyStoreError.invalidPortableRestoreTransaction
        }
        let candidateURL = portableRestoreCandidateURL(
            for: databaseURL,
            transactionID: identifier
        )
        guard try pathEntryMetadata(
            at: candidateURL,
            trustedRoots: trustedRoots
        ) == nil else {
            throw DatabaseError.migrationFailed(
                "The planned portable-recovery candidate path is already occupied."
            )
        }
        try requireNoCanonicalDatabaseSidecars(
            for: candidateURL,
            trustedRoots: trustedRoots
        )

        guard let parent = try openTrustedDirectoryUncached(
            at: databaseURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots.trustedRoots,
            createIfMissing: false
        ) else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery staging directory does not exist."
            )
        }
        defer { Darwin.close(parent.descriptor) }

        var seedBytes = [UInt8](repeating: 0, count: portableRestoreCandidateSeedLength)
        let randomStatus = seedBytes.withUnsafeMutableBytes { bytes in
            SecRandomCopyBytes(
                kSecRandomDefault,
                bytes.count,
                bytes.baseAddress!
            )
        }
        guard randomStatus == errSecSuccess else {
            throw DatabaseError.encryptionFailed(
                "Could not generate the portable-recovery candidate ownership seed."
            )
        }
        let seed = Data(seedBytes)
        let receipt = PortableRestoreStagingReceipt(
            version: portableRestoreStagingVersion,
            transactionID: identifier,
            databasePath: databaseURL.standardizedFileURL.path,
            databaseParentDevice: UInt64(parent.device),
            databaseParentInode: UInt64(parent.inode),
            candidatePath: candidateURL.standardizedFileURL.path,
            candidateSeedSHA256: sha256Hex(seed),
            keyPlan: keyTransaction.descriptor
        )
        let encoded = try encodePortableRestoreControlFile(receipt)
        let receiptURL = portableRestoreStagingReceiptURL(for: databaseURL)
        let receiptIdentity = try writeIdentityBoundPortableRestoreControlFile(
            encoded,
            to: receiptURL,
            trustedRoots: trustedRoots
        )
        try requirePortableRestorePreparationLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try validateTrustedDirectoryStillNamed(
            at: databaseURL.deletingLastPathComponent(),
            retainedDevice: parent.device,
            retainedInode: parent.inode,
            trustedRoots: trustedRoots
        )
        return PortableRestoreStagingPlan(
            transactionID: identifier,
            candidateURL: candidateURL,
            candidateSeed: seed,
            stagingReceiptIdentity: receiptIdentity,
            stagingReceiptSHA256: sha256Hex(encoded),
            keyPlan: keyTransaction.descriptor
        )
    }

    /// Creates a seed-only candidate and durably binds its inode to the
    /// singleton staging receipt. The caller must not persist the planned key
    /// until this claim has completed.
    nonisolated static func bindUnavailablePortableRestoreStagingCandidate(
        _ plan: PortableRestoreStagingPlan,
        for databaseURL: URL,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws -> PortableRestoreStagingCandidate {
        try requirePortableRestorePreparationLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let loaded = try loadPortableRestoreStagingReceipt(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard loaded.receipt.transactionID == plan.transactionID,
              loaded.receipt.keyPlan == plan.keyPlan,
              loaded.receipt.candidatePath == plan.candidateURL.standardizedFileURL.path,
              loaded.receipt.candidateSeedSHA256 == sha256Hex(plan.candidateSeed),
              loaded.receiptIdentity == plan.stagingReceiptIdentity,
              loaded.receiptSHA256 == plan.stagingReceiptSHA256,
              try pathEntryMetadata(
                at: portableRestoreStagingClaimURL(for: databaseURL),
                trustedRoots: trustedRoots
              ) == nil else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery staging receipt changed before its candidate could be claimed."
            )
        }
        try requireNoCanonicalDatabaseSidecars(
            for: plan.candidateURL,
            trustedRoots: trustedRoots
        )
        let candidateIdentity = try createPortableRestoreSeedCandidate(
            plan.candidateSeed,
            at: plan.candidateURL,
            trustedRoots: trustedRoots
        )
        var claimInstalled = false
        defer {
            if !claimInstalled {
                try? removeSeedOnlyPortableRestoreCandidate(
                    at: plan.candidateURL,
                    expectedIdentity: candidateIdentity,
                    expectedSeedSHA256: loaded.receipt.candidateSeedSHA256,
                    trustedRoots: trustedRoots
                )
            }
        }
        let claim = PortableRestoreCandidateClaim(
            version: portableRestoreStagingVersion,
            transactionID: plan.transactionID,
            databasePath: databaseURL.standardizedFileURL.path,
            candidatePath: plan.candidateURL.standardizedFileURL.path,
            stagingReceiptIdentity: loaded.receiptIdentity,
            stagingReceiptSHA256: loaded.receiptSHA256,
            candidateIdentity: candidateIdentity,
            candidateSeedSHA256: loaded.receipt.candidateSeedSHA256
        )
        let claimData = try encodePortableRestoreControlFile(claim)
        _ = try writeIdentityBoundPortableRestoreControlFile(
            claimData,
            to: portableRestoreStagingClaimURL(for: databaseURL),
            trustedRoots: trustedRoots
        )
        try requirePortableRestorePreparationLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try requirePathIdentity(
            at: plan.candidateURL,
            expected: candidateIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        claimInstalled = true
        return PortableRestoreStagingCandidate(
            transactionID: plan.transactionID,
            candidateURL: plan.candidateURL,
            candidateIdentity: candidateIdentity,
            candidateSeedSHA256: loaded.receipt.candidateSeedSHA256
        )
    }

    nonisolated static func hasPortableRestoreStagingArtifacts(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> Bool {
        try !portableRestoreStagingArtifactURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        ).isEmpty
    }

    /// Removes only a uniquely validated pre-commit candidate. The durable
    /// stage and claim deliberately remain until the caller has cancelled the
    /// exact pending Keychain item.
    nonisolated static func rollbackUnavailablePortableRestoreStagingFiles(
        for databaseURL: URL,
        expectedKeyPlan: PortableRestoreKeyDescriptor? = nil,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws -> PortableRestoreKeyDescriptor? {
        let reusableSharedRollback = lifecycleLock.mode == .shared
            && expectedKeyPlan?.mode == .reusePrimary
            && expectedKeyPlan?.pendingAccount == nil
            && expectedKeyPlan?.previousAccount == nil
        guard lifecycleLock.mode == .exclusive || reusableSharedRollback else {
            throw DatabaseError.archiveInUse
        }
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard try portableRestoreReceiptURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        ).isEmpty else {
            throw DatabaseError.migrationFailed(
                "A formal portable-recovery receipt exists; staging rollback was not allowed to cross the commit boundary."
            )
        }
        if lifecycleLock.mode == .exclusive {
            try removeAbandonedPortableRestoreControlFiles(
                for: databaseURL,
                lifecycleLock: lifecycleLock,
                trustedRoots: trustedRoots
            )
        }
        guard try hasPortableRestoreStagingArtifacts(
            for: databaseURL,
            trustedRoots: trustedRoots
        ) else { return nil }
        let loaded = try loadPortableRestoreStagingReceipt(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        if let expectedKeyPlan,
           loaded.receipt.keyPlan != expectedKeyPlan {
            throw DatabaseError.migrationFailed(
                "The staged portable-recovery transaction belongs to another preparer; all of its state was preserved."
            )
        }
        if lifecycleLock.mode == .exclusive {
            try removeAbandonedPortableRestoreControlFiles(
                for: databaseURL,
                lifecycleLock: lifecycleLock,
                trustedRoots: trustedRoots
            )
        }
        let claim = try loadPortableRestoreCandidateClaimIfPresent(
            staging: loaded,
            databaseURL: databaseURL,
            trustedRoots: trustedRoots
        )
        let allowedStagingPaths = Set(
            [loaded.receiptURL.standardizedFileURL.path]
                + [claim?.claimURL.standardizedFileURL.path].compactMap { $0 }
                + [portableRestoreStagingDiscardURL(
                    for: databaseURL,
                    transactionID: loaded.receipt.transactionID
                ).standardizedFileURL.path]
        )
        let observedStagingPaths = try portableRestoreStagingArtifactURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        ).map { $0.standardizedFileURL.path }
        guard observedStagingPaths.allSatisfy(allowedStagingPaths.contains) else {
            throw DatabaseError.migrationFailed(
                "Portable-recovery staging contains an ambiguous control or quarantine entry; all state was preserved."
            )
        }
        try removeStagedPortableRestoreCandidate(
            staging: loaded,
            claim: claim,
            databaseURL: databaseURL,
            trustedRoots: trustedRoots
        )
        try requirePortableRestoreCandidateNamespaceAbsent(
            staging: loaded.receipt,
            databaseURL: databaseURL,
            trustedRoots: trustedRoots
        )
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        return loaded.receipt.keyPlan
    }

    /// Called only after the exact pending key has been cancelled (or proven
    /// absent). Claim goes first; the singleton stage is always the last retry
    /// anchor removed from disk.
    nonisolated static func finalizeUnavailablePortableRestoreStagingRollback(
        for databaseURL: URL,
        transactionID: String,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws {
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let loaded = try loadPortableRestoreStagingReceipt(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let reusableSharedRollback = lifecycleLock.mode == .shared
            && loaded.receipt.keyPlan.mode == .reusePrimary
            && loaded.receipt.keyPlan.pendingAccount == nil
            && loaded.receipt.keyPlan.previousAccount == nil
        guard lifecycleLock.mode == .exclusive || reusableSharedRollback else {
            throw DatabaseError.archiveInUse
        }
        guard loaded.receipt.transactionID == transactionID,
              try portableRestoreReceiptURLs(
                for: databaseURL,
                trustedRoots: trustedRoots
              ).isEmpty else {
            throw DatabaseError.migrationFailed(
                "Portable-recovery staging no longer matches the cancelled key transaction."
            )
        }
        let claim = try loadPortableRestoreCandidateClaimIfPresent(
            staging: loaded,
            databaseURL: databaseURL,
            trustedRoots: trustedRoots
        )
        let allowedControlPaths = Set(
            [loaded.receiptURL.standardizedFileURL.path]
                + [claim?.claimURL.standardizedFileURL.path].compactMap { $0 }
        )
        guard try portableRestoreStagingArtifactURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        ).map({ $0.standardizedFileURL.path })
            .allSatisfy(allowedControlPaths.contains) else {
            throw DatabaseError.migrationFailed(
                "Portable-recovery staging metadata is ambiguous after key cancellation."
            )
        }
        try requirePortableRestoreCandidateNamespaceAbsent(
            staging: loaded.receipt,
            databaseURL: databaseURL,
            trustedRoots: trustedRoots
        )
        if let claim {
            try unlinkTrustedRegularFile(
                at: claim.claimURL,
                expectedIdentity: claim.claimIdentity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
            try synchronizeDirectory(
                at: databaseURL.deletingLastPathComponent(),
                trustedRoots: trustedRoots
            )
        }
        try unlinkTrustedRegularFile(
            at: loaded.receiptURL,
            expectedIdentity: loaded.receiptIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try synchronizeDirectory(
            at: databaseURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
    }

    /// Removes staging control metadata after the formal receipt has taken
    /// ownership of the installed candidate. The formal receipt deliberately
    /// remains at its pending name until this succeeds, so a crash at any point
    /// is resumed by the commit path rather than misclassified as a staging-only
    /// rollback.
    nonisolated private static func finalizeUnavailablePortableRestoreStagingCommit(
        for databaseURL: URL,
        formalReceipt: LoadedPortableRestoreReceipt,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws {
        guard lifecycleLock.mode == .exclusive else {
            throw DatabaseError.archiveInUse
        }
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let currentFormalReceipt = try loadSolePortableRestoreReceipt(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard currentFormalReceipt.receipt == formalReceipt.receipt,
              currentFormalReceipt.receiptURL.standardizedFileURL
                == formalReceipt.receiptURL.standardizedFileURL,
              currentFormalReceipt.receiptIdentity
                == formalReceipt.receiptIdentity else {
            throw DatabaseError.migrationFailed(
                "The formal portable-recovery authority changed before staging metadata could be finalized."
            )
        }
        try removeAbandonedPortableRestoreControlFiles(
            for: databaseURL,
            lifecycleLock: lifecycleLock,
            trustedRoots: trustedRoots
        )
        let staging = try loadPortableRestoreStagingReceipt(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard staging.receipt.transactionID
                == formalReceipt.receipt.transactionID,
              staging.receipt.databasePath
                == formalReceipt.receipt.databasePath,
              staging.receipt.candidatePath
                == formalReceipt.receipt.candidatePath,
              staging.receipt.keyPlan == formalReceipt.receipt.keyPlan else {
            throw DatabaseError.migrationFailed(
                "The staging metadata does not belong to the formal portable-recovery authority."
            )
        }
        let claim = try loadPortableRestoreCandidateClaimIfPresent(
            staging: staging,
            databaseURL: databaseURL,
            trustedRoots: trustedRoots
        )
        if let claim,
           claim.claim.candidateIdentity
                != formalReceipt.receipt.candidateIdentity {
            throw DatabaseError.migrationFailed(
                "The staging candidate claim does not match the formally installed archive."
            )
        }
        let allowedControlPaths = Set(
            [staging.receiptURL.standardizedFileURL.path]
                + [claim?.claimURL.standardizedFileURL.path].compactMap { $0 }
        )
        guard try portableRestoreStagingArtifactURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        ).map({ $0.standardizedFileURL.path })
            .allSatisfy(allowedControlPaths.contains) else {
            throw DatabaseError.migrationFailed(
                "Portable-recovery staging metadata is ambiguous at the formal commit boundary."
            )
        }
        try requirePortableRestoreCandidateNamespaceAbsent(
            staging: staging.receipt,
            databaseURL: databaseURL,
            trustedRoots: trustedRoots
        )
        if let claim {
            try unlinkTrustedRegularFile(
                at: claim.claimURL,
                expectedIdentity: claim.claimIdentity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
            try synchronizeDirectory(
                at: databaseURL.deletingLastPathComponent(),
                trustedRoots: trustedRoots
            )
        }
        try unlinkTrustedRegularFile(
            at: staging.receiptURL,
            expectedIdentity: staging.receiptIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try synchronizeDirectory(
            at: databaseURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
        try requirePathIdentity(
            at: formalReceipt.receiptURL,
            expected: formalReceipt.receiptIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
    }

    /// Returns the non-secret key plan for the sole durable portable-recovery
    /// transaction. A malformed or ambiguous namespace fails closed.
    nonisolated static func pendingPortableRestoreKeyDescriptor(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> PortableRestoreKeyDescriptor? {
        let receiptURLs = try portableRestoreReceiptURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard !receiptURLs.isEmpty else { return nil }
        return try loadSolePortableRestoreReceipt(
            for: databaseURL,
            trustedRoots: trustedRoots
        ).receipt.keyPlan
    }

    nonisolated static func hasPendingPortableRestoreReceipt(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> Bool {
        try !portableRestoreReceiptURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        ).isEmpty
    }

    /// A strict, owner-only completed-manifest leaf is a permanent sentinel
    /// that the user superseded legacy state with a portable archive. Historical
    /// diagnostic JSON may later be damaged, but that must neither re-import an
    /// older legacy database nor block an otherwise healthy current archive.
    /// Cleanup separately loads only a valid manifest matching the encrypted
    /// current installation ID and otherwise preserves every recovery file.
    nonisolated static func hasCompletedPortableRestoreManifest(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> Bool {
        let manifestURLs = try portableRestoreManifestURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard !manifestURLs.isEmpty else { return false }
        for manifestURL in manifestURLs {
            _ = try regularFileIdentity(
                at: manifestURL,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
        }
        return true
    }

    /// Cheap, read-only admission check used while the caller retains its
    /// shared archive lifetime lock. The exclusive begin call always reloads
    /// and authenticates every control file after lock promotion.
    nonisolated static func hasPendingHealthyPortableRestoreValidation(
        for databaseURL: URL,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws -> Bool {
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let entries = try portableRestoreValidationEntries(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let phasesByTransaction = Dictionary(grouping: entries, by: \.transactionID)
        for transactionEntries in phasesByTransaction.values {
            if transactionEntries.contains(where: {
                $0.kind == .phase(.pending) || $0.kind == .phase(.active)
            }) {
                return true
            }
            let hasRollback = transactionEntries.contains { $0.kind == .rollback }
            let hasRolledBackTerminal = transactionEntries.contains {
                $0.kind == .phase(.rolledBack)
            }
            if hasRollback && !hasRolledBackTerminal {
                return true
            }
        }
        return false
    }

    /// Claims a pending first-open validation under the exclusive lifecycle
    /// lock, or converges a previous process's active/rollback state back to the
    /// exact content-bound healthy primary before returning.
    nonisolated static func beginHealthyPortableRestoreValidation(
        for databaseURL: URL,
        deviceKey: Data,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws -> PortableRestoreValidationStartResult {
        guard lifecycleLock.mode == .exclusive else {
            throw DatabaseError.archiveInUse
        }
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try removeAbandonedPortableRestoreControlFiles(
            for: databaseURL,
            lifecycleLock: lifecycleLock,
            trustedRoots: trustedRoots
        )
        let entries = try portableRestoreValidationEntries(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let unfinished = entries.filter {
            $0.kind == .phase(.pending) || $0.kind == .phase(.active)
        }
        guard unfinished.count <= 1 else {
            throw DatabaseError.migrationFailed(
                "Multiple healthy portable-recovery validations are unfinished; every archive state was preserved."
            )
        }

        if let entry = unfinished.first {
            let matchingEntries = entries.filter {
                $0.transactionID == entry.transactionID
            }
            let manifestURL = portableRestoreManifestURL(
                for: databaseURL,
                transactionID: entry.transactionID
            )
            let manifest = try loadCompletedPortableRestoreManifest(
                at: manifestURL,
                for: databaseURL,
                trustedRoots: trustedRoots
            )
            switch entry.kind {
            case .phase(.pending):
                guard matchingEntries.count == 1 else {
                    throw DatabaseError.migrationFailed(
                        "Pending portable-recovery validation has ambiguous sibling control state."
                    )
                }
                let pending = try loadPortableRestoreValidationControl(
                    at: entry.url,
                    phase: .pending,
                    for: databaseURL,
                    trustedRoots: trustedRoots
                )
                try requireValidationControlMatchesManifest(
                    pending,
                    manifest: manifest,
                    databaseURL: databaseURL
                )
                let active = try transitionPortableRestoreValidationControl(
                    pending,
                    to: .active,
                    for: databaseURL,
                    trustedRoots: trustedRoots
                )
                let lease = try makePortableRestoreValidationLease(
                    active: active,
                    manifest: manifest,
                    databaseURL: databaseURL
                )
                do {
                    try requireCompletedPortableRestoreArtifactState(
                        manifest.receipt,
                        databaseURL: databaseURL,
                        trustedRoots: trustedRoots
                    )
                    try requirePortableRestoreInstallationIdentity(
                        manifest.receipt,
                        at: databaseURL,
                        deviceKey: deviceKey,
                        trustedRoots: trustedRoots
                    )
                } catch {
                    let validationError = error
                    do {
                        try rollbackHealthyPortableRestoreValidation(
                            lease,
                            for: databaseURL,
                            deviceKey: deviceKey,
                            lifecycleLock: lifecycleLock,
                            trustedRoots: trustedRoots
                        )
                    } catch {
                        throw DatabaseError.migrationFailed(
                            "Portable-recovery admission validation failed and automatic rollback paused safely. Validation error: \(validationError.localizedDescription). Rollback error: \(error.localizedDescription)"
                        )
                    }
                    return .rolledBack(transactionID: lease.transactionID)
                }
                return .validate(lease)
            case .phase(.active):
                guard matchingEntries.allSatisfy({
                    $0.kind == .phase(.active) || $0.kind == .rollback
                }), matchingEntries.filter({ $0.kind == .rollback }).count <= 1 else {
                    throw DatabaseError.migrationFailed(
                        "Active portable-recovery validation has ambiguous sibling control state."
                    )
                }
                let active = try loadPortableRestoreValidationControl(
                    at: entry.url,
                    phase: .active,
                    for: databaseURL,
                    trustedRoots: trustedRoots
                )
                let lease = try makePortableRestoreValidationLease(
                    active: active,
                    manifest: manifest,
                    databaseURL: databaseURL
                )
                try rollbackHealthyPortableRestoreValidation(
                    lease,
                    for: databaseURL,
                    deviceKey: deviceKey,
                    lifecycleLock: lifecycleLock,
                    trustedRoots: trustedRoots
                )
                return .rolledBack(transactionID: lease.transactionID)
            default:
                throw DatabaseError.migrationFailed(
                    "Portable-recovery validation entered an impossible unfinished phase."
                )
            }
        }

        let rollbackTransactionIDs = Set(
            entries.compactMap { entry in
                entry.kind == .rollback ? entry.transactionID : nil
            }
        )
        for transactionID in rollbackTransactionIDs {
            _ = try validatedPortableRestoreRollbackTerminal(
                transactionID: transactionID,
                entries: entries,
                databaseURL: databaseURL,
                trustedRoots: trustedRoots
            )
        }
        try requireNoUnvalidatedCurrentHealthyPortableRestore(
            for: databaseURL,
            entries: entries,
            trustedRoots: trustedRoots
        )
        return .none
    }

    /// Returns only fully authenticated rollback terminals that still describe
    /// the archive currently open at the canonical path. The caller uses these
    /// opaque IDs solely to deduplicate a user-facing recovery notice; a stale
    /// terminal from an older archive generation is never presented as a new
    /// event.
    nonisolated static func healthyPortableRestoreRollbackNoticeTransactionIDs(
        for databaseURL: URL,
        currentInstallationID: String,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws -> [String] {
        guard isCanonicalArchiveContentIdentifier(currentInstallationID) else {
            throw DatabaseError.migrationFailed(
                "The archive installation identity is invalid while recovery notices are inspected."
            )
        }
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let canonical = try inspectPathState(
            at: databaseURL,
            trustedRoots: trustedRoots
        )
        guard canonical.format == .encryptedOrUnknown,
              let canonicalIdentity = canonical.identity else {
            return []
        }
        let entries = try portableRestoreValidationEntries(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let rollbackTransactionIDs = Set(
            entries.compactMap { entry in
                entry.kind == .rollback ? entry.transactionID : nil
            }
        )
        var matching: [String] = []
        for transactionID in rollbackTransactionIDs.sorted() {
            let terminal = try validatedPortableRestoreRollbackTerminal(
                transactionID: transactionID,
                entries: entries,
                databaseURL: databaseURL,
                trustedRoots: trustedRoots
            )
            if terminal.originalPrimaryIdentity == canonicalIdentity,
               terminal.originalPrimaryInstallationID == currentInstallationID {
                matching.append(terminal.transactionID)
            }
        }
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        return matching
    }

    /// Commits the full-open result before the caller releases exclusivity or
    /// permits any runtime writer to observe the restored archive.
    nonisolated static func completeHealthyPortableRestoreValidation(
        _ lease: PortableRestoreValidationLease,
        for databaseURL: URL,
        currentInstallationID: String,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws {
        guard lifecycleLock.mode == .exclusive else {
            throw DatabaseError.archiveInUse
        }
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let loaded = try loadPortableRestoreValidationLease(
            lease,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard loaded.manifest.receipt.candidateInstallationID == currentInstallationID else {
            throw DatabaseError.migrationFailed(
                "The fully opened portable recovery does not match its validation installation identity."
            )
        }
        try requireCompletedPortableRestoreCleanupState(
            loaded.manifest.receipt,
            databaseURL: databaseURL,
            currentInstallationID: currentInstallationID,
            requireCanonicalSidecarsAbsent: false,
            trustedRoots: trustedRoots
        )
        _ = try transitionPortableRestoreValidationControl(
            loaded.active,
            to: .passed,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
    }

    /// Restores the exact pre-swap healthy primary while preserving the failed
    /// candidate and every side file it produced under the candidate namespace.
    /// The rollback journal is installed before the first side-file rename.
    nonisolated static func rollbackHealthyPortableRestoreValidation(
        _ lease: PortableRestoreValidationLease,
        for databaseURL: URL,
        deviceKey: Data,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws {
        guard lifecycleLock.mode == .exclusive else {
            throw DatabaseError.archiveInUse
        }
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let loaded = try loadPortableRestoreValidationLease(
            lease,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let receipt = loaded.manifest.receipt
        guard receipt.version >= 3,
              receipt.origin == .knownHealthyReplacement,
              receipt.keyPlan.mode == .reusePrimary,
              sha256Hex(deviceKey) == receipt.keyPlan.targetKeySHA256,
              let original = receipt.originalPrimary,
              let expectedOriginalSHA256 = receipt.originalPrimarySHA256,
              let expectedOriginalInstallationID
                = receipt.originalPrimaryInstallationID else {
            throw DatabaseError.migrationFailed(
                "Only a content-bound healthy portable replacement may roll back automatically."
            )
        }
        let rollback = try ensurePortableRestoreValidationRollbackReceipt(
            active: loaded.active,
            manifest: loaded.manifest,
            databaseURL: databaseURL,
            trustedRoots: trustedRoots
        )
        for sidecar in rollback.receipt.candidateSidecars {
            try quarantinePortableRestoreArtifact(
                sidecar,
                trustedRoots: trustedRoots
            )
        }
        try requireNoCanonicalDatabaseSidecars(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let candidateURL = URL(fileURLWithPath: receipt.candidatePath)
        try rollbackPortableRestore(
            receipt,
            databaseURL: databaseURL,
            candidateURL: candidateURL,
            lifecycleLock: lifecycleLock,
            trustedRoots: trustedRoots
        )
        try requirePathIdentity(
            at: databaseURL,
            expected: original.identity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try requirePathIdentity(
            at: candidateURL,
            expected: receipt.candidateIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        for sidecar in rollback.receipt.candidateSidecars {
            guard try portableRestoreIdentity(
                at: URL(fileURLWithPath: sidecar.originalPath),
                trustedRoots: trustedRoots
            ) == nil else {
                throw DatabaseError.migrationFailed(
                    "A failed candidate sidecar remained beside the restored healthy primary."
                )
            }
            try requirePathIdentity(
                at: URL(fileURLWithPath: sidecar.recoveryPath),
                expected: sidecar.identity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
        }
        let restoredContent = try inspectPortableRestoreCandidateContent(
            at: databaseURL,
            deviceKey: deviceKey,
            expectedIdentity: original.identity,
            transactionID: nil,
            trustedRoots: trustedRoots
        )
        guard restoredContent.encryptedSHA256 == expectedOriginalSHA256,
              restoredContent.installationID == expectedOriginalInstallationID else {
            throw DatabaseError.migrationFailed(
                "The restored healthy primary no longer matches its receipt-bound content."
            )
        }
        try requirePathIdentity(
            at: rollback.url,
            expected: rollback.identity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        _ = try transitionPortableRestoreValidationControl(
            loaded.active,
            to: .rolledBack,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
    }

    /// A known-healthy replacement retains the previous archive only until its
    /// completed manifest has durably taken over. If the process stops between
    /// manifest publication and exact-identity cleanup, startup finishes that
    /// cleanup before opening the restored archive. Unavailable recovery never
    /// enters this path and keeps its old archive set for support-led rollback.
    nonisolated static func hasPendingCompletedPortableRestoreCleanup(
        for databaseURL: URL,
        currentInstallationID: String,
        trustedRoots: TrustedPathScope
    ) throws -> Bool {
        guard isCanonicalArchiveContentIdentifier(currentInstallationID) else {
            throw DatabaseError.migrationFailed(
                "The current archive installation identity is invalid."
            )
        }
        var matchingManifestCount = 0
        var cleanupPending = false
        for manifestURL in try portableRestoreManifestURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        ) {
            guard let loaded = try? loadCompletedPortableRestoreManifest(
                at: manifestURL,
                for: databaseURL,
                trustedRoots: trustedRoots
            ) else { continue }
            let receipt = loaded.receipt
            guard receipt.version >= portableRestoreContentBindingVersion,
                  receipt.origin == .knownHealthyReplacement,
                  receipt.candidateInstallationID == currentInstallationID else {
                continue
            }
            matchingManifestCount += 1
            try requirePassedPortableRestoreValidation(
                for: loaded,
                databaseURL: databaseURL,
                trustedRoots: trustedRoots
            )
            try requireCompletedPortableRestoreCleanupState(
                receipt,
                databaseURL: databaseURL,
                currentInstallationID: currentInstallationID,
                requireCanonicalSidecarsAbsent: false,
                trustedRoots: trustedRoots
            )
            cleanupPending = try completedPortableRestoreRecoveryArtifactsRemain(
                receipt,
                trustedRoots: trustedRoots
            )
        }
        guard matchingManifestCount <= 1 else {
            throw DatabaseError.migrationFailed(
                "Multiple completed portable-recovery manifests claim cleanup authority over the canonical archive."
            )
        }
        return cleanupPending
    }

    nonisolated static func finalizeCompletedPortableRestoreCleanup(
        for databaseURL: URL,
        deviceKey: Data,
        currentInstallationID: String,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws {
        guard lifecycleLock.mode == .exclusive else {
            throw DatabaseError.archiveInUse
        }
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard isCanonicalArchiveContentIdentifier(currentInstallationID) else {
            throw DatabaseError.migrationFailed(
                "The current archive installation identity is invalid."
            )
        }
        var matching: LoadedPortableRestoreReceipt?
        for manifestURL in try portableRestoreManifestURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        ) {
            guard let loaded = try? loadCompletedPortableRestoreManifest(
                at: manifestURL,
                for: databaseURL,
                trustedRoots: trustedRoots
            ) else { continue }
            guard loaded.receipt.version >= portableRestoreContentBindingVersion,
                  loaded.receipt.origin == .knownHealthyReplacement,
                  loaded.receipt.candidateInstallationID == currentInstallationID else {
                continue
            }
            guard matching == nil else {
                throw DatabaseError.migrationFailed(
                    "Multiple completed portable-recovery manifests claim cleanup authority over the canonical archive."
                )
            }
            matching = loaded
        }
        guard let matching else { return }
        try requirePassedPortableRestoreValidation(
            for: matching,
            databaseURL: databaseURL,
            trustedRoots: trustedRoots
        )
        try requirePortableRestoreInstallationIdentity(
            matching.receipt,
            at: databaseURL,
            deviceKey: deviceKey,
            trustedRoots: trustedRoots
        )
        try removeCompletedPortableRestoreRecoveryArtifacts(
            matching.receipt,
            manifestURL: matching.receiptURL,
            manifestIdentity: matching.receiptIdentity,
            databaseURL: databaseURL,
            deviceKey: deviceKey,
            currentInstallationID: currentInstallationID,
            trustedRoots: trustedRoots
        )
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
    }

    /// Deletes only a verified transaction-marked candidate when no durable
    /// receipt owns it. Used to unwind failures before the commit boundary.
    nonisolated static func hasPortableRestoreCandidateArtifacts(
        at candidateURL: URL,
        for databaseURL: URL,
        transactionID: String,
        trustedRoots: TrustedPathScope
    ) throws -> Bool {
        guard let parsedID = UUID(uuidString: transactionID),
              parsedID.uuidString == transactionID,
              candidateURL.standardizedFileURL == portableRestoreCandidateURL(
                for: databaseURL,
                transactionID: transactionID
              ).standardizedFileURL else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery candidate namespace is malformed."
            )
        }
        let urls = [candidateURL] + ["-wal", "-shm", "-journal"].map {
            URL(fileURLWithPath: candidateURL.path + $0)
        }
        return try urls.contains {
            try pathEntryMetadata(at: $0, trustedRoots: trustedRoots) != nil
        }
    }

    nonisolated static func discardUncommittedPortableRestoreCandidate(
        at candidateURL: URL,
        for databaseURL: URL,
        transactionID: String,
        deviceKey: Data,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let parsedID = UUID(uuidString: transactionID),
              parsedID.uuidString == transactionID,
              candidateURL.standardizedFileURL == portableRestoreCandidateURL(
                for: databaseURL,
                transactionID: transactionID
              ).standardizedFileURL,
              try portableRestoreReceiptURLs(
                for: databaseURL,
                trustedRoots: trustedRoots
              ).isEmpty else {
            throw DatabaseError.migrationFailed(
                "A durable portable-recovery receipt owns this candidate; it was preserved."
            )
        }
        try requireNoCanonicalDatabaseSidecars(
            for: candidateURL,
            trustedRoots: trustedRoots
        )
        try verifyPortableRestoreMarker(
            at: candidateURL,
            deviceKey: deviceKey,
            transactionID: transactionID,
            trustedRoots: trustedRoots
        )
        let identity = try regularFileIdentity(
            at: candidateURL,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try unlinkTrustedRegularFile(
            at: candidateURL,
            expectedIdentity: identity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try synchronizeDirectory(
            at: candidateURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
    }

    /// Captures the unavailable archive and every canonical SQLite sidecar in
    /// an identity-bound durable receipt. The caller must hold the exclusive
    /// lifecycle lock. No existing archive path is renamed by this phase.
    nonisolated static func prepareUnavailablePortableRestore(
        from candidateURL: URL,
        at databaseURL: URL,
        transactionID: UUID,
        keyPlan: PortableRestoreKeyDescriptor,
        origin: PortableRestoreOrigin = .unavailableRecovery,
        deviceKey: Data,
        expectedCandidateContent: PortableRestoreCandidateContent,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws {
        guard lifecycleLock.mode == .exclusive else {
            throw DatabaseError.archiveInUse
        }
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let identifier = transactionID.uuidString
        try DatabaseKeyStore.validatePortableRestoreKeyDescriptor(keyPlan)
        guard keyPlan.transactionID == identifier,
              candidateURL.standardizedFileURL
                == portableRestoreCandidateURL(
                    for: databaseURL,
                    transactionID: identifier
                ).standardizedFileURL,
              try portableRestoreReceiptURLs(
                for: databaseURL,
                trustedRoots: trustedRoots
              ).isEmpty else {
            throw DatabaseError.migrationFailed(
                "A portable-recovery transaction is malformed or already pending. Existing recovery files were preserved."
            )
        }

        let staging = try loadPortableRestoreStagingReceipt(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard let claim = try loadPortableRestoreCandidateClaimIfPresent(
            staging: staging,
            databaseURL: databaseURL,
            trustedRoots: trustedRoots
        ), staging.receipt.transactionID == identifier,
           staging.receipt.keyPlan == keyPlan,
           staging.receipt.candidatePath == candidateURL.standardizedFileURL.path else {
            throw DatabaseError.migrationFailed(
                "The verified portable-recovery candidate lacks its matching durable staging claim."
            )
        }
        let allowedStagingPaths = Set([
            staging.receiptURL.standardizedFileURL.path,
            claim.claimURL.standardizedFileURL.path,
        ])
        guard try portableRestoreStagingArtifactURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        ).map({ $0.standardizedFileURL.path })
            .allSatisfy(allowedStagingPaths.contains) else {
            throw DatabaseError.migrationFailed(
                "Portable-recovery staging contains ambiguous control files."
            )
        }

        let candidateContent = try inspectPortableRestoreCandidateContent(
            at: candidateURL,
            deviceKey: deviceKey,
            expectedIdentity: claim.claim.candidateIdentity,
            transactionID: identifier,
            trustedRoots: trustedRoots
        )
        guard candidateContent == expectedCandidateContent else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery candidate changed after materialization and was not authorized."
            )
        }
        let candidateIdentity = candidateContent.identity

        let originalPrimary = try portableRestoreArtifactIfPresent(
            role: "primary",
            originalURL: databaseURL,
            recoveryURL: portableRestoreRecoveryURL(
                for: databaseURL,
                transactionID: identifier,
                role: "primary"
            ),
            trustedRoots: trustedRoots
        )
        let originalPrimaryContent: PortableRestoreCandidateContent?
        if origin == .knownHealthyReplacement {
            guard let originalPrimary else {
                throw DatabaseError.migrationFailed(
                    "A healthy portable replacement lost its original primary before content attestation."
                )
            }
            originalPrimaryContent = try inspectPortableRestoreCandidateContent(
                at: databaseURL,
                deviceKey: deviceKey,
                expectedIdentity: originalPrimary.identity,
                transactionID: nil,
                trustedRoots: trustedRoots
            )
        } else {
            originalPrimaryContent = nil
        }
        var sidecars: [PortableRestoreArtifact] = []
        for role in ["wal", "shm", "journal"] {
            let suffix = "-\(role)"
            if let artifact = try portableRestoreArtifactIfPresent(
                role: role,
                originalURL: URL(fileURLWithPath: databaseURL.path + suffix),
                recoveryURL: portableRestoreRecoveryURL(
                    for: databaseURL,
                    transactionID: identifier,
                    role: role
                ),
                trustedRoots: trustedRoots
            ) {
                sidecars.append(artifact)
            }
        }
        let identities = [candidateIdentity]
            + [originalPrimary?.identity].compactMap { $0 }
            + sidecars.map(\.identity)
        guard Set(identities.map { "\($0.device):\($0.inode)" }).count == identities.count else {
            throw DatabaseError.migrationFailed(
                "Portable recovery found aliased archive artifacts and changed nothing."
            )
        }

        let receipt = PortableRestoreReceipt(
            version: portableRestoreReceiptVersion,
            transactionID: identifier,
            databasePath: databaseURL.standardizedFileURL.path,
            candidatePath: candidateURL.standardizedFileURL.path,
            candidateIdentity: candidateIdentity,
            candidateSHA256: candidateContent.encryptedSHA256,
            candidateInstallationID: candidateContent.installationID,
            originalPrimarySHA256: originalPrimaryContent?.encryptedSHA256,
            originalPrimaryInstallationID: originalPrimaryContent?.installationID,
            originalPrimary: originalPrimary,
            retainedArtifacts: sidecars,
            keyPlan: keyPlan,
            origin: origin
        )
        _ = try writePortableRestoreReceipt(
            receipt,
            to: portableRestoreReceiptURL(
                for: databaseURL,
                transactionID: identifier
            ),
            trustedRoots: trustedRoots
        )
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
    }

    /// Resumes or completes the receipt-owned atomic install. Old primary and
    /// SQLite sidecars remain at explicit recovery names; nothing is deleted.
    nonisolated static func installPendingPortableRestore(
        for databaseURL: URL,
        deviceKey: Data,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws {
        guard lifecycleLock.mode == .exclusive else {
            throw DatabaseError.archiveInUse
        }
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let loaded = try loadSolePortableRestoreReceipt(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let receipt = loaded.receipt
        let candidateURL = URL(fileURLWithPath: receipt.candidatePath)
        var resumedInstalledState = false

        // If a previous launch durably elected rollback after discovering that
        // this already-installed candidate could not be attested, resume that
        // rollback before attempting to open the same failed candidate again.
        if try rollbackInstalledHealthyPortableRestoreFromFormalReceipt(
            loaded,
            databaseURL: databaseURL,
            deviceKey: deviceKey,
            lifecycleLock: lifecycleLock,
            trustedRoots: trustedRoots,
            createAuthorityIfNeeded: false
        ) {
            throw DatabaseError.migrationFailed(
                "A previously installed portable replacement failed validation; Chronicle restored the exact receipt-bound healthy archive. Restart Chronicle to continue."
            )
        }

        do {
            for artifact in receipt.retainedArtifacts {
                try quarantinePortableRestoreArtifact(
                    artifact,
                    trustedRoots: trustedRoots
                )
            }
            let canonicalIdentity = try portableRestoreIdentity(
                at: databaseURL,
                trustedRoots: trustedRoots
            )
            let candidatePathIdentity = try portableRestoreIdentity(
                at: candidateURL,
                trustedRoots: trustedRoots
            )
            let wasAlreadyInstalled = canonicalIdentity == receipt.candidateIdentity
                && candidatePathIdentity == nil
            resumedInstalledState = wasAlreadyInstalled
            if wasAlreadyInstalled {
                try requireCompletedPortableRestoreArtifactState(
                    receipt,
                    databaseURL: databaseURL,
                    requireCanonicalSidecarsAbsent: false,
                    trustedRoots: trustedRoots
                )
                try recoverInstalledPortableRestoreFinalizationIfNeeded(
                    receipt,
                    databaseURL: databaseURL,
                    deviceKey: deviceKey,
                    trustedRoots: trustedRoots
                )
            } else {
                try installPortableRestorePrimary(
                    receipt,
                    databaseURL: databaseURL,
                    candidateURL: candidateURL,
                    deviceKey: deviceKey,
                    lifecycleLock: lifecycleLock,
                    trustedRoots: trustedRoots
                )
            }
            try requireCompletedPortableRestoreArtifactState(
                receipt,
                databaseURL: databaseURL,
                trustedRoots: trustedRoots
            )
            if wasAlreadyInstalled {
                try requirePortableRestoreInstallationIdentity(
                    receipt,
                    at: databaseURL,
                    deviceKey: deviceKey,
                    trustedRoots: trustedRoots
                )
            } else {
                // Re-attest after the atomic rename as well as before it. A
                // same-inode rewrite in the narrow swap window must not become
                // installed state merely because it retained the marker.
                try requirePortableRestoreCandidateContentBinding(
                    receipt,
                    at: databaseURL,
                    deviceKey: deviceKey,
                    trustedRoots: trustedRoots
                )
            }
            try verifyEncryptedDatabase(
                at: databaseURL,
                key: deviceKey,
                trustedRoots: trustedRoots
            )
            let markerPresent = try portableRestoreMarkerIsPresent(
                at: databaseURL,
                deviceKey: deviceKey,
                transactionID: receipt.transactionID,
                trustedRoots: trustedRoots
            )
            guard markerPresent || wasAlreadyInstalled else {
                throw DatabaseError.migrationFailed(
                    "A newly installed restored archive lost its transaction marker before finalization."
                )
            }
            try synchronizeFile(at: databaseURL, trustedRoots: trustedRoots)
            try synchronizeDirectory(
                at: databaseURL.deletingLastPathComponent(),
                trustedRoots: trustedRoots
            )
            try requirePathIdentity(
                at: loaded.receiptURL,
                expected: loaded.receiptIdentity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
            try validateArchiveLifecycleLock(
                lifecycleLock,
                for: databaseURL,
                trustedRoots: trustedRoots
            )
        } catch {
            let installationError = error
            if receipt.version >= 3,
               receipt.origin == .knownHealthyReplacement {
                do {
                    let rolledBack = try rollbackInstalledHealthyPortableRestoreFromFormalReceipt(
                        loaded,
                        databaseURL: databaseURL,
                        deviceKey: deviceKey,
                        lifecycleLock: lifecycleLock,
                        trustedRoots: trustedRoots,
                        createAuthorityIfNeeded: true
                    )
                    guard rolledBack else {
                        throw DatabaseError.migrationFailed(
                            "The healthy portable replacement did not create rollback authority."
                        )
                    }
                } catch {
                    throw DatabaseError.migrationFailed(
                        "Portable recovery could not validate its replacement and preserved every provable archive state for restart convergence. Original error: \(installationError.localizedDescription). Rollback error: \(error.localizedDescription)"
                    )
                }
                throw DatabaseError.migrationFailed(
                    "The portable replacement failed durable validation, so Chronicle restored the exact receipt-bound healthy archive and terminalized this attempt. Restart Chronicle to continue. Error: \(installationError.localizedDescription)"
                )
            }
            if resumedInstalledState {
                throw DatabaseError.migrationFailed(
                    "Portable recovery reached its installed state and paused before finalization; the restored archive and previous recovery set were preserved. Restart Chronicle to continue. Error: \(installationError.localizedDescription)"
                )
            }
            var rollbackFailure: Error?
            do {
                try rollbackPortableRestore(
                    receipt,
                    databaseURL: databaseURL,
                    candidateURL: candidateURL,
                    lifecycleLock: lifecycleLock,
                    trustedRoots: trustedRoots
                )
            } catch {
                rollbackFailure = error
            }
            if let rollbackFailure {
                throw DatabaseError.migrationFailed(
                    "Portable recovery paused with both archive states preserved; restart Chronicle to reconcile it. Original error: \(installationError.localizedDescription). Rollback error: \(rollbackFailure.localizedDescription)"
                )
            }
            throw installationError
        }
    }

    /// Converts an installed version-3 healthy formal receipt into the same
    /// manifest-owned rollback transaction used by failed first-open
    /// validation. Pending -> active is durable before the formal receipt is
    /// promoted, so a crash cannot make the failed candidate eligible for a
    /// fresh install attempt on the next launch.
    nonisolated private static func rollbackInstalledHealthyPortableRestoreFromFormalReceipt(
        _ formalReceipt: LoadedPortableRestoreReceipt,
        databaseURL: URL,
        deviceKey: Data,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope,
        createAuthorityIfNeeded: Bool
    ) throws -> Bool {
        let receipt = formalReceipt.receipt
        guard receipt.version >= 3,
              receipt.origin == .knownHealthyReplacement else { return false }
        guard lifecycleLock.mode == .exclusive else {
            throw DatabaseError.archiveInUse
        }
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try removeAbandonedPortableRestoreControlFiles(
            for: databaseURL,
            lifecycleLock: lifecycleLock,
            trustedRoots: trustedRoots
        )

        let entries = try portableRestoreValidationEntries(
            for: databaseURL,
            trustedRoots: trustedRoots
        ).filter { $0.transactionID == receipt.transactionID }
        let active: LoadedPortableRestoreValidationControl
        let pending = entries.filter { $0.kind == .phase(.pending) }
        let existingActive = entries.filter { $0.kind == .phase(.active) }
        let rollbackEntries = entries.filter { $0.kind == .rollback }
        if entries.isEmpty {
            guard createAuthorityIfNeeded else { return false }
            let created = try ensurePendingPortableRestoreValidationControl(
                for: formalReceipt,
                databaseURL: databaseURL,
                trustedRoots: trustedRoots
            )
            active = try transitionPortableRestoreValidationControl(
                created,
                to: .active,
                for: databaseURL,
                trustedRoots: trustedRoots
            )
        } else if pending.count == 1,
                  existingActive.isEmpty,
                  rollbackEntries.isEmpty,
                  entries.count == 1 {
            let loadedPending = try loadPortableRestoreValidationControl(
                at: pending[0].url,
                phase: .pending,
                for: databaseURL,
                trustedRoots: trustedRoots
            )
            try requireValidationControlMatchesManifest(
                loadedPending,
                manifest: formalReceipt,
                databaseURL: databaseURL
            )
            active = try transitionPortableRestoreValidationControl(
                loadedPending,
                to: .active,
                for: databaseURL,
                trustedRoots: trustedRoots
            )
        } else if existingActive.count == 1,
                  pending.isEmpty,
                  rollbackEntries.count <= 1,
                  entries.count == existingActive.count + rollbackEntries.count {
            active = try loadPortableRestoreValidationControl(
                at: existingActive[0].url,
                phase: .active,
                for: databaseURL,
                trustedRoots: trustedRoots
            )
            try requireValidationControlMatchesManifest(
                active,
                manifest: formalReceipt,
                databaseURL: databaseURL
            )
        } else {
            throw DatabaseError.migrationFailed(
                "The installed healthy portable replacement has ambiguous rollback control state."
            )
        }

        let manifestURL = portableRestoreManifestURL(
            for: databaseURL,
            transactionID: receipt.transactionID
        )
        guard try portableRestoreIdentity(
            at: manifestURL,
            trustedRoots: trustedRoots
        ) == nil else {
            throw DatabaseError.migrationFailed(
                "The installed healthy portable replacement has both a formal receipt and completed manifest."
            )
        }
        try requirePathIdentity(
            at: formalReceipt.receiptURL,
            expected: formalReceipt.receiptIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try renameExclusively(
            from: formalReceipt.receiptURL,
            to: manifestURL,
            trustedRoots: trustedRoots
        )
        try synchronizeDirectory(
            at: databaseURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
        guard try portableRestoreIdentity(
            at: formalReceipt.receiptURL,
            trustedRoots: trustedRoots
        ) == nil else {
            throw DatabaseError.migrationFailed(
                "The failed portable replacement's formal receipt remained after manifest promotion."
            )
        }
        try requirePathIdentity(
            at: manifestURL,
            expected: formalReceipt.receiptIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        let manifest = try loadCompletedPortableRestoreManifest(
            at: manifestURL,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try requireValidationControlMatchesManifest(
            active,
            manifest: manifest,
            databaseURL: databaseURL
        )
        let lease = try makePortableRestoreValidationLease(
            active: active,
            manifest: manifest,
            databaseURL: databaseURL
        )
        try rollbackHealthyPortableRestoreValidation(
            lease,
            for: databaseURL,
            deviceKey: deviceKey,
            lifecycleLock: lifecycleLock,
            trustedRoots: trustedRoots
        )
        return true
    }

    /// Removes the internal transaction marker and atomically promotes the
    /// receipt to a completed recovery manifest. The retained old archive set
    /// remains available for support-led rollback.
    nonisolated static func finalizePendingPortableRestore(
        for databaseURL: URL,
        deviceKey: Data,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws {
        guard lifecycleLock.mode == .exclusive else {
            throw DatabaseError.archiveInUse
        }
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let loaded = try loadSolePortableRestoreReceipt(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try requireCompletedPortableRestoreArtifactState(
            loaded.receipt,
            databaseURL: databaseURL,
            trustedRoots: trustedRoots
        )
        try requirePortableRestoreInstallationIdentity(
            loaded.receipt,
            at: databaseURL,
            deviceKey: deviceKey,
            trustedRoots: trustedRoots
        )
        try verifyEncryptedDatabase(at: databaseURL, key: deviceKey, trustedRoots: trustedRoots)

        let opened = try openEncryptedDatabase(
            at: databaseURL,
            keyMaterial: .raw(deviceKey),
            createIfMissing: false,
            reconcilePendingInPlaceMigrationArtifacts: false,
            trustedRoots: trustedRoots
        )
        var openedIsClosed = false
        defer {
            if !openedIsClosed {
                sqlite3_close(opened.handle)
            }
        }
        let markerTableCount = try scalarInt64(
            on: opened.handle,
            sql: "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = '\(portableRestoreMarkerTable)';"
        )
        guard markerTableCount == 0 || markerTableCount == 1 else {
            throw DatabaseError.migrationFailed(
                "The restored archive has an ambiguous portable-recovery marker."
            )
        }
        if markerTableCount == 1 {
            try requirePortableRestoreMarker(
                on: opened.handle,
                transactionID: loaded.receipt.transactionID
            )
            try execute(
                on: opened.handle,
                sql: "DROP TABLE \(portableRestoreMarkerTable);"
            )
            try execute(on: opened.handle, sql: "PRAGMA wal_checkpoint(TRUNCATE);")
            try execute(on: opened.handle, sql: "PRAGMA journal_mode=DELETE;")
        }
        let closeResult = sqlite3_close_v2(opened.handle)
        openedIsClosed = closeResult == SQLITE_OK
        guard closeResult == SQLITE_OK else {
            throw DatabaseError.migrationFailed(
                "Could not close the restored archive while finalizing recovery."
            )
        }
        try requireNoCanonicalDatabaseSidecars(for: databaseURL, trustedRoots: trustedRoots)
        try verifyEncryptedDatabase(at: databaseURL, key: deviceKey, trustedRoots: trustedRoots)
        try synchronizeFile(at: databaseURL, trustedRoots: trustedRoots)

        if try hasPortableRestoreStagingArtifacts(
            for: databaseURL,
            trustedRoots: trustedRoots
        ) {
            try finalizeUnavailablePortableRestoreStagingCommit(
                for: databaseURL,
                formalReceipt: loaded,
                lifecycleLock: lifecycleLock,
                trustedRoots: trustedRoots
            )
        }

        let pendingValidation: LoadedPortableRestoreValidationControl?
        if loaded.receipt.version >= 3,
           loaded.receipt.origin == .knownHealthyReplacement {
            try removeAbandonedPortableRestoreControlFiles(
                for: databaseURL,
                lifecycleLock: lifecycleLock,
                trustedRoots: trustedRoots
            )
            pendingValidation = try ensurePendingPortableRestoreValidationControl(
                for: loaded,
                databaseURL: databaseURL,
                trustedRoots: trustedRoots
            )
        } else {
            pendingValidation = nil
        }

        let manifestURL = portableRestoreManifestURL(
            for: databaseURL,
            transactionID: loaded.receipt.transactionID
        )
        try renameExclusively(
            from: loaded.receiptURL,
            to: manifestURL,
            trustedRoots: trustedRoots
        )
        try synchronizeDirectory(
            at: databaseURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
        try requirePathIdentity(
            at: manifestURL,
            expected: loaded.receiptIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        if let pendingValidation {
            try requirePathIdentity(
                at: pendingValidation.url,
                expected: pendingValidation.identity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
            let completed = try loadCompletedPortableRestoreManifest(
                at: manifestURL,
                for: databaseURL,
                trustedRoots: trustedRoots
            )
            try requireValidationControlMatchesManifest(
                pendingValidation,
                manifest: completed,
                databaseURL: databaseURL
            )
        }
    }

    /// Removes only stale restore candidates that prove they are intact
    /// SQLCipher archives for the current device key. Unknown or partial leaves
    /// are preserved for explicit diagnostics instead of being guessed away.
    @discardableResult
    nonisolated static func removeVerifiedPortableRestoreCandidates(
        for databaseURL: URL,
        deviceKey: Data,
        trustedRoots: TrustedPathScope
    ) throws -> [URL] {
        try verifyEncryptedDatabase(at: databaseURL, key: deviceKey, trustedRoots: trustedRoots)
        var residuals: [URL] = []
        var removedAny = false
        for candidateURL in try portableRestoreCandidateURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        ) {
            do {
                let state = try inspectPathState(at: candidateURL, trustedRoots: trustedRoots)
                guard let identity = state.identity,
                      identity.linkCount == 1,
                      state.format == .encryptedOrUnknown else {
                    residuals.append(candidateURL)
                    continue
                }
                try requireNoCanonicalDatabaseSidecars(
                    for: candidateURL,
                    trustedRoots: trustedRoots
                )
                try verifyEncryptedDatabase(
                    at: candidateURL,
                    key: deviceKey,
                    trustedRoots: trustedRoots
                )
                try unlinkTrustedRegularFile(
                    at: candidateURL,
                    expectedIdentity: identity,
                    trustedRoots: trustedRoots
                )
                removedAny = true
            } catch {
                residuals.append(candidateURL)
            }
        }
        if removedAny {
            try synchronizeDirectory(
                at: databaseURL.deletingLastPathComponent(),
                trustedRoots: trustedRoots
            )
        }
        return residuals
    }

    nonisolated private struct PortableArchiveHeader {
        let formatVersion: Int64
        let createdAt: Int64
    }

    /// Reads the singleton identity used to compare the live database with a
    /// locally remembered backup receipt. This is advisory state only; restore
    /// authorization continues to rely on the passphrase, integrity checks,
    /// and identity-bound filesystem receipts.
    nonisolated static func archiveContentIdentity(
        on connection: OpaquePointer
    ) throws -> ArchiveContentIdentity {
        let sql = """
        SELECT singleton, installation_id, revision_token
        FROM \(archiveContentIdentityTable)
        LIMIT 2;
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else {
            throw DatabaseError.openFailed(
                "The archive content identity is missing or unreadable: \(sqliteMessage(connection))"
            )
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              sqlite3_column_type(statement, 0) == SQLITE_INTEGER,
              sqlite3_column_int64(statement, 0) == 1,
              sqlite3_column_type(statement, 1) == SQLITE_TEXT,
              sqlite3_column_type(statement, 2) == SQLITE_TEXT,
              let installationBytes = sqlite3_column_text(statement, 1),
              let revisionBytes = sqlite3_column_text(statement, 2) else {
            throw DatabaseError.openFailed(
                "The archive content identity has an invalid shape."
            )
        }
        let identity = ArchiveContentIdentity(
            installationID: String(cString: installationBytes),
            revisionToken: String(cString: revisionBytes)
        )
        guard identity.isValid, sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.openFailed(
                "The archive content identity is ambiguous or invalid."
            )
        }
        return identity
    }

    /// A restored archive becomes a new local installation. Replacing the
    /// embedded identity before the candidate is installed guarantees that a
    /// receipt belonging to either the replaced database or the archive's
    /// source machine cannot report the restored history as already backed up.
    nonisolated private static func rotateArchiveContentIdentity(
        on connection: OpaquePointer
    ) throws {
        try execute(
            on: connection,
            sql: """
            DROP TABLE IF EXISTS \(archiveContentIdentityTable);
            CREATE TABLE \(archiveContentIdentityTable) (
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
            INSERT INTO \(archiveContentIdentityTable) (
                singleton, installation_id, revision_token
            ) VALUES (
                1, lower(hex(randomblob(16))), lower(hex(randomblob(16)))
            );
            """
        )
        _ = try archiveContentIdentity(on: connection)
    }

    /// Metadata is a single-row trust boundary. Reject duplicate rows and
    /// SQLite's permissive type coercions so an ambiguous archive can never be
    /// summarized or restored.
    nonisolated private static func readPortableArchiveHeader(
        on connection: OpaquePointer
    ) throws -> PortableArchiveHeader {
        let sql = "SELECT format_version, created_at FROM \(portableArchiveMetadataTable) LIMIT 2;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else {
            throw DatabaseError.encryptionFailed(
                "The portable archive metadata is missing or unreadable: \(sqliteMessage(connection))"
            )
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              sqlite3_column_type(statement, 0) == SQLITE_INTEGER,
              sqlite3_column_type(statement, 1) == SQLITE_INTEGER else {
            throw DatabaseError.encryptionFailed(
                "The portable archive metadata has an invalid shape."
            )
        }
        let header = PortableArchiveHeader(
            formatVersion: sqlite3_column_int64(statement, 0),
            createdAt: sqlite3_column_int64(statement, 1)
        )
        guard header.formatVersion > 0, header.createdAt >= 0,
              sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.encryptionFailed(
                "The portable archive metadata is ambiguous or invalid."
            )
        }
        return header
    }

    @discardableResult
    nonisolated private static func requirePortableArchiveMetadata(
        on connection: OpaquePointer
    ) throws -> PortableArchiveHeader {
        let header = try readPortableArchiveHeader(on: connection)
        guard header.formatVersion == portableArchiveFormatVersion else {
            throw DatabaseError.encryptionFailed(
                "This portable archive format is not supported by this version of Chronicle."
            )
        }
        let requiredTables = [
            "Activities",
            "Markers",
            "Tags",
            "SchemaMigrations",
            "RawEvents",
            "WorkBlocks",
            "ReviewSnapshots",
        ]
        for table in requiredTables {
            let count = try scalarInt64(
                on: connection,
                sql: "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = '\(table)';"
            )
            guard count == 1 else {
                throw DatabaseError.encryptionFailed(
                    "The portable archive is missing required Chronicle data."
                )
            }
        }
        return header
    }

    /// Portable format compatibility is stricter than SQLite integrity. A
    /// future Chronicle build can produce a perfectly valid SQLCipher database
    /// whose migrations this build does not understand. Reject that archive
    /// while the live history is still untouched, and also reject broken
    /// foreign-key relationships that `integrity_check` intentionally ignores.
    nonisolated private static func requirePortableArchiveSchemaCompatibility(
        on connection: OpaquePointer
    ) throws {
        var tableInfo: OpaquePointer?
        guard sqlite3_prepare_v2(
            connection,
            "PRAGMA table_info(SchemaMigrations);",
            -1,
            &tableInfo,
            nil
        ) == SQLITE_OK else {
            throw DatabaseError.encryptionFailed(
                "The portable archive migration ledger is unreadable."
            )
        }
        defer { sqlite3_finalize(tableInfo) }
        var hasName = false
        var hasLegacyID = false
        while true {
            let step = sqlite3_step(tableInfo)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW,
                  let bytes = sqlite3_column_text(tableInfo, 1) else {
                throw DatabaseError.encryptionFailed(
                    "The portable archive migration ledger has an invalid shape."
                )
            }
            let column = String(cString: bytes)
            if column == "name" { hasName = true }
            if column == "id" { hasLegacyID = true }
        }
        guard hasName != hasLegacyID else {
            throw DatabaseError.encryptionFailed(
                "The portable archive migration ledger has an ambiguous identifier column."
            )
        }

        let migrationColumn = hasName ? "name" : "id"
        var migrations: OpaquePointer?
        guard sqlite3_prepare_v2(
            connection,
            "SELECT \(migrationColumn) FROM SchemaMigrations;",
            -1,
            &migrations,
            nil
        ) == SQLITE_OK else {
            throw DatabaseError.encryptionFailed(
                "The portable archive migration history could not be read."
            )
        }
        defer { sqlite3_finalize(migrations) }
        var observed = Set<String>()
        while true {
            let step = sqlite3_step(migrations)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW,
                  sqlite3_column_type(migrations, 0) == SQLITE_TEXT,
                  let bytes = sqlite3_column_text(migrations, 0) else {
                throw DatabaseError.encryptionFailed(
                    "The portable archive migration history is malformed."
                )
            }
            let identifier = String(cString: bytes)
            guard supportedSchemaMigrationIDs.contains(identifier),
                  observed.insert(identifier).inserted else {
                throw DatabaseError.encryptionFailed(
                    "This portable archive was created by an incompatible Chronicle schema."
                )
            }
        }

        // Migration 13 is additive so archives produced by an older Chronicle
        // remain valid without either of these schema elements. Once an archive
        // claims the migration, however, accepting only half of its shape would
        // turn "no frozen notes" into an ambiguous mix of legacy and damaged
        // history. Validate the declaration before a restore can touch the live
        // archive.
        if observed.contains("2026_13_review_snapshot_notes") {
            let snapshotNotesTableCount = try scalarInt64(
                on: connection,
                sql: """
                SELECT COUNT(*)
                FROM sqlite_master
                WHERE type = 'table' AND name = 'ReviewSnapshotNotes';
                """
            )
            let captureVersionColumnCount = try scalarInt64(
                on: connection,
                sql: """
                SELECT COUNT(*)
                FROM pragma_table_info('ReviewSnapshots')
                WHERE name = 'notes_capture_version';
                """
            )
            guard snapshotNotesTableCount == 1,
                  captureVersionColumnCount == 1 else {
                throw DatabaseError.encryptionFailed(
                    "This portable archive has an incomplete reviewed-notes schema."
                )
            }
        }

        var foreignKeyCheck: OpaquePointer?
        guard sqlite3_prepare_v2(
            connection,
            "PRAGMA foreign_key_check;",
            -1,
            &foreignKeyCheck,
            nil
        ) == SQLITE_OK else {
            throw DatabaseError.encryptionFailed(
                "The portable archive relationship check could not start."
            )
        }
        defer { sqlite3_finalize(foreignKeyCheck) }
        guard sqlite3_step(foreignKeyCheck) == SQLITE_DONE else {
            throw DatabaseError.encryptionFailed(
                "The portable archive contains broken data relationships."
            )
        }
    }

    nonisolated private static func makePortableArchiveInspection(
        on connection: OpaquePointer,
        at archiveURL: URL,
        expectedPathState: InspectedPathState,
        cancellation: PortableArchiveInspectionCancellation? = nil,
        trustedRoots: TrustedPathScope
    ) throws -> PortableArchiveInspection {
        guard let expectedIdentity = expectedPathState.identity else {
            throw PortableArchiveError.sourceIsNotRegularFile
        }
        let header = try requirePortableArchiveMetadata(on: connection)
        let summary = try portableArchiveContentSummary(on: connection)
        try requireDatabaseHandleHasNotMoved(connection)
        let sourceToken = try portableArchiveSourceToken(
            at: archiveURL,
            expectedPathState: expectedPathState,
            cancellation: cancellation,
            trustedRoots: trustedRoots
        )
        guard sourceToken.identity == expectedIdentity else {
            throw PortableArchiveError.sourceChangedAfterInspection
        }
        try requireDatabaseHandleHasNotMoved(connection)
        return PortableArchiveInspection(
            sourceToken: sourceToken,
            createdAt: header.createdAt,
            archiveFormatVersion: header.formatVersion,
            content: summary
        )
    }

    nonisolated private static func portableArchiveContentSummary(
        on connection: OpaquePointer
    ) throws -> PortableArchiveContentSummary {
        // `noteCount` is the Notes-library count, not a count of physical text
        // copies. ReviewSnapshotNotes deliberately duplicates confirmed note
        // meaning for immutable history; including those rows here would make
        // the same user note appear twice after review and change again after a
        // revision.
        let sql = """
        WITH current_reviews AS (
            SELECT snapshot.id, snapshot.range_start, snapshot.range_end
            FROM ReviewSnapshots snapshot
            WHERE NOT EXISTS (
                SELECT 1
                FROM ReviewSnapshots revision
                WHERE revision.revision_of_id = snapshot.id
            )
        ),
        content_bounds(value) AS (
            SELECT MIN(start_time) FROM Activities
            UNION ALL SELECT MAX(end_time) FROM Activities
            UNION ALL SELECT MIN(ts) FROM RawEvents
            UNION ALL SELECT MAX(ts) FROM RawEvents
            UNION ALL SELECT MIN(timestamp) FROM Markers
            UNION ALL SELECT MAX(timestamp) FROM Markers
            UNION ALL SELECT MIN(start_time) FROM MarkerSpans
            UNION ALL SELECT MAX(COALESCE(end_time, start_time)) FROM MarkerSpans
            UNION ALL SELECT MIN(start_time) FROM WorkBlocks
            UNION ALL SELECT MAX(end_time) FROM WorkBlocks
            UNION ALL SELECT MIN(range_start) FROM current_reviews
            UNION ALL SELECT MAX(range_end) FROM current_reviews
        )
        SELECT
            (SELECT COUNT(*) FROM Activities),
            (SELECT COUNT(*) FROM WorkBlocks),
            (SELECT COUNT(*) FROM current_reviews),
            (SELECT COUNT(*) FROM Markers) + (SELECT COUNT(*) FROM MarkerSpans),
            (SELECT MIN(value) FROM content_bounds WHERE value IS NOT NULL AND value >= 0),
            (SELECT MAX(value) FROM content_bounds WHERE value IS NOT NULL AND value >= 0);
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else {
            throw DatabaseError.encryptionFailed(
                "Could not summarize the portable archive: \(sqliteMessage(connection))"
            )
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              sqlite3_column_type(statement, 0) == SQLITE_INTEGER,
              sqlite3_column_type(statement, 1) == SQLITE_INTEGER,
              sqlite3_column_type(statement, 2) == SQLITE_INTEGER,
              sqlite3_column_type(statement, 3) == SQLITE_INTEGER else {
            throw DatabaseError.encryptionFailed(
                "The portable archive summary is unreadable."
            )
        }

        func optionalTimestamp(at index: Int32) throws -> Int64? {
            switch sqlite3_column_type(statement, index) {
            case SQLITE_NULL:
                return nil
            case SQLITE_INTEGER:
                return sqlite3_column_int64(statement, index)
            default:
                throw DatabaseError.encryptionFailed(
                    "The portable archive contains an invalid history timestamp."
                )
            }
        }

        return PortableArchiveContentSummary(
            activityRecordCount: sqlite3_column_int64(statement, 0),
            workBlockCount: sqlite3_column_int64(statement, 1),
            completedReviewCount: sqlite3_column_int64(statement, 2),
            noteCount: sqlite3_column_int64(statement, 3),
            earliestContentAt: try optionalTimestamp(at: 4),
            latestContentAt: try optionalTimestamp(at: 5)
        )
    }

    nonisolated private static func portableArchiveSourceToken(
        at archiveURL: URL,
        expectedPathState: InspectedPathState,
        cancellation: PortableArchiveInspectionCancellation? = nil,
        trustedRoots: TrustedPathScope
    ) throws -> PortableArchiveSourceToken {
        try cancellation?.checkCancellation()
        guard let expectedIdentity = expectedPathState.identity else {
            throw PortableArchiveError.sourceIsNotRegularFile
        }
        let retained = try openRetainedRegularFile(
            at: archiveURL,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        defer { Darwin.close(retained.descriptor) }
        guard retained.identity == expectedIdentity else {
            throw PortableArchiveError.sourceChangedAfterInspection
        }

        var before = stat()
        guard Darwin.fstat(retained.descriptor, &before) == 0,
              before.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              before.st_nlink == 1,
              before.st_size >= 0 else {
            throw DatabaseError.encryptionFailed(
                "The portable archive could not be retained for verification."
            )
        }

        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 1_048_576)
        while true {
            try cancellation?.checkCancellation()
            let count = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(retained.descriptor, bytes.baseAddress, bytes.count)
            }
            if count < 0 {
                if errno == EINTR { continue }
                throw trustedPathError("read a portable archive for verification")
            }
            if count == 0 { break }
            hasher.update(data: Data(buffer.prefix(count)))
        }

        try cancellation?.checkCancellation()

        var after = stat()
        guard Darwin.fstat(retained.descriptor, &after) == 0,
              identity(from: after) == expectedIdentity,
              before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec,
              before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec else {
            throw PortableArchiveError.sourceChangedAfterInspection
        }
        try requirePathState(expectedPathState, at: archiveURL, trustedRoots: trustedRoots)

        return PortableArchiveSourceToken(
            identity: expectedIdentity,
            encryptedSHA256: hasher.finalize().map { String(format: "%02x", $0) }.joined(),
            byteCount: Int64(before.st_size)
        )
    }

    nonisolated private static func crossDirectoryMigrationReceiptURL(for sourceURL: URL) -> URL {
        sourceURL.deletingLastPathComponent().appendingPathComponent(
            ".\(sourceURL.lastPathComponent).cross-directory-migration-receipt-v1"
        )
    }

    nonisolated private static func crossDirectoryReceiptRemovalQuarantinePrefix(
        for sourceURL: URL
    ) -> String {
        ".\(sourceURL.lastPathComponent).cross-directory-migration-receipt-v1.delete-quarantine-"
    }

    nonisolated private static func crossDirectoryReceiptRemovalQuarantineURL(
        for sourceURL: URL,
        nonce: String
    ) -> URL {
        sourceURL.deletingLastPathComponent().appendingPathComponent(
            "\(crossDirectoryReceiptRemovalQuarantinePrefix(for: sourceURL))\(nonce)"
        )
    }

    nonisolated private static func inPlaceMigrationReceiptURL(
        for databaseURL: URL,
        migrationID: String
    ) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            ".\(databaseURL.lastPathComponent).sqlcipher-in-place-receipt-\(migrationID).json"
        )
    }

    nonisolated private static func inPlaceMigrationCandidateURL(
        for databaseURL: URL,
        migrationID: String
    ) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            ".\(databaseURL.lastPathComponent).sqlcipher-migration-\(migrationID)"
        )
    }

    nonisolated private static func inPlaceMigrationBackupURL(
        for databaseURL: URL,
        migrationID: String
    ) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            ".\(databaseURL.lastPathComponent).plaintext-backup-\(migrationID)"
        )
    }

    nonisolated private static func portableRestoreCandidateURL(
        for databaseURL: URL,
        transactionID: String
    ) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            ".\(databaseURL.lastPathComponent).portable-restore-candidate-\(transactionID)"
        )
    }

    nonisolated private static func portableRestoreStagingReceiptURL(
        for databaseURL: URL
    ) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            ".\(databaseURL.lastPathComponent).portable-restore-staging-v1.json"
        )
    }

    nonisolated private static func portableRestoreStagingClaimURL(
        for databaseURL: URL
    ) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            ".\(databaseURL.lastPathComponent).portable-restore-staging-v1.candidate.json"
        )
    }

    nonisolated private static func portableRestoreStagingDiscardURL(
        for databaseURL: URL,
        transactionID: String
    ) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            ".\(databaseURL.lastPathComponent).portable-restore-staging-v1.discard-\(transactionID)"
        )
    }

    nonisolated private static func portableRestoreAbandonedControlQuarantinePrefix(
        for databaseURL: URL
    ) -> String {
        ".\(databaseURL.lastPathComponent).portable-restore-staging-v1.abandoned-control-delete-"
    }

    nonisolated private static func portableRestoreAbandonedControlQuarantineURL(
        for databaseURL: URL,
        nonce: String
    ) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            "\(portableRestoreAbandonedControlQuarantinePrefix(for: databaseURL))\(nonce)"
        )
    }

    nonisolated private static func portableRestoreReceiptURL(
        for databaseURL: URL,
        transactionID: String
    ) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            ".\(databaseURL.lastPathComponent).portable-restore-receipt-\(transactionID).json"
        )
    }

    nonisolated private static func portableRestoreManifestURL(
        for databaseURL: URL,
        transactionID: String
    ) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            ".\(databaseURL.lastPathComponent).pre-portable-restore-\(transactionID).json"
        )
    }

    nonisolated private static func portableRestoreValidationControlURL(
        for databaseURL: URL,
        transactionID: String,
        phase: PortableRestoreValidationPhase
    ) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            ".\(databaseURL.lastPathComponent).portable-restore-receipt-\(transactionID).validation-\(phase.rawValue).json"
        )
    }

    nonisolated private static func portableRestoreValidationRollbackURL(
        for databaseURL: URL,
        transactionID: String
    ) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            ".\(databaseURL.lastPathComponent).portable-restore-receipt-\(transactionID).validation-rollback.json"
        )
    }

    nonisolated private static func portableRestoreRecoveryURL(
        for databaseURL: URL,
        transactionID: String,
        role: String
    ) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            ".\(databaseURL.lastPathComponent).pre-portable-restore-\(transactionID)-\(role)"
        )
    }

    nonisolated private static func portableRestoreReceiptURLs(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> [URL] {
        let directory = databaseURL.deletingLastPathComponent()
        guard let handle = try openTrustedDirectory(
            at: directory,
            trustedRoots: trustedRoots,
            createIfMissing: false
        ) else { return [] }
        defer { Darwin.close(handle.descriptor) }
        let prefix = ".\(databaseURL.lastPathComponent).portable-restore-receipt-"
        let suffix = ".json"
        return try trustedDirectoryEntryNames(descriptor: handle.descriptor)
            .filter { name in
                guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { return false }
                let start = name.index(name.startIndex, offsetBy: prefix.count)
                let end = name.index(name.endIndex, offsetBy: -suffix.count)
                return start < end && isStrictUUID(String(name[start..<end]))
            }
            .sorted()
            .map { directory.appendingPathComponent($0) }
    }

    nonisolated private static func portableRestoreValidationEntries(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> [PortableRestoreValidationEntry] {
        let directory = databaseURL.deletingLastPathComponent()
        guard let handle = try openTrustedDirectory(
            at: directory,
            trustedRoots: trustedRoots,
            createIfMissing: false
        ) else { return [] }
        defer { Darwin.close(handle.descriptor) }
        let databaseName = databaseURL.lastPathComponent
        return try trustedDirectoryEntryNames(descriptor: handle.descriptor)
            .compactMap { name in
                guard let parsed = portableRestoreValidationEntry(
                    name,
                    databaseName: databaseName
                ) else { return nil }
                return PortableRestoreValidationEntry(
                    transactionID: parsed.transactionID,
                    kind: parsed.kind,
                    url: directory.appendingPathComponent(name)
                )
            }
            .sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
    }

    nonisolated private static func portableRestoreValidationEntry(
        _ name: String,
        databaseName: String
    ) -> (transactionID: String, kind: PortableRestoreValidationEntryKind)? {
        let prefix = ".\(databaseName).portable-restore-receipt-"
        guard name.hasPrefix(prefix), name.hasSuffix(".json") else { return nil }
        let remainder = String(name.dropFirst(prefix.count).dropLast(".json".count))
        let rollbackSuffix = ".validation-rollback"
        if remainder.hasSuffix(rollbackSuffix) {
            let transactionID = String(remainder.dropLast(rollbackSuffix.count))
            guard isCanonicalUUID(transactionID) else { return nil }
            return (transactionID, .rollback)
        }
        for phase in PortableRestoreValidationPhase.allCases {
            let suffix = ".validation-\(phase.rawValue)"
            if remainder.hasSuffix(suffix) {
                let transactionID = String(remainder.dropLast(suffix.count))
                guard isCanonicalUUID(transactionID) else { return nil }
                return (transactionID, .phase(phase))
            }
        }
        return nil
    }

    nonisolated private static func isPortableRestoreValidationControlWriteTemporary(
        _ name: String,
        databaseName: String
    ) -> Bool {
        guard let writeRange = name.range(of: ".json.write-", options: .backwards),
              writeRange.upperBound < name.endIndex else { return false }
        let canonicalName = String(name[..<writeRange.lowerBound]) + ".json"
        let writeID = String(name[writeRange.upperBound...])
        return isCanonicalUUID(writeID)
            && portableRestoreValidationEntry(
                canonicalName,
                databaseName: databaseName
            ) != nil
    }

    nonisolated private static func portableRestoreStagingArtifactURLs(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> [URL] {
        let directory = databaseURL.deletingLastPathComponent()
        guard let handle = try openTrustedDirectory(
            at: directory,
            trustedRoots: trustedRoots,
            createIfMissing: false
        ) else { return [] }
        defer { Darwin.close(handle.descriptor) }
        let databaseName = databaseURL.lastPathComponent
        let receipt = ".\(databaseName).portable-restore-staging-v1.json"
        let claim = ".\(databaseName).portable-restore-staging-v1.candidate.json"
        let discardPrefix = ".\(databaseName).portable-restore-staging-v1.discard-"
        let abandonedPrefix = portableRestoreAbandonedControlQuarantinePrefix(
            for: databaseURL
        )

        return try trustedDirectoryEntryNames(descriptor: handle.descriptor)
            .filter { name in
                if name == receipt || name == claim { return true }
                if isPortableRestoreStagingControlWriteTemporary(
                    name,
                    databaseName: databaseName
                ) {
                    return true
                }
                if isPortableRestoreValidationControlWriteTemporary(
                    name,
                    databaseName: databaseName
                ) {
                    return true
                }
                if portableRestoreFormalWriteTemporaryTransactionID(
                    name,
                    databaseName: databaseName
                ) != nil {
                    return true
                }
                if name.hasPrefix(abandonedPrefix) {
                    return isCanonicalUUID(
                        String(name.dropFirst(abandonedPrefix.count))
                    )
                }
                guard name.hasPrefix(discardPrefix) else { return false }
                return isCanonicalUUID(String(name.dropFirst(discardPrefix.count)))
            }
            .sorted()
            .map { directory.appendingPathComponent($0) }
    }

    nonisolated private static func portableRestoreAbandonedControlURLs(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> [URL] {
        let directory = databaseURL.deletingLastPathComponent()
        guard let handle = try openTrustedDirectory(
            at: directory,
            trustedRoots: trustedRoots,
            createIfMissing: false
        ) else { return [] }
        defer { Darwin.close(handle.descriptor) }
        let databaseName = databaseURL.lastPathComponent
        let abandonedPrefix = portableRestoreAbandonedControlQuarantinePrefix(
            for: databaseURL
        )
        return try trustedDirectoryEntryNames(descriptor: handle.descriptor)
            .filter { name in
                if isPortableRestoreStagingControlWriteTemporary(
                    name,
                    databaseName: databaseName
                ) {
                    return true
                }
                if isPortableRestoreValidationControlWriteTemporary(
                    name,
                    databaseName: databaseName
                ) {
                    return true
                }
                guard name.hasPrefix(abandonedPrefix) else { return false }
                return isCanonicalUUID(
                    String(name.dropFirst(abandonedPrefix.count))
                )
            }
            .sorted()
            .map { directory.appendingPathComponent($0) }
    }

    nonisolated private static func portableRestoreFormalReceiptWriteTemporaries(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> [(url: URL, transactionID: String)] {
        let directory = databaseURL.deletingLastPathComponent()
        guard let handle = try openTrustedDirectory(
            at: directory,
            trustedRoots: trustedRoots,
            createIfMissing: false
        ) else { return [] }
        defer { Darwin.close(handle.descriptor) }
        let databaseName = databaseURL.lastPathComponent
        return try trustedDirectoryEntryNames(descriptor: handle.descriptor)
            .compactMap { name -> (url: URL, transactionID: String)? in
                guard let transactionID = portableRestoreFormalWriteTemporaryTransactionID(
                    name,
                    databaseName: databaseName
                ) else { return nil }
                return (
                    directory.appendingPathComponent(name),
                    transactionID
                )
            }
            .sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
    }

    nonisolated private static func isPortableRestoreStagingControlWriteTemporary(
        _ name: String,
        databaseName: String
    ) -> Bool {
        let bases = [
            ".\(databaseName).portable-restore-staging-v1.json",
            ".\(databaseName).portable-restore-staging-v1.candidate.json",
        ]
        for base in bases {
            let prefix = base + ".write-"
            if name.hasPrefix(prefix) {
                return isCanonicalUUID(String(name.dropFirst(prefix.count)))
            }
        }
        return false
    }

    nonisolated private static func portableRestoreFormalWriteTemporaryTransactionID(
        _ name: String,
        databaseName: String
    ) -> String? {
        let prefix = ".\(databaseName).portable-restore-receipt-"
        let separator = ".json.write-"
        guard name.hasPrefix(prefix) else { return nil }
        let remainder = String(name.dropFirst(prefix.count))
        guard let range = remainder.range(of: separator),
              remainder[range.upperBound...].contains(".") == false else {
            return nil
        }
        let transactionID = String(remainder[..<range.lowerBound])
        let writeID = String(remainder[range.upperBound...])
        guard isCanonicalUUID(transactionID),
              isCanonicalUUID(writeID) else { return nil }
        return transactionID
    }

    nonisolated private static func portableRestoreManifestURLs(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> [URL] {
        let directory = databaseURL.deletingLastPathComponent()
        guard let handle = try openTrustedDirectory(
            at: directory,
            trustedRoots: trustedRoots,
            createIfMissing: false
        ) else { return [] }
        defer { Darwin.close(handle.descriptor) }
        let prefix = ".\(databaseURL.lastPathComponent).pre-portable-restore-"
        let suffix = ".json"
        return try trustedDirectoryEntryNames(descriptor: handle.descriptor)
            .filter { name in
                guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { return false }
                let start = name.index(name.startIndex, offsetBy: prefix.count)
                let end = name.index(name.endIndex, offsetBy: -suffix.count)
                return start < end && isStrictUUID(String(name[start..<end]))
            }
            .sorted()
            .map { directory.appendingPathComponent($0) }
    }

    nonisolated private static func validatePortableRestoreReceipt(
        _ receipt: PortableRestoreReceipt,
        receiptURL: URL,
        databaseURL: URL
    ) throws {
        guard (1...portableRestoreReceiptVersion).contains(receipt.version),
              let transactionID = UUID(uuidString: receipt.transactionID),
              transactionID.uuidString == receipt.transactionID,
              receipt.databasePath == databaseURL.standardizedFileURL.path,
              receipt.candidatePath == portableRestoreCandidateURL(
                for: databaseURL,
                transactionID: receipt.transactionID
              ).standardizedFileURL.path,
              receiptURL.standardizedFileURL == portableRestoreReceiptURL(
                for: databaseURL,
                transactionID: receipt.transactionID
              ).standardizedFileURL,
              receipt.keyPlan.transactionID == receipt.transactionID,
              receipt.candidateIdentity.linkCount == 1 else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery receipt does not describe this archive and transaction."
            )
        }
        guard (receipt.candidateSHA256 == nil)
                == (receipt.candidateInstallationID == nil) else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery receipt has an incomplete candidate-content binding."
            )
        }
        if let candidateSHA256 = receipt.candidateSHA256,
           let candidateInstallationID = receipt.candidateInstallationID {
            guard isCanonicalSHA256Hex(candidateSHA256),
                  isCanonicalArchiveContentIdentifier(candidateInstallationID) else {
                throw DatabaseError.migrationFailed(
                    "The portable-recovery receipt has an invalid candidate-content binding."
                )
            }
        }
        guard (receipt.originalPrimarySHA256 == nil)
                == (receipt.originalPrimaryInstallationID == nil) else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery receipt has an incomplete original-primary content binding."
            )
        }
        if let originalPrimarySHA256 = receipt.originalPrimarySHA256,
           let originalPrimaryInstallationID = receipt.originalPrimaryInstallationID {
            guard isCanonicalSHA256Hex(originalPrimarySHA256),
                  isCanonicalArchiveContentIdentifier(originalPrimaryInstallationID) else {
                throw DatabaseError.migrationFailed(
                    "The portable-recovery receipt has an invalid original-primary content binding."
                )
            }
        }
        if receipt.version >= portableRestoreContentBindingVersion {
            guard receipt.origin != nil,
                  receipt.candidateSHA256 != nil,
                  receipt.candidateInstallationID != nil else {
                throw DatabaseError.migrationFailed(
                    "The current portable-recovery receipt is missing durable provenance or candidate content."
                )
            }
        }
        try DatabaseKeyStore.validatePortableRestoreKeyDescriptor(receipt.keyPlan)
        if receipt.version >= portableRestoreContentBindingVersion,
           receipt.origin == .knownHealthyReplacement {
            guard receipt.keyPlan.mode == .reusePrimary,
                  receipt.keyPlan.pendingAccount == nil,
                  receipt.keyPlan.previousAccount == nil,
                  receipt.originalPrimary != nil else {
                throw DatabaseError.migrationFailed(
                    "A healthy portable replacement must retain one primary archive and reuse its active key."
                )
            }
        }
        if receipt.version >= 3 {
            switch receipt.origin {
            case .knownHealthyReplacement:
                guard receipt.originalPrimarySHA256 != nil,
                      receipt.originalPrimaryInstallationID != nil,
                      receipt.retainedArtifacts.isEmpty else {
                    throw DatabaseError.migrationFailed(
                        "A current healthy portable replacement must content-bind one journal-free original primary."
                    )
                }
            case .unavailableRecovery:
                guard receipt.originalPrimarySHA256 == nil,
                      receipt.originalPrimaryInstallationID == nil else {
                    throw DatabaseError.migrationFailed(
                        "Unavailable portable recovery cannot claim a healthy original-primary content binding."
                    )
                }
            case nil:
                throw DatabaseError.migrationFailed(
                    "The current portable-recovery receipt lacks its recovery origin."
                )
            }
        }

        var expectedRoles = Set<String>()
        if let primary = receipt.originalPrimary {
            guard primary.role == "primary",
                  primary.originalPath == databaseURL.standardizedFileURL.path,
                  primary.recoveryPath == portableRestoreRecoveryURL(
                    for: databaseURL,
                    transactionID: receipt.transactionID,
                    role: "primary"
                  ).standardizedFileURL.path,
                  primary.identity.linkCount == 1 else {
                throw DatabaseError.migrationFailed(
                    "The portable-recovery receipt has an invalid primary recovery entry."
                )
            }
            expectedRoles.insert("primary")
        }
        for artifact in receipt.retainedArtifacts {
            guard ["wal", "shm", "journal"].contains(artifact.role),
                  expectedRoles.insert(artifact.role).inserted,
                  artifact.originalPath == URL(
                    fileURLWithPath: databaseURL.path + "-\(artifact.role)"
                  ).standardizedFileURL.path,
                  artifact.recoveryPath == portableRestoreRecoveryURL(
                    for: databaseURL,
                    transactionID: receipt.transactionID,
                    role: artifact.role
                  ).standardizedFileURL.path,
                  artifact.identity.linkCount == 1 else {
                throw DatabaseError.migrationFailed(
                    "The portable-recovery receipt has an invalid or duplicate sidecar entry."
                )
            }
        }
        let identities = [receipt.candidateIdentity]
            + [receipt.originalPrimary?.identity].compactMap { $0 }
            + receipt.retainedArtifacts.map(\.identity)
        guard Set(identities.map { "\($0.device):\($0.inode)" }).count == identities.count else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery receipt aliases multiple roles to one inode."
            )
        }
    }

    nonisolated private static func loadCompletedPortableRestoreManifest(
        at manifestURL: URL,
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> LoadedPortableRestoreReceipt {
        let pinned = try readPinnedPortableRestoreControlFile(
            at: manifestURL,
            trustedRoots: trustedRoots
        )
        do {
            let receipt: PortableRestoreReceipt
            do {
                receipt = try JSONDecoder().decode(
                    PortableRestoreReceipt.self,
                    from: pinned.data
                )
            } catch {
                throw DatabaseError.migrationFailed(
                    "A completed portable-recovery manifest is unreadable or malformed."
                )
            }
            guard manifestURL.standardizedFileURL == portableRestoreManifestURL(
                for: databaseURL,
                transactionID: receipt.transactionID
            ).standardizedFileURL else {
                throw DatabaseError.migrationFailed(
                    "A completed portable-recovery manifest has an invalid transaction name."
                )
            }
            try validatePortableRestoreReceipt(
                receipt,
                receiptURL: portableRestoreReceiptURL(
                    for: databaseURL,
                    transactionID: receipt.transactionID
                ),
                databaseURL: databaseURL
            )
            return LoadedPortableRestoreReceipt(
                receipt: receipt,
                receiptURL: manifestURL,
                receiptIdentity: pinned.identity,
                receiptData: pinned.data,
                descriptor: pinned.descriptor
            )
        } catch {
            Darwin.close(pinned.descriptor)
            throw error
        }
    }

    @discardableResult
    nonisolated private static func writePortableRestoreReceipt(
        _ receipt: PortableRestoreReceipt,
        to receiptURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> FileIdentity {
        let databaseURL = URL(fileURLWithPath: receipt.databasePath)
        try validatePortableRestoreReceipt(
            receipt,
            receiptURL: receiptURL,
            databaseURL: databaseURL
        )
        guard try pathEntryMetadata(at: receiptURL, trustedRoots: trustedRoots) == nil else {
            throw DatabaseError.migrationFailed(
                "A portable-recovery receipt already exists at the transaction path."
            )
        }
        do {
            return try writeIdentityBoundPortableRestoreControlFile(
                encodePortableRestoreControlFile(receipt),
                to: receiptURL,
                trustedRoots: trustedRoots
            )
        } catch let error as DatabaseError {
            throw error
        } catch {
            throw DatabaseError.migrationFailed(
                "Could not persist the portable-recovery receipt: \(error.localizedDescription)"
            )
        }
    }

    nonisolated private static func loadSolePortableRestoreReceipt(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> LoadedPortableRestoreReceipt {
        let receiptURLs = try portableRestoreReceiptURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard receiptURLs.count == 1, let receiptURL = receiptURLs.first else {
            throw DatabaseError.migrationFailed(
                "Portable-recovery files lack one unique durable receipt; every file was preserved."
            )
        }
        let pinned = try readPinnedPortableRestoreControlFile(
            at: receiptURL,
            trustedRoots: trustedRoots
        )
        do {
            let receipt = try JSONDecoder().decode(
                PortableRestoreReceipt.self,
                from: pinned.data
            )
            try validatePortableRestoreReceipt(
                receipt,
                receiptURL: receiptURL,
                databaseURL: databaseURL
            )
            return LoadedPortableRestoreReceipt(
                receipt: receipt,
                receiptURL: receiptURL,
                receiptIdentity: pinned.identity,
                receiptData: pinned.data,
                descriptor: pinned.descriptor
            )
        } catch {
            Darwin.close(pinned.descriptor)
            if error is DatabaseError || error is DatabaseKeyStoreError {
                throw error
            }
            throw DatabaseError.migrationFailed(
                "The portable-recovery receipt is unreadable or malformed; every recovery file was preserved."
            )
        }
    }

    nonisolated private static func validatePortableRestoreValidationControl(
        _ control: PortableRestoreValidationControl,
        phase: PortableRestoreValidationPhase,
        url: URL,
        databaseURL: URL
    ) throws {
        guard control.version == portableRestoreValidationVersion,
              isCanonicalUUID(control.transactionID),
              control.databasePath == databaseURL.standardizedFileURL.path,
              control.manifestPath == portableRestoreManifestURL(
                for: databaseURL,
                transactionID: control.transactionID
              ).standardizedFileURL.path,
              control.candidatePath == portableRestoreCandidateURL(
                for: databaseURL,
                transactionID: control.transactionID
              ).standardizedFileURL.path,
              url.standardizedFileURL == portableRestoreValidationControlURL(
                for: databaseURL,
                transactionID: control.transactionID,
                phase: phase
              ).standardizedFileURL,
              control.manifestIdentity.linkCount == 1,
              control.candidateIdentity.linkCount == 1,
              control.originalPrimary.identity.linkCount == 1,
              isCanonicalSHA256Hex(control.manifestSHA256),
              isCanonicalSHA256Hex(control.originalPrimarySHA256),
              isCanonicalArchiveContentIdentifier(control.candidateInstallationID),
              isCanonicalArchiveContentIdentifier(control.originalPrimaryInstallationID),
              control.originalPrimary.role == "primary",
              control.originalPrimary.originalPath == databaseURL.standardizedFileURL.path,
              control.originalPrimary.recoveryPath == portableRestoreRecoveryURL(
                for: databaseURL,
                transactionID: control.transactionID,
                role: "primary"
              ).standardizedFileURL.path,
              control.keyPlan.transactionID == control.transactionID,
              control.keyPlan.mode == .reusePrimary,
              control.keyPlan.pendingAccount == nil,
              control.keyPlan.previousAccount == nil else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery validation control is malformed or belongs to another archive."
            )
        }
        try DatabaseKeyStore.validatePortableRestoreKeyDescriptor(control.keyPlan)
        let identities = [
            control.manifestIdentity,
            control.candidateIdentity,
            control.originalPrimary.identity,
        ]
        guard Set(identities.map { "\($0.device):\($0.inode)" }).count == identities.count else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery validation control aliases recovery roles."
            )
        }
    }

    nonisolated private static func loadPortableRestoreValidationControl(
        at url: URL,
        phase: PortableRestoreValidationPhase,
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> LoadedPortableRestoreValidationControl {
        let pinned = try readPinnedPortableRestoreControlFile(
            at: url,
            trustedRoots: trustedRoots
        )
        do {
            let control = try JSONDecoder().decode(
                PortableRestoreValidationControl.self,
                from: pinned.data
            )
            try validatePortableRestoreValidationControl(
                control,
                phase: phase,
                url: url,
                databaseURL: databaseURL
            )
            return LoadedPortableRestoreValidationControl(
                control: control,
                phase: phase,
                url: url,
                identity: pinned.identity,
                data: pinned.data,
                descriptor: pinned.descriptor
            )
        } catch {
            Darwin.close(pinned.descriptor)
            if error is DatabaseError || error is DatabaseKeyStoreError {
                throw error
            }
            throw DatabaseError.migrationFailed(
                "The portable-recovery validation control is unreadable; every archive file was preserved."
            )
        }
    }

    nonisolated private static func requireValidationControlMatchesManifest(
        _ control: LoadedPortableRestoreValidationControl,
        manifest: LoadedPortableRestoreReceipt,
        databaseURL: URL
    ) throws {
        let receipt = manifest.receipt
        guard receipt.version >= 3,
              receipt.origin == .knownHealthyReplacement,
              receipt.transactionID == control.control.transactionID,
              manifest.receiptURL.standardizedFileURL == URL(
                fileURLWithPath: control.control.manifestPath
              ).standardizedFileURL
                || manifest.receiptURL.standardizedFileURL == portableRestoreReceiptURL(
                    for: databaseURL,
                    transactionID: receipt.transactionID
                ).standardizedFileURL,
              manifest.receiptIdentity == control.control.manifestIdentity,
              sha256Hex(manifest.receiptData) == control.control.manifestSHA256,
              receipt.candidatePath == control.control.candidatePath,
              receipt.candidateIdentity == control.control.candidateIdentity,
              receipt.candidateInstallationID == control.control.candidateInstallationID,
              receipt.originalPrimary == control.control.originalPrimary,
              receipt.originalPrimarySHA256 == control.control.originalPrimarySHA256,
              receipt.originalPrimaryInstallationID
                == control.control.originalPrimaryInstallationID,
              receipt.keyPlan == control.control.keyPlan else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery validation control no longer matches its identity-bound manifest."
            )
        }
    }

    nonisolated private static func ensurePendingPortableRestoreValidationControl(
        for formalReceipt: LoadedPortableRestoreReceipt,
        databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> LoadedPortableRestoreValidationControl {
        let receipt = formalReceipt.receipt
        guard receipt.version >= 3,
              receipt.origin == .knownHealthyReplacement,
              let candidateInstallationID = receipt.candidateInstallationID,
              let originalPrimary = receipt.originalPrimary,
              let originalPrimarySHA256 = receipt.originalPrimarySHA256,
              let originalPrimaryInstallationID = receipt.originalPrimaryInstallationID else {
            throw DatabaseError.migrationFailed(
                "The healthy portable replacement lacks full-open validation authority."
            )
        }
        let entries = try portableRestoreValidationEntries(
            for: databaseURL,
            trustedRoots: trustedRoots
        ).filter { $0.transactionID == receipt.transactionID }
        let pendingURL = portableRestoreValidationControlURL(
            for: databaseURL,
            transactionID: receipt.transactionID,
            phase: .pending
        )
        if entries.isEmpty {
            let control = PortableRestoreValidationControl(
                version: portableRestoreValidationVersion,
                transactionID: receipt.transactionID,
                databasePath: receipt.databasePath,
                manifestPath: portableRestoreManifestURL(
                    for: databaseURL,
                    transactionID: receipt.transactionID
                ).standardizedFileURL.path,
                manifestIdentity: formalReceipt.receiptIdentity,
                manifestSHA256: sha256Hex(formalReceipt.receiptData),
                candidatePath: receipt.candidatePath,
                candidateIdentity: receipt.candidateIdentity,
                candidateInstallationID: candidateInstallationID,
                originalPrimary: originalPrimary,
                originalPrimarySHA256: originalPrimarySHA256,
                originalPrimaryInstallationID: originalPrimaryInstallationID,
                keyPlan: receipt.keyPlan
            )
            _ = try writeIdentityBoundPortableRestoreControlFile(
                encodePortableRestoreControlFile(control),
                to: pendingURL,
                trustedRoots: trustedRoots
            )
        } else {
            guard entries.count == 1,
                  entries[0].kind == .phase(.pending),
                  entries[0].url.standardizedFileURL == pendingURL.standardizedFileURL else {
                throw DatabaseError.migrationFailed(
                    "Healthy portable-recovery validation has ambiguous in-flight control state."
                )
            }
        }
        let loaded = try loadPortableRestoreValidationControl(
            at: pendingURL,
            phase: .pending,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try requireValidationControlMatchesManifest(
            loaded,
            manifest: formalReceipt,
            databaseURL: databaseURL
        )
        return loaded
    }

    nonisolated private static func transitionPortableRestoreValidationControl(
        _ loaded: LoadedPortableRestoreValidationControl,
        to phase: PortableRestoreValidationPhase,
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> LoadedPortableRestoreValidationControl {
        let destinationURL = portableRestoreValidationControlURL(
            for: databaseURL,
            transactionID: loaded.control.transactionID,
            phase: phase
        )
        guard loaded.phase != phase,
              try portableRestoreIdentity(
                at: destinationURL,
                trustedRoots: trustedRoots
              ) == nil else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery validation destination is already occupied."
            )
        }
        try requirePathIdentity(
            at: loaded.url,
            expected: loaded.identity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try renameExclusively(
            from: loaded.url,
            to: destinationURL,
            trustedRoots: trustedRoots
        )
        try synchronizeDirectory(
            at: databaseURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
        let transitioned = try loadPortableRestoreValidationControl(
            at: destinationURL,
            phase: phase,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard transitioned.identity == loaded.identity,
              transitioned.data == loaded.data,
              try portableRestoreIdentity(
                at: loaded.url,
                trustedRoots: trustedRoots
              ) == nil else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery validation phase transition changed its durable authority."
            )
        }
        return transitioned
    }

    nonisolated private static func makePortableRestoreValidationLease(
        active: LoadedPortableRestoreValidationControl,
        manifest: LoadedPortableRestoreReceipt,
        databaseURL: URL
    ) throws -> PortableRestoreValidationLease {
        try requireValidationControlMatchesManifest(
            active,
            manifest: manifest,
            databaseURL: databaseURL
        )
        return PortableRestoreValidationLease(
            transactionID: active.control.transactionID,
            manifestURL: manifest.receiptURL,
            manifestIdentity: manifest.receiptIdentity,
            manifestSHA256: sha256Hex(manifest.receiptData),
            activeControlURL: active.url,
            activeControlIdentity: active.identity,
            activeControlSHA256: sha256Hex(active.data)
        )
    }

    nonisolated private static func loadPortableRestoreValidationLease(
        _ lease: PortableRestoreValidationLease,
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> (
        active: LoadedPortableRestoreValidationControl,
        manifest: LoadedPortableRestoreReceipt
    ) {
        guard lease.activeControlURL.standardizedFileURL
                == portableRestoreValidationControlURL(
                    for: databaseURL,
                    transactionID: lease.transactionID,
                    phase: .active
                ).standardizedFileURL,
              lease.manifestURL.standardizedFileURL
                == portableRestoreManifestURL(
                    for: databaseURL,
                    transactionID: lease.transactionID
                ).standardizedFileURL else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery validation lease belongs to another archive."
            )
        }
        let active = try loadPortableRestoreValidationControl(
            at: lease.activeControlURL,
            phase: .active,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let manifest = try loadCompletedPortableRestoreManifest(
            at: lease.manifestURL,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard active.identity == lease.activeControlIdentity,
              sha256Hex(active.data) == lease.activeControlSHA256,
              manifest.receiptIdentity == lease.manifestIdentity,
              sha256Hex(manifest.receiptData) == lease.manifestSHA256 else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery validation lease changed before use."
            )
        }
        try requireValidationControlMatchesManifest(
            active,
            manifest: manifest,
            databaseURL: databaseURL
        )
        return (active, manifest)
    }

    nonisolated private static func requirePassedPortableRestoreValidation(
        for manifest: LoadedPortableRestoreReceipt,
        databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        guard manifest.receipt.version >= 3,
              manifest.receipt.origin == .knownHealthyReplacement else { return }
        let entries = try portableRestoreValidationEntries(
            for: databaseURL,
            trustedRoots: trustedRoots
        ).filter { $0.transactionID == manifest.receipt.transactionID }
        let passed = entries.filter { $0.kind == .phase(.passed) }
        guard passed.count == 1,
              entries.allSatisfy({ $0.kind == .phase(.passed) }) else {
            throw DatabaseError.migrationFailed(
                "A current healthy portable replacement lacks one durable passed validation state."
            )
        }
        let loaded = try loadPortableRestoreValidationControl(
            at: passed[0].url,
            phase: .passed,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try requireValidationControlMatchesManifest(
            loaded,
            manifest: manifest,
            databaseURL: databaseURL
        )
    }

    nonisolated private static func requireNoUnvalidatedCurrentHealthyPortableRestore(
        for databaseURL: URL,
        entries: [PortableRestoreValidationEntry],
        trustedRoots: TrustedPathScope
    ) throws {
        let canonicalIdentity = try portableRestoreIdentity(
            at: databaseURL,
            trustedRoots: trustedRoots
        )
        for manifestURL in try portableRestoreManifestURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        ) {
            guard let manifest = try? loadCompletedPortableRestoreManifest(
                at: manifestURL,
                for: databaseURL,
                trustedRoots: trustedRoots
            ), manifest.receipt.version >= 3,
               manifest.receipt.origin == .knownHealthyReplacement else { continue }
            let receipt = manifest.receipt
            let transactionEntries = entries.filter {
                $0.transactionID == receipt.transactionID
            }
            if canonicalIdentity == receipt.candidateIdentity {
                let passed = transactionEntries.filter {
                    $0.kind == .phase(.passed)
                }
                guard passed.count == 1,
                      transactionEntries.allSatisfy({
                        $0.kind == .phase(.passed)
                      }) else {
                    throw DatabaseError.migrationFailed(
                        "The installed healthy portable replacement lacks durable first-open validation state."
                    )
                }
                let loaded = try loadPortableRestoreValidationControl(
                    at: passed[0].url,
                    phase: .passed,
                    for: databaseURL,
                    trustedRoots: trustedRoots
                )
                try requireValidationControlMatchesManifest(
                    loaded,
                    manifest: manifest,
                    databaseURL: databaseURL
                )
            } else if let original = receipt.originalPrimary,
                      canonicalIdentity == original.identity {
                let rolledBack = transactionEntries.filter {
                    $0.kind == .phase(.rolledBack)
                }
                let rollback = transactionEntries.filter {
                    $0.kind == .rollback
                }
                guard rolledBack.count == 1,
                      rollback.count == 1,
                      transactionEntries.count == 2 else {
                    throw DatabaseError.migrationFailed(
                        "A restored healthy primary lacks its durable portable-recovery rollback terminal."
                    )
                }
            }
        }
    }

    nonisolated private static func validatePortableRestoreValidationRollbackReceipt(
        _ receipt: PortableRestoreValidationRollbackReceipt,
        url: URL,
        databaseURL: URL
    ) throws {
        guard receipt.version == portableRestoreValidationVersion,
              isCanonicalUUID(receipt.transactionID),
              receipt.databasePath == databaseURL.standardizedFileURL.path,
              url.standardizedFileURL == portableRestoreValidationRollbackURL(
                for: databaseURL,
                transactionID: receipt.transactionID
              ).standardizedFileURL,
              receipt.manifestIdentity.linkCount == 1,
              receipt.validationControlIdentity.linkCount == 1,
              isCanonicalSHA256Hex(receipt.manifestSHA256),
              isCanonicalSHA256Hex(receipt.validationControlSHA256) else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery validation rollback journal is malformed."
            )
        }
        let candidateURL = portableRestoreCandidateURL(
            for: databaseURL,
            transactionID: receipt.transactionID
        )
        var roles = Set<String>()
        for artifact in receipt.candidateSidecars {
            guard ["wal", "shm", "journal"].contains(artifact.role),
                  roles.insert(artifact.role).inserted,
                  artifact.originalPath == URL(
                    fileURLWithPath: databaseURL.path + "-\(artifact.role)"
                  ).standardizedFileURL.path,
                  artifact.recoveryPath == URL(
                    fileURLWithPath: candidateURL.path + "-\(artifact.role)"
                  ).standardizedFileURL.path,
                  artifact.identity.linkCount == 1 else {
                throw DatabaseError.migrationFailed(
                    "The portable-recovery validation rollback journal has an invalid candidate sidecar."
                )
            }
        }
        let identities = [receipt.manifestIdentity, receipt.validationControlIdentity]
            + receipt.candidateSidecars.map(\.identity)
        guard Set(identities.map { "\($0.device):\($0.inode)" }).count
                == identities.count else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery validation rollback journal aliases control and sidecar roles."
            )
        }
    }

    nonisolated private static func loadPortableRestoreValidationRollbackReceipt(
        at url: URL,
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> LoadedPortableRestoreValidationRollbackReceipt {
        let pinned = try readPinnedPortableRestoreControlFile(
            at: url,
            trustedRoots: trustedRoots
        )
        do {
            let receipt = try JSONDecoder().decode(
                PortableRestoreValidationRollbackReceipt.self,
                from: pinned.data
            )
            try validatePortableRestoreValidationRollbackReceipt(
                receipt,
                url: url,
                databaseURL: databaseURL
            )
            return LoadedPortableRestoreValidationRollbackReceipt(
                receipt: receipt,
                url: url,
                identity: pinned.identity,
                data: pinned.data,
                descriptor: pinned.descriptor
            )
        } catch {
            Darwin.close(pinned.descriptor)
            if error is DatabaseError { throw error }
            throw DatabaseError.migrationFailed(
                "The portable-recovery validation rollback journal is unreadable; every archive file was preserved."
            )
        }
    }

    nonisolated private static func validatedPortableRestoreRollbackTerminal(
        transactionID: String,
        entries: [PortableRestoreValidationEntry],
        databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> ValidatedPortableRestoreRollbackTerminal {
        let transactionEntries = entries.filter {
            $0.transactionID == transactionID
        }
        let rollbacks = transactionEntries.filter { $0.kind == .rollback }
        let terminals = transactionEntries.filter {
            $0.kind == .phase(.rolledBack)
        }
        guard rollbacks.count == 1,
              terminals.count == 1,
              transactionEntries.count == 2 else {
            throw DatabaseError.migrationFailed(
                "A portable-recovery rollback journal lacks one exact terminal state."
            )
        }
        let manifest = try loadCompletedPortableRestoreManifest(
            at: portableRestoreManifestURL(
                for: databaseURL,
                transactionID: transactionID
            ),
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let terminal = try loadPortableRestoreValidationControl(
            at: terminals[0].url,
            phase: .rolledBack,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try requireValidationControlMatchesManifest(
            terminal,
            manifest: manifest,
            databaseURL: databaseURL
        )
        let rollback = try loadPortableRestoreValidationRollbackReceipt(
            at: rollbacks[0].url,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard rollback.receipt.manifestIdentity == manifest.receiptIdentity,
              rollback.receipt.manifestSHA256 == sha256Hex(manifest.receiptData),
              rollback.receipt.validationControlIdentity == terminal.identity,
              rollback.receipt.validationControlSHA256 == sha256Hex(terminal.data) else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery rollback terminal no longer matches its durable journal."
            )
        }
        return ValidatedPortableRestoreRollbackTerminal(
            transactionID: transactionID,
            originalPrimaryIdentity: terminal.control.originalPrimary.identity,
            originalPrimaryInstallationID: terminal.control.originalPrimaryInstallationID
        )
    }

    nonisolated private static func ensurePortableRestoreValidationRollbackReceipt(
        active: LoadedPortableRestoreValidationControl,
        manifest: LoadedPortableRestoreReceipt,
        databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> LoadedPortableRestoreValidationRollbackReceipt {
        try requireValidationControlMatchesManifest(
            active,
            manifest: manifest,
            databaseURL: databaseURL
        )
        let rollbackURL = portableRestoreValidationRollbackURL(
            for: databaseURL,
            transactionID: active.control.transactionID
        )
        let existingIdentity = try portableRestoreIdentity(
            at: rollbackURL,
            trustedRoots: trustedRoots
        )
        if existingIdentity == nil {
            let candidateURL = URL(fileURLWithPath: active.control.candidatePath)
            var sidecars: [PortableRestoreArtifact] = []
            for role in ["wal", "shm", "journal"] {
                if let artifact = try portableRestoreArtifactIfPresent(
                    role: role,
                    originalURL: URL(fileURLWithPath: databaseURL.path + "-\(role)"),
                    recoveryURL: URL(fileURLWithPath: candidateURL.path + "-\(role)"),
                    trustedRoots: trustedRoots
                ) {
                    sidecars.append(artifact)
                }
            }
            let occupiedIdentities = [
                active.identity,
                manifest.receiptIdentity,
                active.control.candidateIdentity,
                active.control.originalPrimary.identity,
            ] + sidecars.map(\.identity)
            guard Set(occupiedIdentities.map { "\($0.device):\($0.inode)" }).count
                    == occupiedIdentities.count else {
                throw DatabaseError.migrationFailed(
                    "Portable-recovery validation sidecars alias an archive or control inode."
                )
            }
            let receipt = PortableRestoreValidationRollbackReceipt(
                version: portableRestoreValidationVersion,
                transactionID: active.control.transactionID,
                databasePath: databaseURL.standardizedFileURL.path,
                manifestIdentity: manifest.receiptIdentity,
                manifestSHA256: sha256Hex(manifest.receiptData),
                validationControlIdentity: active.identity,
                validationControlSHA256: sha256Hex(active.data),
                candidateSidecars: sidecars
            )
            _ = try writeIdentityBoundPortableRestoreControlFile(
                encodePortableRestoreControlFile(receipt),
                to: rollbackURL,
                trustedRoots: trustedRoots
            )
        }
        let loaded = try loadPortableRestoreValidationRollbackReceipt(
            at: rollbackURL,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard loaded.receipt.transactionID == active.control.transactionID,
              loaded.receipt.manifestIdentity == manifest.receiptIdentity,
              loaded.receipt.manifestSHA256 == sha256Hex(manifest.receiptData),
              loaded.receipt.validationControlIdentity == active.identity,
              loaded.receipt.validationControlSHA256 == sha256Hex(active.data) else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery validation rollback journal changed authority."
            )
        }
        let boundIdentities = [
            active.identity,
            manifest.receiptIdentity,
            active.control.candidateIdentity,
            active.control.originalPrimary.identity,
        ] + loaded.receipt.candidateSidecars.map(\.identity)
        guard Set(boundIdentities.map { "\($0.device):\($0.inode)" }).count
                == boundIdentities.count else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery validation rollback journal aliases an archive or control inode."
            )
        }
        return loaded
    }

    nonisolated private static func encodePortableRestoreControlFile<T: Encodable>(
        _ value: T
    ) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            return try encoder.encode(value)
        } catch {
            throw DatabaseError.migrationFailed(
                "Could not encode portable-recovery control state."
            )
        }
    }

    nonisolated private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// A stronger metadata primitive for the pre-commit authority. The same
    /// descriptor is written, fsynced, read back, and identity-checked before
    /// and after no-replace installation. Failure cleanup is identity-bound;
    /// it never unlinks a raced replacement merely because its name matches.
    @discardableResult
    nonisolated private static func writeIdentityBoundPortableRestoreControlFile(
        _ data: Data,
        to url: URL,
        trustedRoots: TrustedPathScope
    ) throws -> FileIdentity {
        guard data.count <= 1_048_576,
              let parent = try openTrustedPathParent(
                of: url,
                trustedRoots: trustedRoots
              ) else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery control-file parent is unavailable."
            )
        }
        defer { Darwin.close(parent.descriptor) }
        let temporaryName = "\(parent.leafName).write-\(UUID().uuidString)"
        let descriptor = temporaryName.withCString { name in
            Darwin.openat(
                parent.descriptor,
                name,
                O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW | O_CLOEXEC,
                S_IRUSR | S_IWUSR
            )
        }
        guard descriptor >= 0 else {
            throw trustedPathError("create portable-recovery control state")
        }
        var created = stat()
        guard Darwin.fstat(descriptor, &created) == 0,
              created.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              created.st_nlink == 1,
              created.st_uid == geteuid(),
              created.st_mode & mode_t(S_IRWXG | S_IRWXO) == 0,
              created.st_dev == parent.device else {
            Darwin.close(descriptor)
            throw DatabaseError.migrationFailed(
                "The portable-recovery control temporary has unsafe ownership or identity."
            )
        }
        let createdIdentity = identity(from: created)
        var installed = false
        defer {
            if !installed,
               let named = try? trustedEntryMetadata(
                parentDescriptor: parent.descriptor,
                leafName: temporaryName
               ),
               identity(from: named) == createdIdentity {
                _ = temporaryName.withCString { name in
                    Darwin.unlinkat(parent.descriptor, name, 0)
                }
            }
            Darwin.close(descriptor)
        }

        try data.withUnsafeBytes { bytes in
            try writeAll(
                descriptor: descriptor,
                baseAddress: bytes.baseAddress,
                count: bytes.count
            )
        }
        guard Darwin.fsync(descriptor) == 0,
              Darwin.lseek(descriptor, 0, SEEK_SET) == 0,
              try readAll(
                descriptor: descriptor,
                maximumSize: 1_048_576
              ) == data else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery control temporary could not be verified after synchronization."
            )
        }
        var synchronized = stat()
        guard Darwin.fstat(descriptor, &synchronized) == 0,
              identity(from: synchronized) == createdIdentity,
              synchronized.st_size == Int64(data.count),
              let namedTemporary = try trustedEntryMetadata(
                parentDescriptor: parent.descriptor,
                leafName: temporaryName
              ), identity(from: namedTemporary) == createdIdentity else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery control temporary changed before installation."
            )
        }
        let renameResult = temporaryName.withCString { temporary in
            parent.leafName.withCString { destination in
                Darwin.renameatx_np(
                    parent.descriptor,
                    temporary,
                    parent.descriptor,
                    destination,
                    UInt32(RENAME_EXCL)
                )
            }
        }
        guard renameResult == 0 else {
            throw trustedPathError("install portable-recovery control state")
        }
        // The created inode now has a durable final name. Never perform the
        // temporary-name cleanup after this point, even if later validation
        // fails; preserving ambiguous control state is the fail-closed result.
        installed = true
        guard let installedMetadata = try trustedEntryMetadata(
            parentDescriptor: parent.descriptor,
            leafName: parent.leafName
        ), identity(from: installedMetadata) == createdIdentity,
           installedMetadata.st_uid == geteuid(),
           installedMetadata.st_mode & mode_t(S_IRWXG | S_IRWXO) == 0,
           Darwin.fsync(parent.descriptor) == 0 else {
            throw DatabaseError.migrationFailed(
                "The installed portable-recovery control state could not be identity-bound and synchronized."
            )
        }
        try validateTrustedDirectoryStillNamed(
            at: url.deletingLastPathComponent(),
            retainedDevice: parent.device,
            retainedInode: parent.inode,
            trustedRoots: trustedRoots
        )
        guard Darwin.lseek(descriptor, 0, SEEK_SET) == 0,
              try readAll(
                descriptor: descriptor,
                maximumSize: 1_048_576
              ) == data else {
            throw DatabaseError.migrationFailed(
                "The installed portable-recovery control bytes changed after installation."
            )
        }
        return createdIdentity
    }

    /// Opens and retains one descriptor for fstat/read/fstat plus the later
    /// recovery decision. This avoids authorizing rollback from two unrelated
    /// opens of a replaceable pathname.
    nonisolated private static func readPinnedPortableRestoreControlFile(
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws -> (data: Data, identity: FileIdentity, descriptor: Int32) {
        guard let parent = try openTrustedPathParent(
            of: url,
            trustedRoots: trustedRoots
        ) else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery control-file parent disappeared."
            )
        }
        defer { Darwin.close(parent.descriptor) }
        let descriptor = parent.leafName.withCString { name in
            Darwin.openat(
                parent.descriptor,
                name,
                O_RDONLY | O_NOFOLLOW | O_CLOEXEC
            )
        }
        guard descriptor >= 0 else {
            throw trustedPathError("open portable-recovery control state")
        }
        var before = stat()
        guard Darwin.fstat(descriptor, &before) == 0,
              before.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              before.st_nlink == 1,
              before.st_uid == geteuid(),
              before.st_mode & mode_t(S_IRWXG | S_IRWXO) == 0,
              before.st_dev == parent.device,
              before.st_size >= 0,
              before.st_size <= 1_048_576 else {
            Darwin.close(descriptor)
            throw DatabaseError.migrationFailed(
                "The portable-recovery control state has unsafe metadata."
            )
        }
        do {
            let data = try readAll(
                descriptor: descriptor,
                maximumSize: 1_048_576
            )
            var after = stat()
            guard Darwin.fstat(descriptor, &after) == 0,
                  identity(from: after) == identity(from: before),
                  after.st_size == before.st_size,
                  after.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec,
                  after.st_mtimespec.tv_nsec == before.st_mtimespec.tv_nsec,
                  after.st_ctimespec.tv_sec == before.st_ctimespec.tv_sec,
                  after.st_ctimespec.tv_nsec == before.st_ctimespec.tv_nsec,
                  let named = try trustedEntryMetadata(
                    parentDescriptor: parent.descriptor,
                    leafName: parent.leafName
                  ), identity(from: named) == identity(from: before) else {
                throw DatabaseError.migrationFailed(
                    "The portable-recovery control state changed while it was read."
                )
            }
            try validateTrustedDirectoryStillNamed(
                at: url.deletingLastPathComponent(),
                retainedDevice: parent.device,
                retainedInode: parent.inode,
                trustedRoots: trustedRoots
            )
            return (data, identity(from: before), descriptor)
        } catch {
            Darwin.close(descriptor)
            throw error
        }
    }

    /// Strict write temporaries are never recovery authority: their writer has
    /// not completed the no-replace rename. With the exclusive lifecycle lock,
    /// no cooperative stage/claim/formal writer can still be using them. Move
    /// each retained inode to an unpredictable recognized quarantine, prove the
    /// move, then unlink and prove the retained descriptor has no names left.
    /// The bytes are never decoded, promoted, or used for a Keychain decision.
    nonisolated private static func removeAbandonedPortableRestoreControlFiles(
        for databaseURL: URL,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws {
        guard lifecycleLock.mode == .exclusive else {
            throw DatabaseError.archiveInUse
        }
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        var temporaryURLs = try portableRestoreAbandonedControlURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        // A strict write temporary is never authority, regardless of the
        // transaction ID encoded in its name: its writer has not completed the
        // no-replace rename. Exclusivity proves no cooperative writer is live,
        // including when no canonical staging receipt survived the same crash.
        let formalTemporaries = try portableRestoreFormalReceiptWriteTemporaries(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        temporaryURLs.append(contentsOf: formalTemporaries.map(\.url))

        for url in uniqueURLs(temporaryURLs).sorted(by: {
            $0.lastPathComponent < $1.lastPathComponent
        }) {
            try quarantineAndRemoveAbandonedPortableRestoreControlFile(
                at: url,
                for: databaseURL,
                trustedRoots: trustedRoots
            )
        }
        guard try portableRestoreAbandonedControlURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        ).isEmpty else {
            throw DatabaseError.migrationFailed(
                "Portable-recovery control temporaries remained after cleanup."
            )
        }
        guard try portableRestoreFormalReceiptWriteTemporaries(
            for: databaseURL,
            trustedRoots: trustedRoots
        ).isEmpty else {
            throw DatabaseError.migrationFailed(
                "Portable-recovery receipt temporaries remained after cleanup."
            )
        }
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
    }

    nonisolated private static func quarantineAndRemoveAbandonedPortableRestoreControlFile(
        at sourceURL: URL,
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        let pinned = try readPinnedPortableRestoreControlFile(
            at: sourceURL,
            trustedRoots: trustedRoots
        )
        defer { Darwin.close(pinned.descriptor) }
        var retainedBefore = stat()
        guard Darwin.fstat(pinned.descriptor, &retainedBefore) == 0,
              identity(from: retainedBefore) == pinned.identity,
              retainedBefore.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              retainedBefore.st_mode & mode_t(0o777)
                == mode_t(S_IRUSR | S_IWUSR),
              retainedBefore.st_uid == geteuid(),
              retainedBefore.st_nlink == 1 else {
            throw DatabaseError.migrationFailed(
                "An abandoned portable-recovery control file has unsafe metadata."
            )
        }

        let quarantineURL = portableRestoreAbandonedControlQuarantineURL(
            for: databaseURL,
            nonce: UUID().uuidString
        )
        guard sourceURL.deletingLastPathComponent().standardizedFileURL
                == quarantineURL.deletingLastPathComponent().standardizedFileURL,
              let sourceParent = try openTrustedPathParent(
                of: sourceURL,
                trustedRoots: trustedRoots
              ),
              let quarantineParent = try openTrustedPathParent(
                of: quarantineURL,
                trustedRoots: trustedRoots
              ) else {
            throw DatabaseError.migrationFailed(
                "The abandoned portable-recovery control parent is unavailable."
            )
        }
        defer {
            Darwin.close(sourceParent.descriptor)
            Darwin.close(quarantineParent.descriptor)
        }
        guard sourceParent.device == quarantineParent.device,
              sourceParent.inode == quarantineParent.inode,
              try trustedEntryMetadata(
                parentDescriptor: quarantineParent.descriptor,
                leafName: quarantineParent.leafName
              ) == nil,
              let namedSource = try trustedEntryMetadata(
                parentDescriptor: sourceParent.descriptor,
                leafName: sourceParent.leafName
              ),
              identity(from: namedSource) == pinned.identity else {
            throw DatabaseError.migrationFailed(
                "The abandoned portable-recovery control name changed before quarantine."
            )
        }

        let renameResult = sourceParent.leafName.withCString { sourceName in
            quarantineParent.leafName.withCString { quarantineName in
                Darwin.renameatx_np(
                    sourceParent.descriptor,
                    sourceName,
                    quarantineParent.descriptor,
                    quarantineName,
                    UInt32(RENAME_EXCL)
                )
            }
        }
        guard renameResult == 0,
              Darwin.fsync(sourceParent.descriptor) == 0,
              try trustedEntryMetadata(
                parentDescriptor: sourceParent.descriptor,
                leafName: sourceParent.leafName
              ) == nil,
              let quarantined = try trustedEntryMetadata(
                parentDescriptor: quarantineParent.descriptor,
                leafName: quarantineParent.leafName
              ),
              identity(from: quarantined) == pinned.identity,
              quarantined.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              quarantined.st_mode & mode_t(0o777)
                == mode_t(S_IRUSR | S_IWUSR),
              quarantined.st_uid == geteuid(),
              quarantined.st_nlink == 1 else {
            throw DatabaseError.migrationFailed(
                "The abandoned portable-recovery control quarantine could not be identity-bound."
            )
        }
        var retainedAfterRename = stat()
        guard Darwin.fstat(pinned.descriptor, &retainedAfterRename) == 0,
              identity(from: retainedAfterRename) == pinned.identity,
              retainedAfterRename.st_nlink == 1 else {
            throw DatabaseError.migrationFailed(
                "The retained portable-recovery control inode changed during quarantine."
            )
        }
        let unlinkResult = quarantineParent.leafName.withCString { name in
            Darwin.unlinkat(quarantineParent.descriptor, name, 0)
        }
        guard unlinkResult == 0 else {
            throw trustedPathError(
                "unlink an abandoned portable-recovery control quarantine"
            )
        }
        var retainedAfterUnlink = stat()
        guard Darwin.fstat(pinned.descriptor, &retainedAfterUnlink) == 0,
              retainedAfterUnlink.st_dev == retainedBefore.st_dev,
              retainedAfterUnlink.st_ino == retainedBefore.st_ino,
              retainedAfterUnlink.st_nlink == 0,
              Darwin.fsync(quarantineParent.descriptor) == 0 else {
            throw DatabaseError.migrationFailed(
                "The abandoned portable-recovery control inode was not fully removed."
            )
        }
        try validateTrustedDirectoryStillNamed(
            at: sourceURL.deletingLastPathComponent(),
            retainedDevice: sourceParent.device,
            retainedInode: sourceParent.inode,
            trustedRoots: trustedRoots
        )
    }

    nonisolated private static func validatePortableRestoreStagingReceipt(
        _ receipt: PortableRestoreStagingReceipt,
        databaseURL: URL
    ) throws {
        guard receipt.version == portableRestoreStagingVersion,
              isCanonicalUUID(receipt.transactionID),
              receipt.databasePath == databaseURL.standardizedFileURL.path,
              receipt.candidatePath == portableRestoreCandidateURL(
                for: databaseURL,
                transactionID: receipt.transactionID
              ).standardizedFileURL.path,
              isCanonicalSHA256Hex(receipt.candidateSeedSHA256),
              receipt.keyPlan.transactionID == receipt.transactionID else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery staging receipt is not bound to this archive and transaction."
            )
        }
        try DatabaseKeyStore.validatePortableRestoreKeyDescriptor(receipt.keyPlan)
    }

    nonisolated private static func loadPortableRestoreStagingReceipt(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> LoadedPortableRestoreStagingReceipt {
        let receiptURL = portableRestoreStagingReceiptURL(for: databaseURL)
        let pinned = try readPinnedPortableRestoreControlFile(
            at: receiptURL,
            trustedRoots: trustedRoots
        )
        do {
            let receipt = try JSONDecoder().decode(
                PortableRestoreStagingReceipt.self,
                from: pinned.data
            )
            try validatePortableRestoreStagingReceipt(
                receipt,
                databaseURL: databaseURL
            )
            guard let parent = try openTrustedDirectoryUncached(
                at: databaseURL.deletingLastPathComponent(),
                trustedRoots: trustedRoots.trustedRoots,
                createIfMissing: false
            ) else {
                throw DatabaseError.migrationFailed(
                    "The portable-recovery staging parent disappeared."
                )
            }
            defer { Darwin.close(parent.descriptor) }
            guard UInt64(parent.device) == receipt.databaseParentDevice,
                  UInt64(parent.inode) == receipt.databaseParentInode else {
                throw DatabaseError.migrationFailed(
                    "The portable-recovery staging parent was rebound after the receipt was created."
                )
            }
            return LoadedPortableRestoreStagingReceipt(
                receipt: receipt,
                receiptURL: receiptURL,
                receiptIdentity: pinned.identity,
                receiptData: pinned.data,
                receiptSHA256: sha256Hex(pinned.data),
                descriptor: pinned.descriptor
            )
        } catch {
            Darwin.close(pinned.descriptor)
            if error is DatabaseError || error is DatabaseKeyStoreError {
                throw error
            }
            throw DatabaseError.migrationFailed(
                "The portable-recovery staging receipt is unreadable or malformed; all recovery state was preserved."
            )
        }
    }

    nonisolated private static func loadPortableRestoreCandidateClaimIfPresent(
        staging: LoadedPortableRestoreStagingReceipt,
        databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> LoadedPortableRestoreCandidateClaim? {
        let claimURL = portableRestoreStagingClaimURL(for: databaseURL)
        guard try pathEntryMetadata(
            at: claimURL,
            trustedRoots: trustedRoots
        ) != nil else { return nil }
        let pinned = try readPinnedPortableRestoreControlFile(
            at: claimURL,
            trustedRoots: trustedRoots
        )
        do {
            let claim = try JSONDecoder().decode(
                PortableRestoreCandidateClaim.self,
                from: pinned.data
            )
            guard claim.version == portableRestoreStagingVersion,
                  claim.transactionID == staging.receipt.transactionID,
                  claim.databasePath == staging.receipt.databasePath,
                  claim.candidatePath == staging.receipt.candidatePath,
                  claim.stagingReceiptIdentity == staging.receiptIdentity,
                  claim.stagingReceiptSHA256 == staging.receiptSHA256,
                  claim.candidateIdentity.linkCount == 1,
                  claim.candidateSeedSHA256
                    == staging.receipt.candidateSeedSHA256 else {
                throw DatabaseError.migrationFailed(
                    "The portable-recovery candidate claim does not match its immutable staging receipt."
                )
            }
            return LoadedPortableRestoreCandidateClaim(
                claim: claim,
                claimURL: claimURL,
                claimIdentity: pinned.identity,
                claimData: pinned.data,
                descriptor: pinned.descriptor
            )
        } catch {
            Darwin.close(pinned.descriptor)
            if error is DatabaseError { throw error }
            throw DatabaseError.migrationFailed(
                "The portable-recovery candidate claim is unreadable or malformed; all recovery state was preserved."
            )
        }
    }

    nonisolated private static func requirePortableRestorePreparationLock(
        _ lifecycleLock: ArchiveLifecycleLock,
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        switch lifecycleLock.mode {
        case .shared, .exclusive:
            break
        }
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try validateTrustedDatabaseParentsStillNamed(
            [databaseURL],
            trustedRoots: trustedRoots
        )
    }

    nonisolated private static func createPortableRestoreSeedCandidate(
        _ seed: Data,
        at candidateURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> FileIdentity {
        guard seed.count == portableRestoreCandidateSeedLength,
              let parent = try openTrustedPathParent(
                of: candidateURL,
                trustedRoots: trustedRoots
              ) else {
            throw DatabaseError.migrationFailed(
                "The staged candidate parent is unavailable."
            )
        }
        defer { Darwin.close(parent.descriptor) }
        let descriptor = parent.leafName.withCString { name in
            Darwin.openat(
                parent.descriptor,
                name,
                O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW | O_CLOEXEC,
                S_IRUSR | S_IWUSR
            )
        }
        guard descriptor >= 0 else {
            throw trustedPathError("create the staged portable-recovery candidate")
        }
        var created = stat()
        guard Darwin.fstat(descriptor, &created) == 0,
              created.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              created.st_nlink == 1,
              created.st_uid == geteuid(),
              created.st_mode & mode_t(S_IRWXG | S_IRWXO) == 0,
              created.st_dev == parent.device else {
            Darwin.close(descriptor)
            throw DatabaseError.migrationFailed(
                "The staged candidate has unsafe ownership or identity."
            )
        }
        let createdIdentity = identity(from: created)
        var succeeded = false
        defer {
            Darwin.close(descriptor)
            if !succeeded,
               let named = try? trustedEntryMetadata(
                parentDescriptor: parent.descriptor,
                leafName: parent.leafName
               ),
               identity(from: named) == createdIdentity {
                _ = parent.leafName.withCString { name in
                    Darwin.unlinkat(parent.descriptor, name, 0)
                }
            }
        }
        try seed.withUnsafeBytes { bytes in
            try writeAll(
                descriptor: descriptor,
                baseAddress: bytes.baseAddress,
                count: bytes.count
            )
        }
        guard Darwin.fsync(descriptor) == 0,
              Darwin.fsync(parent.descriptor) == 0,
              let named = try trustedEntryMetadata(
                parentDescriptor: parent.descriptor,
                leafName: parent.leafName
              ), identity(from: named) == createdIdentity else {
            throw DatabaseError.migrationFailed(
                "The staged candidate seed could not be synchronized and identity-bound."
            )
        }
        try validateTrustedDirectoryStillNamed(
            at: candidateURL.deletingLastPathComponent(),
            retainedDevice: parent.device,
            retainedInode: parent.inode,
            trustedRoots: trustedRoots
        )
        succeeded = true
        return createdIdentity
    }

    nonisolated private static func truncatePortableRestoreSeedCandidate(
        at candidateURL: URL,
        expectedIdentity: FileIdentity,
        expectedSeedSHA256: String,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let parent = try openTrustedPathParent(
            of: candidateURL,
            trustedRoots: trustedRoots
        ) else {
            throw DatabaseError.migrationFailed(
                "The claimed portable-recovery candidate disappeared."
            )
        }
        defer { Darwin.close(parent.descriptor) }
        let descriptor = parent.leafName.withCString { name in
            Darwin.openat(
                parent.descriptor,
                name,
                O_RDWR | O_NOFOLLOW | O_CLOEXEC
            )
        }
        guard descriptor >= 0 else {
            throw trustedPathError("open the claimed portable-recovery candidate")
        }
        defer { Darwin.close(descriptor) }
        var metadata = stat()
        guard Darwin.fstat(descriptor, &metadata) == 0,
              identity(from: metadata) == expectedIdentity,
              metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              metadata.st_nlink == 1,
              metadata.st_uid == geteuid(),
              metadata.st_mode & mode_t(S_IRWXG | S_IRWXO) == 0,
              metadata.st_size == Int64(portableRestoreCandidateSeedLength) else {
            throw DatabaseError.migrationFailed(
                "The claimed portable-recovery candidate seed or identity changed before materialization."
            )
        }
        let seed = try readAll(
            descriptor: descriptor,
            maximumSize: portableRestoreCandidateSeedLength
        )
        guard seed.count == portableRestoreCandidateSeedLength,
              sha256Hex(seed) == expectedSeedSHA256,
              Darwin.ftruncate(descriptor, 0) == 0,
              Darwin.fsync(descriptor) == 0 else {
            throw DatabaseError.migrationFailed(
                "The claimed portable-recovery candidate seed or identity changed before materialization."
            )
        }
        try requirePathIdentity(
            at: candidateURL,
            expected: expectedIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try synchronizeDirectory(
            at: candidateURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
    }

    nonisolated private static func removeSeedOnlyPortableRestoreCandidate(
        at candidateURL: URL,
        expectedIdentity: FileIdentity,
        expectedSeedSHA256: String,
        trustedRoots: TrustedPathScope
    ) throws {
        let pinned = try readPinnedPortableRestoreCandidate(
            at: candidateURL,
            maximumSize: portableRestoreCandidateSeedLength,
            trustedRoots: trustedRoots
        )
        defer { Darwin.close(pinned.descriptor) }
        guard pinned.identity == expectedIdentity,
              pinned.data.count == portableRestoreCandidateSeedLength,
              sha256Hex(pinned.data) == expectedSeedSHA256 else {
            throw DatabaseError.migrationFailed(
                "The unclaimed staged candidate is not the recorded ownership seed."
            )
        }
        try requireNoCanonicalDatabaseSidecars(
            for: candidateURL,
            trustedRoots: trustedRoots
        )
        try unlinkTrustedRegularFile(
            at: candidateURL,
            expectedIdentity: expectedIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try synchronizeDirectory(
            at: candidateURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
    }

    nonisolated private static func readPinnedPortableRestoreCandidate(
        at url: URL,
        maximumSize: Int,
        trustedRoots: TrustedPathScope
    ) throws -> (data: Data, identity: FileIdentity, descriptor: Int32) {
        guard let parent = try openTrustedPathParent(
            of: url,
            trustedRoots: trustedRoots
        ) else {
            throw DatabaseError.migrationFailed(
                "The staged portable-recovery candidate parent disappeared."
            )
        }
        defer { Darwin.close(parent.descriptor) }
        let descriptor = parent.leafName.withCString { name in
            Darwin.openat(
                parent.descriptor,
                name,
                O_RDONLY | O_NOFOLLOW | O_CLOEXEC
            )
        }
        guard descriptor >= 0 else {
            throw trustedPathError("open a staged portable-recovery candidate")
        }
        var metadata = stat()
        guard Darwin.fstat(descriptor, &metadata) == 0,
              metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              metadata.st_nlink == 1,
              metadata.st_uid == geteuid(),
              metadata.st_mode & mode_t(S_IRWXG | S_IRWXO) == 0,
              metadata.st_dev == parent.device,
              metadata.st_size >= 0,
              metadata.st_size <= maximumSize else {
            Darwin.close(descriptor)
            throw DatabaseError.migrationFailed(
                "The staged portable-recovery candidate has unsafe metadata."
            )
        }
        do {
            let data = try readAll(
                descriptor: descriptor,
                maximumSize: maximumSize
            )
            let fileIdentity = identity(from: metadata)
            guard let named = try trustedEntryMetadata(
                parentDescriptor: parent.descriptor,
                leafName: parent.leafName
            ), identity(from: named) == fileIdentity else {
                throw DatabaseError.migrationFailed(
                    "The staged portable-recovery candidate changed while it was retained."
                )
            }
            return (data, fileIdentity, descriptor)
        } catch {
            Darwin.close(descriptor)
            throw error
        }
    }

    nonisolated private static func removeStagedPortableRestoreCandidate(
        staging: LoadedPortableRestoreStagingReceipt,
        claim: LoadedPortableRestoreCandidateClaim?,
        databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        let candidateURL = URL(fileURLWithPath: staging.receipt.candidatePath)
        let discardURL = portableRestoreStagingDiscardURL(
            for: databaseURL,
            transactionID: staging.receipt.transactionID
        )
        try requireNoCanonicalDatabaseSidecars(
            for: candidateURL,
            trustedRoots: trustedRoots
        )
        let candidateState = try inspectPathState(
            at: candidateURL,
            trustedRoots: trustedRoots
        )
        let discardState = try inspectPathState(
            at: discardURL,
            trustedRoots: trustedRoots
        )
        guard candidateState.format == .missing || discardState.format == .missing else {
            throw DatabaseError.migrationFailed(
                "Both staged and quarantined portable-recovery candidates exist; all state was preserved."
            )
        }

        if candidateState.format != .missing {
            let expectedIdentity: FileIdentity
            if let claim {
                expectedIdentity = claim.claim.candidateIdentity
                try requirePathIdentity(
                    at: candidateURL,
                    expected: expectedIdentity,
                    requireSingleLink: true,
                    trustedRoots: trustedRoots
                )
            } else {
                let seed = try readPinnedPortableRestoreCandidate(
                    at: candidateURL,
                    maximumSize: portableRestoreCandidateSeedLength,
                    trustedRoots: trustedRoots
                )
                defer { Darwin.close(seed.descriptor) }
                guard seed.data.count == portableRestoreCandidateSeedLength,
                      sha256Hex(seed.data)
                        == staging.receipt.candidateSeedSHA256 else {
                    throw DatabaseError.migrationFailed(
                        "An unclaimed portable-recovery candidate is not the durable ownership seed."
                    )
                }
                expectedIdentity = seed.identity
            }
            try renameExclusively(
                from: candidateURL,
                to: discardURL,
                trustedRoots: trustedRoots
            )
            try synchronizeDirectory(
                at: databaseURL.deletingLastPathComponent(),
                trustedRoots: trustedRoots
            )
            try requirePathIdentity(
                at: discardURL,
                expected: expectedIdentity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
        }

        if try pathEntryMetadata(
            at: discardURL,
            trustedRoots: trustedRoots
        ) != nil {
            let expectedIdentity: FileIdentity
            if let claim {
                expectedIdentity = claim.claim.candidateIdentity
            } else {
                let seed = try readPinnedPortableRestoreCandidate(
                    at: discardURL,
                    maximumSize: portableRestoreCandidateSeedLength,
                    trustedRoots: trustedRoots
                )
                defer { Darwin.close(seed.descriptor) }
                guard seed.data.count == portableRestoreCandidateSeedLength,
                      sha256Hex(seed.data)
                        == staging.receipt.candidateSeedSHA256 else {
                    throw DatabaseError.migrationFailed(
                        "The unclaimed portable-recovery quarantine is not the durable ownership seed."
                    )
                }
                expectedIdentity = seed.identity
            }
            try unlinkTrustedRegularFile(
                at: discardURL,
                expectedIdentity: expectedIdentity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
            try synchronizeDirectory(
                at: databaseURL.deletingLastPathComponent(),
                trustedRoots: trustedRoots
            )
        }
    }

    nonisolated private static func requirePortableRestoreCandidateNamespaceAbsent(
        staging: PortableRestoreStagingReceipt,
        databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        let candidateURL = URL(fileURLWithPath: staging.candidatePath)
        let discardURL = portableRestoreStagingDiscardURL(
            for: databaseURL,
            transactionID: staging.transactionID
        )
        let paths = [candidateURL, discardURL] + ["-wal", "-shm", "-journal"].map {
            URL(fileURLWithPath: candidateURL.path + $0)
        }
        guard try paths.allSatisfy({
            try pathEntryMetadata(at: $0, trustedRoots: trustedRoots) == nil
        }) else {
            throw DatabaseError.migrationFailed(
                "Portable-recovery candidate cleanup could not prove the complete namespace absent."
            )
        }
        try synchronizeDirectory(
            at: databaseURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
    }

    nonisolated private static func portableRestoreArtifactIfPresent(
        role: String,
        originalURL: URL,
        recoveryURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> PortableRestoreArtifact? {
        guard try pathEntryMetadata(at: recoveryURL, trustedRoots: trustedRoots) == nil else {
            throw DatabaseError.migrationFailed(
                "A portable-recovery destination already exists for \(role); it was preserved."
            )
        }
        guard try pathEntryMetadata(at: originalURL, trustedRoots: trustedRoots) != nil else {
            return nil
        }
        let identity = try regularFileIdentity(
            at: originalURL,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        return PortableRestoreArtifact(
            role: role,
            originalPath: originalURL.standardizedFileURL.path,
            recoveryPath: recoveryURL.standardizedFileURL.path,
            identity: identity
        )
    }

    nonisolated private static func portableRestoreIdentity(
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws -> FileIdentity? {
        guard try pathEntryMetadata(at: url, trustedRoots: trustedRoots) != nil else {
            return nil
        }
        return try regularFileIdentity(
            at: url,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
    }

    nonisolated private static func quarantinePortableRestoreArtifact(
        _ artifact: PortableRestoreArtifact,
        trustedRoots: TrustedPathScope
    ) throws {
        let originalURL = URL(fileURLWithPath: artifact.originalPath)
        let recoveryURL = URL(fileURLWithPath: artifact.recoveryPath)
        let originalIdentity = try portableRestoreIdentity(
            at: originalURL,
            trustedRoots: trustedRoots
        )
        let recoveryIdentity = try portableRestoreIdentity(
            at: recoveryURL,
            trustedRoots: trustedRoots
        )
        guard originalIdentity == nil || recoveryIdentity == nil else {
            throw DatabaseError.migrationFailed(
                "Both names exist for receipt-owned \(artifact.role) recovery state."
            )
        }
        if let originalIdentity {
            guard originalIdentity == artifact.identity else {
                throw DatabaseError.migrationFailed(
                    "The receipt-owned \(artifact.role) changed before quarantine."
                )
            }
            try renameExclusively(
                from: originalURL,
                to: recoveryURL,
                trustedRoots: trustedRoots
            )
            try synchronizeDirectory(
                at: recoveryURL.deletingLastPathComponent(),
                trustedRoots: trustedRoots
            )
            try requirePathIdentity(
                at: recoveryURL,
                expected: artifact.identity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
            guard try portableRestoreIdentity(at: originalURL, trustedRoots: trustedRoots) == nil else {
                throw DatabaseError.migrationFailed(
                    "The original \(artifact.role) path reappeared during quarantine."
                )
            }
            return
        }
        guard recoveryIdentity == artifact.identity else {
            throw DatabaseError.migrationFailed(
                "The receipt-owned \(artifact.role) is missing or changed."
            )
        }
    }

    nonisolated private static func installPortableRestorePrimary(
        _ receipt: PortableRestoreReceipt,
        databaseURL: URL,
        candidateURL: URL,
        deviceKey: Data,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws {
        let canonicalIdentity = try portableRestoreIdentity(
            at: databaseURL,
            trustedRoots: trustedRoots
        )
        let candidatePathIdentity = try portableRestoreIdentity(
            at: candidateURL,
            trustedRoots: trustedRoots
        )
        let candidateIdentity = receipt.candidateIdentity

        let markerURL: URL
        if candidatePathIdentity == candidateIdentity {
            markerURL = candidateURL
        } else if canonicalIdentity == candidateIdentity {
            markerURL = databaseURL
        } else {
            throw DatabaseError.migrationFailed(
                "The receipt-owned restored candidate is not present at an authorized path."
            )
        }
        if markerURL.standardizedFileURL == candidateURL.standardizedFileURL {
            let candidateContent = try inspectPortableRestoreCandidateContent(
                at: candidateURL,
                deviceKey: deviceKey,
                expectedIdentity: candidateIdentity,
                transactionID: receipt.transactionID,
                trustedRoots: trustedRoots
            )
            if let expectedSHA256 = receipt.candidateSHA256,
               let expectedInstallationID = receipt.candidateInstallationID {
                guard candidateContent.encryptedSHA256 == expectedSHA256,
                      candidateContent.installationID == expectedInstallationID else {
                    throw DatabaseError.migrationFailed(
                        "The receipt-owned portable-recovery candidate changed before installation."
                    )
                }
            }
        } else {
            try verifyPortableRestoreMarker(
                at: markerURL,
                deviceKey: deviceKey,
                transactionID: receipt.transactionID,
                trustedRoots: trustedRoots
            )
        }

        if let original = receipt.originalPrimary {
            let recoveryURL = URL(fileURLWithPath: original.recoveryPath)
            let recoveryIdentity = try portableRestoreIdentity(
                at: recoveryURL,
                trustedRoots: trustedRoots
            )
            switch (canonicalIdentity, candidatePathIdentity, recoveryIdentity) {
            case (original.identity?, candidateIdentity?, nil):
                let installation = try conditionallyInstallVerifiedFile(
                    at: databaseURL,
                    with: candidateURL,
                    expectedSourceIdentity: candidateIdentity,
                    expectedDestinationIdentity: original.identity,
                    atomicallySwapExistingDestination: true,
                    afterDestinationQuarantineBeforeInstall: {
                        try validateArchiveLifecycleLock(
                            lifecycleLock,
                            for: databaseURL,
                            trustedRoots: trustedRoots
                        )
                    },
                    trustedRoots: trustedRoots
                )
                guard installation.displacedURL?.standardizedFileURL == candidateURL.standardizedFileURL,
                      installation.displacedIdentity == original.identity else {
                    throw DatabaseError.migrationFailed(
                        "The unavailable archive was not retained after the atomic restore swap."
                    )
                }
                try renameExclusively(
                    from: candidateURL,
                    to: recoveryURL,
                    trustedRoots: trustedRoots
                )
            case (candidateIdentity?, original.identity?, nil):
                try renameExclusively(
                    from: candidateURL,
                    to: recoveryURL,
                    trustedRoots: trustedRoots
                )
            case (candidateIdentity?, nil, original.identity?):
                break
            default:
                throw DatabaseError.migrationFailed(
                    "The portable-recovery primary files do not match a restartable receipt state."
                )
            }
            try requirePathIdentity(
                at: recoveryURL,
                expected: original.identity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
        } else {
            switch (canonicalIdentity, candidatePathIdentity) {
            case (nil, candidateIdentity?):
                let installation = try conditionallyInstallVerifiedFile(
                    at: databaseURL,
                    with: candidateURL,
                    expectedSourceIdentity: candidateIdentity,
                    expectedDestinationIdentity: nil,
                    afterDestinationQuarantineBeforeInstall: {
                        try validateArchiveLifecycleLock(
                            lifecycleLock,
                            for: databaseURL,
                            trustedRoots: trustedRoots
                        )
                    },
                    trustedRoots: trustedRoots
                )
                guard installation.displacedURL == nil,
                      installation.displacedIdentity == nil else {
                    throw DatabaseError.migrationFailed(
                        "A missing archive restore unexpectedly displaced another file."
                    )
                }
            case (candidateIdentity?, nil):
                break
            default:
                throw DatabaseError.migrationFailed(
                    "The missing-archive restore does not match a restartable receipt state."
                )
            }
        }
        try synchronizeDirectory(
            at: databaseURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
    }

    nonisolated private static func requireCompletedPortableRestoreArtifactState(
        _ receipt: PortableRestoreReceipt,
        databaseURL: URL,
        requireCanonicalSidecarsAbsent: Bool = true,
        trustedRoots: TrustedPathScope
    ) throws {
        guard try portableRestoreIdentity(at: databaseURL, trustedRoots: trustedRoots)
                == receipt.candidateIdentity,
              try portableRestoreIdentity(
                at: URL(fileURLWithPath: receipt.candidatePath),
                trustedRoots: trustedRoots
              ) == nil else {
            throw DatabaseError.migrationFailed(
                "The restored canonical archive is not the receipt-owned candidate."
            )
        }
        if let original = receipt.originalPrimary {
            guard try portableRestoreIdentity(
                at: URL(fileURLWithPath: original.originalPath),
                trustedRoots: trustedRoots
              ) == receipt.candidateIdentity,
              try portableRestoreIdentity(
                at: URL(fileURLWithPath: original.recoveryPath),
                trustedRoots: trustedRoots
              ) == original.identity else {
                throw DatabaseError.migrationFailed(
                    "The previous primary archive is not retained at its receipt-owned recovery path."
                )
            }
        }
        for artifact in receipt.retainedArtifacts {
            guard try portableRestoreIdentity(
                at: URL(fileURLWithPath: artifact.originalPath),
                trustedRoots: trustedRoots
              ) == nil,
              try portableRestoreIdentity(
                at: URL(fileURLWithPath: artifact.recoveryPath),
                trustedRoots: trustedRoots
              ) == artifact.identity else {
                throw DatabaseError.migrationFailed(
                    "A retained portable-recovery \(artifact.role) is missing or rebound."
                )
            }
        }
        if requireCanonicalSidecarsAbsent {
            try requireNoCanonicalDatabaseSidecars(for: databaseURL, trustedRoots: trustedRoots)
        }
    }

    /// Completed known-healthy replacement manifests are cleanup authority,
    /// not indefinite retention authority. Every old recovery path may be
    /// either the exact receipt-bound inode or already absent after an earlier
    /// cleanup attempt; any replacement inode fails closed.
    nonisolated private static func requireCompletedPortableRestoreCleanupState(
        _ receipt: PortableRestoreReceipt,
        databaseURL: URL,
        currentInstallationID: String,
        requireCanonicalSidecarsAbsent: Bool = true,
        trustedRoots: TrustedPathScope
    ) throws {
        guard receipt.version >= portableRestoreContentBindingVersion,
              receipt.origin == .knownHealthyReplacement,
              receipt.candidateInstallationID == currentInstallationID,
              let original = receipt.originalPrimary,
              try portableRestoreIdentity(
                at: databaseURL,
                trustedRoots: trustedRoots
              ) == receipt.candidateIdentity,
              try portableRestoreIdentity(
                at: URL(fileURLWithPath: receipt.candidatePath),
                trustedRoots: trustedRoots
              ) == nil else {
            throw DatabaseError.migrationFailed(
                "The completed healthy portable replacement no longer owns the canonical archive state."
            )
        }
        let originalRecoveryIdentity = try portableRestoreIdentity(
            at: URL(fileURLWithPath: original.recoveryPath),
            trustedRoots: trustedRoots
        )
        guard originalRecoveryIdentity == nil || originalRecoveryIdentity == original.identity else {
            throw DatabaseError.migrationFailed(
                "The previous healthy archive recovery path was rebound before cleanup."
            )
        }
        for artifact in receipt.retainedArtifacts {
            guard try portableRestoreIdentity(
                at: URL(fileURLWithPath: artifact.originalPath),
                trustedRoots: trustedRoots
              ) == nil else {
                throw DatabaseError.migrationFailed(
                    "A completed healthy portable replacement regained a canonical \(artifact.role) sidecar."
                )
            }
            let recoveryIdentity = try portableRestoreIdentity(
                at: URL(fileURLWithPath: artifact.recoveryPath),
                trustedRoots: trustedRoots
            )
            guard recoveryIdentity == nil || recoveryIdentity == artifact.identity else {
                throw DatabaseError.migrationFailed(
                    "A retained healthy portable-replacement \(artifact.role) path was rebound before cleanup."
                )
            }
        }
        if requireCanonicalSidecarsAbsent {
            try requireNoCanonicalDatabaseSidecars(for: databaseURL, trustedRoots: trustedRoots)
        }
    }

    nonisolated private static func completedPortableRestoreRecoveryArtifactsRemain(
        _ receipt: PortableRestoreReceipt,
        trustedRoots: TrustedPathScope
    ) throws -> Bool {
        let artifacts = [receipt.originalPrimary].compactMap { $0 }
            + receipt.retainedArtifacts
        for artifact in artifacts {
            if try portableRestoreIdentity(
                at: URL(fileURLWithPath: artifact.recoveryPath),
                trustedRoots: trustedRoots
            ) == artifact.identity {
                return true
            }
        }
        return false
    }

    nonisolated private static func removeCompletedPortableRestoreRecoveryArtifacts(
        _ receipt: PortableRestoreReceipt,
        manifestURL: URL,
        manifestIdentity: FileIdentity,
        databaseURL: URL,
        deviceKey: Data,
        currentInstallationID: String,
        trustedRoots: TrustedPathScope
    ) throws {
        try requirePathIdentity(
            at: manifestURL,
            expected: manifestIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try requireCompletedPortableRestoreCleanupState(
            receipt,
            databaseURL: databaseURL,
            currentInstallationID: currentInstallationID,
            trustedRoots: trustedRoots
        )
        try requirePortableRestoreInstallationIdentity(
            receipt,
            at: databaseURL,
            deviceKey: deviceKey,
            trustedRoots: trustedRoots
        )
        let artifacts = Array(receipt.retainedArtifacts.reversed())
            + [receipt.originalPrimary].compactMap { $0 }
        for artifact in artifacts {
            let recoveryURL = URL(fileURLWithPath: artifact.recoveryPath)
            let recoveryIdentity = try portableRestoreIdentity(
                at: recoveryURL,
                trustedRoots: trustedRoots
            )
            guard recoveryIdentity == nil || recoveryIdentity == artifact.identity else {
                throw DatabaseError.migrationFailed(
                    "A completed healthy portable-replacement recovery path changed before deletion."
                )
            }
            if recoveryIdentity == artifact.identity {
                try unlinkTrustedRegularFile(
                    at: recoveryURL,
                    expectedIdentity: artifact.identity,
                    requireSingleLink: true,
                    trustedRoots: trustedRoots
                )
            }
        }
        try synchronizeDirectory(
            at: databaseURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
        try requireCompletedPortableRestoreCleanupState(
            receipt,
            databaseURL: databaseURL,
            currentInstallationID: currentInstallationID,
            trustedRoots: trustedRoots
        )
        try requirePortableRestoreInstallationIdentity(
            receipt,
            at: databaseURL,
            deviceKey: deviceKey,
            trustedRoots: trustedRoots
        )
        guard try !completedPortableRestoreRecoveryArtifactsRemain(
            receipt,
            trustedRoots: trustedRoots
        ) else {
            throw DatabaseError.migrationFailed(
                "The previous healthy archive recovery set was not completely removed."
            )
        }
        try requirePathIdentity(
            at: manifestURL,
            expected: manifestIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
    }

    nonisolated private static func rollbackPortableRestore(
        _ receipt: PortableRestoreReceipt,
        databaseURL: URL,
        candidateURL: URL,
        lifecycleLock: ArchiveLifecycleLock,
        trustedRoots: TrustedPathScope
    ) throws {
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let candidateIdentity = receipt.candidateIdentity
        var canonicalIdentity = try portableRestoreIdentity(
            at: databaseURL,
            trustedRoots: trustedRoots
        )
        var candidatePathIdentity = try portableRestoreIdentity(
            at: candidateURL,
            trustedRoots: trustedRoots
        )

        if let original = receipt.originalPrimary {
            let recoveryURL = URL(fileURLWithPath: original.recoveryPath)
            var recoveryIdentity = try portableRestoreIdentity(
                at: recoveryURL,
                trustedRoots: trustedRoots
            )
            if canonicalIdentity == candidateIdentity,
               candidatePathIdentity == original.identity,
               recoveryIdentity == nil {
                _ = try conditionallyInstallVerifiedFile(
                    at: databaseURL,
                    with: candidateURL,
                    expectedSourceIdentity: original.identity,
                    expectedDestinationIdentity: candidateIdentity,
                    atomicallySwapExistingDestination: true,
                    trustedRoots: trustedRoots
                )
            } else if canonicalIdentity == candidateIdentity,
                      candidatePathIdentity == nil,
                      recoveryIdentity == original.identity {
                _ = try conditionallyInstallVerifiedFile(
                    at: databaseURL,
                    with: recoveryURL,
                    expectedSourceIdentity: original.identity,
                    expectedDestinationIdentity: candidateIdentity,
                    atomicallySwapExistingDestination: true,
                    trustedRoots: trustedRoots
                )
                try renameExclusively(
                    from: recoveryURL,
                    to: candidateURL,
                    trustedRoots: trustedRoots
                )
            } else if canonicalIdentity == original.identity,
                      candidatePathIdentity == nil,
                      recoveryIdentity == candidateIdentity {
                try renameExclusively(
                    from: recoveryURL,
                    to: candidateURL,
                    trustedRoots: trustedRoots
                )
            } else if !(canonicalIdentity == original.identity
                        && candidatePathIdentity == candidateIdentity
                        && recoveryIdentity == nil) {
                throw DatabaseError.migrationFailed(
                    "Portable recovery could not prove a reversible primary-file state."
                )
            }
            canonicalIdentity = try portableRestoreIdentity(
                at: databaseURL,
                trustedRoots: trustedRoots
            )
            candidatePathIdentity = try portableRestoreIdentity(
                at: candidateURL,
                trustedRoots: trustedRoots
            )
            recoveryIdentity = try portableRestoreIdentity(
                at: recoveryURL,
                trustedRoots: trustedRoots
            )
            guard canonicalIdentity == original.identity,
                  candidatePathIdentity == candidateIdentity,
                  recoveryIdentity == nil else {
                throw DatabaseError.migrationFailed(
                    "Portable recovery could not restore the original primary-file binding."
                )
            }
        } else if canonicalIdentity == candidateIdentity,
                  candidatePathIdentity == nil {
            try renameExclusively(
                from: databaseURL,
                to: candidateURL,
                trustedRoots: trustedRoots
            )
        } else if !(canonicalIdentity == nil && candidatePathIdentity == candidateIdentity) {
            throw DatabaseError.migrationFailed(
                "Portable recovery could not restore the missing-primary state."
            )
        }

        for artifact in receipt.retainedArtifacts.reversed() {
            let originalURL = URL(fileURLWithPath: artifact.originalPath)
            let recoveryURL = URL(fileURLWithPath: artifact.recoveryPath)
            let originalIdentity = try portableRestoreIdentity(
                at: originalURL,
                trustedRoots: trustedRoots
            )
            let recoveryIdentity = try portableRestoreIdentity(
                at: recoveryURL,
                trustedRoots: trustedRoots
            )
            if originalIdentity == nil, recoveryIdentity == artifact.identity {
                try renameExclusively(
                    from: recoveryURL,
                    to: originalURL,
                    trustedRoots: trustedRoots
                )
            } else if !(originalIdentity == artifact.identity && recoveryIdentity == nil) {
                throw DatabaseError.migrationFailed(
                    "Portable recovery could not restore its receipt-owned \(artifact.role)."
                )
            }
        }
        try synchronizeDirectory(
            at: databaseURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
        try validateArchiveLifecycleLock(
            lifecycleLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
    }

    nonisolated private static func requirePortableRestoreCandidateContentBinding(
        _ receipt: PortableRestoreReceipt,
        at url: URL,
        deviceKey: Data,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let expectedSHA256 = receipt.candidateSHA256,
              let expectedInstallationID = receipt.candidateInstallationID else {
            // Version 1 receipts predate content attestation and retain their
            // marker/inode recovery semantics solely to converge safely.
            return
        }
        let content = try inspectPortableRestoreCandidateContent(
            at: url,
            deviceKey: deviceKey,
            expectedIdentity: receipt.candidateIdentity,
            transactionID: receipt.transactionID,
            trustedRoots: trustedRoots
        )
        guard content.encryptedSHA256 == expectedSHA256,
              content.installationID == expectedInstallationID else {
            throw DatabaseError.migrationFailed(
                "The portable-recovery candidate no longer matches its durable content binding."
            )
        }
    }

    nonisolated private static func requirePortableRestoreInstallationIdentity(
        _ receipt: PortableRestoreReceipt,
        at url: URL,
        deviceKey: Data,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let expectedInstallationID = receipt.candidateInstallationID else {
            return
        }
        let inspected = try inspectPathState(at: url, trustedRoots: trustedRoots)
        guard inspected.format == .encryptedOrUnknown,
              inspected.identity == receipt.candidateIdentity else {
            throw DatabaseError.migrationFailed(
                "The installed portable recovery no longer owns its canonical file."
            )
        }
        try requireNoCanonicalDatabaseSidecars(for: url, trustedRoots: trustedRoots)
        let opened = try openEncryptedDatabase(
            at: url,
            keyMaterial: .raw(deviceKey),
            createIfMissing: false,
            expectedPathState: inspected,
            reconcilePendingInPlaceMigrationArtifacts: false,
            readOnly: true,
            trustedRoots: trustedRoots
        )
        defer { sqlite3_close(opened.handle) }
        let currentIdentity = try archiveContentIdentity(on: opened.handle)
        try requireDatabaseHandleHasNotMoved(opened.handle)
        try requirePathState(inspected, at: url, trustedRoots: trustedRoots)
        guard currentIdentity.installationID == expectedInstallationID else {
            throw DatabaseError.migrationFailed(
                "The installed portable recovery does not match its completed installation identity."
            )
        }
    }

    nonisolated private static func verifyPortableRestoreMarker(
        at url: URL,
        deviceKey: Data,
        transactionID: String,
        trustedRoots: TrustedPathScope
    ) throws {
        let opened = try openEncryptedDatabase(
            at: url,
            keyMaterial: .raw(deviceKey),
            createIfMissing: false,
            reconcilePendingInPlaceMigrationArtifacts: false,
            trustedRoots: trustedRoots
        )
        defer { sqlite3_close(opened.handle) }
        try requirePortableRestoreMarker(
            on: opened.handle,
            transactionID: transactionID
        )
    }

    /// A crash while the final marker DROP is committing can leave SQLite's
    /// rollback journal beside an otherwise fully installed receipt-owned
    /// candidate. At that point the candidate path is absent, the canonical
    /// inode is receipt-bound, and every displaced archive artifact is already
    /// retained. Permit only that narrow DELETE-journal state, let SQLite recover
    /// it with the receipt's key, then require the sidecar namespace to be clean.
    nonisolated private static func recoverInstalledPortableRestoreFinalizationIfNeeded(
        _ receipt: PortableRestoreReceipt,
        databaseURL: URL,
        deviceKey: Data,
        trustedRoots: TrustedPathScope
    ) throws {
        let walURL = URL(fileURLWithPath: databaseURL.path + "-wal")
        let shmURL = URL(fileURLWithPath: databaseURL.path + "-shm")
        guard try pathEntryMetadata(at: walURL, trustedRoots: trustedRoots) == nil,
              try pathEntryMetadata(at: shmURL, trustedRoots: trustedRoots) == nil else {
            throw DatabaseError.migrationFailed(
                "The installed portable recovery has unexpected WAL state; every recovery file was preserved."
            )
        }

        let journalURL = URL(fileURLWithPath: databaseURL.path + "-journal")
        guard let journalMetadata = try pathEntryMetadata(
            at: journalURL,
            trustedRoots: trustedRoots
        ) else {
            return
        }
        guard journalMetadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              journalMetadata.st_nlink == 1,
              journalMetadata.st_uid == geteuid(),
              journalMetadata.st_mode & mode_t(S_IRWXG | S_IRWXO) == 0 else {
            throw DatabaseError.migrationFailed(
                "The installed portable recovery has an unsafe finalization journal; it was preserved."
            )
        }

        let canonicalState = try inspectPathState(
            at: databaseURL,
            trustedRoots: trustedRoots
        )
        guard canonicalState.identity == receipt.candidateIdentity else {
            throw DatabaseError.migrationFailed(
                "The installed portable recovery changed before journal recovery."
            )
        }
        let opened = try openEncryptedDatabase(
            at: databaseURL,
            key: deviceKey,
            createIfMissing: false,
            expectedPathState: canonicalState,
            reconcilePendingInPlaceMigrationArtifacts: false,
            trustedRoots: trustedRoots
        )
        var openedIsClosed = false
        defer {
            if !openedIsClosed {
                sqlite3_close(opened.handle)
            }
        }
        try requireCipherIntegrity(on: opened.handle)
        let logicalIntegrity = try scalarText(on: opened.handle, sql: "PRAGMA integrity_check;")
        guard logicalIntegrity.caseInsensitiveCompare("ok") == .orderedSame else {
            throw DatabaseError.encryptionFailed(
                "Restored archive journal recovery failed integrity verification: \(logicalIntegrity)"
            )
        }
        try execute(on: opened.handle, sql: "PRAGMA journal_mode=DELETE;")
        try execute(on: opened.handle, sql: "BEGIN IMMEDIATE; COMMIT;")
        let closeResult = sqlite3_close_v2(opened.handle)
        openedIsClosed = closeResult == SQLITE_OK
        guard closeResult == SQLITE_OK else {
            throw DatabaseError.migrationFailed(
                "Could not close the restored archive after journal recovery."
            )
        }
        try requirePathState(canonicalState, at: databaseURL, trustedRoots: trustedRoots)
        try requireNoCanonicalDatabaseSidecars(for: databaseURL, trustedRoots: trustedRoots)
    }

    nonisolated private static func portableRestoreMarkerIsPresent(
        at url: URL,
        deviceKey: Data,
        transactionID: String,
        trustedRoots: TrustedPathScope
    ) throws -> Bool {
        let opened = try openEncryptedDatabase(
            at: url,
            keyMaterial: .raw(deviceKey),
            createIfMissing: false,
            reconcilePendingInPlaceMigrationArtifacts: false,
            trustedRoots: trustedRoots
        )
        defer { sqlite3_close(opened.handle) }
        let tableCount = try scalarInt64(
            on: opened.handle,
            sql: "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = '\(portableRestoreMarkerTable)';"
        )
        guard tableCount == 0 || tableCount == 1 else {
            throw DatabaseError.migrationFailed(
                "The restored archive has an ambiguous portable-recovery marker."
            )
        }
        if tableCount == 1 {
            try requirePortableRestoreMarker(
                on: opened.handle,
                transactionID: transactionID
            )
            return true
        }
        return false
    }

    nonisolated private static func requirePortableRestoreMarker(
        on connection: OpaquePointer,
        transactionID: String
    ) throws {
        let tableCount = try scalarInt64(
            on: connection,
            sql: "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = '\(portableRestoreMarkerTable)';"
        )
        guard tableCount == 1 else {
            throw DatabaseError.migrationFailed(
                "The restored archive has no durable portable-recovery transaction marker."
            )
        }
        let marker = try scalarText(
            on: connection,
            sql: "SELECT transaction_id FROM \(portableRestoreMarkerTable) LIMIT 1;"
        )
        let markerCount = try scalarInt64(
            on: connection,
            sql: "SELECT count(*) FROM \(portableRestoreMarkerTable);"
        )
        guard markerCount == 1, marker == transactionID else {
            throw DatabaseError.migrationFailed(
                "The restored archive marker does not match its portable-recovery receipt."
            )
        }
    }

    nonisolated private static func validateInPlaceMigrationReceipt(
        _ receipt: InPlaceMigrationReceipt,
        receiptURL: URL,
        databaseURL: URL
    ) throws {
        guard receipt.version == inPlaceMigrationReceiptVersion,
              UUID(uuidString: receipt.migrationID) != nil,
              receipt.databasePath == databaseURL.standardizedFileURL.path,
              receiptURL.standardizedFileURL
                == inPlaceMigrationReceiptURL(
                    for: databaseURL,
                    migrationID: receipt.migrationID
                ).standardizedFileURL,
              receipt.originalIdentity.linkCount == 1,
              receipt.candidateIdentity.linkCount == 1,
              receipt.backupIdentity.linkCount == 1 else {
            throw DatabaseError.migrationFailed(
                "The in-place migration receipt does not describe this archive and three unique regular files."
            )
        }
        let identities = [
            receipt.originalIdentity,
            receipt.candidateIdentity,
            receipt.backupIdentity
        ]
        let inodeKeys = Set(identities.map { "\($0.device):\($0.inode)" })
        guard inodeKeys.count == identities.count else {
            throw DatabaseError.migrationFailed(
                "The in-place migration receipt aliases two recovery roles to one inode."
            )
        }
    }

    @discardableResult
    nonisolated private static func writeInPlaceMigrationReceipt(
        _ receipt: InPlaceMigrationReceipt,
        to receiptURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> FileIdentity {
        let databaseURL = URL(fileURLWithPath: receipt.databasePath)
        try validateInPlaceMigrationReceipt(
            receipt,
            receiptURL: receiptURL,
            databaseURL: databaseURL
        )
        guard try pathEntryMetadata(at: receiptURL, trustedRoots: trustedRoots) == nil else {
            throw DatabaseError.migrationFailed(
                "An in-place migration receipt already exists at the selected UUID path."
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            try writeTrustedFileExclusively(
                encoder.encode(receipt),
                to: receiptURL,
                trustedRoots: trustedRoots
            )
            try setOwnerOnlyPermissions(at: receiptURL, trustedRoots: trustedRoots)
            try synchronizeFile(at: receiptURL, trustedRoots: trustedRoots)
            let receiptIdentity = try regularFileIdentity(
                at: receiptURL,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
            try synchronizeDirectory(
                at: receiptURL.deletingLastPathComponent(),
                trustedRoots: trustedRoots
            )
            try requirePathIdentity(
                at: receiptURL,
                expected: receiptIdentity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
            return receiptIdentity
        } catch let error as DatabaseError {
            throw error
        } catch {
            throw DatabaseError.migrationFailed(
                "Could not persist the in-place migration receipt: \(error.localizedDescription)"
            )
        }
    }

    nonisolated private static func loadSoleInPlaceMigrationReceipt(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> LoadedInPlaceMigrationReceipt {
        let artifacts = try migrationArtifactURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let receiptPrefix = ".\(databaseURL.lastPathComponent).sqlcipher-in-place-receipt-"
        let receiptURLs = artifacts.filter {
            $0.lastPathComponent.hasPrefix(receiptPrefix)
                && $0.lastPathComponent.hasSuffix(".json")
        }
        guard receiptURLs.count == 1, let receiptURL = receiptURLs.first else {
            throw DatabaseError.migrationFailed(
                "Migration-like recovery files lack one unique ownership receipt; all were preserved."
            )
        }

        let receiptIdentity = try regularFileIdentity(
            at: receiptURL,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        let receipt: InPlaceMigrationReceipt
        do {
            receipt = try JSONDecoder().decode(
                InPlaceMigrationReceipt.self,
                from: readTrustedRegularFile(
                    at: receiptURL,
                    maximumSize: 1_048_576,
                    trustedRoots: trustedRoots
                )
            )
        } catch {
            throw DatabaseError.migrationFailed(
                "The in-place migration receipt is unreadable or malformed; all recovery files were preserved."
            )
        }
        try requirePathIdentity(
            at: receiptURL,
            expected: receiptIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try validateInPlaceMigrationReceipt(
            receipt,
            receiptURL: receiptURL,
            databaseURL: databaseURL
        )

        let candidateURL = inPlaceMigrationCandidateURL(
            for: databaseURL,
            migrationID: receipt.migrationID
        )
        let backupURL = inPlaceMigrationBackupURL(
            for: databaseURL,
            migrationID: receipt.migrationID
        )
        let ownedPaths = Set([
            receiptURL.standardizedFileURL.path,
            candidateURL.standardizedFileURL.path,
            backupURL.standardizedFileURL.path
        ])
        guard artifacts.allSatisfy({ ownedPaths.contains($0.standardizedFileURL.path) }) else {
            throw DatabaseError.migrationFailed(
                "An unowned migration-like file collides with verified recovery state; nothing was removed."
            )
        }
        return LoadedInPlaceMigrationReceipt(
            receipt: receipt,
            receiptURL: receiptURL,
            receiptIdentity: receiptIdentity,
            candidateURL: candidateURL,
            backupURL: backupURL
        )
    }

    nonisolated private static func receiptOwnedArtifactIsPresent(
        at url: URL,
        expectedIdentity: FileIdentity,
        expectedFormat: FileFormat,
        label: String,
        trustedRoots: TrustedPathScope
    ) throws -> Bool {
        guard try pathEntryMetadata(at: url, trustedRoots: trustedRoots) != nil else {
            return false
        }
        let state = try inspectPathState(at: url, trustedRoots: trustedRoots)
        guard state.identity == expectedIdentity,
              state.format == expectedFormat,
              expectedIdentity.linkCount == 1 else {
            throw DatabaseError.migrationFailed(
                "The receipt-owned \(label) no longer has its recorded identity, format, and single-link topology."
            )
        }
        return true
    }

    nonisolated private static func requireCanonicalInPlaceMigrationState(
        at databaseURL: URL,
        expectedIdentity: FileIdentity,
        expectedFormat: FileFormat,
        trustedRoots: TrustedPathScope
    ) throws {
        let state = try inspectPathState(at: databaseURL, trustedRoots: trustedRoots)
        guard state.identity == expectedIdentity,
              state.format == expectedFormat,
              expectedIdentity.linkCount == 1 else {
            throw DatabaseError.migrationFailed(
                "The canonical archive does not match either receipt-authorized migration state."
            )
        }
    }

    nonisolated private static func requireOnlyReceiptRemains(
        _ loaded: LoadedInPlaceMigrationReceipt,
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        let remaining = try migrationArtifactURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard remaining.map({ $0.standardizedFileURL.path })
            == [loaded.receiptURL.standardizedFileURL.path] else {
            throw DatabaseError.migrationFailed(
                "Migration cleanup found an unowned or changing artifact and retained the ownership receipt."
            )
        }
        try requirePathIdentity(
            at: loaded.receiptURL,
            expected: loaded.receiptIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
    }

    nonisolated private static func removePreSwapInPlaceMigrationArtifacts(
        _ initial: LoadedInPlaceMigrationReceipt,
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        let loaded = try loadSoleInPlaceMigrationReceipt(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard loaded.receipt == initial.receipt,
              loaded.receiptIdentity == initial.receiptIdentity else {
            throw DatabaseError.migrationFailed(
                "The in-place migration receipt changed before pre-swap recovery."
            )
        }
        try requireCanonicalInPlaceMigrationState(
            at: databaseURL,
            expectedIdentity: loaded.receipt.originalIdentity,
            expectedFormat: .plaintextSQLite,
            trustedRoots: trustedRoots
        )
        let candidatePresent = try receiptOwnedArtifactIsPresent(
            at: loaded.candidateURL,
            expectedIdentity: loaded.receipt.candidateIdentity,
            expectedFormat: .encryptedOrUnknown,
            label: "encrypted candidate",
            trustedRoots: trustedRoots
        )
        let backupPresent = try receiptOwnedArtifactIsPresent(
            at: loaded.backupURL,
            expectedIdentity: loaded.receipt.backupIdentity,
            expectedFormat: .plaintextSQLite,
            label: "plaintext backup",
            trustedRoots: trustedRoots
        )
        if candidatePresent {
            try unlinkTrustedRegularFile(
                at: loaded.candidateURL,
                expectedIdentity: loaded.receipt.candidateIdentity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
        }
        if backupPresent {
            try unlinkTrustedRegularFile(
                at: loaded.backupURL,
                expectedIdentity: loaded.receipt.backupIdentity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
        }
        try requireOnlyReceiptRemains(
            loaded,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try unlinkTrustedRegularFile(
            at: loaded.receiptURL,
            expectedIdentity: loaded.receiptIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try synchronizeDirectory(
            at: databaseURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
    }

    nonisolated private static func removeInstalledInPlaceMigrationArtifacts(
        _ initial: LoadedInPlaceMigrationReceipt,
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        let loaded = try loadSoleInPlaceMigrationReceipt(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard loaded.receipt == initial.receipt,
              loaded.receiptIdentity == initial.receiptIdentity else {
            throw DatabaseError.migrationFailed(
                "The in-place migration receipt changed before installed-state cleanup."
            )
        }
        try requireCanonicalInPlaceMigrationState(
            at: databaseURL,
            expectedIdentity: loaded.receipt.candidateIdentity,
            expectedFormat: .encryptedOrUnknown,
            trustedRoots: trustedRoots
        )
        let displacedOriginalPresent = try receiptOwnedArtifactIsPresent(
            at: loaded.candidateURL,
            expectedIdentity: loaded.receipt.originalIdentity,
            expectedFormat: .plaintextSQLite,
            label: "displaced plaintext original",
            trustedRoots: trustedRoots
        )
        let backupPresent = try receiptOwnedArtifactIsPresent(
            at: loaded.backupURL,
            expectedIdentity: loaded.receipt.backupIdentity,
            expectedFormat: .plaintextSQLite,
            label: "plaintext backup",
            trustedRoots: trustedRoots
        )
        if displacedOriginalPresent {
            try unlinkTrustedRegularFile(
                at: loaded.candidateURL,
                expectedIdentity: loaded.receipt.originalIdentity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
        }
        if backupPresent {
            try unlinkTrustedRegularFile(
                at: loaded.backupURL,
                expectedIdentity: loaded.receipt.backupIdentity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
        }
        try requireOnlyReceiptRemains(
            loaded,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try unlinkTrustedRegularFile(
            at: loaded.receiptURL,
            expectedIdentity: loaded.receiptIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try synchronizeDirectory(
            at: databaseURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
    }

    nonisolated private static func reconcilePendingInPlaceMigration(
        for databaseURL: URL,
        key: Data,
        trustedRoots: TrustedPathScope
    ) throws {
        let artifacts = try migrationArtifactURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        guard !artifacts.isEmpty else { return }
        let loaded = try loadSoleInPlaceMigrationReceipt(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let canonical = try inspectPathState(at: databaseURL, trustedRoots: trustedRoots)
        if canonical.identity == loaded.receipt.originalIdentity,
           canonical.format == .plaintextSQLite {
            if try receiptOwnedArtifactIsPresent(
                at: loaded.candidateURL,
                expectedIdentity: loaded.receipt.candidateIdentity,
                expectedFormat: .encryptedOrUnknown,
                label: "encrypted candidate",
                trustedRoots: trustedRoots
            ) {
                try verifyEncryptedDatabase(
                    at: loaded.candidateURL,
                    key: key,
                    trustedRoots: trustedRoots
                )
                try requirePathIdentity(
                    at: loaded.candidateURL,
                    expected: loaded.receipt.candidateIdentity,
                    requireSingleLink: true,
                    trustedRoots: trustedRoots
                )
            }
            try removePreSwapInPlaceMigrationArtifacts(
                loaded,
                for: databaseURL,
                trustedRoots: trustedRoots
            )
            return
        }
        if canonical.identity == loaded.receipt.candidateIdentity,
           canonical.format == .encryptedOrUnknown {
            try verifyEncryptedDatabase(
                at: databaseURL,
                key: key,
                trustedRoots: trustedRoots
            )
            try requirePathIdentity(
                at: databaseURL,
                expected: loaded.receipt.candidateIdentity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
            try removeInstalledInPlaceMigrationArtifacts(
                loaded,
                for: databaseURL,
                trustedRoots: trustedRoots
            )
            return
        }
        throw DatabaseError.migrationFailed(
            "Pending in-place migration state is neither the receipt-authorized pre-swap nor post-swap state; all files were preserved."
        )
    }

    nonisolated private static func migrationProcessLockURL(for databaseURL: URL) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            // Preserve the established on-disk name so upgraded builds serialize with any
            // already-running build that only used this inode for cross-directory migration.
            ".\(databaseURL.lastPathComponent).cross-directory-migration.lock"
        )
    }

    nonisolated private static func archiveLifecycleLockURL(for databaseURL: URL) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            ".\(databaseURL.lastPathComponent).archive-lifecycle.lock"
        )
    }

    nonisolated private static func acquireMigrationProcessLock(
        for databaseURL: URL,
        nonBlocking: Bool = false,
        trustedRoots: TrustedPathScope
    ) throws -> Int32 {
        let lockURL = migrationProcessLockURL(for: databaseURL)
        guard let parent = try openTrustedPathParent(of: lockURL, trustedRoots: trustedRoots) else {
            throw DatabaseError.migrationFailed("The archive migration-lock parent does not exist.")
        }
        defer { Darwin.close(parent.descriptor) }
        let descriptor = parent.leafName.withCString { name -> Int32 in
            Darwin.openat(
                parent.descriptor,
                name,
                O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC,
                S_IRUSR | S_IWUSR
            )
        }
        guard descriptor >= 0 else {
            throw DatabaseError.migrationFailed(
                "Could not open the archive migration lock: \(String(cString: strerror(errno)))"
            )
        }

        var metadata = stat()
        guard Darwin.fstat(descriptor, &metadata) == 0 else {
            let detail = String(cString: strerror(errno))
            Darwin.close(descriptor)
            throw DatabaseError.migrationFailed(
                "Could not inspect the archive migration lock: \(detail)"
            )
        }
        guard metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              metadata.st_nlink == 1 else {
            Darwin.close(descriptor)
            throw DatabaseError.migrationFailed(
                "The archive migration lock is not a regular file."
            )
        }
        guard Darwin.fchmod(descriptor, S_IRUSR | S_IWUSR) == 0 else {
            let detail = String(cString: strerror(errno))
            Darwin.close(descriptor)
            throw DatabaseError.migrationFailed(
                "Could not secure the archive migration lock: \(detail)"
            )
        }
        let lockResult = nonBlocking
            ? ChronicleFileLockExclusiveNonBlocking(descriptor)
            : ChronicleFileLockExclusive(descriptor)
        guard lockResult == 0 else {
            let lockError = errno
            Darwin.close(descriptor)
            if nonBlocking, lockError == EWOULDBLOCK || lockError == EAGAIN {
                throw DatabaseError.archiveInUse
            }
            throw DatabaseError.migrationFailed(
                "Could not acquire the archive migration lock: \(String(cString: strerror(lockError)))"
            )
        }
        do {
            try validateLockDescriptor(
                descriptor,
                at: lockURL,
                trustedRoots: trustedRoots,
                label: "archive migration"
            )
        } catch {
            _ = ChronicleFileUnlock(descriptor)
            Darwin.close(descriptor)
            throw error
        }
        return descriptor
    }

    /// Cross-directory migration participates in both established per-archive lock domains.
    /// Sorting by the stable lock pathname gives every new multi-lock caller the same acquisition
    /// order, while retaining the existing leaf name keeps serialization with older single-lock
    /// in-place and cross-directory builds. Duplicate paths are acquired exactly once.
    nonisolated private static func acquireMigrationProcessLocks(
        for databaseURLs: [URL],
        trustedRoots: TrustedPathScope
    ) throws -> [HeldMigrationProcessLock] {
        var seenLockPaths = Set<String>()
        let targets = databaseURLs
            .map(\.standardizedFileURL)
            .filter {
                seenLockPaths.insert(
                    migrationProcessLockURL(for: $0).standardizedFileURL.path
                ).inserted
            }
            .sorted {
                migrationProcessLockURL(for: $0).standardizedFileURL.path
                    < migrationProcessLockURL(for: $1).standardizedFileURL.path
            }
        var held: [HeldMigrationProcessLock] = []
        do {
            for databaseURL in targets {
                held.append(
                    HeldMigrationProcessLock(
                        databaseURL: databaseURL,
                        descriptor: try acquireMigrationProcessLock(
                            for: databaseURL,
                            trustedRoots: trustedRoots
                        )
                    )
                )
            }
            return held
        } catch {
            releaseMigrationProcessLocks(held)
            throw error
        }
    }

    nonisolated private static func releaseMigrationProcessLocks(
        _ locks: [HeldMigrationProcessLock]
    ) {
        for lock in locks.reversed() {
            _ = ChronicleFileUnlock(lock.descriptor)
            Darwin.close(lock.descriptor)
        }
    }

    nonisolated private static func validateMigrationProcessLocks(
        _ locks: [HeldMigrationProcessLock],
        trustedRoots: TrustedPathScope
    ) throws {
        for lock in locks {
            try validateMigrationProcessLock(
                lock.descriptor,
                for: lock.databaseURL,
                trustedRoots: trustedRoots
            )
        }
    }

    nonisolated private static func validateMigrationProcessLock(
        _ descriptor: Int32,
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        try validateLockDescriptor(
            descriptor,
            at: migrationProcessLockURL(for: databaseURL),
            trustedRoots: trustedRoots,
            label: "archive migration"
        )
    }

    nonisolated private static func validateLockDescriptor(
        _ descriptor: Int32,
        at lockURL: URL,
        trustedRoots: TrustedPathScope,
        label: String
    ) throws {
        var opened = stat()
        guard Darwin.fstat(descriptor, &opened) == 0,
              opened.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              opened.st_nlink == 1 else {
            throw DatabaseError.openFailed("The \(label) lock descriptor is no longer a unique regular file.")
        }
        guard let parent = try openTrustedPathParent(of: lockURL, trustedRoots: trustedRoots),
              let named = try trustedEntryMetadata(
                parentDescriptor: parent.descriptor,
                leafName: parent.leafName
              ) else {
            throw DatabaseError.openFailed("The \(label) lock leaf disappeared after acquisition.")
        }
        defer { Darwin.close(parent.descriptor) }
        guard named.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              named.st_nlink == 1,
              named.st_dev == opened.st_dev,
              named.st_ino == opened.st_ino else {
            throw DatabaseError.archiveInUse
        }
    }

    nonisolated private static func regularFileIdentity(
        at url: URL,
        requireSingleLink: Bool = false,
        trustedRoots: TrustedPathScope
    ) throws -> FileIdentity {
        guard let metadata = try pathEntryMetadata(at: url, trustedRoots: trustedRoots) else {
            throw DatabaseError.migrationFailed("The migration source disappeared before it could be locked.")
        }
        guard metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            throw DatabaseError.migrationFailed("The migration source is not a regular file.")
        }
        let identity = FileIdentity(
            device: UInt64(metadata.st_dev),
            inode: UInt64(metadata.st_ino),
            linkCount: UInt64(metadata.st_nlink)
        )
        if requireSingleLink, identity.linkCount != 1 {
            throw DatabaseError.migrationFailed(
                "Refusing to operate on a hard-linked plaintext database or recovery copy."
            )
        }
        return identity
    }

    nonisolated private static func identity(from metadata: stat) -> FileIdentity {
        FileIdentity(
            device: UInt64(metadata.st_dev),
            inode: UInt64(metadata.st_ino),
            linkCount: UInt64(metadata.st_nlink)
        )
    }

    nonisolated static func requirePathState(
        _ expected: InspectedPathState,
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        let current = try inspectPathState(at: url, trustedRoots: trustedRoots)
        guard current == expected else {
            throw DatabaseError.openFailed(
                "The database path changed after its format and identity were inspected."
            )
        }
    }

    /// Files shorter than SQLite's minimum 512-byte page cannot be an open SQLite archive.
    /// Wipe may remove such malformed placeholders under the lifecycle lock without consulting a
    /// broken key provider; every plausibly open encrypted database still requires SQLCipher's
    /// own exclusive locking protocol.
    nonisolated static func requiresEncryptedSQLiteLock(
        _ state: InspectedPathState,
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws -> Bool {
        guard state.format == .encryptedOrUnknown,
              let expectedIdentity = state.identity,
              let metadata = try pathEntryMetadata(at: url, trustedRoots: trustedRoots) else {
            return false
        }
        guard metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              identity(from: metadata) == expectedIdentity else {
            throw DatabaseError.migrationFailed(
                "The encrypted wipe target changed while its lock requirements were inspected."
            )
        }
        return metadata.st_size >= 512
    }

    nonisolated private static func requirePathIdentity(
        at url: URL,
        expected: FileIdentity,
        requireSingleLink: Bool = false,
        trustedRoots: TrustedPathScope
    ) throws {
        let current = try regularFileIdentity(
            at: url,
            requireSingleLink: requireSingleLink,
            trustedRoots: trustedRoots
        )
        guard current.device == expected.device,
              current.inode == expected.inode,
              (!requireSingleLink || current.linkCount == 1) else {
            throw DatabaseError.migrationFailed(
                "A verified database path was rebound to a different file."
            )
        }
    }

    nonisolated private static func openRetainedRegularFile(
        at url: URL,
        requireSingleLink: Bool = false,
        trustedRoots: TrustedPathScope
    ) throws -> (descriptor: Int32, identity: FileIdentity) {
        guard let parent = try openTrustedPathParent(of: url, trustedRoots: trustedRoots) else {
            throw DatabaseError.migrationFailed("The verified database-file parent is missing.")
        }
        defer { Darwin.close(parent.descriptor) }
        let descriptor = parent.leafName.withCString { name in
            Darwin.openat(parent.descriptor, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard descriptor >= 0 else {
            throw trustedPathError("retain a verified database file")
        }
        var metadata = stat()
        guard Darwin.fstat(descriptor, &metadata) == 0,
              metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            let errorCode = errno
            Darwin.close(descriptor)
            throw trustedPathError("inspect a retained database file", code: errorCode)
        }
        let retainedIdentity = identity(from: metadata)
        guard !requireSingleLink || retainedIdentity.linkCount == 1 else {
            Darwin.close(descriptor)
            throw DatabaseError.migrationFailed(
                "Refusing to retain a hard-linked plaintext database or recovery copy."
            )
        }
        try requirePathIdentity(
            at: url,
            expected: retainedIdentity,
            requireSingleLink: requireSingleLink,
            trustedRoots: trustedRoots
        )
        return (descriptor, retainedIdentity)
    }

    nonisolated private static func requireLockedPlaintextSourceIdentity(
        on connection: OpaquePointer,
        at sourceURL: URL,
        expected: FileIdentity? = nil,
        trustedRoots: TrustedPathScope
    ) throws -> FileIdentity {
        try requireDatabaseHandleHasNotMoved(connection)
        let identity = try regularFileIdentity(
            at: sourceURL,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        // Close the lstat/file-control race in the fail-closed direction. If the path changed
        // while its metadata was read, HAS_MOVED observes that the open SQLite handle no longer
        // names the current path. If an attacker swaps the original inode back, the final
        // quarantine identity check still prevents deletion of the transient replacement.
        try requireDatabaseHandleHasNotMoved(connection)
        if let expected,
           (identity.device != expected.device || identity.inode != expected.inode) {
            throw DatabaseError.migrationFailed(
                "The legacy archive path changed while its locked source was being migrated."
            )
        }
        return identity
    }

    nonisolated private static func requireDatabaseHandleHasNotMoved(_ connection: OpaquePointer) throws {
        var hasMoved: Int32 = 0
        let result = sqlite3_file_control(
            connection,
            "main",
            SQLITE_FCNTL_HAS_MOVED,
            &hasMoved
        )
        guard result == SQLITE_OK else {
            throw DatabaseError.migrationFailed(
                "Could not verify that the locked legacy archive still owns its path: \(sqliteMessage(connection))"
            )
        }
        guard hasMoved == 0 else {
            throw DatabaseError.migrationFailed(
                "The legacy archive path was replaced while its original file was locked."
            )
        }
    }

    nonisolated private static func validateReceiptSourceIdentity(
        _ receipt: CrossDirectoryMigrationReceipt,
        expected: FileIdentity
    ) throws {
        guard receipt.sourceDevice == expected.device,
              receipt.sourceInode == expected.inode else {
            throw DatabaseError.migrationFailed(
                "The locked legacy archive does not match the pending migration receipt."
            )
        }
    }

    nonisolated private static func loadCrossDirectoryMigrationReceipt(
        at url: URL,
        afterOpenBeforeRead: (() throws -> Void)? = nil,
        afterReadBeforeValidation: (() throws -> Void)? = nil,
        trustedRoots: TrustedPathScope
    ) throws -> LoadedCrossDirectoryMigrationReceipt? {
        guard let parent = try openTrustedPathParent(of: url, trustedRoots: trustedRoots) else {
            return nil
        }
        defer { Darwin.close(parent.descriptor) }
        let descriptor = parent.leafName.withCString { name in
            Darwin.openat(parent.descriptor, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard descriptor >= 0 else {
            let openError = errno
            if openError == ENOENT { return nil }
            throw trustedPathError(
                "open the cross-directory migration receipt",
                code: openError
            )
        }
        var shouldCloseDescriptor = true
        defer {
            if shouldCloseDescriptor { Darwin.close(descriptor) }
        }

        let receiptIdentity: FileIdentity
        let receiptSize: Int
        do {
            let metadata = try crossDirectoryReceiptDescriptorMetadata(
                descriptor,
                expectedParentDevice: parent.device
            )
            receiptIdentity = identity(from: metadata)
            guard receiptIdentity.linkCount == 1,
                  metadata.st_size >= 0,
                  metadata.st_size <= 1_048_576 else {
                throw DatabaseError.migrationFailed(
                    "The cross-directory migration receipt is not a unique, bounded regular file."
                )
            }
            receiptSize = Int(metadata.st_size)
        }

        try afterOpenBeforeRead?()
        let receiptData = try readExactRegularFile(
            descriptor: descriptor,
            expectedSize: receiptSize,
            maximumSize: 1_048_576
        )
        try afterReadBeforeValidation?()

        let completedMetadata = try crossDirectoryReceiptDescriptorMetadata(
            descriptor,
            expectedParentDevice: parent.device
        )
        guard identity(from: completedMetadata) == receiptIdentity,
              completedMetadata.st_nlink == 1,
              completedMetadata.st_size == off_t(receiptSize),
              let namedMetadata = try trustedEntryMetadata(
                  parentDescriptor: parent.descriptor,
                  leafName: parent.leafName
              ),
              namedMetadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              identity(from: namedMetadata) == receiptIdentity else {
            throw DatabaseError.migrationFailed(
                "The cross-directory migration receipt changed while its retained descriptor was being read."
            )
        }
        let receipt: CrossDirectoryMigrationReceipt
        do {
            receipt = try JSONDecoder().decode(
                CrossDirectoryMigrationReceipt.self,
                from: receiptData
            )
        } catch {
            throw DatabaseError.migrationFailed(
                "The cross-directory migration receipt is unreadable or malformed."
            )
        }
        shouldCloseDescriptor = false
        return LoadedCrossDirectoryMigrationReceipt(
            receipt: receipt,
            receiptURL: url,
            receiptIdentity: receiptIdentity,
            receiptData: receiptData,
            descriptor: descriptor
        )
    }

    nonisolated private static func crossDirectoryReceiptDescriptorMetadata(
        _ descriptor: Int32,
        expectedParentDevice: dev_t
    ) throws -> stat {
        var metadata = stat()
        guard Darwin.fstat(descriptor, &metadata) == 0,
              metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              metadata.st_dev == expectedParentDevice else {
            throw DatabaseError.migrationFailed(
                "The retained cross-directory migration receipt is not a regular file in its trusted directory."
            )
        }
        return metadata
    }

    nonisolated private static func readExactRegularFile(
        descriptor: Int32,
        expectedSize: Int,
        maximumSize: Int
    ) throws -> Data {
        guard expectedSize >= 0, expectedSize <= maximumSize else {
            throw DatabaseError.migrationFailed(
                "The trusted database metadata file has an unsafe size."
            )
        }
        var data = Data()
        data.reserveCapacity(expectedSize)
        var buffer = [UInt8](repeating: 0, count: 64 * 1_024)
        var offset = 0
        while offset < expectedSize {
            let requested = min(buffer.count, expectedSize - offset)
            let count = buffer.withUnsafeMutableBytes { bytes in
                Darwin.pread(
                    descriptor,
                    bytes.baseAddress,
                    requested,
                    off_t(offset)
                )
            }
            if count < 0 {
                if errno == EINTR { continue }
                throw trustedPathError("read a retained database metadata file")
            }
            guard count > 0 else {
                throw DatabaseError.migrationFailed(
                    "The trusted database metadata file became shorter while being read."
                )
            }
            data.append(contentsOf: buffer.prefix(count))
            offset += count
        }

        var extraByte: UInt8 = 0
        let extraCount = withUnsafeMutableBytes(of: &extraByte) { bytes in
            Darwin.pread(
                descriptor,
                bytes.baseAddress,
                bytes.count,
                off_t(expectedSize)
            )
        }
        guard extraCount == 0 else {
            if extraCount < 0 {
                throw trustedPathError("verify a retained database metadata-file length")
            }
            throw DatabaseError.migrationFailed(
                "The trusted database metadata file grew while being read."
            )
        }
        return data
    }

    nonisolated private static func writeCrossDirectoryMigrationReceipt(
        _ receipt: CrossDirectoryMigrationReceipt,
        to url: URL,
        trustedRoots: TrustedPathScope
    ) throws -> LoadedCrossDirectoryMigrationReceipt {
        guard try pathEntryMetadata(at: url, trustedRoots: trustedRoots) == nil else {
            throw DatabaseError.migrationFailed("A cross-directory migration receipt already exists.")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            let data = try encoder.encode(receipt)
            try writeTrustedFileExclusively(data, to: url, trustedRoots: trustedRoots)
            try setOwnerOnlyPermissions(at: url, trustedRoots: trustedRoots)
            try synchronizeFile(at: url, trustedRoots: trustedRoots)
            try synchronizeDirectory(
                at: url.deletingLastPathComponent(),
                trustedRoots: trustedRoots
            )
            guard let loaded = try loadCrossDirectoryMigrationReceipt(
                at: url,
                trustedRoots: trustedRoots
            ), loaded.receipt == receipt else {
                throw DatabaseError.migrationFailed(
                    "The durable cross-directory migration receipt changed after installation."
                )
            }
            return loaded
        } catch let error as DatabaseError {
            throw error
        } catch {
            throw DatabaseError.migrationFailed(
                "Could not persist the cross-directory migration receipt: \(error.localizedDescription)"
            )
        }
    }

    nonisolated private static func validateLoadedCrossDirectoryMigrationReceipt(
        _ loaded: LoadedCrossDirectoryMigrationReceipt,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let parent = try openTrustedPathParent(
            of: loaded.receiptURL,
            trustedRoots: trustedRoots
        ) else {
            throw DatabaseError.migrationFailed(
                "The cross-directory migration receipt parent disappeared."
            )
        }
        defer { Darwin.close(parent.descriptor) }
        let before = try crossDirectoryReceiptDescriptorMetadata(
            loaded.descriptor,
            expectedParentDevice: parent.device
        )
        guard identity(from: before) == loaded.receiptIdentity,
              before.st_nlink == 1,
              before.st_size == off_t(loaded.receiptData.count),
              try readExactRegularFile(
                  descriptor: loaded.descriptor,
                  expectedSize: loaded.receiptData.count,
                  maximumSize: 1_048_576
              ) == loaded.receiptData else {
            throw DatabaseError.migrationFailed(
                "The retained cross-directory migration receipt bytes changed."
            )
        }
        let after = try crossDirectoryReceiptDescriptorMetadata(
            loaded.descriptor,
            expectedParentDevice: parent.device
        )
        guard identity(from: after) == loaded.receiptIdentity,
              after.st_nlink == 1,
              after.st_size == off_t(loaded.receiptData.count),
              let named = try trustedEntryMetadata(
                  parentDescriptor: parent.descriptor,
                  leafName: parent.leafName
              ),
              named.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              identity(from: named) == loaded.receiptIdentity else {
            throw DatabaseError.migrationFailed(
                "The retained cross-directory migration receipt lost its canonical binding."
            )
        }
    }

    nonisolated private static func removeCrossDirectoryMigrationReceipt(
        _ loaded: LoadedCrossDirectoryMigrationReceipt,
        sourceURL: URL,
        validateProcessLocks: () throws -> Void,
        beforeQuarantine: (() throws -> Void)?,
        afterQuarantineBeforeFinalScan: (() throws -> Void)?,
        trustedRoots: TrustedPathScope
    ) throws {
        try validateLoadedCrossDirectoryMigrationReceipt(
            loaded,
            trustedRoots: trustedRoots
        )
        try validateProcessLocks()
        try beforeQuarantine?()

        let quarantineURL = crossDirectoryReceiptRemovalQuarantineURL(
            for: sourceURL,
            nonce: UUID().uuidString
        )
        do {
            // Never unlink the canonical receipt name. Moving whichever inode currently owns that
            // name to an unpredictable, no-replace quarantine closes the canonical check/unlink
            // ABA: a replacement is moved but fails the identity/raw-byte checks below and is
            // restored without overwriting any path.
            try renameExclusively(
                from: loaded.receiptURL,
                to: quarantineURL,
                trustedRoots: trustedRoots
            )
            try synchronizeDirectory(
                at: loaded.receiptURL.deletingLastPathComponent(),
                trustedRoots: trustedRoots
            )
        } catch {
            throw DatabaseError.migrationFailed(
                "Could not quarantine the canonical cross-directory receipt at \(quarantineURL.path); no receipt path was unlinked: \(error.localizedDescription)"
            )
        }

        var quarantineWasRemoved = false
        do {
            try validateProcessLocks()
            guard let quarantined = try loadCrossDirectoryMigrationReceipt(
                at: quarantineURL,
                trustedRoots: trustedRoots
            ), quarantined.receiptIdentity == loaded.receiptIdentity,
               quarantined.receiptData == loaded.receiptData,
               quarantined.receipt == loaded.receipt else {
                throw DatabaseError.migrationFailed(
                    "The quarantined cross-directory receipt did not match the retained receipt inode and canonical bytes."
                )
            }

            try afterQuarantineBeforeFinalScan?()
            try validateProcessLocks()
            try validateLoadedCrossDirectoryMigrationReceipt(
                quarantined,
                trustedRoots: trustedRoots
            )
            guard try pathEntryMetadata(
                at: loaded.receiptURL,
                trustedRoots: trustedRoots
            ) == nil else {
                throw DatabaseError.migrationFailed(
                    "A new file appeared at the canonical cross-directory receipt path after quarantine."
                )
            }

            // This scan occurs after canonical receipt quarantine. It closes the previous final
            // scan/delete window even for an uncoordinated writer that ignores Chronicle's source
            // migration lock; the known quarantine leaf is the only excluded artifact.
            try removeVerifiedLegacyDatabaseRemnants(
                for: sourceURL,
                excludingMigrationArtifact: quarantineURL,
                trustedRoots: trustedRoots
            )
            try validateProcessLocks()
            try validateLoadedCrossDirectoryMigrationReceipt(
                quarantined,
                trustedRoots: trustedRoots
            )
            guard try pathEntryMetadata(
                at: loaded.receiptURL,
                trustedRoots: trustedRoots
            ) == nil else {
                throw DatabaseError.migrationFailed(
                    "The canonical cross-directory receipt path was rebuilt before quarantine deletion."
                )
            }

            // macOS exposes no unlink-by-FD primitive. Chronicle therefore unlinks only this
            // freshly generated quarantine name while both stable migration locks are held, then
            // proves through the retained FD that the verified inode lost its final link. A
            // hostile same-UID process that guesses the UUID and races these adjacent operations
            // remains a platform-level pathname risk; cooperative Chronicle writers cannot enter.
            try unlinkTrustedRegularFile(
                at: quarantineURL,
                expectedIdentity: quarantined.receiptIdentity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
            var removedMetadata = stat()
            guard Darwin.fstat(quarantined.descriptor, &removedMetadata) == 0,
                  identity(from: removedMetadata).device == quarantined.receiptIdentity.device,
                  identity(from: removedMetadata).inode == quarantined.receiptIdentity.inode,
                  removedMetadata.st_nlink == 0 else {
                throw DatabaseError.migrationFailed(
                    "The verified receipt quarantine at \(quarantineURL.path) did not lose its final link."
                )
            }
            quarantineWasRemoved = true
            try synchronizeDirectory(
                at: loaded.receiptURL.deletingLastPathComponent(),
                trustedRoots: trustedRoots
            )
        } catch {
            let recoveryDetail: String
            if quarantineWasRemoved {
                recoveryDetail = "The verified quarantine had already been removed."
            } else {
                recoveryDetail = restoreQuarantinedCrossDirectoryReceiptIfPossible(
                    from: quarantineURL,
                    to: loaded.receiptURL,
                    trustedRoots: trustedRoots
                )
            }
            throw DatabaseError.migrationFailed(
                "Cross-directory receipt deletion failed at quarantine \(quarantineURL.path). \(recoveryDetail) Error: \(error.localizedDescription)"
            )
        }
    }

    nonisolated private static func validateCrossDirectoryMigrationReceipt(
        _ receipt: CrossDirectoryMigrationReceipt,
        sourceURL: URL,
        destinationURL: URL,
        requireSourceIdentity: Bool,
        trustedRoots: TrustedPathScope
    ) throws {
        guard receipt.version == crossDirectoryMigrationReceiptVersion,
              UUID(uuidString: receipt.migrationID) != nil,
              receipt.sourcePath == sourceURL.standardizedFileURL.path,
              receipt.destinationPath == destinationURL.standardizedFileURL.path
        else {
            throw DatabaseError.migrationFailed(
                "The cross-directory migration receipt does not match these archive paths."
            )
        }
        if requireSourceIdentity {
            let identity = try regularFileIdentity(
                at: sourceURL,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
            guard receipt.sourceDevice == identity.device,
                  receipt.sourceInode == identity.inode else {
                throw DatabaseError.migrationFailed(
                    "The legacy archive was replaced after cross-directory migration began."
                )
            }
        }
    }

    nonisolated private static func writeCrossDirectoryMigrationMarker(
        _ receipt: CrossDirectoryMigrationReceipt,
        to url: URL,
        key: Data,
        trustedRoots: TrustedPathScope
    ) throws {
        let opened = try openEncryptedDatabase(
            at: url,
            key: key,
            createIfMissing: false,
            reconcilePendingInPlaceMigrationArtifacts: false,
            trustedRoots: trustedRoots
        )
        defer { sqlite3_close(opened.handle) }
        let table = crossDirectoryMigrationMarkerTable
        try execute(
            on: opened.handle,
            sql: """
            CREATE TABLE IF NOT EXISTS \(table) (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                version INTEGER NOT NULL,
                migration_id TEXT NOT NULL,
                source_path TEXT NOT NULL,
                destination_path TEXT NOT NULL,
                source_device TEXT NOT NULL,
                source_inode TEXT NOT NULL
            );
            """
        )
        var statement: OpaquePointer?
        let sql = """
        INSERT OR REPLACE INTO \(table) (
            id, version, migration_id, source_path, destination_path, source_device, source_inode
        ) VALUES (1, ?, ?, ?, ?, ?, ?);
        """
        guard sqlite3_prepare_v2(opened.handle, sql, -1, &statement, nil) == SQLITE_OK else {
            throw DatabaseError.migrationFailed(
                "Could not prepare the cross-directory migration marker: \(sqliteMessage(opened.handle))"
            )
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_int(statement, 1, Int32(receipt.version)) == SQLITE_OK else {
            throw DatabaseError.migrationFailed("Could not bind the migration marker version.")
        }
        try bindTransientText(receipt.migrationID, to: statement, index: 2, connection: opened.handle)
        try bindTransientText(receipt.sourcePath, to: statement, index: 3, connection: opened.handle)
        try bindTransientText(receipt.destinationPath, to: statement, index: 4, connection: opened.handle)
        try bindTransientText(String(receipt.sourceDevice), to: statement, index: 5, connection: opened.handle)
        try bindTransientText(String(receipt.sourceInode), to: statement, index: 6, connection: opened.handle)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.migrationFailed(
                "Could not persist the cross-directory migration marker: \(sqliteMessage(opened.handle))"
            )
        }
    }

    nonisolated private static func verifyCrossDirectoryMigrationMarker(
        at url: URL,
        key: Data,
        receipt: CrossDirectoryMigrationReceipt,
        trustedRoots: TrustedPathScope
    ) throws {
        let opened = try openEncryptedDatabase(
            at: url,
            key: key,
            createIfMissing: false,
            reconcilePendingInPlaceMigrationArtifacts: false,
            trustedRoots: trustedRoots
        )
        defer { sqlite3_close(opened.handle) }
        let sql = """
        SELECT version, migration_id, source_path, destination_path, source_device, source_inode
        FROM \(crossDirectoryMigrationMarkerTable)
        WHERE id = 1;
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(opened.handle, sql, -1, &statement, nil) == SQLITE_OK else {
            throw DatabaseError.migrationFailed(
                "The encrypted destination has no matching cross-directory migration marker."
            )
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw DatabaseError.migrationFailed(
                "The encrypted destination has no matching cross-directory migration marker."
            )
        }
        let text: (Int32) -> String = { column in
            sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
        }
        guard sqlite3_column_int(statement, 0) == Int32(receipt.version),
              text(1) == receipt.migrationID,
              text(2) == receipt.sourcePath,
              text(3) == receipt.destinationPath,
              text(4) == String(receipt.sourceDevice),
              text(5) == String(receipt.sourceInode) else {
            throw DatabaseError.migrationFailed(
                "The encrypted destination does not match its cross-directory migration receipt."
            )
        }
    }

    nonisolated private static func verifyCrossDirectoryMigrationDestination(
        at url: URL,
        key: Data,
        receipt: CrossDirectoryMigrationReceipt,
        trustedRoots: TrustedPathScope
    ) throws {
        try verifyEncryptedDatabase(at: url, key: key, trustedRoots: trustedRoots)
        try verifyCrossDirectoryMigrationMarker(
            at: url,
            key: key,
            receipt: receipt,
            trustedRoots: trustedRoots
        )
    }

    nonisolated static func synchronizeFile(
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let parent = try openTrustedPathParent(of: url, trustedRoots: trustedRoots) else {
            throw DatabaseError.migrationFailed("The migration-file parent does not exist.")
        }
        defer { Darwin.close(parent.descriptor) }
        let descriptor = parent.leafName.withCString { name -> Int32 in
            Darwin.openat(parent.descriptor, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard descriptor >= 0 else {
            throw DatabaseError.migrationFailed(
                "Could not open a migration file for synchronization: \(String(cString: strerror(errno)))"
            )
        }
        defer { Darwin.close(descriptor) }
        guard Darwin.fsync(descriptor) == 0 else {
            throw DatabaseError.migrationFailed(
                "Could not synchronize a migration file: \(String(cString: strerror(errno)))"
            )
        }
    }

    nonisolated static func synchronizeDirectory(
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let directory = try openTrustedDirectory(
            at: url,
            trustedRoots: trustedRoots,
            createIfMissing: false
        ) else {
            throw DatabaseError.migrationFailed(
                "Could not open a migration directory for synchronization because it does not exist."
            )
        }
        defer { Darwin.close(directory.descriptor) }
        guard Darwin.fsync(directory.descriptor) == 0 else {
            throw DatabaseError.migrationFailed(
                "Could not synchronize a migration directory: \(String(cString: strerror(errno)))"
            )
        }
    }

    nonisolated static func hasArchiveWipeIntent(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> Bool {
        try pathEntryMetadata(
            at: archiveWipeIntentURL(for: databaseURL),
            trustedRoots: trustedRoots
        ) != nil
    }

    /// Captures every configured archive namespace before wipe begins. A
    /// missing parent is an explicit state rather than an error: fresh
    /// unsandboxed installs normally have no legacy sandbox directory.
    nonisolated static func archiveWipeTargetBindings(
        for databaseURLs: [URL],
        trustedRoots: TrustedPathScope
    ) throws -> [ArchiveWipeTargetBinding] {
        try normalizedArchiveWipeURLs(databaseURLs).map { databaseURL in
            let parentURL = databaseURL.deletingLastPathComponent().standardizedFileURL
            guard let parent = try openTrustedDirectoryUncached(
                at: parentURL,
                trustedRoots: trustedRoots.trustedRoots,
                createIfMissing: false
            ) else {
                return ArchiveWipeTargetBinding(
                    databasePath: databaseURL.path,
                    parentPath: parentURL.path,
                    parentDevice: nil,
                    parentInode: nil
                )
            }
            let capturedDevice = parent.device
            let capturedInode = parent.inode
            // Pin the freshly named parent in this scope before any lifecycle lock or
            // artifact scan can use the retained-directory cache. If an older inode is
            // already cached for the same pathname, retainDirectory returns that inode
            // and this operation fails before installing destructive intent.
            let retained = try trustedRoots.retainDirectory(
                parent,
                for: parentURL.path
            )
            defer { Darwin.close(retained.descriptor) }
            guard retained.device == capturedDevice,
                  retained.inode == capturedInode else {
                throw DatabaseError.migrationFailed(
                    "A retained archive wipe target parent no longer matches its canonical path."
                )
            }
            return ArchiveWipeTargetBinding(
                databasePath: databaseURL.path,
                parentPath: parentURL.path,
                parentDevice: UInt64(capturedDevice),
                parentInode: UInt64(capturedInode)
            )
        }
    }

    /// Revalidates the complete namespace snapshot using fresh path walks. A
    /// persisted wipe may delete only inside directories that are still the
    /// exact inodes authorized before its first destructive step.
    nonisolated static func validateArchiveWipeTargetBindings(
        _ bindings: [ArchiveWipeTargetBinding],
        trustedRoots: TrustedPathScope
    ) throws {
        guard bindings == normalizedArchiveWipeTargetBindings(bindings) else {
            throw DatabaseError.migrationFailed(
                "The archive wipe target bindings are duplicated or out of canonical order."
            )
        }
        for binding in bindings {
            let databaseURL = URL(fileURLWithPath: binding.databasePath).standardizedFileURL
            let parentURL = databaseURL.deletingLastPathComponent().standardizedFileURL
            guard databaseURL.path == binding.databasePath,
                  parentURL.path == binding.parentPath,
                  (binding.parentDevice == nil) == (binding.parentInode == nil) else {
                throw DatabaseError.migrationFailed(
                    "An archive wipe target binding is malformed."
                )
            }
            if let parentDevice = binding.parentDevice,
               let parentInode = binding.parentInode {
                guard let retainedDevice = dev_t(exactly: parentDevice),
                      let retainedInode = ino_t(exactly: parentInode) else {
                    throw DatabaseError.migrationFailed(
                        "An archive wipe target directory identity is out of range."
                    )
                }
                guard let current = try openTrustedDirectoryUncached(
                    at: parentURL,
                    trustedRoots: trustedRoots.trustedRoots,
                    createIfMissing: false
                ) else {
                    throw DatabaseError.openFailed(
                        "The database parent directory disappeared after validation."
                    )
                }
                guard current.device == retainedDevice,
                      current.inode == retainedInode else {
                    Darwin.close(current.descriptor)
                    throw DatabaseError.openFailed(
                        "The database parent directory changed after validation."
                    )
                }
                // Pin the exact freshly named inode when a resumed process has no
                // cache yet. If a prior operation cached a different inode,
                // retainDirectory returns that descriptor and this fails before
                // any lock leaf can be created in either namespace.
                let cached = try trustedRoots.retainDirectory(
                    current,
                    for: parentURL.path
                )
                defer { Darwin.close(cached.descriptor) }
                guard cached.device == retainedDevice,
                      cached.inode == retainedInode else {
                    throw DatabaseError.migrationFailed(
                        "A retained archive wipe target parent no longer matches its authorized identity."
                    )
                }
                try validateTrustedDirectoryStillNamed(
                    at: parentURL,
                    retainedDevice: retainedDevice,
                    retainedInode: retainedInode,
                    trustedRoots: trustedRoots
                )
            } else {
                try requireTrustedDirectoryStillAbsent(
                    at: parentURL,
                    trustedRoots: trustedRoots
                )
            }
        }
    }

    /// Creates the exact non-secret receipt bytes installed in both the stable
    /// control plane and the archive directory. The caller installs the stable
    /// copy before allowing the first destructive operation.
    nonisolated static func makeArchiveWipeIntentPlan(
        for databaseURL: URL,
        databaseURLs: [URL],
        trustedRoots: TrustedPathScope
    ) throws -> ArchiveWipeIntentPlan {
        let bindings = try archiveWipeTargetBindings(
            for: databaseURLs,
            trustedRoots: trustedRoots
        )
        guard bindings.contains(where: {
            $0.databasePath == databaseURL.standardizedFileURL.path
        }) else {
            throw DatabaseError.migrationFailed(
                "The archive wipe target set does not include the canonical database."
            )
        }
        let receipt = ArchiveWipeIntentReceipt(
            version: archiveWipeIntentReceiptVersion,
            transactionID: UUID().uuidString,
            canonicalDatabasePath: databaseURL.standardizedFileURL.path,
            targets: bindings
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return ArchiveWipeIntentPlan(
            markerData: try encoder.encode(receipt),
            targetBindings: bindings
        )
    }

    /// Loads old authority from the filesystem-independent marker. This is a
    /// read-only namespace operation: it validates and pins the receipt-bound
    /// parents before any lifecycle-lock leaf is allowed to be created.
    nonisolated static func loadArchiveWipeResumePlan(
        markerData: Data,
        for databaseURL: URL,
        databaseURLs: [URL],
        trustedRoots: TrustedPathScope
    ) throws -> ArchiveWipeIntentPlan {
        let receipt = try decodeArchiveWipeIntentReceipt(markerData)
        let expectedPaths = normalizedArchiveWipeURLs(databaseURLs).map(\.path)
        guard receipt.canonicalDatabasePath == databaseURL.standardizedFileURL.path,
              receipt.targets.map(\.databasePath) == expectedPaths,
              receipt.targets == normalizedArchiveWipeTargetBindings(receipt.targets),
              receipt.targets.contains(where: {
                  $0.databasePath == receipt.canonicalDatabasePath
              }) else {
            throw DatabaseError.migrationFailed(
                "The stable archive wipe marker does not match this Chronicle archive."
            )
        }
        try validateArchiveWipeTargetBindings(
            receipt.targets,
            trustedRoots: trustedRoots
        )
        return ArchiveWipeIntentPlan(
            markerData: markerData,
            targetBindings: receipt.targets
        )
    }

    /// Persists the user's destructive intent before the first archive, local
    /// state, or Keychain mutation. A valid existing receipt means a prior
    /// attempt was interrupted and authorizes only the exact same target set.
    nonisolated static func ensureArchiveWipeIntent(
        for databaseURL: URL,
        plan: ArchiveWipeIntentPlan,
        trustedRoots: TrustedPathScope
    ) throws {
        let receiptURL = archiveWipeIntentURL(for: databaseURL)
        let receipt = try decodeArchiveWipeIntentReceipt(plan.markerData)
        let expectedBindings = normalizedArchiveWipeTargetBindings(plan.targetBindings)
        guard expectedBindings == plan.targetBindings,
              receipt.canonicalDatabasePath == databaseURL.standardizedFileURL.path,
              receipt.targets == expectedBindings,
              expectedBindings.contains(where: {
                  $0.databasePath == databaseURL.standardizedFileURL.path
              }) else {
            throw DatabaseError.migrationFailed(
                "The archive wipe target set does not include the canonical database."
            )
        }
        try validateArchiveWipeTargetBindings(
            expectedBindings,
            trustedRoots: trustedRoots
        )
        if try pathEntryMetadata(at: receiptURL, trustedRoots: trustedRoots) != nil {
            _ = try loadArchiveWipeIntent(
                for: databaseURL,
                expectedPlan: plan,
                trustedRoots: trustedRoots
            )
            return
        }
        guard let parent = try openTrustedPathParent(
            of: receiptURL,
            trustedRoots: trustedRoots
        ) else {
            throw DatabaseError.migrationFailed(
                "The archive wipe-intent parent directory does not exist."
            )
        }
        Darwin.close(parent.descriptor)
        do {
            try writeTrustedFileExclusively(
                plan.markerData,
                to: receiptURL,
                trustedRoots: trustedRoots
            )
            try setOwnerOnlyPermissions(at: receiptURL, trustedRoots: trustedRoots)
            try synchronizeFile(at: receiptURL, trustedRoots: trustedRoots)
            try synchronizeDirectory(
                at: receiptURL.deletingLastPathComponent(),
                trustedRoots: trustedRoots
            )
            let loaded = try loadArchiveWipeIntent(
                for: databaseURL,
                expectedPlan: plan,
                trustedRoots: trustedRoots
            )
            guard loaded.receipt == receipt,
                  loaded.data == plan.markerData else {
                throw DatabaseError.migrationFailed(
                    "The durable archive wipe intent changed after installation."
                )
            }
        } catch let error as DatabaseError {
            throw error
        } catch {
            throw DatabaseError.migrationFailed(
                "Could not persist archive wipe intent: \(error.localizedDescription)"
            )
        }
    }

    /// Performs the receipt half of wipe reconciliation without creating or changing anything.
    /// A marker-only crash is valid; an existing receipt must be the exact marker bytes before
    /// the process freezes local-state writers or releases its shared archive lease.
    nonisolated static func validateExistingArchiveWipeIntentIfPresent(
        for databaseURL: URL,
        plan: ArchiveWipeIntentPlan,
        trustedRoots: TrustedPathScope
    ) throws {
        let receiptURL = archiveWipeIntentURL(for: databaseURL)
        guard try pathEntryMetadata(at: receiptURL, trustedRoots: trustedRoots) != nil else {
            return
        }
        _ = try loadArchiveWipeIntent(
            for: databaseURL,
            expectedPlan: plan,
            trustedRoots: trustedRoots
        )
    }

    nonisolated static func removeArchiveWipeIntent(
        for databaseURL: URL,
        plan: ArchiveWipeIntentPlan,
        trustedRoots: TrustedPathScope
    ) throws {
        let expectedBindings = normalizedArchiveWipeTargetBindings(plan.targetBindings)
        try validateArchiveWipeTargetBindings(
            expectedBindings,
            trustedRoots: trustedRoots
        )
        let loaded = try loadArchiveWipeIntent(
            for: databaseURL,
            expectedPlan: plan,
            trustedRoots: trustedRoots
        )
        try unlinkTrustedRegularFile(
            at: loaded.url,
            expectedIdentity: loaded.identity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try synchronizeDirectory(
            at: loaded.url.deletingLastPathComponent(),
            trustedRoots: trustedRoots
        )
    }

    nonisolated private static func archiveWipeIntentURL(for databaseURL: URL) -> URL {
        databaseURL.deletingLastPathComponent().appendingPathComponent(
            ".\(databaseURL.lastPathComponent).chronicle-wipe-intent-v1.json"
        )
    }

    nonisolated private static func normalizedArchiveWipeURLs(_ databaseURLs: [URL]) -> [URL] {
        var seen = Set<String>()
        return databaseURLs
            .map(\.standardizedFileURL)
            .filter { seen.insert($0.path).inserted }
            .sorted { $0.path < $1.path }
    }

    nonisolated private static func normalizedArchiveWipeTargetBindings(
        _ bindings: [ArchiveWipeTargetBinding]
    ) -> [ArchiveWipeTargetBinding] {
        var seen = Set<String>()
        return bindings
            .filter { seen.insert($0.databasePath).inserted }
            .sorted { $0.databasePath < $1.databasePath }
    }

    nonisolated private static func loadArchiveWipeIntent(
        for databaseURL: URL,
        expectedPlan: ArchiveWipeIntentPlan,
        trustedRoots: TrustedPathScope
    ) throws -> (
        receipt: ArchiveWipeIntentReceipt,
        data: Data,
        url: URL,
        identity: FileIdentity
    ) {
        let receiptURL = archiveWipeIntentURL(for: databaseURL)
        let identity = try regularFileIdentity(
            at: receiptURL,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        let data = try readTrustedRegularFile(
            at: receiptURL,
            maximumSize: 64 * 1_024,
            trustedRoots: trustedRoots
        )
        let receipt = try decodeArchiveWipeIntentReceipt(data)
        guard data == expectedPlan.markerData,
              receipt.canonicalDatabasePath == databaseURL.standardizedFileURL.path,
              receipt.targets == expectedPlan.targetBindings,
              receipt.targets == normalizedArchiveWipeTargetBindings(receipt.targets),
              receipt.targets.contains(where: {
                  $0.databasePath == receipt.canonicalDatabasePath
              }) else {
            throw DatabaseError.migrationFailed(
                "The archive wipe intent does not match this Chronicle archive and was preserved."
            )
        }
        try validateArchiveWipeTargetBindings(
            receipt.targets,
            trustedRoots: trustedRoots
        )
        try requirePathIdentity(
            at: receiptURL,
            expected: identity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        return (receipt, data, receiptURL, identity)
    }

    nonisolated private static func decodeArchiveWipeIntentReceipt(
        _ data: Data
    ) throws -> ArchiveWipeIntentReceipt {
        guard !data.isEmpty, data.count <= 64 * 1_024 else {
            throw DatabaseError.migrationFailed(
                "The archive wipe intent is empty or exceeds its safe size limit."
            )
        }
        let receipt: ArchiveWipeIntentReceipt
        do {
            receipt = try JSONDecoder().decode(ArchiveWipeIntentReceipt.self, from: data)
        } catch {
            throw DatabaseError.migrationFailed(
                "The archive wipe intent is unreadable or malformed; Chronicle preserved all remaining state."
            )
        }
        guard receipt.version == archiveWipeIntentReceiptVersion,
              isStrictUUID(receipt.transactionID) else {
            throw DatabaseError.migrationFailed(
                "The archive wipe intent has an unsupported or malformed identity."
            )
        }
        return receipt
    }

    nonisolated static func removeVerifiedMigrationArtifacts(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        let artifacts = try migrationArtifactURLs(for: databaseURL, trustedRoots: trustedRoots)
        guard !artifacts.isEmpty else { return }

        let processLock = try acquireMigrationProcessLock(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        defer {
            _ = ChronicleFileUnlock(processLock)
            Darwin.close(processLock)
        }
        try validateMigrationProcessLock(
            processLock,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        let loaded = try loadSoleInPlaceMigrationReceipt(
            for: databaseURL,
            trustedRoots: trustedRoots
        )
        try removeInstalledInPlaceMigrationArtifacts(
            loaded,
            for: databaseURL,
            trustedRoots: trustedRoots
        )
    }

    nonisolated static func hasMigrationArtifacts(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> Bool {
        if try !migrationArtifactURLs(for: databaseURL, trustedRoots: trustedRoots).isEmpty {
            return true
        }
        if try !portableRestoreArtifactURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        ).isEmpty {
            return true
        }
        return try pathEntryMetadata(
            at: crossDirectoryMigrationReceiptURL(for: databaseURL),
            trustedRoots: trustedRoots
        ) != nil
    }

    nonisolated static func hasLegacyDatabaseRemnants(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> Bool {
        for url in try legacyDatabaseRemnantURLs(for: databaseURL, trustedRoots: trustedRoots) {
            if try pathEntryMetadata(at: url, trustedRoots: trustedRoots) != nil {
                return true
            }
        }
        return false
    }

    nonisolated static func pathEntryExists(
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws -> Bool {
        try pathEntryMetadata(at: url, trustedRoots: trustedRoots) != nil
    }

    nonisolated static func requireNoCanonicalDatabaseSidecars(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        let sidecars = ["-wal", "-shm", "-journal"].map {
            URL(fileURLWithPath: databaseURL.path + $0)
        }
        guard try sidecars.allSatisfy({
            try pathEntryMetadata(at: $0, trustedRoots: trustedRoots) == nil
        }) else {
            throw DatabaseError.migrationFailed(
                "The encrypted migration destination has unverified SQLite sidecars; all destination files were preserved."
            )
        }
    }

    /// Called only after the encrypted replacement has been verified by the caller.
    nonisolated static func removeVerifiedLegacyDatabaseRemnants(
        for databaseURL: URL,
        excludingMigrationArtifact: URL? = nil,
        trustedRoots: TrustedPathScope
    ) throws {
        // Canonical SQLite sidecars are not migration-owned by pathname alone. Once the exported
        // primary has been unlinked, an older build can create a new primary and WAL at the same
        // path without sharing the lock on the old inode. Never unlink those pathnames here: their
        // presence may be the only durable copy of writes made by that replacement database.
        guard try pathEntryMetadata(at: databaseURL, trustedRoots: trustedRoots) == nil else {
            throw DatabaseError.migrationFailed(
                "A new legacy archive appeared before migration cleanup; it and its sidecars were preserved."
            )
        }

        let canonicalSidecars = ["-wal", "-shm", "-journal"].map {
            URL(fileURLWithPath: databaseURL.path + $0)
        }
        let presentSidecars = try canonicalSidecars.filter {
            try pathEntryMetadata(at: $0, trustedRoots: trustedRoots) != nil
        }
        guard presentSidecars.isEmpty else {
            throw DatabaseError.migrationFailed(
                "Canonical legacy database sidecars appeared without a verifiable source identity; they were preserved."
            )
        }

        let excludedArtifactPath = excludingMigrationArtifact?.standardizedFileURL.path
        let artifacts = try migrationArtifactURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        ).filter { $0.standardizedFileURL.path != excludedArtifactPath }
        guard artifacts.isEmpty else {
            // A cross-directory receipt authenticates the legacy primary and encrypted
            // destination marker only. Prefix similarity does not prove ownership of an old
            // in-place backup/candidate/receipt, so preserve every such leaf for explicit recovery.
            throw DatabaseError.migrationFailed(
                "Legacy migration-like recovery files are not owned by the cross-directory receipt; all were preserved."
            )
        }

        // Keep the authenticated receipt until both absence conditions have survived cleanup.
        // The caller removes it only after this returns successfully.
        guard try pathEntryMetadata(at: databaseURL, trustedRoots: trustedRoots) == nil else {
            throw DatabaseError.migrationFailed(
                "A new legacy archive appeared during migration cleanup; it and the receipt were preserved."
            )
        }
        guard try canonicalSidecars.allSatisfy({
            try pathEntryMetadata(at: $0, trustedRoots: trustedRoots) == nil
        }) else {
            throw DatabaseError.migrationFailed(
                "Canonical legacy database sidecars appeared during migration cleanup; they and the receipt were preserved."
            )
        }
    }

    /// Removes every known database representation while holding exclusive SQLite locks on every
    /// readable primary. The caller must delete the encryption key only after this returns.
    nonisolated static func wipeDatabaseFiles(
        at databaseURLs: [URL],
        encryptionKey: Data? = nil,
        busyTimeoutMillis: Int32 = migrationBusyTimeoutMillis,
        beforeFirstRemoval: (() throws -> Void)? = nil,
        beforeFinalResidualValidation: (() throws -> Void)? = nil,
        afterFinalResidualValidation: (() throws -> Void)? = nil,
        trustedRoots: TrustedPathScope
    ) throws {
        let databaseURLs = uniqueURLs(databaseURLs).sorted {
            $0.standardizedFileURL.path < $1.standardizedFileURL.path
        }
        // The migration lock is a stable coordination inode, not disposable archive data. Hold
        // every target's lock in deterministic order through final validation and the key-deletion
        // callback. A wipe must never unlink a lock beneath an older migrator and split flock into
        // two independently lockable inodes.
        var migrationProcessLocks: [(databaseURL: URL, descriptor: Int32)] = []
        defer {
            for held in migrationProcessLocks.reversed() {
                _ = ChronicleFileUnlock(held.descriptor)
                Darwin.close(held.descriptor)
            }
        }
        for databaseURL in databaseURLs {
            migrationProcessLocks.append((
                databaseURL: databaseURL,
                descriptor: try acquireMigrationProcessLock(
                    for: databaseURL,
                    nonBlocking: true,
                    trustedRoots: trustedRoots
                )
            ))
        }
        func validateMigrationLocks() throws {
            for held in migrationProcessLocks {
                try validateMigrationProcessLock(
                    held.descriptor,
                    for: held.databaseURL,
                    trustedRoots: trustedRoots
                )
            }
        }
        try validateMigrationLocks()
        let primaryExpectations = try databaseURLs.map {
            WipePrimaryExpectation(
                url: $0,
                state: try inspectPathState(at: $0, trustedRoots: trustedRoots)
            )
        }
        // Chronicle cannot enumerate hard links outside the configured archive paths. Deleting
        // the Keychain key would cryptographically erase those unseen archive names while leaving
        // their ciphertext inode behind, so an unexpected link topology must preserve both data
        // and key for explicit recovery instead of reporting a successful wipe.
        for expectation in primaryExpectations {
            if let identity = expectation.state.identity, identity.linkCount != 1 {
                throw DatabaseError.migrationFailed(
                    "Refusing to wipe a hard-linked database primary whose other names cannot be verified."
                )
            }
        }
        // Resolve and validate every named wipe target before entering SQLite's lock phase. This
        // covers sidecars, receipts, backups, and candidates—not only primary databases. The
        // migration process lock was validated separately and remains held as stable coordination
        // state. Chronicle cannot prove or erase an unseen hard-link name, so every disposable
        // regular target must have exactly one link before anything is quarantined or unlinked.
        let preflightCandidates = try uniqueURLs(databaseURLs.flatMap {
            try databaseFilesAndArtifacts(for: $0, trustedRoots: trustedRoots)
        })
        let preflightEntries = try preflightCandidates.compactMap {
            try wipeEntryExpectation(at: $0, trustedRoots: trustedRoots)
        }
        try requireSingleLinkedRegularWipeEntries(preflightEntries)

        try withExclusiveDatabaseLocks(
            expectations: primaryExpectations,
            encryptionKey: encryptionKey,
            busyTimeoutMillis: busyTimeoutMillis,
            trustedRoots: trustedRoots
        ) {
            try validateMigrationLocks()
            try requireWipePrimaryExpectations(
                primaryExpectations,
                trustedRoots: trustedRoots
            )
            try beforeFirstRemoval?()
            try validateMigrationLocks()
            try validateTrustedDatabaseParentsStillNamed(
                databaseURLs,
                trustedRoots: trustedRoots
            )
            // The hook is a deterministic stand-in for the real scan/delete race. Re-inspect every
            // primary after it runs, including paths that were absent during the lock scan. A new
            // legacy database or a replacement inode therefore stops the wipe before any unlink.
            try requireWipePrimaryExpectations(
                primaryExpectations,
                trustedRoots: trustedRoots
            )

            let candidates = try uniqueURLs(databaseURLs.flatMap {
                try databaseFilesAndArtifacts(for: $0, trustedRoots: trustedRoots)
            })
            let primaryPaths = Set(databaseURLs.map { $0.standardizedFileURL.path })
            let allEntryExpectations = try candidates.compactMap {
                try wipeEntryExpectation(at: $0, trustedRoots: trustedRoots)
            }
            // This second complete scan is deliberately after the injectable race seam and before
            // the first primary quarantine or support-file unlink.
            try requireSingleLinkedRegularWipeEntries(allEntryExpectations)
            let nonPrimaryExpectations = allEntryExpectations.filter {
                !primaryPaths.contains($0.url.standardizedFileURL.path)
            }

            var quarantines: [WipeQuarantine] = []
            for expectation in primaryExpectations where expectation.state.identity != nil {
                quarantines.append(
                    try quarantineWipePrimary(
                        expectation,
                        trustedRoots: trustedRoots
                    )
                )
            }

            // A replacement that appears after quarantine is unowned. Preserve both it and every
            // quarantined original rather than claiming the archive was erased.
            guard try databaseURLs.allSatisfy({
                try pathEntryMetadata(at: $0, trustedRoots: trustedRoots) == nil
            }) else {
                throw DatabaseError.migrationFailed(
                    "A database primary appeared while verified wipe targets were quarantined."
                )
            }

            // Sidecars and recovery artifacts go first; retain every primary until the rest of
            // its recoverable state has been removed successfully.
            for expectation in nonPrimaryExpectations {
                try unlinkWipeEntry(
                    expectation,
                    trustedRoots: trustedRoots
                )
            }
            for quarantine in quarantines {
                try unlinkTrustedRegularFile(
                    at: quarantine.url,
                    expectedIdentity: quarantine.identity,
                    requireSingleLink: quarantine.requiresSingleLink,
                    trustedRoots: trustedRoots
                )
            }
            for directory in Set(databaseURLs.map {
                $0.deletingLastPathComponent().standardizedFileURL.path
            }) {
                try synchronizeDirectory(
                    at: URL(fileURLWithPath: directory, isDirectory: true),
                    trustedRoots: trustedRoots
                )
            }
        }

        // Local-state deletion may take long enough for a stale process to attempt archive work.
        // Keep every migration lock held, then perform one final complete archive scan immediately
        // before the caller's key-deletion callback. That callback is intentionally the last
        // throwing operation while these locks remain retained.
        try validateMigrationLocks()
        try beforeFinalResidualValidation?()
        try validateMigrationLocks()

        // Re-check after rollback/close releases every SQLite connection; teardown itself or the
        // pre-validation callback must not recreate WAL/SHM/archive state before key deletion.
        var residuals: [URL] = []
        for candidate in try uniqueURLs(databaseURLs.flatMap {
            try databaseFilesAndArtifacts(for: $0, trustedRoots: trustedRoots)
        }) {
            if try pathEntryMetadata(at: candidate, trustedRoots: trustedRoots) != nil {
                residuals.append(candidate)
            }
        }
        guard residuals.isEmpty else {
            throw DatabaseError.migrationFailed(
                "Database wipe left recoverable files behind: \(residuals.map(\.lastPathComponent).joined(separator: ", "))"
            )
        }
        try validateTrustedDatabaseParentsStillNamed(
            databaseURLs,
            trustedRoots: trustedRoots
        )
        try validateMigrationLocks()
        try afterFinalResidualValidation?()
    }

    nonisolated private static func openPlaintextDatabase(
        at url: URL,
        readOnly: Bool,
        busyTimeoutMillis: Int32 = migrationBusyTimeoutMillis,
        trustedRoots: TrustedPathScope
    ) throws -> OpaquePointer {
        var connection: OpaquePointer?
        let accessFlag = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE
        let result = sqlite3_open_v2(
            try sqliteNoFollowPath(for: url, trustedRoots: trustedRoots),
            &connection,
            accessFlag | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW,
            nil
        )
        guard result == SQLITE_OK, let connection else {
            let message = sqliteMessage(connection)
            sqlite3_close(connection)
            throw DatabaseError.migrationFailed("Could not open the plaintext source: \(message)")
        }

        do {
            // This dedicated migration handle is deliberately unkeyed. Prove that the binary is
            // SQLCipher before the first schema read, then validate the known-plaintext source.
            _ = try requireCipherVersion(on: connection)
            sqlite3_busy_timeout(connection, busyTimeoutMillis)
            _ = try scalarInt64(on: connection, sql: "SELECT count(*) FROM sqlite_master;")
            return connection
        } catch {
            sqlite3_close(connection)
            throw error
        }
    }

    /// Converts WAL safely and retains SQLite's exclusive locking mode until the connection
    /// closes. Requiring this for both migration and wipe rejects even an idle connection from
    /// an older Chronicle build, which cannot participate in the lifecycle-lock protocol.
    nonisolated private static func acquireExclusivePlaintextLifecycleLock(on connection: OpaquePointer) throws {
        try acquireExclusiveSQLiteLifecycleLock(on: connection, archiveLabel: "plaintext")
    }

    nonisolated private static func acquireExclusiveSQLiteLifecycleLock(
        on connection: OpaquePointer,
        archiveLabel: String
    ) throws {
        var logFrames: Int32 = 0
        var checkpointedFrames: Int32 = 0
        let checkpointResult = sqlite3_wal_checkpoint_v2(
            connection,
            nil,
            SQLITE_CHECKPOINT_TRUNCATE,
            &logFrames,
            &checkpointedFrames
        )
        guard checkpointResult == SQLITE_OK else {
            throw DatabaseError.migrationFailed(
                "Could not consolidate the \(archiveLabel) WAL before exclusive archive access: \(sqliteMessage(connection))"
            )
        }

        let journalMode = try scalarText(on: connection, sql: "PRAGMA journal_mode=DELETE;")
        guard journalMode.caseInsensitiveCompare("delete") == .orderedSame else {
            throw DatabaseError.migrationFailed(
                "Could not leave \(archiveLabel) WAL mode safely (mode: \(journalMode))."
            )
        }
        let lockingMode = try scalarText(on: connection, sql: "PRAGMA locking_mode=EXCLUSIVE;")
        guard lockingMode.caseInsensitiveCompare("exclusive") == .orderedSame else {
            throw DatabaseError.migrationFailed(
                "Could not acquire exclusive \(archiveLabel) archive mode."
            )
        }

        try execute(on: connection, sql: "BEGIN EXCLUSIVE;")
        do {
            try execute(on: connection, sql: "COMMIT;")
        } catch {
            rollbackIfTransactionActive(on: connection)
            throw error
        }
    }

    nonisolated private static func withExclusiveDatabaseLocks<T>(
        expectations: [WipePrimaryExpectation],
        encryptionKey: Data?,
        busyTimeoutMillis: Int32,
        trustedRoots: TrustedPathScope,
        operation: () throws -> T
    ) throws -> T {
        var connections: [OpaquePointer] = []
        defer {
            for connection in connections.reversed() {
                rollbackIfTransactionActive(on: connection)
                sqlite3_close(connection)
            }
        }

        for expectation in expectations {
            let databaseURL = expectation.url
            switch expectation.state.format {
            case .missing, .empty:
                continue
            case .plaintextSQLite:
                let connection = try openPlaintextDatabase(
                    at: databaseURL,
                    readOnly: false,
                    busyTimeoutMillis: busyTimeoutMillis,
                    trustedRoots: trustedRoots
                )
                do {
                    try requirePathState(
                        expectation.state,
                        at: databaseURL,
                        trustedRoots: trustedRoots
                    )
                    try acquireExclusiveSQLiteLifecycleLock(
                        on: connection,
                        archiveLabel: "plaintext"
                    )
                    try requirePathState(
                        expectation.state,
                        at: databaseURL,
                        trustedRoots: trustedRoots
                    )
                    connections.append(connection)
                } catch {
                    let sqliteCode = sqlite3_errcode(connection)
                    sqlite3_close(connection)
                    if sqliteCode == SQLITE_BUSY || sqliteCode == SQLITE_LOCKED {
                        throw DatabaseError.archiveInUse
                    }
                    throw error
                }
            case .encryptedOrUnknown:
                guard try requiresEncryptedSQLiteLock(
                    expectation.state,
                    at: databaseURL,
                    trustedRoots: trustedRoots
                ) else {
                    continue
                }
                guard let encryptionKey else {
                    throw DatabaseError.keyManagementFailed(
                        "The encrypted archive key is required before database files can be wiped."
                    )
                }
                let opened = try openEncryptedDatabase(
                    at: databaseURL,
                    key: encryptionKey,
                    createIfMissing: false,
                    expectedPathState: expectation.state,
                    reconcilePendingInPlaceMigrationArtifacts: false,
                    trustedRoots: trustedRoots
                )
                let connection = opened.handle
                sqlite3_busy_timeout(connection, busyTimeoutMillis)
                do {
                    try acquireExclusiveSQLiteLifecycleLock(
                        on: connection,
                        archiveLabel: "encrypted"
                    )
                    try requirePathState(
                        expectation.state,
                        at: databaseURL,
                        trustedRoots: trustedRoots
                    )
                    connections.append(connection)
                } catch {
                    let sqliteCode = sqlite3_errcode(connection)
                    sqlite3_close(connection)
                    if sqliteCode == SQLITE_BUSY || sqliteCode == SQLITE_LOCKED {
                        throw DatabaseError.archiveInUse
                    }
                    throw error
                }
            }
        }

        return try operation()
    }

    nonisolated private static func requireWipePrimaryExpectations(
        _ expectations: [WipePrimaryExpectation],
        trustedRoots: TrustedPathScope
    ) throws {
        for expectation in expectations {
            let current = try inspectPathState(
                at: expectation.url,
                trustedRoots: trustedRoots
            )
            guard current == expectation.state else {
                throw DatabaseError.migrationFailed(
                    "A database primary appeared, disappeared, or changed inode during wipe preflight."
                )
            }
        }
    }

    nonisolated private static func quarantineWipePrimary(
        _ expectation: WipePrimaryExpectation,
        trustedRoots: TrustedPathScope
    ) throws -> WipeQuarantine {
        guard let expectedIdentity = expectation.state.identity,
              let parent = try openTrustedPathParent(
                of: expectation.url,
                trustedRoots: trustedRoots
              ) else {
            throw DatabaseError.migrationFailed(
                "A verified wipe primary disappeared before quarantine."
            )
        }
        defer { Darwin.close(parent.descriptor) }

        guard let current = try trustedEntryMetadata(
            parentDescriptor: parent.descriptor,
            leafName: parent.leafName
        ), current.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
           identity(from: current) == expectedIdentity else {
            throw DatabaseError.migrationFailed(
                "A database primary changed at the wipe quarantine boundary."
            )
        }

        let quarantineName =
            ".\(parent.leafName).sqlcipher-migration-wipe-quarantine-\(UUID().uuidString)"
        let renameResult = parent.leafName.withCString { sourceName in
            quarantineName.withCString { quarantineName in
                Darwin.renameatx_np(
                    parent.descriptor,
                    sourceName,
                    parent.descriptor,
                    quarantineName,
                    UInt32(RENAME_EXCL)
                )
            }
        }
        guard renameResult == 0 else {
            throw DatabaseError.migrationFailed(
                "Could not quarantine a verified wipe primary without replacement: \(String(cString: strerror(errno)))"
            )
        }

        guard let quarantined = try trustedEntryMetadata(
            parentDescriptor: parent.descriptor,
            leafName: quarantineName
        ), quarantined.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
           identity(from: quarantined) == expectedIdentity,
           try trustedEntryMetadata(
               parentDescriptor: parent.descriptor,
               leafName: parent.leafName
           ) == nil else {
            throw DatabaseError.migrationFailed(
                "The wipe quarantine did not retain the verified primary inode."
            )
        }
        guard Darwin.fsync(parent.descriptor) == 0 else {
            throw trustedPathError("synchronize a verified wipe quarantine")
        }

        return WipeQuarantine(
            url: expectation.url.deletingLastPathComponent()
                .appendingPathComponent(quarantineName),
            identity: expectedIdentity,
            requiresSingleLink: true
        )
    }

    nonisolated private static func wipeEntryExpectation(
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws -> WipeEntryExpectation? {
        guard let metadata = try pathEntryMetadata(at: url, trustedRoots: trustedRoots) else {
            return nil
        }
        let fileType = metadata.st_mode & mode_t(S_IFMT)
        guard fileType == mode_t(S_IFREG) || fileType == mode_t(S_IFLNK) else {
            throw DatabaseError.migrationFailed(
                "Refusing to recursively remove non-file database wipe target \(url.lastPathComponent)."
            )
        }
        return WipeEntryExpectation(
            url: url,
            device: UInt64(metadata.st_dev),
            inode: UInt64(metadata.st_ino),
            linkCount: UInt64(metadata.st_nlink),
            fileType: fileType
        )
    }

    nonisolated private static func requireSingleLinkedRegularWipeEntries(
        _ expectations: [WipeEntryExpectation]
    ) throws {
        guard expectations.allSatisfy({
            $0.fileType != mode_t(S_IFREG) || $0.linkCount == 1
        }) else {
            throw DatabaseError.migrationFailed(
                "Refusing to wipe a hard-linked database file or recovery artifact whose other names cannot be verified."
            )
        }
    }

    nonisolated private static func unlinkWipeEntry(
        _ expectation: WipeEntryExpectation,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let parent = try openTrustedPathParent(
            of: expectation.url,
            trustedRoots: trustedRoots
        ) else {
            return
        }
        defer { Darwin.close(parent.descriptor) }
        guard let metadata = try trustedEntryMetadata(
            parentDescriptor: parent.descriptor,
            leafName: parent.leafName
        ) else {
            return
        }
        guard metadata.st_mode & mode_t(S_IFMT) == expectation.fileType,
              UInt64(metadata.st_dev) == expectation.device,
              UInt64(metadata.st_ino) == expectation.inode,
              UInt64(metadata.st_nlink) == expectation.linkCount else {
            throw DatabaseError.migrationFailed(
                "A database wipe target changed before unlink and was preserved."
            )
        }
        let unlinkResult = parent.leafName.withCString { name in
            Darwin.unlinkat(parent.descriptor, name, 0)
        }
        guard unlinkResult == 0 || errno == ENOENT else {
            throw trustedPathError("unlink a verified database wipe target")
        }
    }

    nonisolated private static func databaseFilesAndArtifacts(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> [URL] {
        var files = [databaseURL]
        files.append(contentsOf: ["-wal", "-shm", "-journal"].map {
            URL(fileURLWithPath: databaseURL.path + $0)
        })
        files.append(crossDirectoryMigrationReceiptURL(for: databaseURL))

        let directory = databaseURL.deletingLastPathComponent()
        guard try trustedDirectoryExists(at: directory, trustedRoots: trustedRoots) else {
            return files
        }
        files.append(contentsOf: try migrationArtifactURLs(for: databaseURL, trustedRoots: trustedRoots))
        files.append(contentsOf: try portableRestoreArtifactURLs(for: databaseURL, trustedRoots: trustedRoots))
        files.append(contentsOf: try archiveWipeTransientArtifactURLs(
            for: databaseURL,
            trustedRoots: trustedRoots
        ))
        return files
    }

    /// Strictly recognizes only Chronicle-owned crash remnants. The durable
    /// wipe-intent receipt itself is deliberately excluded because it must
    /// survive until archive files, local state, and the Keychain key are gone.
    nonisolated private static func archiveWipeTransientArtifactURLs(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> [URL] {
        let directory = databaseURL.deletingLastPathComponent()
        guard let directoryHandle = try openTrustedDirectory(
            at: directory,
            trustedRoots: trustedRoots,
            createIfMissing: false
        ) else { return [] }
        defer { Darwin.close(directoryHandle.descriptor) }

        let databaseName = databaseURL.lastPathComponent
        let initialCandidatePrefix = ".\(databaseName).initial-create-"
        let wipeIntentWritePrefix =
            ".\(databaseName).chronicle-wipe-intent-v1.json.write-"
        let sidecarSuffixes = ["-wal", "-shm", "-journal"]

        func isInitialCandidateArtifact(_ name: String) -> Bool {
            guard name.hasPrefix(initialCandidatePrefix) else { return false }
            let remainder = String(name.dropFirst(initialCandidatePrefix.count))
            if isStrictUUID(remainder) { return true }
            for suffix in sidecarSuffixes where remainder.hasSuffix(suffix) {
                if isStrictUUID(String(remainder.dropLast(suffix.count))) {
                    return true
                }
            }
            return false
        }

        return try trustedDirectoryEntryNames(descriptor: directoryHandle.descriptor)
            .filter { name in
                if isInitialCandidateArtifact(name) { return true }
                guard name.hasPrefix(wipeIntentWritePrefix) else { return false }
                return isStrictUUID(String(name.dropFirst(wipeIntentWritePrefix.count)))
            }
            .sorted()
            .map { directory.appendingPathComponent($0) }
    }

    nonisolated private static func portableRestoreArtifactURLs(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> [URL] {
        let directory = databaseURL.deletingLastPathComponent()
        guard let directoryHandle = try openTrustedDirectory(
            at: directory,
            trustedRoots: trustedRoots,
            createIfMissing: false
        ) else { return [] }
        defer { Darwin.close(directoryHandle.descriptor) }
        let databaseName = databaseURL.lastPathComponent
        let candidatePrefix = ".\(databaseName).portable-restore-candidate-"
        let receiptPrefix = ".\(databaseName).portable-restore-receipt-"
        let recoveryPrefix = ".\(databaseName).pre-portable-restore-"
        let stagingReceipt = ".\(databaseName).portable-restore-staging-v1.json"
        let stagingClaim = ".\(databaseName).portable-restore-staging-v1.candidate.json"
        let stagingDiscardPrefix = ".\(databaseName).portable-restore-staging-v1.discard-"
        let abandonedControlPrefix = portableRestoreAbandonedControlQuarantinePrefix(
            for: databaseURL
        )
        let roles = ["primary", "wal", "shm", "journal"]

        func recognized(_ name: String) -> Bool {
            if name == stagingReceipt || name == stagingClaim { return true }
            if isPortableRestoreStagingControlWriteTemporary(
                name,
                databaseName: databaseName
            ) {
                return true
            }
            if name.hasPrefix(abandonedControlPrefix) {
                return isCanonicalUUID(
                    String(name.dropFirst(abandonedControlPrefix.count))
                )
            }
            if name.hasPrefix(stagingDiscardPrefix) {
                return isCanonicalUUID(
                    String(name.dropFirst(stagingDiscardPrefix.count))
                )
            }
            if name.hasPrefix(candidatePrefix) {
                let remainder = String(name.dropFirst(candidatePrefix.count))
                if isStrictUUID(remainder) { return true }
                for role in ["wal", "shm", "journal"] {
                    let suffix = "-\(role)"
                    if remainder.hasSuffix(suffix) {
                        return isStrictUUID(
                            String(remainder.dropLast(suffix.count))
                        )
                    }
                }
                return false
            }
            if name.hasPrefix(receiptPrefix) {
                if portableRestoreValidationEntry(
                    name,
                    databaseName: databaseName
                ) != nil || isPortableRestoreValidationControlWriteTemporary(
                    name,
                    databaseName: databaseName
                ) {
                    return true
                }
                let remainder = String(name.dropFirst(receiptPrefix.count))
                if remainder.hasSuffix(".json") {
                    return isStrictUUID(String(remainder.dropLast(".json".count)))
                }
                return portableRestoreFormalWriteTemporaryTransactionID(
                    name,
                    databaseName: databaseName
                ) != nil
            }
            guard name.hasPrefix(recoveryPrefix) else { return false }
            let remainder = String(name.dropFirst(recoveryPrefix.count))
            if remainder.hasSuffix(".json") {
                return isStrictUUID(String(remainder.dropLast(5)))
            }
            for role in roles {
                let suffix = "-\(role)"
                if remainder.hasSuffix(suffix) {
                    return isStrictUUID(String(remainder.dropLast(suffix.count)))
                }
            }
            return false
        }

        return try trustedDirectoryEntryNames(descriptor: directoryHandle.descriptor)
            .filter(recognized)
            .sorted()
            .map { directory.appendingPathComponent($0) }
    }

    nonisolated private static func portableRestoreCandidateURLs(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> [URL] {
        let directory = databaseURL.deletingLastPathComponent()
        guard let directoryHandle = try openTrustedDirectory(
            at: directory,
            trustedRoots: trustedRoots,
            createIfMissing: false
        ) else {
            return []
        }
        defer { Darwin.close(directoryHandle.descriptor) }
        let prefix = ".\(databaseURL.lastPathComponent).portable-restore-candidate-"
        return try trustedDirectoryEntryNames(descriptor: directoryHandle.descriptor)
            .filter { name in
                guard name.hasPrefix(prefix) else { return false }
                return isStrictUUID(String(name.dropFirst(prefix.count)))
            }
            .sorted()
            .map { directory.appendingPathComponent($0) }
    }

    nonisolated private static func migrationArtifactURLs(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> [URL] {
        let directory = databaseURL.deletingLastPathComponent()
        guard let directoryHandle = try openTrustedDirectory(
            at: directory,
            trustedRoots: trustedRoots,
            createIfMissing: false
        ) else {
            return []
        }
        defer { Darwin.close(directoryHandle.descriptor) }

        let backupPrefix = ".\(databaseURL.lastPathComponent).plaintext-backup-"
        let temporaryPrefix = ".\(databaseURL.lastPathComponent).sqlcipher-migration-"
        return try trustedDirectoryEntryNames(descriptor: directoryHandle.descriptor)
            .filter {
                $0.hasPrefix(backupPrefix)
                    || $0.hasPrefix(temporaryPrefix)
                    || isRecognizedInPlaceReceiptOrWriteTemporary(
                        $0,
                        databaseName: databaseURL.lastPathComponent
                    )
                    || isRecognizedCrossDirectoryReceiptWriteTemporary(
                        $0,
                        databaseName: databaseURL.lastPathComponent
                    )
                    || isRecognizedCrossDirectoryReceiptRemovalQuarantine(
                        $0,
                        databaseName: databaseURL.lastPathComponent
                    )
            }
            .sorted()
            .map { directory.appendingPathComponent($0) }
    }

    nonisolated private static func isRecognizedInPlaceReceiptOrWriteTemporary(
        _ name: String,
        databaseName: String
    ) -> Bool {
        let canonicalPrefix = ".\(databaseName).sqlcipher-in-place-receipt-"
        if name.hasPrefix(canonicalPrefix) {
            let remainder = String(name.dropFirst(canonicalPrefix.count))
            if remainder.hasSuffix(".json") {
                return isStrictUUID(String(remainder.dropLast(".json".count)))
            }
            let separator = ".json.write-"
            guard let range = remainder.range(of: separator),
                  remainder[range.upperBound...].contains(".") == false else {
                return false
            }
            return isStrictUUID(String(remainder[..<range.lowerBound]))
                && isStrictUUID(String(remainder[range.upperBound...]))
        }

        // Builds before the metadata-temp naming fix prepended a dot to an already dot-prefixed
        // receipt leaf. Recognize only that exact legacy shape with two valid UUID components.
        let legacyPrefix = ".\(canonicalPrefix)"
        guard name.hasPrefix(legacyPrefix) else { return false }
        let remainder = String(name.dropFirst(legacyPrefix.count))
        let separator = ".json.write-"
        guard let range = remainder.range(of: separator),
              remainder[range.upperBound...].contains(".") == false else {
            return false
        }
        return isStrictUUID(String(remainder[..<range.lowerBound]))
            && isStrictUUID(String(remainder[range.upperBound...]))
    }

    nonisolated private static func isRecognizedCrossDirectoryReceiptWriteTemporary(
        _ name: String,
        databaseName: String
    ) -> Bool {
        let receiptName = ".\(databaseName).cross-directory-migration-receipt-v1"
        let currentPrefix = "\(receiptName).write-"
        if name.hasPrefix(currentPrefix) {
            return isStrictUUID(String(name.dropFirst(currentPrefix.count)))
        }
        let legacyPrefix = ".\(receiptName).write-"
        guard name.hasPrefix(legacyPrefix) else { return false }
        return isStrictUUID(String(name.dropFirst(legacyPrefix.count)))
    }

    nonisolated private static func isRecognizedCrossDirectoryReceiptRemovalQuarantine(
        _ name: String,
        databaseName: String
    ) -> Bool {
        let prefix = ".\(databaseName).cross-directory-migration-receipt-v1.delete-quarantine-"
        guard name.hasPrefix(prefix) else { return false }
        return isStrictUUID(String(name.dropFirst(prefix.count)))
    }

    nonisolated private static func isStrictUUID(_ value: String) -> Bool {
        isCanonicalUUID(value)
    }

    nonisolated private static func isCanonicalUUID(_ value: String) -> Bool {
        guard value.utf8.count == 36,
              let parsed = UUID(uuidString: value) else { return false }
        return parsed.uuidString == value
    }

    nonisolated private static func isCanonicalSHA256Hex(_ value: String) -> Bool {
        let bytes = value.utf8
        return bytes.count == 64 && bytes.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39)
                || (byte >= 0x61 && byte <= 0x66)
        }
    }

    nonisolated private static func isCanonicalArchiveContentIdentifier(
        _ value: String
    ) -> Bool {
        let bytes = value.utf8
        return bytes.count == 32 && bytes.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39)
                || (byte >= 0x61 && byte <= 0x66)
        }
    }

    nonisolated private static func legacyDatabaseRemnantURLs(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> [URL] {
        let sidecars = ["-wal", "-shm", "-journal"].map {
            URL(fileURLWithPath: databaseURL.path + $0)
        }
        return sidecars
            + (try migrationArtifactURLs(for: databaseURL, trustedRoots: trustedRoots))
            + [crossDirectoryMigrationReceiptURL(for: databaseURL)]
    }

    nonisolated private static func uniqueURLs(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    nonisolated private static func removeFileIfPresent(
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let parent = try openTrustedPathParent(of: url, trustedRoots: trustedRoots) else { return }
        defer { Darwin.close(parent.descriptor) }
        guard let metadata = try trustedEntryMetadata(
            parentDescriptor: parent.descriptor,
            leafName: parent.leafName
        ) else { return }
        let fileType = metadata.st_mode & mode_t(S_IFMT)
        guard fileType == mode_t(S_IFREG) || fileType == mode_t(S_IFLNK) else {
            throw DatabaseError.migrationFailed(
                "Refusing to recursively remove non-file database wipe target \(url.lastPathComponent)."
            )
        }
        let result = parent.leafName.withCString { name in
            Darwin.unlinkat(parent.descriptor, name, 0)
        }
        if result != 0 {
            let errorCode = errno
            if errorCode == ENOENT { return }
            throw DatabaseError.migrationFailed(
                "Could not remove database wipe target \(url.lastPathComponent): \(String(cString: strerror(errorCode)))"
            )
        }
    }

    /// Creates an application-support directory without following any writable path component.
    /// This is also the only directory-creation primitive used before SQLite opens an archive.
    nonisolated static func ensureTrustedDirectory(
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let handle = try openTrustedDirectory(
            at: url,
            trustedRoots: trustedRoots,
            createIfMissing: true
        ) else {
            throw DatabaseError.openFailed("Could not create Chronicle's trusted database directory.")
        }
        Darwin.close(handle.descriptor)
    }

    /// Returns false only for an absent directory. Links, unexpected types, mount crossings, and
    /// paths outside the configured roots are errors rather than aliases for absence.
    nonisolated static func trustedDirectoryExists(
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws -> Bool {
        guard let handle = try openTrustedDirectory(
            at: url,
            trustedRoots: trustedRoots,
            createIfMissing: false
        ) else {
            return false
        }
        Darwin.close(handle.descriptor)
        return true
    }

    /// Merges non-database support files through already-validated directory descriptors. Every
    /// descendant lookup is relative to an open directory capability, so renaming or replacing a
    /// pathname after validation cannot redirect reads or writes outside the retained roots.
    nonisolated static func copyTrustedSupportDirectoryContents(
        from sourceURL: URL,
        to destinationURL: URL,
        excludingTopLevelNames: Set<String>,
        excludingTopLevelPrefixes: [String],
        beforeSupportFileInstall: ((String) throws -> Void)? = nil,
        afterSupportSubdirectoryCopy: ((String) throws -> Void)? = nil,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let source = try openTrustedDirectory(
            at: sourceURL,
            trustedRoots: trustedRoots,
            createIfMissing: false
        ) else {
            return
        }
        defer { Darwin.close(source.descriptor) }
        guard let destination = try openTrustedDirectory(
            at: destinationURL,
            trustedRoots: trustedRoots,
            createIfMissing: true
        ) else {
            throw DatabaseError.migrationFailed("Could not create the trusted support-data destination.")
        }
        defer { Darwin.close(destination.descriptor) }
        guard source.device != destination.device || source.inode != destination.inode else {
            throw DatabaseError.migrationFailed("Refusing to copy support data into the source directory itself.")
        }
        try validateTrustedDirectoryStillNamed(
            at: sourceURL,
            retainedDevice: source.device,
            retainedInode: source.inode,
            trustedRoots: trustedRoots
        )
        try validateTrustedDirectoryStillNamed(
            at: destinationURL,
            retainedDevice: destination.device,
            retainedInode: destination.inode,
            trustedRoots: trustedRoots
        )

        try copyTrustedDirectoryContents(
            sourceDescriptor: source.descriptor,
            destinationDescriptor: destination.descriptor,
            sourceRootDevice: source.device,
            destinationRootDevice: destination.device,
            excludedNames: excludingTopLevelNames,
            excludedPrefixes: excludingTopLevelPrefixes,
            beforeSupportFileInstall: beforeSupportFileInstall,
            afterSupportSubdirectoryCopy: afterSupportSubdirectoryCopy
        )
        try validateTrustedDirectoryStillNamed(
            at: sourceURL,
            retainedDevice: source.device,
            retainedInode: source.inode,
            trustedRoots: trustedRoots
        )
        try validateTrustedDirectoryStillNamed(
            at: destinationURL,
            retainedDevice: destination.device,
            retainedInode: destination.inode,
            trustedRoots: trustedRoots
        )
    }

    nonisolated private static func pathEntryMetadata(
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws -> stat? {
        guard let parent = try openTrustedPathParent(of: url, trustedRoots: trustedRoots) else { return nil }
        defer { Darwin.close(parent.descriptor) }
        return try trustedEntryMetadata(parentDescriptor: parent.descriptor, leafName: parent.leafName)
    }

    /// SQLite's NOFOLLOW flag rejects a symlink in any component. Resolve only the explicitly
    /// trusted root (so `/var` fixtures become `/private/var`), then preserve every component below
    /// it literally. A parent symlink therefore remains visible to SQLITE_OPEN_NOFOLLOW and is also
    /// rejected by the descriptor walk before SQLite receives the path.
    nonisolated private static func sqliteNoFollowPath(
        for url: URL,
        trustedRoots: TrustedPathScope
    ) throws -> String {
        try sqliteOpenTarget(for: url, trustedRoots: trustedRoots).path
    }

    /// Captures the exact parent inode whose leaf was inspected before SQLite opens a pathname.
    /// The canonical string alone is not an authority: the named parent can be atomically replaced
    /// after validation while the TrustedPathScope continues to retain the old directory inode.
    nonisolated private static func sqliteOpenTarget(
        for url: URL,
        trustedRoots: TrustedPathScope
    ) throws -> SQLiteOpenTarget {
        guard let parent = try openTrustedPathParent(of: url, trustedRoots: trustedRoots) else {
            throw DatabaseError.openFailed("The database parent directory does not exist.")
        }
        defer { Darwin.close(parent.descriptor) }
        try validateTrustedDirectoryStillNamed(
            at: url.standardizedFileURL.deletingLastPathComponent(),
            retainedDevice: parent.device,
            retainedInode: parent.inode,
            trustedRoots: trustedRoots
        )
        return SQLiteOpenTarget(
            path: parent.canonicalPath,
            parentURL: url.standardizedFileURL.deletingLastPathComponent(),
            leafName: parent.leafName,
            parentDevice: parent.device,
            parentInode: parent.inode
        )
    }

    /// Proves that SQLite's opened handle, the currently named parent, and the previously inspected
    /// leaf are still one binding. The uncached directory walk is deliberately repeated around
    /// SQLITE_FCNTL_HAS_MOVED: a handle opened through a replacement parent cannot pass merely
    /// because the cached TrustedPathScope still sees the displaced original directory.
    nonisolated private static func requireOpenedDatabaseBinding(
        _ connection: OpaquePointer,
        target: SQLiteOpenTarget,
        expected: FileIdentity,
        trustedRoots: TrustedPathScope
    ) throws {
        try requireCurrentSQLiteOpenTarget(
            target,
            expected: expected,
            trustedRoots: trustedRoots
        )
        try requireDatabaseHandleHasNotMoved(connection)
        try requireCurrentSQLiteOpenTarget(
            target,
            expected: expected,
            trustedRoots: trustedRoots
        )
    }

    nonisolated private static func requireCurrentSQLiteOpenTarget(
        _ target: SQLiteOpenTarget,
        expected: FileIdentity,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let currentParent = try openTrustedDirectoryUncached(
            at: target.parentURL,
            trustedRoots: trustedRoots.trustedRoots,
            createIfMissing: false
        ) else {
            throw DatabaseError.openFailed(
                "The database parent directory disappeared while SQLite was opening the archive."
            )
        }
        defer { Darwin.close(currentParent.descriptor) }
        guard currentParent.device == target.parentDevice,
              currentParent.inode == target.parentInode else {
            throw DatabaseError.openFailed(
                "The database parent directory changed while SQLite was opening the archive."
            )
        }
        guard let metadata = try trustedEntryMetadata(
            parentDescriptor: currentParent.descriptor,
            leafName: target.leafName
        ), metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
           identity(from: metadata) == expected else {
            throw DatabaseError.openFailed(
                "The encrypted database leaf changed while SQLite was opening the archive."
            )
        }
    }

    nonisolated private static func openTrustedPathParent(
        of url: URL,
        trustedRoots: TrustedPathScope
    ) throws -> TrustedPathParent? {
        let standardizedURL = url.standardizedFileURL
        let leafName = standardizedURL.lastPathComponent
        guard !leafName.isEmpty, leafName != ".", leafName != "..", !leafName.contains("/") else {
            throw DatabaseError.migrationFailed("Could not resolve a Chronicle database path safely.")
        }
        guard let directory = try openTrustedDirectory(
            at: standardizedURL.deletingLastPathComponent(),
            trustedRoots: trustedRoots,
            createIfMissing: false
        ) else {
            return nil
        }
        return TrustedPathParent(
            descriptor: directory.descriptor,
            leafName: leafName,
            canonicalParentPath: directory.canonicalPath,
            device: directory.device,
            inode: directory.inode
        )
    }

    nonisolated private static func openTrustedDirectory(
        at url: URL,
        trustedRoots: TrustedPathScope,
        createIfMissing: Bool
    ) throws -> TrustedDirectoryHandle? {
        guard !trustedRoots.hasUnsafeRootConfiguration else {
            throw DatabaseError.migrationFailed(
                "Trusted database roots must be non-empty and must not include the filesystem root."
            )
        }
        let cacheKey = url.standardizedFileURL.path
        if let retained = try trustedRoots.borrowedDirectory(for: cacheKey) {
            return retained
        }
        guard let opened = try openTrustedDirectoryUncached(
            at: url,
            trustedRoots: trustedRoots.trustedRoots,
            createIfMissing: createIfMissing
        ) else {
            return nil
        }
        return try trustedRoots.retainDirectory(opened, for: cacheKey)
    }

    nonisolated private static func openTrustedDirectoryUncached(
        at url: URL,
        trustedRoots: [URL],
        createIfMissing: Bool
    ) throws -> TrustedDirectoryHandle? {
        let targetPath = url.standardizedFileURL.path
        let matchingRoot = trustedRoots
            .map { $0.standardizedFileURL }
            .filter { root in
                let rootPath = root.path
                return targetPath == rootPath
                    || (rootPath == "/" ? targetPath.hasPrefix("/") : targetPath.hasPrefix(rootPath + "/"))
            }
            .max { $0.path.count < $1.path.count }
        guard let matchingRoot else {
            throw DatabaseError.migrationFailed(
                "Refusing to access a Chronicle database path outside its trusted storage roots."
            )
        }

        let root = try openCanonicalTrustedRoot(matchingRoot)
        var descriptor = root.descriptor
        var canonicalPath = root.canonicalPath
        let rootPath = matchingRoot.path
        let relativePath: String
        if targetPath == rootPath {
            relativePath = ""
        } else if rootPath == "/" {
            relativePath = String(targetPath.dropFirst())
        } else {
            relativePath = String(targetPath.dropFirst(rootPath.count + 1))
        }
        let components = relativePath
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            Darwin.close(descriptor)
            throw DatabaseError.migrationFailed("Could not resolve a Chronicle database directory safely.")
        }

        for component in components {
            var nextDescriptor = component.withCString { name in
                Darwin.openat(
                    descriptor,
                    name,
                    O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
                )
            }
            if nextDescriptor < 0, errno == ENOENT, createIfMissing {
                let createResult = component.withCString { name in
                    Darwin.mkdirat(descriptor, name, S_IRWXU)
                }
                if createResult != 0, errno != EEXIST {
                    let errorCode = errno
                    Darwin.close(descriptor)
                    throw trustedPathError("create a Chronicle database directory", code: errorCode)
                }
                nextDescriptor = component.withCString { name in
                    Darwin.openat(
                        descriptor,
                        name,
                        O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
                    )
                }
            }
            guard nextDescriptor >= 0 else {
                let errorCode = errno
                Darwin.close(descriptor)
                if errorCode == ENOENT {
                    return nil
                }
                throw trustedPathError("walk a Chronicle database directory", code: errorCode)
            }

            var metadata = stat()
            guard Darwin.fstat(nextDescriptor, &metadata) == 0,
                  metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
                  metadata.st_dev == root.device else {
                Darwin.close(nextDescriptor)
                Darwin.close(descriptor)
                throw DatabaseError.migrationFailed(
                    "Refusing to follow a link or cross a mounted filesystem in Chronicle's database path."
                )
            }
            Darwin.close(descriptor)
            descriptor = nextDescriptor
            canonicalPath = URL(fileURLWithPath: canonicalPath, isDirectory: true)
                .appendingPathComponent(component, isDirectory: true)
                .path
        }

        var finalMetadata = stat()
        guard Darwin.fstat(descriptor, &finalMetadata) == 0 else {
            let errorCode = errno
            Darwin.close(descriptor)
            throw trustedPathError("inspect a trusted Chronicle database directory", code: errorCode)
        }
        return TrustedDirectoryHandle(
            descriptor: descriptor,
            canonicalPath: canonicalPath,
            device: finalMetadata.st_dev,
            inode: finalMetadata.st_ino
        )
    }

    nonisolated private static func validateTrustedDirectoryStillNamed(
        at url: URL,
        retainedDevice: dev_t,
        retainedInode: ino_t,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let current = try openTrustedDirectoryUncached(
            at: url,
            trustedRoots: trustedRoots.trustedRoots,
            createIfMissing: false
        ) else {
            throw DatabaseError.openFailed("The database parent directory disappeared after validation.")
        }
        defer { Darwin.close(current.descriptor) }
        guard current.device == retainedDevice, current.inode == retainedInode else {
            throw DatabaseError.openFailed("The database parent directory changed after validation.")
        }
    }

    nonisolated private static func validateTrustedDatabaseParentsStillNamed(
        _ databaseURLs: [URL],
        trustedRoots: TrustedPathScope
    ) throws {
        let parentURLs = uniqueURLs(databaseURLs.map { $0.deletingLastPathComponent() })
        for parentURL in parentURLs {
            guard let retained = try openTrustedDirectory(
                at: parentURL,
                trustedRoots: trustedRoots,
                createIfMissing: false
            ) else {
                throw DatabaseError.migrationFailed(
                    "A trusted Chronicle database parent disappeared after validation."
                )
            }
            defer { Darwin.close(retained.descriptor) }
            try validateTrustedDirectoryStillNamed(
                at: parentURL,
                retainedDevice: retained.device,
                retainedInode: retained.inode,
                trustedRoots: trustedRoots
            )
        }
    }

    /// Uses a fresh walk rather than TrustedPathScope's retained directory cache. This is the
    /// source-side equivalent of a stable lock boundary when a fresh install has no legacy parent
    /// in which a compatible on-disk lock could exist.
    nonisolated private static func uncachedTrustedDirectoryExists(
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws -> Bool {
        guard let current = try openTrustedDirectoryUncached(
            at: url,
            trustedRoots: trustedRoots.trustedRoots,
            createIfMissing: false
        ) else {
            return false
        }
        Darwin.close(current.descriptor)
        return true
    }

    nonisolated private static func requireTrustedDirectoryStillAbsent(
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        if let current = try openTrustedDirectoryUncached(
            at: url,
            trustedRoots: trustedRoots.trustedRoots,
            createIfMissing: false
        ) {
            Darwin.close(current.descriptor)
            throw DatabaseError.migrationFailed(
                "The absent legacy database parent appeared while migration state was being validated."
            )
        }
        // A prior lookup in this scope may still retain an unlinked or displaced directory inode.
        // Treat that as ambiguous instead of letting later cached artifact scans act on a parent
        // that no longer occupies the canonical legacy pathname.
        if let retained = try trustedRoots.borrowedDirectory(
            for: url.standardizedFileURL.path
        ) {
            Darwin.close(retained.descriptor)
            throw DatabaseError.migrationFailed(
                "A retained legacy database parent is no longer bound to its canonical path."
            )
        }
    }

    nonisolated private static func openCanonicalTrustedRoot(
        _ root: URL
    ) throws -> TrustedDirectoryHandle {
        var resolvedRoot = [CChar](repeating: 0, count: Int(PATH_MAX))
        let resolved = resolvedRoot.withUnsafeMutableBufferPointer { output -> Bool in
            root.withUnsafeFileSystemRepresentation { path -> Bool in
                guard let path, let destination = output.baseAddress else { return false }
                return Darwin.realpath(path, destination) != nil
            }
        }
        guard resolved else {
            throw trustedPathError("resolve a trusted Chronicle database root")
        }

        let canonicalPath = String(cString: resolvedRoot)
        var expectedMetadata = stat()
        let inspectResult = canonicalPath.withCString { path in
            Darwin.lstat(path, &expectedMetadata)
        }
        guard inspectResult == 0,
              expectedMetadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw trustedPathError("inspect a trusted Chronicle database root")
        }

        var descriptor = Darwin.open(
            "/",
            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        )
        guard descriptor >= 0 else {
            throw trustedPathError("open the filesystem root")
        }
        for component in canonicalPath.split(separator: "/", omittingEmptySubsequences: true) {
            let nextDescriptor = component.withCString { name in
                Darwin.openat(
                    descriptor,
                    name,
                    O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
                )
            }
            guard nextDescriptor >= 0 else {
                let errorCode = errno
                Darwin.close(descriptor)
                throw trustedPathError("walk a trusted Chronicle database root", code: errorCode)
            }
            Darwin.close(descriptor)
            descriptor = nextDescriptor
        }

        var openedMetadata = stat()
        guard Darwin.fstat(descriptor, &openedMetadata) == 0,
              openedMetadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              openedMetadata.st_dev == expectedMetadata.st_dev,
              openedMetadata.st_ino == expectedMetadata.st_ino else {
            Darwin.close(descriptor)
            throw DatabaseError.migrationFailed(
                "The trusted Chronicle database root changed while it was being opened."
            )
        }
        return TrustedDirectoryHandle(
            descriptor: descriptor,
            canonicalPath: canonicalPath,
            device: openedMetadata.st_dev,
            inode: openedMetadata.st_ino
        )
    }

    nonisolated private static func trustedEntryMetadata(
        parentDescriptor: Int32,
        leafName: String
    ) throws -> stat? {
        var metadata = stat()
        let result = leafName.withCString { name in
            Darwin.fstatat(parentDescriptor, name, &metadata, AT_SYMLINK_NOFOLLOW)
        }
        if result == 0 { return metadata }
        let errorCode = errno
        if errorCode == ENOENT { return nil }
        throw trustedPathError("inspect a Chronicle database entry", code: errorCode)
    }

    nonisolated private static func trustedPathError(
        _ operation: String,
        code: Int32 = errno
    ) -> DatabaseError {
        DatabaseError.migrationFailed("Could not \(operation): \(String(cString: strerror(code)))")
    }

    nonisolated private static func crossDirectoryReceiptRemovalQuarantineURLs(
        for sourceURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> [URL] {
        let directory = sourceURL.deletingLastPathComponent()
        guard let directoryHandle = try openTrustedDirectory(
            at: directory,
            trustedRoots: trustedRoots,
            createIfMissing: false
        ) else {
            return []
        }
        defer { Darwin.close(directoryHandle.descriptor) }
        let prefix = crossDirectoryReceiptRemovalQuarantinePrefix(for: sourceURL)
        return try trustedDirectoryEntryNames(descriptor: directoryHandle.descriptor)
            .filter {
                $0.hasPrefix(prefix)
                    && isStrictUUID(String($0.dropFirst(prefix.count)))
            }
            .sorted()
            .map { directory.appendingPathComponent($0) }
    }

    /// A crash after canonical receipt quarantine but before verified deletion leaves one
    /// recoverable leaf. Restore it with RENAME_EXCL before any key decision; if either name is
    /// ambiguous, preserve every path and require explicit recovery.
    nonisolated private static func recoverQuarantinedCrossDirectoryMigrationReceiptIfNeeded(
        for sourceURL: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        let quarantines = try crossDirectoryReceiptRemovalQuarantineURLs(
            for: sourceURL,
            trustedRoots: trustedRoots
        )
        guard !quarantines.isEmpty else { return }
        let receiptURL = crossDirectoryMigrationReceiptURL(for: sourceURL)
        guard quarantines.count == 1 else {
            throw DatabaseError.migrationFailed(
                "Multiple cross-directory receipt quarantines require manual recovery: \(quarantines.map(\.path).joined(separator: ", "))"
            )
        }
        guard try pathEntryMetadata(at: receiptURL, trustedRoots: trustedRoots) == nil else {
            throw DatabaseError.migrationFailed(
                "Both canonical and quarantined cross-directory receipts exist; neither was replaced. Quarantine: \(quarantines[0].path)"
            )
        }
        do {
            try renameExclusively(
                from: quarantines[0],
                to: receiptURL,
                trustedRoots: trustedRoots
            )
            try synchronizeDirectory(
                at: receiptURL.deletingLastPathComponent(),
                trustedRoots: trustedRoots
            )
        } catch {
            throw DatabaseError.migrationFailed(
                "Could not restore the cross-directory receipt quarantine at \(quarantines[0].path) without replacement: \(error.localizedDescription)"
            )
        }
    }

    nonisolated private static func restoreQuarantinedCrossDirectoryReceiptIfPossible(
        from quarantineURL: URL,
        to receiptURL: URL,
        trustedRoots: TrustedPathScope
    ) -> String {
        guard (try? pathEntryMetadata(at: quarantineURL, trustedRoots: trustedRoots)) != nil else {
            return "The receipt quarantine path \(quarantineURL.path) no longer exists; no other pathname was removed."
        }
        guard (try? pathEntryMetadata(at: receiptURL, trustedRoots: trustedRoots)) == nil else {
            return "The receipt quarantine was preserved at \(quarantineURL.path) because the canonical path was rebuilt; neither path was replaced."
        }
        do {
            try renameExclusively(
                from: quarantineURL,
                to: receiptURL,
                trustedRoots: trustedRoots
            )
            try synchronizeDirectory(
                at: receiptURL.deletingLastPathComponent(),
                trustedRoots: trustedRoots
            )
            return "The receipt quarantine was restored to \(receiptURL.path) without replacement."
        } catch {
            return "The receipt quarantine was preserved at \(quarantineURL.path) because no-replace restoration failed: \(error.localizedDescription)."
        }
    }

    nonisolated private static func migrationQuarantineURLs(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws -> [URL] {
        let prefix = ".\(databaseURL.lastPathComponent).sqlcipher-migration-quarantine-"
        return try migrationArtifactURLs(for: databaseURL, trustedRoots: trustedRoots).filter {
            $0.lastPathComponent.hasPrefix(prefix)
        }
    }

    nonisolated private static func recoverQuarantinedPlaintextPrimaryIfNeeded(
        for databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        let quarantines = try migrationQuarantineURLs(for: databaseURL, trustedRoots: trustedRoots)
        guard !quarantines.isEmpty else { return }
        guard quarantines.count == 1 else {
            throw DatabaseError.migrationFailed(
                "Multiple quarantined legacy archives require manual recovery; none were removed."
            )
        }
        guard try pathEntryMetadata(at: databaseURL, trustedRoots: trustedRoots) == nil else {
            throw DatabaseError.migrationFailed(
                "A quarantined legacy archive and a replacement source both exist; both were preserved."
            )
        }

        let quarantineURL = quarantines[0]
        do {
            try renameExclusively(from: quarantineURL, to: databaseURL, trustedRoots: trustedRoots)
            try synchronizeDirectory(
                at: databaseURL.deletingLastPathComponent(),
                trustedRoots: trustedRoots
            )
        } catch {
            throw DatabaseError.migrationFailed(
                "Could not restore the quarantined legacy archive without replacement; it remains recoverable as \(quarantineURL.lastPathComponent): \(error.localizedDescription)"
            )
        }
    }

    nonisolated private static func removeLockedPlaintextPrimary(
        at databaseURL: URL,
        expectedIdentity: FileIdentity,
        trustedRoots: TrustedPathScope
    ) throws {
        let directory = databaseURL.deletingLastPathComponent()
        let quarantineURL = directory.appendingPathComponent(
            ".\(databaseURL.lastPathComponent).sqlcipher-migration-quarantine-\(UUID().uuidString)"
        )

        do {
            try renameExclusively(from: databaseURL, to: quarantineURL, trustedRoots: trustedRoots)
            try synchronizeDirectory(at: directory, trustedRoots: trustedRoots)
        } catch {
            let recoveryDetail = restoreQuarantinedPlaintextPrimaryIfPossible(
                from: quarantineURL,
                to: databaseURL,
                trustedRoots: trustedRoots
            )
            throw DatabaseError.migrationFailed(
                "The legacy archive could not be quarantined safely; no unverified file was deleted. \(recoveryDetail) Error: \(error.localizedDescription)"
            )
        }

        let validationFailure: String?
        do {
            let quarantinedIdentity = try regularFileIdentity(at: quarantineURL, trustedRoots: trustedRoots)
            if quarantinedIdentity.device != expectedIdentity.device
                || quarantinedIdentity.inode != expectedIdentity.inode {
                validationFailure = "The source path was replaced with an inode that was not exported."
            } else if try pathEntryMetadata(at: databaseURL, trustedRoots: trustedRoots) != nil {
                validationFailure = "A new legacy archive appeared at the source path during migration."
            } else {
                validationFailure = nil
            }
        } catch {
            validationFailure = "The quarantined source identity could not be verified: \(error.localizedDescription)"
        }

        if let validationFailure {
            let recoveryDetail = restoreQuarantinedPlaintextPrimaryIfPossible(
                from: quarantineURL,
                to: databaseURL,
                trustedRoots: trustedRoots
            )
            throw DatabaseError.migrationFailed(
                "\(validationFailure) \(recoveryDetail) The migration remains pending."
            )
        }

        do {
            try unlinkTrustedRegularFile(
                at: quarantineURL,
                expectedIdentity: expectedIdentity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
        } catch {
            let recoveryDetail = restoreQuarantinedPlaintextPrimaryIfPossible(
                from: quarantineURL,
                to: databaseURL,
                trustedRoots: trustedRoots
            )
            throw DatabaseError.migrationFailed(
                "The verified legacy archive could not be removed. \(recoveryDetail) Error: \(error.localizedDescription)"
            )
        }
        try synchronizeDirectory(at: directory, trustedRoots: trustedRoots)

        // A new file can appear after quarantine even though the exported inode was removed
        // safely. Preserve that file and leave the receipt pending instead of claiming that the
        // source path is fully migrated.
        guard try pathEntryMetadata(at: databaseURL, trustedRoots: trustedRoots) == nil else {
            throw DatabaseError.migrationFailed(
                "A new legacy archive appeared after the exported source was removed; it was preserved and the migration remains pending."
            )
        }
    }

    nonisolated private static func restoreQuarantinedPlaintextPrimaryIfPossible(
        from quarantineURL: URL,
        to databaseURL: URL,
        trustedRoots: TrustedPathScope
    ) -> String {
        guard (try? pathEntryMetadata(at: quarantineURL, trustedRoots: trustedRoots)) != nil else {
            return "The quarantine path no longer exists; no other path was removed."
        }
        do {
            try renameExclusively(from: quarantineURL, to: databaseURL, trustedRoots: trustedRoots)
            try synchronizeDirectory(
                at: databaseURL.deletingLastPathComponent(),
                trustedRoots: trustedRoots
            )
            return "The quarantined file was restored to its original path without replacement."
        } catch {
            return "The quarantined file was preserved as \(quarantineURL.lastPathComponent) because no-replace restoration failed: \(error.localizedDescription)."
        }
    }

    nonisolated private static func renameExclusively(
        from sourceURL: URL,
        to destinationURL: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let sourceParent = try openTrustedPathParent(of: sourceURL, trustedRoots: trustedRoots),
              let destinationParent = try openTrustedPathParent(of: destinationURL, trustedRoots: trustedRoots) else {
            throw DatabaseError.migrationFailed("Could not open both trusted database parents for rename.")
        }
        defer {
            Darwin.close(sourceParent.descriptor)
            Darwin.close(destinationParent.descriptor)
        }
        let result: Int32 = sourceParent.leafName.withCString { sourceName in
            destinationParent.leafName.withCString { destinationName in
                Darwin.renameatx_np(
                    sourceParent.descriptor,
                    sourceName,
                    destinationParent.descriptor,
                    destinationName,
                    UInt32(RENAME_EXCL)
                )
            }
        }
        guard result == 0 else {
            throw DatabaseError.migrationFailed(
                "Could not rename \(sourceURL.lastPathComponent) without replacement: \(String(cString: strerror(errno)))"
            )
        }
    }

    nonisolated private static func exportPlaintextDatabase(
        from source: OpaquePointer,
        to encryptedURL: URL,
        key: Data,
        trustedRoots: TrustedPathScope
    ) throws {
        try exportEncryptedDatabase(
            from: source,
            to: encryptedURL,
            keyMaterial: .raw(key),
            trustedRoots: trustedRoots
        )
    }

    /// Exports one consistent SQLite snapshot into a separately keyed SQLCipher
    /// file. The destination must not exist. A failed export removes only the
    /// exact inode created by this call.
    nonisolated static func exportEncryptedDatabase(
        from source: OpaquePointer,
        to encryptedURL: URL,
        keyMaterial: KeyMaterial,
        trustedRoots: TrustedPathScope
    ) throws {
        let userVersion = try scalarInt64(on: source, sql: "PRAGMA user_version;")
        let applicationID = try scalarInt64(on: source, sql: "PRAGMA application_id;")
        try createSecureEmptyFile(at: encryptedURL, trustedRoots: trustedRoots)
        let createdState = try inspectPathState(at: encryptedURL, trustedRoots: trustedRoots)
        guard let createdIdentity = createdState.identity,
              createdIdentity.linkCount == 1 else {
            throw DatabaseError.encryptionFailed(
                "The portable archive destination was not created as one unique regular file."
            )
        }
        var exportSucceeded = false
        defer {
            if !exportSucceeded {
                try? unlinkTrustedRegularFile(
                    at: encryptedURL,
                    expectedIdentity: createdIdentity,
                    trustedRoots: trustedRoots
                )
            }
        }
        try attachEncryptedDatabase(
            at: encryptedURL,
            to: source,
            keyMaterial: keyMaterial,
            trustedRoots: trustedRoots
        )

        do {
            try execute(on: source, sql: "SELECT sqlcipher_export('encrypted');")
            try execute(on: source, sql: "PRAGMA encrypted.user_version = \(userVersion);")
            try execute(on: source, sql: "PRAGMA encrypted.application_id = \(applicationID);")
            try execute(on: source, sql: "DETACH DATABASE encrypted;")
        } catch {
            try? execute(on: source, sql: "DETACH DATABASE encrypted;")
            throw error
        }
        try verifyEncryptedDatabase(
            at: encryptedURL,
            keyMaterial: keyMaterial,
            trustedRoots: trustedRoots
        )
        try synchronizeFile(at: encryptedURL, trustedRoots: trustedRoots)
        exportSucceeded = true
    }

    /// Copies a keyed database through SQLite's online-backup API. Unlike
    /// `sqlcipher_export()`, the destination uses its own read/write connection,
    /// allowing the source connection to remain opened with SQLITE_OPEN_READONLY.
    /// SQLCipher decrypts pages through the source pager and encrypts them through
    /// the destination pager, so the two connections may use different keys.
    nonisolated private static func backupEncryptedDatabase(
        from source: OpaquePointer,
        to encryptedURL: URL,
        keyMaterial: KeyMaterial,
        expectedDestinationIdentity: FileIdentity? = nil,
        expectedDestinationSeedSHA256: String? = nil,
        trustedRoots: TrustedPathScope
    ) throws {
        try requireNoCanonicalDatabaseSidecars(
            for: encryptedURL,
            trustedRoots: trustedRoots
        )
        if let expectedDestinationIdentity {
            guard let expectedDestinationSeedSHA256 else {
                throw DatabaseError.encryptionFailed(
                    "The staged portable-recovery candidate lacks its ownership seed."
                )
            }
            try truncatePortableRestoreSeedCandidate(
                at: encryptedURL,
                expectedIdentity: expectedDestinationIdentity,
                expectedSeedSHA256: expectedDestinationSeedSHA256,
                trustedRoots: trustedRoots
            )
        } else {
            try createSecureEmptyFile(at: encryptedURL, trustedRoots: trustedRoots)
        }
        let createdState = try inspectPathState(at: encryptedURL, trustedRoots: trustedRoots)
        guard let createdIdentity = createdState.identity,
              createdIdentity.linkCount == 1,
              expectedDestinationIdentity == nil
                || createdIdentity == expectedDestinationIdentity else {
            throw DatabaseError.encryptionFailed(
                "The portable archive destination was not created as one unique regular file."
            )
        }
        var backupSucceeded = false
        defer {
            if !backupSucceeded {
                do {
                    try requireNoCanonicalDatabaseSidecars(
                        for: encryptedURL,
                        trustedRoots: trustedRoots
                    )
                    try unlinkTrustedRegularFile(
                        at: encryptedURL,
                        expectedIdentity: createdIdentity,
                        trustedRoots: trustedRoots
                    )
                } catch {}
            }
        }

        let destination = try openEncryptedDatabase(
            at: encryptedURL,
            keyMaterial: keyMaterial,
            createIfMissing: false,
            expectedPathState: createdState,
            reconcilePendingInPlaceMigrationArtifacts: false,
            trustedRoots: trustedRoots
        )
        var destinationIsClosed = false
        defer {
            if !destinationIsClosed {
                sqlite3_close(destination.handle)
            }
        }
        // This destination is a new, non-live candidate. Avoid rollback
        // sidecars while copying; a partial primary is safe to preserve on a
        // process crash and can never pass the verification gates below.
        try execute(on: destination.handle, sql: "PRAGMA journal_mode=OFF;")

        guard let backup = sqlite3_backup_init(
            destination.handle,
            "main",
            source,
            "main"
        ) else {
            throw DatabaseError.encryptionFailed(
                "Could not initialize the read-only portable archive copy: \(sqliteMessage(destination.handle))"
            )
        }
        let stepResult = sqlite3_backup_step(backup, -1)
        let finishResult = sqlite3_backup_finish(backup)
        guard stepResult == SQLITE_DONE, finishResult == SQLITE_OK else {
            throw DatabaseError.encryptionFailed(
                "Could not copy the read-only portable archive: \(sqliteMessage(destination.handle))"
            )
        }
        try execute(on: destination.handle, sql: "PRAGMA journal_mode=DELETE;")

        let closeResult = sqlite3_close_v2(destination.handle)
        destinationIsClosed = closeResult == SQLITE_OK
        guard closeResult == SQLITE_OK else {
            throw DatabaseError.encryptionFailed(
                "Could not close the restored archive candidate after copying it."
            )
        }
        try requirePathIdentity(
            at: encryptedURL,
            expected: createdIdentity,
            requireSingleLink: true,
            trustedRoots: trustedRoots
        )
        try verifyEncryptedDatabase(
            at: encryptedURL,
            keyMaterial: keyMaterial,
            trustedRoots: trustedRoots
        )
        try synchronizeFile(at: encryptedURL, trustedRoots: trustedRoots)
        backupSucceeded = true
    }

    nonisolated private static func attachEncryptedDatabase(
        at url: URL,
        to connection: OpaquePointer,
        keyMaterial: KeyMaterial,
        trustedRoots: TrustedPathScope
    ) throws {
        let sql = "ATTACH DATABASE ? AS encrypted KEY ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else {
            throw DatabaseError.migrationFailed("Could not prepare encrypted migration target: \(sqliteMessage(connection))")
        }
        defer { sqlite3_finalize(statement) }

        try bindTransientText(
            try sqliteNoFollowPath(for: url, trustedRoots: trustedRoots),
            to: statement,
            index: 1,
            connection: connection
        )
        try bindTransientText(
            try sqlCipherKeyBinding(for: keyMaterial),
            to: statement,
            index: 2,
            connection: connection
        )
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.migrationFailed("Could not attach encrypted migration target: \(sqliteMessage(connection))")
        }
    }

    nonisolated private static func applyKey(
        _ keyMaterial: KeyMaterial,
        to connection: OpaquePointer
    ) throws {
        let keyBytes: [UInt8]
        switch keyMaterial {
        case .raw(let key):
            guard key.count == 32 else {
                throw DatabaseError.encryptionFailed("The database key must contain exactly 256 bits.")
            }
            keyBytes = Array(rawKeyLiteral(for: key).utf8)
        case .passphrase(let passphrase):
            guard !passphrase.isEmpty, !passphrase.utf8.contains(0) else {
                throw DatabaseError.encryptionFailed("The portable archive passphrase is invalid.")
            }
            keyBytes = Array(passphrase.utf8)
        }
        let result = keyBytes.withUnsafeBytes { buffer in
            sqlite3_key(connection, buffer.baseAddress, Int32(buffer.count))
        }
        guard result == SQLITE_OK else {
            throw DatabaseError.encryptionFailed("sqlite3_key failed: \(sqliteMessage(connection))")
        }
    }

    nonisolated private static func requireCipherVersion(on connection: OpaquePointer) throws -> String {
        let version = try scalarText(on: connection, sql: "PRAGMA cipher_version;")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !version.isEmpty else {
            throw DatabaseError.encryptionFailed("The linked SQLite implementation does not report a SQLCipher version.")
        }
        return version
    }

    nonisolated private static func requireCipherIntegrity(on connection: OpaquePointer) throws {
        let sql = "PRAGMA cipher_integrity_check;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else {
            throw DatabaseError.encryptionFailed("Could not start SQLCipher integrity verification: \(sqliteMessage(connection))")
        }
        defer { sqlite3_finalize(statement) }

        let result = sqlite3_step(statement)
        switch result {
        case SQLITE_DONE:
            return
        case SQLITE_ROW:
            let detail = sqlite3_column_text(statement, 0).map { String(cString: $0) } ?? "unknown page error"
            throw DatabaseError.encryptionFailed("SQLCipher integrity check failed: \(detail)")
        default:
            throw DatabaseError.encryptionFailed("SQLCipher integrity check could not complete: \(sqliteMessage(connection))")
        }
    }

    nonisolated private static func scalarText(on connection: OpaquePointer, sql: String) throws -> String {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else {
            throw DatabaseError.encryptionFailed("SQLCipher query failed: \(sqliteMessage(connection))")
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let value = sqlite3_column_text(statement, 0)
        else {
            throw DatabaseError.encryptionFailed("SQLCipher query returned no value: \(sql)")
        }
        return String(cString: value)
    }

    nonisolated private static func scalarInt64(on connection: OpaquePointer, sql: String) throws -> Int64 {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else {
            throw DatabaseError.encryptionFailed("SQLCipher query failed: \(sqliteMessage(connection))")
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw DatabaseError.encryptionFailed("SQLCipher query returned no value: \(sql)")
        }
        return sqlite3_column_int64(statement, 0)
    }

    nonisolated private static func execute(on connection: OpaquePointer, sql: String) throws {
        guard sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK else {
            throw DatabaseError.migrationFailed("Migration SQL failed: \(sqliteMessage(connection)) | SQL: \(sql)")
        }
    }

    /// Cleanup must not issue ROLLBACK after SQLite has already returned to autocommit mode.
    /// Besides being invalid, that secondary error can obscure the migration failure that caused
    /// the cleanup path to run.
    nonisolated private static func rollbackIfTransactionActive(on connection: OpaquePointer) {
        guard sqlite3_get_autocommit(connection) == 0 else { return }
        _ = sqlite3_exec(connection, "ROLLBACK;", nil, nil, nil)
    }

    nonisolated private static func bindTransientText(
        _ value: String,
        to statement: OpaquePointer?,
        index: Int32,
        connection: OpaquePointer
    ) throws {
        let bytes = Array(value.utf8CString)
        let byteCount = bytes.count - 1
        guard byteCount <= Int(Int32.max) else {
            throw DatabaseError.migrationFailed("A migration binding is too large.")
        }
        let result = bytes.withUnsafeBufferPointer { buffer in
            ChronicleSQLiteBindTransientText(statement, index, buffer.baseAddress, Int32(byteCount))
        }
        guard result == SQLITE_OK else {
            throw DatabaseError.migrationFailed("Could not bind migration data: \(sqliteMessage(connection))")
        }
    }

    nonisolated private static func sqlCipherKeyBinding(
        for keyMaterial: KeyMaterial
    ) throws -> String {
        switch keyMaterial {
        case .raw(let key):
            guard key.count == 32 else {
                throw DatabaseError.encryptionFailed("The database key must contain exactly 256 bits.")
            }
            return rawKeyLiteral(for: key)
        case .passphrase(let passphrase):
            guard !passphrase.isEmpty, !passphrase.utf8.contains(0) else {
                throw DatabaseError.encryptionFailed("The portable archive passphrase is invalid.")
            }
            return passphrase
        }
    }

    nonisolated private static func rawKeyLiteral(for key: Data) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var bytes = [UInt8]()
        bytes.reserveCapacity(3 + key.count * 2)
        bytes.append(contentsOf: [0x78, 0x27])
        for byte in key {
            bytes.append(digits[Int(byte >> 4)])
            bytes.append(digits[Int(byte & 0x0F)])
        }
        bytes.append(0x27)
        return String(decoding: bytes, as: UTF8.self)
    }

    nonisolated private static func setOwnerOnlyPermissions(
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let parent = try openTrustedPathParent(of: url, trustedRoots: trustedRoots) else {
            throw DatabaseError.migrationFailed("The secure database-file parent does not exist.")
        }
        defer { Darwin.close(parent.descriptor) }
        let descriptor = parent.leafName.withCString { name in
            Darwin.openat(parent.descriptor, name, O_WRONLY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard descriptor >= 0 else {
            throw trustedPathError("open a database file for permission hardening")
        }
        defer { Darwin.close(descriptor) }
        guard Darwin.fchmod(descriptor, S_IRUSR | S_IWUSR) == 0 else {
            throw trustedPathError("secure a database file")
        }
    }

    nonisolated private static func createSecureEmptyFile(
        at url: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let parent = try openTrustedPathParent(of: url, trustedRoots: trustedRoots) else {
            throw DatabaseError.migrationFailed("The encrypted migration-target parent does not exist.")
        }
        defer { Darwin.close(parent.descriptor) }
        let descriptor = parent.leafName.withCString { name -> Int32 in
            Darwin.openat(
                parent.descriptor,
                name,
                O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC,
                S_IRUSR | S_IWUSR
            )
        }
        guard descriptor >= 0 else {
            let detail = String(cString: strerror(errno))
            throw DatabaseError.migrationFailed("Could not create the encrypted migration target: \(detail)")
        }
        var createdMetadata = stat()
        guard Darwin.fstat(descriptor, &createdMetadata) == 0,
              createdMetadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              createdMetadata.st_nlink == 1 else {
            let detail = String(cString: strerror(errno))
            Darwin.close(descriptor)
            throw DatabaseError.migrationFailed(
                "Could not bind the encrypted migration target identity: \(detail)"
            )
        }
        let createdIdentity = identity(from: createdMetadata)
        do {
            try requirePathIdentity(
                at: url,
                expected: createdIdentity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
        } catch {
            Darwin.close(descriptor)
            throw error
        }
        guard Darwin.close(descriptor) == 0 else {
            let detail = String(cString: strerror(errno))
            try? unlinkTrustedRegularFile(
                at: url,
                expectedIdentity: createdIdentity,
                requireSingleLink: true,
                trustedRoots: trustedRoots
            )
            throw DatabaseError.migrationFailed("Could not secure the encrypted migration target: \(detail)")
        }
    }

    nonisolated private static func copyRegularFile(
        from sourceURL: URL,
        to destinationURL: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let sourceParent = try openTrustedPathParent(of: sourceURL, trustedRoots: trustedRoots),
              let destinationParent = try openTrustedPathParent(of: destinationURL, trustedRoots: trustedRoots) else {
            throw DatabaseError.migrationFailed("Could not open both trusted parents for the plaintext backup.")
        }
        defer {
            Darwin.close(sourceParent.descriptor)
            Darwin.close(destinationParent.descriptor)
        }
        let source = sourceParent.leafName.withCString { name in
            Darwin.openat(sourceParent.descriptor, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard source >= 0 else { throw trustedPathError("open the plaintext backup source") }
        defer { Darwin.close(source) }
        var sourceMetadata = stat()
        guard Darwin.fstat(source, &sourceMetadata) == 0,
              sourceMetadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              sourceMetadata.st_dev == sourceParent.device,
              sourceMetadata.st_nlink == 1 else {
            throw DatabaseError.migrationFailed("The plaintext backup source is not a trusted regular file.")
        }

        let destination = destinationParent.leafName.withCString { name in
            Darwin.openat(
                destinationParent.descriptor,
                name,
                O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC,
                S_IRUSR | S_IWUSR
            )
        }
        guard destination >= 0 else { throw trustedPathError("create the plaintext recovery backup") }
        var destinationMetadata = stat()
        guard Darwin.fstat(destination, &destinationMetadata) == 0,
              destinationMetadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              destinationMetadata.st_nlink == 1 else {
            Darwin.close(destination)
            throw DatabaseError.migrationFailed(
                "The plaintext recovery backup is not a unique regular file."
            )
        }
        let destinationIdentity = identity(from: destinationMetadata)
        var completed = false
        defer {
            Darwin.close(destination)
            if !completed,
               let current = try? trustedEntryMetadata(
                   parentDescriptor: destinationParent.descriptor,
                   leafName: destinationParent.leafName
               ),
               identity(from: current) == destinationIdentity {
                _ = destinationParent.leafName.withCString { name in
                    Darwin.unlinkat(destinationParent.descriptor, name, 0)
                }
            }
        }

        var buffer = [UInt8](repeating: 0, count: 64 * 1_024)
        while true {
            let count = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(source, bytes.baseAddress, bytes.count)
            }
            if count == 0 { break }
            if count < 0 {
                if errno == EINTR { continue }
                throw trustedPathError("read the plaintext backup source")
            }
            try buffer.withUnsafeBytes { bytes in
                try writeAll(
                    descriptor: destination,
                    baseAddress: bytes.baseAddress,
                    count: count
                )
            }
        }
        guard Darwin.fsync(destination) == 0 else {
            throw trustedPathError("synchronize the plaintext recovery backup")
        }
        var completedSource = stat()
        var completedDestination = stat()
        guard Darwin.fstat(source, &completedSource) == 0,
              completedSource.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              completedSource.st_dev == sourceMetadata.st_dev,
              completedSource.st_ino == sourceMetadata.st_ino,
              completedSource.st_nlink == 1,
              Darwin.fstat(destination, &completedDestination) == 0,
              identity(from: completedDestination) == destinationIdentity,
              let namedDestination = try trustedEntryMetadata(
                  parentDescriptor: destinationParent.descriptor,
                  leafName: destinationParent.leafName
              ),
              identity(from: namedDestination) == destinationIdentity else {
            throw DatabaseError.migrationFailed(
                "The plaintext source or recovery backup changed during copy."
            )
        }
        completed = true
    }

    nonisolated private static func readTrustedRegularFile(
        at url: URL,
        maximumSize: Int,
        trustedRoots: TrustedPathScope
    ) throws -> Data {
        guard let parent = try openTrustedPathParent(of: url, trustedRoots: trustedRoots) else {
            throw DatabaseError.migrationFailed("The trusted database file parent does not exist.")
        }
        defer { Darwin.close(parent.descriptor) }
        let descriptor = parent.leafName.withCString { name in
            Darwin.openat(parent.descriptor, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard descriptor >= 0 else { throw trustedPathError("open a trusted database file") }
        defer { Darwin.close(descriptor) }
        var metadata = stat()
        guard Darwin.fstat(descriptor, &metadata) == 0,
              metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              metadata.st_dev == parent.device,
              metadata.st_size >= 0,
              metadata.st_size <= Int64(maximumSize) else {
            throw DatabaseError.migrationFailed("The trusted database file has an unsafe type or size.")
        }
        var data = Data()
        data.reserveCapacity(Int(metadata.st_size))
        var buffer = [UInt8](repeating: 0, count: 64 * 1_024)
        while true {
            let count = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(descriptor, bytes.baseAddress, bytes.count)
            }
            if count == 0 { return data }
            if count < 0 {
                if errno == EINTR { continue }
                throw trustedPathError("read a trusted database file")
            }
            guard data.count <= maximumSize - count else {
                throw DatabaseError.migrationFailed("The trusted database file exceeded its size limit while reading.")
            }
            data.append(contentsOf: buffer.prefix(count))
        }
    }

    nonisolated private static func writeTrustedFileExclusively(
        _ data: Data,
        to url: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let parent = try openTrustedPathParent(of: url, trustedRoots: trustedRoots) else {
            throw DatabaseError.migrationFailed("The trusted database-file parent does not exist.")
        }
        defer { Darwin.close(parent.descriptor) }
        // Receipt leaves are already dot-prefixed. Adding another dot produced legacy
        // `..activity...write-UUID` crash remnants that older scans did not recognize.
        let temporaryName = "\(parent.leafName).write-\(UUID().uuidString)"
        let descriptor = temporaryName.withCString { name in
            Darwin.openat(
                parent.descriptor,
                name,
                O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC,
                S_IRUSR | S_IWUSR
            )
        }
        guard descriptor >= 0 else { throw trustedPathError("create a trusted database metadata file") }
        var installed = false
        defer {
            Darwin.close(descriptor)
            if !installed {
                _ = temporaryName.withCString { name in
                    Darwin.unlinkat(parent.descriptor, name, 0)
                }
            }
        }
        try data.withUnsafeBytes { bytes in
            try writeAll(
                descriptor: descriptor,
                baseAddress: bytes.baseAddress,
                count: bytes.count
            )
        }
        guard Darwin.fsync(descriptor) == 0 else {
            throw trustedPathError("synchronize a trusted database metadata file")
        }
        let result = temporaryName.withCString { temporary in
            parent.leafName.withCString { destination in
                Darwin.renameatx_np(
                    parent.descriptor,
                    temporary,
                    parent.descriptor,
                    destination,
                    UInt32(RENAME_EXCL)
                )
            }
        }
        guard result == 0 else {
            throw trustedPathError("install a trusted database metadata file")
        }
        installed = true
    }

    nonisolated private static func unlinkTrustedRegularFile(
        at url: URL,
        expectedIdentity: FileIdentity,
        requireSingleLink: Bool = false,
        trustedRoots: TrustedPathScope
    ) throws {
        guard let parent = try openTrustedPathParent(of: url, trustedRoots: trustedRoots),
              let metadata = try trustedEntryMetadata(
                parentDescriptor: parent.descriptor,
                leafName: parent.leafName
              ) else {
            throw DatabaseError.migrationFailed("The verified database file disappeared before unlink.")
        }
        defer { Darwin.close(parent.descriptor) }
        guard metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              UInt64(metadata.st_dev) == expectedIdentity.device,
              UInt64(metadata.st_ino) == expectedIdentity.inode,
              (!requireSingleLink || UInt64(metadata.st_nlink) == 1) else {
            throw DatabaseError.migrationFailed("The verified database file changed before unlink.")
        }
        let result = parent.leafName.withCString { name in
            Darwin.unlinkat(parent.descriptor, name, 0)
        }
        guard result == 0 else { throw trustedPathError("unlink a verified database file") }
    }

    nonisolated private static func writeAll(
        descriptor: Int32,
        baseAddress: UnsafeRawPointer?,
        count: Int
    ) throws {
        var offset = 0
        while offset < count {
            let written = Darwin.write(
                descriptor,
                baseAddress?.advanced(by: offset),
                count - offset
            )
            if written < 0 {
                if errno == EINTR { continue }
                throw trustedPathError("write a trusted database file")
            }
            guard written > 0 else {
                throw DatabaseError.migrationFailed("Writing a trusted database file made no progress.")
            }
            offset += written
        }
    }

    nonisolated private static func readAll(
        descriptor: Int32,
        maximumSize: Int
    ) throws -> Data {
        guard maximumSize >= 0 else {
            throw DatabaseError.migrationFailed(
                "The trusted file read limit is invalid."
            )
        }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: min(64 * 1_024, max(1, maximumSize)))
        while true {
            let count = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(descriptor, bytes.baseAddress, bytes.count)
            }
            if count == 0 { return data }
            if count < 0 {
                if errno == EINTR { continue }
                throw trustedPathError("read a trusted file")
            }
            guard data.count <= maximumSize - count else {
                throw DatabaseError.migrationFailed(
                    "The trusted file exceeded its bounded read limit."
                )
            }
            data.append(contentsOf: buffer.prefix(count))
        }
    }

    nonisolated private static func trustedDirectoryEntryNames(descriptor: Int32) throws -> [String] {
        let enumerationDescriptor = Darwin.openat(
            descriptor,
            ".",
            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        )
        guard enumerationDescriptor >= 0 else {
            throw trustedPathError("open a trusted database directory for enumeration")
        }
        guard let directory = Darwin.fdopendir(enumerationDescriptor) else {
            let errorCode = errno
            Darwin.close(enumerationDescriptor)
            throw trustedPathError("enumerate a trusted database directory", code: errorCode)
        }
        defer { Darwin.closedir(directory) }
        var names: [String] = []
        errno = 0
        while let entry = Darwin.readdir(directory) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) {
                    String(cString: $0)
                }
            }
            if name != "." && name != ".." { names.append(name) }
        }
        let errorCode = errno
        guard errorCode == 0 else {
            throw trustedPathError("enumerate a trusted database directory", code: errorCode)
        }
        return names
    }

    nonisolated private static func copyTrustedDirectoryContents(
        sourceDescriptor: Int32,
        destinationDescriptor: Int32,
        sourceRootDevice: dev_t,
        destinationRootDevice: dev_t,
        excludedNames: Set<String>,
        excludedPrefixes: [String],
        beforeSupportFileInstall: ((String) throws -> Void)?,
        afterSupportSubdirectoryCopy: ((String) throws -> Void)?
    ) throws {
        for name in try trustedDirectoryEntryNames(descriptor: sourceDescriptor) {
            if excludedNames.contains(name) || excludedPrefixes.contains(where: name.hasPrefix) {
                continue
            }
            guard let sourceMetadata = try trustedEntryMetadata(
                parentDescriptor: sourceDescriptor,
                leafName: name
            ) else {
                throw DatabaseError.migrationFailed("A legacy support-data entry disappeared during copy.")
            }
            let fileType = sourceMetadata.st_mode & mode_t(S_IFMT)
            switch fileType {
            case mode_t(S_IFREG):
                try copyTrustedRegularSupportFileIfMissing(
                    named: name,
                    sourceDescriptor: sourceDescriptor,
                    destinationDescriptor: destinationDescriptor,
                    expectedSource: sourceMetadata,
                    sourceRootDevice: sourceRootDevice,
                    destinationRootDevice: destinationRootDevice,
                    beforeInstall: beforeSupportFileInstall
                )
            case mode_t(S_IFDIR):
                try copyTrustedSupportSubdirectory(
                    named: name,
                    sourceDescriptor: sourceDescriptor,
                    destinationDescriptor: destinationDescriptor,
                    expectedSource: sourceMetadata,
                    sourceRootDevice: sourceRootDevice,
                    destinationRootDevice: destinationRootDevice,
                    beforeSupportFileInstall: beforeSupportFileInstall,
                    afterSupportSubdirectoryCopy: afterSupportSubdirectoryCopy
                )
            default:
                // Symlinks and special files are never followed or reproduced.
                continue
            }
        }
        guard Darwin.fsync(destinationDescriptor) == 0 else {
            throw trustedPathError("synchronize copied Chronicle support data")
        }
    }

    nonisolated private static func copyTrustedSupportSubdirectory(
        named name: String,
        sourceDescriptor: Int32,
        destinationDescriptor: Int32,
        expectedSource: stat,
        sourceRootDevice: dev_t,
        destinationRootDevice: dev_t,
        beforeSupportFileInstall: ((String) throws -> Void)?,
        afterSupportSubdirectoryCopy: ((String) throws -> Void)?
    ) throws {
        guard expectedSource.st_dev == sourceRootDevice else {
            throw DatabaseError.migrationFailed(
                "Refusing to cross a mounted filesystem while copying legacy support data."
            )
        }
        let sourceChild = name.withCString { entryName in
            Darwin.openat(
                sourceDescriptor,
                entryName,
                O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
            )
        }
        guard sourceChild >= 0 else {
            throw trustedPathError("open a legacy support-data directory")
        }
        defer { Darwin.close(sourceChild) }
        var openedSource = stat()
        guard Darwin.fstat(sourceChild, &openedSource) == 0,
              openedSource.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              openedSource.st_dev == expectedSource.st_dev,
              openedSource.st_ino == expectedSource.st_ino else {
            throw DatabaseError.migrationFailed(
                "A legacy support-data directory changed while it was being opened."
            )
        }

        var destinationMetadata = try trustedEntryMetadata(
            parentDescriptor: destinationDescriptor,
            leafName: name
        )
        if destinationMetadata == nil {
            let result = name.withCString { entryName in
                Darwin.mkdirat(destinationDescriptor, entryName, S_IRWXU)
            }
            if result != 0, errno != EEXIST {
                throw trustedPathError("create a copied Chronicle support-data directory")
            }
            destinationMetadata = try trustedEntryMetadata(
                parentDescriptor: destinationDescriptor,
                leafName: name
            )
        }
        guard let expectedDestination = destinationMetadata else {
            throw DatabaseError.migrationFailed(
                "A copied Chronicle support-data directory disappeared during creation."
            )
        }
        let destinationType = expectedDestination.st_mode & mode_t(S_IFMT)
        guard destinationType == mode_t(S_IFDIR) else {
            // Preserve any existing destination file or symlink without following it.
            return
        }
        guard expectedDestination.st_dev == destinationRootDevice else {
            throw DatabaseError.migrationFailed(
                "Refusing to cross a mounted filesystem while merging Chronicle support data."
            )
        }

        let destinationChild = name.withCString { entryName in
            Darwin.openat(
                destinationDescriptor,
                entryName,
                O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
            )
        }
        guard destinationChild >= 0 else {
            throw trustedPathError("open a copied Chronicle support-data directory")
        }
        defer { Darwin.close(destinationChild) }
        var openedDestination = stat()
        guard Darwin.fstat(destinationChild, &openedDestination) == 0,
              openedDestination.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              openedDestination.st_dev == expectedDestination.st_dev,
              openedDestination.st_ino == expectedDestination.st_ino else {
            throw DatabaseError.migrationFailed(
                "A Chronicle support-data destination changed while it was being opened."
            )
        }

        try copyTrustedDirectoryContents(
            sourceDescriptor: sourceChild,
            destinationDescriptor: destinationChild,
            sourceRootDevice: sourceRootDevice,
            destinationRootDevice: destinationRootDevice,
            excludedNames: [],
            excludedPrefixes: [],
            beforeSupportFileInstall: beforeSupportFileInstall,
            afterSupportSubdirectoryCopy: afterSupportSubdirectoryCopy
        )
        try afterSupportSubdirectoryCopy?(name)
        guard let currentSource = try trustedEntryMetadata(
            parentDescriptor: sourceDescriptor,
            leafName: name
        ), currentSource.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
           currentSource.st_dev == openedSource.st_dev,
           currentSource.st_ino == openedSource.st_ino,
           let currentDestination = try trustedEntryMetadata(
               parentDescriptor: destinationDescriptor,
               leafName: name
           ), currentDestination.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
           currentDestination.st_dev == openedDestination.st_dev,
           currentDestination.st_ino == openedDestination.st_ino else {
            throw DatabaseError.migrationFailed(
                "A nested Chronicle support-data directory changed during recursive copy."
            )
        }
    }

    nonisolated private static func copyTrustedRegularSupportFileIfMissing(
        named name: String,
        sourceDescriptor: Int32,
        destinationDescriptor: Int32,
        expectedSource: stat,
        sourceRootDevice: dev_t,
        destinationRootDevice: dev_t,
        beforeInstall: ((String) throws -> Void)?
    ) throws {
        guard expectedSource.st_dev == sourceRootDevice else {
            throw DatabaseError.migrationFailed(
                "Refusing to copy a legacy support file from a mounted filesystem."
            )
        }
        if try trustedEntryMetadata(parentDescriptor: destinationDescriptor, leafName: name) != nil {
            return
        }

        let source = name.withCString { entryName in
            Darwin.openat(sourceDescriptor, entryName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard source >= 0 else { throw trustedPathError("open a legacy support file") }
        defer { Darwin.close(source) }
        var openedSource = stat()
        guard Darwin.fstat(source, &openedSource) == 0,
              openedSource.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              openedSource.st_dev == expectedSource.st_dev,
              openedSource.st_ino == expectedSource.st_ino else {
            throw DatabaseError.migrationFailed(
                "A legacy support file changed while it was being opened."
            )
        }

        let temporaryName = ".chronicle-support-copy-\(UUID().uuidString)"
        let destination = temporaryName.withCString { entryName in
            Darwin.openat(
                destinationDescriptor,
                entryName,
                O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC,
                S_IRUSR | S_IWUSR
            )
        }
        guard destination >= 0 else {
            throw trustedPathError("create a temporary Chronicle support file")
        }
        var installed = false
        var copiedDestinationIdentity: FileIdentity?
        defer {
            Darwin.close(destination)
            if !installed, let copiedDestinationIdentity,
               let current = try? trustedEntryMetadata(
                   parentDescriptor: destinationDescriptor,
                   leafName: temporaryName
               ),
               identity(from: current) == copiedDestinationIdentity {
                _ = temporaryName.withCString { entryName in
                    Darwin.unlinkat(destinationDescriptor, entryName, 0)
                }
            }
        }
        var openedDestination = stat()
        guard Darwin.fstat(destination, &openedDestination) == 0,
              openedDestination.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              openedDestination.st_dev == destinationRootDevice else {
            throw DatabaseError.migrationFailed(
                "The temporary Chronicle support file has an unsafe type or filesystem."
            )
        }
        copiedDestinationIdentity = identity(from: openedDestination)

        var buffer = [UInt8](repeating: 0, count: 64 * 1_024)
        while true {
            let count = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(source, bytes.baseAddress, bytes.count)
            }
            if count == 0 { break }
            if count < 0 {
                if errno == EINTR { continue }
                throw trustedPathError("read a legacy support file")
            }
            try buffer.withUnsafeBytes { bytes in
                try writeAll(
                    descriptor: destination,
                    baseAddress: bytes.baseAddress,
                    count: count
                )
            }
        }
        guard Darwin.fsync(destination) == 0 else {
            throw trustedPathError("synchronize a copied Chronicle support file")
        }
        try beforeInstall?(name)
        var synchronizedDestination = stat()
        guard Darwin.fstat(destination, &synchronizedDestination) == 0,
              synchronizedDestination.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              identity(from: synchronizedDestination) == copiedDestinationIdentity,
              let namedTemporary = try trustedEntryMetadata(
                  parentDescriptor: destinationDescriptor,
                  leafName: temporaryName
              ),
              namedTemporary.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              identity(from: namedTemporary) == copiedDestinationIdentity else {
            throw DatabaseError.migrationFailed(
                "The copied support-file pathname changed before installation."
            )
        }
        let renameResult = temporaryName.withCString { temporary in
            name.withCString { finalName in
                Darwin.renameatx_np(
                    destinationDescriptor,
                    temporary,
                    destinationDescriptor,
                    finalName,
                    UInt32(RENAME_EXCL)
                )
            }
        }
        if renameResult != 0, errno == EEXIST {
            return
        }
        guard renameResult == 0 else {
            throw trustedPathError("install a copied Chronicle support file")
        }
        guard let installedMetadata = try trustedEntryMetadata(
            parentDescriptor: destinationDescriptor,
            leafName: name
        ), installedMetadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
           identity(from: installedMetadata) == copiedDestinationIdentity else {
            throw DatabaseError.migrationFailed(
                "The installed Chronicle support file is not the copied descriptor inode."
            )
        }
        installed = true
    }

    nonisolated private static func removeSidecars(
        for url: URL,
        trustedRoots: TrustedPathScope
    ) throws {
        for suffix in ["-wal", "-shm", "-journal"] {
            let sidecarURL = URL(fileURLWithPath: url.path + suffix)
            try removeFileIfPresent(at: sidecarURL, trustedRoots: trustedRoots)
        }
    }

    /// Installs a verified candidate without ever overwriting an unverified leaf. For an existing
    /// destination, the current leaf is first moved to a unique quarantine with RENAME_EXCL; its
    /// identity is checked *after* that atomic move. A racing replacement is restored/preserved,
    /// while a racing creation at the now-empty destination makes the candidate install fail.
    nonisolated private static func conditionallyInstallVerifiedFile(
        at destinationURL: URL,
        with sourceURL: URL,
        expectedSourceIdentity: FileIdentity,
        expectedDestinationIdentity: FileIdentity?,
        atomicallySwapExistingDestination: Bool = false,
        afterDestinationQuarantineBeforeInstall: (() throws -> Void)? = nil,
        trustedRoots: TrustedPathScope
    ) throws -> ConditionalInstallResult {
        guard let sourceParent = try openTrustedPathParent(of: sourceURL, trustedRoots: trustedRoots),
              let destinationParent = try openTrustedPathParent(of: destinationURL, trustedRoots: trustedRoots) else {
            throw DatabaseError.migrationFailed("Could not open both trusted database parents for installation.")
        }
        defer {
            Darwin.close(sourceParent.descriptor)
            Darwin.close(destinationParent.descriptor)
        }

        func namedIdentity(parent: Int32, leaf: String) throws -> FileIdentity? {
            guard let metadata = try trustedEntryMetadata(
                parentDescriptor: parent,
                leafName: leaf
            ) else { return nil }
            guard metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
                throw DatabaseError.migrationFailed(
                    "A conditional database-install leaf is not a regular file."
                )
            }
            return identity(from: metadata)
        }

        func renameExclusive(
            sourceParentDescriptor: Int32,
            sourceName: String,
            destinationParentDescriptor: Int32,
            destinationName: String
        ) -> Int32 {
            sourceName.withCString { source in
                destinationName.withCString { destination in
                    Darwin.renameatx_np(
                        sourceParentDescriptor,
                        source,
                        destinationParentDescriptor,
                        destination,
                        UInt32(RENAME_EXCL)
                    )
                }
            }
        }

        guard try namedIdentity(
            parent: sourceParent.descriptor,
            leaf: sourceParent.leafName
        ) == expectedSourceIdentity else {
            throw DatabaseError.migrationFailed(
                "The verified encrypted candidate changed before conditional installation."
            )
        }

        guard let expectedDestinationIdentity else {
            guard try namedIdentity(
                parent: destinationParent.descriptor,
                leaf: destinationParent.leafName
            ) == nil else {
                throw DatabaseError.migrationFailed(
                    "A database destination appeared after its absence was verified."
                )
            }
            let installResult = renameExclusive(
                sourceParentDescriptor: sourceParent.descriptor,
                sourceName: sourceParent.leafName,
                destinationParentDescriptor: destinationParent.descriptor,
                destinationName: destinationParent.leafName
            )
            guard installResult == 0 else {
                throw DatabaseError.migrationFailed(
                    "Could not install the encrypted database without replacement: \(String(cString: strerror(errno)))"
                )
            }
            guard try namedIdentity(
                parent: destinationParent.descriptor,
                leaf: destinationParent.leafName
            ) == expectedSourceIdentity else {
                throw DatabaseError.migrationFailed(
                    "The newly installed encrypted database is not the verified candidate inode."
                )
            }
            return ConditionalInstallResult(displacedURL: nil, displacedIdentity: nil)
        }

        if atomicallySwapExistingDestination {
            guard sourceParent.device == destinationParent.device,
                  sourceParent.inode == destinationParent.inode else {
                throw DatabaseError.migrationFailed(
                    "An in-place database install requires candidate and canonical leaves in the same directory."
                )
            }
            guard try namedIdentity(
                parent: destinationParent.descriptor,
                leaf: destinationParent.leafName
            ) == expectedDestinationIdentity else {
                throw DatabaseError.migrationFailed(
                    "The destination inode changed before the atomic database swap."
                )
            }

            let swapResult = sourceParent.leafName.withCString { source in
                destinationParent.leafName.withCString { destination in
                    Darwin.renameatx_np(
                        sourceParent.descriptor,
                        source,
                        destinationParent.descriptor,
                        destination,
                        UInt32(RENAME_SWAP)
                    )
                }
            }
            guard swapResult == 0 else {
                throw DatabaseError.migrationFailed(
                    "Could not atomically exchange the live archive and verified candidate: \(String(cString: strerror(errno)))"
                )
            }

            // RENAME_SWAP is the single commit point: neither crash outcome can leave the
            // canonical name absent. Prove both sides and make that namespace transition durable
            // before exposing the post-swap crash seam.
            guard try namedIdentity(
                parent: destinationParent.descriptor,
                leaf: destinationParent.leafName
            ) == expectedSourceIdentity,
            try namedIdentity(
                parent: sourceParent.descriptor,
                leaf: sourceParent.leafName
            ) == expectedDestinationIdentity else {
                throw DatabaseError.migrationFailed(
                    "The atomic database swap did not preserve both verified inodes."
                )
            }
            guard Darwin.fsync(destinationParent.descriptor) == 0 else {
                throw trustedPathError("synchronize the atomic in-place database swap")
            }
            try afterDestinationQuarantineBeforeInstall?()
            return ConditionalInstallResult(
                displacedURL: sourceURL,
                displacedIdentity: expectedDestinationIdentity
            )
        }

        let quarantineName = ".\(destinationParent.leafName).sqlcipher-migration-install-quarantine-\(UUID().uuidString)"
        let quarantineURL = destinationURL.deletingLastPathComponent()
            .appendingPathComponent(quarantineName)

        let quarantineResult = renameExclusive(
            sourceParentDescriptor: destinationParent.descriptor,
            sourceName: destinationParent.leafName,
            destinationParentDescriptor: destinationParent.descriptor,
            destinationName: quarantineName
        )
        guard quarantineResult == 0 else {
            throw DatabaseError.migrationFailed(
                "Could not conditionally quarantine the existing database: \(String(cString: strerror(errno)))"
            )
        }

        func restoreQuarantineIfDestinationAbsent() -> String {
            do {
                guard try namedIdentity(
                    parent: destinationParent.descriptor,
                    leaf: destinationParent.leafName
                ) == nil else {
                    return "The quarantined leaf was preserved because another destination exists."
                }
                let restored = renameExclusive(
                    sourceParentDescriptor: destinationParent.descriptor,
                    sourceName: quarantineName,
                    destinationParentDescriptor: destinationParent.descriptor,
                    destinationName: destinationParent.leafName
                )
                if restored == 0 {
                    return "The quarantined leaf was restored without replacement."
                }
                return "The quarantined leaf remains recoverable because restoration failed: \(String(cString: strerror(errno)))."
            } catch {
                return "The quarantined leaf remains recoverable because restoration could not be verified: \(error.localizedDescription)."
            }
        }

        guard try namedIdentity(
            parent: destinationParent.descriptor,
            leaf: quarantineName
        ) == expectedDestinationIdentity else {
            let recovery = restoreQuarantineIfDestinationAbsent()
            throw DatabaseError.migrationFailed(
                "The destination inode changed at the conditional install boundary. \(recovery)"
            )
        }
        guard try namedIdentity(
            parent: sourceParent.descriptor,
            leaf: sourceParent.leafName
        ) == expectedSourceIdentity else {
            let recovery = restoreQuarantineIfDestinationAbsent()
            throw DatabaseError.migrationFailed(
                "The encrypted candidate changed at the conditional install boundary. \(recovery)"
            )
        }

        try afterDestinationQuarantineBeforeInstall?()

        let installResult = renameExclusive(
            sourceParentDescriptor: sourceParent.descriptor,
            sourceName: sourceParent.leafName,
            destinationParentDescriptor: destinationParent.descriptor,
            destinationName: destinationParent.leafName
        )
        guard installResult == 0 else {
            let detail = String(cString: strerror(errno))
            let recovery = restoreQuarantineIfDestinationAbsent()
            throw DatabaseError.migrationFailed(
                "Could not install the verified database without replacement: \(detail). \(recovery)"
            )
        }

        guard try namedIdentity(
            parent: destinationParent.descriptor,
            leaf: destinationParent.leafName
        ) == expectedSourceIdentity else {
            // Move whatever was installed back only without replacing the source path. Whether
            // or not this succeeds, every inode remains named at destination/source/quarantine.
            _ = renameExclusive(
                sourceParentDescriptor: destinationParent.descriptor,
                sourceName: destinationParent.leafName,
                destinationParentDescriptor: sourceParent.descriptor,
                destinationName: sourceParent.leafName
            )
            let recovery = restoreQuarantineIfDestinationAbsent()
            throw DatabaseError.migrationFailed(
                "The conditional install did not produce the verified candidate inode. \(recovery)"
            )
        }

        return ConditionalInstallResult(
            displacedURL: quarantineURL,
            displacedIdentity: expectedDestinationIdentity
        )
    }

    nonisolated private static func sqliteMessage(_ connection: OpaquePointer?) -> String {
        guard let connection, let message = sqlite3_errmsg(connection) else {
            return "Unknown SQLite error"
        }
        return String(cString: message)
    }
}
