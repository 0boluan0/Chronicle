//
//  ArchiveStartupDiagnostics.swift
//  Chronicle
//
//  A deliberately pre-Defaults diagnostics boundary. Nothing in this file may depend on
//  Chronicle's archive, preferences, application-language state, logging, or normal diagnostics.
//

import Darwin
import Foundation

nonisolated enum ArchiveStartupDiagnosticsStageCode: String, CaseIterable, Sendable {
    case criticalOperationUnavailable = "critical_operation_unavailable"
    case stableMarkerReadFailed = "stable_marker_read_failed"
    case archivePreparationFailed = "archive_preparation_failed"
    case archiveValidationFailed = "archive_validation_failed"
    case interruptedWipeRecoveryFailed = "interrupted_wipe_recovery_failed"
    case invalidIsolatedRuntimeRequest = "invalid_isolated_runtime_request"
    case unknownStartupFailure = "unknown_startup_failure"
}

/// Immutable values captured by the startup coordinator without observing Chronicle local state.
/// String values are normalized again by the encoder; callers cannot add arbitrary JSON fields.
nonisolated struct ArchiveStartupDiagnosticsMetadata: Equatable, Sendable {
    let generatedAt: Date
    let appVersion: String
    let appBuild: String
    let bundleIdentifier: String
    let operatingSystemMajorVersion: Int
    let operatingSystemMinorVersion: Int
    let operatingSystemPatchVersion: Int
    let isSandboxed: Bool

    init(
        generatedAt: Date,
        appVersion: String,
        appBuild: String,
        bundleIdentifier: String,
        operatingSystemMajorVersion: Int,
        operatingSystemMinorVersion: Int,
        operatingSystemPatchVersion: Int,
        isSandboxed: Bool
    ) {
        self.generatedAt = generatedAt
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.bundleIdentifier = bundleIdentifier
        self.operatingSystemMajorVersion = max(0, operatingSystemMajorVersion)
        self.operatingSystemMinorVersion = max(0, operatingSystemMinorVersion)
        self.operatingSystemPatchVersion = max(0, operatingSystemPatchVersion)
        self.isSandboxed = isSandboxed
    }
}

/// The complete startup-failure context allowed across the export boundary. There is no raw
/// `Error`, path, marker, Keychain value, SQL, or user-authored string slot by design.
nonisolated struct ArchiveStartupDiagnosticsContext: Equatable, Sendable {
    let stageCode: ArchiveStartupDiagnosticsStageCode
    let attempt: Int
    let portableRecoveryOffered: Bool

    init(
        stageCode: ArchiveStartupDiagnosticsStageCode,
        attempt: Int,
        portableRecoveryOffered: Bool
    ) {
        self.stageCode = stageCode
        self.attempt = min(max(1, attempt), 10_000)
        self.portableRecoveryOffered = portableRecoveryOffered
    }
}

nonisolated enum ArchiveStartupDiagnosticsEncoder {
    static let schemaVersion = 1

    static func encode(
        metadata: ArchiveStartupDiagnosticsMetadata,
        context: ArchiveStartupDiagnosticsContext
    ) throws -> Data {
        let payload = Payload(
            schemaVersion: schemaVersion,
            metadata: MetadataPayload(
                generatedAt: iso8601String(for: metadata.generatedAt),
                appVersion: normalizedVersion(metadata.appVersion),
                appBuild: normalizedBuild(metadata.appBuild),
                bundleIdentifier: normalizedBundleIdentifier(metadata.bundleIdentifier),
                operatingSystem: OperatingSystemPayload(
                    majorVersion: metadata.operatingSystemMajorVersion,
                    minorVersion: metadata.operatingSystemMinorVersion,
                    patchVersion: metadata.operatingSystemPatchVersion
                ),
                sandboxed: metadata.isSandboxed
            ),
            context: ContextPayload(
                stageCode: context.stageCode.rawValue,
                attempt: context.attempt,
                portableRecoveryOffered: context.portableRecoveryOffered
            )
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(payload)
    }

    static func defaultFileName(for date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss'Z'"
        return "chronicle-startup-diagnostics-\(formatter.string(from: date)).json"
    }

    private static func iso8601String(for date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    private static func normalizedVersion(_ value: String) -> String {
        normalizedASCIIValue(
            value,
            maximumLength: 64,
            permits: { scalar in
                isASCIILetterOrNumber(scalar)
                    || scalar == "."
                    || scalar == "+"
                    || scalar == "-"
            }
        )
    }

    private static func normalizedBuild(_ value: String) -> String {
        normalizedASCIIValue(
            value,
            maximumLength: 32,
            permits: { scalar in
                isASCIINumber(scalar) || scalar == "."
            }
        )
    }

    private static func normalizedBundleIdentifier(_ value: String) -> String {
        let candidate = normalizedASCIIValue(
            value,
            maximumLength: 255,
            permits: { scalar in
                isASCIILetterOrNumber(scalar) || scalar == "." || scalar == "-"
            }
        )
        guard candidate == "com.Chronicle.Chronicle"
                || candidate.hasPrefix("com.Chronicle.Chronicle.") else {
            return "unknown"
        }
        return candidate
    }

    private static func normalizedASCIIValue(
        _ value: String,
        maximumLength: Int,
        permits: (Unicode.Scalar) -> Bool
    ) -> String {
        let candidate = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty,
              candidate.utf8.count <= maximumLength,
              candidate.unicodeScalars.allSatisfy({ $0.isASCII && permits($0) }) else {
            return "unknown"
        }
        return candidate
    }

    private static func isASCIILetterOrNumber(_ scalar: Unicode.Scalar) -> Bool {
        isASCIINumber(scalar)
            || (65...90).contains(scalar.value)
            || (97...122).contains(scalar.value)
    }

    private static func isASCIINumber(_ scalar: Unicode.Scalar) -> Bool {
        (48...57).contains(scalar.value)
    }

    private struct Payload: Codable {
        let schemaVersion: Int
        let metadata: MetadataPayload
        let context: ContextPayload
    }

    private struct MetadataPayload: Codable {
        let generatedAt: String
        let appVersion: String
        let appBuild: String
        let bundleIdentifier: String
        let operatingSystem: OperatingSystemPayload
        let sandboxed: Bool
    }

    private struct OperatingSystemPayload: Codable {
        let majorVersion: Int
        let minorVersion: Int
        let patchVersion: Int
    }

    private struct ContextPayload: Codable {
        let stageCode: String
        let attempt: Int
        let portableRecoveryOffered: Bool
    }
}

/// Error codes intentionally carry no paths, raw messages, or localized descriptions. The
/// pre-Defaults UI maps these codes to fixed bootstrap copy without stringifying the error.
nonisolated enum ArchiveStartupDiagnosticsWriteError: Error, Equatable, Sendable {
    case invalidPayload
    case invalidDestination
    case parentUnavailable
    case parentChanged
    case destinationExists
    case coordinationFailed
    case createFailed
    case writeFailed
    case verificationFailed
    case cleanupFailed
}

/// A single-purpose writer for startup diagnostics. It creates exactly one new owner-only regular
/// file and never overwrites, follows, renames, or removes a pre-existing destination entry.
nonisolated struct ArchiveStartupDiagnosticsSafeWriter: Sendable {
    private struct FileIdentity: Equatable {
        let device: UInt64
        let inode: UInt64
        let generation: UInt64

        init(_ metadata: stat) {
            device = UInt64(metadata.st_dev)
            inode = UInt64(metadata.st_ino)
            generation = UInt64(metadata.st_gen)
        }
    }

    private static let maximumPayloadBytes = 1_048_576
    private static let ownerReadWrite = mode_t(S_IRUSR | S_IWUSR)
    private static let permissionMask = mode_t(S_IRWXU | S_IRWXG | S_IRWXO)

    func write(_ data: Data, to destinationURL: URL) throws {
        guard !data.isEmpty, data.count <= Self.maximumPayloadBytes else {
            throw ArchiveStartupDiagnosticsWriteError.invalidPayload
        }
        let destination = destinationURL.standardizedFileURL
        guard destinationURL.isFileURL,
              !destinationURL.hasDirectoryPath,
              destinationURL.path == destination.path,
              destination.lastPathComponent != ".",
              destination.lastPathComponent != "..",
              !destination.lastPathComponent.isEmpty,
              !destination.lastPathComponent.unicodeScalars.contains(where: { $0.value == 0 }) else {
            throw ArchiveStartupDiagnosticsWriteError.invalidDestination
        }

        let accessedSecurityScope = destination.startAccessingSecurityScopedResource()
        defer {
            if accessedSecurityScope {
                destination.stopAccessingSecurityScopedResource()
            }
        }

        let parentURL = destination.deletingLastPathComponent()
        let parentDescriptor = Darwin.open(
            parentURL.path,
            O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW
        )
        guard parentDescriptor >= 0 else {
            throw ArchiveStartupDiagnosticsWriteError.parentUnavailable
        }
        defer { _ = Darwin.close(parentDescriptor) }

        var parentMetadata = stat()
        guard Darwin.fstat(parentDescriptor, &parentMetadata) == 0,
              Self.isDirectory(parentMetadata) else {
            throw ArchiveStartupDiagnosticsWriteError.parentUnavailable
        }
        let parentIdentity = FileIdentity(parentMetadata)
        guard Self.parentPathStillMatches(
            parentURL,
            expectedIdentity: parentIdentity
        ) else {
            throw ArchiveStartupDiagnosticsWriteError.parentChanged
        }
        try Self.requireAbsentEntry(
            named: destination.lastPathComponent,
            in: parentDescriptor
        )

        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var coordinatedResult: Result<Void, ArchiveStartupDiagnosticsWriteError>?
        coordinator.coordinate(
            writingItemAt: destination,
            options: [],
            error: &coordinationError
        ) { coordinatedURL in
            do {
                guard coordinatedURL.standardizedFileURL.path == destination.path else {
                    throw ArchiveStartupDiagnosticsWriteError.coordinationFailed
                }
                guard Self.parentPathStillMatches(
                    parentURL,
                    expectedIdentity: parentIdentity
                ) else {
                    throw ArchiveStartupDiagnosticsWriteError.parentChanged
                }
                try Self.requireAbsentEntry(
                    named: destination.lastPathComponent,
                    in: parentDescriptor
                )
                try Self.createAndVerify(
                    data,
                    destinationName: destination.lastPathComponent,
                    parentURL: parentURL,
                    parentDescriptor: parentDescriptor,
                    parentIdentity: parentIdentity
                )
                coordinatedResult = .success(())
            } catch let error as ArchiveStartupDiagnosticsWriteError {
                coordinatedResult = .failure(error)
            } catch {
                coordinatedResult = .failure(.writeFailed)
            }
        }

        guard let coordinatedResult else {
            // Deliberately do not stringify `coordinationError`; its text may contain a path.
            _ = coordinationError
            throw ArchiveStartupDiagnosticsWriteError.coordinationFailed
        }
        try coordinatedResult.get()
    }

    private static func createAndVerify(
        _ data: Data,
        destinationName: String,
        parentURL: URL,
        parentDescriptor: Int32,
        parentIdentity: FileIdentity
    ) throws {
        let descriptor = destinationName.withCString { name in
            Darwin.openat(
                parentDescriptor,
                name,
                O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,
                ownerReadWrite
            )
        }
        guard descriptor >= 0 else {
            throw errno == EEXIST || errno == ELOOP
                ? ArchiveStartupDiagnosticsWriteError.destinationExists
                : ArchiveStartupDiagnosticsWriteError.createFailed
        }

        var descriptorIsOpen = true
        var createdIdentity: FileIdentity?
        do {
            var createdMetadata = stat()
            guard Darwin.fstat(descriptor, &createdMetadata) == 0,
                  isRegularFile(createdMetadata),
                  UInt64(createdMetadata.st_nlink) == 1 else {
                throw ArchiveStartupDiagnosticsWriteError.verificationFailed
            }
            createdIdentity = FileIdentity(createdMetadata)

            guard Darwin.fchmod(descriptor, ownerReadWrite) == 0 else {
                throw ArchiveStartupDiagnosticsWriteError.writeFailed
            }
            try writeAll(data, to: descriptor)
            guard Darwin.fsync(descriptor) == 0 else {
                throw ArchiveStartupDiagnosticsWriteError.writeFailed
            }
            guard try readAll(from: descriptor, expectedByteCount: data.count) == data else {
                throw ArchiveStartupDiagnosticsWriteError.verificationFailed
            }

            var finalMetadata = stat()
            var pathMetadata = stat()
            let pathStatus = destinationName.withCString { name in
                Darwin.fstatat(
                    parentDescriptor,
                    name,
                    &pathMetadata,
                    AT_SYMLINK_NOFOLLOW
                )
            }
            guard let createdIdentity,
                  Darwin.fstat(descriptor, &finalMetadata) == 0,
                  isRegularFile(finalMetadata),
                  FileIdentity(finalMetadata) == createdIdentity,
                  UInt64(finalMetadata.st_nlink) == 1,
                  finalMetadata.st_mode & permissionMask == ownerReadWrite,
                  finalMetadata.st_size == off_t(data.count),
                  pathStatus == 0,
                  isRegularFile(pathMetadata),
                  FileIdentity(pathMetadata) == createdIdentity,
                  UInt64(pathMetadata.st_nlink) == 1,
                  pathMetadata.st_mode & permissionMask == ownerReadWrite,
                  pathMetadata.st_size == off_t(data.count),
                  parentPathStillMatches(parentURL, expectedIdentity: parentIdentity),
                  Darwin.fsync(parentDescriptor) == 0 else {
                throw ArchiveStartupDiagnosticsWriteError.verificationFailed
            }

            let closeStatus = Darwin.close(descriptor)
            descriptorIsOpen = false
            guard closeStatus == 0 else {
                throw ArchiveStartupDiagnosticsWriteError.writeFailed
            }
        } catch let error as ArchiveStartupDiagnosticsWriteError {
            if descriptorIsOpen {
                _ = Darwin.close(descriptor)
                descriptorIsOpen = false
            }
            guard cleanupCreatedEntry(
                named: destinationName,
                expectedIdentity: createdIdentity,
                parentDescriptor: parentDescriptor
            ) else {
                throw ArchiveStartupDiagnosticsWriteError.cleanupFailed
            }
            throw error
        } catch {
            if descriptorIsOpen {
                _ = Darwin.close(descriptor)
            }
            guard cleanupCreatedEntry(
                named: destinationName,
                expectedIdentity: createdIdentity,
                parentDescriptor: parentDescriptor
            ) else {
                throw ArchiveStartupDiagnosticsWriteError.cleanupFailed
            }
            throw ArchiveStartupDiagnosticsWriteError.writeFailed
        }
    }

    private static func requireAbsentEntry(
        named name: String,
        in parentDescriptor: Int32
    ) throws {
        var metadata = stat()
        let status = name.withCString { entryName in
            Darwin.fstatat(
                parentDescriptor,
                entryName,
                &metadata,
                AT_SYMLINK_NOFOLLOW
            )
        }
        if status == 0 {
            throw ArchiveStartupDiagnosticsWriteError.destinationExists
        }
        guard errno == ENOENT else {
            throw ArchiveStartupDiagnosticsWriteError.createFailed
        }
    }

    private static func writeAll(_ data: Data, to descriptor: Int32) throws {
        try data.withUnsafeBytes { bytes in
            guard let baseAddress = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let written = Darwin.write(
                    descriptor,
                    baseAddress.advanced(by: offset),
                    bytes.count - offset
                )
                if written < 0, errno == EINTR {
                    continue
                }
                guard written > 0 else {
                    throw ArchiveStartupDiagnosticsWriteError.writeFailed
                }
                offset += written
            }
        }
    }

    private static func readAll(
        from descriptor: Int32,
        expectedByteCount: Int
    ) throws -> Data {
        guard Darwin.lseek(descriptor, 0, SEEK_SET) == 0 else {
            throw ArchiveStartupDiagnosticsWriteError.verificationFailed
        }
        var output = Data()
        output.reserveCapacity(expectedByteCount)
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while true {
            let readCount = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(descriptor, bytes.baseAddress, bytes.count)
            }
            if readCount < 0, errno == EINTR {
                continue
            }
            guard readCount >= 0 else {
                throw ArchiveStartupDiagnosticsWriteError.verificationFailed
            }
            guard readCount > 0 else { break }
            output.append(contentsOf: buffer.prefix(readCount))
            guard output.count <= expectedByteCount else {
                throw ArchiveStartupDiagnosticsWriteError.verificationFailed
            }
        }
        return output
    }

    private static func cleanupCreatedEntry(
        named name: String,
        expectedIdentity: FileIdentity?,
        parentDescriptor: Int32
    ) -> Bool {
        guard let expectedIdentity else { return false }
        var metadata = stat()
        let status = name.withCString { entryName in
            Darwin.fstatat(
                parentDescriptor,
                entryName,
                &metadata,
                AT_SYMLINK_NOFOLLOW
            )
        }
        if status != 0 {
            return errno == ENOENT
        }
        guard isRegularFile(metadata),
              FileIdentity(metadata) == expectedIdentity,
              UInt64(metadata.st_nlink) == 1 else {
            return false
        }
        let unlinkStatus = name.withCString { entryName in
            Darwin.unlinkat(parentDescriptor, entryName, 0)
        }
        return unlinkStatus == 0 && Darwin.fsync(parentDescriptor) == 0
    }

    private static func parentPathStillMatches(
        _ parentURL: URL,
        expectedIdentity: FileIdentity
    ) -> Bool {
        var metadata = stat()
        let status = parentURL.path.withCString { path in
            Darwin.lstat(path, &metadata)
        }
        return status == 0
            && isDirectory(metadata)
            && FileIdentity(metadata) == expectedIdentity
    }

    private static func isDirectory(_ metadata: stat) -> Bool {
        metadata.st_mode & S_IFMT == S_IFDIR
    }

    private static func isRegularFile(_ metadata: stat) -> Bool {
        metadata.st_mode & S_IFMT == S_IFREG
    }
}
