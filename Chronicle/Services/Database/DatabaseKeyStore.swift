//
//  DatabaseKeyStore.swift
//  Chronicle
//

import CryptoKit
import Foundation
import Security

enum DatabaseKeyStoreError: LocalizedError {
    case keychain(operation: String, status: OSStatus)
    case missingKey
    case invalidKeyLength(Int)
    case randomGeneration(status: OSStatus)
    case invalidPortableRestoreTransaction
    case portableRestoreStateChanged
    case portableRestoreKeyMismatch

    var errorDescription: String? {
        switch self {
        case .keychain(let operation, let status):
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
            return "Database key \(operation) failed: \(detail)"
        case .missingKey:
            return "The encrypted Chronicle archive exists, but its device-only Keychain key is missing. The archive was not replaced or reset."
        case .invalidKeyLength(let length):
            return "The stored database key has an invalid length (\(length) bytes)."
        case .randomGeneration(let status):
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
            return "Secure database key generation failed: \(detail)"
        case .invalidPortableRestoreTransaction:
            return "The portable-recovery key transaction is malformed. No archive key was changed."
        case .portableRestoreStateChanged:
            return "The device archive key changed during portable recovery. Recovery was paused without replacing the archive."
        case .portableRestoreKeyMismatch:
            return "The staged portable-recovery key does not match its durable transaction. Recovery was paused safely."
        }
    }
}

enum ArchiveWipeControlStoreError: LocalizedError {
    case invalidMarker
    case stateChanged
    case keychain(operation: String, status: OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidMarker:
            return "The durable archive-wipe marker is empty or too large."
        case .stateChanged:
            return "The durable archive-wipe marker changed unexpectedly."
        case .keychain(let operation, let status):
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
            return "Archive-wipe marker \(operation) failed: \(detail)"
        }
    }
}

/// A filesystem-independent discovery anchor for an interrupted destructive wipe.
/// The payload is the exact, non-secret JSON receipt also installed beside the archive.
protocol ArchiveWipeControlStoring: AnyObject {
    func loadArchiveWipeMarker() throws -> Data?
    func installArchiveWipeMarker(_ data: Data) throws
    func removeArchiveWipeMarker(expecting data: Data) throws
}

/// Test and isolated-runtime implementation. Tests that model a relaunch share one
/// instance explicitly; ordinary isolated services receive a fresh empty store.
final class InMemoryArchiveWipeControlStore: ArchiveWipeControlStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var marker: Data?

    init(marker: Data? = nil) {
        self.marker = marker
    }

    func loadArchiveWipeMarker() throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return marker
    }

    func installArchiveWipeMarker(_ data: Data) throws {
        try Self.validate(data)
        lock.lock()
        defer { lock.unlock() }
        if let marker {
            guard marker == data else { throw ArchiveWipeControlStoreError.stateChanged }
            return
        }
        marker = data
    }

    func removeArchiveWipeMarker(expecting data: Data) throws {
        try Self.validate(data)
        lock.lock()
        defer { lock.unlock() }
        guard marker == data else { throw ArchiveWipeControlStoreError.stateChanged }
        marker = nil
    }

    private static func validate(_ data: Data) throws {
        guard !data.isEmpty, data.count <= 64 * 1_024 else {
            throw ArchiveWipeControlStoreError.invalidMarker
        }
    }
}

/// Production control plane. Its service is intentionally separate from the database-key
/// family so deleting the encryption key cannot erase the recovery anchor before the local
/// receipt has also been removed. The marker is deleted explicitly as the final wipe step.
final class KeychainArchiveWipeControlStore: ArchiveWipeControlStoring, @unchecked Sendable {
    static let shared = KeychainArchiveWipeControlStore()

    private static let service = "com.Chronicle.Chronicle.archive-wipe-control"
    private static let account = "activity.sqlite.wipe-intent.v1"
    private let lock = NSLock()

    private init() {}

    func loadArchiveWipeMarker() throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return try readMarker()
    }

    func installArchiveWipeMarker(_ data: Data) throws {
        try Self.validate(data)
        lock.lock()
        defer { lock.unlock() }

        if let existing = try readMarker() {
            guard existing == data else { throw ArchiveWipeControlStoreError.stateChanged }
            return
        }
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data,
        ]
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status != errSecSuccess && status != errSecDuplicateItem {
            throw ArchiveWipeControlStoreError.keychain(operation: "store", status: status)
        }
        guard try readMarker() == data else {
            throw ArchiveWipeControlStoreError.stateChanged
        }
    }

    func removeArchiveWipeMarker(expecting data: Data) throws {
        try Self.validate(data)
        lock.lock()
        defer { lock.unlock() }
        guard try readMarker() == data else {
            throw ArchiveWipeControlStoreError.stateChanged
        }
        let status = SecItemDelete(Self.query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ArchiveWipeControlStoreError.keychain(operation: "delete", status: status)
        }
        guard try readMarker() == nil else {
            throw ArchiveWipeControlStoreError.stateChanged
        }
    }

    private func readMarker() throws -> Data? {
        var query = Self.query
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = kCFBooleanTrue
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else {
                throw ArchiveWipeControlStoreError.keychain(operation: "read", status: errSecDecode)
            }
            try Self.validate(data)
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw ArchiveWipeControlStoreError.keychain(operation: "read", status: status)
        }
    }

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
        ]
    }

    private static func validate(_ data: Data) throws {
        guard !data.isEmpty, data.count <= 64 * 1_024 else {
            throw ArchiveWipeControlStoreError.invalidMarker
        }
    }
}

nonisolated enum PortableRestoreKeyMode: String, Codable, Equatable {
    case reusePrimary
    case replaceMissing
    case replaceInvalid
}

/// Durable, non-secret key metadata stored in the portable-restore receipt.
/// The raw key remains in the device-only Keychain and is never serialized.
nonisolated struct PortableRestoreKeyDescriptor: Codable, Equatable {
    let transactionID: String
    let mode: PortableRestoreKeyMode
    let targetKeySHA256: String
    let observedPrimaryKeySHA256: String?
    let observedPrimaryKeyLength: Int?
    let pendingAccount: String?
    let previousAccount: String?
}

nonisolated struct PortableRestoreKeyTransaction: Equatable {
    let descriptor: PortableRestoreKeyDescriptor
    let targetKey: Data
}

protocol PortableRestoreKeyManaging: AnyObject {
    func planPortableRestoreKey(transactionID: UUID) throws -> PortableRestoreKeyTransaction
    func persistPlannedPortableRestoreKey(_ transaction: PortableRestoreKeyTransaction) throws
    func activatePortableRestoreKey(_ transaction: PortableRestoreKeyTransaction) throws
    func resumePortableRestoreKey(_ descriptor: PortableRestoreKeyDescriptor) throws -> Data
    func finalizePortableRestoreKey(_ descriptor: PortableRestoreKeyDescriptor) throws
    func cancelStagedPortableRestoreKey(_ descriptor: PortableRestoreKeyDescriptor) throws
}

final class DatabaseKeyStore: @unchecked Sendable, PortableRestoreKeyManaging {
    nonisolated static let shared = DatabaseKeyStore()

    nonisolated private static let keyLength = 32
    nonisolated private static let service = "com.Chronicle.Chronicle.database-key"
    nonisolated private static let account = "activity.sqlite.v1"
    nonisolated private static let pendingAccountPrefix = "activity.sqlite.portable-restore.pending."
    nonisolated private static let previousAccountPrefix = "activity.sqlite.portable-restore.previous."

    nonisolated private let lock = NSLock()
    nonisolated(unsafe) private var cachedKey: Data?

    nonisolated private init() {}

    nonisolated func databaseKey(createIfMissing: Bool = true) throws -> Data {
        lock.lock()
        defer { lock.unlock() }

        if let cachedKey {
            return cachedKey
        }

        if let existingKey = try readKey(account: Self.account) {
            guard existingKey.count == Self.keyLength else {
                throw DatabaseKeyStoreError.invalidKeyLength(existingKey.count)
            }
            cachedKey = existingKey
            return existingKey
        }

        guard createIfMissing else {
            throw DatabaseKeyStoreError.missingKey
        }

        let generatedKey = try generateKey()
        do {
            try addKey(generatedKey, account: Self.account)
            cachedKey = generatedKey
            return generatedKey
        } catch DatabaseKeyStoreError.keychain(_, errSecDuplicateItem) {
            guard let racedKey = try readKey(account: Self.account) else {
                throw DatabaseKeyStoreError.keychain(operation: "read after concurrent creation", status: errSecItemNotFound)
            }
            guard racedKey.count == Self.keyLength else {
                throw DatabaseKeyStoreError.invalidKeyLength(racedKey.count)
            }
            cachedKey = racedKey
            return racedKey
        }
    }

    /// Deletes the device-only archive key family after every encrypted database copy has been
    /// removed, including pending/recovery transaction accounts. The in-memory cache is cleared
    /// only when Keychain confirms deletion (or absence), so a failed wipe cannot strand an
    /// archive beside a partially deleted key transaction.
    nonisolated func deleteDatabaseKey() throws {
        lock.lock()
        defer { lock.unlock() }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
        let status = SecItemDelete(query as CFDictionary)
        switch status {
        case errSecSuccess, errSecItemNotFound:
            cachedKey = nil
        default:
            throw DatabaseKeyStoreError.keychain(operation: "delete", status: status)
        }
    }

    /// Builds the complete non-secret descriptor and target key without changing
    /// Keychain. The caller must durably persist its staging receipt before it
    /// calls `persistPlannedPortableRestoreKey`.
    nonisolated func planPortableRestoreKey(
        transactionID: UUID
    ) throws -> PortableRestoreKeyTransaction {
        lock.lock()
        defer { lock.unlock() }

        let identifier = transactionID.uuidString
        let pendingAccount = Self.pendingAccountPrefix + identifier
        let previousAccount = Self.previousAccountPrefix + identifier
        let primary = try readKey(account: Self.account)

        if let primary, primary.count == Self.keyLength {
            let transaction = PortableRestoreKeyTransaction(
                descriptor: PortableRestoreKeyDescriptor(
                    transactionID: identifier,
                    mode: .reusePrimary,
                    targetKeySHA256: Self.sha256(primary),
                    observedPrimaryKeySHA256: Self.sha256(primary),
                    observedPrimaryKeyLength: primary.count,
                    pendingAccount: nil,
                    previousAccount: nil
                ),
                targetKey: primary
            )
            try Self.validatePortableRestoreKeyDescriptor(transaction.descriptor)
            try requireUnactivatedPrimaryState(transaction.descriptor)
            return transaction
        }

        // A fresh plan must not silently adopt an unowned pending item. A fixed,
        // durable staging receipt serializes new transactions; an item already at
        // this UUID is therefore ambiguous and is preserved for explicit recovery.
        guard try readKey(account: pendingAccount) == nil else {
            throw DatabaseKeyStoreError.portableRestoreStateChanged
        }
        let stagedKey = try generateKey()

        let mode: PortableRestoreKeyMode = primary == nil ? .replaceMissing : .replaceInvalid
        let descriptor = PortableRestoreKeyDescriptor(
            transactionID: identifier,
            mode: mode,
            targetKeySHA256: Self.sha256(stagedKey),
            observedPrimaryKeySHA256: primary.map(Self.sha256),
            observedPrimaryKeyLength: primary?.count,
            pendingAccount: pendingAccount,
            previousAccount: mode == .replaceInvalid ? previousAccount : nil
        )
        try Self.validatePortableRestoreKeyDescriptor(descriptor)
        try requireUnactivatedPrimaryState(descriptor)
        return PortableRestoreKeyTransaction(descriptor: descriptor, targetKey: stagedKey)
    }

    /// Persists only the transaction-owned pending key. The observed primary is
    /// checked both before and after the Keychain write so a concurrent recovery
    /// cannot turn a stale plan into authority over the primary account.
    nonisolated func persistPlannedPortableRestoreKey(
        _ transaction: PortableRestoreKeyTransaction
    ) throws {
        lock.lock()
        defer { lock.unlock() }

        let descriptor = transaction.descriptor
        try Self.validatePortableRestoreKeyDescriptor(descriptor)
        try Self.requireTargetKey(transaction)
        try requireUnactivatedPrimaryState(descriptor)

        guard descriptor.mode != .reusePrimary else {
            guard try readKey(account: Self.account) == transaction.targetKey else {
                throw DatabaseKeyStoreError.portableRestoreStateChanged
            }
            return
        }
        guard let pendingAccount = descriptor.pendingAccount else {
            throw DatabaseKeyStoreError.invalidPortableRestoreTransaction
        }

        if let existingPending = try readKey(account: pendingAccount) {
            guard existingPending == transaction.targetKey,
                  existingPending.count == Self.keyLength,
                  Self.sha256(existingPending) == descriptor.targetKeySHA256 else {
                throw DatabaseKeyStoreError.portableRestoreKeyMismatch
            }
        } else {
            do {
                try addKey(transaction.targetKey, account: pendingAccount)
            } catch DatabaseKeyStoreError.keychain(_, errSecDuplicateItem) {
                guard try readKey(account: pendingAccount) == transaction.targetKey else {
                    throw DatabaseKeyStoreError.portableRestoreKeyMismatch
                }
            }
        }

        guard let persisted = try readKey(account: pendingAccount),
              persisted == transaction.targetKey,
              persisted.count == Self.keyLength,
              Self.sha256(persisted) == descriptor.targetKeySHA256 else {
            throw DatabaseKeyStoreError.portableRestoreKeyMismatch
        }
        try requireUnactivatedPrimaryState(descriptor)
    }

    nonisolated func activatePortableRestoreKey(
        _ transaction: PortableRestoreKeyTransaction
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        try activatePortableRestoreKeyLocked(transaction)
    }

    nonisolated func resumePortableRestoreKey(
        _ descriptor: PortableRestoreKeyDescriptor
    ) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        try Self.validatePortableRestoreKeyDescriptor(descriptor)

        if let primary = try readKey(account: Self.account),
           primary.count == Self.keyLength,
           Self.sha256(primary) == descriptor.targetKeySHA256 {
            try requireActivatedPrimaryState(
                descriptor,
                primary: primary
            )
            cachedKey = primary
            return primary
        }

        guard descriptor.mode != .reusePrimary,
              let pendingAccount = descriptor.pendingAccount,
              let stagedKey = try readKey(account: pendingAccount),
              stagedKey.count == Self.keyLength,
              Self.sha256(stagedKey) == descriptor.targetKeySHA256 else {
            throw DatabaseKeyStoreError.portableRestoreKeyMismatch
        }
        let transaction = PortableRestoreKeyTransaction(
            descriptor: descriptor,
            targetKey: stagedKey
        )
        try activatePortableRestoreKeyLocked(transaction)
        return stagedKey
    }

    nonisolated func finalizePortableRestoreKey(
        _ descriptor: PortableRestoreKeyDescriptor
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        try Self.validatePortableRestoreKeyDescriptor(descriptor)
        // The staged key is the last recoverable copy for replaceMissing /
        // replaceInvalid. Never delete it unless the primary account still
        // proves it can open the receipt-owned installed archive.
        guard let primary = try readKey(account: Self.account),
              primary.count == Self.keyLength,
              Self.sha256(primary) == descriptor.targetKeySHA256 else {
            throw DatabaseKeyStoreError.portableRestoreStateChanged
        }
        try requireActivatedPrimaryState(
            descriptor,
            primary: primary
        )
        cachedKey = primary
        guard let pendingAccount = descriptor.pendingAccount else { return }
        guard let staged = try readKey(account: pendingAccount) else { return }
        guard staged.count == Self.keyLength,
              Self.sha256(staged) == descriptor.targetKeySHA256 else {
            throw DatabaseKeyStoreError.portableRestoreKeyMismatch
        }
        try deleteKey(account: pendingAccount)
    }

    /// Cancels only the exact pending account described by a staging receipt.
    /// It never activates, replaces, caches, or deletes the primary/previous key.
    nonisolated func cancelStagedPortableRestoreKey(
        _ descriptor: PortableRestoreKeyDescriptor
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        try Self.validatePortableRestoreKeyDescriptor(descriptor)
        // Reuse-only staging has no transaction-owned Keychain item to cancel.
        // A concurrent first-open may legitimately replace the observed primary
        // state while this rollback waits for the exclusive lifecycle lock.
        // Disk authority has already been removed, so no primary validation is
        // needed when this transaction never persisted a pending account.
        guard let pendingAccount = descriptor.pendingAccount else { return }
        try requireCancellableStagedState(descriptor)
        guard let staged = try readKey(account: pendingAccount) else { return }
        guard staged.count == Self.keyLength,
              Self.sha256(staged) == descriptor.targetKeySHA256 else {
            throw DatabaseKeyStoreError.portableRestoreKeyMismatch
        }
        try deleteKey(account: pendingAccount)
        guard try readKey(account: pendingAccount) == nil else {
            throw DatabaseKeyStoreError.portableRestoreStateChanged
        }
    }

    nonisolated private func activatePortableRestoreKeyLocked(
        _ transaction: PortableRestoreKeyTransaction
    ) throws {
        let descriptor = transaction.descriptor
        try Self.validatePortableRestoreKeyDescriptor(descriptor)
        try Self.requireTargetKey(transaction)

        switch descriptor.mode {
        case .reusePrimary:
            guard let primary = try readKey(account: Self.account),
                  primary == transaction.targetKey else {
                throw DatabaseKeyStoreError.portableRestoreStateChanged
            }
        case .replaceMissing:
            try requirePendingKey(transaction)
            if let primary = try readKey(account: Self.account) {
                guard primary == transaction.targetKey else {
                    throw DatabaseKeyStoreError.portableRestoreStateChanged
                }
            } else {
                do {
                    try addKey(transaction.targetKey, account: Self.account)
                } catch DatabaseKeyStoreError.keychain(_, errSecDuplicateItem) {
                    guard try readKey(account: Self.account) == transaction.targetKey else {
                        throw DatabaseKeyStoreError.portableRestoreStateChanged
                    }
                }
            }
        case .replaceInvalid:
            try requirePendingKey(transaction)
            guard let previousAccount = descriptor.previousAccount else {
                throw DatabaseKeyStoreError.invalidPortableRestoreTransaction
            }
            if let primary = try readKey(account: Self.account),
               primary == transaction.targetKey {
                guard let previous = try readKey(account: previousAccount),
                      previous.count == descriptor.observedPrimaryKeyLength,
                      Self.sha256(previous) == descriptor.observedPrimaryKeySHA256 else {
                    throw DatabaseKeyStoreError.portableRestoreStateChanged
                }
            } else {
                guard let primary = try readKey(account: Self.account),
                      primary.count == descriptor.observedPrimaryKeyLength,
                      Self.sha256(primary) == descriptor.observedPrimaryKeySHA256 else {
                    throw DatabaseKeyStoreError.portableRestoreStateChanged
                }
                if let existingPrevious = try readKey(account: previousAccount) {
                    guard existingPrevious == primary else {
                        throw DatabaseKeyStoreError.portableRestoreStateChanged
                    }
                } else {
                    try addKey(primary, account: previousAccount)
                }
                try updateKey(transaction.targetKey, account: Self.account)
                guard try readKey(account: Self.account) == transaction.targetKey else {
                    throw DatabaseKeyStoreError.portableRestoreKeyMismatch
                }
            }
        }
        cachedKey = transaction.targetKey
    }

    nonisolated private func requirePendingKey(
        _ transaction: PortableRestoreKeyTransaction
    ) throws {
        guard let pendingAccount = transaction.descriptor.pendingAccount,
              try readKey(account: pendingAccount) == transaction.targetKey else {
            throw DatabaseKeyStoreError.portableRestoreKeyMismatch
        }
    }

    nonisolated private static func requireTargetKey(
        _ transaction: PortableRestoreKeyTransaction
    ) throws {
        guard transaction.targetKey.count == keyLength,
              sha256(transaction.targetKey) == transaction.descriptor.targetKeySHA256 else {
            throw DatabaseKeyStoreError.portableRestoreKeyMismatch
        }
    }

    /// Proves that a staging-only transaction has not crossed the formal-receipt
    /// activation boundary. This helper is read-only: ambiguity preserves every
    /// Keychain item for receipt-led recovery or explicit wipe.
    nonisolated private func requireUnactivatedPrimaryState(
        _ descriptor: PortableRestoreKeyDescriptor
    ) throws {
        let primary = try readKey(account: Self.account)
        let derivedPending = Self.pendingAccountPrefix + descriptor.transactionID
        let derivedPrevious = Self.previousAccountPrefix + descriptor.transactionID

        switch descriptor.mode {
        case .reusePrimary:
            guard let primary,
                  primary.count == Self.keyLength,
                  Self.sha256(primary) == descriptor.targetKeySHA256,
                  try readKey(account: derivedPending) == nil,
                  try readKey(account: derivedPrevious) == nil else {
                throw DatabaseKeyStoreError.portableRestoreStateChanged
            }
        case .replaceMissing:
            guard primary == nil,
                  try readKey(account: derivedPrevious) == nil else {
                throw DatabaseKeyStoreError.portableRestoreStateChanged
            }
        case .replaceInvalid:
            guard let primary,
                  primary.count == descriptor.observedPrimaryKeyLength,
                  Self.sha256(primary) == descriptor.observedPrimaryKeySHA256,
                  try readKey(account: derivedPrevious) == nil else {
                throw DatabaseKeyStoreError.portableRestoreStateChanged
            }
        }
    }

    /// Distinguishes this transaction having crossed activation from an
    /// unrelated primary-key creation/change that raced its pre-commit stage.
    /// Only the exact pending item is disposable here. A target-valued primary
    /// or this transaction's previous-key account means activation may have
    /// begun and therefore remains formal-receipt recovery state.
    nonisolated private func requireCancellableStagedState(
        _ descriptor: PortableRestoreKeyDescriptor
    ) throws {
        guard descriptor.mode != .reusePrimary,
              let pendingAccount = descriptor.pendingAccount,
              pendingAccount
                == Self.pendingAccountPrefix + descriptor.transactionID else {
            throw DatabaseKeyStoreError.invalidPortableRestoreTransaction
        }
        let derivedPrevious = Self.previousAccountPrefix
            + descriptor.transactionID
        guard try readKey(account: derivedPrevious) == nil else {
            throw DatabaseKeyStoreError.portableRestoreStateChanged
        }
        if let primary = try readKey(account: Self.account),
           primary.count == Self.keyLength,
           Self.sha256(primary) == descriptor.targetKeySHA256 {
            throw DatabaseKeyStoreError.portableRestoreStateChanged
        }
    }

    /// Validates every durable companion required by an already activated
    /// primary. In particular, replace-invalid recovery must retain the exact
    /// observed previous key even when the primary already matches the target;
    /// otherwise the fast resume/finalize paths would silently accept a
    /// partially corrupted key transaction.
    nonisolated private func requireActivatedPrimaryState(
        _ descriptor: PortableRestoreKeyDescriptor,
        primary: Data
    ) throws {
        guard primary.count == Self.keyLength,
              Self.sha256(primary) == descriptor.targetKeySHA256 else {
            throw DatabaseKeyStoreError.portableRestoreStateChanged
        }
        let derivedPrevious = Self.previousAccountPrefix
            + descriptor.transactionID
        switch descriptor.mode {
        case .reusePrimary:
            let derivedPending = Self.pendingAccountPrefix
                + descriptor.transactionID
            guard try readKey(account: derivedPending) == nil,
                  try readKey(account: derivedPrevious) == nil else {
                throw DatabaseKeyStoreError.portableRestoreStateChanged
            }
        case .replaceMissing:
            guard try readKey(account: derivedPrevious) == nil else {
                throw DatabaseKeyStoreError.portableRestoreStateChanged
            }
        case .replaceInvalid:
            guard let previous = try readKey(account: derivedPrevious),
                  previous.count == descriptor.observedPrimaryKeyLength,
                  Self.sha256(previous)
                    == descriptor.observedPrimaryKeySHA256 else {
                throw DatabaseKeyStoreError.portableRestoreStateChanged
            }
        }
    }

    /// Structural validation is intentionally internal so the SQLCipher receipt
    /// layer can reject malformed key plans without reading or mutating Keychain.
    nonisolated static func validatePortableRestoreKeyDescriptor(
        _ descriptor: PortableRestoreKeyDescriptor
    ) throws {
        guard let transactionID = UUID(uuidString: descriptor.transactionID),
              transactionID.uuidString == descriptor.transactionID,
              isCanonicalSHA256(descriptor.targetKeySHA256) else {
            throw DatabaseKeyStoreError.invalidPortableRestoreTransaction
        }
        let expectedPending = pendingAccountPrefix + descriptor.transactionID
        let expectedPrevious = previousAccountPrefix + descriptor.transactionID
        switch descriptor.mode {
        case .reusePrimary:
            guard descriptor.pendingAccount == nil,
                  descriptor.previousAccount == nil,
                  descriptor.observedPrimaryKeyLength == keyLength,
                  descriptor.observedPrimaryKeySHA256 == descriptor.targetKeySHA256 else {
                throw DatabaseKeyStoreError.invalidPortableRestoreTransaction
            }
        case .replaceMissing:
            guard descriptor.pendingAccount == expectedPending,
                  descriptor.previousAccount == nil,
                  descriptor.observedPrimaryKeyLength == nil,
                  descriptor.observedPrimaryKeySHA256 == nil else {
                throw DatabaseKeyStoreError.invalidPortableRestoreTransaction
            }
        case .replaceInvalid:
            guard descriptor.pendingAccount == expectedPending,
                  descriptor.previousAccount == expectedPrevious,
                  let length = descriptor.observedPrimaryKeyLength,
                  length != keyLength,
                  length >= 0,
                  let observedDigest = descriptor.observedPrimaryKeySHA256,
                  isCanonicalSHA256(observedDigest) else {
                throw DatabaseKeyStoreError.invalidPortableRestoreTransaction
            }
        }
    }

    nonisolated private static func isCanonicalSHA256(_ value: String) -> Bool {
        let bytes = value.utf8
        return bytes.count == 64 && bytes.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x61 && byte <= 0x66)
        }
    }

    nonisolated private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private func readKey(account: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnData as String: kCFBooleanTrue as Any
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        switch status {
        case errSecSuccess:
            guard let data = result as? Data else {
                throw DatabaseKeyStoreError.keychain(operation: "read", status: errSecDecode)
            }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw DatabaseKeyStoreError.keychain(operation: "read", status: status)
        }
    }

    nonisolated private func addKey(_ key: Data, account: String) throws {
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: key
        ]
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw DatabaseKeyStoreError.keychain(operation: "store", status: status)
        }
    }

    nonisolated private func updateKey(_ key: Data, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
        let status = SecItemUpdate(
            query as CFDictionary,
            [kSecValueData as String: key] as CFDictionary
        )
        guard status == errSecSuccess else {
            throw DatabaseKeyStoreError.keychain(operation: "replace", status: status)
        }
    }

    nonisolated private func deleteKey(account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DatabaseKeyStoreError.keychain(operation: "delete restore transaction", status: status)
        }
    }

    nonisolated private func generateKey() throws -> Data {
        var bytes = [UInt8](repeating: 0, count: Self.keyLength)
        let status = bytes.withUnsafeMutableBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, buffer.count, baseAddress)
        }
        guard status == errSecSuccess else {
            throw DatabaseKeyStoreError.randomGeneration(status: status)
        }
        return Data(bytes)
    }
}
