import Foundation
import Combine

enum CaptureDeliveryHealthStatus: String, Equatable {
    case notObserved = "not_observed"
    case healthy
    case delayed
    case failed
}

struct CaptureRuntimeHealthContext: Equatable {
    let activationExpected: Bool
    let trackerIsRunning: Bool
    let trackingPaused: Bool

    static var current: Self {
        Self(
            activationExpected: AppState.shared.onboardingCompleted && !AppRuntime.disablesRuntimeServices,
            trackerIsRunning: ActivityTracker.shared.isRunning,
            trackingPaused: AppState.shared.trackingPaused
        )
    }
}

final class HealthCheckService: ObservableObject {
    static let shared = HealthCheckService()

    @Published private(set) var lastReport: HealthCheckReport?
    @Published private(set) var isRunning = false
    @Published private(set) var lastError: String?

    private nonisolated static let reportDestinationQueue = DispatchQueue(
        label: "com.chronicle.health.report-destinations",
        qos: .utility
    )

    private init() {}

    func runQuickChecksIfNeeded() {
        guard !isRunning, lastReport == nil, lastError == nil else { return }
        runQuickChecks()
    }

    func runQuickChecks() {
        guard !isRunning else { return }
        isRunning = true
        lastReport = nil
        lastError = nil
        let reportSettings = ReportSettings.shared
        let destinationSnapshot = ReportDestinationHealthSnapshot(
            dailyBookmark: reportSettings.dailyFolderBookmark,
            weeklyBookmark: reportSettings.weeklyFolderBookmark
        )
        DatabaseService.shared.runHealthChecks { [weak self] result in
            switch result {
            case .success(let report):
                Self.reportDestinationQueue.async {
                    let destinationHealth = ReportDestinationHealthProbe.live.evaluate(
                        snapshot: destinationSnapshot,
                        sandboxed: AppRuntime.isAppSandboxed
                    )
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        let reconciledHealth = Self.reconcileDestinationHealth(
                            destinationHealth,
                            snapshot: destinationSnapshot,
                            settings: reportSettings
                        )
                        self.isRunning = false
                        self.lastReport = Self.augmentedReport(
                            from: report,
                            runtimePerformance: RuntimePerformanceMonitor.shared.currentSnapshot(),
                            reportDestinationHealth: reconciledHealth
                        )
                    }
                }
            case .failure(let error):
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.isRunning = false
                    self.lastError = UserFacingErrorMessage.loggedMessage(
                        for: error,
                        context: "Run local health check failed",
                        category: "db"
                    )
                }
            }
        }
    }

    static func augmentedReport(from report: HealthCheckReport) -> HealthCheckReport {
        return augmentedReport(
            from: report,
            runtimePerformance: RuntimePerformanceMonitor.shared.currentSnapshot(),
            reportDestinationHealth: nil
        )
    }

    static func augmentedReport(
        from report: HealthCheckReport,
        runtimePerformance: RuntimePerformanceSnapshot,
        normalizationAdjustments: (merged: Int, dropped: Int)? = nil,
        shortcutStatus: GlobalHotKeyRuntimeStatus = QuickCaptureShortcutSettings.shared.runtimeStatus,
        captureRuntime: CaptureRuntimeHealthContext = .current,
        reportDestinationHealth: ReportDestinationHealthEvaluation? = nil
    ) -> HealthCheckReport {
        var issues = report.issues
        var metrics = report.metrics

        let appState = AppState.shared
        let reportSettings = ReportSettings.shared
        let destinationHealthWasChecked = reportDestinationHealth != nil
        let destinationHealth = reportDestinationHealth ?? .unverified(
            snapshot: ReportDestinationHealthSnapshot(
                dailyBookmark: reportSettings.dailyFolderBookmark,
                weeklyBookmark: reportSettings.weeklyFolderBookmark
            )
        )
        let normalizationAdjustments = normalizationAdjustments
            ?? appState.normalizationAdjustmentCounts(at: report.checkedAt)

        let dbPath = DatabaseService.shared.databasePath
        let dbURL = URL(fileURLWithPath: dbPath)
        let dbFolderURL = dbURL.deletingLastPathComponent()
        let dbFolderPath = dbFolderURL.path

        let dbFileExists = FileManager.default.fileExists(atPath: dbPath)
        let dbFolderWritable = FileManager.default.isWritableFile(atPath: dbFolderPath)
        let dbFileWritable = !dbFileExists || FileManager.default.isWritableFile(atPath: dbPath)

        metrics["db_file_exists"] = dbFileExists ? "true" : "false"
        metrics["db_folder_writable"] = dbFolderWritable ? "true" : "false"
        metrics["db_file_writable"] = dbFileWritable ? "true" : "false"
        metrics["tracking_activation_expected"] = captureRuntime.activationExpected ? "true" : "false"
        metrics["tracking_running"] = captureRuntime.trackerIsRunning ? "true" : "false"
        metrics["tracking_paused"] = captureRuntime.trackingPaused ? "true" : "false"
        metrics["accessibility_authorized"] = appState.accessibilityAuthorized ? "true" : "false"
        metrics["window_title_capture_enabled"] = appState.windowTitleCaptureEnabled ? "true" : "false"
        metrics["window_title_allowed_bundle_count"] = "\(appState.windowTitleAllowedBundleIDs.count)"
        metrics["auto_daily_export_enabled"] = reportSettings.enableAutoDailyExport ? "true" : "false"
        metrics["auto_weekly_export_enabled"] = reportSettings.enableAutoWeeklyExport ? "true" : "false"
        metrics["daily_export_folder_configured"] = destinationHealth.daily.status == .notConfigured ? "false" : "true"
        metrics["weekly_export_folder_configured"] = destinationHealth.weekly.status == .notConfigured ? "false" : "true"
        metrics["daily_export_folder_status"] = destinationHealth.daily.status.rawValue
        metrics["weekly_export_folder_status"] = destinationHealth.weekly.status.rawValue
        metrics["export_folder_check_mode"] = destinationHealthWasChecked ? "read_only" : "not_run"
        let captureDeliveryStatus = captureDeliveryHealthStatus(for: runtimePerformance)
        metrics["runtime_db_write_backlog"] = "\(runtimePerformance.dbWriteBacklog)"
        metrics["runtime_db_write_average_latency_ms"] = "\(runtimePerformance.dbWriteAverageLatencyMs)"
        metrics["runtime_capture_write_status"] = captureDeliveryStatus.rawValue
        metrics["runtime_capture_write_backlog"] = "\(runtimePerformance.captureWriteBacklog)"
        metrics["runtime_capture_write_last_latency_ms"] = "\(runtimePerformance.captureWriteLastLatencyMs)"
        metrics["runtime_capture_write_average_latency_ms"] = "\(runtimePerformance.captureWriteAverageLatencyMs)"
        metrics["runtime_capture_write_max_latency_ms"] = "\(runtimePerformance.captureWriteMaxLatencyMs)"
        metrics["runtime_capture_write_sample_count"] = "\(runtimePerformance.captureWriteSampleCount)"
        metrics["runtime_capture_write_failure_count"] = "\(runtimePerformance.captureWriteFailureCount)"
        metrics["runtime_capture_projection_failure_count"] = "\(runtimePerformance.captureProjectionFailureCount)"
        metrics["runtime_capture_delivery_failure_count"] = "\(runtimePerformance.captureDeliveryFailureCount)"
        metrics["runtime_aggregation_backlog"] = "\(runtimePerformance.aggregationBacklog)"
        metrics["runtime_aggregation_average_latency_ms"] = "\(runtimePerformance.aggregationAverageLatencyMs)"
        metrics["today_normalization_merged_count"] = "\(normalizationAdjustments.merged)"
        metrics["today_normalization_dropped_count"] = "\(normalizationAdjustments.dropped)"
        metrics["quick_capture_shortcut_status"] = shortcutStatus.rawValue

        if !dbFolderWritable {
            issues.append(
                HealthCheckIssue(
                    severity: .error,
                    message: "Database folder is not writable.",
                    details: dbFolderPath
                )
            )
        } else if !dbFileWritable {
            issues.append(
                HealthCheckIssue(
                    severity: .error,
                    message: "Database file is not writable.",
                    details: dbPath
                )
            )
        }

        if captureRuntime.activationExpected && !captureRuntime.trackerIsRunning {
            issues.append(
                HealthCheckIssue(
                    severity: .error,
                    message: "Activity tracker is not running.",
                    details: "Try restarting Chronicle."
                )
            )
        }

        if captureRuntime.trackingPaused {
            issues.append(
                HealthCheckIssue(
                    severity: .warning,
                    message: "Activity capture is paused.",
                    details: "Resume capture before relying on the timeline."
                )
            )
        }

        switch captureDeliveryStatus {
        case .failed:
            issues.append(
                HealthCheckIssue(
                    severity: .error,
                    message: "Captured activity could not be saved since launch.",
                    details: "Failures: \(runtimePerformance.captureDeliveryFailureCount) (raw events: \(runtimePerformance.captureWriteFailureCount); Activity projection: \(runtimePerformance.captureProjectionFailureCount)). Restart Chronicle, run the check again, and create a support package if it returns."
                )
            )
        case .delayed:
            issues.append(
                HealthCheckIssue(
                    severity: .warning,
                    message: "Capture writes are delayed.",
                    details: "Queued: \(runtimePerformance.captureWriteBacklog); recent average: \(runtimePerformance.captureWriteAverageLatencyMs) ms. Keep Chronicle open briefly and run the check again."
                )
            )
        case .notObserved, .healthy:
            break
        }

        if appState.windowTitleCaptureRequiresAccessibility && !appState.accessibilityAuthorized {
            issues.append(
                HealthCheckIssue(
                    severity: .warning,
                    message: "Window title capture is enabled but Accessibility permission is not granted.",
                    details: "Open System Settings → Privacy & Security → Accessibility."
                )
            )
        }

        if shortcutStatus == .unavailable {
            issues.append(
                HealthCheckIssue(
                    severity: .warning,
                    message: "Global Quick Note shortcut is unavailable.",
                    details: "Open General settings and choose a different shortcut."
                )
            )
        }

        if reportSettings.enableAutoDailyExport && destinationHealth.daily.status == .notConfigured {
            issues.append(
                HealthCheckIssue(
                    severity: .warning,
                    message: "Auto daily export is enabled but Daily folder is not configured.",
                    details: "Open Export & Integrations and select a folder for Daily reports."
                )
            )
        }

        if reportSettings.enableAutoWeeklyExport && destinationHealth.weekly.status == .notConfigured {
            issues.append(
                HealthCheckIssue(
                    severity: .warning,
                    message: "Auto weekly export is enabled but Weekly folder is not configured.",
                    details: "Open Export & Integrations and select a folder for Weekly reports."
                )
            )
        }

        if destinationHealthWasChecked,
           destinationHealth.daily.status != .notConfigured,
           destinationHealth.daily.status != .notChecked,
           destinationHealth.daily.status != .ready {
            issues.append(reportDestinationIssue(
                kind: .daily,
                status: destinationHealth.daily.status
            ))
        }

        if destinationHealthWasChecked,
           destinationHealth.weekly.status != .notConfigured,
           destinationHealth.weekly.status != .notChecked,
           destinationHealth.weekly.status != .ready {
            issues.append(reportDestinationIssue(
                kind: .weekly,
                status: destinationHealth.weekly.status
            ))
        }

        return HealthCheckReport(checkedAt: report.checkedAt, issues: issues, metrics: metrics)
    }

    private static func reportDestinationIssue(
        kind: ReportFolderKind,
        status: ReportDestinationHealthStatus
    ) -> HealthCheckIssue {
        let folderName = kind == .daily ? "Daily" : "Weekly"
        let recovery: String
        switch status {
        case .resolutionFailed:
            recovery = "The saved folder reference could not be resolved. Re-select the folder in Export & Integrations."
        case .permissionDenied:
            recovery = "Chronicle could not obtain permission for the saved folder. Re-select it in Export & Integrations."
        case .refreshFailed:
            recovery = "The saved folder permission could not be refreshed. Re-select the folder in Export & Integrations."
        case .unreachable:
            recovery = "The saved folder is not currently reachable. Reconnect its volume or select another folder."
        case .notDirectory:
            recovery = "The saved destination is no longer a folder. Select a folder in Export & Integrations."
        case .notWritable:
            recovery = "The saved folder or its volume currently reports that it is not writable."
        case .verificationFailed:
            recovery = "The folder could not be verified during this check. Run the check again or re-select the folder."
        case .notChecked:
            recovery = "The folder was not checked in this report. Run App Health again."
        case .notConfigured, .ready:
            recovery = "Run the health check again."
        }
        return HealthCheckIssue(
            severity: .warning,
            message: "\(folderName) export folder failed its read-only health check.",
            details: recovery
        )
    }

    static func reconcileDestinationHealth(
        _ evaluation: ReportDestinationHealthEvaluation,
        snapshot: ReportDestinationHealthSnapshot,
        settings: ReportSettings
    ) -> ReportDestinationHealthEvaluation {
        var reconciled = evaluation
        for kind in [ReportFolderKind.daily, .weekly] {
            let original = snapshot.bookmark(for: kind)
            let current = settings.bookmarkData(for: kind)
            var result = reconciled.result(for: kind)

            // The result belongs only to the captured selection. If the user
            // changed it while the background probe ran, never describe the new
            // selection as ready based on evidence from the old one.
            guard current == original else {
                result = current == nil
                    ? .notConfigured
                    : result.replacingStatus(.verificationFailed)
                reconciled = reconciled.replacing(result, for: kind)
                continue
            }

            if let original, let refreshed = result.refreshedBookmarkData {
                let replaced = settings.replaceBookmarkData(
                    refreshed,
                    for: kind,
                    ifCurrent: original
                )
                if !replaced {
                    let latest = settings.bookmarkData(for: kind)
                    result = latest == nil
                        ? .notConfigured
                        : result.replacingStatus(.verificationFailed)
                }
            }
            reconciled = reconciled.replacing(result, for: kind)
        }
        return reconciled
    }

    static func captureDeliveryHealthStatus(
        for runtimePerformance: RuntimePerformanceSnapshot
    ) -> CaptureDeliveryHealthStatus {
        if runtimePerformance.captureDeliveryFailureCount > 0 {
            return .failed
        }

        // Ignore one-off archive-open cost and small switch bursts. Three recent
        // writes averaging 750 ms, or eight writes waiting at once, is enough
        // pressure to make the visible timeline plausibly stale.
        let hasSustainedLatencyEvidence = runtimePerformance.captureWriteSampleCount >= 3
            && runtimePerformance.captureWriteAverageLatencyMs >= 750
        if runtimePerformance.captureWriteBacklog >= 8 || hasSustainedLatencyEvidence {
            return .delayed
        }

        if runtimePerformance.captureWriteSampleCount == 0 {
            return .notObserved
        }
        return .healthy
    }

    #if DEBUG
    func runStartupChecks() {
        runQuickChecks()
    }
    #endif
}
