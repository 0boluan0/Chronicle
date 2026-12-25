import Darwin
import XCTest
@testable import Chronicle

final class DiagnosticsPackageServiceTests: XCTestCase {
    private enum Sentinel {
        static let appName = "SENTINEL_APP_NAME_OrchidBrowser"
        static let bundleID = "dev.sentinel.private-app"
        static let windowTitle = "SENTINEL_WINDOW_TITLE_Acquisition_Plan"
        static let note = "SENTINEL_NOTE_private_customer_context"
        static let workBlock = "SENTINEL_WORK_BLOCK_unannounced_launch"
        static let absolutePath = "/Volumes/SENTINEL_PRIVATE/archive/customer/activity.sqlite"

        static let all = [appName, bundleID, windowTitle, note, workBlock, absolutePath]
        static let combined = all.joined(separator: " | ")
    }

    private struct SentinelError: LocalizedError {
        let errorDescription: String?
    }

    func testArchiveStartupDiagnosticsJSONContainsOnlyAllowlistedRedactedValues() throws {
        let generatedAt = Date(timeIntervalSince1970: 1_735_689_600.125)
        let metadata = ArchiveStartupDiagnosticsMetadata(
            generatedAt: generatedAt,
            appVersion: Sentinel.combined,
            appBuild: Sentinel.combined,
            bundleIdentifier: Sentinel.combined,
            operatingSystemMajorVersion: 15,
            operatingSystemMinorVersion: 2,
            operatingSystemPatchVersion: 1,
            isSandboxed: false
        )
        let context = ArchiveStartupDiagnosticsContext(
            stageCode: .archivePreparationFailed,
            attempt: 0,
            portableRecoveryOffered: true
        )

        let data = try ArchiveStartupDiagnosticsEncoder.encode(
            metadata: metadata,
            context: context
        )
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        assertNoSentinels(in: text)

        let root = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        XCTAssertEqual(Set(root.keys), ["schemaVersion", "metadata", "context"])
        XCTAssertEqual(root["schemaVersion"] as? Int, 1)

        let exportedMetadata = try XCTUnwrap(root["metadata"] as? [String: Any])
        XCTAssertEqual(
            Set(exportedMetadata.keys),
            [
                "generatedAt",
                "appVersion",
                "appBuild",
                "bundleIdentifier",
                "operatingSystem",
                "sandboxed"
            ]
        )
        XCTAssertEqual(exportedMetadata["generatedAt"] as? String, "2025-01-01T00:00:00.125Z")
        XCTAssertEqual(exportedMetadata["appVersion"] as? String, "unknown")
        XCTAssertEqual(exportedMetadata["appBuild"] as? String, "unknown")
        XCTAssertEqual(exportedMetadata["bundleIdentifier"] as? String, "unknown")
        XCTAssertEqual(exportedMetadata["sandboxed"] as? Bool, false)
        let operatingSystem = try XCTUnwrap(
            exportedMetadata["operatingSystem"] as? [String: Any]
        )
        XCTAssertEqual(
            Set(operatingSystem.keys),
            ["majorVersion", "minorVersion", "patchVersion"]
        )
        XCTAssertEqual(operatingSystem["majorVersion"] as? Int, 15)
        XCTAssertEqual(operatingSystem["minorVersion"] as? Int, 2)
        XCTAssertEqual(operatingSystem["patchVersion"] as? Int, 1)

        let exportedContext = try XCTUnwrap(root["context"] as? [String: Any])
        XCTAssertEqual(
            Set(exportedContext.keys),
            ["stageCode", "attempt", "portableRecoveryOffered"]
        )
        XCTAssertEqual(
            exportedContext["stageCode"] as? String,
            ArchiveStartupDiagnosticsStageCode.archivePreparationFailed.rawValue
        )
        XCTAssertEqual(exportedContext["attempt"] as? Int, 1)
        XCTAssertEqual(exportedContext["portableRecoveryOffered"] as? Bool, true)
        XCTAssertFalse(text.contains("path"))
        XCTAssertFalse(text.contains("message"))
        XCTAssertFalse(text.contains("error"))
    }

    func testArchiveStartupDiagnosticsSafeWriterCreatesOwnerOnlyVerifiedFile() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("chronicle-startup-diagnostics-write-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: root) }

        let destination = root.appendingPathComponent("startup.json")
        let data = Data("{\"schemaVersion\":1}".utf8)
        try ArchiveStartupDiagnosticsSafeWriter().write(data, to: destination)

        XCTAssertEqual(try Data(contentsOf: destination), data)
        var metadata = stat()
        XCTAssertEqual(Darwin.lstat(destination.path, &metadata), 0)
        XCTAssertEqual(metadata.st_mode & S_IFMT, S_IFREG)
        XCTAssertEqual(
            metadata.st_mode & mode_t(S_IRWXU | S_IRWXG | S_IRWXO),
            mode_t(S_IRUSR | S_IWUSR)
        )
        XCTAssertEqual(UInt64(metadata.st_nlink), 1)
    }

    func testArchiveStartupDiagnosticsSafeWriterRejectsExistingFileWithoutChangingIt() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("chronicle-startup-diagnostics-existing-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: root) }

        let destination = root.appendingPathComponent("startup.json")
        let original = Data(Sentinel.note.utf8)
        try original.write(to: destination)

        XCTAssertThrowsError(
            try ArchiveStartupDiagnosticsSafeWriter().write(
                Data("replacement".utf8),
                to: destination
            )
        ) { error in
            XCTAssertEqual(
                error as? ArchiveStartupDiagnosticsWriteError,
                .destinationExists
            )
        }
        XCTAssertEqual(try Data(contentsOf: destination), original)
    }

    func testArchiveStartupDiagnosticsSafeWriterRejectsSymlinkWithoutFollowingIt() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("chronicle-startup-diagnostics-symlink-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: root) }

        let target = root.appendingPathComponent("private-target.json")
        let destination = root.appendingPathComponent("startup.json")
        let original = Data(Sentinel.combined.utf8)
        try original.write(to: target)
        try fileManager.createSymbolicLink(
            atPath: destination.path,
            withDestinationPath: target.path
        )

        XCTAssertThrowsError(
            try ArchiveStartupDiagnosticsSafeWriter().write(
                Data("replacement".utf8),
                to: destination
            )
        ) { error in
            XCTAssertEqual(
                error as? ArchiveStartupDiagnosticsWriteError,
                .destinationExists
            )
        }
        XCTAssertEqual(try Data(contentsOf: target), original)
        XCTAssertEqual(
            try fileManager.destinationOfSymbolicLink(atPath: destination.path),
            target.path
        )
    }

    func testBuildDiagnosticsJSONExportsOnlyRuntimeErrorPresence() throws {
        let service = makeService()
        let data = try awaitDiagnosticsData(from: service)
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))

        assertNoSentinels(in: text)

        let root = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        let runtime = try XCTUnwrap(root["runtime"] as? [String: Any])
        XCTAssertEqual(runtime["archiveStartupErrorRecorded"] as? Bool, true)
        XCTAssertEqual(runtime["databaseErrorRecorded"] as? Bool, true)
        XCTAssertEqual(runtime["archiveRecoveryRecorded"] as? Bool, true)
        XCTAssertEqual(runtime["archiveRecoveryCount"] as? Int, 2)
        XCTAssertEqual(
            runtime["archiveRecoveryLastObservedAt"] as? String,
            "2025-01-01T00:00:00Z"
        )
        XCTAssertEqual(runtime["archiveRecoveryNoticePending"] as? Bool, false)
        XCTAssertNil(runtime["archiveStartupErrorMessage"])
        XCTAssertNil(runtime["lastDbErrorMessage"])
        XCTAssertNil(runtime["archiveRecoveryTransactionIDs"])

        let healthCheck = try XCTUnwrap(root["healthCheck"] as? [String: Any])
        let issues = try XCTUnwrap(healthCheck["issues"] as? [[String: Any]])
        XCTAssertEqual(issues.first?["message"] as? String, "Health check failed")
        XCTAssertNil(issues.first?["details"])
    }

    @MainActor
    func testSuccessfulDiagnosticsProbesDestinationsOffMainAndReconcilesBookmarkOnMain() throws {
        let suiteName = "chronicle-diagnostics-destination-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        let originalBookmark = Data("original-bookmark".utf8)
        let refreshedBookmark = Data("refreshed-bookmark".utf8)
        settings.dailyFolderBookmark = originalBookmark

        let checkedAt = Date(timeIntervalSince1970: 1_735_689_600)
        let service = DiagnosticsPackageService(
            healthCheckRunner: { completion in
                completion(.success(HealthCheckReport(
                    checkedAt: checkedAt,
                    issues: [],
                    metrics: [:]
                )))
            },
            healthReportAugmenter: { report, destinationHealth in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(destinationHealth.daily.status, .ready)
                XCTAssertEqual(destinationHealth.weekly.status, .notConfigured)
                XCTAssertEqual(settings.dailyFolderBookmark, refreshedBookmark)
                return HealthCheckService.augmentedReport(
                    from: report,
                    runtimePerformance: .zero,
                    normalizationAdjustments: (merged: 0, dropped: 0),
                    shortcutStatus: .configured,
                    captureRuntime: CaptureRuntimeHealthContext(
                        activationExpected: false,
                        trackerIsRunning: false,
                        trackingPaused: false
                    ),
                    reportDestinationHealth: destinationHealth
                )
            },
            reportSettings: settings,
            reportDestinationEvaluator: { snapshot, sandboxed in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertTrue(sandboxed)
                XCTAssertEqual(snapshot.dailyBookmark, originalBookmark)
                XCTAssertNil(snapshot.weeklyBookmark)
                return ReportDestinationHealthEvaluation(
                    daily: ReportDestinationHealthResult(
                        status: .ready,
                        bookmarkWasStale: true,
                        refreshedBookmarkData: refreshedBookmark
                    ),
                    weekly: .notConfigured
                )
            },
            reportDestinationQueue: DispatchQueue(
                label: "chronicle-tests.diagnostics-report-destination"
            ),
            isAppSandboxed: true,
            runtimeErrorPresenceProvider: {
                DiagnosticsRuntimeErrorPresence(
                    archiveStartupErrorMessage: nil,
                    lastDbErrorMessage: nil
                )
            },
            nowProvider: { checkedAt }
        )

        let data = try awaitDiagnosticsData(from: service)

        XCTAssertEqual(settings.dailyFolderBookmark, refreshedBookmark)

        let root = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        let healthCheck = try XCTUnwrap(root["healthCheck"] as? [String: Any])
        let metrics = try XCTUnwrap(healthCheck["metrics"] as? [String: Any])
        XCTAssertEqual(metrics["daily_export_folder_status"] as? String, "ready")
        XCTAssertEqual(metrics["weekly_export_folder_status"] as? String, "not_configured")
        XCTAssertEqual(metrics["export_folder_check_mode"] as? String, "read_only")
        let issues = try XCTUnwrap(healthCheck["issues"] as? [[String: Any]])
        XCTAssertFalse(issues.contains {
            ($0["message"] as? String)?.contains("export folder failed") == true
        })

        let unchecked = HealthCheckService.augmentedReport(
            from: HealthCheckReport(checkedAt: checkedAt, issues: [], metrics: [:])
        )
        XCTAssertEqual(unchecked.metrics["export_folder_check_mode"], "not_run")
        XCTAssertFalse(unchecked.issues.contains {
            $0.message.contains("export folder failed")
        })
    }

    func testCreateFeedbackBundleNeverWritesRuntimeErrorSentinels() throws {
        let fileManager = FileManager.default
        let testRoot = fileManager.temporaryDirectory
            .appendingPathComponent("chronicle-diagnostics-contract-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: testRoot) }

        let service = makeService()
        let bundleService = FeedbackBundleService(
            diagnosticsService: service,
            baseFolderProvider: { testRoot.appendingPathComponent("feedback", isDirectory: true) },
            nowProvider: { Date(timeIntervalSince1970: 1_735_689_600) },
            fileManager: fileManager,
            queue: DispatchQueue(label: "chronicle-tests.diagnostics-bundle")
        )

        let completion = expectation(description: "feedback bundle created")
        var bundleResult: Result<FeedbackBundleResult, Error>?
        bundleService.createBundle {
            bundleResult = $0
            completion.fulfill()
        }
        wait(for: [completion], timeout: 5)

        let bundle = try XCTUnwrap(bundleResult).get()
        XCTAssertTrue(fileManager.fileExists(atPath: bundle.diagnosticsURL.path))
        XCTAssertTrue(fileManager.fileExists(atPath: bundle.templateURL.path))

        let exportedText = try completeTextOutput(
            under: bundle.folderURL,
            relativeTo: testRoot,
            fileManager: fileManager
        )
        assertNoSentinels(in: exportedText)

        let diagnosticsData = try Data(contentsOf: bundle.diagnosticsURL)
        let root = try XCTUnwrap(
            JSONSerialization.jsonObject(with: diagnosticsData) as? [String: Any]
        )
        let runtime = try XCTUnwrap(root["runtime"] as? [String: Any])
        XCTAssertEqual(runtime["archiveStartupErrorRecorded"] as? Bool, true)
        XCTAssertEqual(runtime["databaseErrorRecorded"] as? Bool, true)
    }

    func testCancellingDeferredFeedbackBundleIgnoresOldDiagnosticsAndAllowsImmediateRestart() throws {
        let fileManager = FileManager.default
        let testRoot = fileManager.temporaryDirectory
            .appendingPathComponent("chronicle-feedback-cancel-deferred-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: testRoot) }

        var healthCheckCallbacks: [(Result<HealthCheckReport, Error>) -> Void] = []
        let diagnosticsService = DiagnosticsPackageService(
            healthCheckRunner: { healthCheckCallbacks.append($0) },
            healthReportAugmenter: { report, _ in report },
            runtimeErrorPresenceProvider: {
                DiagnosticsRuntimeErrorPresence(
                    archiveStartupErrorMessage: nil,
                    lastDbErrorMessage: nil
                )
            },
            nowProvider: { Date(timeIntervalSince1970: 1_735_689_600) }
        )
        let bundleService = FeedbackBundleService(
            diagnosticsService: diagnosticsService,
            baseFolderProvider: { testRoot.appendingPathComponent("feedback", isDirectory: true) },
            nowProvider: { Date(timeIntervalSince1970: 1_735_689_600) },
            fileManager: fileManager,
            queue: DispatchQueue(label: "chronicle-tests.feedback-cancel-deferred")
        )

        let firstCompletion = expectation(description: "first creation cancelled exactly once")
        firstCompletion.assertForOverFulfill = true
        var firstCompletionCount = 0
        var firstResult: Result<FeedbackBundleResult, Error>?
        XCTAssertTrue(bundleService.createBundle {
            firstCompletionCount += 1
            firstResult = $0
            firstCompletion.fulfill()
        })
        XCTAssertEqual(healthCheckCallbacks.count, 1)
        XCTAssertTrue(bundleService.isCreating)

        XCTAssertTrue(bundleService.cancelBundleCreation())

        let secondCompletion = expectation(description: "replacement creation completes")
        secondCompletion.assertForOverFulfill = true
        var secondCompletionCount = 0
        var secondResult: Result<FeedbackBundleResult, Error>?
        XCTAssertTrue(bundleService.createBundle {
            secondCompletionCount += 1
            secondResult = $0
            secondCompletion.fulfill()
        })
        XCTAssertEqual(healthCheckCallbacks.count, 2)
        XCTAssertTrue(bundleService.isCreating)

        healthCheckCallbacks[0](.failure(SentinelError(errorDescription: "stale diagnostics")))
        let staleCallbackDrain = expectation(description: "stale diagnostics callback drained")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            staleCallbackDrain.fulfill()
        }
        wait(for: [firstCompletion, staleCallbackDrain], timeout: 2)

        XCTAssertEqual(firstCompletionCount, 1)
        if case .failure(let error) = try XCTUnwrap(firstResult) {
            XCTAssertEqual(error as? FeedbackBundleError, .cancelled)
        } else {
            XCTFail("Cancelled feedback bundle unexpectedly succeeded")
        }
        XCTAssertEqual(secondCompletionCount, 0)
        XCTAssertTrue(bundleService.isCreating)

        healthCheckCallbacks[1](.failure(SentinelError(errorDescription: "current diagnostics")))
        wait(for: [secondCompletion], timeout: 5)

        XCTAssertEqual(firstCompletionCount, 1)
        XCTAssertEqual(secondCompletionCount, 1)
        XCTAssertFalse(bundleService.isCreating)
        let replacementBundle = try XCTUnwrap(secondResult).get()
        XCTAssertTrue(fileManager.fileExists(atPath: replacementBundle.folderURL.path))
    }

    func testCancellingFeedbackBundleAfterStagingCreationRemovesOnlyStagingDirectory() throws {
        let fileManager = FileManager.default
        let testRoot = fileManager.temporaryDirectory
            .appendingPathComponent("chronicle-feedback-cancel-staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: testRoot) }

        let stagingCreated = expectation(description: "feedback staging directory created")
        let releaseWriter = DispatchSemaphore(value: 0)
        let stagingURLLock = NSLock()
        var stagingURL: URL?
        let feedbackFolder = testRoot.appendingPathComponent("feedback", isDirectory: true)
        let bundleService = FeedbackBundleService(
            diagnosticsService: makeService(),
            baseFolderProvider: { feedbackFolder },
            nowProvider: { Date(timeIntervalSince1970: 1_735_689_600) },
            fileManager: fileManager,
            queue: DispatchQueue(label: "chronicle-tests.feedback-cancel-staging"),
            stagingFolderDidCreate: { url in
                stagingURLLock.lock()
                stagingURL = url
                stagingURLLock.unlock()
                stagingCreated.fulfill()
                _ = releaseWriter.wait(timeout: .now() + 5)
            }
        )

        let completion = expectation(description: "staged creation cancelled exactly once")
        completion.assertForOverFulfill = true
        var completionCount = 0
        var result: Result<FeedbackBundleResult, Error>?
        XCTAssertTrue(bundleService.createBundle {
            completionCount += 1
            result = $0
            completion.fulfill()
        })
        wait(for: [stagingCreated], timeout: 5)

        stagingURLLock.lock()
        let createdStagingURL = stagingURL
        stagingURLLock.unlock()
        let unwrappedStagingURL = try XCTUnwrap(createdStagingURL)
        XCTAssertTrue(fileManager.fileExists(atPath: unwrappedStagingURL.path))

        let siblingURL = feedbackFolder.appendingPathComponent("keep-me.txt")
        try Data("keep".utf8).write(to: siblingURL, options: .atomic)

        XCTAssertTrue(bundleService.cancelBundleCreation())
        XCTAssertFalse(bundleService.isCreating)
        releaseWriter.signal()
        wait(for: [completion], timeout: 2)

        let cleanupFinished = expectation(description: "cancelled staging directory removed")
        DispatchQueue.global(qos: .utility).async {
            let deadline = Date().addingTimeInterval(2)
            while fileManager.fileExists(atPath: unwrappedStagingURL.path), Date() < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            if !fileManager.fileExists(atPath: unwrappedStagingURL.path) {
                cleanupFinished.fulfill()
            }
        }
        wait(for: [cleanupFinished], timeout: 3)

        XCTAssertEqual(completionCount, 1)
        if case .failure(let error) = try XCTUnwrap(result) {
            XCTAssertEqual(error as? FeedbackBundleError, .cancelled)
        } else {
            XCTFail("Cancelled staged feedback bundle unexpectedly succeeded")
        }
        XCTAssertFalse(fileManager.fileExists(atPath: unwrappedStagingURL.path))
        XCTAssertTrue(fileManager.fileExists(atPath: siblingURL.path))
    }

    func testFeedbackCancellationDrainsWriterLeaseBeforeWipeAndStaleDiagnosticsCannotRecreateOutput() throws {
        let fileManager = FileManager.default
        let testRoot = fileManager.temporaryDirectory
            .appendingPathComponent("chronicle-feedback-cancel-wipe-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: testRoot) }

        var healthCheckCallbacks: [(Result<HealthCheckReport, Error>) -> Void] = []
        let diagnosticsService = DiagnosticsPackageService(
            healthCheckRunner: { healthCheckCallbacks.append($0) },
            healthReportAugmenter: { report, _ in report },
            runtimeErrorPresenceProvider: {
                DiagnosticsRuntimeErrorPresence(
                    archiveStartupErrorMessage: nil,
                    lastDbErrorMessage: nil
                )
            },
            nowProvider: { Date(timeIntervalSince1970: 1_735_689_600) }
        )
        let coordinator = ArchiveCriticalOperationCoordinator()
        let writerQueue = DispatchQueue(label: "chronicle-tests.feedback-cancel-wipe")
        let feedbackFolder = testRoot.appendingPathComponent("feedback", isDirectory: true)
        let writerPassedActiveCheck = expectation(
            description: "feedback writer passed its initial active-ID check"
        )
        writerPassedActiveCheck.assertForOverFulfill = true
        let releaseWriter = DispatchSemaphore(value: 0)
        let bundleService = FeedbackBundleService(
            diagnosticsService: diagnosticsService,
            archiveCriticalOperationCoordinator: coordinator,
            baseFolderProvider: {
                writerPassedActiveCheck.fulfill()
                if releaseWriter.wait(timeout: .now() + 5) == .timedOut {
                    XCTFail("Timed out waiting to release the feedback writer.")
                }
                return feedbackFolder
            },
            nowProvider: { Date(timeIntervalSince1970: 1_735_689_600) },
            fileManager: fileManager,
            queue: writerQueue
        )
        let stateLock = NSLock()
        var cancellationCompletionDelivered = false
        var wipeCallbackCount = 0
        let cancellationCompleted = expectation(description: "cancellation completion delivered")
        cancellationCompleted.assertForOverFulfill = true

        XCTAssertTrue(bundleService.createBundle { result in
            if case .failure(let error) = result {
                XCTAssertEqual(error as? FeedbackBundleError, .cancelled)
            } else {
                XCTFail("A cancelled feedback bundle unexpectedly succeeded.")
            }
            stateLock.lock()
            cancellationCompletionDelivered = true
            stateLock.unlock()
            cancellationCompleted.fulfill()
        })
        XCTAssertEqual(healthCheckCallbacks.count, 1)
        healthCheckCallbacks[0](.success(HealthCheckReport(
            checkedAt: Date(timeIntervalSince1970: 1_735_689_600),
            issues: [],
            metrics: [:]
        )))
        wait(for: [writerPassedActiveCheck], timeout: 2)
        XCTAssertTrue(bundleService.cancelBundleCreation())

        let wipeStarted = expectation(description: "wipe starts after cancellation retires writer lease")
        wipeStarted.assertForOverFulfill = true
        XCTAssertTrue(coordinator.requestArchiveWipeWhenIdle { lease in
            stateLock.lock()
            wipeCallbackCount += 1
            let cancellationWasDelivered = cancellationCompletionDelivered
            stateLock.unlock()
            XCTAssertTrue(
                cancellationWasDelivered,
                "Cancellation completion must run before its output lease can hand off to wipe."
            )
            try? fileManager.removeItem(at: feedbackFolder)
            lease.finish()
            wipeStarted.fulfill()
        })
        XCTAssertFalse(bundleService.createBundle { _ in
            XCTFail("Wipe authorization must reject replacement feedback output.")
        })

        let mainQueueObserved = expectation(
            description: "main queue observed writer-blocked cancellation"
        )
        DispatchQueue.main.async {
            stateLock.lock()
            let completionWasDelivered = cancellationCompletionDelivered
            let callbackCount = wipeCallbackCount
            stateLock.unlock()
            XCTAssertFalse(completionWasDelivered)
            XCTAssertEqual(callbackCount, 0)
            mainQueueObserved.fulfill()
        }
        wait(for: [mainQueueObserved], timeout: 1)

        releaseWriter.signal()
        wait(for: [cancellationCompleted, wipeStarted], timeout: 2)
        XCTAssertFalse(coordinator.isRunning)
        XCTAssertFalse(fileManager.fileExists(atPath: feedbackFolder.path))

        healthCheckCallbacks[0](.failure(SentinelError(errorDescription: "stale diagnostics")))
        let staleDiagnosticsDrained = expectation(description: "stale diagnostics callback ignored after wipe")
        DispatchQueue.main.async {
            XCTAssertFalse(
                fileManager.fileExists(atPath: feedbackFolder.path),
                "A pre-cancellation diagnostics callback must not recreate plaintext after wipe."
            )
            staleDiagnosticsDrained.fulfill()
        }
        wait(for: [staleDiagnosticsDrained], timeout: 1)
        stateLock.lock()
        let finalWipeCallbackCount = wipeCallbackCount
        stateLock.unlock()
        XCTAssertEqual(finalWipeCallbackCount, 1)

        // Probe the user-completion boundary without a pending wipe lease: the
        // feedback lease itself must still be active for the entire callback.
        var completionProbeCallbacks: [(Result<HealthCheckReport, Error>) -> Void] = []
        let completionProbeDiagnostics = DiagnosticsPackageService(
            healthCheckRunner: { completionProbeCallbacks.append($0) },
            healthReportAugmenter: { report, _ in report },
            runtimeErrorPresenceProvider: {
                DiagnosticsRuntimeErrorPresence(
                    archiveStartupErrorMessage: nil,
                    lastDbErrorMessage: nil
                )
            },
            nowProvider: { Date(timeIntervalSince1970: 1_735_689_600) }
        )
        let completionProbeCoordinator = ArchiveCriticalOperationCoordinator()
        let completionProbeService = FeedbackBundleService(
            diagnosticsService: completionProbeDiagnostics,
            archiveCriticalOperationCoordinator: completionProbeCoordinator,
            baseFolderProvider: {
                testRoot.appendingPathComponent("completion-probe", isDirectory: true)
            },
            nowProvider: { Date(timeIntervalSince1970: 1_735_689_600) },
            fileManager: fileManager,
            queue: DispatchQueue(label: "chronicle-tests.feedback-completion-probe")
        )
        let completionBoundaryProbed = expectation(
            description: "feedback completion retains its output lease"
        )
        completionBoundaryProbed.assertForOverFulfill = true
        XCTAssertTrue(completionProbeService.createBundle { result in
            if case .failure(let error) = result {
                XCTAssertEqual(error as? FeedbackBundleError, .cancelled)
            } else {
                XCTFail("The completion-boundary probe unexpectedly succeeded.")
            }
            XCTAssertTrue(
                completionProbeCoordinator.requestTerminationWhenIdle {
                    XCTFail("The completion probe's cancellable Quit callback was not removed.")
                },
                "Feedback output lease was released before its user completion returned."
            )
            completionProbeCoordinator.cancelTerminationRequest()
            completionBoundaryProbed.fulfill()
        })
        XCTAssertEqual(completionProbeCallbacks.count, 1)
        XCTAssertTrue(completionProbeService.cancelBundleCreation())
        wait(for: [completionBoundaryProbed], timeout: 2)
        XCTAssertFalse(completionProbeCoordinator.isRunning)
    }

    private func makeService() -> DiagnosticsPackageService {
        DiagnosticsPackageService(
            healthCheckRunner: { completion in
                completion(.failure(SentinelError(errorDescription: Sentinel.combined)))
            },
            healthReportAugmenter: { report, _ in report },
            runtimeErrorPresenceProvider: {
                DiagnosticsRuntimeErrorPresence(
                    archiveStartupErrorMessage: "Archive startup failed: \(Sentinel.combined)",
                    lastDbErrorMessage: "Database operation failed: \(Sentinel.combined)"
                )
            },
            archiveRecoveryPresenceProvider: {
                DiagnosticsArchiveRecoveryPresence(
                    observedCount: 2,
                    lastObservedAt: Date(timeIntervalSince1970: 1_735_689_600),
                    noticePending: false
                )
            },
            nowProvider: { Date(timeIntervalSince1970: 1_735_689_600) }
        )
    }

    private func awaitDiagnosticsData(from service: DiagnosticsPackageService) throws -> Data {
        let completion = expectation(description: "diagnostics JSON built")
        var result: Result<Data, Error>?
        service.buildDiagnosticsJSON {
            XCTAssertTrue(Thread.isMainThread)
            result = $0
            completion.fulfill()
        }
        wait(for: [completion], timeout: 5)
        return try XCTUnwrap(result).get()
    }

    private func completeTextOutput(
        under folderURL: URL,
        relativeTo rootURL: URL,
        fileManager: FileManager
    ) throws -> String {
        let resourceKeys: Set<URLResourceKey> = [.isRegularFileKey]
        let files = try XCTUnwrap(
            fileManager.enumerator(
                at: folderURL,
                includingPropertiesForKeys: Array(resourceKeys),
                options: [.skipsHiddenFiles]
            )?.allObjects as? [URL]
        )

        return try files.sorted { $0.path < $1.path }.reduce(into: "") { output, url in
            output += url.path.replacingOccurrences(of: rootURL.path, with: "")
            let values = try url.resourceValues(forKeys: resourceKeys)
            if values.isRegularFile == true {
                let data = try Data(contentsOf: url)
                output += String(decoding: data, as: UTF8.self)
            }
        }
    }

    private func assertNoSentinels(
        in output: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for sentinel in Sentinel.all {
            XCTAssertFalse(
                output.contains(sentinel),
                "Diagnostics output leaked sensitive sentinel: \(sentinel)",
                file: file,
                line: line
            )
        }
    }
}
