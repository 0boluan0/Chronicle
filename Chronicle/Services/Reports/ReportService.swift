//
//  ReportService.swift
//  Chronicle
//
//  Created by Chronicle on 2026/1/13.
//

import AppKit
import Combine
import CryptoKit
import Darwin
import Foundation

nonisolated enum CSVExportArtifactKind: String, Codable, Sendable {
    case activity
    case timesheet
}

/// Describes what Chronicle actually did to the selected CSV destination. The
/// value is persisted separately from localized presentation copy so a relaunch
/// can explain the previous export in the user's current language.
nonisolated enum CSVExportDisposition: String, Codable, Sendable {
    case createdNewFile = "created_new_file"
    case updatedOwnedFile = "updated_owned_file"
    case savedNumberedCopy = "saved_numbered_copy"
}

nonisolated struct CSVExportOwnershipReceipt: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 2

    let schemaVersion: Int
    let id: UUID
    let destinationIdentifier: String
    let artifactKind: CSVExportArtifactKind
    let fileName: String
    let fileIdentity: CoordinatedFileWriter.FileIdentity
    let contentSHA256: String
    let updatedAt: TimeInterval
}

/// Remembers only exact CSV bytes Chronicle successfully installed. A matching
/// app-local receipt permits a later stable-name replacement; missing, corrupt,
/// stale, or externally modified files are always treated as user-owned.
nonisolated final class CSVExportOwnershipStore: @unchecked Sendable {
    private static let defaultsKey = "reports.csvExportOwnershipReceipts"
    private static let maximumReceiptCount = 512
    private static let processLock = NSLock()

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func matchingFileNames(
        destinationIdentifier: String,
        artifactKind: CSVExportArtifactKind,
        baseFileName: String
    ) -> [String] {
        Self.processLock.lock()
        defer { Self.processLock.unlock() }
        let names = loadReceiptsLocked()
            .filter {
                $0.destinationIdentifier == destinationIdentifier
                    && $0.artifactKind == artifactKind
                    && Self.candidateIndex(fileName: $0.fileName, baseFileName: baseFileName) != nil
            }
            .sorted { lhs, rhs in
                let leftIndex = Self.candidateIndex(fileName: lhs.fileName, baseFileName: baseFileName) ?? .max
                let rightIndex = Self.candidateIndex(fileName: rhs.fileName, baseFileName: baseFileName) ?? .max
                if leftIndex != rightIndex { return leftIndex < rightIndex }
                return lhs.updatedAt > rhs.updatedAt
            }
            .map(\.fileName)
        var seen: Set<String> = []
        return names.filter { seen.insert($0).inserted }
    }

    func receipt(
        destinationIdentifier: String,
        artifactKind: CSVExportArtifactKind,
        fileName: String
    ) -> CSVExportOwnershipReceipt? {
        Self.processLock.lock()
        defer { Self.processLock.unlock() }
        return receiptLocked(
            destinationIdentifier: destinationIdentifier,
            artifactKind: artifactKind,
            fileName: fileName
        )
    }

    /// Authorizes only the exact receipt token captured before the baseline was
    /// read. If another writer records a newer token at any point, this stale
    /// operation fails closed instead of adopting that writer's authority.
    func authorizes(
        _ observedReceipt: CSVExportOwnershipReceipt,
        baseline: CoordinatedFileWriter.Baseline
    ) -> Bool {
        guard let data = baseline.originalData,
              let fileIdentity = baseline.identity else {
            return false
        }
        Self.processLock.lock()
        defer { Self.processLock.unlock() }
        let expectedHash = Self.contentSHA256(data)
        guard let receipt = receiptLocked(
            destinationIdentifier: observedReceipt.destinationIdentifier,
            artifactKind: observedReceipt.artifactKind,
            fileName: observedReceipt.fileName
        ), receipt == observedReceipt,
           observedReceipt.fileIdentity == fileIdentity,
           observedReceipt.contentSHA256 == expectedHash else {
            return false
        }
        return true
    }

    func matches(
        destinationIdentifier: String,
        artifactKind: CSVExportArtifactKind,
        fileName: String,
        baseline: CoordinatedFileWriter.Baseline
    ) -> Bool {
        guard let data = baseline.originalData,
              let fileIdentity = baseline.identity else {
            return false
        }
        Self.processLock.lock()
        defer { Self.processLock.unlock() }
        let expectedHash = Self.contentSHA256(data)
        guard let receipt = receiptLocked(
            destinationIdentifier: destinationIdentifier,
            artifactKind: artifactKind,
            fileName: fileName
        ), receipt.fileIdentity == fileIdentity,
           receipt.contentSHA256 == expectedHash else {
            return false
        }
        return true
    }

    func record(
        artifactKind: CSVExportArtifactKind,
        fileName: String,
        data: Data,
        proof: CoordinatedFileWriter.CommitProof,
        now: Date = Date()
    ) {
        guard Self.isSafeFileName(fileName),
              proof.url.lastPathComponent == fileName else { return }
        let destinationIdentifier = proof.destinationIdentifier
        Self.processLock.lock()
        defer { Self.processLock.unlock() }
        var receipts = loadReceiptsLocked().filter {
            !($0.destinationIdentifier == destinationIdentifier
                && $0.artifactKind == artifactKind
                && $0.fileName == fileName)
        }
        receipts.append(
            CSVExportOwnershipReceipt(
                schemaVersion: CSVExportOwnershipReceipt.currentSchemaVersion,
                id: UUID(),
                destinationIdentifier: destinationIdentifier,
                artifactKind: artifactKind,
                fileName: fileName,
                fileIdentity: proof.fileIdentity,
                contentSHA256: Self.contentSHA256(data),
                updatedAt: now.timeIntervalSince1970
            )
        )
        receipts.sort { $0.updatedAt < $1.updatedAt }
        if receipts.count > Self.maximumReceiptCount {
            receipts.removeFirst(receipts.count - Self.maximumReceiptCount)
        }
        saveReceiptsLocked(receipts)
    }

    /// Removes only the exact receipt a caller observed. A stale writer can
    /// therefore never erase a newer receipt committed by another operation.
    @discardableResult
    func invalidateIfCurrent(_ observedReceipt: CSVExportOwnershipReceipt) -> Bool {
        Self.processLock.lock()
        defer { Self.processLock.unlock() }
        guard receiptLocked(
            destinationIdentifier: observedReceipt.destinationIdentifier,
            artifactKind: observedReceipt.artifactKind,
            fileName: observedReceipt.fileName
        ) == observedReceipt else {
            return false
        }
        let current = loadReceiptsLocked()
        let retained = current.filter { $0 != observedReceipt }
        guard retained.count != current.count else { return false }
        saveReceiptsLocked(retained)
        return true
    }

    static func destinationIdentifier(for folderURL: URL) throws -> String {
        var metadata = stat()
        let result = folderURL.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else {
                errno = EINVAL
                return -1
            }
            return Darwin.lstat(path, &metadata)
        }
        guard result == 0 else {
            throw ReportError.writeFailed(
                "Could not inspect the selected CSV folder: \(String(cString: Darwin.strerror(errno)))"
            )
        }
        guard (metadata.st_mode & S_IFMT) == S_IFDIR else {
            throw ReportError.writeFailed("The selected CSV destination is not a regular directory.")
        }
        return "\(UInt64(metadata.st_dev)):\(UInt64(metadata.st_ino)):\(UInt64(metadata.st_gen))"
    }

    static func contentSHA256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func loadReceiptsLocked() -> [CSVExportOwnershipReceipt] {
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let receipts = try? JSONDecoder().decode([CSVExportOwnershipReceipt].self, from: data) else {
            return []
        }
        return receipts.filter(Self.isValid)
    }

    private func saveReceiptsLocked(_ receipts: [CSVExportOwnershipReceipt]) {
        guard let data = try? JSONEncoder().encode(receipts) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    private func receiptLocked(
        destinationIdentifier: String,
        artifactKind: CSVExportArtifactKind,
        fileName: String
    ) -> CSVExportOwnershipReceipt? {
        loadReceiptsLocked()
            .filter {
                $0.destinationIdentifier == destinationIdentifier
                    && $0.artifactKind == artifactKind
                    && $0.fileName == fileName
            }
            .max { $0.updatedAt < $1.updatedAt }
    }

    private static func isValid(_ receipt: CSVExportOwnershipReceipt) -> Bool {
        receipt.schemaVersion == CSVExportOwnershipReceipt.currentSchemaVersion
            && !receipt.destinationIdentifier.isEmpty
            && isSafeFileName(receipt.fileName)
            && receipt.contentSHA256.count == 64
            && receipt.contentSHA256.allSatisfy { "0123456789abcdef".contains($0) }
            && receipt.updatedAt.isFinite
    }

    private static func isSafeFileName(_ fileName: String) -> Bool {
        !fileName.isEmpty
            && !fileName.contains("/")
            && !fileName.contains("\0")
            && URL(fileURLWithPath: fileName).lastPathComponent == fileName
    }

    private static func candidateIndex(fileName: String, baseFileName: String) -> Int? {
        guard isSafeFileName(fileName), isSafeFileName(baseFileName) else { return nil }
        if fileName == baseFileName { return 0 }

        let baseURL = URL(fileURLWithPath: baseFileName)
        let stem = baseURL.deletingPathExtension().lastPathComponent
        let suffix = baseURL.pathExtension.isEmpty ? "" : ".\(baseURL.pathExtension)"
        let prefix = "\(stem) ("
        guard fileName.hasPrefix(prefix), fileName.hasSuffix(")\(suffix)") else { return nil }
        let numberStart = fileName.index(fileName.startIndex, offsetBy: prefix.count)
        let numberEnd = fileName.index(fileName.endIndex, offsetBy: -(suffix.count + 1))
        guard numberStart < numberEnd,
              let value = Int(fileName[numberStart..<numberEnd]),
              value > 0 else { return nil }
        return value
    }
}

enum ReportExportOperation: Hashable {
    case daily
    case weekly
    case csv
    case timesheet
}

private struct ReportExportTicket {
    let identifier: UUID
    let operation: ReportExportOperation
    let lease: ArchiveCriticalOperationCoordinator.Lease
}

private struct CSVWriteOutcome {
    let fileURL: URL
    let disposition: CSVExportDisposition
    let preservedConflictingFiles: Bool
}

private struct ReportRenderingContext {
    let languageIdentifier: String
    let template: String

    func text(_ key: String) -> String {
        AppLanguageManager.localizedString(key, languageIdentifier: languageIdentifier)
    }
}

final class ReportService: ObservableObject {
    static let shared = ReportService(
        database: .shared,
        aggregation: .shared,
        settings: .shared,
        countOverlaysInTotals: { AppState.shared.countOverlaysInTotals },
        windowTitlePolicy: {
            (
                mode: AppState.shared.windowTitlePrivacyMode,
                allowedBundleIds: Set(AppState.shared.windowTitleAllowedBundleIDs)
            )
        },
        reportLanguageIdentifier: { AppLanguageManager.shared.currentLanguage },
        archiveCriticalOperationCoordinator: .shared
    )

    private let queue: DispatchQueue
    private let database: DatabaseService
    private let aggregation: AggregationService
    private let settings: ReportSettings
    private let countOverlaysInTotals: () -> Bool
    private let windowTitlePolicy: () -> (mode: WindowTitlePrivacyMode, allowedBundleIds: Set<String>)
    private let reportLanguageIdentifier: () -> String
    private let fileWriter: CoordinatedFileWriter
    private let csvOwnershipStore: CSVExportOwnershipStore
    private let openWorkspaceURL: (URL) -> Bool
    private let folderAccessCoordinator: ReportFolderAccessCoordinator
    private let archiveCriticalOperationCoordinator: ArchiveCriticalOperationCoordinator
    private let exportOperationLock = NSLock()
    private var admittedExportOperations: [ReportExportOperation: UUID] = [:]

    @Published private(set) var activeExportOperations: Set<ReportExportOperation> = []

    private init(
        database: DatabaseService,
        aggregation: AggregationService,
        settings: ReportSettings,
        countOverlaysInTotals: @escaping () -> Bool,
        windowTitlePolicy: @escaping () -> (mode: WindowTitlePrivacyMode, allowedBundleIds: Set<String>),
        reportLanguageIdentifier: @escaping () -> String,
        fileWriter: CoordinatedFileWriter = CoordinatedFileWriter(),
        csvOwnershipStore: CSVExportOwnershipStore? = nil,
        openWorkspaceURL: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) },
        folderAccessCoordinator: ReportFolderAccessCoordinator = .live,
        archiveCriticalOperationCoordinator: ArchiveCriticalOperationCoordinator = .shared,
        queue: DispatchQueue = DispatchQueue(label: "com.chronicle.report", qos: .utility)
    ) {
        self.database = database
        self.aggregation = aggregation
        self.settings = settings
        self.countOverlaysInTotals = countOverlaysInTotals
        self.windowTitlePolicy = windowTitlePolicy
        self.reportLanguageIdentifier = reportLanguageIdentifier
        self.fileWriter = fileWriter
        self.csvOwnershipStore = csvOwnershipStore ?? settings.csvExportOwnershipStore
        self.openWorkspaceURL = openWorkspaceURL
        self.folderAccessCoordinator = folderAccessCoordinator
        self.archiveCriticalOperationCoordinator = archiveCriticalOperationCoordinator
        self.queue = queue
    }

#if DEBUG
    static func makeTestInstance(
        database: DatabaseService,
        settings: ReportSettings,
        countOverlaysInTotals: Bool = false,
        windowTitlePrivacyMode: WindowTitlePrivacyMode = .raw,
        allowedBundleIds: Set<String> = [],
        languageIdentifier: String = ReportTemplatePreset.defaultLanguageIdentifier,
        fileWriter: CoordinatedFileWriter = CoordinatedFileWriter(),
        csvOwnershipStore: CSVExportOwnershipStore? = nil,
        openWorkspaceURL: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) },
        folderAccessCoordinator: ReportFolderAccessCoordinator = .live,
        archiveCriticalOperationCoordinator: ArchiveCriticalOperationCoordinator = .init(),
        queue: DispatchQueue = DispatchQueue(label: "com.chronicle.report.test", qos: .utility)
    ) -> ReportService {
        ReportService(
            database: database,
            aggregation: .makeTestInstance(database: database),
            settings: settings,
            countOverlaysInTotals: { countOverlaysInTotals },
            windowTitlePolicy: { (windowTitlePrivacyMode, allowedBundleIds) },
            reportLanguageIdentifier: { languageIdentifier },
            fileWriter: fileWriter,
            csvOwnershipStore: csvOwnershipStore,
            openWorkspaceURL: openWorkspaceURL,
            folderAccessCoordinator: folderAccessCoordinator,
            archiveCriticalOperationCoordinator: archiveCriticalOperationCoordinator,
            queue: queue
        )
    }
#endif

    @discardableResult
    func generateDailyReport(
        date: Date,
        notes: String? = nil,
        completion: @escaping (Result<ReportExportResult, Error>) -> Void
    ) -> Bool {
        guard let ticket = beginExportOperation(.daily) else { return false }
        let renderingContext = makeRenderingContext(for: .daily)
        let destination = settings.destinationSnapshot(for: .daily)
        let overwriteExistingExport = settings.overwriteDailyExports
        queue.async {
            self.generateReport(
                kind: .daily,
                date: date,
                notes: notes,
                renderingContext: renderingContext,
                destination: destination,
                overwrite: overwriteExistingExport,
                exportTicket: ticket,
                completion: { result in
                    self.finishExportOperation(ticket, result: result, completion: completion)
                }
            )
        }
        return true
    }

    @discardableResult
    func generateWeeklyReport(
        for date: Date,
        notes: String? = nil,
        completion: @escaping (Result<ReportExportResult, Error>) -> Void
    ) -> Bool {
        guard let ticket = beginExportOperation(.weekly) else { return false }
        let renderingContext = makeRenderingContext(for: .weekly)
        let destination = settings.destinationSnapshot(for: .weekly)
        let overwriteExistingExport = settings.overwriteWeeklyExports
        queue.async {
            self.generateReport(
                kind: .weekly,
                date: date,
                notes: notes,
                renderingContext: renderingContext,
                destination: destination,
                overwrite: overwriteExistingExport,
                exportTicket: ticket,
                completion: { result in
                    self.finishExportOperation(ticket, result: result, completion: completion)
                }
            )
        }
        return true
    }

    func previewDailyReport(
        date: Date,
        notes: String? = nil,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        let renderingContext = makeRenderingContext(for: .daily)
        queue.async {
            self.buildReportContent(
                kind: .daily,
                date: date,
                notes: notes,
                renderingContext: renderingContext,
                completion: completion
            )
        }
    }

    func previewWeeklyReport(
        for date: Date,
        notes: String? = nil,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        let renderingContext = makeRenderingContext(for: .weekly)
        queue.async {
            self.buildReportContent(
                kind: .weekly,
                date: date,
                notes: notes,
                renderingContext: renderingContext,
                completion: completion
            )
        }
    }

    func autoExportIfNeeded(currentDate: Date) {
        if settings.enableAutoDailyExport {
            let exportDate = Self.completedAutoExportDate(
                for: .daily,
                currentDate: currentDate
            )
            let dayKey = Self.dayKey(for: exportDate)
            if Self.shouldAttemptAutoExport(
                currentKey: dayKey,
                lastAttemptKey: settings.lastAutoAttemptKey(for: .daily),
                lastExportedKey: settings.lastExportedDay,
                lastAttemptAt: settings.lastAutoAttemptAt(for: .daily),
                lastAttemptFailed: settings.lastDailyExportIsError,
                now: currentDate
            ) {
                let started = generateDailyReport(date: exportDate) { result in
                    switch result {
                    case .success(let info):
                        self.settings.recordExportSuccess(kind: .daily, fileName: info.fileName)
                        AppLogger.log("Auto daily export created: \(info.fileName)", category: "report")
                    case .failure(let error):
                        _ = Self.autoExportFailureMessage(kind: .daily, error: error)
                        self.settings.recordExportFailure(kind: .daily)
                    }
                }
                if started {
                    settings.recordAutoAttempt(kind: .daily, key: dayKey, date: currentDate)
                }
            }
        }

        if settings.enableAutoWeeklyExport {
            let exportDate = Self.completedAutoExportDate(
                for: .weekly,
                currentDate: currentDate
            )
            let weekKey = Self.weekKey(for: exportDate)
            if Self.shouldAttemptAutoExport(
                currentKey: weekKey,
                lastAttemptKey: settings.lastAutoAttemptKey(for: .weekly),
                lastExportedKey: settings.lastExportedWeek,
                lastAttemptAt: settings.lastAutoAttemptAt(for: .weekly),
                lastAttemptFailed: settings.lastWeeklyExportIsError,
                now: currentDate
            ) {
                let started = generateWeeklyReport(for: exportDate) { result in
                    switch result {
                    case .success(let info):
                        self.settings.recordExportSuccess(kind: .weekly, fileName: info.fileName)
                        AppLogger.log("Auto weekly export created: \(info.fileName)", category: "report")
                    case .failure(let error):
                        _ = Self.autoExportFailureMessage(kind: .weekly, error: error)
                        self.settings.recordExportFailure(kind: .weekly)
                    }
                }
                if started {
                    settings.recordAutoAttempt(kind: .weekly, key: weekKey, date: currentDate)
                }
            }
        }
    }

    @discardableResult
    func exportCSV(
        range: CSVExportRange,
        columns: [CSVExportColumn] = CSVExportColumn.defaultColumns,
        completion: @escaping (Result<ReportExportResult, Error>) -> Void
    ) -> Bool {
        guard let ticket = beginExportOperation(.csv) else { return false }
        let destination = settings.destinationSnapshot(for: .csv)
        let replaceOwnedExport = settings.replaceOwnedCsvExports
        let exportCalendar = Calendar.current
        let bounds = range.bounds(calendar: exportCalendar)
        let fileName = range.fileName(timeZone: exportCalendar.timeZone)
        let operationCompletion: (Result<ReportExportResult, Error>) -> Void = { result in
            self.finishExportOperation(ticket, result: result, completion: completion)
        }
        queue.async {
            let group = DispatchGroup()
            var activities: [ActivityRow] = []
            var tags: [TagRow] = []
            var fetchError: Error?

            group.enter()
            self.database.fetchActivitiesOverlappingRange(start: bounds.start, end: bounds.end) { result in
                switch result {
                case .success(let rows):
                    activities = rows
                case .failure(let error):
                    fetchError = error
                }
                group.leave()
            }

            group.enter()
            self.database.fetchTags { result in
                switch result {
                case .success(let rows):
                    tags = rows
                case .failure(let error):
                    fetchError = error
                }
                group.leave()
            }

            group.notify(queue: self.queue) {
                if let fetchError {
                    operationCompletion(.failure(fetchError))
                    return
                }
                let content = self.buildCSV(
                    activities: activities,
                    tags: tags,
                    rangeStart: bounds.start,
                    rangeEnd: bounds.end,
                    columns: columns
                )
                do {
                    let outcome = try self.writeCSV(
                        content: content,
                        destination: destination,
                        fileName: fileName,
                        replaceOwnedExport: replaceOwnedExport,
                        artifactKind: .activity,
                        exportTicket: ticket
                    )
                    operationCompletion(
                        .success(
                            ReportExportResult(
                                fileURL: outcome.fileURL,
                                fileName: outcome.fileURL.lastPathComponent,
                                disposition: outcome.disposition,
                                preservedConflictingFiles: outcome.preservedConflictingFiles
                            )
                        )
                    )
                } catch {
                    operationCompletion(.failure(error))
                }
            }
        }
        return true
    }

    @discardableResult
    func exportTimesheet(
        range: CSVExportRange,
        completion: @escaping (Result<ReportExportResult, Error>) -> Void
    ) -> Bool {
        guard let ticket = beginExportOperation(.timesheet) else { return false }
        let destination = settings.destinationSnapshot(for: .csv)
        let replaceOwnedExport = settings.replaceOwnedCsvExports
        let exportCalendar = Calendar.current
        let bounds = range.bounds(calendar: exportCalendar)
        let fileName = "timesheet-\(range.fileName(timeZone: exportCalendar.timeZone))"
        let operationCompletion: (Result<ReportExportResult, Error>) -> Void = { result in
            self.finishExportOperation(ticket, result: result, completion: completion)
        }
        queue.async {
            let group = DispatchGroup()
            var activities: [ActivityRow] = []
            var tags: [TagRow] = []
            var fetchError: Error?

            group.enter()
            self.database.fetchActivitiesOverlappingRange(start: bounds.start, end: bounds.end) { result in
                switch result {
                case .success(let rows):
                    activities = rows
                case .failure(let error):
                    fetchError = error
                }
                group.leave()
            }

            group.enter()
            self.database.fetchTags { result in
                switch result {
                case .success(let rows):
                    tags = rows
                case .failure(let error):
                    fetchError = error
                }
                group.leave()
            }

            group.notify(queue: self.queue) {
                if let fetchError {
                    operationCompletion(.failure(fetchError))
                    return
                }
                let content = self.buildTimesheetCSV(
                    activities: activities,
                    tags: tags,
                    rangeStart: bounds.start,
                    rangeEnd: bounds.end
                )
                do {
                    let outcome = try self.writeCSV(
                        content: content,
                        destination: destination,
                        fileName: fileName,
                        replaceOwnedExport: replaceOwnedExport,
                        artifactKind: .timesheet,
                        exportTicket: ticket
                    )
                    operationCompletion(
                        .success(
                            ReportExportResult(
                                fileURL: outcome.fileURL,
                                fileName: outcome.fileURL.lastPathComponent,
                                disposition: outcome.disposition,
                                preservedConflictingFiles: outcome.preservedConflictingFiles
                            )
                        )
                    )
                } catch {
                    operationCompletion(.failure(error))
                }
            }
        }
        return true
    }

    private func beginExportOperation(_ operation: ReportExportOperation) -> ReportExportTicket? {
        exportOperationLock.lock()
        guard admittedExportOperations[operation] == nil,
              let lease = archiveCriticalOperationCoordinator.begin(.reportExport) else {
            exportOperationLock.unlock()
            return nil
        }
        let ticket = ReportExportTicket(
            identifier: UUID(),
            operation: operation,
            lease: lease
        )
        admittedExportOperations[operation] = ticket.identifier
        exportOperationLock.unlock()
        publishExportOperation(operation, isActive: true)
        return ticket
    }

    private func finishExportOperation(
        _ ticket: ReportExportTicket,
        result: Result<ReportExportResult, Error>,
        completion: @escaping (Result<ReportExportResult, Error>) -> Void
    ) {
        exportOperationLock.lock()
        let ownsActiveSlot = admittedExportOperations[ticket.operation] == ticket.identifier
        if ownsActiveSlot {
            admittedExportOperations.removeValue(forKey: ticket.operation)
        }
        exportOperationLock.unlock()
        if ownsActiveSlot {
            publishExportOperation(ticket.operation, isActive: false)
        }
        completion(result)
        ticket.lease.finish()
    }

    private func publishExportOperation(_ operation: ReportExportOperation, isActive: Bool) {
        let update = {
            if isActive {
                self.activeExportOperations.insert(operation)
            } else {
                self.activeExportOperations.remove(operation)
            }
        }
        if Thread.isMainThread {
            update()
        } else {
            DispatchQueue.main.async(execute: update)
        }
    }

    func openDailyFolder() -> Result<Void, Error> {
        openFolder(kind: .daily)
    }

    func openWeeklyFolder() -> Result<Void, Error> {
        openFolder(kind: .weekly)
    }

    func openCsvFolder() -> Result<Void, Error> {
        openFolder(kind: .csv)
    }

    private func makeRenderingContext(for kind: ReportKind) -> ReportRenderingContext {
        let languageIdentifier = reportLanguageIdentifier()
        return ReportRenderingContext(
            languageIdentifier: languageIdentifier,
            template: settings.templateSnapshot(
                for: kind,
                languageIdentifier: languageIdentifier
            )
        )
    }

    private func generateReport(
        kind: ReportKind,
        date: Date,
        notes: String?,
        renderingContext: ReportRenderingContext,
        destination: ReportFolderSelectionSnapshot,
        overwrite: Bool,
        exportTicket: ReportExportTicket,
        completion: @escaping (Result<ReportExportResult, Error>) -> Void
    ) {
        buildReportContent(
            kind: kind,
            date: date,
            notes: notes,
            renderingContext: renderingContext
        ) { result in
            switch result {
            case .success(let content):
                do {
                    let fileName = self.fileName(for: kind, date: date)
                    let finalURL = try self.writeMarkdown(
                        content: content,
                        destination: destination,
                        fileName: fileName,
                        managedBlockID: self.managedBlockID(for: kind, date: date),
                        overwrite: overwrite,
                        exportTicket: exportTicket
                    )
                    self.updateLastExport(for: kind, date: date)
                    completion(.success(ReportExportResult(fileURL: finalURL, fileName: finalURL.lastPathComponent)))
                } catch {
                    completion(.failure(error))
                }
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    private func buildReportContent(
        kind: ReportKind,
        date: Date,
        notes: String?,
        renderingContext: ReportRenderingContext,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        let bounds = rangeBounds(for: kind, date: date)
        let filters = AggregationFilters(
            includeIdle: true,
            countOverlaysInTotals: countOverlaysInTotals(),
            tagId: nil,
            appName: nil,
            bundleId: nil,
            searchQuery: nil
        )
        let group = DispatchGroup()
        var summary: AggregationSummary?
        var topApps: [TopItem] = []
        var topTags: [TopItem] = []
        var timelineItems: [TimelineItem] = []
        var tags: [TagRow] = []
        var fetchError: Error?
        let fetchLock = NSLock()

        group.enter()
        aggregation.computeSummary(rangeStart: bounds.start, rangeEnd: bounds.end, filters: filters) { result in
            fetchLock.lock()
            defer {
                fetchLock.unlock()
                group.leave()
            }
            switch result {
            case .success(let value):
                summary = value
            case .failure(let error):
                fetchError = error
            }
        }

        group.enter()
        aggregation.computeTopApps(
            rangeStart: bounds.start,
            rangeEnd: bounds.end,
            filters: filters,
            limit: 10,
            includeIdle: false
        ) { result in
            fetchLock.lock()
            defer {
                fetchLock.unlock()
                group.leave()
            }
            switch result {
            case .success(let items):
                topApps = items
            case .failure(let error):
                fetchError = error
            }
        }

        group.enter()
        aggregation.computeTopTags(
            rangeStart: bounds.start,
            rangeEnd: bounds.end,
            filters: filters,
            limit: 10,
            includeIdle: false
        ) { result in
            fetchLock.lock()
            defer {
                fetchLock.unlock()
                group.leave()
            }
            switch result {
            case .success(let items):
                topTags = items
            case .failure(let error):
                fetchError = error
            }
        }

        group.enter()
        aggregation.fetchTimelineItems(rangeStart: bounds.start, rangeEnd: bounds.end, filters: filters) { result in
            fetchLock.lock()
            defer {
                fetchLock.unlock()
                group.leave()
            }
            switch result {
            case .success(let items):
                timelineItems = items
            case .failure(let error):
                fetchError = error
            }
        }

        group.enter()
        aggregation.fetchTags { result in
            fetchLock.lock()
            defer {
                fetchLock.unlock()
                group.leave()
            }
            switch result {
            case .success(let rows):
                tags = rows
            case .failure(let error):
                fetchError = error
            }
        }

        group.notify(queue: queue) {
            if let fetchError {
                completion(.failure(fetchError))
                return
            }

            let activities = timelineItems.compactMap { item -> ActivityRow? in
                if case .activity(let activity) = item { return activity }
                return nil
            }
            let markers = timelineItems.compactMap { item -> MarkerRow? in
                if case .marker(let marker) = item { return marker }
                return nil
            }
            let markerSpans = timelineItems.compactMap { item -> MarkerSpanRow? in
                if case .markerSpan(let span) = item { return span }
                return nil
            }

            let stats = ReportStats(
                totalSeconds: summary?.totalSeconds ?? 0,
                activeSeconds: summary?.activeSeconds ?? 0,
                idleSeconds: summary?.idleSeconds ?? 0,
                sessionsCount: summary?.sessionsCount ?? 0,
                topApps: topApps.map { ReportBucket(name: $0.name, seconds: $0.durationSeconds) },
                topTags: topTags.map { ReportBucket(name: $0.name, seconds: $0.durationSeconds) }
            )

            let content = self.renderReport(
                kind: kind,
                date: date,
                notes: notes,
                stats: stats,
                activities: activities,
                markers: markers,
                markerSpans: markerSpans,
                tags: tags,
                renderingContext: renderingContext
            )

            completion(.success(content))
        }
    }

    private func fetchMarkers(
        for kind: ReportKind,
        start: Int64,
        end: Int64,
        completion: @escaping (Result<[MarkerRow], Error>) -> Void
    ) {
        switch kind {
        case .daily:
            database.fetchMarkersForDay(dayStart: start, dayEnd: end, completion: completion)
        case .weekly:
            database.fetchMarkersOverlappingRange(start: start, end: end, completion: completion)
        }
    }

    private func updateLastExport(for kind: ReportKind, date: Date) {
        let update = {
            switch kind {
            case .daily:
                self.settings.lastExportedDay = Self.dayKey(for: date)
            case .weekly:
                self.settings.lastExportedWeek = Self.weekKey(for: date)
            }
        }

        if Thread.isMainThread {
            update()
        } else {
            DispatchQueue.main.async {
                update()
            }
        }
    }

    private func renderReport(
        kind: ReportKind,
        date: Date,
        notes: String?,
        stats: ReportStats,
        activities: [ActivityRow],
        markers: [MarkerRow],
        markerSpans: [MarkerSpanRow],
        tags: [TagRow],
        renderingContext: ReportRenderingContext
    ) -> String {
        let topAppsTable = markdownTable(
            headers: [
                renderingContext.text("reports.content.table.app"),
                renderingContext.text("reports.content.table.duration"),
                renderingContext.text("reports.content.table.active_percent")
            ],
            rows: stats.topApps.map { app in
                [
                    app.name,
                    formatDuration(app.seconds, renderingContext: renderingContext),
                    percentString(app.seconds, stats.activeSeconds)
                ]
            },
            renderingContext: renderingContext
        )
        let topTagsTable = markdownTable(
            headers: [
                renderingContext.text("reports.content.table.tag"),
                renderingContext.text("reports.content.table.duration"),
                renderingContext.text("reports.content.table.active_percent")
            ],
            rows: stats.topTags.map { tag in
                [
                    tag.name,
                    formatDuration(tag.seconds, renderingContext: renderingContext),
                    percentString(tag.seconds, stats.activeSeconds)
                ]
            },
            renderingContext: renderingContext
        )
        let markerList = markdownMarkerList(markers, kind: kind, renderingContext: renderingContext)
        let markerSpanList = markdownMarkerSpanList(
            markerSpans,
            kind: kind,
            renderingContext: renderingContext
        )
        let bounds = rangeBounds(for: kind, date: date)
        let timelineBullets = markdownTimelineBullets(
            activities,
            rangeStart: bounds.start,
            rangeEnd: bounds.end,
            renderingContext: renderingContext
        )
        let longActivityBlocks = markdownLongActivityBlocks(
            activities,
            tags: tags,
            rangeStart: bounds.start,
            rangeEnd: bounds.end,
            renderingContext: renderingContext
        )
        let highSwitchFrequencyPeriods = markdownHighSwitchFrequencyPeriods(
            activities,
            kind: kind,
            rangeStart: bounds.start,
            rangeEnd: bounds.end,
            renderingContext: renderingContext
        )
        let topTagsSessionTable = markdownTopTagSessionTable(
            activities,
            tags: tags,
            rangeStart: bounds.start,
            rangeEnd: bounds.end,
            renderingContext: renderingContext
        )
        let weekId = Self.weekKey(for: date)

        let trimmedNotes = notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let values: [String: String] = [
            "date": Self.dayKey(for: date),
            "week_id": weekId,
            "week_range": reportWeekRangeText(for: date, renderingContext: renderingContext),
            "total_time": formatDuration(stats.totalSeconds, renderingContext: renderingContext),
            "active_time": formatDuration(stats.activeSeconds, renderingContext: renderingContext),
            "idle_time": formatDuration(stats.idleSeconds, renderingContext: renderingContext),
            "sessions_count": "\(stats.sessionsCount)",
            "top_apps_table": topAppsTable,
            "top_tags_table": topTagsTable,
            "markers_list": markerList,
            "marker_spans": markerSpanList,
            "timeline_bullets": timelineBullets,
            "long_activity_blocks": longActivityBlocks,
            "high_switch_frequency_periods": highSwitchFrequencyPeriods,
            // Keep rendering user-authored templates saved with the legacy placeholders.
            "deep_work_blocks": longActivityBlocks,
            "peak_switch_slots": highSwitchFrequencyPeriods,
            "top_tags_session_table": topTagsSessionTable,
            "notes": trimmedNotes,
            "notes_placeholder": renderingContext.text("reports.notes_placeholder")
        ]

        return TemplateRenderer.render(template: renderingContext.template, values: values)
    }

    private func writeMarkdown(
        content: String,
        destination: ReportFolderSelectionSnapshot,
        fileName: String,
        managedBlockID: String,
        overwrite: Bool,
        exportTicket: ReportExportTicket
    ) throws -> URL {
        defer { withExtendedLifetime(exportTicket) {} }
        return try withSecurityScopedFolder(destination: destination) { folderURL in
            let targetURL = folderURL.appendingPathComponent(fileName)
            let finalURL = overwrite ? targetURL : uniqueURL(for: targetURL)
            let writer = ManagedMarkdownBlockWriter(blockID: managedBlockID)
            do {
                let output: String
                let baseline: CoordinatedFileWriter.Baseline
                if overwrite {
                    baseline = try fileWriter.baseline(at: finalURL)
                } else {
                    // `uniqueURL` selects a currently unused name. Preserve that intent even if
                    // another app creates it before commit: O_EXCL must report a conflict instead
                    // of turning a non-overwriting export into an overwrite.
                    baseline = try fileWriter.newFileBaseline(at: finalURL)
                }
                if let originalData = baseline.originalData {
                    guard let existing = String(data: originalData, encoding: .utf8) else {
                        throw ReportError.writeFailed(
                            "The existing report is not valid UTF-8: \(finalURL.path)"
                        )
                    }
                    output = try writer.replacingManagedBlock(in: existing, content: content)
                } else {
                    output = writer.createDocument(content: content)
                }
                try fileWriter.write(Data(output.utf8), ifUnchanged: baseline)
            } catch let error as ManagedMarkdownBlockWriter.Error {
                throw error
            } catch let error as CoordinatedFileWriter.Error {
                throw error
            } catch {
                throw ReportError.writeFailed(UserFacingErrorMessage.technicalDescription(for: error))
            }
            return finalURL
        }
    }

    private func managedBlockID(for kind: ReportKind, date: Date) -> String {
        switch kind {
        case .daily:
            return "report-daily-\(Self.dayKey(for: date))"
        case .weekly:
            return "weekly-\(Self.weekKey(for: date))"
        }
    }

    private func writeCSV(
        content: String,
        destination: ReportFolderSelectionSnapshot,
        fileName: String,
        replaceOwnedExport: Bool,
        artifactKind: CSVExportArtifactKind,
        exportTicket: ReportExportTicket
    ) throws -> CSVWriteOutcome {
        defer { withExtendedLifetime(exportTicket) {} }
        return try withSecurityScopedFolder(destination: destination) { folderURL in
            let data = Data(content.utf8)
            let destinationIdentifier = try CSVExportOwnershipStore.destinationIdentifier(for: folderURL)
            let targetURL = folderURL.appendingPathComponent(fileName)

            var preservedConflictingFiles = false
            if replaceOwnedExport {
                var ownedCandidateNames = [fileName]
                ownedCandidateNames.append(
                    contentsOf: csvOwnershipStore.matchingFileNames(
                        destinationIdentifier: destinationIdentifier,
                        artifactKind: artifactKind,
                        baseFileName: fileName
                    ).filter { $0 != fileName }
                )

                for candidateName in ownedCandidateNames {
                    let candidateURL = folderURL.appendingPathComponent(candidateName)
                    let observedReceipt = csvOwnershipStore.receipt(
                        destinationIdentifier: destinationIdentifier,
                        artifactKind: artifactKind,
                        fileName: candidateName
                    )
                    let baseline: CoordinatedFileWriter.Baseline
                    do {
                        baseline = try fileWriter.baseline(at: candidateURL)
                    } catch let error as CoordinatedFileWriter.Error {
                        guard Self.isOccupiedCSVName(error) else { throw error }
                        if let observedReceipt {
                            csvOwnershipStore.invalidateIfCurrent(observedReceipt)
                        }
                        preservedConflictingFiles = true
                        continue
                    }

                    guard baseline.existed else {
                        if let observedReceipt {
                            csvOwnershipStore.invalidateIfCurrent(observedReceipt)
                        }
                        continue
                    }
                    guard let observedReceipt,
                          csvOwnershipStore.authorizes(
                              observedReceipt,
                              baseline: baseline
                          ) else {
                        if let observedReceipt {
                            csvOwnershipStore.invalidateIfCurrent(observedReceipt)
                        }
                        preservedConflictingFiles = true
                        continue
                    }

                    do {
                        let proof = try fileWriter.write(data, ifUnchanged: baseline)
                        csvOwnershipStore.record(
                            artifactKind: artifactKind,
                            fileName: candidateName,
                            data: data,
                            proof: proof
                        )
                        return CSVWriteOutcome(
                            fileURL: candidateURL,
                            disposition: .updatedOwnedFile,
                            preservedConflictingFiles: preservedConflictingFiles
                        )
                    } catch let error as CoordinatedFileWriter.Error {
                        guard Self.isOccupiedCSVName(error) else { throw error }
                        csvOwnershipStore.invalidateIfCurrent(observedReceipt)
                        preservedConflictingFiles = true
                    }
                }
            }

            for index in 0..<10_000 {
                let candidateURL = Self.csvCandidateURL(for: targetURL, index: index)
                let baseline: CoordinatedFileWriter.Baseline
                do {
                    baseline = try fileWriter.newFileBaseline(at: candidateURL)
                } catch let error as CoordinatedFileWriter.Error {
                    guard Self.isOccupiedCSVName(error) else { throw error }
                    preservedConflictingFiles = true
                    continue
                }

                do {
                    let proof = try fileWriter.write(data, ifUnchanged: baseline)
                    csvOwnershipStore.record(
                        artifactKind: artifactKind,
                        fileName: candidateURL.lastPathComponent,
                        data: data,
                        proof: proof
                    )
                    return CSVWriteOutcome(
                        fileURL: candidateURL,
                        disposition: index == 0 ? .createdNewFile : .savedNumberedCopy,
                        preservedConflictingFiles: preservedConflictingFiles
                    )
                } catch let error as CoordinatedFileWriter.Error {
                    guard Self.isOccupiedCSVName(error) else { throw error }
                    preservedConflictingFiles = true
                } catch {
                    throw ReportError.writeFailed(UserFacingErrorMessage.technicalDescription(for: error))
                }
            }

            throw ReportError.writeFailed(
                "Chronicle could not reserve a safe numbered CSV filename in the selected folder."
            )
        }
    }

    private static func isOccupiedCSVName(_ error: CoordinatedFileWriter.Error) -> Bool {
        switch error {
        case .concurrentModification, .unsupportedFileType:
            return true
        case .coordinatedURLChanged,
             .coordinationFailed,
             .readFailed,
             .writeFailed,
             .cleanupFailed:
            return false
        }
    }

    private static func csvCandidateURL(for baseURL: URL, index: Int) -> URL {
        guard index > 0 else { return baseURL }
        let baseName = baseURL.deletingPathExtension().lastPathComponent
        let suffix = baseURL.pathExtension.isEmpty ? "" : ".\(baseURL.pathExtension)"
        return baseURL.deletingLastPathComponent()
            .appendingPathComponent("\(baseName) (\(index))\(suffix)")
    }

    private func uniqueURL(for url: URL) -> URL {
        if !FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        let baseName = url.deletingPathExtension().lastPathComponent
        let suffix = url.pathExtension.isEmpty ? "" : ".\(url.pathExtension)"
        var index = 1
        while true {
            let candidate = url.deletingLastPathComponent()
                .appendingPathComponent("\(baseName) (\(index))\(suffix)")
            if !FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            index += 1
        }
    }

    private func withSecurityScopedFolder<T>(
        destination: ReportFolderSelectionSnapshot,
        _ block: (URL) throws -> T
    ) throws -> T {
        let kind = destination.kind
        if AppRuntime.isUITestMode, let uiTestFolder = AppRuntime.resolvedUITestFolderURL() {
            try? FileManager.default.createDirectory(at: uiTestFolder, withIntermediateDirectories: true)
            do {
                let value = try block(uiTestFolder)
                settings.setDiagnostics(
                    ReportExportDiagnostics(
                        resolvedURL: uiTestFolder.path,
                        bookmarkStale: false,
                        startAccessing: nil,
                        userFacingErrorMessage: nil
                    ),
                    for: kind,
                    ifCurrent: destination.bookmarkData
                )
                return value
            } catch {
                settings.setDiagnostics(
                    ReportExportDiagnostics(
                        resolvedURL: uiTestFolder.path,
                        bookmarkStale: false,
                        startAccessing: nil,
                        userFacingErrorMessage: safeDiagnosticMessage(
                            for: error,
                            context: "Use UI-test report destination failed"
                        )
                    ),
                    for: kind,
                    ifCurrent: destination.bookmarkData
                )
                throw error
            }
        }

        guard let bookmarkData = destination.bookmarkData else {
            let error = ReportError.missingFolderSelection
            settings.setDiagnostics(
                ReportExportDiagnostics(
                    resolvedURL: nil,
                    bookmarkStale: nil,
                    startAccessing: nil,
                    userFacingErrorMessage: safeDiagnosticMessage(
                        for: error,
                        context: "Resolve report destination without a selected folder"
                    )
                ),
                for: kind,
                ifCurrent: destination.bookmarkData
            )
            throw error
        }

        var preparedMetadata: ReportFolderAccessMetadata?
        var diagnosticsExpectedBookmarkData = bookmarkData
        do {
            let access = try folderAccessCoordinator.withAccess(
                bookmarkData: bookmarkData,
                sandboxed: AppRuntime.isAppSandboxed
            ) { url, metadata in
                preparedMetadata = metadata
                if let refreshed = metadata.refreshedBookmarkData {
                    if settings.replaceBookmarkData(
                        refreshed,
                        for: kind,
                        ifCurrent: bookmarkData
                    ) {
                        diagnosticsExpectedBookmarkData = refreshed
                    }
                }
                return try block(url)
            }
            settings.setDiagnostics(
                ReportExportDiagnostics(
                    resolvedURL: access.metadata.url.path,
                    bookmarkStale: access.metadata.bookmarkWasStale,
                    startAccessing: access.metadata.securityScopeState == .acquired ? true : nil,
                    userFacingErrorMessage: nil
                ),
                for: kind,
                ifCurrent: diagnosticsExpectedBookmarkData
            )
            return access.value
        } catch {
            let surfacedError: Error
            let resolvedURL: String?
            let bookmarkWasStale: Bool?
            let startAccessing: Bool?

            if let accessError = error as? ReportFolderAccessError {
                surfacedError = reportError(for: accessError)
                resolvedURL = accessError.resolvedURL?.path
                bookmarkWasStale = accessError.bookmarkWasStale
                switch accessError {
                case .securityScopeDenied:
                    startAccessing = false
                case .refreshFailed:
                    startAccessing = AppRuntime.isAppSandboxed ? true : nil
                case .resolutionFailed:
                    startAccessing = nil
                }
            } else {
                surfacedError = error
                resolvedURL = preparedMetadata?.url.path
                bookmarkWasStale = preparedMetadata?.bookmarkWasStale
                startAccessing = preparedMetadata?.securityScopeState == .acquired ? true : nil
            }

            settings.setDiagnostics(
                ReportExportDiagnostics(
                    resolvedURL: resolvedURL,
                    bookmarkStale: bookmarkWasStale,
                    startAccessing: startAccessing,
                    userFacingErrorMessage: safeDiagnosticMessage(
                        for: surfacedError,
                        context: "Use report destination failed"
                    )
                ),
                for: kind,
                ifCurrent: diagnosticsExpectedBookmarkData
            )
            throw surfacedError
        }
    }

    private func openFolder(kind: ReportFolderKind) -> Result<Void, Error> {
        do {
            let destination = settings.destinationSnapshot(for: kind)
            let opened = try withSecurityScopedFolder(destination: destination) { url in
                openWorkspaceURL(url)
            }
            guard opened else { throw ReportError.openFailed }
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    private func reportError(for error: ReportFolderAccessError) -> ReportError {
        switch error {
        case .securityScopeDenied:
            return .permissionDenied
        case .resolutionFailed, .refreshFailed:
            return .bookmarkResolveFailed(error.technicalMessage)
        }
    }

    private func safeDiagnosticMessage(for error: Error, context: String) -> String {
        UserFacingErrorMessage.loggedMessage(
            for: error,
            context: context,
            category: "report"
        )
    }

    private func rangeBounds(for kind: ReportKind, date: Date) -> (start: Int64, end: Int64) {
        switch kind {
        case .daily:
            let calendar = Calendar.autoupdatingCurrent
            let startDate = calendar.startOfDay(for: date)
            let endDate = calendar.date(byAdding: .day, value: 1, to: startDate) ?? date
            return (start: Int64(startDate.timeIntervalSince1970), end: Int64(endDate.timeIntervalSince1970))
        case .weekly:
            var calendar = Calendar(identifier: .iso8601)
            calendar.timeZone = .autoupdatingCurrent
            let interval = calendar.dateInterval(of: .weekOfYear, for: date)
            let startDate = interval?.start ?? calendar.startOfDay(for: date)
            let endDate = interval?.end ?? date
            return (start: Int64(startDate.timeIntervalSince1970), end: Int64(endDate.timeIntervalSince1970))
        }
    }

    private func markdownTable(
        headers: [String],
        rows: [[String]],
        renderingContext: ReportRenderingContext
    ) -> String {
        guard !rows.isEmpty else {
            return "_\(renderingContext.text("reports.content.no_data"))_"
        }
        let headerRow = "| " + headers.map(Self.escapeUntrustedMarkdownInline).joined(separator: " | ") + " |"
        let divider = "| " + headers.map { _ in "---" }.joined(separator: " | ") + " |"
        let body = rows.map { row in
            "| " + row.map(Self.escapeUntrustedMarkdownInline).joined(separator: " | ") + " |"
        }.joined(separator: "\n")
        return [headerRow, divider, body].joined(separator: "\n")
    }

    private func markdownMarkerList(
        _ markers: [MarkerRow],
        kind: ReportKind,
        renderingContext: ReportRenderingContext
    ) -> String {
        guard !markers.isEmpty else {
            return "- \(renderingContext.text("reports.content.none"))"
        }
        let sorted = markers.sorted { $0.timestamp < $1.timestamp }
        switch kind {
        case .daily:
            return sorted.map {
                let timeText = TimeFormatters.timeText(for: $0.timestamp, includeSeconds: false)
                return "- \(timeText) \(Self.escapeUntrustedMarkdownInline($0.text))"
            }.joined(separator: "\n")
        case .weekly:
            return sorted.map {
                let dateText = Self.dayKey(for: Date(timeIntervalSince1970: TimeInterval($0.timestamp)))
                let timeText = TimeFormatters.timeText(for: $0.timestamp, includeSeconds: false)
                return "- \(dateText) \(timeText) \(Self.escapeUntrustedMarkdownInline($0.text))"
            }.joined(separator: "\n")
        }
    }

    private func markdownMarkerSpanList(
        _ spans: [MarkerSpanRow],
        kind: ReportKind,
        renderingContext: ReportRenderingContext
    ) -> String {
        guard !spans.isEmpty else {
            return "- \(renderingContext.text("reports.content.none"))"
        }
        let sorted = spans.sorted { $0.startTime < $1.startTime }
        let now = Int64(Date().timeIntervalSince1970)
        switch kind {
        case .daily:
            return sorted.map { span in
                let end = span.endTime ?? now
                let range = span.endTime == nil
                    ? "\(TimeFormatters.timeText(for: span.startTime, includeSeconds: false))–…"
                    : TimeFormatters.timeRange(start: span.startTime, end: end)
                let duration = formatDuration(end - span.startTime, renderingContext: renderingContext)
                return "- \(range) (\(duration)) \(Self.escapeUntrustedMarkdownInline(span.text))"
            }.joined(separator: "\n")
        case .weekly:
            return sorted.map { span in
                let end = span.endTime ?? now
                let dateText = Self.dayKey(for: Date(timeIntervalSince1970: TimeInterval(span.startTime)))
                let range = span.endTime == nil
                    ? "\(TimeFormatters.timeText(for: span.startTime, includeSeconds: false))–…"
                    : TimeFormatters.timeRange(start: span.startTime, end: end)
                let duration = formatDuration(end - span.startTime, renderingContext: renderingContext)
                return "- \(dateText) \(range) (\(duration)) \(Self.escapeUntrustedMarkdownInline(span.text))"
            }.joined(separator: "\n")
        }
    }

    private func markdownTimelineBullets(
        _ activities: [ActivityRow],
        rangeStart: Int64,
        rangeEnd: Int64,
        renderingContext: ReportRenderingContext
    ) -> String {
        let policy = currentWindowTitlePolicy()
        let sorted = activities.sorted { $0.startTime < $1.startTime }
        guard !sorted.isEmpty else {
            return "- \(renderingContext.text("reports.content.none"))"
        }
        return sorted.compactMap { activity in
            let start = max(activity.startTime, rangeStart)
            let end = min(activity.endTime, rangeEnd)
            guard end > start else { return nil }
            let range = TimeFormatters.timeRange(start: start, end: end)
            let duration = formatDuration(end - start, renderingContext: renderingContext)
            let title = sanitizeWindowTitleForExport(activity, policy: policy)
                .map(Self.escapeUntrustedMarkdownInline) ?? ""
            let suffix = title.isEmpty ? "" : " — \(title)"
            let idleLabel = activity.isIdle
                ? " (\(renderingContext.text("reports.content.idle")))"
                : ""
            return "- \(range) \(Self.escapeUntrustedMarkdownInline(activity.appName))\(idleLabel) (\(duration))\(suffix)"
        }.joined(separator: "\n")
    }

    private func markdownLongActivityBlocks(
        _ activities: [ActivityRow],
        tags: [TagRow],
        rangeStart: Int64,
        rangeEnd: Int64,
        renderingContext: ReportRenderingContext
    ) -> String {
        let blocks = WorkBlockInsightBuilder.build(
            activities: activities,
            tags: tags,
            rangeStart: rangeStart,
            rangeEnd: rangeEnd,
            untaggedTitle: renderingContext.text("reports.closeout.brief.blocks_untagged")
        )
        guard !blocks.isEmpty else {
            return "- \(renderingContext.text("reports.content.none"))"
        }
        return blocks.map { block in
            let range = TimeFormatters.timeRange(start: block.startTime, end: block.endTime)
            let duration = formatDuration(
                block.endTime - block.startTime,
                renderingContext: renderingContext
            )
            let apps = reportWorkBlockApps(block, renderingContext: renderingContext)
            return "- \(range) (\(duration)) \(Self.escapeUntrustedMarkdownInline(block.title)) · \(reportWorkBlockSessionCount(block.sessionCount, renderingContext: renderingContext))\(apps)"
        }.joined(separator: "\n")
    }

    private func reportWorkBlockSessionCount(
        _ count: Int,
        renderingContext: ReportRenderingContext
    ) -> String {
        let key = count == 1
            ? "reports.content.session.one"
            : "reports.content.session.other"
        return String(format: renderingContext.text(key), count)
    }

    private func reportWorkBlockApps(
        _ block: WorkBlockInsight,
        renderingContext: ReportRenderingContext
    ) -> String {
        let apps = block.appNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !apps.isEmpty else { return "" }
        let appList = apps.prefix(3)
            .map(Self.escapeUntrustedMarkdownInline)
            .joined(separator: ", ")
        return " · \(String(format: renderingContext.text("reports.content.apps"), appList))"
    }

    /// Automatic capture fields are plain text, even inside a Markdown report. User-authored
    /// report notes remain deliberate Markdown and are inserted separately without this escape.
    nonisolated static func escapeUntrustedMarkdownInline(_ value: String) -> String {
        let flattened = value
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        let markdownMetacharacters = Set<Character>("\\`*_{}[]()#+-.!|")
        var escaped = ""
        escaped.reserveCapacity(flattened.count)
        for character in flattened {
            switch character {
            case "&":
                escaped.append("&amp;")
            case "<":
                escaped.append("&lt;")
            case ">":
                escaped.append("&gt;")
            default:
                if markdownMetacharacters.contains(character) {
                    escaped.append("\\")
                }
                escaped.append(character)
            }
        }
        return escaped
    }

    private func markdownHighSwitchFrequencyPeriods(
        _ activities: [ActivityRow],
        kind: ReportKind,
        rangeStart: Int64,
        rangeEnd: Int64,
        renderingContext: ReportRenderingContext
    ) -> String {
        let slots = computeSwitchHotSlots(
            activities: activities,
            rangeStart: rangeStart,
            rangeEnd: rangeEnd
        )
        guard !slots.isEmpty else {
            return "- \(renderingContext.text("reports.content.none"))"
        }
        return slots.map { slot in
            let start = Date(timeIntervalSince1970: TimeInterval(slot.start))
            let end = Date(timeIntervalSince1970: TimeInterval(slot.end))
            let rangeText: String
            if kind == .daily {
                rangeText = "\(Self.hourMinuteFormatter.string(from: start))-\(Self.hourMinuteFormatter.string(from: end))"
            } else {
                rangeText = "\(Self.dayKey(for: start)) \(Self.hourMinuteFormatter.string(from: start))-\(Self.hourMinuteFormatter.string(from: end))"
            }
            let key = slot.count == 1
                ? "reports.content.switch.one"
                : "reports.content.switch.other"
            return "- \(rangeText): \(String(format: renderingContext.text(key), slot.count))"
        }.joined(separator: "\n")
    }

    private func markdownTopTagSessionTable(
        _ activities: [ActivityRow],
        tags: [TagRow],
        rangeStart: Int64,
        rangeEnd: Int64,
        renderingContext: ReportRenderingContext
    ) -> String {
        let rows = computeTagSessionRows(
            activities: activities,
            tags: tags,
            rangeStart: rangeStart,
            rangeEnd: rangeEnd,
            untaggedName: renderingContext.text("reports.closeout.brief.blocks_untagged")
        )
        return markdownTable(
            headers: [
                renderingContext.text("reports.content.table.tag"),
                renderingContext.text("reports.content.table.sessions"),
                renderingContext.text("reports.content.table.duration")
            ],
            rows: rows.map { row in
                [
                    row.tagName,
                    "\(row.sessionCount)",
                    formatDuration(row.durationSeconds, renderingContext: renderingContext)
                ]
            },
            renderingContext: renderingContext
        )
    }

    private func computeSwitchHotSlots(
        activities: [ActivityRow],
        rangeStart: Int64,
        rangeEnd: Int64
    ) -> [SwitchSlot] {
        let sorted = activities
            .filter { !$0.isIdle && $0.endTime > $0.startTime }
            .map { activity in
                ActivitySwitchSlice(
                    start: max(activity.startTime, rangeStart),
                    end: min(activity.endTime, rangeEnd),
                    appName: activity.appName
                )
            }
            .filter { $0.end > $0.start }
            .sorted { $0.start < $1.start }

        guard sorted.count > 1 else { return [] }

        let calendar = Calendar.autoupdatingCurrent
        var counts: [Int64: Int] = [:]

        for index in 1..<sorted.count {
            let previous = sorted[index - 1]
            let current = sorted[index]
            guard previous.appName != current.appName else { continue }
            let at = Date(timeIntervalSince1970: TimeInterval(current.start))
            let components = calendar.dateComponents([.year, .month, .day, .hour], from: at)
            guard let hourStartDate = calendar.date(from: components) else { continue }
            let hourStart = Int64(hourStartDate.timeIntervalSince1970)
            counts[hourStart, default: 0] += 1
        }

        return counts
            .map { key, value in
                SwitchSlot(start: key, end: key + 3600, count: value)
            }
            .sorted {
                if $0.count == $1.count {
                    return $0.start < $1.start
                }
                return $0.count > $1.count
            }
            .prefix(3)
            .map { $0 }
    }

    private func computeTagSessionRows(
        activities: [ActivityRow],
        tags: [TagRow],
        rangeStart: Int64,
        rangeEnd: Int64,
        untaggedName: String
    ) -> [TagSessionRow] {
        let tagLookup = Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0.name) })
        var rowsByName: [String: TagSessionRow] = [:]

        let sorted = activities
            .filter { !$0.isIdle && $0.endTime > $0.startTime }
            .sorted { $0.startTime < $1.startTime }

        for activity in sorted {
            let start = max(activity.startTime, rangeStart)
            let end = min(activity.endTime, rangeEnd)
            guard end > start else { continue }
            let duration = end - start
            let resolvedTagId = activity.effectiveTagId ?? activity.tagId
            let tagName = resolvedTagId.flatMap { tagLookup[$0] } ?? untaggedName
            let current = rowsByName[tagName] ?? TagSessionRow(
                tagName: tagName,
                sessionCount: 0,
                durationSeconds: 0
            )
            rowsByName[tagName] = TagSessionRow(
                tagName: tagName,
                sessionCount: current.sessionCount + 1,
                durationSeconds: current.durationSeconds + duration
            )
        }

        return rowsByName.values.sorted {
            if $0.durationSeconds == $1.durationSeconds {
                return $0.tagName.localizedCaseInsensitiveCompare($1.tagName) == .orderedAscending
            }
            return $0.durationSeconds > $1.durationSeconds
        }
    }

    private func formatDuration(
        _ seconds: Int64,
        renderingContext: ReportRenderingContext
    ) -> String {
        if seconds < 60 {
            return String(
                format: renderingContext.text("reports.content.duration.seconds"),
                max(0, seconds)
            )
        }
        if seconds < 3600 {
            let minutes = seconds / 60
            let remaining = seconds % 60
            return String(
                format: renderingContext.text("reports.content.duration.minutes_seconds"),
                minutes,
                remaining
            )
        }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        return String(
            format: renderingContext.text("reports.content.duration.hours_minutes"),
            hours,
            minutes
        )
    }

    private func percentString(_ part: Int64, _ total: Int64) -> String {
        guard total > 0 else { return "0%" }
        let percent = Double(part) / Double(total) * 100
        return String(format: "%.0f%%", percent)
    }

    private func fileName(for kind: ReportKind, date: Date) -> String {
        switch kind {
        case .daily:
            return "\(Self.dayKey(for: date))-report.md"
        case .weekly:
            return "\(Self.weekKey(for: date)).md"
        }
    }

    static func dayKey(for date: Date, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        dayFormatter(timeZone: timeZone).string(from: date)
    }

    static func weekKey(for date: Date, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = timeZone
        let week = calendar.component(.weekOfYear, from: date)
        let year = calendar.component(.yearForWeekOfYear, from: date)
        return String(format: "%d-W%02d", year, week)
    }

    static func weekRangeText(for date: Date, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = timeZone
        let interval = calendar.dateInterval(of: .weekOfYear, for: date)
        let start = interval?.start ?? date
        let end = (interval?.end ?? date).addingTimeInterval(-1)
        let formatter = dayFormatter(timeZone: timeZone)
        return "\(formatter.string(from: start)) ~ \(formatter.string(from: end))"
    }

    private func reportWeekRangeText(
        for date: Date,
        timeZone: TimeZone = .autoupdatingCurrent,
        renderingContext: ReportRenderingContext
    ) -> String {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = timeZone
        let interval = calendar.dateInterval(of: .weekOfYear, for: date)
        let start = interval?.start ?? date
        let end = (interval?.end ?? date).addingTimeInterval(-1)
        let formatter = Self.dayFormatter(timeZone: timeZone)
        return String(
            format: renderingContext.text("reports.content.week_range"),
            formatter.string(from: start),
            formatter.string(from: end)
        )
    }

    static let autoExportRetryInterval: TimeInterval = 15 * 60

    /// Automatic exports run at startup, activation, and calendar-day changes. Always point
    /// those triggers at a period whose recording window has already closed; exporting the
    /// current day/week would persist an early snapshot and suppress the completed report.
    static func completedAutoExportDate(
        for kind: ReportKind,
        currentDate: Date,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> Date {
        switch kind {
        case .daily:
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let todayStart = calendar.startOfDay(for: currentDate)
            return calendar.date(byAdding: .day, value: -1, to: todayStart)
                ?? currentDate.addingTimeInterval(-86_400)
        case .weekly:
            var calendar = Calendar(identifier: .iso8601)
            calendar.timeZone = timeZone
            let currentWeekStart = calendar.dateInterval(of: .weekOfYear, for: currentDate)?.start
                ?? calendar.startOfDay(for: currentDate)
            return calendar.date(byAdding: .weekOfYear, value: -1, to: currentWeekStart)
                ?? currentDate.addingTimeInterval(-7 * 86_400)
        }
    }

    static func shouldAttemptAutoExport(
        currentKey: String,
        lastAttemptKey: String?,
        lastExportedKey: String?,
        lastAttemptAt: Double = 0,
        lastAttemptFailed: Bool = false,
        now: Date = Date(),
        retryInterval: TimeInterval = autoExportRetryInterval
    ) -> Bool {
        if lastExportedKey == currentKey {
            return false
        }
        guard lastAttemptKey == currentKey else {
            return true
        }
        guard lastAttemptFailed else {
            return false
        }
        // Older builds did not persist an attempt timestamp. Let a recorded
        // failure recover once instead of suppressing auto export for the rest
        // of the day or week.
        guard lastAttemptAt > 0 else {
            return true
        }
        return now.timeIntervalSince1970 - lastAttemptAt >= max(0, retryInterval)
    }

    static func autoExportFailureMessage(
        kind: ReportKind,
        error: Error,
        bundle: Bundle = AppLanguageManager.shared.bundle
    ) -> String {
        let key: String
        let context: String
        switch kind {
        case .daily:
            key = "reports.auto_daily.failed"
            context = "Auto daily export failed"
        case .weekly:
            key = "reports.auto_weekly.failed"
            context = "Auto weekly export failed"
        }
        let safeMessage = UserFacingErrorMessage.loggedMessage(
            for: error,
            context: context,
            category: "report",
            bundle: bundle
        )
        let format = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String(format: format, safeMessage)
    }

    private static func dayFormatter(timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        return formatter
    }

    private static let hourMinuteFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        return formatter
    }()

    private func buildCSV(
        activities: [ActivityRow],
        tags: [TagRow],
        rangeStart: Int64,
        rangeEnd: Int64,
        columns: [CSVExportColumn]
    ) -> String {
        let policy = currentWindowTitlePolicy()
        let selectedColumns = columns.isEmpty ? CSVExportColumn.defaultColumns : columns
        let tagLookup = Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0.name) })
        let header = selectedColumns.map(\.rawValue)
        var lines = [header.joined(separator: ",")]

        let sorted = activities.sorted { $0.startTime < $1.startTime }
        for activity in sorted {
            let start = max(activity.startTime, rangeStart)
            let end = min(activity.endTime, rangeEnd)
            guard end > start else { continue }
            let duration = end - start
            let tagName = activity.tagId.flatMap { tagLookup[$0] } ?? "Untagged"
            let ruleTagName = activity.ruleTagId.flatMap { tagLookup[$0] } ?? ""
            let effectiveTagName = activity.effectiveTagId.flatMap { tagLookup[$0] } ?? ""

            let tagIdValue = activity.tagId.map { String($0) } ?? ""
            let ruleTagIdValue = activity.ruleTagId.map { String($0) } ?? ""
            let userTagOverrideValue = activity.userTagOverrideId.map { String($0) } ?? ""
            let effectiveTagIdValue = activity.effectiveTagId.map { String($0) } ?? ""

            let fields: [String] = selectedColumns.map { column in
                switch column {
                case .startTime:
                    return String(start)
                case .endTime:
                    return String(end)
                case .duration:
                    return String(duration)
                case .appName:
                    return csvEscape(activity.appName)
                case .bundleId:
                    return csvEscape(activity.bundleId ?? "")
                case .windowTitle:
                    return csvEscape(sanitizeWindowTitleForExport(activity, policy: policy) ?? "")
                case .tagId:
                    return tagIdValue
                case .ruleTagId:
                    return ruleTagIdValue
                case .userTagOverrideId:
                    return userTagOverrideValue
                case .effectiveTagId:
                    return effectiveTagIdValue
                case .tagName:
                    return csvEscape(tagName)
                case .ruleTagName:
                    return csvEscape(ruleTagName)
                case .effectiveTagName:
                    return csvEscape(effectiveTagName)
                case .isIdle:
                    return activity.isIdle ? "1" : "0"
                }
            }
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    private func buildTimesheetCSV(
        activities: [ActivityRow],
        tags: [TagRow],
        rangeStart: Int64,
        rangeEnd: Int64
    ) -> String {
        struct Bucket {
            var tagId: Int64?
            var tagName: String
            var sessionCount: Int
            var activeSeconds: Int64
        }

        var buckets: [String: Bucket] = [:]
        let tagLookup = Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0.name) })
        let sorted = activities.sorted { $0.startTime < $1.startTime }

        for activity in sorted {
            if activity.isIdle { continue }
            let start = max(activity.startTime, rangeStart)
            let end = min(activity.endTime, rangeEnd)
            guard end > start else { continue }
            let duration = end - start

            let resolvedTagId = activity.effectiveTagId ?? activity.tagId
            let resolvedTagName = resolvedTagId.flatMap { tagLookup[$0] } ?? "Untagged"
            let bucketKey: String
            if let resolvedTagId {
                bucketKey = "id:\(resolvedTagId)"
            } else {
                bucketKey = "name:\(resolvedTagName)"
            }

            var bucket = buckets[bucketKey] ?? Bucket(
                tagId: resolvedTagId,
                tagName: resolvedTagName,
                sessionCount: 0,
                activeSeconds: 0
            )
            bucket.sessionCount += 1
            bucket.activeSeconds += duration
            buckets[bucketKey] = bucket
        }

        let header = "tag_id,tag_name,session_count,active_seconds,active_hours"
        var lines: [String] = [header]
        let ordered = buckets.values.sorted { lhs, rhs in
            if lhs.activeSeconds == rhs.activeSeconds {
                return lhs.tagName.localizedCaseInsensitiveCompare(rhs.tagName) == .orderedAscending
            }
            return lhs.activeSeconds > rhs.activeSeconds
        }

        for bucket in ordered {
            let tagIdText = bucket.tagId.map(String.init) ?? ""
            let hours = Double(bucket.activeSeconds) / 3600.0
            lines.append(
                [
                    tagIdText,
                    csvEscape(bucket.tagName),
                    String(bucket.sessionCount),
                    String(bucket.activeSeconds),
                    String(format: "%.2f", hours)
                ].joined(separator: ",")
            )
        }

        return lines.joined(separator: "\n")
    }

    private func currentWindowTitlePolicy() -> (mode: WindowTitlePrivacyMode, allowedBundleIds: Set<String>) {
        windowTitlePolicy()
    }

    private func sanitizeWindowTitleForExport(
        _ activity: ActivityRow,
        policy: (mode: WindowTitlePrivacyMode, allowedBundleIds: Set<String>)
    ) -> String? {
        ActivityTracker.sanitizeWindowTitle(
            activity.windowTitle,
            bundleId: activity.bundleId,
            mode: policy.mode,
            allowedBundleIds: policy.allowedBundleIds
        )
    }

    func csvEscape(_ value: String) -> String {
        let firstVisibleCharacter = value.first { !$0.isWhitespace }
        let safeValue: String
        if let firstVisibleCharacter, "=+-@".contains(firstVisibleCharacter) {
            safeValue = "'" + value
        } else {
            safeValue = value
        }
        if safeValue.contains(",") || safeValue.contains("\"") || safeValue.contains("\n") || safeValue.contains("\r") {
            let escaped = safeValue.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        return safeValue
    }
}

enum ReportKind: Equatable {
    case daily
    case weekly
}

enum CSVExportColumn: String, CaseIterable, Identifiable {
    case startTime = "start_time"
    case endTime = "end_time"
    case duration = "duration"
    case appName = "app_name"
    case bundleId = "bundle_id"
    case windowTitle = "window_title"
    case tagId = "tag_id"
    case ruleTagId = "rule_tag_id"
    case userTagOverrideId = "user_tag_override_id"
    case effectiveTagId = "effective_tag_id"
    case tagName = "tag_name"
    case ruleTagName = "rule_tag_name"
    case effectiveTagName = "effective_tag_name"
    case isIdle = "is_idle"

    var id: String { rawValue }

    var titleKey: String {
        "reports.csv.field.\(rawValue)"
    }

    static var defaultColumns: [CSVExportColumn] {
        Self.allCases
    }

    static var defaultStorageValue: String {
        defaultColumns.map(\.rawValue).joined(separator: ",")
    }

    static func decodeStorageValue(_ raw: String) -> [CSVExportColumn] {
        let tokens = raw
            .split(separator: ",")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        let selected = Set(tokens)
        let columns = Self.allCases.filter { selected.contains($0.rawValue) }
        return columns.isEmpty ? defaultColumns : columns
    }

    static func encodeStorageValue(_ columns: [CSVExportColumn]) -> String {
        let normalized = columns.isEmpty ? defaultColumns : columns
        return normalized.map(\.rawValue).joined(separator: ",")
    }
}

private extension ReportKind {
    var folderKind: ReportFolderKind {
        switch self {
        case .daily:
            return .daily
        case .weekly:
            return .weekly
        }
    }
}

enum CSVExportRange {
    case day(Date)
    case week(Date)
    case month(Date)
    case custom(start: Date, end: Date)

    var bounds: (start: Int64, end: Int64) {
        bounds(calendar: .autoupdatingCurrent)
    }

    func bounds(calendar: Calendar) -> (start: Int64, end: Int64) {
        switch self {
        case .day(let date):
            return DateRangeMode.day.bounds(for: date, calendar: calendar)
        case .week(let date):
            var isoCalendar = Calendar(identifier: .iso8601)
            isoCalendar.timeZone = calendar.timeZone
            return DateRangeMode.week.bounds(for: date, calendar: isoCalendar)
        case .month(let date):
            return DateRangeMode.month.bounds(for: date, calendar: calendar)
        case .custom(let start, let end):
            let startDate = calendar.startOfDay(for: start)
            let endBase = calendar.startOfDay(for: end)
            let endDate = calendar.date(byAdding: .day, value: 1, to: endBase) ?? endBase
            return (
                start: Int64(startDate.timeIntervalSince1970),
                end: Int64(endDate.timeIntervalSince1970)
            )
        }
    }

    var fileName: String {
        fileName(timeZone: .autoupdatingCurrent)
    }

    func fileName(timeZone: TimeZone) -> String {
        switch self {
        case .day(let date):
            return "\(ReportService.dayKey(for: date, timeZone: timeZone)).csv"
        case .week(let date):
            return "\(ReportService.weekKey(for: date, timeZone: timeZone)).csv"
        case .month(let date):
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM"
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
            return "\(formatter.string(from: date)).csv"
        case .custom(let start, let end):
            let startText = ReportService.dayKey(for: start, timeZone: timeZone)
            let endText = ReportService.dayKey(for: end, timeZone: timeZone)
            return "\(startText)_to_\(endText).csv"
        }
    }
}

struct ReportExportResult {
    let fileURL: URL
    let fileName: String
    let disposition: CSVExportDisposition?
    let preservedConflictingFiles: Bool

    init(
        fileURL: URL,
        fileName: String,
        disposition: CSVExportDisposition? = nil,
        preservedConflictingFiles: Bool = false
    ) {
        self.fileURL = fileURL
        self.fileName = fileName
        self.disposition = disposition
        self.preservedConflictingFiles = preservedConflictingFiles
    }
}

enum ReportError: LocalizedError {
    case missingFolderSelection
    case permissionDenied
    case openFailed
    case writeFailed(String)
    case bookmarkResolveFailed(String)

    var errorDescription: String? {
        UserFacingErrorMessage.message(for: self)
    }
}

private struct ReportStats {
    let totalSeconds: Int64
    let activeSeconds: Int64
    let idleSeconds: Int64
    let sessionsCount: Int
    let topApps: [ReportBucket]
    let topTags: [ReportBucket]
}

private struct ReportBucket {
    let name: String
    let seconds: Int64
}

private struct SwitchSlot {
    let start: Int64
    let end: Int64
    let count: Int
}

private struct ActivitySwitchSlice {
    let start: Int64
    let end: Int64
    let appName: String
}

private struct TagSessionRow {
    let tagName: String
    let sessionCount: Int
    let durationSeconds: Int64
}
