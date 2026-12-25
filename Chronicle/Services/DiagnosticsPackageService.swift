//
//  DiagnosticsPackageService.swift
//  Chronicle
//
//  Created by Chronicle on 2026/02/25.
//

import Combine
import Foundation

final class DiagnosticsPackageService {
    static let shared = DiagnosticsPackageService()

    typealias HealthCheckRunner = (@escaping (Result<HealthCheckReport, Error>) -> Void) -> Void
    typealias HealthReportAugmenter = (
        _ report: HealthCheckReport,
        _ reportDestinationHealth: ReportDestinationHealthEvaluation
    ) -> HealthCheckReport
    typealias ReportDestinationEvaluator = (
        _ snapshot: ReportDestinationHealthSnapshot,
        _ sandboxed: Bool
    ) -> ReportDestinationHealthEvaluation

    private nonisolated static let defaultReportDestinationQueue = DispatchQueue(
        label: "com.chronicle.diagnostics.report-destinations",
        qos: .utility
    )

    private let healthCheckRunner: HealthCheckRunner
    private let healthReportAugmenter: HealthReportAugmenter
    private let reportSettings: ReportSettings
    private let reportDestinationEvaluator: ReportDestinationEvaluator
    private let reportDestinationQueue: DispatchQueue
    private let isAppSandboxed: Bool
    private let runtimeErrorPresenceProvider: () -> DiagnosticsRuntimeErrorPresence
    private let archiveRecoveryPresenceProvider: () -> DiagnosticsArchiveRecoveryPresence
    private let nowProvider: () -> Date

    init(
        healthCheckRunner: @escaping HealthCheckRunner = { completion in
            DatabaseService.shared.runHealthChecks(completion: completion)
        },
        healthReportAugmenter: @escaping HealthReportAugmenter = { report, destinationHealth in
            HealthCheckService.augmentedReport(
                from: report,
                runtimePerformance: RuntimePerformanceMonitor.shared.currentSnapshot(),
                reportDestinationHealth: destinationHealth
            )
        },
        reportSettings: ReportSettings? = nil,
        reportDestinationEvaluator: @escaping ReportDestinationEvaluator = { snapshot, sandboxed in
            ReportDestinationHealthProbe.live.evaluate(
                snapshot: snapshot,
                sandboxed: sandboxed
            )
        },
        reportDestinationQueue: DispatchQueue? = nil,
        isAppSandboxed: Bool = AppRuntime.isAppSandboxed,
        runtimeErrorPresenceProvider: @escaping () -> DiagnosticsRuntimeErrorPresence = {
            DiagnosticsRuntimeErrorPresence(
                archiveStartupErrorMessage: AppState.shared.archiveStartupErrorMessage,
                lastDbErrorMessage: AppState.shared.lastDbErrorMessage
            )
        },
        archiveRecoveryPresenceProvider: @escaping () -> DiagnosticsArchiveRecoveryPresence = {
            DiagnosticsArchiveRecoveryPresence(
                observedCount: AppState.shared.archiveRecoveryObservedCount,
                lastObservedAt: AppState.shared.lastArchiveRecoveryObservedAt,
                noticePending: AppState.shared.archiveRecoveryNotice != nil
            )
        },
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.healthCheckRunner = healthCheckRunner
        self.healthReportAugmenter = healthReportAugmenter
        self.reportSettings = reportSettings ?? .shared
        self.reportDestinationEvaluator = reportDestinationEvaluator
        self.reportDestinationQueue = reportDestinationQueue ?? Self.defaultReportDestinationQueue
        self.isAppSandboxed = isAppSandboxed
        self.runtimeErrorPresenceProvider = runtimeErrorPresenceProvider
        self.archiveRecoveryPresenceProvider = archiveRecoveryPresenceProvider
        self.nowProvider = nowProvider
    }

    func buildDiagnosticsJSON(completion: @escaping (Result<Data, Error>) -> Void) {
        let destinationSnapshot = ReportDestinationHealthSnapshot(
            dailyBookmark: reportSettings.dailyFolderBookmark,
            weeklyBookmark: reportSettings.weeklyFolderBookmark
        )
        let destinationEvaluator = reportDestinationEvaluator
        let destinationQueue = reportDestinationQueue
        let sandboxed = isAppSandboxed
        let settings = reportSettings
        let augmenter = healthReportAugmenter
        healthCheckRunner { result in
            switch result {
            case .success(let report):
                destinationQueue.async {
                    let evaluated = destinationEvaluator(
                        destinationSnapshot,
                        sandboxed
                    )
                    DispatchQueue.main.async {
                        let reconciled = HealthCheckService.reconcileDestinationHealth(
                            evaluated,
                            snapshot: destinationSnapshot,
                            settings: settings
                        )
                        let augmented = augmenter(report, reconciled)
                        self.finishDiagnostics(
                            healthSnapshot: Self.healthSnapshot(from: augmented),
                            completion: completion
                        )
                    }
                }
            case .failure:
                DispatchQueue.main.async {
                    self.finishDiagnostics(
                        healthSnapshot: DiagnosticsHealthSnapshot(
                            checkedAt: nil,
                            issues: [
                                DiagnosticsHealthIssue(
                                    severity: "error",
                                    message: "Health check failed",
                                    // A localized error can contain SQL, captured titles, notes, app
                                    // identities, or arbitrary paths. The diagnostics contract records
                                    // failure state without exporting that untrusted text.
                                    details: nil
                                )
                            ],
                            metrics: [:]
                        ),
                        completion: completion
                    )
                }
            }
        }
    }

    private static func healthSnapshot(from report: HealthCheckReport) -> DiagnosticsHealthSnapshot {
        DiagnosticsHealthSnapshot(
            checkedAt: iso8601String(for: report.checkedAt),
            issues: report.issues.map {
                DiagnosticsHealthIssue(
                    severity: $0.severity.rawValue,
                    message: $0.message,
                    details: DiagnosticsRedaction.redactHomePath(in: $0.details)
                )
            },
            metrics: report.metrics
        )
    }

    private func finishDiagnostics(
        healthSnapshot: DiagnosticsHealthSnapshot,
        completion: @escaping (Result<Data, Error>) -> Void
    ) {
        do {
            let payload = DiagnosticsPayload.make(
                health: healthSnapshot,
                runtimeErrors: runtimeErrorPresenceProvider(),
                archiveRecovery: archiveRecoveryPresenceProvider(),
                generatedAt: nowProvider()
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            completion(.success(try encoder.encode(payload)))
        } catch {
            completion(.failure(error))
        }
    }

    static func defaultFileName(for date: Date = Date()) -> String {
        "chronicle-diagnostics-\(fileTimestampFormatter.string(from: date)).json"
    }

    fileprivate static func iso8601String(for date: Date) -> String {
        iso8601Formatter.string(from: date)
    }

    private static let iso8601Formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let fileTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        return formatter
    }()
}

struct FeedbackBundleResult {
    let folderURL: URL
    let templateURL: URL
    let diagnosticsURL: URL
}

enum FeedbackBundleError: Error, Equatable {
    case cancelled
}

final class FeedbackBundleService: ObservableObject {
    static let shared = FeedbackBundleService()

    @Published private(set) var isCreating = false

    private typealias Completion = (Result<FeedbackBundleResult, Error>) -> Void

    private struct ActiveCreation {
        let id: UUID
        let completion: Completion
        let criticalOperation: ArchiveCriticalOperationCoordinator.Lease
        var baseFolderURL: URL?
        var cleanupFolderURL: URL?
    }

    private let diagnosticsService: DiagnosticsPackageService
    private let archiveCriticalOperationCoordinator: ArchiveCriticalOperationCoordinator
    private let baseFolderProvider: () -> URL
    private let nowProvider: () -> Date
    private let fileManager: FileManager
    private let queue: DispatchQueue
    private let stagingFolderDidCreate: ((URL) -> Void)?
    private let stateLock = NSLock()
    private var activeCreation: ActiveCreation?

    init(
        diagnosticsService: DiagnosticsPackageService = .shared,
        archiveCriticalOperationCoordinator: ArchiveCriticalOperationCoordinator = .shared,
        baseFolderProvider: @escaping () -> URL = {
            URL(fileURLWithPath: DatabaseService.shared.databasePath)
                .deletingLastPathComponent()
                .appendingPathComponent("feedback", isDirectory: true)
        },
        nowProvider: @escaping () -> Date = Date.init,
        fileManager: FileManager = .default,
        queue: DispatchQueue = DispatchQueue(label: "com.chronicle.feedback-bundle", qos: .utility),
        stagingFolderDidCreate: ((URL) -> Void)? = nil
    ) {
        self.diagnosticsService = diagnosticsService
        self.archiveCriticalOperationCoordinator = archiveCriticalOperationCoordinator
        self.baseFolderProvider = baseFolderProvider
        self.nowProvider = nowProvider
        self.fileManager = fileManager
        self.queue = queue
        self.stagingFolderDidCreate = stagingFolderDidCreate
    }

    @discardableResult
    func createBundle(completion: @escaping (Result<FeedbackBundleResult, Error>) -> Void) -> Bool {
        let creationID = UUID()
        guard let criticalOperation = archiveCriticalOperationCoordinator.begin(
            .feedbackBundleCreation
        ) else {
            return false
        }
        let admitted = withStateLock {
            guard activeCreation == nil else { return false }
            activeCreation = ActiveCreation(
                id: creationID,
                completion: completion,
                criticalOperation: criticalOperation,
                baseFolderURL: nil,
                cleanupFolderURL: nil
            )
            return true
        }
        guard admitted else {
            criticalOperation.finish()
            return false
        }

        reconcilePublishedState()
        diagnosticsService.buildDiagnosticsJSON { result in
            self.handleDiagnosticsResult(result, creationID: creationID)
        }
        return true
    }

    @discardableResult
    func cancelBundleCreation() -> Bool {
        guard let creation = takeActiveCreation() else { return false }
        reconcilePublishedState()

        // Always retire cancellation on the writer queue. A writer may already have passed an
        // active-ID check without recording its staging directory yet; releasing the archive
        // lease on the caller queue would let wipe run while that writer can still create paths.
        queue.async {
            if let baseFolderURL = creation.baseFolderURL,
               let cleanupFolderURL = creation.cleanupFolderURL {
                self.removeCreatedBundleDirectory(
                    cleanupFolderURL,
                    from: baseFolderURL
                )
            }
            self.deliver(
                .failure(FeedbackBundleError.cancelled),
                to: creation.completion,
                criticalOperation: creation.criticalOperation
            )
        }
        return true
    }

    private func handleDiagnosticsResult(
        _ result: Result<Data, Error>,
        creationID: UUID
    ) {
        guard creationIsActive(creationID) else { return }
        switch result {
        case .failure(let error):
            finishCreation(creationID: creationID, result: .failure(error))
        case .success(let diagnosticsData):
            queue.async {
                self.writeBundle(diagnosticsData: diagnosticsData, creationID: creationID)
            }
        }
    }

    private func writeBundle(diagnosticsData: Data, creationID: UUID) {
        guard creationIsActive(creationID) else { return }

        var baseFolderURL: URL?
        var cleanupFolderURL: URL?
        do {
            let date = nowProvider()
            let baseFolder = baseFolderProvider().standardizedFileURL
            baseFolderURL = baseFolder
            try fileManager.createDirectory(at: baseFolder, withIntermediateDirectories: true)
            guard creationIsActive(creationID) else { return }

            let stagingFolder = baseFolder.appendingPathComponent(
                ".feedback-bundle-\(creationID.uuidString.lowercased()).tmp",
                isDirectory: true
            )
            try fileManager.createDirectory(at: stagingFolder, withIntermediateDirectories: false)
            cleanupFolderURL = stagingFolder
            guard recordCleanupFolder(
                stagingFolder,
                baseFolderURL: baseFolder,
                creationID: creationID
            ) else {
                removeCreatedBundleDirectory(stagingFolder, from: baseFolder)
                return
            }

            stagingFolderDidCreate?(stagingFolder)
            guard creationIsActive(creationID) else {
                removeCreatedBundleDirectory(stagingFolder, from: baseFolder)
                return
            }

            let diagnosticsFileName = DiagnosticsPackageService.defaultFileName(for: date)
            let stagedDiagnosticsURL = stagingFolder.appendingPathComponent(diagnosticsFileName)
            try diagnosticsData.write(to: stagedDiagnosticsURL, options: .atomic)
            guard creationIsActive(creationID) else {
                removeCreatedBundleDirectory(stagingFolder, from: baseFolder)
                return
            }

            let stagedTemplateURL = stagingFolder.appendingPathComponent("feedback.md")
            let template = Self.feedbackTemplate(
                date: date,
                diagnosticsFileName: diagnosticsFileName
            )
            try template.write(to: stagedTemplateURL, atomically: true, encoding: .utf8)
            guard creationIsActive(creationID) else {
                removeCreatedBundleDirectory(stagingFolder, from: baseFolder)
                return
            }

            let bundleFolder = baseFolder.appendingPathComponent(
                "feedback-\(Self.bundleTimestampFormatter.string(from: date))-\(creationID.uuidString.prefix(8).lowercased())",
                isDirectory: true
            )
            try fileManager.moveItem(at: stagingFolder, to: bundleFolder)
            cleanupFolderURL = bundleFolder
            guard recordCleanupFolder(
                bundleFolder,
                baseFolderURL: baseFolder,
                creationID: creationID
            ) else {
                removeCreatedBundleDirectory(bundleFolder, from: baseFolder)
                return
            }
            guard creationIsActive(creationID) else {
                removeCreatedBundleDirectory(bundleFolder, from: baseFolder)
                return
            }

            finishCreation(
                creationID: creationID,
                result: .success(
                    FeedbackBundleResult(
                        folderURL: bundleFolder,
                        templateURL: bundleFolder.appendingPathComponent("feedback.md"),
                        diagnosticsURL: bundleFolder.appendingPathComponent(diagnosticsFileName)
                    )
                )
            )
        } catch {
            if let baseFolderURL, let cleanupFolderURL {
                removeCreatedBundleDirectory(cleanupFolderURL, from: baseFolderURL)
            }
            finishCreation(creationID: creationID, result: .failure(error))
        }
    }

    private func finishCreation(
        creationID: UUID,
        result: Result<FeedbackBundleResult, Error>
    ) {
        guard let creation = takeActiveCreation(matching: creationID) else { return }
        reconcilePublishedState()
        deliver(
            result,
            to: creation.completion,
            criticalOperation: creation.criticalOperation
        )
    }

    private func recordCleanupFolder(
        _ cleanupFolderURL: URL,
        baseFolderURL: URL,
        creationID: UUID
    ) -> Bool {
        withStateLock {
            guard var creation = activeCreation, creation.id == creationID else { return false }
            creation.baseFolderURL = baseFolderURL
            creation.cleanupFolderURL = cleanupFolderURL
            activeCreation = creation
            return true
        }
    }

    private func creationIsActive(_ creationID: UUID) -> Bool {
        withStateLock { activeCreation?.id == creationID }
    }

    private func takeActiveCreation(matching creationID: UUID? = nil) -> ActiveCreation? {
        withStateLock {
            guard let creation = activeCreation else { return nil }
            if let creationID, creation.id != creationID { return nil }
            activeCreation = nil
            return creation
        }
    }

    private func reconcilePublishedState() {
        let update = {
            let hasActiveCreation = self.withStateLock { self.activeCreation != nil }
            if self.isCreating != hasActiveCreation {
                self.isCreating = hasActiveCreation
            }
        }
        if Thread.isMainThread {
            update()
        } else {
            DispatchQueue.main.async(execute: update)
        }
    }

    private func deliver(
        _ result: Result<FeedbackBundleResult, Error>,
        to completion: @escaping Completion,
        criticalOperation: ArchiveCriticalOperationCoordinator.Lease
    ) {
        let completeAndRelease = {
            defer { criticalOperation.finish() }
            completion(result)
        }
        if Thread.isMainThread {
            completeAndRelease()
        } else {
            DispatchQueue.main.async(execute: completeAndRelease)
        }
    }

    private func removeCreatedBundleDirectory(_ folderURL: URL, from baseFolderURL: URL) {
        let normalizedBase = baseFolderURL.standardizedFileURL
        let normalizedFolder = folderURL.standardizedFileURL
        let folderName = normalizedFolder.lastPathComponent
        guard normalizedFolder.deletingLastPathComponent() == normalizedBase,
              folderName.hasPrefix(".feedback-bundle-") || folderName.hasPrefix("feedback-") else {
            AppLogger.log(
                "Refusing to remove an unrecognized feedback-bundle path: \(folderURL.path)",
                category: "support"
            )
            return
        }
        guard fileManager.fileExists(atPath: normalizedFolder.path) else { return }
        do {
            try fileManager.removeItem(at: normalizedFolder)
        } catch {
            AppLogger.log(
                "Feedback-bundle cleanup failed: \(error.localizedDescription)",
                category: "support"
            )
        }
    }

    private func withStateLock<T>(_ body: () -> T) -> T {
        stateLock.lock()
        defer { stateLock.unlock() }
        return body()
    }

    private static func feedbackTemplate(date: Date, diagnosticsFileName: String) -> String {
        let dateText = displayDateFormatter.string(from: date)
        return """
        # Chronicle Feedback

        Created at: \(dateText)

        ## What I expected
        - 

        ## What actually happened
        - 

        ## Steps to reproduce
        1. 
        2. 
        3. 

        ## Impact
        - 

        ## Notes
        - If possible, include screenshots or copied error messages.
        - Diagnostics attached: \(diagnosticsFileName)
        """
    }

    private static let bundleTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        return formatter
    }()

    private static let displayDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        formatter.locale = .current
        formatter.timeZone = .current
        return formatter
    }()
}

enum DiagnosticsRedaction {
    static func redactHomePath(_ value: String, homeDirectory: String = NSHomeDirectory()) -> String {
        var normalizedHome = homeDirectory
        while normalizedHome.hasSuffix("/") {
            normalizedHome.removeLast()
        }
        guard !normalizedHome.isEmpty else { return value }

        let escapedHome = NSRegularExpression.escapedPattern(for: normalizedHome)
        let pattern = "\(escapedHome)(?=$|/)"
        return value.replacingOccurrences(of: pattern, with: "~", options: .regularExpression)
    }

    static func redactHomePath(in value: String?, homeDirectory: String = NSHomeDirectory()) -> String? {
        guard let value else { return nil }
        return redactHomePath(value, homeDirectory: homeDirectory)
    }
}

/// The only error information allowed across the diagnostics export boundary.
///
/// Runtime error messages are intentionally collapsed before payload construction because they can
/// contain captured content or arbitrary filesystem paths. Keeping the raw strings out of this type
/// makes it impossible for JSON or feedback-bundle code to accidentally encode them later.
struct DiagnosticsRuntimeErrorPresence: Equatable {
    let archiveStartupErrorRecorded: Bool
    let databaseErrorRecorded: Bool

    init(archiveStartupErrorMessage: String?, lastDbErrorMessage: String?) {
        archiveStartupErrorRecorded = Self.isRecorded(archiveStartupErrorMessage)
        databaseErrorRecorded = Self.isRecorded(lastDbErrorMessage)
    }

    private static func isRecorded(_ value: String?) -> Bool {
        value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }
}

/// Non-content evidence that automatic rollback occurred. Opaque transaction
/// IDs, local paths, validation errors, and retained archive bytes never cross
/// the diagnostics boundary.
struct DiagnosticsArchiveRecoveryPresence: Equatable {
    let observedCount: Int
    let lastObservedAt: Date?
    let noticePending: Bool

    init(observedCount: Int, lastObservedAt: Date?, noticePending: Bool) {
        self.observedCount = max(0, observedCount)
        self.lastObservedAt = lastObservedAt
        self.noticePending = noticePending
    }
}

private struct DiagnosticsPayload: Codable {
    let generatedAt: String
    let app: DiagnosticsAppSnapshot
    let tracking: DiagnosticsTrackingSnapshot
    let exports: DiagnosticsExportsSnapshot
    let runtime: DiagnosticsRuntimeSnapshot
    let healthCheck: DiagnosticsHealthSnapshot

    static func make(
        health: DiagnosticsHealthSnapshot,
        runtimeErrors: DiagnosticsRuntimeErrorPresence,
        archiveRecovery: DiagnosticsArchiveRecoveryPresence,
        generatedAt: Date
    ) -> DiagnosticsPayload {
        let appState = AppState.shared
        let reportSettings = ReportSettings.shared

        return DiagnosticsPayload(
            generatedAt: DiagnosticsPackageService.iso8601String(for: generatedAt),
            app: DiagnosticsAppSnapshot(
                version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
                build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0",
                bundleId: Bundle.main.bundleIdentifier ?? "unknown",
                databasePath: DiagnosticsRedaction.redactHomePath(DatabaseService.shared.databasePath),
                osVersion: ProcessInfo.processInfo.operatingSystemVersionString
            ),
            tracking: DiagnosticsTrackingSnapshot(
                onboardingCompleted: appState.onboardingCompleted,
                accessibilityAuthorized: appState.accessibilityAuthorized,
                windowTitleCaptureEnabled: appState.windowTitleCaptureEnabled,
                windowTitlePrivacyMode: appState.windowTitlePrivacyMode.rawValue,
                windowTitleAllowedBundleCount: appState.windowTitleAllowedBundleIDs.count,
                telemetryEnabled: appState.telemetryEnabled,
                idleDetectionEnabled: appState.idleDetectionEnabled,
                suppressIdleWhileMediaPlaying: appState.suppressIdleWhileMediaPlaying,
                idleThresholdSeconds: appState.idleThresholdSeconds,
                idleCheckIntervalSeconds: appState.idleCheckIntervalSeconds,
                idleSuppressedBundleCount: appState.idleSuppressedBundleIDs.count,
                minSessionDurationSeconds: appState.minSessionDurationSeconds,
                mergeGapSeconds: appState.mergeGapSeconds,
                switchDebounceSeconds: appState.switchDebounceSeconds,
                rapidSwitchWindowSeconds: appState.rapidSwitchWindowSeconds,
                rapidSwitchMinHops: appState.rapidSwitchMinHops,
                countOverlaysInTotals: appState.countOverlaysInTotals
            ),
            exports: DiagnosticsExportsSnapshot(
                dailyFolderConfigured: reportSettings.dailyFolderBookmark != nil,
                weeklyFolderConfigured: reportSettings.weeklyFolderBookmark != nil,
                csvFolderConfigured: reportSettings.csvFolderBookmark != nil,
                autoDailyEnabled: reportSettings.enableAutoDailyExport,
                autoWeeklyEnabled: reportSettings.enableAutoWeeklyExport,
                lastDailyExportAt: toISO(timestamp: reportSettings.lastDailyExportAt),
                lastDailyExportIsError: reportSettings.lastDailyExportIsError,
                lastWeeklyExportAt: toISO(timestamp: reportSettings.lastWeeklyExportAt),
                lastWeeklyExportIsError: reportSettings.lastWeeklyExportIsError,
                lastCsvExportAt: toISO(timestamp: reportSettings.lastCsvExportAt),
                lastCsvExportIsError: reportSettings.lastCsvExportIsError
            ),
            runtime: DiagnosticsRuntimeSnapshot(
                isIdle: appState.isIdle,
                idleSeconds: appState.idleSeconds,
                archiveStartupErrorRecorded: runtimeErrors.archiveStartupErrorRecorded,
                databaseErrorRecorded: runtimeErrors.databaseErrorRecorded,
                archiveRecoveryRecorded: archiveRecovery.observedCount > 0,
                archiveRecoveryCount: archiveRecovery.observedCount,
                archiveRecoveryLastObservedAt: archiveRecovery.lastObservedAt.map {
                    DiagnosticsPackageService.iso8601String(for: $0)
                },
                archiveRecoveryNoticePending: archiveRecovery.noticePending,
                dbWriteBacklog: appState.runtimePerformance.dbWriteBacklog,
                dbWriteLastLatencyMs: appState.runtimePerformance.dbWriteLastLatencyMs,
                dbWriteAverageLatencyMs: appState.runtimePerformance.dbWriteAverageLatencyMs,
                aggregationBacklog: appState.runtimePerformance.aggregationBacklog,
                aggregationLastLatencyMs: appState.runtimePerformance.aggregationLastLatencyMs,
                aggregationAverageLatencyMs: appState.runtimePerformance.aggregationAverageLatencyMs
            ),
            healthCheck: health
        )
    }

    private static func toISO(timestamp: Double) -> String? {
        guard timestamp > 0 else { return nil }
        return DiagnosticsPackageService.iso8601String(for: Date(timeIntervalSince1970: timestamp))
    }
}

private struct DiagnosticsAppSnapshot: Codable {
    let version: String
    let build: String
    let bundleId: String
    let databasePath: String
    let osVersion: String
}

private struct DiagnosticsTrackingSnapshot: Codable {
    let onboardingCompleted: Bool
    let accessibilityAuthorized: Bool
    let windowTitleCaptureEnabled: Bool
    let windowTitlePrivacyMode: String
    let windowTitleAllowedBundleCount: Int
    let telemetryEnabled: Bool
    let idleDetectionEnabled: Bool
    let suppressIdleWhileMediaPlaying: Bool
    let idleThresholdSeconds: Int
    let idleCheckIntervalSeconds: Int
    let idleSuppressedBundleCount: Int
    let minSessionDurationSeconds: Int
    let mergeGapSeconds: Int
    let switchDebounceSeconds: Int
    let rapidSwitchWindowSeconds: Int
    let rapidSwitchMinHops: Int
    let countOverlaysInTotals: Bool
}

private struct DiagnosticsExportsSnapshot: Codable {
    let dailyFolderConfigured: Bool
    let weeklyFolderConfigured: Bool
    let csvFolderConfigured: Bool
    let autoDailyEnabled: Bool
    let autoWeeklyEnabled: Bool
    let lastDailyExportAt: String?
    let lastDailyExportIsError: Bool
    let lastWeeklyExportAt: String?
    let lastWeeklyExportIsError: Bool
    let lastCsvExportAt: String?
    let lastCsvExportIsError: Bool
}

private struct DiagnosticsRuntimeSnapshot: Codable {
    let isIdle: Bool
    let idleSeconds: Int
    let archiveStartupErrorRecorded: Bool
    let databaseErrorRecorded: Bool
    let archiveRecoveryRecorded: Bool
    let archiveRecoveryCount: Int
    let archiveRecoveryLastObservedAt: String?
    let archiveRecoveryNoticePending: Bool
    let dbWriteBacklog: Int
    let dbWriteLastLatencyMs: Int
    let dbWriteAverageLatencyMs: Int
    let aggregationBacklog: Int
    let aggregationLastLatencyMs: Int
    let aggregationAverageLatencyMs: Int
}

private struct DiagnosticsHealthSnapshot: Codable {
    let checkedAt: String?
    let issues: [DiagnosticsHealthIssue]
    let metrics: [String: String]
}

private struct DiagnosticsHealthIssue: Codable {
    let severity: String
    let message: String
    let details: String?
}
