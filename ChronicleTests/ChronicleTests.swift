import Combine
import AppKit
import Carbon
import SQLCipher
import UserNotifications
import XCTest
@testable import Chronicle

@MainActor
final class AppRuntimeUnitTestIsolationTests: XCTestCase {
    func testLocalStateWipeDomainIgnoresUITestOverrideOutsideUITestMode() {
        XCTAssertEqual(
            AppRuntime.localStatePersistentDomainName(
                isUITestMode: false,
                uiTestDefaultsSuiteName: "attacker.controlled.domain",
                bundleIdentifier: "com.Chronicle.Chronicle"
            ),
            "com.Chronicle.Chronicle"
        )
        XCTAssertEqual(
            AppRuntime.localStatePersistentDomainName(
                isUITestMode: true,
                uiTestDefaultsSuiteName: "com.Chronicle.Chronicle.ui-tests.fixture",
                bundleIdentifier: "com.Chronicle.Chronicle"
            ),
            "com.Chronicle.Chronicle.ui-tests.fixture"
        )
        XCTAssertEqual(
            AppRuntime.localStatePersistentDomainName(
                isUITestMode: true,
                uiTestDefaultsSuiteName: "",
                bundleIdentifier: "com.Chronicle.Chronicle"
            ),
            "com.Chronicle.Chronicle"
        )
        XCTAssertNil(
            AppRuntime.localStatePersistentDomainName(
                isUITestMode: false,
                uiTestDefaultsSuiteName: nil,
                bundleIdentifier: nil
            )
        )

        #if DEBUG
        for fixture in AppRuntime.UITestOnboardingHealthState.allCases {
            XCTAssertEqual(
                AppRuntime.resolveUITestOnboardingHealthState(environment: [
                    "CHRONICLE_UI_TEST_MODE": "1",
                    "CHRONICLE_UI_TEST_ONBOARDING_HEALTH_STATE": fixture.rawValue
                ]),
                fixture
            )
        }
        XCTAssertNil(AppRuntime.resolveUITestOnboardingHealthState(environment: [
            "CHRONICLE_UI_TEST_ONBOARDING_HEALTH_STATE": "ready"
        ]))
        XCTAssertNil(AppRuntime.resolveUITestOnboardingHealthState(environment: [
            "CHRONICLE_UI_TEST_MODE": "1",
            "CHRONICLE_UI_TEST_ONBOARDING_HEALTH_STATE": "READY"
        ]))
        XCTAssertNil(AppRuntime.resolveUITestOnboardingHealthState(environment: [
            "CHRONICLE_UI_TEST_MODE": "1",
            "CHRONICLE_UI_TEST_ONBOARDING_HEALTH_STATE": "blocked"
        ]))

        for fixture in AppRuntime.UITestLaunchAtLoginStatus.allCases {
            XCTAssertEqual(
                AppRuntime.resolveUITestLaunchAtLoginStatus(environment: [
                    "CHRONICLE_UI_TEST_MODE": "1",
                    "CHRONICLE_UI_TEST_LAUNCH_AT_LOGIN_STATUS": fixture.rawValue
                ]),
                fixture
            )
        }
        XCTAssertEqual(
            AppRuntime.resolveUITestLaunchAtLoginStatus(environment: [
                "CHRONICLE_UI_TEST_MODE": "1"
            ]),
            .disabled
        )
        XCTAssertNil(AppRuntime.resolveUITestLaunchAtLoginStatus(environment: [
            "CHRONICLE_UI_TEST_LAUNCH_AT_LOGIN_STATUS": "requiresApproval"
        ]))
        XCTAssertNil(AppRuntime.resolveUITestLaunchAtLoginStatus(environment: [
            "CHRONICLE_UI_TEST_MODE": "1",
            "CHRONICLE_UI_TEST_LAUNCH_AT_LOGIN_STATUS": "pending"
        ]))
        XCTAssertTrue(AppRuntime.resolveUITestQuickMarkerMinimumSize(environment: [
            "CHRONICLE_UI_TEST_MODE": "1",
            "CHRONICLE_UI_TEST_QUICK_MARKER_MINIMUM_SIZE": "1"
        ]))
        XCTAssertFalse(AppRuntime.resolveUITestQuickMarkerMinimumSize(environment: [
            "CHRONICLE_UI_TEST_QUICK_MARKER_MINIMUM_SIZE": "1"
        ]))
        XCTAssertFalse(AppRuntime.resolveUITestQuickMarkerMinimumSize(environment: [
            "CHRONICLE_UI_TEST_MODE": "1",
            "CHRONICLE_UI_TEST_QUICK_MARKER_MINIMUM_SIZE": "true"
        ]))

        let runtimeNow: Int64 = 1_800_000_000
        let runtimeWorkspace = "chronicle-ui-tests-en-runtime-fixture"
        let runtimeWorkspaceContainer = AppRuntime.uiTestRuntimeFixtureWorkspaceContainer(
            homeDirectory: URL(
                fileURLWithPath: "/tmp/chronicle-runtime-fixture-home",
                isDirectory: true
            )
        )
        let runtimeEnvironment: [String: String] = [
            "CHRONICLE_UI_TEST_MODE": "1",
            "CHRONICLE_UI_TEST_DEFAULTS_SUITE":
                "com.Chronicle.Chronicle.ui-tests.\(runtimeWorkspace)",
            "CHRONICLE_UI_TEST_APP_SUPPORT_DIR":
                runtimeWorkspaceContainer
                    .appendingPathComponent(runtimeWorkspace, isDirectory: true)
                    .appendingPathComponent("app-support", isDirectory: true)
                    .path,
            "CHRONICLE_UI_TEST_RUNTIME_ANCHOR_EPOCH": "\(runtimeNow - 180)"
        ]
        for kind in AppRuntime.UITestRuntimeFixtureKind.allCases {
            var environment = runtimeEnvironment
            environment["CHRONICLE_UI_TEST_RUNTIME_FIXTURE"] = kind.rawValue
            if kind == .noEvents {
                environment.removeValue(forKey: "CHRONICLE_UI_TEST_RUNTIME_ANCHOR_EPOCH")
            }
            let fixture = AppRuntime.resolveUITestRuntimeFixture(
                environment: environment,
                nowEpoch: runtimeNow,
                trustedWorkspaceContainer: runtimeWorkspaceContainer
            )
            XCTAssertEqual(fixture?.kind, kind)
            switch kind {
            case .automaticCaptureSuccess:
                XCTAssertEqual(fixture?.captureObservations.count, 2)
                XCTAssertEqual(
                    fixture?.captureObservations.first?.appName,
                    AppRuntime.UITestRuntimeFixture.capturedAppName
                )
                XCTAssertEqual(
                    fixture?.captureObservations.last?.bundleIdentifier,
                    AppRuntime.UITestRuntimeFixture.boundaryBundleIdentifier
                )
                XCTAssertEqual(fixture?.rawEventWriteFailureCount, 0)
            case .automaticCaptureWriteFailure:
                XCTAssertEqual(fixture?.captureObservations.count, 1)
                XCTAssertEqual(fixture?.rawEventWriteFailureCount, 1)
            case .noEvents:
                XCTAssertTrue(fixture?.captureObservations.isEmpty == true)
                XCTAssertNil(fixture?.anchorEpoch)
            }
        }
        XCTAssertNil(AppRuntime.resolveUITestRuntimeFixture(
            environment: runtimeEnvironment.merging([
                "CHRONICLE_UI_TEST_RUNTIME_FIXTURE": "automatic-capture-success",
                "CHRONICLE_UI_TEST_MODE": "0"
            ]) { _, replacement in replacement },
            nowEpoch: runtimeNow,
            trustedWorkspaceContainer: runtimeWorkspaceContainer
        ))
        XCTAssertNil(AppRuntime.resolveUITestRuntimeFixture(
            environment: runtimeEnvironment.merging([
                "CHRONICLE_UI_TEST_RUNTIME_FIXTURE": "arbitrary-events"
            ]) { _, replacement in replacement },
            nowEpoch: runtimeNow,
            trustedWorkspaceContainer: runtimeWorkspaceContainer
        ))
        XCTAssertNil(AppRuntime.resolveUITestRuntimeFixture(
            environment: runtimeEnvironment.merging([
                "CHRONICLE_UI_TEST_RUNTIME_FIXTURE": "automatic-capture-success",
                "CHRONICLE_UI_TEST_RUNTIME_ANCHOR_EPOCH": "\(runtimeNow)"
            ]) { _, replacement in replacement },
            nowEpoch: runtimeNow,
            trustedWorkspaceContainer: runtimeWorkspaceContainer
        ))
        XCTAssertNil(AppRuntime.resolveUITestRuntimeFixture(
            environment: runtimeEnvironment.merging([
                "CHRONICLE_UI_TEST_RUNTIME_FIXTURE": "automatic-capture-success",
                "CHRONICLE_UI_TEST_APP_SUPPORT_DIR":
                    "/Users/example/Library/Application Support/Chronicle"
            ]) { _, replacement in replacement },
            nowEpoch: runtimeNow,
            trustedWorkspaceContainer: runtimeWorkspaceContainer
        ))
        XCTAssertNil(AppRuntime.resolveUITestRuntimeFixture(
            environment: runtimeEnvironment.merging([
                "CHRONICLE_UI_TEST_RUNTIME_FIXTURE": "automatic-capture-success",
                "CHRONICLE_UI_TEST_APP_SUPPORT_DIR":
                    "/tmp/ChronicleUITests/\(runtimeWorkspace)/app-support"
            ]) { _, replacement in replacement },
            nowEpoch: runtimeNow,
            trustedWorkspaceContainer: runtimeWorkspaceContainer
        ))

        XCTAssertTrue(AppRuntime.isolatedStartupBypassPolicy(
            isRunningUnitTests: true,
            isUITestMode: false,
            didRequestRuntimeFixture: false
        ))
        XCTAssertTrue(AppRuntime.isolatedStartupBypassPolicy(
            isRunningUnitTests: true,
            isUITestMode: true,
            didRequestRuntimeFixture: false
        ))
        XCTAssertFalse(AppRuntime.isolatedStartupBypassPolicy(
            isRunningUnitTests: true,
            isUITestMode: true,
            didRequestRuntimeFixture: true
        ))
        XCTAssertFalse(AppRuntime.isolatedStartupBypassPolicy(
            isRunningUnitTests: false,
            isUITestMode: false,
            didRequestRuntimeFixture: false
        ))
        XCTAssertTrue(AppRuntime.runtimeServicesDisabledPolicy(
            isRunningUnitTests: true,
            isUITestMode: true,
            hasValidatedRuntimeFixture: false
        ))
        XCTAssertFalse(AppRuntime.runtimeServicesDisabledPolicy(
            isRunningUnitTests: true,
            isUITestMode: true,
            hasValidatedRuntimeFixture: true
        ))
        #endif
    }

    func testRuntimeFixtureTrustsOnlyTheMatchingXCUIRunnerContainer() {
        let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)
        let workspace = "chronicle-ui-tests-en-0"
        let expectedRoot = home.appendingPathComponent(
            "Library/Containers/com.Chronicle.Chronicle.UISmoke.xctrunner/Data/Library/Application Support/ChronicleUITests",
            isDirectory: true
        )
        let trusted = AppRuntime.uiTestRuntimeFixtureWorkspaceContainer(homeDirectory: home)
        XCTAssertEqual(trusted, expectedRoot)
        let values = [
            "CHRONICLE_UI_TEST_MODE": "1",
            "CHRONICLE_UI_TEST_RUNTIME_FIXTURE": "no-events",
            "CHRONICLE_UI_TEST_DEFAULTS_SUITE": "com.Chronicle.Chronicle.ui-tests.\(workspace)",
            "CHRONICLE_UI_TEST_APP_SUPPORT_DIR": expectedRoot.appendingPathComponent("\(workspace)/app-support").path
        ]
        XCTAssertNotNil(AppRuntime.resolveUITestRuntimeFixture(
            environment: values, nowEpoch: 1000, trustedWorkspaceContainer: trusted
        ))
        for other in ["com.Chronicle.Chronicle", "other.xctrunner", "com.Chronicle.Chronicle.UISmoke"] {
            var bad = values
            bad["CHRONICLE_UI_TEST_APP_SUPPORT_DIR"] = values["CHRONICLE_UI_TEST_APP_SUPPORT_DIR"]?
                .replacingOccurrences(of: "com.Chronicle.Chronicle.UISmoke.xctrunner", with: other)
            XCTAssertNil(AppRuntime.resolveUITestRuntimeFixture(
                environment: bad, nowEpoch: 1000, trustedWorkspaceContainer: trusted
            ))
        }
    }

    func testSharedDatabaseUsesTemporaryUnitTestStorageWithoutKeychain() throws {
        let fixtureRoot = URL(fileURLWithPath: "/tmp/chronicle-runtime-isolation-fixture", isDirectory: true)
        let fixture = try XCTUnwrap(AppRuntime.makeUnitTestHostStorage(
            environment: ["CHRONICLE_UNIT_TEST_MODE": "1"],
            temporaryDirectory: fixtureRoot,
            uniqueIdentifier: "host-42"
        ))

        XCTAssertEqual(
            fixture.appSupportDirectory,
            fixtureRoot
                .appendingPathComponent("ChronicleUnitTests", isDirectory: true)
                .appendingPathComponent("host-42", isDirectory: true)
        )
        XCTAssertEqual(fixture.databaseKey, Data(repeating: 0xA5, count: 32))
        XCTAssertEqual(fixture.defaultsSuiteName, "com.Chronicle.Chronicle.unit-tests.host-42")
        XCTAssertNil(AppRuntime.makeUnitTestHostStorage(
            environment: [:],
            temporaryDirectory: fixtureRoot,
            uniqueIdentifier: "ordinary-launch"
        ))
        XCTAssertNil(AppRuntime.makeUnitTestHostStorage(
            environment: [
                "CHRONICLE_UNIT_TEST_MODE": "1",
                "CHRONICLE_UI_TEST_MODE": "1"
            ],
            temporaryDirectory: fixtureRoot,
            uniqueIdentifier: "ui-test"
        ))

        let activeStorage = try XCTUnwrap(AppRuntime.unitTestHostStorage)
        XCTAssertEqual(DatabaseService.shared.appSupportURL, activeStorage.appSupportDirectory)
        XCTAssertEqual(
            DatabaseService.shared.databaseURL,
            activeStorage.appSupportDirectory.appendingPathComponent("activity.sqlite")
        )
        XCTAssertEqual(
            try DatabaseService.shared.databaseKeyProvider(false),
            activeStorage.databaseKey
        )
        XCTAssertEqual(DatabaseService.shared.wipeDatabaseURLs, [DatabaseService.shared.databaseURL])

        let isolatedDefaults = AppRuntime.configuredDefaults()
        let sentinelKey = "unit-test-isolation.\(UUID().uuidString)"
        isolatedDefaults.set("isolated", forKey: sentinelKey)
        defer { isolatedDefaults.removeObject(forKey: sentinelKey) }
        XCTAssertNil(UserDefaults.standard.object(forKey: sentinelKey))
    }

    func testUnsandboxedDefaultsMigrationPreservesV105ScopedBookmarksAndUsesNewerLegacyValues() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("chronicle-defaults-migration-\(UUID().uuidString)", isDirectory: true)
        let legacyURL = root.appendingPathComponent("legacy.plist")
        let currentURL = root.appendingPathComponent("current.plist")
        let exportFolder = root.appendingPathComponent("exports", isDirectory: true)
        let suiteName = "chronicle-tests-defaults-newer-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: exportFolder, withIntermediateDirectories: true)

        let scopedBookmark = try exportFolder.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let legacyValues: [String: Any] = [
            "reports.dailyFolderBookmark": scopedBookmark,
            "reports.weeklyFolderBookmark": scopedBookmark,
            "reports.csvFolderBookmark": scopedBookmark,
            "settings.windowTitleAllowedBundleIDs": ["example.legacy.editor"],
            "shared": "legacy-newer",
            AppRuntime.unsandboxedMigrationKey: false
        ]
        let legacyData = try PropertyListSerialization.data(
            fromPropertyList: legacyValues,
            format: .binary,
            options: 0
        )
        try legacyData.write(to: legacyURL)
        try Data("current".utf8).write(to: currentURL)
        defaults.set("current-older", forKey: "shared")

        let older = Date(timeIntervalSince1970: 1_700_000_000)
        let newer = older.addingTimeInterval(60)
        try FileManager.default.setAttributes([.modificationDate: older], ofItemAtPath: currentURL.path)
        try FileManager.default.setAttributes([.modificationDate: newer], ofItemAtPath: legacyURL.path)

        XCTAssertEqual(
            AppRuntime.migrateUnsandboxedDefaults(
                legacyPreferencesURL: legacyURL,
                currentPreferencesURL: currentURL,
                defaults: defaults,
                trustedRoots: [FileManager.default.temporaryDirectory]
            ),
            .migrated
        )
        XCTAssertEqual(defaults.string(forKey: "shared"), "legacy-newer")
        XCTAssertEqual(defaults.data(forKey: "reports.dailyFolderBookmark"), scopedBookmark)
        XCTAssertEqual(
            defaults.stringArray(forKey: "settings.windowTitleAllowedBundleIDs"),
            ["example.legacy.editor"]
        )
        XCTAssertTrue(defaults.bool(forKey: AppRuntime.unsandboxedMigrationKey))

        let reportSettings = ReportSettings.makeTestInstance(defaults: defaults)
        let expectedPath = exportFolder.resolvingSymlinksInPath().path
        XCTAssertEqual(
            try reportSettings.resolveDailyFolderURL()?.resolvingSymlinksInPath().path,
            expectedPath
        )
        XCTAssertEqual(
            try reportSettings.resolveWeeklyFolderURL()?.resolvingSymlinksInPath().path,
            expectedPath
        )
        XCTAssertEqual(
            try reportSettings.resolveCsvFolderURL()?.resolvingSymlinksInPath().path,
            expectedPath
        )
        XCTAssertEqual(
            AppRuntime.migrateUnsandboxedDefaults(
                legacyPreferencesURL: legacyURL,
                currentPreferencesURL: currentURL,
                defaults: defaults,
                trustedRoots: [FileManager.default.temporaryDirectory]
            ),
            .alreadyCompleted
        )
    }

    func testUnsandboxedDefaultsMigrationKeepsNewerCurrentValuesAndFillsMissingKeys() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("chronicle-defaults-current-newer-\(UUID().uuidString)", isDirectory: true)
        let legacyURL = root.appendingPathComponent("legacy.plist")
        let currentURL = root.appendingPathComponent("current.plist")
        let suiteName = "chronicle-tests-defaults-current-newer-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let legacyData = try PropertyListSerialization.data(
            fromPropertyList: ["shared": "legacy-older", "legacyOnly": 42],
            format: .binary,
            options: 0
        )
        try legacyData.write(to: legacyURL)
        try Data("current".utf8).write(to: currentURL)
        defaults.set("current-newer", forKey: "shared")
        let older = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: older], ofItemAtPath: legacyURL.path)
        try FileManager.default.setAttributes(
            [.modificationDate: older.addingTimeInterval(60)],
            ofItemAtPath: currentURL.path
        )

        XCTAssertEqual(
            AppRuntime.migrateUnsandboxedDefaults(
                legacyPreferencesURL: legacyURL,
                currentPreferencesURL: currentURL,
                defaults: defaults,
                trustedRoots: [FileManager.default.temporaryDirectory]
            ),
            .migrated
        )
        XCTAssertEqual(defaults.string(forKey: "shared"), "current-newer")
        XCTAssertEqual(defaults.integer(forKey: "legacyOnly"), 42)
        XCTAssertTrue(defaults.bool(forKey: AppRuntime.unsandboxedMigrationKey))
    }

    func testUnsandboxedDefaultsMigrationRetriesMalformedLegacyPreferences() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("chronicle-defaults-retry-\(UUID().uuidString)", isDirectory: true)
        let legacyURL = root.appendingPathComponent("legacy.plist")
        let currentURL = root.appendingPathComponent("current.plist")
        let suiteName = "chronicle-tests-defaults-retry-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("not a property list".utf8).write(to: legacyURL)

        XCTAssertEqual(
            AppRuntime.migrateUnsandboxedDefaults(
                legacyPreferencesURL: legacyURL,
                currentPreferencesURL: currentURL,
                defaults: defaults,
                trustedRoots: [FileManager.default.temporaryDirectory]
            ),
            .retryRequired
        )
        XCTAssertFalse(defaults.bool(forKey: AppRuntime.unsandboxedMigrationKey))

        let validData = try PropertyListSerialization.data(
            fromPropertyList: ["recovered": true],
            format: .binary,
            options: 0
        )
        try validData.write(to: legacyURL, options: .atomic)
        XCTAssertEqual(
            AppRuntime.migrateUnsandboxedDefaults(
                legacyPreferencesURL: legacyURL,
                currentPreferencesURL: currentURL,
                defaults: defaults,
                trustedRoots: [FileManager.default.temporaryDirectory]
            ),
            .migrated
        )
        XCTAssertTrue(defaults.bool(forKey: "recovered"))
        XCTAssertTrue(defaults.bool(forKey: AppRuntime.unsandboxedMigrationKey))
    }

    func testUnsandboxedDefaultsMigrationRejectsFinalSymlinksAndRetriesAfterRegularReplacement() throws {
        let fixtureRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("chronicle-defaults-symlink-retry-\(UUID().uuidString)", isDirectory: true)
        let trustedRoot = fixtureRoot.appendingPathComponent("trusted", isDirectory: true)
        let outsideRoot = fixtureRoot.appendingPathComponent("outside", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: fixtureRoot) }
        try FileManager.default.createDirectory(at: trustedRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideRoot, withIntermediateDirectories: true)

        for fixtureName in ["live", "broken"] {
            let caseRoot = trustedRoot.appendingPathComponent(fixtureName, isDirectory: true)
            let legacyURL = caseRoot.appendingPathComponent("legacy.plist")
            let currentURL = caseRoot.appendingPathComponent("current.plist")
            let outsideURL = outsideRoot.appendingPathComponent("\(fixtureName).plist")
            let suiteName = "chronicle-tests-defaults-symlink-retry-\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            try FileManager.default.createDirectory(at: caseRoot, withIntermediateDirectories: true)

            if fixtureName == "live" {
                let outsideData = try PropertyListSerialization.data(
                    fromPropertyList: ["externalOnly": "must not be imported"],
                    format: .binary,
                    options: 0
                )
                try outsideData.write(to: outsideURL)
            }
            try FileManager.default.createSymbolicLink(
                at: legacyURL,
                withDestinationURL: outsideURL
            )

            XCTAssertEqual(
                AppRuntime.migrateUnsandboxedDefaults(
                    legacyPreferencesURL: legacyURL,
                    currentPreferencesURL: currentURL,
                    defaults: defaults,
                    trustedRoots: [trustedRoot]
                ),
                .retryRequired,
                "A \(fixtureName) final-component symlink must remain retryable."
            )
            XCTAssertNil(defaults.object(forKey: "externalOnly"))
            XCTAssertFalse(defaults.bool(forKey: AppRuntime.unsandboxedMigrationKey))

            try FileManager.default.removeItem(at: legacyURL)
            let replacementData = try PropertyListSerialization.data(
                fromPropertyList: ["recovered": fixtureName],
                format: .binary,
                options: 0
            )
            try replacementData.write(to: legacyURL)

            XCTAssertEqual(
                AppRuntime.migrateUnsandboxedDefaults(
                    legacyPreferencesURL: legacyURL,
                    currentPreferencesURL: currentURL,
                    defaults: defaults,
                    trustedRoots: [trustedRoot]
                ),
                .migrated
            )
            XCTAssertEqual(defaults.string(forKey: "recovered"), fixtureName)
            XCTAssertTrue(defaults.bool(forKey: AppRuntime.unsandboxedMigrationKey))
        }
    }

    func testUnsandboxedDefaultsMigrationCompletesWhenLegacyPreferencesAreAbsent() throws {
        let suiteName = "chronicle-tests-defaults-missing-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("chronicle-defaults-missing-\(UUID().uuidString)", isDirectory: true)

        XCTAssertEqual(
            AppRuntime.migrateUnsandboxedDefaults(
                legacyPreferencesURL: root.appendingPathComponent("legacy.plist"),
                currentPreferencesURL: root.appendingPathComponent("current.plist"),
                defaults: defaults,
                trustedRoots: [FileManager.default.temporaryDirectory]
            ),
            .noLegacyPreferences
        )
        XCTAssertTrue(defaults.bool(forKey: AppRuntime.unsandboxedMigrationKey))
    }

    func testArchiveStartupResolutionProbesStableMarkerBeforeArchivePreparation() {
        var events: [String] = []
        let marker = Data("wipe-authority".utf8)

        let disposition = AppRuntime.resolveArchiveStartup(
            isIsolatedRuntime: false,
            loadStableMarker: {
                events.append("marker")
                return marker
            },
            prepareArchive: { observedMarker in
                events.append("archive")
                XCTAssertEqual(observedMarker, marker)
                return .interruptedWipeCompleted
            }
        )

        XCTAssertEqual(events, ["marker", "archive"])
        XCTAssertEqual(disposition, .interruptedWipeCompleted)
        XCTAssertFalse(disposition.permitsLocalStateInitialization)
    }

    func testArchiveStartupResolutionBlocksLocalStateWhenProbeOrResumeFails() {
        enum ProbeFailure: Error { case expected }
        var prepareCount = 0
        XCTAssertEqual(
            AppRuntime.resolveArchiveStartup(
                isIsolatedRuntime: false,
                loadStableMarker: { throw ProbeFailure.expected },
                prepareArchive: { _ in
                    prepareCount += 1
                    return .ready
                }
            ),
            .blocked
        )
        XCTAssertEqual(prepareCount, 0)

        let resumeFailure = AppRuntime.resolveArchiveStartup(
            isIsolatedRuntime: false,
            loadStableMarker: { Data("pending".utf8) },
            prepareArchive: { _ in throw ProbeFailure.expected }
        )
        XCTAssertEqual(resumeFailure, .blocked)
        XCTAssertFalse(resumeFailure.permitsLocalStateInitialization)
    }

    func testDefaultsWriteGateDrainsThenPreventsPostWipeWriteback() throws {
        let suiteName = "chronicle-tests-gated-defaults-\(UUID().uuidString)"
        let backing = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let gate = ChronicleDefaultsWriteGate()
        let accessGate = ChronicleDefaultsBackedRuntimeGate()
        let gated = try XCTUnwrap(
            ChronicleGatedUserDefaults(
                suiteName: suiteName,
                writeGate: gate,
                accessGate: accessGate
            )
        )
        defer { backing.removePersistentDomain(forName: suiteName) }
        backing.removePersistentDomain(forName: suiteName)

        backing.set("persisted", forKey: "probe")
        XCTAssertTrue(backing.synchronize())
        XCTAssertNil(gated.object(forKey: "probe"))
        gated.set("too-early", forKey: "probe")
        XCTAssertEqual(backing.string(forKey: "probe"), "persisted")

        accessGate.activate()
        XCTAssertEqual(gated.string(forKey: "probe"), "persisted")
        gated.set("before", forKey: "probe")

        let mutationStarted = DispatchSemaphore(value: 0)
        let allowMutationToFinish = DispatchSemaphore(value: 0)
        let mutationFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            gate.performMutation {
                mutationStarted.signal()
                allowMutationToFinish.wait()
            }
            mutationFinished.signal()
        }
        XCTAssertEqual(mutationStarted.wait(timeout: .now() + 1), .success)

        let freezeFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            if gate.freezeAndDrain() {
                _ = backing.synchronize()
            }
            freezeFinished.signal()
        }
        XCTAssertEqual(freezeFinished.wait(timeout: .now() + 0.05), .timedOut)
        allowMutationToFinish.signal()
        XCTAssertEqual(mutationFinished.wait(timeout: .now() + 1), .success)
        XCTAssertEqual(freezeFinished.wait(timeout: .now() + 1), .success)

        backing.removePersistentDomain(forName: suiteName)
        XCTAssertTrue(backing.synchronize())
        gated.set("after", forKey: "probe")
        XCTAssertTrue(gated.synchronize())
        XCTAssertNil(backing.persistentDomain(forName: suiteName)?["probe"])
    }
}

final class AppRuntimeSingleInstanceSelectionTests: XCTestCase {
    func testOnlyCurrentApplicationRemainsCanonical() throws {
        let current = AppRuntime.RunningApplicationCandidate(
            processIdentifier: 4_201,
            launchDate: Date(timeIntervalSince1970: 100)
        )

        XCTAssertEqual(
            try XCTUnwrap(AppRuntime.canonicalRunningApplication(from: [current])),
            current
        )
    }

    func testClearlyEarlierApplicationWins() throws {
        let earlier = AppRuntime.RunningApplicationCandidate(
            processIdentifier: 4_202,
            launchDate: Date(timeIntervalSince1970: 100)
        )
        let later = AppRuntime.RunningApplicationCandidate(
            processIdentifier: 4_201,
            launchDate: Date(timeIntervalSince1970: 101)
        )

        XCTAssertEqual(
            try XCTUnwrap(AppRuntime.canonicalRunningApplication(from: [later, earlier])),
            earlier
        )
    }

    func testEqualLaunchDatesUseLowestPIDRegardlessOfSnapshotOrder() throws {
        let launchDate = Date(timeIntervalSince1970: 100)
        let lowerPID = AppRuntime.RunningApplicationCandidate(
            processIdentifier: 4_201,
            launchDate: launchDate
        )
        let higherPID = AppRuntime.RunningApplicationCandidate(
            processIdentifier: 4_202,
            launchDate: launchDate
        )

        XCTAssertEqual(
            try XCTUnwrap(AppRuntime.canonicalRunningApplication(from: [higherPID, lowerPID])),
            lowerPID
        )
        XCTAssertEqual(
            try XCTUnwrap(AppRuntime.canonicalRunningApplication(from: [lowerPID, higherPID])),
            lowerPID
        )
    }

    func testMissingLaunchDateIsConservativelyPreferredAndPIDBreaksUnknownTies() throws {
        let known = AppRuntime.RunningApplicationCandidate(
            processIdentifier: 4_200,
            launchDate: Date(timeIntervalSince1970: 50)
        )
        let lowerUnknownPID = AppRuntime.RunningApplicationCandidate(
            processIdentifier: 4_201,
            launchDate: nil
        )
        let higherUnknownPID = AppRuntime.RunningApplicationCandidate(
            processIdentifier: 4_202,
            launchDate: nil
        )

        XCTAssertEqual(
            try XCTUnwrap(AppRuntime.canonicalRunningApplication(
                from: [known, higherUnknownPID, lowerUnknownPID]
            )),
            lowerUnknownPID
        )
    }
}

private final class ControlledRawEventInserter {
    enum StubError: Error {
        case markerPersistenceFailed
    }

    private let lock = NSLock()
    private let onInsert: (RawEvent, Int) -> Void
    private var pending: [(RawEvent, (Result<Int64, Error>) -> Void)] = []
    private var observed: [RawEvent] = []
    private var persisted: [RawEvent] = []

    init(onInsert: @escaping (RawEvent, Int) -> Void) {
        self.onInsert = onInsert
    }

    func insert(
        _ event: RawEvent,
        completion: @escaping (Result<Int64, Error>) -> Void
    ) {
        lock.lock()
        observed.append(event)
        pending.append((event, completion))
        let observedCount = observed.count
        lock.unlock()
        onInsert(event, observedCount)
    }

    var observedEvents: [RawEvent] {
        lock.lock()
        defer { lock.unlock() }
        return observed
    }

    var persistedEvents: [RawEvent] {
        lock.lock()
        defer { lock.unlock() }
        return persisted
    }

    @discardableResult
    func completeNext(with result: Result<Int64, Error>) -> Bool {
        lock.lock()
        guard !pending.isEmpty else {
            lock.unlock()
            return false
        }
        let pendingInsert = pending.removeFirst()
        if case .success = result {
            persisted.append(pendingInsert.0)
        }
        lock.unlock()
        pendingInsert.1(result)
        return true
    }
}

private final class TestPauseBoundaryCheckpointStore: PauseBoundaryCheckpointStoring {
    enum StubError: Error {
        case saveFailed
        case clearFailed
    }

    private let lock = NSLock()
    private var timestamp: Int64?
    var failNextSave = false
    var failNextClear = false

    init(timestamp: Int64? = nil) {
        self.timestamp = timestamp
    }

    func loadBoundaryTimestamp() -> Result<Int64?, Error> {
        lock.lock()
        defer { lock.unlock() }
        return .success(timestamp)
    }

    func saveBoundaryTimestamp(_ timestamp: Int64) -> Result<Void, Error> {
        lock.lock()
        defer { lock.unlock() }
        if failNextSave {
            failNextSave = false
            return .failure(StubError.saveFailed)
        }
        self.timestamp = timestamp
        return .success(())
    }

    func clearBoundaryTimestamp() -> Result<Void, Error> {
        lock.lock()
        defer { lock.unlock() }
        if failNextClear {
            failNextClear = false
            return .failure(StubError.clearFailed)
        }
        timestamp = nil
        return .success(())
    }

    var savedTimestamp: Int64? {
        lock.lock()
        defer { lock.unlock() }
        return timestamp
    }
}

private final class ControlledActivityEndUpdater {
    private let lock = NSLock()
    private let onUpdate: (Int64, Int64) -> Void
    private var pending: [(Int64, Int64, (Result<Void, Error>) -> Void)] = []

    init(onUpdate: @escaping (Int64, Int64) -> Void) {
        self.onUpdate = onUpdate
    }

    func update(
        id: Int64,
        endTime: Int64,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        lock.lock()
        pending.append((id, endTime, completion))
        lock.unlock()
        onUpdate(id, endTime)
    }

    @discardableResult
    func completeNext(using database: DatabaseService) -> Bool {
        lock.lock()
        guard !pending.isEmpty else {
            lock.unlock()
            return false
        }
        let update = pending.removeFirst()
        lock.unlock()
        database.updateActivityEndTime(
            id: update.0,
            endTime: update.1,
            completion: update.2
        )
        return true
    }
}

@MainActor
final class ChronicleTests: XCTestCase {
    private var previousDebugLoggingEnabled: Bool?
    private var previousTelemetryEnabled: Bool?
    private var previousTrackingPaused: Bool?
    private var previousLastDbErrorMessage: String?

    override func setUp() {
        super.setUp()
        previousDebugLoggingEnabled = AppState.shared.debugLoggingEnabled
        previousTelemetryEnabled = AppState.shared.telemetryEnabled
        previousTrackingPaused = AppState.shared.trackingPaused
        previousLastDbErrorMessage = AppState.shared.lastDbErrorMessage
        AppState.shared.debugLoggingEnabled = false
    }

    override func tearDown() {
        if let previousDebugLoggingEnabled {
            AppState.shared.debugLoggingEnabled = previousDebugLoggingEnabled
        }
        if let previousTelemetryEnabled {
            AppState.shared.telemetryEnabled = previousTelemetryEnabled
        }
        if let previousTrackingPaused {
            AppState.shared.trackingPaused = previousTrackingPaused
        }
        AppState.shared.lastDbErrorMessage = previousLastDbErrorMessage
        super.tearDown()
    }

    private struct RawEventFixture: Decodable {
        let ts: Int64
        let type: String
        let bundle_id: String?
        let app_name: String?
        let window_title: String?
        let payload: RawEventFixturePayload?
    }

    private struct RawEventFixturePayload: Decodable {
        let idleSeconds: Double?
    }

    private func loadFixture(_ name: String) throws -> [RawEvent] {
        let bundle = Bundle(for: Self.self)
        guard let url = bundle.url(forResource: name, withExtension: "json") else {
            XCTFail("Missing fixture: \(name)")
            return []
        }
        let data = try Data(contentsOf: url)
        let fixtures = try JSONDecoder().decode([RawEventFixture].self, from: data)
        return fixtures.map { fixture in
            let payload: String?
            if let payloadObj = fixture.payload {
                payload = RawEventPayload(idleSeconds: payloadObj.idleSeconds).toJSONString()
            } else {
                payload = nil
            }
            return RawEvent(
                id: nil,
                timestamp: fixture.ts,
                type: RawEventType(rawValue: fixture.type) ?? .appActivated,
                bundleId: fixture.bundle_id,
                appName: fixture.app_name,
                windowTitle: fixture.window_title,
                payload: payload
            )
        }
    }

    private func makeTempDatabaseURL(_ name: String) -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return dir.appendingPathComponent("chronicle-tests-\(name)-\(UUID().uuidString).sqlite")
    }

    private func makeTestDatabase(_ name: String) -> DatabaseService {
        DatabaseService.makeTestInstance(databaseURL: makeTempDatabaseURL(name))
    }

    private var telemetryCounterKeys: [String] {
        TelemetryService.counterKeysForTesting
    }

    private func clearTelemetryCounters() {
        let defaults = AppRuntime.configuredDefaults()
        for key in telemetryCounterKeys {
            defaults.removeObject(forKey: "telemetry.counter.\(key)")
        }
    }

    func testIdleRuntimeStatePublishesOnlyMeaningfulChanges() {
        let state = IdleRuntimeState()
        var statusPublicationCount = 0
        var samplePublicationCount = 0
        let statusCancellable = state.objectWillChange.sink {
            statusPublicationCount += 1
        }
        let sampleCancellable = state.samples.objectWillChange.sink {
            samplePublicationCount += 1
        }

        state.updateSample(idleSeconds: 0)
        state.updateSuppression(
            mediaPlaying: false,
            frontmostAllowed: false,
            resumeGrace: false
        )
        XCTAssertEqual(statusPublicationCount, 0)
        XCTAssertEqual(samplePublicationCount, 0)

        state.updateSample(idleSeconds: 3)
        state.updateSample(idleSeconds: 3)
        XCTAssertEqual(statusPublicationCount, 0)
        XCTAssertEqual(samplePublicationCount, 1)
        XCTAssertEqual(state.idleSeconds, 3)

        state.updateSuppression(
            mediaPlaying: true,
            frontmostAllowed: false,
            resumeGrace: false
        )
        state.updateSuppression(
            mediaPlaying: true,
            frontmostAllowed: false,
            resumeGrace: false
        )
        XCTAssertEqual(statusPublicationCount, 1)
        XCTAssertEqual(samplePublicationCount, 1)
        XCTAssertTrue(state.suppressionMediaPlaying)

        withExtendedLifetime((statusCancellable, sampleCancellable)) {}
    }

    func testIdleSuppressionReasonsExposeEveryActiveCauseInStableOrder() {
        let status = IdleRuntimeStatus(
            isIdle: false,
            suppressionMediaPlaying: true,
            suppressionFrontmostAllowed: true,
            suppressionResumeGrace: true
        )

        XCTAssertEqual(
            status.activeSuppressionReasons,
            [.mediaPlaying, .frontmostAllowed, .resumeGrace]
        )
        XCTAssertTrue(IdleRuntimeStatus().activeSuppressionReasons.isEmpty)
    }

    func testDateRangeModeNavigationShiftsByVisibleRange() throws {
        var calendar = Calendar.current
        calendar.timeZone = .current
        let baseDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 5, day: 14, hour: 12)))

        let nextDay = DateRangeMode.day.date(byShifting: baseDate, value: 1, calendar: calendar)
        let nextWeek = DateRangeMode.week.date(byShifting: baseDate, value: 1, calendar: calendar)
        let nextMonth = DateRangeMode.month.date(byShifting: baseDate, value: 1, calendar: calendar)
        let nextYear = DateRangeMode.year.date(byShifting: baseDate, value: 1, calendar: calendar)

        XCTAssertEqual(calendar.dateComponents([.day], from: baseDate, to: nextDay).day, 1)
        XCTAssertEqual(calendar.dateComponents([.day], from: baseDate, to: nextWeek).day, 7)
        XCTAssertEqual(calendar.component(.month, from: nextMonth), 6)
        XCTAssertEqual(calendar.component(.year, from: nextYear), 2027)
    }

    func testAppLanguageLocaleSwitchPreservesRegionalFormattingPreferences() throws {
        let regionalPreferences = Locale(
            identifier: "zh-Hant-GB-u-ca-iso8601-hc-h12-nu-arab"
        )
        let english = AppLanguageLocale.resolve(
            languageIdentifier: "en",
            preserving: regionalPreferences
        )
        let simplifiedChinese = AppLanguageLocale.resolve(
            languageIdentifier: "zh-Hans",
            preserving: regionalPreferences
        )

        XCTAssertEqual(english.language.languageCode?.identifier, "en")
        XCTAssertNil(
            Locale.Components(locale: english).languageComponents.script
        )
        XCTAssertEqual(simplifiedChinese.language.languageCode?.identifier, "zh")
        XCTAssertEqual(simplifiedChinese.language.script?.identifier, "Hans")

        for locale in [english, simplifiedChinese] {
            XCTAssertEqual(locale.region, regionalPreferences.region)
            XCTAssertEqual(locale.hourCycle, regionalPreferences.hourCycle)
            XCTAssertEqual(locale.calendar.identifier, regionalPreferences.calendar.identifier)
            XCTAssertEqual(locale.numberingSystem, regionalPreferences.numberingSystem)
            XCTAssertEqual(locale.firstDayOfWeek, regionalPreferences.firstDayOfWeek)
            XCTAssertEqual(locale.measurementSystem, regionalPreferences.measurementSystem)
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026,
            month: 7,
            day: 28,
            hour: 13,
            minute: 5
        )))

        func formattedDate(locale: Locale) -> String {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.timeZone = calendar.timeZone
            formatter.dateStyle = .full
            formatter.timeStyle = .short
            return formatter.string(from: date)
        }

        let englishText = formattedDate(locale: english)
        let simplifiedChineseText = formattedDate(locale: simplifiedChinese)
        XCTAssertFalse(englishText.contains("年"))
        XCTAssertTrue(simplifiedChineseText.contains("星期"))

        func formattedTime(
            languageIdentifier: String,
            preserving baseLocale: Locale
        ) -> String {
            let formatter = DateFormatter()
            formatter.locale = AppLanguageLocale.resolve(
                languageIdentifier: languageIdentifier,
                preserving: baseLocale
            )
            formatter.timeZone = calendar.timeZone
            formatter.setLocalizedDateFormatFromTemplate("j:mm")
            return formatter.string(from: date)
        }

        for languageIdentifier in ["en", "zh-Hans"] {
            let twelveHourText = formattedTime(
                languageIdentifier: languageIdentifier,
                preserving: Locale(identifier: "en_GB@hours=h12")
            )
            XCTAssertTrue(twelveHourText.contains("1:05"), twelveHourText)
            XCTAssertFalse(twelveHourText.contains("13:05"), twelveHourText)

            let twentyFourHourText = formattedTime(
                languageIdentifier: languageIdentifier,
                preserving: Locale(identifier: "en_GB@hours=h24")
            )
            XCTAssertTrue(twentyFourHourText.contains("13:05"), twentyFourHourText)
        }
    }

    func testWeekAndActivityDatesUseReadableMonthsInBothLanguages() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 16, hour: 13, minute: 5
        )))
        for region in ["en_US", "en_GB"] {
            for language in ["en", "zh-Hans"] {
                let locale = AppLanguageLocale.resolve(
                    languageIdentifier: language, preserving: Locale(identifier: region)
                )
                let week = DateRangeMode.week.displaySubtitle(for: date, calendar: calendar, locale: locale)
                let month = language == "en" ? "Dec" : "12月"
                XCTAssertTrue(week.contains(month), week)
                let reportWeek = ReportKind.weekly.periodLabel(for: date, timeZone: calendar.timeZone, locale: locale)
                XCTAssertTrue(reportWeek.contains(month), reportWeek)
                let weekNumbers = reportWeek.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
                XCTAssertTrue(weekNumbers.contains(14) && weekNumbers.contains(20), reportWeek)
                let reportDay = ReportKind.daily.periodLabel(for: date, timeZone: calendar.timeZone, locale: locale)
                XCTAssertTrue(reportDay.contains(month) && reportDay.contains("16"), reportDay)

                // Sunday still belongs to the ISO week that started in December.
                let sunday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 3)))
                let crossing = ReportKind.weekly.periodLabel(for: sunday, timeZone: calendar.timeZone, locale: locale)
                XCTAssertTrue(crossing.contains("2026") && crossing.contains("2027"), crossing)
                let boundaryNumbers = crossing.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
                XCTAssertTrue(crossing.contains(month), crossing)
                XCTAssertTrue(boundaryNumbers.contains(28) && boundaryNumbers.contains(3), crossing)

                let formatter = AppLanguageLocale.activityIntervalFormatter(locale: locale)
                formatter.timeZone = calendar.timeZone
                let range = formatter.string(from: date, to: date.addingTimeInterval(3600))
                XCTAssertTrue(range.contains(month), range)
                XCTAssertTrue(range.contains(region == "en_GB" ? "13:05" : "1:05"), range)
                XCTAssertEqual(formatter.locale.region, locale.region)
                XCTAssertEqual(formatter.locale.hourCycle, locale.hourCycle)
            }
        }
    }

    func testDateAndCSVRangeBoundariesRespectExplicitTimeZoneDSTAndISOWeeks() throws {
        let losAngeles = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.locale = Locale(identifier: "en_US")
        localCalendar.timeZone = losAngeles

        let springForward = try XCTUnwrap(localCalendar.date(from: DateComponents(
            year: 2025,
            month: 3,
            day: 9,
            hour: 12
        )))
        let springBounds = DateRangeMode.day.bounds(for: springForward, calendar: localCalendar)
        XCTAssertEqual(springBounds.end - springBounds.start, 23 * 60 * 60)

        let fallBack = try XCTUnwrap(localCalendar.date(from: DateComponents(
            year: 2025,
            month: 11,
            day: 2,
            hour: 12
        )))
        let fallBounds = CSVExportRange.day(fallBack).bounds(calendar: localCalendar)
        XCTAssertEqual(fallBounds.end - fallBounds.start, 25 * 60 * 60)

        let weekDate = try XCTUnwrap(localCalendar.date(from: DateComponents(
            year: 2025,
            month: 1,
            day: 8,
            hour: 12
        )))
        let weekBounds = CSVExportRange.week(weekDate).bounds(calendar: localCalendar)
        let weekStart = Date(timeIntervalSince1970: TimeInterval(weekBounds.start))
        let weekEnd = Date(timeIntervalSince1970: TimeInterval(weekBounds.end))
        XCTAssertEqual(localCalendar.component(.weekday, from: weekStart), 2)
        XCTAssertEqual(localCalendar.component(.hour, from: weekStart), 0)
        XCTAssertEqual(localCalendar.dateComponents([.day], from: weekStart, to: weekEnd).day, 7)
        XCTAssertEqual(
            CSVExportRange.week(weekDate).fileName(timeZone: losAngeles),
            "2025-W02.csv"
        )

        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2025-01-01T00:30:00Z"))
        let shanghai = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        XCTAssertEqual(ReportService.dayKey(for: instant, timeZone: losAngeles), "2024-12-31")
        XCTAssertEqual(ReportService.dayKey(for: instant, timeZone: shanghai), "2025-01-01")
    }

    private func insertRawEvents(_ events: [RawEvent], into db: DatabaseService) {
        let expectation = XCTestExpectation(description: "insert raw events")
        let group = DispatchGroup()
        var error: Error?
        for event in events {
            group.enter()
            db.insertRawEvent(event) { result in
                if case .failure(let err) = result {
                    error = err
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
        if let error {
            XCTFail("Insert raw events failed: \(error)")
        }
    }

    private func rebuild(
        db: DatabaseService,
        rangeStart: Int64,
        rangeEnd: Int64
    ) -> SessionNormalizer.ReplaySummary {
        let expectation = XCTestExpectation(description: "rebuild")
        var summary = SessionNormalizer.ReplaySummary(insertedCount: 0, mergedCount: 0, droppedCount: 0)
        var error: Error?
        db.rebuildSessionsFromRawEvents(rangeStart: rangeStart, rangeEnd: rangeEnd) { result in
            switch result {
            case .success(let value):
                summary = value
            case .failure(let err):
                error = err
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
        if let error {
            XCTFail("Rebuild failed: \(error)")
        }
        return summary
    }

    private func fetchActivities(
        db: DatabaseService,
        rangeStart: Int64,
        rangeEnd: Int64
    ) -> [ActivityRow] {
        let expectation = XCTestExpectation(description: "fetch activities")
        var rows: [ActivityRow] = []
        var error: Error?
        db.fetchActivitiesOverlappingRange(start: rangeStart, end: rangeEnd) { result in
            switch result {
            case .success(let value):
                rows = value
            case .failure(let err):
                error = err
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
        if let error {
            XCTFail("Fetch activities failed: \(error)")
        }
        return rows
    }

    private func fetchOpenMarkerSpans(db: DatabaseService) -> [MarkerSpanRow] {
        let expectation = XCTestExpectation(description: "fetch open marker spans")
        var rows: [MarkerSpanRow] = []
        var error: Error?
        db.fetchOpenMarkerSpans { result in
            switch result {
            case .success(let value):
                rows = value
            case .failure(let err):
                error = err
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
        if let error {
            XCTFail("Fetch open marker spans failed: \(error)")
        }
        return rows
    }

    private func fetchMarkerSpans(
        db: DatabaseService,
        rangeStart: Int64,
        rangeEnd: Int64
    ) -> [MarkerSpanRow] {
        let expectation = XCTestExpectation(description: "fetch marker spans")
        var rows: [MarkerSpanRow] = []
        var error: Error?
        db.fetchMarkerSpansOverlappingRange(start: rangeStart, end: rangeEnd) { result in
            switch result {
            case .success(let value):
                rows = value
            case .failure(let err):
                error = err
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
        if let error {
            XCTFail("Fetch marker spans failed: \(error)")
        }
        return rows
    }

    private func fetchMarkers(
        db: DatabaseService,
        rangeStart: Int64,
        rangeEnd: Int64
    ) -> [MarkerRow] {
        let expectation = XCTestExpectation(description: "fetch markers")
        var rows: [MarkerRow] = []
        var error: Error?
        db.fetchMarkersOverlappingRange(start: rangeStart, end: rangeEnd) { result in
            switch result {
            case .success(let value):
                rows = value
            case .failure(let err):
                error = err
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
        if let error {
            XCTFail("Fetch markers failed: \(error)")
        }
        return rows
    }

    private func fetchTags(db: DatabaseService) -> [TagRow] {
        let expectation = XCTestExpectation(description: "fetch tags")
        var rows: [TagRow] = []
        var error: Error?
        db.fetchTags { result in
            switch result {
            case .success(let value):
                rows = value
            case .failure(let err):
                error = err
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
        if let error {
            XCTFail("Fetch tags failed: \(error)")
        }
        return rows
    }

    private enum AsyncTestError: Error {
        case missingResult
    }

    private func awaitResult<Value>(
        _ description: String,
        operation: (@escaping (Result<Value, Error>) -> Void) -> Void
    ) -> Result<Value, Error> {
        let expectation = XCTestExpectation(description: description)
        var received: Result<Value, Error>?
        operation { result in
            received = result
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
        return received ?? .failure(AsyncTestError.missingResult)
    }

    private func insertTestActivity(
        db: DatabaseService,
        start: Int64,
        end: Int64,
        appName: String,
        bundleId: String? = nil,
        windowTitle: String? = nil,
        tagId: Int64? = nil
    ) throws -> Int64 {
        try awaitResult("insert test activity") { completion in
            db.insertActivity(
                start: start,
                end: end,
                appName: appName,
                windowTitle: windowTitle,
                isIdle: false,
                tagId: tagId,
                bundleId: bundleId,
                completion: completion
            )
        }.get()
    }

    private func makeReviewRevisionFixture(
        db: DatabaseService,
        rangeStart: Int64,
        tagId: Int64? = nil
    ) throws -> ReviewSnapshotDetail {
        var drafts: [InferredWorkBlockDraft] = []
        for index in 0..<3 {
            let start = rangeStart + Int64(index * 60)
            let end = start + 60
            let activityID = try insertTestActivity(
                db: db,
                start: start,
                end: end,
                appName: "Revision source \(index + 1)"
            )
            drafts.append(InferredWorkBlockDraft(
                startTime: start,
                endTime: end,
                algorithmVersion: "revision-source-v1",
                inferredTitle: "Source \(index + 1)",
                inferredTagId: tagId,
                evidence: [
                    WorkBlockEvidenceInput(
                        activityId: activityID,
                        contributionStart: start,
                        contributionEnd: end,
                        ordinal: 0
                    )
                ]
            ))
        }

        _ = try awaitResult("insert review revision fixture") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: rangeStart,
                rangeEnd: rangeStart + 180,
                drafts: drafts,
                completion: completion
            )
        }.get()
        return try awaitResult("complete review revision fixture") { completion in
            db.completeReview(
                rangeStart: rangeStart,
                rangeEnd: rangeStart + 180,
                overallNote: "Original note",
                completedAt: Date(timeIntervalSince1970: 1_000),
                completion: completion
            )
        }.get()
    }

    private func deleteMarker(
        db: DatabaseService,
        id: Int64
    ) {
        let expectation = XCTestExpectation(description: "delete marker")
        var error: Error?
        db.deleteMarker(id: id) { result in
            if case .failure(let err) = result {
                error = err
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
        if let error {
            XCTFail("Delete marker failed: \(error)")
        }
    }

    private func setUserTagOverrideBatch(
        db: DatabaseService,
        activityIds: [Int64],
        tagId: Int64?
    ) -> Int {
        let expectation = XCTestExpectation(description: "batch set user tag override")
        var updated = 0
        var error: Error?
        db.setUserTagOverride(activityIds: activityIds, tagId: tagId) { result in
            switch result {
            case .success(let count):
                updated = count
            case .failure(let err):
                error = err
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
        if let error {
            XCTFail("Batch set user tag override failed: \(error)")
        }
        return updated
    }

    private func fetchTimelineItems(
        db: DatabaseService,
        rangeStart: Int64,
        rangeEnd: Int64
    ) -> [TimelineItem] {
        let expectation = XCTestExpectation(description: "fetch timeline items")
        var items: [TimelineItem] = []
        var error: Error?
        let service = AggregationService.makeTestInstance(database: db)
        service.fetchTimelineItems(
            rangeStart: rangeStart,
            rangeEnd: rangeEnd,
            filters: .default
        ) { result in
            switch result {
            case .success(let value):
                items = value
            case .failure(let err):
                error = err
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
        if let error {
            XCTFail("Fetch timeline items failed: \(error)")
        }
        return items
    }

    private func computeWeeklyBuckets(
        aggregator: AggregationService,
        weekStart: Date,
        mode: AggregationGanttMode,
        includeIdle: Bool = false
    ) -> [WeeklyBucketRow] {
        let expectation = XCTestExpectation(description: "compute weekly buckets")
        var rows: [WeeklyBucketRow] = []
        var error: Error?
        aggregator.computeDailyBucketsForWeek(
            weekStart: weekStart,
            mode: mode,
            limit: 10,
            includeIdle: includeIdle
        ) { result in
            switch result {
            case .success(let payload):
                rows = payload.0
            case .failure(let err):
                error = err
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
        if let error {
            XCTFail("Compute weekly buckets failed: \(error)")
        }
        return rows
    }

    func testReplayBasicSwitching() throws {
        let db = makeTestDatabase("basic")
        let events = try loadFixture("basic_switching")
        insertRawEvents(events, into: db)
        _ = rebuild(db: db, rangeStart: 1000, rangeEnd: 1200)
        let rows = fetchActivities(db: db, rangeStart: 1000, rangeEnd: 1200)
        XCTAssertEqual(rows.count, 3)
        XCTAssertTrue(rows.allSatisfy { $0.endTime >= $0.startTime })
    }

    func testLiveTrackerWaitsForBothWakeAndUnlockBeforeObservingAgain() {
        let db = makeTestDatabase("sleep-and-lock")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            rawEventInserter: { db.insertRawEvent($0, completion: $1) },
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore(),
            startsRuntimeProducers: false
        )
        func observe(_ time: Int64) -> Bool {
            tracker.ingestForegroundObservationsForTesting([
                ForegroundApplicationObservation(timestamp: time, bundleIdentifier: "com.apple.Safari",
                                                 appName: "Safari", windowTitle: "ST447")
            ], immediate: true)
        }
        AppState.shared.trackingPaused = false
        XCTAssertTrue(observe(1_000))
        tracker.setDesktopInterruption(.screenLocked, active: true, at: Date(timeIntervalSince1970: 1_060))
        tracker.setDesktopInterruption(.systemSleep, active: true, at: Date(timeIntervalSince1970: 1_070))
        XCTAssertFalse(observe(2_000))
        tracker.setDesktopInterruption(.systemSleep, active: false, at: Date(timeIntervalSince1970: 4_000))
        XCTAssertFalse(observe(4_010))
        tracker.setDesktopInterruption(.screenLocked, active: false, at: Date(timeIntervalSince1970: 4_120))
        XCTAssertTrue(observe(4_120))
        tracker.stop(at: Date(timeIntervalSince1970: 4_180))
        let rows = fetchActivities(db: db, rangeStart: 1_000, rangeEnd: 4_200).sorted { $0.startTime < $1.startTime }
        XCTAssertEqual(rows.map(\.startTime), [1_000, 4_120])
        XCTAssertEqual(rows.map(\.endTime), [1_060, 4_180])

        // Rebuilding a longer range must retain both the screen-off gap and
        // the time after a clean quit, even with no subsequent activation.
        _ = rebuild(db: db, rangeStart: 1_000, rangeEnd: 8_000)
        let replay = fetchActivities(db: db, rangeStart: 1_000, rangeEnd: 8_000)
            .sorted { $0.startTime < $1.startTime }
        XCTAssertEqual(replay.map(\.startTime), rows.map(\.startTime))
        XCTAssertEqual(replay.map(\.endTime), rows.map(\.endTime))
    }

    func testScreenOffEndsObservationWithoutChangingTheUserPausePreference() throws {
        let db = makeTestDatabase("screen-off-replay")
        let endObservation = try XCTUnwrap(RawEventType(rawValue: "observation_ended"))
        func activation(_ time: Int64) -> RawEvent {
            RawEvent(id: nil, timestamp: time, type: .appActivated, bundleId: "com.apple.Safari",
                     appName: "Safari", windowTitle: "ST447", payload: nil)
        }
        insertRawEvents([
            activation(100),
            RawEvent(id: nil, timestamp: 160, type: endObservation, bundleId: nil,
                     appName: nil, windowTitle: nil, payload: nil),
            activation(10_000)
        ], into: db)
        _ = rebuild(db: db, rangeStart: 100, rangeEnd: 10_060)
        let rows = fetchActivities(db: db, rangeStart: 100, rangeEnd: 10_060)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.map { $0.endTime - $0.startTime }.sorted(), [60, 60])
        let control = try awaitResult("latest pause state") { db.fetchLatestCaptureControlEvent(completion: $0) }.get()
        XCTAssertNil(control)
    }

    func testReplayTrackingPauseBoundarySplitsSameAppSession() {
        let db = makeTestDatabase("replay-tracking-pause-boundary")
        insertRawEvents([
            RawEvent(
                id: nil,
                timestamp: 32_400,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            RawEvent(
                id: nil,
                timestamp: 34_200,
                type: .trackingPaused,
                bundleId: nil,
                appName: nil,
                windowTitle: nil,
                payload: nil
            ),
            RawEvent(
                id: nil,
                timestamp: 36_000,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            )
        ], into: db)

        let summary = rebuild(db: db, rangeStart: 32_400, rangeEnd: 36_600)
        let rows = fetchActivities(db: db, rangeStart: 32_400, rangeEnd: 36_600)
            .sorted { $0.startTime < $1.startTime }

        XCTAssertEqual(summary.insertedCount, 2)
        XCTAssertEqual(rows.map(\.appName), ["Safari", "Safari"])
        XCTAssertEqual(rows.map(\.startTime), [32_400, 36_000])
        XCTAssertEqual(rows.map(\.endTime), [34_200, 36_600])
    }

    func testPauseBoundaryCheckpointStoreRejectsBooleanAndNonPositiveValues() throws {
        let suiteName = "chronicle-tests-pause-checkpoint-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = UserDefaultsPauseBoundaryCheckpointStore(defaults: defaults)

        defaults.set(true, forKey: UserDefaultsPauseBoundaryCheckpointStore.storageKey)
        guard case .failure = store.loadBoundaryTimestamp() else {
            XCTFail("A boolean must not be interpreted as epoch second 1.")
            return
        }

        defaults.set(0, forKey: UserDefaultsPauseBoundaryCheckpointStore.storageKey)
        guard case .failure = store.loadBoundaryTimestamp() else {
            XCTFail("Epoch zero must fail closed.")
            return
        }
        guard case .failure = store.saveBoundaryTimestamp(-1) else {
            XCTFail("A negative checkpoint must not be persisted.")
            return
        }

        XCTAssertNoThrow(try store.saveBoundaryTimestamp(9_060).get())
        XCTAssertEqual(try store.loadBoundaryTimestamp().get(), 9_060)
    }

    func testReplayEqualTimestampMixedIDsPreservesWholeGroupInputOrder() {
        let events = [
            RawEvent(
                id: 1,
                timestamp: 100,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            RawEvent(
                id: 30,
                timestamp: 200,
                type: .trackingPaused,
                bundleId: nil,
                appName: nil,
                windowTitle: nil,
                payload: nil
            ),
            RawEvent(
                id: nil,
                timestamp: 200,
                type: .markerAdded,
                bundleId: nil,
                appName: nil,
                windowTitle: nil,
                payload: nil
            ),
            RawEvent(
                id: 10,
                timestamp: 200,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            )
        ]

        let ordered = SessionNormalizer.orderedReplayEvents(events)

        XCTAssertEqual(ordered.map(\.id), [1, 30, nil, 10])
        XCTAssertEqual(
            ordered.map(\.type),
            [.appActivated, .trackingPaused, .markerAdded, .appActivated]
        )
    }

    func testLiveActivationPreservesWindowTitleAndMatchesRule() {
        let db = makeTestDatabase("live-window-title")
        let tagExpectation = expectation(description: "insert title tag")
        var tagId: Int64 = 0
        db.insertTag(name: "Project", color: "#4A90E2") { result in
            if case .success(let id) = result {
                tagId = id
            }
            tagExpectation.fulfill()
        }
        wait(for: [tagExpectation], timeout: 5)

        let ruleExpectation = expectation(description: "insert title rule")
        db.insertRule(
            name: "Project title",
            enabled: true,
            matchAppName: nil,
            matchWindowTitle: "Project Phoenix",
            matchMode: .equals,
            tagId: tagId,
            priority: 10
        ) { _ in
            ruleExpectation.fulfill()
        }
        wait(for: [ruleExpectation], timeout: 5)

        let recorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 0)
        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 7_000,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: "Project Phoenix",
                payload: nil
            ),
            immediate: true
        )
        wait(for: [recorded], timeout: 5)

        let row = fetchActivities(db: db, rangeStart: 6_999, rangeEnd: 7_001).first
        XCTAssertEqual(row?.windowTitle, "Project Phoenix")
        XCTAssertEqual(row?.effectiveTagId, tagId)
    }

    func testStoppingTrackerClosesCurrentSession() {
        let db = makeTestDatabase("tracker-stop")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 0)
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore()
        )
        let recorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )

        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 8_000,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        )
        wait(for: [recorded], timeout: 5)

        tracker.stop(at: Date(timeIntervalSince1970: 8_060))

        let row = fetchActivities(db: db, rangeStart: 7_999, rangeEnd: 8_061).first
        XCTAssertEqual(row?.startTime, 8_000)
        XCTAssertEqual(row?.endTime, 8_060)
    }

    func testPauseSerializesAcceptedRawEventBeforeFlushAndRejectsNewEvents() {
        let db = makeTestDatabase("pause-raw-event-barrier")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 0)
        let activationInsertStarted = expectation(description: "accepted activation insert started")
        let firstPauseMarkerInsertStarted = expectation(description: "first pause marker insert started")
        let retryPauseMarkerInsertStarted = expectation(description: "retry pause marker insert started")
        let resumeInsertStarted = expectation(description: "resume activation insert started")
        let controlledInserter = ControlledRawEventInserter { event, observedCount in
            switch (observedCount, event.type) {
            case (1, .appActivated):
                activationInsertStarted.fulfill()
            case (2, .trackingPaused):
                firstPauseMarkerInsertStarted.fulfill()
            case (3, .trackingPaused):
                retryPauseMarkerInsertStarted.fulfill()
            case (4, .appActivated):
                resumeInsertStarted.fulfill()
            default:
                XCTFail(
                    "Unexpected raw event #\(observedCount): \(event.type.rawValue) @ \(event.timestamp)"
                )
            }
        }
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            rawEventInserter: controlledInserter.insert(_:completion:),
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore()
        )
        let acceptedEvent = RawEvent(
            id: nil,
            timestamp: 9_000,
            type: .appActivated,
            bundleId: "com.apple.Safari",
            appName: "Safari",
            windowTitle: nil,
            payload: nil
        )
        let rejectedDuringPause = RawEvent(
            id: nil,
            timestamp: 9_070,
            type: .appActivated,
            bundleId: "com.apple.Safari",
            appName: "Safari",
            windowTitle: nil,
            payload: nil
        )

        XCTAssertTrue(tracker.enqueueRawEventForTesting(acceptedEvent, immediate: true))
        wait(for: [activationInsertStarted], timeout: 5)

        let firstPauseCompleted = expectation(description: "failed-marker pause flush completed")
        tracker.pauseTrackingForTesting(at: Date(timeIntervalSince1970: 9_060)) { result in
            guard case .failure(.boundaryPersistenceFailed(_)) = result else {
                XCTFail("Expected durable-boundary failure, got \(result)")
                firstPauseCompleted.fulfill()
                return
            }
            firstPauseCompleted.fulfill()
        }
        XCTAssertFalse(tracker.enqueueRawEventForTesting(rejectedDuringPause, immediate: true))
        XCTAssertEqual(controlledInserter.observedEvents.map(\.type), [.appActivated])

        XCTAssertTrue(controlledInserter.completeNext(with: .success(1)))
        wait(for: [firstPauseMarkerInsertStarted], timeout: 5)
        XCTAssertEqual(
            controlledInserter.observedEvents.map(\.type),
            [.appActivated, .trackingPaused]
        )
        XCTAssertFalse(tracker.resumeRawEventAcceptanceForTesting())

        // Marker failure still closes live state, but it cannot acknowledge pause or reopen
        // acceptance. A retry must persist the original boundary first.
        XCTAssertTrue(controlledInserter.completeNext(
            with: .failure(ControlledRawEventInserter.StubError.markerPersistenceFailed)
        ))
        wait(for: [firstPauseCompleted], timeout: 5)
        XCTAssertFalse(tracker.resumeRawEventAcceptanceForTesting())
        XCTAssertFalse(tracker.enqueueRawEventForTesting(rejectedDuringPause, immediate: true))

        XCTAssertEqual(
            controlledInserter.observedEvents.map(\.type),
            [.appActivated, .trackingPaused]
        )
        var rows = fetchActivities(db: db, rangeStart: 8_999, rangeEnd: 9_071)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.appName, "Safari")
        XCTAssertEqual(rows.first?.startTime, 9_000)
        XCTAssertEqual(rows.first?.endTime, 9_060)

        let retryPauseCompleted = expectation(description: "durable pause retry completed")
        tracker.pauseTrackingForTesting(at: Date(timeIntervalSince1970: 9_060)) { result in
            guard case .success = result else {
                XCTFail("Durable pause retry failed: \(result)")
                retryPauseCompleted.fulfill()
                return
            }
            retryPauseCompleted.fulfill()
        }
        wait(for: [retryPauseMarkerInsertStarted], timeout: 5)
        XCTAssertTrue(controlledInserter.completeNext(with: .success(2)))
        wait(for: [retryPauseCompleted], timeout: 5)

        XCTAssertTrue(tracker.resumeRawEventAcceptanceForTesting())
        XCTAssertTrue(tracker.enqueueRawEventForTesting(rejectedDuringPause, immediate: true))
        wait(for: [resumeInsertStarted], timeout: 5)

        let resumedSessionRecorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        XCTAssertTrue(controlledInserter.completeNext(with: .success(2)))
        wait(for: [resumedSessionRecorded], timeout: 5)

        let resumedSessionCheckpointed = expectation(description: "resumed session checkpointed")
        normalizer.checkpointCurrentSession(at: Date(timeIntervalSince1970: 9_120)) { result in
            switch result {
            case .success(let activityID):
                XCTAssertNotNil(activityID)
            case .failure(let error):
                XCTFail("Resume checkpoint failed: \(error)")
            }
            resumedSessionCheckpointed.fulfill()
        }
        wait(for: [resumedSessionCheckpointed], timeout: 5)
        rows = fetchActivities(db: db, rangeStart: 8_999, rangeEnd: 9_121)
            .sorted { $0.startTime < $1.startTime }
        XCTAssertEqual(rows.map(\.appName), ["Safari", "Safari"])
        XCTAssertEqual(rows.map(\.startTime), [9_000, 9_070])
        XCTAssertEqual(rows.map(\.endTime), [9_060, 9_120])

        let persistedEvents = controlledInserter.persistedEvents
        XCTAssertEqual(
            persistedEvents.map(\.type),
            [.appActivated, .trackingPaused, .appActivated]
        )
        XCTAssertEqual(persistedEvents.map(\.timestamp), [9_000, 9_060, 9_070])

        let rebuildDB = makeTestDatabase("pause-marker-retry-rebuild")
        insertRawEvents(persistedEvents, into: rebuildDB)
        _ = rebuild(db: rebuildDB, rangeStart: 9_000, rangeEnd: 9_120)
        let rebuiltRows = fetchActivities(db: rebuildDB, rangeStart: 9_000, rangeEnd: 9_120)
            .sorted { $0.startTime < $1.startTime }
        XCTAssertEqual(rebuiltRows.map(\.appName), ["Safari", "Safari"])
        XCTAssertEqual(rebuiltRows.map(\.startTime), [9_000, 9_070])
        XCTAssertEqual(rebuiltRows.map(\.endTime), [9_060, 9_120])
    }

    func testPauseBoundaryCheckpointSurvivesTrackerRecreationAndReplaysOriginalBoundary() throws {
        let liveDB = makeTestDatabase("pause-checkpoint-restart-live")
        let suiteName = "chronicle-tests-pause-checkpoint-\(UUID().uuidString)"
        let firstDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        firstDefaults.removePersistentDomain(forName: suiteName)
        defer { firstDefaults.removePersistentDomain(forName: suiteName) }
        let firstCheckpointStore = UserDefaultsPauseBoundaryCheckpointStore(defaults: firstDefaults)
        let firstNormalizer = SessionNormalizer.makeTestInstance(database: liveDB)
        firstNormalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 0)

        let firstInsertStarted = expectation(description: "pre-crash activation insert started")
        let failedMarkerStarted = expectation(description: "pre-crash marker insert started")
        let firstInserter = ControlledRawEventInserter { event, count in
            if count == 1 {
                XCTAssertEqual(event.type, .appActivated)
                firstInsertStarted.fulfill()
            } else {
                XCTAssertEqual(event.type, .trackingPaused)
                XCTAssertEqual(
                    try? firstCheckpointStore.loadBoundaryTimestamp().get(),
                    9_860
                )
                failedMarkerStarted.fulfill()
            }
        }
        let firstTracker = ActivityTracker.makeTestInstance(
            normalizer: firstNormalizer,
            rawEventInserter: firstInserter.insert(_:completion:),
            pauseBoundaryCheckpointStore: firstCheckpointStore
        )
        let activation = RawEvent(
            id: nil,
            timestamp: 9_800,
            type: .appActivated,
            bundleId: "com.apple.Safari",
            appName: "Safari",
            windowTitle: nil,
            payload: nil
        )
        XCTAssertTrue(firstTracker.enqueueRawEventForTesting(activation, immediate: true))
        wait(for: [firstInsertStarted], timeout: 5)
        XCTAssertTrue(firstInserter.completeNext(with: .success(1)))

        let firstPauseFinished = expectation(description: "pre-crash pause failed")
        firstTracker.pauseTrackingForTesting(at: Date(timeIntervalSince1970: 9_860)) { result in
            guard case .failure(.boundaryPersistenceFailed) = result else {
                XCTFail("Expected marker persistence failure, got \(result)")
                firstPauseFinished.fulfill()
                return
            }
            firstPauseFinished.fulfill()
        }
        wait(for: [failedMarkerStarted], timeout: 5)
        XCTAssertTrue(firstInserter.completeNext(
            with: .failure(ControlledRawEventInserter.StubError.markerPersistenceFailed)
        ))
        wait(for: [firstPauseFinished], timeout: 5)
        XCTAssertEqual(try firstCheckpointStore.loadBoundaryTimestamp().get(), 9_860)

        // Simulate a process restart: both the tracker/normalizer and checkpoint-store objects
        // are recreated. Their only shared state is the suite's persisted timestamp.
        let secondDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let secondCheckpointStore = UserDefaultsPauseBoundaryCheckpointStore(defaults: secondDefaults)
        XCTAssertEqual(try secondCheckpointStore.loadBoundaryTimestamp().get(), 9_860)
        let secondNormalizer = SessionNormalizer.makeTestInstance(database: liveDB)
        let recoveredMarkerStarted = expectation(description: "recovered marker insert started")
        let secondInserter = ControlledRawEventInserter { event, _ in
            XCTAssertEqual(event.type, .trackingPaused)
            XCTAssertEqual(event.timestamp, 9_860)
            XCTAssertEqual(
                try? secondCheckpointStore.loadBoundaryTimestamp().get(),
                9_860
            )
            recoveredMarkerStarted.fulfill()
        }
        let secondTracker = ActivityTracker.makeTestInstance(
            normalizer: secondNormalizer,
            rawEventInserter: secondInserter.insert(_:completion:),
            pauseBoundaryCheckpointStore: secondCheckpointStore,
            initiallyPaused: true
        )
        let recoveredPauseFinished = expectation(description: "recovered pause finished")
        secondTracker.pauseTrackingForTesting(at: Date(timeIntervalSince1970: 12_000)) { result in
            if case .failure(let error) = result {
                XCTFail("Recovered pause failed: \(error)")
            }
            recoveredPauseFinished.fulfill()
        }
        wait(for: [recoveredMarkerStarted], timeout: 5)
        XCTAssertTrue(secondInserter.completeNext(with: .success(2)))
        wait(for: [recoveredPauseFinished], timeout: 5)
        XCTAssertNil(try secondCheckpointStore.loadBoundaryTimestamp().get())

        let replayDB = makeTestDatabase("pause-checkpoint-restart-replay")
        insertRawEvents(
            firstInserter.persistedEvents + secondInserter.persistedEvents + [
                RawEvent(
                    id: nil,
                    timestamp: 9_900,
                    type: .appActivated,
                    bundleId: "com.apple.Safari",
                    appName: "Safari",
                    windowTitle: nil,
                    payload: nil
                )
            ],
            into: replayDB
        )
        _ = rebuild(db: replayDB, rangeStart: 9_800, rangeEnd: 9_960)
        let rows = fetchActivities(db: replayDB, rangeStart: 9_800, rangeEnd: 9_960)
            .sorted { $0.startTime < $1.startTime }
        XCTAssertEqual(rows.map(\.startTime), [9_800, 9_900])
        XCTAssertEqual(rows.map(\.endTime), [9_860, 9_960])
    }

    func testPauseCheckpointSaveFailureKeepsAcceptanceFailClosedUntilRetry() {
        let db = makeTestDatabase("pause-checkpoint-save-failure")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        let checkpointStore = TestPauseBoundaryCheckpointStore()
        checkpointStore.failNextSave = true
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            rawEventInserter: { _, completion in completion(.success(1)) },
            pauseBoundaryCheckpointStore: checkpointStore
        )

        let failed = expectation(description: "checkpoint save failed closed")
        tracker.pauseTrackingForTesting(at: Date(timeIntervalSince1970: 10_000)) { result in
            guard case .failure(.boundaryCheckpointFailed) = result else {
                XCTFail("Expected checkpoint failure, got \(result)")
                failed.fulfill()
                return
            }
            failed.fulfill()
        }
        wait(for: [failed], timeout: 5)
        XCTAssertFalse(tracker.resumeRawEventAcceptanceForTesting())

        checkpointStore.failNextClear = true
        let clearFailed = expectation(description: "checkpoint clear failed closed")
        tracker.pauseTrackingForTesting(at: Date(timeIntervalSince1970: 10_500)) { result in
            guard case .failure(.boundaryCheckpointFailed) = result else {
                XCTFail("Expected checkpoint clear failure, got \(result)")
                clearFailed.fulfill()
                return
            }
            clearFailed.fulfill()
        }
        wait(for: [clearFailed], timeout: 5)
        XCTAssertFalse(tracker.resumeRawEventAcceptanceForTesting())
        XCTAssertEqual(checkpointStore.savedTimestamp, 10_000)

        let retried = expectation(description: "checkpoint retry succeeded")
        tracker.pauseTrackingForTesting(at: Date(timeIntervalSince1970: 11_000)) { result in
            if case .failure(let error) = result {
                XCTFail("Checkpoint retry failed: \(error)")
            }
            retried.fulfill()
        }
        wait(for: [retried], timeout: 5)
        XCTAssertTrue(tracker.resumeRawEventAcceptanceForTesting())
        XCTAssertNil(checkpointStore.savedTimestamp)
    }

    func testDurablePauseControlRecoversFailClosedAndExplicitResumeReopens() throws {
        let db = makeTestDatabase("durable-pause-control-recovery")
        insertRawEvents([
            RawEvent(
                id: nil,
                timestamp: 10_100,
                type: .trackingPaused,
                bundleId: nil,
                appName: nil,
                windowTitle: nil,
                payload: nil
            )
        ], into: db)
        AppState.shared.trackingPaused = false
        let recoveryApplied = expectation(description: "durable pause recovery applied")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            rawEventInserter: { event, completion in
                db.insertRawEvent(event, completion: completion)
            },
            captureControlLoader: { completion in
                db.fetchLatestCaptureControlEvent { result in
                    completion(result)
                    DispatchQueue.main.async { recoveryApplied.fulfill() }
                }
            },
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore(),
            initiallyPaused: false,
            startsRuntimeProducers: false
        )

        tracker.start()
        wait(for: [recoveryApplied], timeout: 5)
        XCTAssertTrue(AppState.shared.trackingPaused)
        XCTAssertFalse(tracker.enqueueRawEventForTesting(
            RawEvent(
                id: nil,
                timestamp: 10_110,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        ))

        let resumed = expectation(description: "durable resume persisted")
        tracker.resumeTrackingForTesting(at: Date(timeIntervalSince1970: 10_120)) { result in
            if case .failure(let error) = result { XCTFail("Resume failed: \(error)") }
            resumed.fulfill()
        }
        wait(for: [resumed], timeout: 5)
        let latest = try awaitResult("fetch latest resumed control") { completion in
            db.fetchLatestCaptureControlEvent(completion: completion)
        }.get()
        XCTAssertEqual(latest?.type, .trackingResumed)
        XCTAssertEqual(latest?.timestamp, 10_120)
        let resumedSessionRecorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        XCTAssertTrue(tracker.enqueueRawEventForTesting(
            RawEvent(
                id: nil,
                timestamp: 10_121,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        ))
        wait(for: [resumedSessionRecorded], timeout: 5)
        tracker.stop(at: Date(timeIntervalSince1970: 10_130))
    }

    func testResumePersistenceFailureRemainsFailClosed() {
        let db = makeTestDatabase("durable-resume-failure")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            rawEventInserter: { event, completion in
                XCTAssertEqual(event.type, .trackingResumed)
                completion(.failure(NSError(domain: "ResumeTest", code: 1)))
            },
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore(),
            initiallyPaused: true,
            startsRuntimeProducers: false
        )
        AppState.shared.trackingPaused = false

        let failed = expectation(description: "resume persistence rejected")
        tracker.resumeTrackingForTesting(at: Date(timeIntervalSince1970: 10_200)) { result in
            guard case .failure(.resumePersistenceFailed) = result else {
                XCTFail("Expected durable resume failure, got \(result)")
                failed.fulfill()
                return
            }
            failed.fulfill()
        }
        wait(for: [failed], timeout: 5)
        let pausedPublicationBarrier = expectation(description: "failed resume republished pause on main")
        DispatchQueue.main.async { pausedPublicationBarrier.fulfill() }
        wait(for: [pausedPublicationBarrier], timeout: 5)
        XCTAssertTrue(AppState.shared.trackingPaused)
        XCTAssertFalse(tracker.enqueueRawEventForTesting(
            RawEvent(
                id: nil,
                timestamp: 10_210,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        ))
    }

    func testStartupControlQueryFailureIsVisibleAndRetryReestablishesPause() {
        let db = makeTestDatabase("capture-control-query-retry")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        let markerPersisted = expectation(description: "retry persisted pause marker")
        var loadCount = 0
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            rawEventInserter: { event, completion in
                db.insertRawEvent(event) { result in
                    completion(result)
                    if event.type == .trackingPaused { markerPersisted.fulfill() }
                }
            },
            captureControlLoader: { completion in
                loadCount += 1
                if loadCount == 1 {
                    completion(.failure(NSError(domain: "ControlQueryTest", code: 1)))
                } else {
                    completion(.success(nil))
                }
            },
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore(),
            initiallyPaused: false,
            startsRuntimeProducers: false
        )
        AppState.shared.trackingPaused = false
        let failedVisible = expectation(description: "query failure published")

        tracker.start()
        DispatchQueue.main.async {
            DispatchQueue.main.async { failedVisible.fulfill() }
        }
        wait(for: [failedVisible], timeout: 5)
        XCTAssertTrue(AppState.shared.trackingPaused)
        XCTAssertEqual(AppState.shared.lastDbErrorMessage, L("user_error.tracking.recovery_failed"))
        XCTAssertFalse(AppState.shared.lastDbErrorMessage?.contains("ControlQueryTest") == true)
        XCTAssertFalse(tracker.enqueueRawEventForTesting(
            RawEvent(
                id: nil,
                timestamp: 10_300,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        ))

        tracker.start()
        wait(for: [markerPersisted], timeout: 5)
        let normalizerBarrier = expectation(description: "pause recovery normalized")
        normalizer.checkpointCurrentSession(at: Date()) { _ in normalizerBarrier.fulfill() }
        wait(for: [normalizerBarrier], timeout: 5)
        let errorPublicationBarrier = expectation(description: "recovery error cleared on main")
        DispatchQueue.main.async { errorPublicationBarrier.fulfill() }
        wait(for: [errorPublicationBarrier], timeout: 5)
        XCTAssertNil(AppState.shared.lastDbErrorMessage)
        tracker.stop()
    }

    func testResumeRequestRetriesFailedStartupRecoveryWithoutAppRestart() {
        let db = makeTestDatabase("capture-control-query-user-resume")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        let pausePersisted = expectation(description: "retry persisted fail-closed pause")
        let resumePersisted = expectation(description: "retry persisted requested resume")
        var loadCount = 0
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            rawEventInserter: { event, completion in
                db.insertRawEvent(event) { result in
                    completion(result)
                    guard case .success = result else { return }
                    switch event.type {
                    case .trackingPaused:
                        pausePersisted.fulfill()
                    case .trackingResumed:
                        resumePersisted.fulfill()
                    default:
                        break
                    }
                }
            },
            captureControlLoader: { completion in
                loadCount += 1
                if loadCount == 1 {
                    completion(.failure(NSError(domain: "ControlQueryResumeTest", code: 1)))
                } else {
                    completion(.success(nil))
                }
            },
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore(),
            initiallyPaused: false,
            startsRuntimeProducers: false
        )
        AppState.shared.trackingPaused = false
        AppState.shared.lastDbErrorMessage = nil

        tracker.start()
        let failedPublication = expectation(description: "startup failure published")
        DispatchQueue.main.async {
            DispatchQueue.main.async { failedPublication.fulfill() }
        }
        wait(for: [failedPublication], timeout: 5)
        XCTAssertEqual(loadCount, 1)
        XCTAssertFalse(tracker.isRunning)
        XCTAssertTrue(AppState.shared.trackingPaused)
        XCTAssertFalse(tracker.enqueueRawEventForTesting(
            RawEvent(
                id: nil,
                timestamp: 10_350,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        ))

        tracker.requestTrackingPausedState(false)
        // The presentation remains fail-closed while startup recovery and the durable resume
        // marker are still pending; it must not optimistically claim recording.
        XCTAssertTrue(AppState.shared.trackingPaused)
        wait(for: [pausePersisted, resumePersisted], timeout: 5)
        let resumedPublication = expectation(description: "durable resume published")
        DispatchQueue.main.async {
            DispatchQueue.main.async { resumedPublication.fulfill() }
        }
        wait(for: [resumedPublication], timeout: 5)

        XCTAssertEqual(loadCount, 2)
        XCTAssertTrue(tracker.isRunning)
        XCTAssertFalse(AppState.shared.trackingPaused)
        XCTAssertNil(AppState.shared.lastDbErrorMessage)

        let sessionRecorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        XCTAssertTrue(tracker.enqueueRawEventForTesting(
            RawEvent(
                id: nil,
                timestamp: 10_360,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        ))
        wait(for: [sessionRecorded], timeout: 5)
        tracker.stop(at: Date(timeIntervalSince1970: 10_370))
    }

    func testLegacyPausedPreferenceEstablishesExactlyOneDurablePauseMarker() {
        let db = makeTestDatabase("legacy-paused-control-establishment")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        let markerPersisted = expectation(description: "legacy pause marker persisted")
        var pauseMarkerCount = 0
        AppState.shared.trackingPaused = true
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            rawEventInserter: { event, completion in
                if event.type == .trackingPaused {
                    pauseMarkerCount += 1
                    markerPersisted.fulfill()
                }
                db.insertRawEvent(event, completion: completion)
            },
            captureControlLoader: { completion in completion(.success(nil)) },
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore(),
            initiallyPaused: true,
            startsRuntimeProducers: false
        )

        tracker.start()
        wait(for: [markerPersisted], timeout: 5)
        let normalizerBarrier = expectation(description: "legacy pause normalized")
        normalizer.checkpointCurrentSession(at: Date()) { _ in normalizerBarrier.fulfill() }
        wait(for: [normalizerBarrier], timeout: 5)
        XCTAssertEqual(pauseMarkerCount, 1)
        tracker.stop()
    }

    func testStoppedStartupIgnoresLateControlQueryCallback() {
        let db = makeTestDatabase("capture-control-late-callback")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        var pendingLoad: ((Result<RawEvent?, Error>) -> Void)?
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            captureControlLoader: { completion in pendingLoad = completion },
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore(),
            initiallyPaused: false,
            startsRuntimeProducers: false
        )

        tracker.start()
        XCTAssertNotNil(pendingLoad)
        tracker.stop(at: Date(timeIntervalSince1970: 10_400))
        pendingLoad?(.success(RawEvent(
            id: 1,
            timestamp: 10_390,
            type: .trackingResumed,
            bundleId: nil,
            appName: nil,
            windowTitle: nil,
            payload: nil
        )))
        let callbackDrained = expectation(description: "late recovery callback drained")
        DispatchQueue.main.async { callbackDrained.fulfill() }
        wait(for: [callbackDrained], timeout: 5)
        XCTAssertFalse(tracker.isRunning)
        XCTAssertFalse(tracker.enqueueRawEventForTesting(
            RawEvent(
                id: nil,
                timestamp: 10_410,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        ))
    }

    func testStoppedTrackerRejectsLateMainResumeFinalization() {
        let db = makeTestDatabase("late-resume-finalization")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        var scheduledResumeFinalization: (() -> Void)?
        let producerRestarted = expectation(description: "resume producer restart rejected")
        producerRestarted.isInverted = true
        let recovered = expectation(description: "paused lifecycle recovered")
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            rawEventInserter: { event, completion in
                XCTAssertEqual(event.type, .trackingResumed)
                completion(.success(1))
            },
            captureControlLoader: { completion in
                completion(.success(RawEvent(
                    id: 1,
                    timestamp: 10_500,
                    type: .trackingPaused,
                    bundleId: nil,
                    appName: nil,
                    windowTitle: nil,
                    payload: nil
                )))
                DispatchQueue.main.async { recovered.fulfill() }
            },
            resumeProducerScheduler: { work in scheduledResumeFinalization = work },
            resumeProducerRestartObserver: { producerRestarted.fulfill() },
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore(),
            initiallyPaused: false,
            startsRuntimeProducers: false
        )

        tracker.start()
        wait(for: [recovered], timeout: 5)
        let resumed = expectation(description: "resume marker completed")
        tracker.resumeTrackingForTesting(at: Date(timeIntervalSince1970: 10_510)) { result in
            if case .failure(let error) = result { XCTFail("Resume failed: \(error)") }
            resumed.fulfill()
        }
        wait(for: [resumed], timeout: 5)
        XCTAssertNotNil(scheduledResumeFinalization)

        tracker.stop(at: Date(timeIntervalSince1970: 10_520))
        scheduledResumeFinalization?()
        wait(for: [producerRestarted], timeout: 0.1)
    }

    func testPausePromotesAcceptedDebouncedActivationBeforeBoundary() {
        let db = makeTestDatabase("pause-promotes-debounced-activation")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 5)
        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 9_200,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: false
        )

        let paused = expectation(description: "debounced activation promoted before pause")
        normalizer.pauseTracking(at: Date(timeIntervalSince1970: 9_260)) { result in
            if case .failure(let error) = result {
                XCTFail("Pause transition failed: \(error)")
            }
            paused.fulfill()
        }
        wait(for: [paused], timeout: 5)

        let rows = fetchActivities(db: db, rangeStart: 9_199, rangeEnd: 9_261)
        XCTAssertEqual(rows.map(\.appName), ["Safari"])
        XCTAssertEqual(rows.map(\.startTime), [9_200])
        XCTAssertEqual(rows.map(\.endTime), [9_260])
    }

    func testIdleBoundaryPromotesEarlierDebouncedActivationAheadOfRunningTransition() {
        let db = makeTestDatabase("idle-promotes-debounce-fifo")
        let pauseUpdateStarted = expectation(description: "blocking transition started")
        let controlledUpdater = ControlledActivityEndUpdater { _, endTime in
            XCTAssertEqual(endTime, 9_060)
            pauseUpdateStarted.fulfill()
        }
        let normalizer = SessionNormalizer.makeTestInstance(
            database: db,
            pauseActivityEndUpdater: controlledUpdater.update(id:endTime:completion:)
        )
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 1)

        let initialRecorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 9_000,
                type: .appActivated,
                bundleId: "com.apple.TextEdit",
                appName: "TextEdit",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        )
        wait(for: [initialRecorded], timeout: 5)

        let blockingTransitionFinished = expectation(description: "blocking transition finished")
        normalizer.pauseTracking(at: Date(timeIntervalSince1970: 9_060)) { result in
            if case .failure(let error) = result {
                XCTFail("Blocking transition failed: \(error)")
            }
            blockingTransitionFinished.fulfill()
        }
        wait(for: [pauseUpdateStarted], timeout: 5)

        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 9_070,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: false
        )
        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 9_090,
                type: .idleEnter,
                bundleId: nil,
                appName: nil,
                windowTitle: nil,
                payload: RawEventPayload.idle(idleSeconds: 310).toJSONString()
            ),
            immediate: true
        )

        // Keep the preceding transition outstanding beyond debounce. The pending activation
        // must already be ordered before idle instead of being appended behind it by the timer.
        let debounceElapsed = expectation(description: "debounce elapsed while transition blocked")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            debounceElapsed.fulfill()
        }
        wait(for: [debounceElapsed], timeout: 3)

        let activationAndIdleRecorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        activationAndIdleRecorded.expectedFulfillmentCount = 2
        XCTAssertTrue(controlledUpdater.completeNext(using: db))
        wait(for: [blockingTransitionFinished, activationAndIdleRecorded], timeout: 5)

        let exitRecorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 9_110,
                type: .idleExit,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        )
        wait(for: [exitRecorded], timeout: 5)
        _ = awaitResult("checkpoint post-idle foreground") { completion in
            normalizer.checkpointCurrentSession(
                at: Date(timeIntervalSince1970: 9_120),
                completion: completion
            )
        }

        let rows = fetchActivities(db: db, rangeStart: 8_999, rangeEnd: 9_121)
            .sorted { $0.startTime < $1.startTime }
        XCTAssertTrue(rows.allSatisfy { $0.endTime >= $0.startTime })
        XCTAssertEqual(rows.map(\.appName), ["TextEdit", "Safari", "Idle", "Safari"])
        XCTAssertEqual(rows.map(\.startTime), [9_000, 9_070, 9_080, 9_110])
        XCTAssertEqual(rows.map(\.endTime), [9_060, 9_080, 9_110, 9_120])
    }

    func testPauseResetsIdleStateSoActiveResumeStartsNewSession() {
        let db = makeTestDatabase("pause-resets-idle-state")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 0)
        let idleRecorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 9_300,
                type: .idleEnter,
                bundleId: nil,
                appName: nil,
                windowTitle: nil,
                payload: RawEventPayload.idle(idleSeconds: 300).toJSONString()
            ),
            immediate: true
        )
        wait(for: [idleRecorded], timeout: 5)

        let paused = expectation(description: "idle session paused")
        normalizer.pauseTracking(at: Date(timeIntervalSince1970: 9_360)) { result in
            if case .failure(let error) = result {
                XCTFail("Idle pause transition failed: \(error)")
            }
            paused.fulfill()
        }
        wait(for: [paused], timeout: 5)

        let resumedRecorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 9_370,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        )
        wait(for: [resumedRecorded], timeout: 5)

        let checkpointed = expectation(description: "active resume checkpointed")
        normalizer.checkpointCurrentSession(at: Date(timeIntervalSince1970: 9_420)) { result in
            if case .failure(let error) = result {
                XCTFail("Active resume checkpoint failed: \(error)")
            }
            checkpointed.fulfill()
        }
        wait(for: [checkpointed], timeout: 5)

        let rows = fetchActivities(db: db, rangeStart: 9_299, rangeEnd: 9_421)
            .sorted { $0.startTime < $1.startTime }
        XCTAssertEqual(rows.map(\.appName), ["Idle", "Safari"])
        XCTAssertEqual(rows.map(\.startTime), [9_300, 9_370])
        XCTAssertEqual(rows.map(\.endTime), [9_360, 9_420])
    }

    func testStopClosesAcceptanceBeforeDrainingLateRawEventCallback() {
        let db = makeTestDatabase("stop-raw-event-barrier")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 0)
        let insertStarted = expectation(description: "pre-stop raw event insert started")
        let boundaryStarted = expectation(description: "stop boundary follows accepted event")
        let controlledInserter = ControlledRawEventInserter { event, observedCount in
            if observedCount == 1 {
                XCTAssertEqual(event.type, .appActivated)
                XCTAssertEqual(event.timestamp, 9_500)
                insertStarted.fulfill()
            } else {
                XCTAssertEqual(observedCount, 2)
                XCTAssertEqual(event.type, .observationEnded)
                XCTAssertEqual(event.timestamp, 9_560)
                XCTAssertNil(event.windowTitle)
                XCTAssertNil(event.appName)
                boundaryStarted.fulfill()
            }
        }
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            rawEventInserter: controlledInserter.insert(_:completion:),
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore()
        )
        let accepted = RawEvent(
            id: nil,
            timestamp: 9_500,
            type: .appActivated,
            bundleId: "com.apple.Safari",
            appName: "Safari",
            windowTitle: nil,
            payload: nil
        )
        let late = RawEvent(
            id: nil,
            timestamp: 9_570,
            type: .appActivated,
            bundleId: "com.apple.Safari",
            appName: "Safari",
            windowTitle: nil,
            payload: nil
        )
        XCTAssertTrue(tracker.enqueueRawEventForTesting(accepted, immediate: true))
        wait(for: [insertStarted], timeout: 5)

        let acceptanceClosed = expectation(description: "stop acceptance closed")
        let stopCompleted = expectation(description: "stop completed")
        DispatchQueue.global(qos: .userInitiated).async {
            tracker.stopForTesting(at: Date(timeIntervalSince1970: 9_560)) {
                acceptanceClosed.fulfill()
            }
            stopCompleted.fulfill()
        }
        wait(for: [acceptanceClosed], timeout: 5)
        XCTAssertFalse(tracker.enqueueRawEventForTesting(late, immediate: true))
        XCTAssertTrue(controlledInserter.completeNext(with: .success(1)))
        wait(for: [boundaryStarted], timeout: 5)
        // A rejected boundary write must never prevent the live row closing.
        XCTAssertTrue(controlledInserter.completeNext(
            with: .failure(ControlledRawEventInserter.StubError.markerPersistenceFailed)
        ))
        wait(for: [stopCompleted], timeout: 5)

        XCTAssertEqual(controlledInserter.observedEvents.map(\.timestamp), [9_500, 9_560])
        XCTAssertEqual(controlledInserter.persistedEvents.map(\.timestamp), [9_500])
        let rows = fetchActivities(db: db, rangeStart: 9_499, rangeEnd: 9_571)
        XCTAssertEqual(rows.map(\.appName), ["Safari"])
        XCTAssertEqual(rows.map(\.startTime), [9_500])
        XCTAssertEqual(rows.map(\.endTime), [9_560])
    }

    func testStopWaitsForDelayedDatabaseTransitionAndRejectsPostStopWork() {
        let db = makeTestDatabase("stop-delayed-database-transition")
        let pauseUpdateStarted = expectation(description: "stop end-time update started")
        let controlledUpdater = ControlledActivityEndUpdater { _, endTime in
            XCTAssertEqual(endTime, 9_660)
            pauseUpdateStarted.fulfill()
        }
        let normalizer = SessionNormalizer.makeTestInstance(
            database: db,
            pauseActivityEndUpdater: controlledUpdater.update(
                id:endTime:completion:
            )
        )
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 0)
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore()
        )
        let recorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )

        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 9_600,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        )
        wait(for: [recorded], timeout: 5)

        let stopReturned = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            tracker.stopForTesting(at: Date(timeIntervalSince1970: 9_660)) {}
            stopReturned.signal()
        }
        wait(for: [pauseUpdateStarted], timeout: 5)

        XCTAssertFalse(tracker.resumeRawEventAcceptanceForTesting())
        XCTAssertFalse(tracker.enqueueRawEventForTesting(
            RawEvent(
                id: nil,
                timestamp: 9_670,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        ))
        XCTAssertEqual(
            stopReturned.wait(timeout: .now() + 0.1),
            .timedOut,
            "stop must not return while its database transition is outstanding"
        )

        XCTAssertTrue(controlledUpdater.completeNext(using: db))
        XCTAssertEqual(stopReturned.wait(timeout: .now() + 5), .success)

        // Direct late work is also rejected by the stopped normalizer. The checkpoint is a
        // queue barrier behind both this event and the canceled compaction scheduling request.
        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 9_680,
                type: .appActivated,
                bundleId: "com.apple.TextEdit",
                appName: "TextEdit",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        )
        normalizer.scheduleCompactionIfNeeded()
        let postStopBarrier = expectation(description: "post-stop work rejected")
        normalizer.checkpointCurrentSession(at: Date(timeIntervalSince1970: 9_690)) { result in
            guard case .failure(let error as SessionNormalizerLifecycleError) = result else {
                XCTFail("Expected stopped normalizer failure, got \(result)")
                postStopBarrier.fulfill()
                return
            }
            XCTAssertEqual(error, .stopped)
            postStopBarrier.fulfill()
        }
        wait(for: [postStopBarrier], timeout: 5)

        let rows = fetchActivities(db: db, rangeStart: 9_599, rangeEnd: 9_691)
        XCTAssertEqual(rows.map(\.appName), ["Safari"])
        XCTAssertEqual(rows.map(\.startTime), [9_600])
        XCTAssertEqual(rows.map(\.endTime), [9_660])
    }

    func testSessionNormalizerRestartsAfterStrictStopWithoutRevivingStoppedWork() throws {
        let db = makeTestDatabase("normalizer-start-after-stop")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 0)
        normalizer.startTracking()
        normalizer.onAppActivated(
            appName: "Safari",
            bundleId: "com.apple.Safari",
            windowTitle: nil,
            isIgnored: false,
            date: Date(timeIntervalSince1970: 9_700),
            immediate: true
        )
        let firstID = try XCTUnwrap(try awaitResult("checkpoint first lifecycle") { completion in
            normalizer.checkpointCurrentSession(
                at: Date(timeIntervalSince1970: 9_750),
                completion: completion
            )
        }.get())
        _ = try awaitResult("strictly stop first lifecycle") { completion in
            normalizer.stopTracking(
                at: Date(timeIntervalSince1970: 9_760),
                completion: completion
            )
        }.get()

        normalizer.onAppActivated(
            appName: "Discarded while stopped",
            bundleId: "com.example.discarded",
            windowTitle: nil,
            isIgnored: false,
            date: Date(timeIntervalSince1970: 9_770),
            immediate: true
        )
        let stoppedCheckpoint = awaitResult("reject stopped lifecycle checkpoint") { completion in
            normalizer.checkpointCurrentSession(
                at: Date(timeIntervalSince1970: 9_780),
                completion: completion
            )
        }
        guard case .failure(let stoppedError as SessionNormalizerLifecycleError) = stoppedCheckpoint else {
            XCTFail("Expected a stopped lifecycle error, got \(stoppedCheckpoint)")
            return
        }
        XCTAssertEqual(stoppedError, .stopped)

        normalizer.startTracking()
        normalizer.onAppActivated(
            appName: "TextEdit",
            bundleId: "com.apple.TextEdit",
            windowTitle: nil,
            isIgnored: false,
            date: Date(timeIntervalSince1970: 9_790),
            immediate: true
        )
        let secondID = try XCTUnwrap(try awaitResult("checkpoint restarted lifecycle") { completion in
            normalizer.checkpointCurrentSession(
                at: Date(timeIntervalSince1970: 9_810),
                completion: completion
            )
        }.get())
        XCTAssertNotEqual(secondID, firstID)
        _ = try awaitResult("strictly stop restarted lifecycle") { completion in
            normalizer.stopTracking(
                at: Date(timeIntervalSince1970: 9_820),
                completion: completion
            )
        }.get()

        let rows = fetchActivities(db: db, rangeStart: 9_699, rangeEnd: 9_821)
            .sorted { $0.startTime < $1.startTime }
        XCTAssertEqual(rows.map(\.appName), ["Safari", "TextEdit"])
        XCTAssertEqual(rows.map(\.startTime), [9_700, 9_790])
        XCTAssertEqual(rows.map(\.endTime), [9_760, 9_820])
    }

    func testUnattendedRecorderDoesNotRebuildAnUnreadReviewHistory() throws {
        let db = makeTestDatabase("unattended-recorder")
        let projection = WorkBlockProjectionService.makeTestInstance(database: db)
        let reader = UUID()
        let unwanted = expectation(forNotification: WorkBlockProjectionService.didRefreshNotification, object: nil)
        unwanted.isInverted = true
        projection.start()
        defer { projection.stop() }
        NotificationCenter.default.post(name: ActivityTracker.didRecordSessionNotification, object: nil)
        wait(for: [unwanted], timeout: 1.25)

        // Subscribers still get the persisted review projection after each recording.
        let expected = expectation(forNotification: WorkBlockProjectionService.didRefreshNotification, object: nil)
        projection.setLiveReader(reader, active: true)
        NotificationCenter.default.post(name: ActivityTracker.didRecordSessionNotification, object: nil)
        wait(for: [expected], timeout: 5)
        projection.setLiveReader(reader, active: false)

        // An explicit review or export always requests a fresh projection, even when hidden.
        let refreshed = expectation(description: "explicit read")
        projection.refreshNow { result in
            if case .failure(let error) = result { XCTFail("Projection failed: \(error)") }
            refreshed.fulfill()
        }
        wait(for: [refreshed], timeout: 5)
    }

    func testWorkBlockProjectionStopInvalidatesDelayedPipeline() {
        let openStarted = expectation(description: "projection database open started")
        let releaseOpen = DispatchSemaphore(value: 0)
        let db = DatabaseService.makeTestInstance(
            databaseURL: makeTempDatabaseURL("projection-stop-generation"),
            preOpenPreparation: {
                openStarted.fulfill()
                releaseOpen.wait()
            }
        )
        let projection = WorkBlockProjectionService.makeTestInstance(database: db)
        let cancelled = expectation(description: "projection completion cancelled")
        cancelled.assertForOverFulfill = true
        projection.refreshNow(through: 9_900) { result in
            guard case .failure(let error as WorkBlockProjectionError) = result else {
                XCTFail("Expected stopped projection, got \(result)")
                cancelled.fulfill()
                return
            }
            XCTAssertEqual(error, .stopped)
            cancelled.fulfill()
        }
        wait(for: [openStarted], timeout: 5)

        let queuedCancelled = expectation(description: "queued projection completion cancelled")
        queuedCancelled.assertForOverFulfill = true
        projection.refreshNow(through: 9_901) { result in
            guard case .failure(let error as WorkBlockProjectionError) = result else {
                XCTFail("Expected queued stopped projection, got \(result)")
                queuedCancelled.fulfill()
                return
            }
            XCTAssertEqual(error, .stopped)
            queuedCancelled.fulfill()
        }

        projection.stop()
        wait(for: [cancelled, queuedCancelled], timeout: 5)
        releaseOpen.signal()

        let drained = expectation(description: "delayed projection database drained")
        db.drainPendingOperations { drained.fulfill() }
        wait(for: [drained], timeout: 5)
        let rejected = awaitResult("post-stop projection rejected") { completion in
            projection.refreshNow(through: 9_902, completion: completion)
        }
        guard case .failure(let error as WorkBlockProjectionError) = rejected else {
            XCTFail("Expected post-stop projection rejection, got \(rejected)")
            return
        }
        XCTAssertEqual(error, .stopped)
    }

    func testWorkBlockProjectionQueuesConcurrentRefreshBehindActivePipeline() throws {
        let openStarted = expectation(description: "coalesced projection database open started")
        let releaseOpen = DispatchSemaphore(value: 0)
        let databaseURL = makeTempDatabaseURL("projection-coalesced-refresh")
        let writer = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        _ = try awaitResult("initialize coalesced projection writer") { completion in
            writer.latestReviewCheckpoint(completion: completion)
        }.get()
        let db = DatabaseService.makeTestInstance(
            databaseURL: databaseURL,
            preOpenPreparation: {
                openStarted.fulfill()
                releaseOpen.wait()
            }
        )
        let projection = WorkBlockProjectionService.makeTestInstance(database: db)
        var completedCutoffs: [Int64] = []
        var completedRevisions: [UInt64] = []
        let observer = NotificationCenter.default.addObserver(
            forName: WorkBlockProjectionService.didRefreshNotification,
            object: nil,
            queue: .main
        ) { notification in
            if let cutoff = WorkBlockProjectionService.completedCutoff(from: notification) {
                completedCutoffs.append(cutoff)
            }
            if let completed = WorkBlockProjectionService.completedProjection(from: notification) {
                completedRevisions.append(completed.revision)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let firstFinished = expectation(description: "active projection finished")
        let queuedEarlierFinished = expectation(description: "earlier queued projection finished")
        let queuedFinished = expectation(description: "queued projection finished")
        firstFinished.assertForOverFulfill = true
        queuedEarlierFinished.assertForOverFulfill = true
        queuedFinished.assertForOverFulfill = true
        var firstResult: Result<WorkBlockProjectionRefreshResult, Error>?
        var queuedEarlierResult: Result<WorkBlockProjectionRefreshResult, Error>?
        var queuedResult: Result<WorkBlockProjectionRefreshResult, Error>?

        projection.refreshNowWithReceipt(through: 9_900) { result in
            firstResult = result
            firstFinished.fulfill()
        }
        wait(for: [openStarted], timeout: 5)

        _ = try insertTestActivity(
            db: writer,
            start: 9_900,
            end: 9_920,
            appName: "Queued pass",
            bundleId: "com.example.queued-pass"
        )
        projection.refreshNowWithReceipt(through: 9_910) { result in
            queuedEarlierResult = result
            queuedEarlierFinished.fulfill()
        }
        projection.refreshNowWithReceipt(through: 9_920) { result in
            queuedResult = result
            queuedFinished.fulfill()
        }
        releaseOpen.signal()
        wait(for: [firstFinished, queuedEarlierFinished, queuedFinished], timeout: 5)

        let firstReceipt = try XCTUnwrap(firstResult).get()
        let queuedEarlierReceipt = try XCTUnwrap(queuedEarlierResult).get()
        let queuedReceipt = try XCTUnwrap(queuedResult).get()
        XCTAssertEqual(firstReceipt.completedProjection.cutoff, 9_900)
        XCTAssertEqual(queuedEarlierReceipt.completedProjection.cutoff, 9_920)
        XCTAssertEqual(queuedReceipt.completedProjection.cutoff, 9_920)
        XCTAssertEqual(
            queuedEarlierReceipt.completedProjection.revision,
            queuedReceipt.completedProjection.revision,
            "Every completion coalesced into one queued pass must receive that pass's receipt"
        )
        XCTAssertLessThan(
            firstReceipt.completedProjection.revision,
            queuedReceipt.completedProjection.revision
        )
        let history = try awaitResult("fetch coalesced projection history") { completion in
            db.fetchWorkBlockHistory(
                rangeStart: 9_899,
                rangeEnd: 9_921,
                completion: completion
            )
        }.get()
        XCTAssertEqual(history.map(\.startTime), [9_900])
        XCTAssertEqual(history.map(\.endTime), [9_920])
        XCTAssertEqual(completedCutoffs, [9_900, 9_920])
        XCTAssertEqual(completedRevisions.count, 2)
        if completedRevisions.count == 2 {
            XCTAssertLessThan(completedRevisions[0], completedRevisions[1])
        }
    }

    func testProjectionAndReviewSplitSameAppAcrossPauseBoundary() throws {
        let db = makeTestDatabase("projection-review-pause-boundary")
        _ = try insertTestActivity(
            db: db,
            start: 20_000,
            end: 20_060,
            appName: "Tie App",
            bundleId: "com.example.tie-break"
        )
        _ = try insertTestActivity(
            db: db,
            start: 20_070,
            end: 20_130,
            appName: "Tie App",
            bundleId: "com.example.tie-break"
        )
        insertRawEvents([
            RawEvent(
                id: nil,
                timestamp: 20_060,
                type: .trackingPaused,
                bundleId: nil,
                appName: nil,
                windowTitle: nil,
                payload: nil
            )
        ], into: db)

        let projection = WorkBlockProjectionService.makeTestInstance(database: db)
        let blocks = try awaitResult("project pause-split work blocks") { completion in
            projection.refreshNow(through: 20_140, completion: completion)
        }.get()
        XCTAssertEqual(blocks.count, 2)
        XCTAssertEqual(blocks.map(\.startTime), [20_000, 20_070])
        XCTAssertEqual(blocks.map(\.endTime), [20_060, 20_130])

        let inbox = try awaitResult("preview pause-split review") { completion in
            db.fetchReviewInbox(through: 20_140, completion: completion)
        }.get()
        let snapshot = try awaitResult("complete pause-split review") { completion in
            db.completeReview(
                reviewedInbox: inbox,
                completedAt: Date(timeIntervalSince1970: 20_150),
                completion: completion
            )
        }.get()
        XCTAssertEqual(snapshot.blocks.count, 2)
        XCTAssertEqual(snapshot.blocks.map(\.startTime), [20_000, 20_070])
        XCTAssertEqual(snapshot.blocks.map(\.endTime), [20_060, 20_130])
    }

    func testMarkerShutdownInvalidatesDelayedToggleBeforeFinalCloseBarrier() {
        let openStarted = expectation(description: "marker database open started")
        let releaseOpen = DispatchSemaphore(value: 0)
        let db = DatabaseService.makeTestInstance(
            databaseURL: makeTempDatabaseURL("marker-stop-generation"),
            preOpenPreparation: {
                openStarted.fulfill()
                releaseOpen.wait()
            }
        )
        let markers = MarkerSpanService.makeTestInstance(database: db)
        let toggleCancelled = expectation(description: "delayed toggle cancelled")
        markers.toggle(text: "Private work", at: Date(timeIntervalSince1970: 10_000)) { result in
            guard case .failure(let error as MarkerSpanLifecycleError) = result else {
                XCTFail("Expected stopped marker toggle, got \(result)")
                toggleCancelled.fulfill()
                return
            }
            XCTAssertEqual(error, .stopped)
            toggleCancelled.fulfill()
        }
        wait(for: [openStarted], timeout: 5)

        let finalCloseFinished = expectation(description: "marker final close finished")
        markers.stopAcceptingRequestsAndEndAllOpenSpans(
            at: Date(timeIntervalSince1970: 10_010)
        ) { result in
            if case .failure(let error) = result {
                XCTFail("Final marker close failed: \(error)")
            }
            finalCloseFinished.fulfill()
        }
        releaseOpen.signal()
        wait(for: [toggleCancelled, finalCloseFinished], timeout: 5)
        XCTAssertTrue(fetchOpenMarkerSpans(db: db).isEmpty)
    }

    func testFlushingSessionAllowsSameAppToResume() {
        let db = makeTestDatabase("flush-resume")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 0)
        let firstRecorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 9_000,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        )
        wait(for: [firstRecorded], timeout: 5)

        let flushed = expectation(description: "flush current session")
        normalizer.flushCurrentSession(timestamp: Date(timeIntervalSince1970: 9_060)) {
            flushed.fulfill()
        }
        wait(for: [flushed], timeout: 5)

        let resumed = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 9_070,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        )
        wait(for: [resumed], timeout: 5)

        let rows = fetchActivities(db: db, rangeStart: 8_999, rangeEnd: 9_071)
        XCTAssertEqual(rows.map(\.startTime).sorted(), [9_000, 9_070])
    }

    func testSessionCheckpointPersistsProgressWithoutClosingSession() {
        let db = makeTestDatabase("session-checkpoint")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 0)
        let recorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )

        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 9_000,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        )
        wait(for: [recorded], timeout: 5)

        let checkpointPublished = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        let checkpointed = expectation(description: "checkpoint current session")
        normalizer.checkpointCurrentSession(at: Date(timeIntervalSince1970: 9_060)) { result in
            if case .failure(let error) = result {
                XCTFail("Session checkpoint failed: \(error)")
            }
            checkpointed.fulfill()
        }
        wait(for: [checkpointed, checkpointPublished], timeout: 5)

        var rows = fetchActivities(db: db, rangeStart: 8_999, rangeEnd: 9_061)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.startTime, 9_000)
        XCTAssertEqual(rows.first?.endTime, 9_060)

        let extensionPublished = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        let extended = expectation(description: "extend current-session checkpoint")
        normalizer.checkpointCurrentSession(at: Date(timeIntervalSince1970: 9_120)) { result in
            if case .failure(let error) = result {
                XCTFail("Extended session checkpoint failed: \(error)")
            }
            extended.fulfill()
        }
        wait(for: [extended, extensionPublished], timeout: 5)

        let reorderedDidNotPublish = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        reorderedDidNotPublish.isInverted = true
        let reordered = expectation(description: "ignore reordered older checkpoint")
        normalizer.checkpointCurrentSession(at: Date(timeIntervalSince1970: 9_060)) { result in
            if case .failure(let error) = result {
                XCTFail("Reordered session checkpoint failed: \(error)")
            }
            reordered.fulfill()
        }
        wait(for: [reordered, reorderedDidNotPublish], timeout: 0.3)

        rows = fetchActivities(db: db, rangeStart: 8_999, rangeEnd: 9_121)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.endTime, 9_120)

        let ignoredReturnPublished = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 9_180,
                type: .appActivated,
                bundleId: "com.Chronicle.Chronicle",
                appName: "Chronicle",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        )
        wait(for: [ignoredReturnPublished], timeout: 5)

        rows = fetchActivities(db: db, rangeStart: 8_999, rangeEnd: 9_181)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.endTime, 9_180)
    }

    func testWorkBlockReadBarrierProjectsOpenSessionWithoutRolloverSplit() throws {
        let db = makeTestDatabase("work-block-read-barrier-open-session")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 0)
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            rawEventInserter: { event, completion in
                db.insertRawEvent(event, completion: completion)
            },
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore()
        )
        let projection = WorkBlockProjectionService.makeTestInstance(database: db)
        let barrier = WorkBlockProjectionBarrierService.makeTestInstance(
            activityTracker: tracker,
            projection: projection
        )
        let recorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        XCTAssertTrue(tracker.enqueueRawEventForTesting(
            RawEvent(
                id: nil,
                timestamp: 9_000,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        ))
        wait(for: [recorded], timeout: 5)

        _ = try awaitResult("project zero-length open session") { completion in
            projection.refreshNow(through: 9_000, completion: completion)
        }.get()
        let before = try awaitResult("fetch history before read barrier") { completion in
            db.fetchWorkBlockHistory(
                rangeStart: 8_999,
                rangeEnd: 9_061,
                completion: completion
            )
        }.get()
        XCTAssertTrue(before.isEmpty)
        let originalActivity = try XCTUnwrap(
            fetchActivities(db: db, rangeStart: 8_999, rangeEnd: 9_001).first
        )

        let firstProjection = try awaitResult("prepare fresh work-block read") { completion in
            barrier.prepareProjection(
                through: Date(timeIntervalSince1970: 9_060),
                boundary: .checkpointForRead,
                completion: completion
            )
        }.get()
        XCTAssertEqual(firstProjection.cutoff, 9_060)
        XCTAssertNil(firstProjection.rollover)

        var activities = fetchActivities(db: db, rangeStart: 8_999, rangeEnd: 9_061)
        XCTAssertEqual(activities.count, 1)
        XCTAssertEqual(activities.first?.id, originalActivity.id)
        XCTAssertEqual(activities.first?.endTime, 9_060)
        var history = try awaitResult("fetch fresh work-block history") { completion in
            db.fetchWorkBlockHistory(
                rangeStart: 8_999,
                rangeEnd: 9_061,
                completion: completion
            )
        }.get()
        XCTAssertEqual(history.map(\.endTime), [9_060])

        _ = try awaitResult("extend fresh work-block read") { completion in
            barrier.prepareProjection(
                through: Date(timeIntervalSince1970: 9_120),
                boundary: .checkpointForRead,
                completion: completion
            )
        }.get()
        activities = fetchActivities(db: db, rangeStart: 8_999, rangeEnd: 9_121)
        XCTAssertEqual(activities.count, 1)
        XCTAssertEqual(activities.first?.id, originalActivity.id)
        XCTAssertEqual(activities.first?.endTime, 9_120)
        history = try awaitResult("fetch extended work-block history") { completion in
            db.fetchWorkBlockHistory(
                rangeStart: 8_999,
                rangeEnd: 9_121,
                completion: completion
            )
        }.get()
        XCTAssertEqual(history.map(\.endTime), [9_120])
    }

    func testWorkBlockReadBarrierPromotesDebouncedSwitchWithoutCutoffClone() throws {
        let db = makeTestDatabase("work-block-read-barrier-debounced-switch")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 5)
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            rawEventInserter: { event, completion in
                db.insertRawEvent(event, completion: completion)
            },
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore()
        )
        let projection = WorkBlockProjectionService.makeTestInstance(database: db)
        let barrier = WorkBlockProjectionBarrierService.makeTestInstance(
            activityTracker: tracker,
            projection: projection
        )
        let recorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        XCTAssertTrue(tracker.enqueueRawEventForTesting(
            RawEvent(
                id: nil,
                timestamp: 9_700,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        ))
        wait(for: [recorded], timeout: 5)

        XCTAssertTrue(tracker.enqueueRawEventForTesting(
            RawEvent(
                id: nil,
                timestamp: 9_730,
                type: .appActivated,
                bundleId: "com.apple.mail",
                appName: "Mail",
                windowTitle: nil,
                payload: nil
            ),
            immediate: false
        ))

        let prepared = try awaitResult("prepare read with debounced switch") { completion in
            barrier.prepareProjection(
                through: Date(timeIntervalSince1970: 9_760),
                boundary: .checkpointForRead,
                completion: completion
            )
        }.get()
        XCTAssertEqual(prepared.cutoff, 9_760)
        XCTAssertNil(prepared.rollover)
        let projected = try awaitResult("fetch debounced-switch history") { completion in
            db.fetchWorkBlockHistory(
                rangeStart: 9_699,
                rangeEnd: 9_761,
                completion: completion
            )
        }.get()
        XCTAssertEqual(projected.map(\.startTime), [9_700, 9_730])
        XCTAssertEqual(projected.map(\.endTime), [9_730, 9_760])

        var activities = fetchActivities(db: db, rangeStart: 9_699, rangeEnd: 9_761)
            .sorted { $0.startTime < $1.startTime }
        XCTAssertEqual(activities.map(\.appName), ["Safari", "Mail"])
        XCTAssertEqual(activities.map(\.endTime), [9_730, 9_760])
        let mailActivityID = try XCTUnwrap(activities.last?.id)

        let flushed = expectation(description: "flush read-checkpointed Mail session")
        normalizer.flushCurrentSession(timestamp: Date(timeIntervalSince1970: 9_820)) {
            flushed.fulfill()
        }
        wait(for: [flushed], timeout: 5)
        activities = fetchActivities(db: db, rangeStart: 9_699, rangeEnd: 9_821)
            .sorted { $0.startTime < $1.startTime }
        XCTAssertEqual(activities.count, 2)
        XCTAssertEqual(activities.last?.id, mailActivityID)
        XCTAssertEqual(activities.last?.endTime, 9_820)
    }

    func testReviewCompletionRollsOpenSessionThroughFixedCutoffAndContinuesTracking() throws {
        let db = makeTestDatabase("review-completion-cutoff")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 0)
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore()
        )
        let projection = WorkBlockProjectionService.makeTestInstance(database: db)
        let service = ReviewCompletionService.makeTestInstance(
            activityTracker: tracker,
            projection: projection,
            database: db
        )
        let recorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 9_000,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: "Cutoff context",
                payload: nil
            ),
            immediate: true
        )
        wait(for: [recorded], timeout: 5)

        let completed = try awaitResult("complete review through fixed cutoff") { completion in
            service.completeReview(
                through: Date(timeIntervalSince1970: 9_060),
                overallNote: "Cutoff review",
                completion: completion
            )
        }.get()
        let rollover = try XCTUnwrap(completed.rollover)
        XCTAssertEqual(completed.cutoff, 9_060)
        XCTAssertEqual(rollover.cutoff, 9_060)
        XCTAssertEqual(completed.inbox.rangeEnd, 9_060)
        XCTAssertEqual(completed.snapshot.snapshot.rangeEnd, 9_060)
        XCTAssertEqual(completed.snapshot.snapshot.checkpointAfter, 9_060)
        XCTAssertEqual(completed.snapshot.blocks.count, 1)
        XCTAssertEqual(completed.snapshot.blocks.first?.startTime, 9_000)
        XCTAssertEqual(completed.snapshot.blocks.first?.endTime, 9_060)
        let snapshotEvidence = try JSONDecoder().decode(
            [ReviewSnapshotEvidence].self,
            from: Data(try XCTUnwrap(completed.snapshot.blocks.first?.evidenceSummaryJSON).utf8)
        )
        XCTAssertEqual(snapshotEvidence.map(\.activityId), [rollover.closedActivityId])
        XCTAssertEqual(snapshotEvidence.map(\.contributionEnd), [9_060])

        var rows = fetchActivities(db: db, rangeStart: 8_999, rangeEnd: 9_061)
        let closed = try XCTUnwrap(rows.first { $0.id == rollover.closedActivityId })
        let resumed = try XCTUnwrap(rows.first { $0.id == rollover.resumedActivityId })
        XCTAssertEqual(closed.startTime, 9_000)
        XCTAssertEqual(closed.endTime, 9_060)
        XCTAssertEqual(resumed.startTime, 9_060)
        XCTAssertEqual(resumed.endTime, 9_060)
        XCTAssertEqual(resumed.appName, closed.appName)
        XCTAssertEqual(resumed.bundleId, closed.bundleId)
        XCTAssertEqual(resumed.windowTitle, closed.windowTitle)

        let flushed = expectation(description: "flush resumed cutoff session")
        normalizer.flushCurrentSession(timestamp: Date(timeIntervalSince1970: 9_120)) {
            flushed.fulfill()
        }
        wait(for: [flushed], timeout: 5)
        rows = fetchActivities(db: db, rangeStart: 9_059, rangeEnd: 9_121)
        XCTAssertEqual(rows.first { $0.id == rollover.resumedActivityId }?.endTime, 9_120)
    }

    func testPreparedReviewCompletesAfterNoOpBarrierWithoutChangingWorkBlockIdentity() throws {
        let db = makeTestDatabase("review-completion-prepared-inbox")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 0)
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore()
        )
        let projection = WorkBlockProjectionService.makeTestInstance(database: db)
        let service = ReviewCompletionService.makeTestInstance(
            activityTracker: tracker,
            projection: projection,
            database: db
        )
        _ = try insertTestActivity(
            db: db,
            start: 9_500,
            end: 9_560,
            appName: "Xcode",
            bundleId: "com.apple.dt.Xcode"
        )

        let cutoff = Date(timeIntervalSince1970: 9_560)
        let preparedPreview = try awaitResult("prepare review behind runtime barrier") { completion in
            service.prepareReviewInboxWithProjection(through: cutoff, completion: completion)
        }.get()
        let preview = preparedPreview.inbox
        XCTAssertEqual(preparedPreview.completedProjection.cutoff, 9_560)
        XCTAssertGreaterThan(preparedPreview.completedProjection.revision, 0)
        let previewBlock = try XCTUnwrap(preview.blocks.first)
        XCTAssertEqual(preview.blocks.count, 1)
        XCTAssertEqual(previewBlock.startTime, 9_500)
        XCTAssertEqual(previewBlock.endTime, 9_560)

        let completed = try awaitResult("complete prepared review") { completion in
            service.completeReview(
                reviewedInbox: preview,
                overallNote: "Prepared",
                completion: completion
            )
        }.get()
        XCTAssertEqual(completed.inbox, preview)
        XCTAssertNil(completed.rollover)
        XCTAssertEqual(completed.snapshot.snapshot.checkpointAfter, 9_560)
        XCTAssertEqual(completed.snapshot.blocks.first?.sourceWorkBlockId, previewBlock.id)

        let activities = fetchActivities(db: db, rangeStart: 9_499, rangeEnd: 9_561)
        XCTAssertEqual(activities.map(\.startTime), [9_500])
    }

    func testFixedCutoffReviewInboxRemainsStableAfterLaterProjectionExtendsSession() throws {
        let db = makeTestDatabase("review-fixed-cutoff-stable-extension")
        let projection = WorkBlockProjectionService.makeTestInstance(database: db)
        let prefixActivityID = try insertTestActivity(
            db: db,
            start: 9_600,
            end: 9_660,
            appName: "Xcode",
            bundleId: "com.apple.dt.Xcode"
        )

        _ = try awaitResult("project initial fixed-cutoff review") { completion in
            projection.refreshNow(through: 9_660, completion: completion)
        }.get()
        let preview = try awaitResult("fetch initial fixed-cutoff review") { completion in
            db.fetchReviewInbox(through: 9_660, completion: completion)
        }.get()
        let previewBlock = try XCTUnwrap(preview.blocks.first)
        XCTAssertEqual(preview.blocks.count, 1)
        XCTAssertEqual(previewBlock.startTime, 9_600)
        XCTAssertEqual(previewBlock.endTime, 9_660)
        XCTAssertEqual(previewBlock.evidenceCount, 1)

        let resumedActivityID = try insertTestActivity(
            db: db,
            start: 9_660,
            end: 9_720,
            appName: "Xcode",
            bundleId: "com.apple.dt.Xcode"
        )
        _ = try awaitResult("project continued session beyond fixed cutoff") { completion in
            projection.refreshNow(through: 9_720, completion: completion)
        }.get()

        let afterLaterProjection = try awaitResult("refetch original fixed cutoff") { completion in
            db.fetchReviewInbox(through: 9_660, completion: completion)
        }.get()
        XCTAssertEqual(afterLaterProjection, preview)
        let continuedBlock = try XCTUnwrap(afterLaterProjection.blocks.first)
        XCTAssertEqual(previewBlock.unclippedEndTime, 9_660)
        XCTAssertEqual(continuedBlock.endTime, 9_660)
        XCTAssertEqual(continuedBlock.unclippedEndTime, 9_720)
        XCTAssertTrue(continuedBlock.hasClippedBoundary)
        let visibleEvidence = try awaitResult("fetch evidence within original fixed cutoff") { completion in
            db.fetchActivityEvidence(
                workBlockId: previewBlock.id,
                rangeStart: previewBlock.startTime,
                rangeEnd: previewBlock.endTime,
                completion: completion
            )
        }.get()
        XCTAssertEqual(visibleEvidence.map(\.id), [prefixActivityID])
        XCTAssertFalse(visibleEvidence.contains { $0.id == resumedActivityID })
        XCTAssertEqual(visibleEvidence.map { "\($0.startTime)-\($0.endTime)" }, ["9600-9660"])

        _ = try awaitResult("repeat completion projection at fixed cutoff") { completion in
            projection.refreshNow(through: 9_660, completion: completion)
        }.get()
        let afterCutoffProjection = try awaitResult("refetch fixed cutoff after completion projection") { completion in
            db.fetchReviewInbox(through: 9_660, completion: completion)
        }.get()
        XCTAssertEqual(afterCutoffProjection, preview)

        let completed = try awaitResult("complete stable fixed-cutoff review") { completion in
            db.completeReview(reviewedInbox: preview, completion: completion)
        }.get()
        XCTAssertEqual(completed.snapshot.checkpointAfter, 9_660)
        XCTAssertEqual(completed.blocks.first?.sourceWorkBlockId, previewBlock.id)
    }

    func testReviewInboxEvidenceUsesEffectiveClippedBlockRange() throws {
        let db = makeTestDatabase("review-evidence-effective-window")
        let leadingID = try insertTestActivity(
            db: db,
            start: 9_800,
            end: 9_820,
            appName: "Leading evidence"
        )
        let visibleID = try insertTestActivity(
            db: db,
            start: 9_840,
            end: 9_860,
            appName: "Visible evidence"
        )
        let trailingID = try insertTestActivity(
            db: db,
            start: 9_880,
            end: 9_900,
            appName: "Trailing evidence"
        )
        let rows = try awaitResult("insert evidence window block") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 9_800,
                rangeEnd: 9_900,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 9_800,
                        endTime: 9_900,
                        algorithmVersion: "evidence-window-v1",
                        inferredTitle: "Windowed evidence",
                        evidence: [
                            WorkBlockEvidenceInput(
                                activityId: leadingID,
                                contributionStart: 9_800,
                                contributionEnd: 9_820,
                                ordinal: 0
                            ),
                            WorkBlockEvidenceInput(
                                activityId: visibleID,
                                contributionStart: 9_840,
                                contributionEnd: 9_860,
                                ordinal: 1
                            ),
                            WorkBlockEvidenceInput(
                                activityId: trailingID,
                                contributionStart: 9_880,
                                contributionEnd: 9_900,
                                ordinal: 2
                            )
                        ]
                    )
                ],
                completion: completion
            )
        }.get()
        let blockID = try XCTUnwrap(rows.first?.id)
        _ = try awaitResult("set effective evidence window") { completion in
            db.setWorkBlockOverride(
                workBlockId: blockID,
                override: WorkBlockOverrideInput(
                    userStartTime: 9_830,
                    userEndTime: 9_870
                ),
                completion: completion
            )
        }.get()

        let inbox = try awaitResult("fetch effective evidence window") { completion in
            db.fetchReviewInbox(through: 9_900, completion: completion)
        }.get()
        let block = try XCTUnwrap(inbox.blocks.first)
        XCTAssertEqual(block.evidenceCount, 1)
        let evidence = try awaitResult("fetch effective-window evidence rows") { completion in
            db.fetchActivityEvidence(
                workBlockId: block.id,
                rangeStart: block.startTime,
                rangeEnd: block.endTime,
                completion: completion
            )
        }.get()
        XCTAssertEqual(evidence.map(\.id), [visibleID])
        XCTAssertEqual(evidence.map { "\($0.startTime)-\($0.endTime)" }, ["9840-9860"])
    }

    func testReviewCompletionDrainsDebouncedInFlightSwitchBeforeAdvancingCheckpoint() throws {
        let db = makeTestDatabase("review-completion-debounced-switch")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 5)
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore()
        )
        let projection = WorkBlockProjectionService.makeTestInstance(database: db)
        let service = ReviewCompletionService.makeTestInstance(
            activityTracker: tracker,
            projection: projection,
            database: db
        )

        let initialSessionRecorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 9_700,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        )
        wait(for: [initialSessionRecorded], timeout: 5)

        // Do not wait for didRecordSessionNotification. Completion starts while
        // this switch is still delayed/in flight inside the normalizer.
        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 9_730,
                type: .appActivated,
                bundleId: "com.apple.mail",
                appName: "Mail",
                windowTitle: nil,
                payload: nil
            ),
            immediate: false
        )

        let completed = try awaitResult("complete review with in-flight switch") { completion in
            service.completeReview(
                through: Date(timeIntervalSince1970: 9_760),
                completion: completion
            )
        }.get()

        XCTAssertEqual(completed.snapshot.snapshot.checkpointAfter, 9_760)
        XCTAssertEqual(completed.snapshot.blocks.count, 2)
        XCTAssertEqual(completed.snapshot.blocks.last?.title, "Mail")
        XCTAssertEqual(completed.snapshot.blocks.map(\.startTime), [9_700, 9_730])
        XCTAssertEqual(completed.snapshot.blocks.map(\.endTime), [9_730, 9_760])

        let rows = fetchActivities(db: db, rangeStart: 9_699, rangeEnd: 9_761)
        let mail = try XCTUnwrap(rows.first {
            $0.appName == "Mail" && $0.startTime == 9_730 && $0.endTime == 9_760
        })
        let mailSnapshot = try XCTUnwrap(
            completed.snapshot.blocks.first { $0.title == "Mail" }
        )
        let frozenEvidence = try JSONDecoder().decode(
            [ReviewSnapshotEvidence].self,
            from: Data(mailSnapshot.evidenceSummaryJSON.utf8)
        )
        XCTAssertEqual(frozenEvidence.map(\.activityId), [mail.id])
    }

    func testReviewCompletionFailureDoesNotAdvanceCheckpoint() throws {
        let db = makeTestDatabase("review-completion-failure")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore()
        )
        let projection = WorkBlockProjectionService.makeTestInstance(database: db)
        let service = ReviewCompletionService.makeTestInstance(
            activityTracker: tracker,
            projection: projection,
            database: db
        )

        let result = awaitResult("reject empty cutoff review") { completion in
            service.completeReview(
                through: Date(timeIntervalSince1970: 10_000),
                completion: completion
            )
        }
        XCTAssertThrowsError(try result.get()) { error in
            XCTAssertEqual(error as? ReviewCompletionError, .noPendingWorkAtCutoff)
        }
        let checkpoint = try awaitResult("fetch checkpoint after failed cutoff review") { completion in
            db.latestReviewCheckpoint(completion: completion)
        }.get()
        XCTAssertNil(checkpoint)
        let snapshots = try awaitResult("fetch snapshots after failed cutoff review") { completion in
            db.fetchReviewSnapshots(completion: completion)
        }.get()
        XCTAssertTrue(snapshots.isEmpty)

        _ = try awaitResult("insert note-only point") { completion in
            db.insertMarker(
                timestamp: 10_005,
                text: "Decision without tracked activity",
                completion: completion
            )
        }.get()
        let intervalID = try awaitResult("start note-only interval") { completion in
            db.insertMarkerSpan(
                startTime: 9_990,
                text: "Offline planning",
                completion: completion
            )
        }.get()
        XCTAssertEqual(
            try awaitResult("finish note-only interval") { completion in
                db.endMarkerSpan(id: intervalID, endTime: 10_015, completion: completion)
            }.get(),
            1
        )

        let noteOnly = try awaitResult("complete note-only review") { completion in
            service.completeReview(
                through: Date(timeIntervalSince1970: 10_020),
                completion: completion
            )
        }.get()
        XCTAssertTrue(noteOnly.snapshot.blocks.isEmpty)
        XCTAssertEqual(noteOnly.snapshot.notes.map(\.text), [
            "Offline planning",
            "Decision without tracked activity"
        ])
        XCTAssertEqual(noteOnly.snapshot.snapshot.rangeStart, 9_990)
        XCTAssertEqual(noteOnly.snapshot.snapshot.checkpointAfter, 10_020)
        XCTAssertEqual(noteOnly.snapshot.snapshot.notesCaptureVersion, 1)
    }

    func testReviewCompletionRejectsActivityPersistedAfterPreviewWithoutAdvancingCheckpoint() throws {
        let db = makeTestDatabase("review-completion-late-activity")
        _ = try insertTestActivity(
            db: db,
            start: 10_100,
            end: 10_130,
            appName: "Safari",
            bundleId: "com.apple.Safari"
        )
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore()
        )
        let projection = WorkBlockProjectionService.makeTestInstance(database: db)
        let service = ReviewCompletionService.makeTestInstance(
            activityTracker: tracker,
            projection: projection,
            database: db
        )
        let cutoff: Int64 = 10_200

        _ = try awaitResult("project initial review preview") { completion in
            projection.refreshNow(through: cutoff, completion: completion)
        }.get()
        let reviewedInbox = try awaitResult("fetch initial review preview") { completion in
            db.fetchReviewInbox(through: cutoff, completion: completion)
        }.get()
        XCTAssertEqual(reviewedInbox.blocks.count, 1)

        _ = try insertTestActivity(
            db: db,
            start: 10_150,
            end: 10_180,
            appName: "Mail",
            bundleId: "com.apple.mail"
        )

        let result = awaitResult("reject review after late activity") { completion in
            service.completeReview(reviewedInbox: reviewedInbox, completion: completion)
        }
        XCTAssertThrowsError(try result.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .reviewInboxChanged)
        }

        let checkpoint = try awaitResult("fetch checkpoint after changed review") { completion in
            db.latestReviewCheckpoint(completion: completion)
        }.get()
        XCTAssertNil(checkpoint)
        let snapshots = try awaitResult("fetch snapshots after changed review") { completion in
            db.fetchReviewSnapshots(completion: completion)
        }.get()
        XCTAssertTrue(snapshots.isEmpty)

        let refreshedInbox = try awaitResult("fetch refreshed review with late activity") { completion in
            db.fetchReviewInbox(through: cutoff, completion: completion)
        }.get()
        XCTAssertNotEqual(refreshedInbox, reviewedInbox)
        XCTAssertGreaterThan(refreshedInbox.blocks.count, reviewedInbox.blocks.count)
        XCTAssertTrue(refreshedInbox.blocks.contains { $0.primaryAppName == "Mail" })
    }

    func testReviewCompletionRejectsConcurrentDuplicateRequest() {
        let db = makeTestDatabase("review-completion-concurrent")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 0)
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore()
        )
        let projection = WorkBlockProjectionService.makeTestInstance(database: db)
        let service = ReviewCompletionService.makeTestInstance(
            activityTracker: tracker,
            projection: projection,
            database: db
        )
        let recorded = expectation(
            forNotification: ActivityTracker.didRecordSessionNotification,
            object: nil
        )
        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 11_000,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        )
        wait(for: [recorded], timeout: 5)

        let firstFinished = expectation(description: "first cutoff review finishes")
        let duplicateFinished = expectation(description: "duplicate cutoff review is rejected")
        var firstResult: Result<ReviewCompletionResult, Error>?
        var duplicateResult: Result<ReviewCompletionResult, Error>?
        let cutoff = Date(timeIntervalSince1970: 11_060)
        service.completeReview(through: cutoff) { result in
            firstResult = result
            firstFinished.fulfill()
        }
        service.completeReview(through: cutoff) { result in
            duplicateResult = result
            duplicateFinished.fulfill()
        }
        wait(for: [firstFinished, duplicateFinished], timeout: 5)

        XCTAssertNoThrow(try XCTUnwrap(firstResult).get())
        XCTAssertThrowsError(try XCTUnwrap(duplicateResult).get()) { error in
            XCTAssertEqual(error as? ReviewCompletionError, .completionAlreadyInProgress)
        }
    }

    func testReplayIdleEnterExit() throws {
        let db = makeTestDatabase("idle")
        let events = try loadFixture("idle_enter_exit")
        insertRawEvents(events, into: db)
        _ = rebuild(db: db, rangeStart: 2000, rangeEnd: 2500)
        let rows = fetchActivities(db: db, rangeStart: 2000, rangeEnd: 2500)
        let idleRows = rows.filter { $0.isIdle }
        XCTAssertEqual(idleRows.count, 1)
        XCTAssertEqual(idleRows.first?.startTime, 2300)
        XCTAssertEqual(idleRows.first?.endTime, 2400)
    }

    func testReplayRapidSwitchingDropsShortSegments() throws {
        let db = makeTestDatabase("rapid")
        let events = try loadFixture("rapid_switching")
        insertRawEvents(events, into: db)
        let summary = rebuild(db: db, rangeStart: 4000, rangeEnd: 4010)
        XCTAssertGreaterThan(summary.droppedCount, 0)
    }

    func testCrossMidnightClipping() throws {
        let db = makeTestDatabase("cross")
        let events = try loadFixture("cross_midnight")
        insertRawEvents(events, into: db)
        _ = rebuild(db: db, rangeStart: 86400, rangeEnd: 90000)
        let rows = fetchActivities(db: db, rangeStart: 86400, rangeEnd: 90000)
        let safari = rows.first { $0.appName == "Safari" }
        XCTAssertEqual(safari?.startTime, 86400)
        XCTAssertEqual(safari?.endTime, 86500)
    }

    func testMarkerSpanToggle() {
        let db = makeTestDatabase("marker-span-toggle")
        let service = MarkerSpanService.makeTestInstance(database: db)

        let startExpectation = XCTestExpectation(description: "toggle start")
        service.toggle(text: "Focus", at: Date(timeIntervalSince1970: 1000)) { result in
            if case .failure(let error) = result {
                XCTFail("Toggle start failed: \(error)")
            }
            startExpectation.fulfill()
        }
        wait(for: [startExpectation], timeout: 5)

        var open = fetchOpenMarkerSpans(db: db)
        XCTAssertEqual(open.count, 1)
        XCTAssertEqual(open.first?.text, "Focus")

        let endExpectation = XCTestExpectation(description: "toggle end")
        service.toggle(text: "Focus", at: Date(timeIntervalSince1970: 1060)) { result in
            if case .failure(let error) = result {
                XCTFail("Toggle end failed: \(error)")
            }
            endExpectation.fulfill()
        }
        wait(for: [endExpectation], timeout: 5)

        open = fetchOpenMarkerSpans(db: db)
        XCTAssertTrue(open.isEmpty)

        let spans = fetchMarkerSpans(db: db, rangeStart: 900, rangeEnd: 1100)
        XCTAssertEqual(spans.count, 1)
        XCTAssertEqual(spans.first?.startTime, 1000)
        XCTAssertEqual(spans.first?.endTime, 1060)
    }

    func testMarkerSpanStartStop() {
        let db = makeTestDatabase("marker-span-start-stop")
        let service = MarkerSpanService.makeTestInstance(database: db)

        let startExpectation = XCTestExpectation(description: "start span")
        service.start(text: "Study", at: Date(timeIntervalSince1970: 2000)) { result in
            if case .failure(let error) = result {
                XCTFail("Start span failed: \(error)")
            }
            startExpectation.fulfill()
        }
        wait(for: [startExpectation], timeout: 5)

        let startAgainExpectation = XCTestExpectation(description: "start span again")
        service.start(text: "Study", at: Date(timeIntervalSince1970: 2010)) { result in
            if case .failure(let error) = result {
                XCTFail("Start span again failed: \(error)")
            }
            startAgainExpectation.fulfill()
        }
        wait(for: [startAgainExpectation], timeout: 5)

        var open = fetchOpenMarkerSpans(db: db)
        XCTAssertEqual(open.count, 1)

        let stopExpectation = XCTestExpectation(description: "stop span")
        service.stop(text: "Study", at: Date(timeIntervalSince1970: 2100)) { result in
            if case .failure(let error) = result {
                XCTFail("Stop span failed: \(error)")
            }
            stopExpectation.fulfill()
        }
        wait(for: [stopExpectation], timeout: 5)

        open = fetchOpenMarkerSpans(db: db)
        XCTAssertTrue(open.isEmpty)
    }

    func testQuickMarkerMenuCreatesPointMarkerWithExactTimestamp() {
        let db = makeTestDatabase("quick-marker-menu-point")
        let service = QuickMarkerService.makeTestInstance(database: db)
        let expectedTimestamp: Int64 = 10_000

        let expectation = XCTestExpectation(description: "create menu point marker")
        service.createPointFromMenu(text: "Menu Marker", at: Date(timeIntervalSince1970: TimeInterval(expectedTimestamp))) { result in
            switch result {
            case .success(let actualTimestamp):
                XCTAssertEqual(actualTimestamp, expectedTimestamp)
            case .failure(let error):
                XCTFail("Menu point marker failed: \(error)")
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)

        let markers = fetchMarkers(db: db, rangeStart: expectedTimestamp, rangeEnd: expectedTimestamp + 1)
        XCTAssertEqual(markers.count, 1)
        XCTAssertEqual(markers.first?.timestamp, expectedTimestamp)
        XCTAssertEqual(markers.first?.text, "Menu Marker")
    }

    func testQuickMarkerHotkeyCreatesPointMarkerWithExactTimestamp() {
        let db = makeTestDatabase("quick-marker-hotkey-point")
        let service = QuickMarkerService.makeTestInstance(database: db)
        let expectedTimestamp: Int64 = 11_000

        let expectation = XCTestExpectation(description: "create hotkey point marker")
        service.createPointFromHotkey(text: "Hotkey Marker", at: Date(timeIntervalSince1970: TimeInterval(expectedTimestamp))) { result in
            switch result {
            case .success(let actualTimestamp):
                XCTAssertEqual(actualTimestamp, expectedTimestamp)
            case .failure(let error):
                XCTFail("Hotkey point marker failed: \(error)")
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)

        let markers = fetchMarkers(db: db, rangeStart: expectedTimestamp, rangeEnd: expectedTimestamp + 1)
        XCTAssertEqual(markers.count, 1)
        XCTAssertEqual(markers.first?.timestamp, expectedTimestamp)
        XCTAssertEqual(markers.first?.text, "Hotkey Marker")
    }

    func testQuickMarkerIntervalStartStopCreatesBoundedInterval() {
        let db = makeTestDatabase("quick-marker-interval")
        let service = QuickMarkerService.makeTestInstance(database: db)
        let startTime: Int64 = 20_000
        let endTime: Int64 = 20_900

        let startExpectation = XCTestExpectation(description: "start interval marker")
        service.submitInterval(
            text: "Deep Focus",
            at: Date(timeIntervalSince1970: TimeInterval(startTime)),
            action: .start
        ) { result in
            if case .failure(let error) = result {
                XCTFail("Start interval marker failed: \(error)")
            }
            startExpectation.fulfill()
        }
        wait(for: [startExpectation], timeout: 5)

        let stopExpectation = XCTestExpectation(description: "stop interval marker")
        service.submitInterval(
            text: "Deep Focus",
            at: Date(timeIntervalSince1970: TimeInterval(endTime)),
            action: .stop
        ) { result in
            if case .failure(let error) = result {
                XCTFail("Stop interval marker failed: \(error)")
            }
            stopExpectation.fulfill()
        }
        wait(for: [stopExpectation], timeout: 5)

        let openSpans = fetchOpenMarkerSpans(db: db)
        XCTAssertTrue(openSpans.isEmpty)

        let spans = fetchMarkerSpans(db: db, rangeStart: startTime - 1, rangeEnd: endTime + 1)
        XCTAssertEqual(spans.count, 1)
        XCTAssertEqual(spans.first?.text, "Deep Focus")
        XCTAssertEqual(spans.first?.startTime, startTime)
        XCTAssertEqual(spans.first?.endTime, endTime)
    }

    func testQuickMarkerSubmitReturnsFeedbackOutcomes() {
        let db = makeTestDatabase("quick-marker-submit-outcomes")
        let service = QuickMarkerService.makeTestInstance(database: db)

        let pointExpectation = XCTestExpectation(description: "point outcome")
        service.submit(
            text: "Outcome Point",
            mode: .point,
            intervalAction: .toggle,
            at: Date(timeIntervalSince1970: 70_000),
            source: .hotkey
        ) { result in
            switch result {
            case .success(let outcome):
                XCTAssertEqual(outcome, .pointCreated)
            case .failure(let error):
                XCTFail("Point outcome failed: \(error)")
            }
            pointExpectation.fulfill()
        }
        wait(for: [pointExpectation], timeout: 5)

        let startExpectation = XCTestExpectation(description: "interval start outcome")
        service.submit(
            text: "Outcome Interval",
            mode: .interval,
            intervalAction: .start,
            at: Date(timeIntervalSince1970: 70_100),
            source: .hotkey
        ) { result in
            switch result {
            case .success(let outcome):
                XCTAssertEqual(outcome, .intervalStarted)
            case .failure(let error):
                XCTFail("Start outcome failed: \(error)")
            }
            startExpectation.fulfill()
        }
        wait(for: [startExpectation], timeout: 5)

        let stopExpectation = XCTestExpectation(description: "interval stop outcome")
        service.submitInterval(
            text: "Outcome Interval",
            at: Date(timeIntervalSince1970: 70_200),
            action: .stop
        ) { result in
            switch result {
            case .success(let outcome):
                XCTAssertEqual(outcome, .intervalStopped)
            case .failure(let error):
                XCTFail("Stop outcome failed: \(error)")
            }
            stopExpectation.fulfill()
        }
        wait(for: [stopExpectation], timeout: 5)
    }

    func testQuickMarkerSubmissionStateKeepsExactlyOneWriteInFlightAndUnlocksAfterFailure() throws {
        var state = QuickMarkerSubmissionState()
        let firstID = UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
        let retryID = UUID(uuidString: "00000000-0000-0000-0000-000000000102")!

        let first = try XCTUnwrap(state.begin(
            intent: .captureDraft,
            text: "Keep this draft",
            id: firstID
        ))
        XCTAssertTrue(state.isSubmitting)
        XCTAssertNil(state.begin(
            intent: .captureDraft,
            text: "Duplicate write",
            id: retryID
        ))

        XCTAssertTrue(state.fail(ticket: first))
        XCTAssertFalse(state.isSubmitting)
        XCTAssertNotNil(state.begin(
            intent: .captureDraft,
            text: "Keep this draft",
            id: retryID
        ))
    }

    func testQuickMarkerAuxiliaryStopPreservesDraftAndNeverClosesComposer() throws {
        var state = QuickMarkerSubmissionState()
        let ticket = try XCTUnwrap(state.begin(
            intent: .auxiliarySpanStop,
            text: "Deep focus",
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000201")!
        ))

        let effect = try XCTUnwrap(state.finish(
            ticket: ticket,
            outcome: .intervalStopped,
            currentDraft: "Unrelated quick note draft"
        ))

        XCTAssertFalse(effect.clearsDraft)
        XCTAssertFalse(effect.closesPresentation)
        XCTAssertTrue(effect.announcesMarkerChange)
        XCTAssertFalse(state.isSubmitting)
    }

    func testQuickMarkerNoChangeIsNeutralAndLateCompletionCannotCloseReopenedPanel() throws {
        var neutralState = QuickMarkerSubmissionState()
        let neutralTicket = try XCTUnwrap(neutralState.begin(
            intent: .captureDraft,
            text: "Already running",
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000301")!
        ))
        let neutralEffect = try XCTUnwrap(neutralState.finish(
            ticket: neutralTicket,
            outcome: .noChange,
            currentDraft: "Already running"
        ))
        XCTAssertFalse(neutralEffect.clearsDraft)
        XCTAssertFalse(neutralEffect.closesPresentation)
        XCTAssertFalse(neutralEffect.announcesMarkerChange)

        var reopenedState = QuickMarkerSubmissionState()
        let lateTicket = try XCTUnwrap(reopenedState.begin(
            intent: .captureDraft,
            text: "First presentation",
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000302")!
        ))
        reopenedState.advancePresentation()
        let lateEffect = try XCTUnwrap(reopenedState.finish(
            ticket: lateTicket,
            outcome: .pointCreated,
            currentDraft: "Replacement draft"
        ))
        XCTAssertFalse(lateEffect.clearsDraft)
        XCTAssertFalse(lateEffect.closesPresentation)
        XCTAssertTrue(lateEffect.announcesMarkerChange)
    }

    func testQuickMarkerRecentSuggestionsPreferCurrentModeAndDeduplicate() {
        let noteFirst = QuickMarkerEntryView.orderedRecentSuggestions(
            notes: ["Decision shipped", "  Deep Focus  ", "Decision shipped"],
            focusBlocks: ["Deep Focus", "Study Block", ""],
            mode: .point,
            limit: 4
        )

        XCTAssertEqual(
            noteFirst,
            [
                QuickMarkerSuggestion(kind: .note, text: "Decision shipped"),
                QuickMarkerSuggestion(kind: .note, text: "Deep Focus"),
                QuickMarkerSuggestion(kind: .focusBlock, text: "Study Block")
            ]
        )

        let focusFirst = QuickMarkerEntryView.orderedRecentSuggestions(
            notes: ["Decision shipped", "Deep Focus"],
            focusBlocks: ["Deep Focus", "Study Block", "Planning"],
            mode: .interval,
            limit: 2
        )

        XCTAssertEqual(
            focusFirst,
            [
                QuickMarkerSuggestion(kind: .focusBlock, text: "Deep Focus"),
                QuickMarkerSuggestion(kind: .focusBlock, text: "Study Block")
            ]
        )
    }

    func testQuickMarkerPersistsAndReloadsFromRepository() {
        let url = makeTempDatabaseURL("quick-marker-reload")
        let writer = DatabaseService.makeTestInstance(databaseURL: url)
        let writerService = QuickMarkerService.makeTestInstance(database: writer)
        let expectedTimestamp: Int64 = 30_000

        let writeExpectation = XCTestExpectation(description: "persist marker")
        writerService.createPointFromMenu(
            text: "Persisted Marker",
            at: Date(timeIntervalSince1970: TimeInterval(expectedTimestamp))
        ) { result in
            if case .failure(let error) = result {
                XCTFail("Persist marker failed: \(error)")
            }
            writeExpectation.fulfill()
        }
        wait(for: [writeExpectation], timeout: 5)

        let reader = DatabaseService.makeTestInstance(databaseURL: url)
        let markers = fetchMarkers(db: reader, rangeStart: expectedTimestamp, rangeEnd: expectedTimestamp + 1)
        XCTAssertEqual(markers.count, 1)
        XCTAssertEqual(markers.first?.text, "Persisted Marker")
        XCTAssertEqual(markers.first?.timestamp, expectedTimestamp)
    }

    func testTimelineProjectionIncludesNewQuickMarker() {
        let db = makeTestDatabase("quick-marker-timeline")
        let service = QuickMarkerService.makeTestInstance(database: db)
        let markerTimestamp: Int64 = 40_000
        let spanStart: Int64 = 40_100
        let spanEnd: Int64 = 40_160

        let pointExpectation = XCTestExpectation(description: "create point marker")
        service.createPointFromHotkey(
            text: "Projection Point",
            at: Date(timeIntervalSince1970: TimeInterval(markerTimestamp))
        ) { result in
            if case .failure(let error) = result {
                XCTFail("Point marker failed: \(error)")
            }
            pointExpectation.fulfill()
        }
        wait(for: [pointExpectation], timeout: 5)

        let startExpectation = XCTestExpectation(description: "start projection span")
        service.submitInterval(
            text: "Projection Span",
            at: Date(timeIntervalSince1970: TimeInterval(spanStart)),
            action: .start
        ) { result in
            if case .failure(let error) = result {
                XCTFail("Span start failed: \(error)")
            }
            startExpectation.fulfill()
        }
        wait(for: [startExpectation], timeout: 5)

        let stopExpectation = XCTestExpectation(description: "stop projection span")
        service.submitInterval(
            text: "Projection Span",
            at: Date(timeIntervalSince1970: TimeInterval(spanEnd)),
            action: .stop
        ) { result in
            if case .failure(let error) = result {
                XCTFail("Span stop failed: \(error)")
            }
            stopExpectation.fulfill()
        }
        wait(for: [stopExpectation], timeout: 5)

        let items = fetchTimelineItems(db: db, rangeStart: markerTimestamp - 1, rangeEnd: spanEnd + 1)

        let markerFound = items.contains { item in
            guard case .marker(let marker) = item else { return false }
            return marker.text == "Projection Point" && marker.timestamp == markerTimestamp
        }
        XCTAssertTrue(markerFound)

        let spanFound = items.contains { item in
            guard case .markerSpan(let span) = item else { return false }
            return span.text == "Projection Span" && span.startTime == spanStart && span.endTime == spanEnd
        }
        XCTAssertTrue(spanFound)
    }

    func testDeletingQuickMarkerRemovesItFromPersistenceAndTimelineMapping() {
        let db = makeTestDatabase("quick-marker-delete")
        let service = QuickMarkerService.makeTestInstance(database: db)
        let markerTimestamp: Int64 = 50_000

        let createExpectation = XCTestExpectation(description: "create marker before delete")
        service.submit(
            text: "Delete Me",
            mode: .point,
            intervalAction: .toggle,
            at: Date(timeIntervalSince1970: TimeInterval(markerTimestamp)),
            source: .menu
        ) { result in
            if case .failure(let error) = result {
                XCTFail("Create marker before delete failed: \(error)")
            }
            createExpectation.fulfill()
        }
        wait(for: [createExpectation], timeout: 5)

        let markersBefore = fetchMarkers(db: db, rangeStart: markerTimestamp, rangeEnd: markerTimestamp + 1)
        XCTAssertEqual(markersBefore.count, 1)
        guard let markerId = markersBefore.first?.id else {
            XCTFail("Expected marker id before delete")
            return
        }

        let timelineBefore = fetchTimelineItems(db: db, rangeStart: markerTimestamp - 1, rangeEnd: markerTimestamp + 1)
        let markerFoundBeforeDelete = timelineBefore.contains { item in
            guard case .marker(let marker) = item else { return false }
            return marker.id == markerId
        }
        XCTAssertTrue(markerFoundBeforeDelete)

        deleteMarker(db: db, id: markerId)

        let markersAfter = fetchMarkers(db: db, rangeStart: markerTimestamp, rangeEnd: markerTimestamp + 1)
        XCTAssertTrue(markersAfter.isEmpty)

        let timelineAfter = fetchTimelineItems(db: db, rangeStart: markerTimestamp - 1, rangeEnd: markerTimestamp + 1)
        let markerFoundAfterDelete = timelineAfter.contains { item in
            guard case .marker(let marker) = item else { return false }
            return marker.id == markerId
        }
        XCTAssertFalse(markerFoundAfterDelete)
    }

    func testTaggingEnginePriority() {
        let rules = [
            RuleRow(
                id: 1,
                name: "Name rule",
                enabled: true,
                matchBundleId: nil,
                matchAppName: "Xcode",
                matchWindowTitle: nil,
                matchMode: .equals,
                tagId: 100,
                priority: 1
            ),
            RuleRow(
                id: 2,
                name: "Bundle rule",
                enabled: true,
                matchBundleId: "com.apple.dt.Xcode",
                matchAppName: nil,
                matchWindowTitle: nil,
                matchMode: .equals,
                tagId: 200,
                priority: 1
            )
        ]
        let activity = TaggingEngine.ActivityDescriptor(bundleId: "com.apple.dt.Xcode", appName: "Xcode", windowTitle: nil)
        let result = TaggingEngine.evaluate(activity: activity, rules: rules)
        XCTAssertEqual(result.ruleTagId, 200)
        XCTAssertTrue(result.ruleMatched)

        let reversedResult = TaggingEngine.evaluate(activity: activity, rules: Array(rules.reversed()))
        XCTAssertEqual(reversedResult.ruleTagId, 200)
    }

    func testRecomputeTagsPreservesOverride() {
        let db = makeTestDatabase("tagging")
        let tagExpectation = XCTestExpectation(description: "insert tags")
        var codingId: Int64 = 0
        var writingId: Int64 = 0
        db.insertTag(name: "Coding", color: "#4A90E2") { result in
            if case .success(let id) = result { codingId = id }
            db.insertTag(name: "Writing", color: "#D0021B") { result in
                if case .success(let id) = result { writingId = id }
                tagExpectation.fulfill()
            }
        }
        wait(for: [tagExpectation], timeout: 5)

        let ruleExpectation = XCTestExpectation(description: "insert rule")
        db.insertRule(
            name: "Xcode rule",
            enabled: true,
            matchAppName: "Xcode",
            matchWindowTitle: nil,
            matchMode: .equals,
            tagId: codingId,
            priority: 10
        ) { _ in
            ruleExpectation.fulfill()
        }
        wait(for: [ruleExpectation], timeout: 5)

        let insertExpectation = XCTestExpectation(description: "insert activity")
        db.insertActivity(
            start: 6000,
            end: 6100,
            appName: "Xcode",
            windowTitle: nil,
            isIdle: false,
            tagId: nil,
            bundleId: "com.apple.dt.Xcode"
        ) { _ in
            insertExpectation.fulfill()
        }
        wait(for: [insertExpectation], timeout: 5)

        let recomputeExpectation = XCTestExpectation(description: "recompute tags")
        db.recomputeTags(rangeStart: 5900, rangeEnd: 6200) { _ in
            recomputeExpectation.fulfill()
        }
        wait(for: [recomputeExpectation], timeout: 5)

        var rows = fetchActivities(db: db, rangeStart: 5900, rangeEnd: 6200)
        let activityId = rows.first?.id ?? 0
        XCTAssertEqual(rows.first?.effectiveTagId, codingId)

        let overrideExpectation = XCTestExpectation(description: "override tag")
        db.setUserTagOverride(activityId: activityId, tagId: writingId) { _ in
            overrideExpectation.fulfill()
        }
        wait(for: [overrideExpectation], timeout: 5)

        let recomputeExpectation2 = XCTestExpectation(description: "recompute tags again")
        db.recomputeTags(rangeStart: 5900, rangeEnd: 6200) { _ in
            recomputeExpectation2.fulfill()
        }
        wait(for: [recomputeExpectation2], timeout: 5)

        rows = fetchActivities(db: db, rangeStart: 5900, rangeEnd: 6200)
        XCTAssertEqual(rows.first?.userTagOverrideId, writingId)
        XCTAssertEqual(rows.first?.effectiveTagId, writingId)
    }

    func testAppMappingClassificationUpdateIsAtomicAndRejectsMissingTags() throws {
        let db = makeTestDatabase("app-mapping-classification")
        let bundleID = "com.chronicle.tests.classification"

        _ = try awaitResult("create app mapping classification fixture") { completion in
            db.resolveTagForAppMapping(
                bundleId: bundleID,
                appName: "Classification Fixture",
                completion: completion
            )
        }.get()

        let original = try XCTUnwrap(
            try awaitResult("fetch original app mapping classification") { completion in
                db.fetchAppMappings(completion: completion)
            }.get().first { $0.bundleId == bundleID }
        )
        XCTAssertNil(original.tagId)
        XCTAssertEqual(original.taggingMode, .auto)

        let invalidUpdate = awaitResult("reject missing app mapping tag") { completion in
            db.updateAppMappingClassification(
                id: original.id,
                tagId: Int64.max,
                mode: .manualOnly,
                completion: completion
            )
        }
        XCTAssertThrowsError(try invalidUpdate.get())

        let afterRejectedUpdate = try XCTUnwrap(
            try awaitResult("fetch rejected app mapping classification") { completion in
                db.fetchAppMappings(completion: completion)
            }.get().first { $0.id == original.id }
        )
        XCTAssertNil(afterRejectedUpdate.tagId)
        XCTAssertEqual(afterRejectedUpdate.taggingMode, .auto)

        let missingMappingUpdate = awaitResult("reject missing app mapping") { completion in
            db.updateAppMappingClassification(
                id: Int64.max,
                tagId: nil,
                mode: .manualOnly,
                completion: completion
            )
        }
        XCTAssertThrowsError(try missingMappingUpdate.get())

        let categoryID = try awaitResult("insert app mapping category") { completion in
            db.insertTag(name: "Classification Test", color: "#4A90E2", completion: completion)
        }.get()
        try awaitResult("update app mapping classification") { completion in
            db.updateAppMappingClassification(
                id: original.id,
                tagId: categoryID,
                mode: .manualOnly,
                completion: completion
            )
        }.get()

        let updated = try XCTUnwrap(
            try awaitResult("fetch updated app mapping classification") { completion in
                db.fetchAppMappings(completion: completion)
            }.get().first { $0.id == original.id }
        )
        XCTAssertEqual(updated.tagId, categoryID)
        XCTAssertEqual(updated.taggingMode, .manualOnly)
    }

    func testAggregationSummaryAndTopApps() {
        let db = makeTestDatabase("aggregation")
        let expectation = XCTestExpectation(description: "insert activities")
        let group = DispatchGroup()
        group.enter()
        db.insertActivity(start: 7000, end: 7010, appName: "Safari", windowTitle: nil, isIdle: false, tagId: nil, bundleId: "com.apple.Safari") { _ in
            group.leave()
        }
        group.enter()
        db.insertActivity(start: 7010, end: 7030, appName: "Idle", windowTitle: nil, isIdle: true, tagId: nil, bundleId: nil) { _ in
            group.leave()
        }
        group.notify(queue: .main) { expectation.fulfill() }
        wait(for: [expectation], timeout: 5)

        let aggregator = AggregationService.makeTestInstance(database: db)
        let summaryExpectation = XCTestExpectation(description: "summary")
        var summary: AggregationSummary?
        aggregator.computeSummary(rangeStart: 7000, rangeEnd: 7040, filters: .default) { result in
            if case .success(let value) = result { summary = value }
            summaryExpectation.fulfill()
        }
        wait(for: [summaryExpectation], timeout: 5)
        XCTAssertEqual(summary?.totalSeconds, 30)
        XCTAssertEqual(summary?.idleSeconds, 20)
        XCTAssertEqual(summary?.activeSeconds, 10)
        XCTAssertEqual(summary?.activeSeconds, (summary?.totalSeconds ?? 0) - (summary?.idleSeconds ?? 0))

        let topAppsExpectation = XCTestExpectation(description: "top apps")
        var topApps: [TopItem] = []
        aggregator.computeTopApps(rangeStart: 7000, rangeEnd: 7040, filters: .default, limit: 5, includeIdle: false) { result in
            if case .success(let items) = result { topApps = items }
            topAppsExpectation.fulfill()
        }
        wait(for: [topAppsExpectation], timeout: 5)
        XCTAssertTrue(topApps.allSatisfy { $0.name != "Idle" })
    }

    func testPopoverCanChainSummaryTagsAndAppsAcrossColdAndWarmCaches() throws {
        let db = makeTestDatabase("popover-chained-summary")
        _ = try awaitResult("insert popover fixture") { done in
            db.insertActivity(start: 1_000, end: 1_060, appName: "Reader", windowTitle: nil,
                              isIdle: false, tagId: nil, completion: done)
        }.get()
        let service = AggregationService.makeTestInstance(database: db)
        // Each callback immediately asks for the next value, just as the popover
        // does for a nonempty day. Do not hop queues between the reads here.
        for pass in 1...2 {
            let finished = expectation(description: "chained popover reads \(pass)")
            service.computeSummary(rangeStart: 1_000, rangeEnd: 1_100, filters: .default) { current in
                XCTAssertEqual(try? current.get().activeSeconds, 60)
                service.computeSummary(rangeStart: 900, rangeEnd: 1_000, filters: .default) { previous in
                    XCTAssertEqual(try? previous.get().activeSeconds, 0)
                    service.computeTopTags(rangeStart: 1_000, rangeEnd: 1_100, filters: .default,
                                           limit: 5, includeIdle: false) { tags in
                        XCTAssertEqual(try? tags.get().first?.durationSeconds, 60)
                        service.computeTopApps(rangeStart: 1_000, rangeEnd: 1_100, filters: .default,
                                               limit: 1, includeIdle: false) { apps in
                            XCTAssertEqual(try? apps.get().first?.name, "Reader")
                            service.computeSummary(rangeStart: 1_000, rangeEnd: 1_100, filters: .default) { cached in
                                XCTAssertEqual(try? cached.get(), try? current.get())
                                finished.fulfill()
                            }
                        }
                    }
                }
            }
            wait(for: [finished], timeout: 5)
        }
    }

    func testAggregationCacheSupportsConcurrentReadsAndInvalidation() {
        let db = makeTestDatabase("aggregation-concurrency")
        let inserted = expectation(description: "insert activity for concurrent aggregation")
        db.insertActivity(
            start: 10_000,
            end: 10_120,
            appName: "Safari",
            windowTitle: nil,
            isIdle: false,
            tagId: nil,
            bundleId: "com.apple.Safari"
        ) { _ in
            inserted.fulfill()
        }
        wait(for: [inserted], timeout: 5)

        let aggregator = AggregationService.makeTestInstance(database: db)
        let completed = expectation(description: "concurrent aggregations complete")
        completed.expectedFulfillmentCount = 40
        for index in 0..<40 {
            DispatchQueue.global(qos: .userInitiated).async {
                if index.isMultiple(of: 2) {
                    aggregator.computeSummary(
                        rangeStart: 9_999,
                        rangeEnd: 10_121,
                        filters: .default
                    ) { _ in completed.fulfill() }
                } else {
                    aggregator.computeTopApps(
                        rangeStart: 9_999,
                        rangeEnd: 10_121,
                        filters: .default,
                        limit: 5,
                        includeIdle: false
                    ) { _ in completed.fulfill() }
                }
                aggregator.recordDatabaseChange(rangeStart: 10_000, rangeEnd: 10_120)
            }
        }
        wait(for: [completed], timeout: 10)
    }

    func testWeeklyBucketsCarryTimelineDrilldownFilters() throws {
        let db = makeTestDatabase("weekly-drilldown")
        let tags = fetchTags(db: db)
        let tag = try XCTUnwrap(tags.first)

        var calendar = Calendar.current
        calendar.timeZone = .current
        let anchorDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 5, day: 20, hour: 12)))
        let weekStart = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: anchorDate)?.start)
        let base = Int64(weekStart.timeIntervalSince1970) + 9 * 60 * 60
        let untaggedAppName = "Chronicle Test Unmapped"
        let taggedAppName = "Chronicle Test Tagged"

        let insertExpectation = XCTestExpectation(description: "insert weekly drilldown activities")
        let group = DispatchGroup()
        group.enter()
        db.insertActivity(
            start: base,
            end: base + 900,
            appName: untaggedAppName,
            windowTitle: nil,
            isIdle: false,
            tagId: nil,
            bundleId: "com.chronicle.tests.unmapped"
        ) { _ in
            group.leave()
        }
        group.enter()
        db.insertActivity(
            start: base + 1_200,
            end: base + 2_400,
            appName: taggedAppName,
            windowTitle: nil,
            isIdle: false,
            tagId: tag.id,
            bundleId: "com.chronicle.tests.tagged"
        ) { _ in
            group.leave()
        }
        group.notify(queue: .main) {
            insertExpectation.fulfill()
        }
        wait(for: [insertExpectation], timeout: 5)

        let aggregator = AggregationService.makeTestInstance(database: db)
        let appRows = computeWeeklyBuckets(aggregator: aggregator, weekStart: weekStart, mode: .apps)
        let untaggedAppRow = try XCTUnwrap(appRows.first { $0.title == untaggedAppName })
        XCTAssertEqual(untaggedAppRow.timelineAppFilterName, untaggedAppName)
        XCTAssertNil(untaggedAppRow.timelineTagFilterId)

        let tagRows = computeWeeklyBuckets(aggregator: aggregator, weekStart: weekStart, mode: .tags)
        let taggedRow = try XCTUnwrap(tagRows.first { $0.timelineTagFilterId == tag.id })
        XCTAssertEqual(taggedRow.title, tag.name)
        XCTAssertNil(taggedRow.timelineAppFilterName)

        let untaggedRow = try XCTUnwrap(tagRows.first { $0.id == "tag-untagged" })
        XCTAssertEqual(untaggedRow.timelineTagFilterId, -2)
        XCTAssertNil(untaggedRow.timelineAppFilterName)
    }

    func testHealthCheckOnFreshDatabase() {
        let db = makeTestDatabase("health")
        let expectation = XCTestExpectation(description: "health check")
        var report: HealthCheckReport?
        db.runHealthChecks { result in
            if case .success(let value) = result {
                report = value
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
        XCTAssertNotNil(report)
        XCTAssertEqual(report?.issues.filter { $0.severity == .error }.count, 0)
        XCTAssertEqual(report?.metrics["today_raw_event_count"], "0")
        XCTAssertEqual(report?.metrics["today_activity_session_count"], "0")
    }

    func testHealthCheckDetectsPendingWorkBlockOverlapAndAllowsAdjacency() throws {
        let db = makeTestDatabase("health-pending-overlap")
        try db.openDatabaseIfNeeded()
        try db.execute(sql: """
        INSERT INTO WorkBlocks (
            start_time, end_time, source, algorithm_version, inferred_title,
            inferred_tag_id, primary_app_name, reviewed_snapshot_id, created_at, updated_at
        ) VALUES
            (100, 200, 'inferred', 'legacy-v1', 'First', NULL, NULL, NULL, 1, 1),
            (200, 250, 'inferred', 'legacy-v1', 'Second', NULL, NULL, NULL, 1, 1);

        INSERT INTO WorkBlockOverrides (
            work_block_id, user_title, user_start_time, user_end_time,
            tag_override_mode, user_tag_id, updated_at
        )
        SELECT id, NULL, 150, 250, 'inherit', NULL, 1
        FROM WorkBlocks
        WHERE inferred_title = 'Second';
        """)

        let overlapping = try db.runHealthChecksInternal()
        XCTAssertEqual(overlapping.metrics["pending_work_blocks_overlap"], "1")
        XCTAssertTrue(overlapping.issues.contains {
            $0.severity == .error && $0.message == "Pending work blocks overlap: 1"
        })

        try db.execute(sql: """
        UPDATE WorkBlockOverrides
        SET user_start_time = 200
        WHERE work_block_id = (
            SELECT id FROM WorkBlocks WHERE inferred_title = 'Second'
        );
        """)
        let adjacent = try db.runHealthChecksInternal()
        XCTAssertEqual(adjacent.metrics["pending_work_blocks_overlap"], "0")
        XCTAssertFalse(adjacent.issues.contains {
            $0.message.lowercased().contains("pending work blocks overlap")
        })

        try db.execute(sql: """
        UPDATE WorkBlockOverrides
        SET user_start_time = 150
        WHERE work_block_id = (
            SELECT id FROM WorkBlocks WHERE inferred_title = 'Second'
        );
        INSERT INTO ReviewSnapshots (
            range_start, range_end, completed_at, overall_note, checkpoint_after
        ) VALUES (1, 300, 300, NULL, 300);
        """)
        let orphaned = try db.runHealthChecksInternal()
        XCTAssertEqual(orphaned.metrics["pending_work_blocks_overlap"], "0")
        XCTAssertEqual(orphaned.metrics["pending_work_blocks_before_checkpoint"], "2")
        XCTAssertNoThrow(try db.validatePendingWorkBlockIntervalsInternal())
        _ = try awaitResult("insert mutable block after orphaned legacy overlap") { completion in
            db.createManualWorkBlock(
                startTime: 300,
                endTime: 350,
                title: "Current mutable work",
                completion: completion
            )
        }.get()
    }

    func testHealthCheckReportsTodayCaptureReceiptCounts() {
        let db = makeTestDatabase("health-capture-receipt")
        let now = Int64(Date().timeIntervalSince1970)
        let rawEventExpectation = XCTestExpectation(description: "today raw event")
        let activityExpectation = XCTestExpectation(description: "today activity")

        db.insertRawEvent(
            RawEvent(
                id: nil,
                timestamp: now,
                type: .appActivated,
                bundleId: "com.example.receipt",
                appName: "Receipt",
                windowTitle: nil,
                payload: nil
            )
        ) { result in
            if case .failure(let error) = result {
                XCTFail("Raw-event insert failed: \(error)")
            }
            rawEventExpectation.fulfill()
        }
        wait(for: [rawEventExpectation], timeout: 5)

        db.insertActivity(
            start: now - 60,
            end: now,
            appName: "Receipt",
            windowTitle: nil,
            isIdle: false,
            tagId: nil,
            bundleId: "com.example.receipt"
        ) { result in
            if case .failure(let error) = result {
                XCTFail("Activity insert failed: \(error)")
            }
            activityExpectation.fulfill()
        }
        wait(for: [activityExpectation], timeout: 5)

        let healthExpectation = XCTestExpectation(description: "capture receipt health metrics")
        var report: HealthCheckReport?
        db.runHealthChecks { result in
            if case .success(let value) = result {
                report = value
            }
            healthExpectation.fulfill()
        }
        wait(for: [healthExpectation], timeout: 5)

        XCTAssertEqual(report?.metrics["today_raw_event_count"], "1")
        XCTAssertEqual(report?.metrics["today_activity_session_count"], "1")
    }

    func testRawEventInsertUpdatesCaptureDeliveryMetrics() {
        // A shared rolling window may already be full after a large replay.
        let monitor = RuntimePerformanceMonitor.makeTestInstance()
        let db = DatabaseService.makeTestInstance(
            databaseURL: makeTempDatabaseURL("capture-delivery-metrics"),
            rawEventWriteFailureCount: 1,
            runtimePerformanceMonitor: monitor
        )
        let failedExpectation = XCTestExpectation(description: "one-shot raw event failure")
        let retryExpectation = XCTestExpectation(description: "raw event retry")
        var firstWriteFailed = false
        var retryInserted = false

        db.insertRawEvent(
            RawEvent(
                id: nil,
                timestamp: 1_700_000_000,
                type: .appActivated,
                bundleId: "com.example.metrics",
                appName: "Metrics",
                windowTitle: nil,
                payload: nil
            )
        ) { result in
            if case .failure = result {
                firstWriteFailed = true
            }
            failedExpectation.fulfill()
        }

        wait(for: [failedExpectation], timeout: 5)
        db.insertRawEvent(
            RawEvent(
                id: nil,
                timestamp: 1_700_000_001,
                type: .appActivated,
                bundleId: "com.example.metrics",
                appName: "Metrics",
                windowTitle: nil,
                payload: nil
            )
        ) { result in
            if case .success = result {
                retryInserted = true
            }
            retryExpectation.fulfill()
        }
        wait(for: [retryExpectation], timeout: 5)
        let measured = monitor.currentSnapshot()
        XCTAssertTrue(firstWriteFailed)
        XCTAssertTrue(retryInserted, "The deterministic failure seam must be one-shot.")
        XCTAssertEqual(measured.captureWriteSampleCount, 2)
        XCTAssertEqual(measured.captureWriteFailureCount, 1)
        XCTAssertGreaterThanOrEqual(measured.captureWriteLastLatencyMs, 0)
        XCTAssertEqual(measured.captureWriteBacklog, 0)

        let aggregation = monitor.beginAggregation()
        monitor.endAggregation(aggregation)
        let afterRefresh = monitor.currentSnapshot()
        XCTAssertEqual(afterRefresh.aggregationSampleCount, 1)
        XCTAssertEqual(afterRefresh.captureDeliveryFailureCount, 1)
    }

    func testHealthCheckAugmentsRuntimePerformanceMetrics() {
        let runtimePerformance = RuntimePerformanceSnapshot(
            dbWriteBacklog: 2,
            dbWriteLastLatencyMs: 40,
            dbWriteAverageLatencyMs: 30,
            dbWriteMaxLatencyMs: 60,
            dbWriteSampleCount: 3,
            captureWriteBacklog: 0,
            captureWriteLastLatencyMs: 45,
            captureWriteAverageLatencyMs: 35,
            captureWriteMaxLatencyMs: 70,
            captureWriteSampleCount: 4,
            captureWriteFailureCount: 0,
            captureProjectionFailureCount: 0,
            aggregationBacklog: 1,
            aggregationLastLatencyMs: 80,
            aggregationAverageLatencyMs: 50,
            aggregationMaxLatencyMs: 90,
            aggregationSampleCount: 2
        )

        let report = HealthCheckService.augmentedReport(
            from: HealthCheckReport(checkedAt: Date(timeIntervalSince1970: 0), issues: [], metrics: [:]),
            runtimePerformance: runtimePerformance,
            normalizationAdjustments: (merged: 2, dropped: 1),
            shortcutStatus: .configured
        )

        XCTAssertEqual(report.metrics["runtime_db_write_backlog"], "2")
        XCTAssertEqual(report.metrics["runtime_db_write_average_latency_ms"], "30")
        XCTAssertEqual(report.metrics["runtime_capture_write_status"], "healthy")
        XCTAssertEqual(report.metrics["runtime_capture_write_sample_count"], "4")
        XCTAssertEqual(report.metrics["runtime_capture_write_failure_count"], "0")
        XCTAssertEqual(report.metrics["runtime_capture_projection_failure_count"], "0")
        XCTAssertEqual(report.metrics["runtime_capture_delivery_failure_count"], "0")
        XCTAssertEqual(report.metrics["runtime_aggregation_backlog"], "1")
        XCTAssertEqual(report.metrics["runtime_aggregation_average_latency_ms"], "50")
        XCTAssertEqual(report.metrics["today_normalization_merged_count"], "2")
        XCTAssertEqual(report.metrics["today_normalization_dropped_count"], "1")
        XCTAssertEqual(report.metrics["quick_capture_shortcut_status"], "configured")

        let shortcutWarningReport = HealthCheckService.augmentedReport(
            from: HealthCheckReport(checkedAt: Date(timeIntervalSince1970: 0), issues: [], metrics: [:]),
            runtimePerformance: runtimePerformance,
            normalizationAdjustments: (merged: 0, dropped: 0),
            shortcutStatus: .unavailable
        )
        XCTAssertTrue(
            shortcutWarningReport.issues.contains {
                $0.message == "Global Quick Note shortcut is unavailable."
            }
        )
    }

    func testRuntimeCaptureActivationWaitsForCompletedOnboarding() {
        XCTAssertFalse(RuntimeServiceActivationPolicy.shouldStartRuntime(
            archiveReady: false,
            runtimeServicesDisabled: false
        ))
        XCTAssertFalse(RuntimeServiceActivationPolicy.shouldStartRuntime(
            archiveReady: true,
            runtimeServicesDisabled: true
        ))
        XCTAssertTrue(RuntimeServiceActivationPolicy.shouldStartRuntime(
            archiveReady: true,
            runtimeServicesDisabled: false
        ))
        XCTAssertFalse(RuntimeServiceActivationPolicy.shouldStartActivityTracking(
            onboardingCompleted: false,
            runtimeServicesDisabled: false
        ))
        XCTAssertFalse(RuntimeServiceActivationPolicy.shouldStartActivityTracking(
            onboardingCompleted: true,
            runtimeServicesDisabled: true
        ))
        XCTAssertTrue(RuntimeServiceActivationPolicy.shouldStartActivityTracking(
            onboardingCompleted: true,
            runtimeServicesDisabled: false
        ))

        func report(_ context: CaptureRuntimeHealthContext) -> HealthCheckReport {
            HealthCheckService.augmentedReport(
                from: HealthCheckReport(
                    checkedAt: Date(timeIntervalSince1970: 0),
                    issues: [],
                    metrics: [:]
                ),
                runtimePerformance: .zero,
                normalizationAdjustments: (merged: 0, dropped: 0),
                shortcutStatus: .configured,
                captureRuntime: context
            )
        }

        let awaitingSetup = report(CaptureRuntimeHealthContext(
            activationExpected: false,
            trackerIsRunning: false,
            trackingPaused: false
        ))
        XCTAssertFalse(awaitingSetup.issues.contains {
            $0.message == "Activity tracker is not running."
        })
        XCTAssertEqual(awaitingSetup.metrics["tracking_activation_expected"], "false")

        let missingTracker = report(CaptureRuntimeHealthContext(
            activationExpected: true,
            trackerIsRunning: false,
            trackingPaused: false
        ))
        XCTAssertTrue(missingTracker.issues.contains {
            $0.severity == .error && $0.message == "Activity tracker is not running."
        })

        let paused = report(CaptureRuntimeHealthContext(
            activationExpected: true,
            trackerIsRunning: true,
            trackingPaused: true
        ))
        XCTAssertTrue(paused.issues.contains {
            $0.severity == .warning && $0.message == "Activity capture is paused."
        })
        XCTAssertEqual(paused.metrics["tracking_paused"], "true")
    }

    func testCaptureEntryAvailabilityRequiresReadyNonterminalArchive() {
        XCTAssertFalse(CaptureEntryAvailabilityPolicy.isAvailable(
            onboardingCompleted: true,
            archiveReady: false,
            isUITestMode: false,
            requiresUnconditionalTermination: false
        ))
        XCTAssertFalse(CaptureEntryAvailabilityPolicy.isAvailable(
            onboardingCompleted: true,
            archiveReady: true,
            isUITestMode: false,
            requiresUnconditionalTermination: true
        ))
        XCTAssertFalse(CaptureEntryAvailabilityPolicy.isAvailable(
            onboardingCompleted: false,
            archiveReady: false,
            isUITestMode: true,
            requiresUnconditionalTermination: false
        ))
        XCTAssertTrue(CaptureEntryAvailabilityPolicy.isAvailable(
            onboardingCompleted: false,
            archiveReady: true,
            isUITestMode: true,
            requiresUnconditionalTermination: false
        ))
        XCTAssertTrue(CaptureEntryAvailabilityPolicy.isAvailable(
            onboardingCompleted: true,
            archiveReady: true,
            isUITestMode: false,
            requiresUnconditionalTermination: false
        ))
    }

    func testCaptureRuntimePresentationNeverClaimsRecordingAfterDeliveryFailure() {
        XCTAssertEqual(
            CaptureRuntimePresentationState.resolve(
                archiveReady: true,
                archiveErrorMessage: nil,
                onboardingCompleted: true,
                trackingPaused: false,
                captureDeliveryFailureCount: 0
            ),
            .recording
        )
        XCTAssertEqual(
            CaptureRuntimePresentationState.resolve(
                archiveReady: true,
                archiveErrorMessage: nil,
                onboardingCompleted: true,
                trackingPaused: false,
                captureDeliveryFailureCount: 1
            ),
            .captureSaveFailed
        )
        XCTAssertEqual(
            CaptureRuntimePresentationState.resolve(
                archiveReady: true,
                archiveErrorMessage: nil,
                onboardingCompleted: true,
                trackingPaused: true,
                captureDeliveryFailureCount: 1
            ),
            .captureSaveFailed,
            "Pausing after data loss must not hide the failure state."
        )
        XCTAssertEqual(
            CaptureRuntimePresentationState.resolve(
                archiveReady: false,
                archiveErrorMessage: "safe startup failure",
                onboardingCompleted: true,
                trackingPaused: false,
                captureDeliveryFailureCount: 1
            ),
            .archiveUnavailable,
            "Archive recovery remains the highest-priority state."
        )
        XCTAssertEqual(
            CaptureRuntimePresentationState.resolve(
                archiveReady: true,
                archiveErrorMessage: nil,
                onboardingCompleted: false,
                trackingPaused: false,
                captureDeliveryFailureCount: 1
            ),
            .setupRequired,
            "First-run consent remains the boundary before capture status is meaningful."
        )
    }

    func testSuccessfulSessionProjectionDoesNotIncreaseCaptureFailureCount() {
        let monitor = RuntimePerformanceMonitor.makeTestInstance()
        let db = makeTestDatabase("capture-projection-success-health")
        let normalizer = SessionNormalizer.makeTestInstance(
            database: db,
            runtimePerformanceMonitor: monitor
        )
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 0)
        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 17_000,
                type: .appActivated,
                bundleId: "com.example.projection-success",
                appName: "Projection Success",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        )

        let checkpoint = awaitResult("checkpoint successful projection") { completion in
            normalizer.checkpointCurrentSession(
                at: Date(timeIntervalSince1970: 17_010),
                completion: completion
            )
        }
        if case .failure(let error) = checkpoint {
            XCTFail("Projection checkpoint failed: \(error)")
        }

        let pause = awaitResult("close successful projection boundary") { completion in
            normalizer.pauseTracking(
                at: Date(timeIntervalSince1970: 17_060),
                completion: completion
            )
        }
        if case .failure(let error) = pause {
            XCTFail("Projection boundary failed: \(error)")
        }

        let snapshot = monitor.currentSnapshot()
        XCTAssertEqual(snapshot.captureWriteFailureCount, 0)
        XCTAssertEqual(snapshot.captureProjectionFailureCount, 0)
        XCTAssertEqual(snapshot.captureDeliveryFailureCount, 0)
        XCTAssertEqual(
            CaptureRuntimePresentationState.resolve(
                archiveReady: true,
                archiveErrorMessage: nil,
                onboardingCompleted: true,
                trackingPaused: false,
                captureDeliveryFailureCount: snapshot.captureDeliveryFailureCount
            ),
            .recording
        )
    }

    func testSessionProjectionBoundaryFailureMakesCaptureRuntimeNonGreen() {
        let monitor = RuntimePerformanceMonitor.makeTestInstance()
        let db = makeTestDatabase("capture-projection-failure-health")
        let normalizer = SessionNormalizer.makeTestInstance(
            database: db,
            pauseActivityEndUpdater: { _, _, completion in
                completion(.failure(NSError(
                    domain: "ChronicleTests.CaptureProjection",
                    code: 1
                )))
            },
            runtimePerformanceMonitor: monitor
        )
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 0)
        normalizer.onRawEvent(
            RawEvent(
                id: nil,
                timestamp: 18_000,
                type: .appActivated,
                bundleId: "com.example.projection-failure",
                appName: "Projection Failure",
                windowTitle: nil,
                payload: nil
            ),
            immediate: true
        )

        let checkpoint = awaitResult("checkpoint before projection failure") { completion in
            normalizer.checkpointCurrentSession(
                at: Date(timeIntervalSince1970: 18_010),
                completion: completion
            )
        }
        if case .failure(let error) = checkpoint {
            XCTFail("Projection setup failed: \(error)")
        }

        let pause = awaitResult("fail projection boundary update") { completion in
            normalizer.pauseTracking(
                at: Date(timeIntervalSince1970: 18_060),
                completion: completion
            )
        }
        if case .success = pause {
            XCTFail("Expected projection boundary failure")
        }

        let snapshot = monitor.currentSnapshot()
        XCTAssertEqual(snapshot.captureWriteFailureCount, 0)
        XCTAssertEqual(snapshot.captureProjectionFailureCount, 1)
        XCTAssertEqual(snapshot.captureDeliveryFailureCount, 1)
        XCTAssertEqual(
            HealthCheckService.captureDeliveryHealthStatus(for: snapshot),
            .failed
        )
        XCTAssertEqual(
            CaptureRuntimePresentationState.resolve(
                archiveReady: true,
                archiveErrorMessage: nil,
                onboardingCompleted: true,
                trackingPaused: false,
                captureDeliveryFailureCount: snapshot.captureDeliveryFailureCount
            ),
            .captureSaveFailed
        )
    }

    func testHealthCheckClassifiesCaptureDeliveryWithoutFalseGreenState() {
        func snapshot(
            backlog: Int = 0,
            averageLatencyMs: Int = 0,
            sampleCount: Int = 0,
            failureCount: Int = 0,
            projectionFailureCount: Int = 0
        ) -> RuntimePerformanceSnapshot {
            RuntimePerformanceSnapshot(
                dbWriteBacklog: backlog,
                dbWriteLastLatencyMs: averageLatencyMs,
                dbWriteAverageLatencyMs: averageLatencyMs,
                dbWriteMaxLatencyMs: averageLatencyMs,
                dbWriteSampleCount: sampleCount,
                captureWriteBacklog: backlog,
                captureWriteLastLatencyMs: averageLatencyMs,
                captureWriteAverageLatencyMs: averageLatencyMs,
                captureWriteMaxLatencyMs: averageLatencyMs,
                captureWriteSampleCount: sampleCount,
                captureWriteFailureCount: failureCount,
                captureProjectionFailureCount: projectionFailureCount,
                aggregationBacklog: 0,
                aggregationLastLatencyMs: 0,
                aggregationAverageLatencyMs: 0,
                aggregationMaxLatencyMs: 0,
                aggregationSampleCount: 0
            )
        }

        XCTAssertEqual(snapshot(failureCount: -1).captureDeliveryFailureCount, 0)
        XCTAssertEqual(snapshot(failureCount: -1, projectionFailureCount: 1).captureDeliveryFailureCount, 1)
        XCTAssertEqual(
            HealthCheckService.captureDeliveryHealthStatus(for: snapshot()),
            .notObserved
        )
        XCTAssertEqual(
            HealthCheckService.captureDeliveryHealthStatus(for: snapshot(averageLatencyMs: 120, sampleCount: 4)),
            .healthy
        )
        XCTAssertEqual(
            HealthCheckService.captureDeliveryHealthStatus(for: snapshot(backlog: 8, sampleCount: 1)),
            .delayed
        )
        XCTAssertEqual(
            HealthCheckService.captureDeliveryHealthStatus(for: snapshot(averageLatencyMs: 750, sampleCount: 3)),
            .delayed
        )
        XCTAssertEqual(
            HealthCheckService.captureDeliveryHealthStatus(for: snapshot(failureCount: 1)),
            .failed
        )
        XCTAssertEqual(
            HealthCheckService.captureDeliveryHealthStatus(
                for: snapshot(projectionFailureCount: 1)
            ),
            .failed
        )

        let failedReport = HealthCheckService.augmentedReport(
            from: HealthCheckReport(checkedAt: Date(timeIntervalSince1970: 0), issues: [], metrics: [:]),
            runtimePerformance: snapshot(failureCount: 1),
            normalizationAdjustments: (merged: 0, dropped: 0)
        )
        XCTAssertTrue(failedReport.hasErrors)
        XCTAssertTrue(
            failedReport.issues.contains { $0.message == "Captured activity could not be saved since launch." }
        )

        let projectionFailedReport = HealthCheckService.augmentedReport(
            from: HealthCheckReport(checkedAt: Date(timeIntervalSince1970: 0), issues: [], metrics: [:]),
            runtimePerformance: snapshot(projectionFailureCount: 1),
            normalizationAdjustments: (merged: 0, dropped: 0)
        )
        XCTAssertTrue(projectionFailedReport.hasErrors)
        XCTAssertEqual(
            projectionFailedReport.metrics["runtime_capture_projection_failure_count"],
            "1"
        )
        XCTAssertEqual(
            projectionFailedReport.metrics["runtime_capture_delivery_failure_count"],
            "1"
        )
    }

    func testInitializationIsIdempotentAndSeedsDefaults() {
        let url = makeTempDatabaseURL("idempotent-init")
        let first = DatabaseService.makeTestInstance(databaseURL: url)
        let firstTags = fetchTags(db: first)

        let second = DatabaseService.makeTestInstance(databaseURL: url)
        let secondTags = fetchTags(db: second)

        XCTAssertEqual(firstTags.count, DatabaseService.defaultTags.count)
        XCTAssertEqual(secondTags.count, DatabaseService.defaultTags.count)
        XCTAssertEqual(Set(firstTags.map(\.name)), Set(DatabaseService.defaultTags.map(\.name)))
        XCTAssertEqual(Set(secondTags.map(\.name)), Set(DatabaseService.defaultTags.map(\.name)))
    }

    func testReviewDomainMigrationIsAdditiveAndIdempotent() throws {
        let url = makeTempDatabaseURL("review-domain-migration")
        let first = DatabaseService.makeTestInstance(databaseURL: url)
        try first.openDatabaseIfNeeded()

        for table in [
            "Activities",
            "ReviewSnapshots",
            "WorkBlocks",
            "WorkBlockOverrides",
            "WorkBlockStructuralEdits",
            "WorkBlockEvidence",
            "ReviewSnapshotBlocks",
            "ReviewSnapshotNotes",
            "ActivitySplitAliases"
        ] {
            XCTAssertTrue(try first.tableExists(table), "Missing migrated table: \(table)")
        }
        XCTAssertTrue(try first.fetchAppliedMigrationIds().contains("2026_06_review_domain"))
        XCTAssertTrue(try first.fetchAppliedMigrationIds().contains("2026_07_review_revision_leaf"))
        XCTAssertTrue(try first.fetchAppliedMigrationIds().contains("2026_09_review_snapshot_tag_name"))
        XCTAssertTrue(try first.fetchAppliedMigrationIds().contains("2026_10_activity_split_aliases"))
        XCTAssertTrue(try first.fetchAppliedMigrationIds().contains("2026_11_work_block_structural_edits"))
        XCTAssertTrue(try first.fetchAppliedMigrationIds().contains("2026_13_review_snapshot_notes"))
        XCTAssertTrue(try first.reviewSnapshotBlocksColumnExists("tag_name"))
        XCTAssertTrue(try first.reviewSnapshotsColumnExists("notes_capture_version"))
        XCTAssertTrue(try first.fetchIndexNames(table: "WorkBlocks").isSuperset(of: [
            "idx_work_blocks_range",
            "idx_work_blocks_review_range",
            "idx_work_blocks_source"
        ]))
        XCTAssertTrue(try first.fetchIndexNames(table: "WorkBlockEvidence").isSuperset(of: [
            "idx_work_block_evidence_activity_id",
            "idx_work_block_evidence_block_ordinal"
        ]))
        XCTAssertTrue(try first.fetchIndexNames(table: "ReviewSnapshots").isSuperset(of: [
            "idx_review_snapshots_checkpoint",
            "idx_review_snapshots_range",
            "idx_review_snapshots_revision_parent"
        ]))
        XCTAssertTrue(try first.fetchIndexNames(table: "ActivitySplitAliases").contains(
            "idx_activity_split_aliases_source"
        ))
        XCTAssertTrue(try first.fetchIndexNames(table: "ReviewSnapshotNotes").isSuperset(of: [
            "idx_review_snapshot_notes_snapshot_ordinal",
            "idx_review_snapshot_notes_range"
        ]))

        try first.createActivitySplitAliasesTableIfNeeded()
        try first.createActivitySplitAliasesTableIfNeeded()
        try first.createWorkBlockStructuralEditsTableIfNeeded()
        try first.createWorkBlockStructuralEditsTableIfNeeded()
        try first.createReviewSnapshotNotesTableIfNeeded()
        try first.createReviewSnapshotNotesTableIfNeeded()

        // Model an archive that already recorded the review-domain migration
        // before structural-edit protection existed.
        try first.execute(sql: "DROP TABLE WorkBlockStructuralEdits;")
        try first.execute(sql: """
        DELETE FROM SchemaMigrations
        WHERE name = '2026_11_work_block_structural_edits';
        """)
        XCTAssertFalse(try first.tableExists("WorkBlockStructuralEdits"))
        let missingTableHealth = try first.runHealthChecksInternal()
        XCTAssertTrue(missingTableHealth.issues.contains {
            $0.severity == .error && $0.message == "Missing table: WorkBlockStructuralEdits"
        })

        let second = DatabaseService.makeTestInstance(databaseURL: url)
        try second.openDatabaseIfNeeded()
        XCTAssertTrue(try second.tableExists("ReviewSnapshotBlocks"))
        XCTAssertTrue(try second.tableExists("ActivitySplitAliases"))
        XCTAssertTrue(try second.tableExists("WorkBlockStructuralEdits"))
        XCTAssertTrue(try second.tableExists("ReviewSnapshotNotes"))
        XCTAssertEqual(
            try second.fetchAppliedMigrationIds().filter { $0 == "2026_06_review_domain" }.count,
            1
        )
        XCTAssertEqual(
            try second.fetchAppliedMigrationIds().filter { $0 == "2026_09_review_snapshot_tag_name" }.count,
            1
        )
        XCTAssertEqual(
            try second.fetchAppliedMigrationIds().filter { $0 == "2026_10_activity_split_aliases" }.count,
            1
        )
        XCTAssertEqual(
            try second.fetchAppliedMigrationIds().filter {
                $0 == "2026_11_work_block_structural_edits"
            }.count,
            1
        )
        XCTAssertEqual(
            try second.fetchAppliedMigrationIds().filter {
                $0 == "2026_13_review_snapshot_notes"
            }.count,
            1
        )
    }

    func testReviewSnapshotTagNameMigrationBackfillsExistingRowsIdempotently() throws {
        let db = makeTestDatabase("review-snapshot-tag-name-backfill")
        try db.openDatabaseIfNeeded()
        let tagID = try awaitResult("insert legacy snapshot tag") { completion in
            db.insertTag(name: "Legacy Frozen Tag", color: nil, completion: completion)
        }.get()

        try db.execute(sql: """
        INSERT INTO ReviewSnapshots (
            range_start, range_end, completed_at, overall_note, checkpoint_after,
            revision_of_id, evidence_deleted_at
        ) VALUES (100, 200, 201, NULL, 200, NULL, NULL);
        """)
        let snapshotID = sqlite3_last_insert_rowid(db.db)
        try db.execute(sql: """
        INSERT INTO ReviewSnapshotBlocks (
            snapshot_id, ordinal, source_work_block_id, start_time, end_time,
            title, tag_id, source, algorithm_version, evidence_summary_json
        ) VALUES (
            \(snapshotID), 0, NULL, 100, 200,
            'Legacy block', \(tagID), 'inferred', 'legacy-v1', '[]'
        );
        """)

        let before = try XCTUnwrap(try awaitResult("fetch pre-backfill snapshot") { completion in
            db.fetchReviewSnapshot(id: snapshotID, completion: completion)
        }.get())
        XCTAssertNil(before.blocks.first?.tagName)

        try db.migrateReviewSnapshotTagNameIfNeeded()
        try db.migrateReviewSnapshotTagNameIfNeeded()

        let after = try XCTUnwrap(try awaitResult("fetch backfilled snapshot") { completion in
            db.fetchReviewSnapshot(id: snapshotID, completion: completion)
        }.get())
        XCTAssertEqual(after.blocks.first?.tagName, "Legacy Frozen Tag")
    }

    func testDraftReplacementPreservesOverriddenBlocksAndEvidence() throws {
        let db = makeTestDatabase("review-domain-drafts")
        let initialDrafts = [
            InferredWorkBlockDraft(
                startTime: 1_000,
                endTime: 1_100,
                algorithmVersion: "v1",
                inferredTitle: "Initial focus",
                primaryAppName: "Xcode",
                evidence: [
                    WorkBlockEvidenceInput(
                        activityId: nil,
                        contributionStart: 1_000,
                        contributionEnd: 1_100,
                        ordinal: 0
                    )
                ]
            ),
            InferredWorkBlockDraft(
                startTime: 1_200,
                endTime: 1_300,
                algorithmVersion: "v1",
                inferredTitle: "Replace me"
            )
        ]
        let initialRows = try awaitResult("insert work block drafts") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 1_000,
                rangeEnd: 1_400,
                drafts: initialDrafts,
                completion: completion
            )
        }.get()
        XCTAssertEqual(initialRows.count, 2)
        let protected = try XCTUnwrap(initialRows.first)
        let replaceable = try XCTUnwrap(initialRows.last)

        let storedOverride = try awaitResult("set work block override") { completion in
            db.setWorkBlockOverride(
                workBlockId: protected.id,
                override: WorkBlockOverrideInput(
                    userTitle: "  User title  ",
                    userStartTime: 1_005,
                    userEndTime: 1_110,
                    tagMode: .cleared
                ),
                completion: completion
            )
        }.get()
        XCTAssertEqual(storedOverride?.userTitle, "User title")

        let replacementRows = try awaitResult("replace work block drafts") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 1_000,
                rangeEnd: 1_400,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 1_000,
                        endTime: 1_100,
                        algorithmVersion: "v2",
                        inferredTitle: "Conflicts with protected override",
                        evidence: [
                            WorkBlockEvidenceInput(
                                activityId: nil,
                                contributionStart: 1_000,
                                contributionEnd: 1_100,
                                ordinal: 0
                            )
                        ]
                    ),
                    InferredWorkBlockDraft(
                        startTime: 1_210,
                        endTime: 1_320,
                        algorithmVersion: "v2",
                        inferredTitle: "Fresh inference",
                        evidence: [
                            WorkBlockEvidenceInput(
                                activityId: nil,
                                contributionStart: 1_220,
                                contributionEnd: 1_300,
                                ordinal: 0
                            )
                        ]
                    )
                ],
                completion: completion
            )
        }.get()

        XCTAssertEqual(replacementRows.count, 2)
        XCTAssertTrue(replacementRows.contains(where: { $0.id == protected.id }))
        XCTAssertFalse(replacementRows.contains(where: { $0.id == replaceable.id }))
        XCTAssertEqual(replacementRows.first(where: { $0.id != protected.id })?.inferredTitle, "Fresh inference")

        let protectedEvidence = try awaitResult("fetch protected evidence") { completion in
            db.fetchWorkBlockEvidence(workBlockId: protected.id, completion: completion)
        }.get()
        XCTAssertEqual(protectedEvidence.count, 1)
        XCTAssertEqual(protectedEvidence.first?.contributionStart, 1_000)
        XCTAssertEqual(protectedEvidence.first?.contributionEnd, 1_100)

        let persistedOverride = try awaitResult("fetch persisted override") { completion in
            db.fetchWorkBlockOverride(workBlockId: protected.id, completion: completion)
        }.get()
        XCTAssertEqual(persistedOverride?.userTitle, "User title")
        XCTAssertEqual(persistedOverride?.tagMode, .cleared)
    }

    func testDraftReplacementClipsProjectionAroundManualBlockWithoutAttachingEvidence() throws {
        let db = makeTestDatabase("review-domain-manual-projection-exclusion")
        let spanningActivityID = try insertTestActivity(
            db: db,
            start: 1_000,
            end: 1_300,
            appName: "Observed across manual work"
        )
        let manualID = try awaitResult("insert protected manual work") { completion in
            db.createManualWorkBlock(
                startTime: 1_100,
                endTime: 1_200,
                title: "User-authored focus",
                completion: completion
            )
        }.get()

        let rows = try awaitResult("project across manual work") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 1_000,
                rangeEnd: 1_300,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 1_000,
                        endTime: 1_300,
                        algorithmVersion: "manual-exclusion-v1",
                        inferredTitle: "Continuous observed context",
                        primaryAppName: "Xcode",
                        evidence: [
                            WorkBlockEvidenceInput(
                                activityId: spanningActivityID,
                                contributionStart: 1_000,
                                contributionEnd: 1_300,
                                ordinal: 0
                            )
                        ]
                    )
                ],
                completion: completion
            )
        }.get()

        XCTAssertEqual(rows.map(\.startTime), [1_000, 1_100, 1_200])
        XCTAssertEqual(rows.map(\.endTime), [1_100, 1_200, 1_300])
        XCTAssertEqual(rows.map(\.source), [.inferred, .manual, .inferred])
        XCTAssertEqual(rows[1].id, manualID)

        let prefixEvidence = try awaitResult("fetch clipped inferred prefix evidence") { completion in
            db.fetchWorkBlockEvidence(workBlockId: rows[0].id, completion: completion)
        }.get()
        XCTAssertEqual(prefixEvidence.map(\.activityId), [spanningActivityID])
        XCTAssertEqual(prefixEvidence.map(\.contributionStart), [1_000])
        XCTAssertEqual(prefixEvidence.map(\.contributionEnd), [1_100])
        XCTAssertEqual(prefixEvidence.map(\.ordinal), [0])

        let manualEvidence = try awaitResult("fetch protected manual evidence") { completion in
            db.fetchWorkBlockEvidence(workBlockId: manualID, completion: completion)
        }.get()
        XCTAssertTrue(manualEvidence.isEmpty)

        let tailEvidence = try awaitResult("fetch clipped inferred tail evidence") { completion in
            db.fetchWorkBlockEvidence(workBlockId: rows[2].id, completion: completion)
        }.get()
        XCTAssertEqual(tailEvidence.map(\.activityId), [spanningActivityID])
        XCTAssertEqual(tailEvidence.map(\.contributionStart), [1_200])
        XCTAssertEqual(tailEvidence.map(\.contributionEnd), [1_300])
        XCTAssertEqual(tailEvidence.map(\.ordinal), [0])

        XCTAssertEqual(
            (prefixEvidence + tailEvidence).map(\.activityId),
            [spanningActivityID, spanningActivityID]
        )
    }

    func testBatchWorkBlockTagOverridesPreserveTitlesBoundariesAndEvidence() throws {
        let db = makeTestDatabase("review-domain-batch-tags")
        let targetTagID = try awaitResult("insert batch target tag") { completion in
            db.insertTag(name: "Client work", color: nil, completion: completion)
        }.get()
        let rows = try awaitResult("insert batch tag work blocks") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 1_000,
                rangeEnd: 1_400,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 1_000,
                        endTime: 1_100,
                        algorithmVersion: "batch-v1",
                        inferredTitle: "First focus",
                        evidence: [
                            WorkBlockEvidenceInput(
                                activityId: nil,
                                contributionStart: 1_000,
                                contributionEnd: 1_100,
                                ordinal: 0
                            )
                        ]
                    ),
                    InferredWorkBlockDraft(
                        startTime: 1_200,
                        endTime: 1_300,
                        algorithmVersion: "batch-v1",
                        inferredTitle: "Second focus"
                    )
                ],
                completion: completion
            )
        }.get()
        XCTAssertEqual(rows.count, 2)
        let first = try XCTUnwrap(rows.first)
        let second = try XCTUnwrap(rows.last)

        _ = try awaitResult("set preexisting batch override") { completion in
            db.setWorkBlockOverride(
                workBlockId: first.id,
                override: WorkBlockOverrideInput(
                    userTitle: "Edited focus",
                    userStartTime: 1_005,
                    userEndTime: 1_095,
                    tagMode: .cleared
                ),
                completion: completion
            )
        }.get()

        let updated = try awaitResult("batch categorize work blocks") { completion in
            db.setWorkBlockTagOverrides(
                workBlockIDs: [first.id, second.id, first.id],
                tagMode: .set,
                userTagId: targetTagID,
                completion: completion
            )
        }.get()
        XCTAssertEqual(updated, 2)

        let firstOverride = try awaitResult("fetch first batch override") { completion in
            db.fetchWorkBlockOverride(workBlockId: first.id, completion: completion)
        }.get()
        XCTAssertEqual(firstOverride?.userTitle, "Edited focus")
        XCTAssertEqual(firstOverride?.userStartTime, 1_005)
        XCTAssertEqual(firstOverride?.userEndTime, 1_095)
        XCTAssertEqual(firstOverride?.tagMode, .set)
        XCTAssertEqual(firstOverride?.userTagId, targetTagID)

        let secondOverride = try awaitResult("fetch second batch override") { completion in
            db.fetchWorkBlockOverride(workBlockId: second.id, completion: completion)
        }.get()
        XCTAssertNil(secondOverride?.userTitle)
        XCTAssertNil(secondOverride?.userStartTime)
        XCTAssertNil(secondOverride?.userEndTime)
        XCTAssertEqual(secondOverride?.tagMode, .set)
        XCTAssertEqual(secondOverride?.userTagId, targetTagID)

        let firstEvidence = try awaitResult("fetch evidence after batch tag") { completion in
            db.fetchWorkBlockEvidence(workBlockId: first.id, completion: completion)
        }.get()
        XCTAssertEqual(firstEvidence.count, 1)
        XCTAssertEqual(firstEvidence.first?.contributionStart, 1_000)
        XCTAssertEqual(firstEvidence.first?.contributionEnd, 1_100)
    }

    func testBatchWorkBlockTagOverridesRollBackEveryBlockOnFailure() throws {
        let db = makeTestDatabase("review-domain-batch-tags-rollback")
        let targetTagID = try awaitResult("insert rollback target tag") { completion in
            db.insertTag(name: "Research", color: nil, completion: completion)
        }.get()
        let rows = try awaitResult("insert rollback work blocks") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 2_000,
                rangeEnd: 2_400,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 2_000,
                        endTime: 2_100,
                        algorithmVersion: "batch-rollback-v1",
                        inferredTitle: "Keep first"
                    ),
                    InferredWorkBlockDraft(
                        startTime: 2_200,
                        endTime: 2_300,
                        algorithmVersion: "batch-rollback-v1",
                        inferredTitle: "Keep second"
                    )
                ],
                completion: completion
            )
        }.get()
        let first = try XCTUnwrap(rows.first)
        let second = try XCTUnwrap(rows.last)
        _ = try awaitResult("set rollback sentinel override") { completion in
            db.setWorkBlockOverride(
                workBlockId: first.id,
                override: WorkBlockOverrideInput(userTitle: "Sentinel", tagMode: .cleared),
                completion: completion
            )
        }.get()

        let result = awaitResult("reject unknown block in tag batch") { completion in
            db.setWorkBlockTagOverrides(
                workBlockIDs: [first.id, second.id, Int64.max],
                tagMode: .set,
                userTagId: targetTagID,
                completion: completion
            )
        }
        XCTAssertThrowsError(try result.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .workBlockNotFound)
        }

        let firstOverride = try awaitResult("fetch rolled-back first override") { completion in
            db.fetchWorkBlockOverride(workBlockId: first.id, completion: completion)
        }.get()
        XCTAssertEqual(firstOverride?.userTitle, "Sentinel")
        XCTAssertEqual(firstOverride?.tagMode, .cleared)
        XCTAssertNil(firstOverride?.userTagId)

        let secondOverride = try awaitResult("fetch rolled-back second override") { completion in
            db.fetchWorkBlockOverride(workBlockId: second.id, completion: completion)
        }.get()
        XCTAssertNil(secondOverride)
    }

    func testProjectionPreservesOverrideAndMaterializesNewSameContextTail() throws {
        let db = makeTestDatabase("review-domain-override-tail")
        let initial = try awaitResult("insert initial override projection") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 2_000,
                rangeEnd: 2_100,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 2_000,
                        endTime: 2_100,
                        algorithmVersion: "tail-v1",
                        inferredTitle: "Xcode",
                        primaryAppName: "Xcode",
                        evidence: [
                            WorkBlockEvidenceInput(
                                activityId: nil,
                                contributionStart: 2_000,
                                contributionEnd: 2_100,
                                ordinal: 0
                            )
                        ]
                    )
                ],
                completion: completion
            )
        }.get()
        let protected = try XCTUnwrap(initial.first)
        _ = try awaitResult("title override projected block") { completion in
            db.setWorkBlockOverride(
                workBlockId: protected.id,
                override: WorkBlockOverrideInput(userTitle: "Edited Xcode"),
                completion: completion
            )
        }.get()

        func projectExtendedDraft() throws -> [WorkBlockRow] {
            try awaitResult("project same-context continuation") { completion in
                db.replaceDraftWorkBlocks(
                    rangeStart: 2_000,
                    rangeEnd: 2_200,
                    drafts: [
                        InferredWorkBlockDraft(
                            startTime: 2_000,
                            endTime: 2_200,
                            algorithmVersion: "tail-v1",
                            inferredTitle: "Xcode",
                            primaryAppName: "Xcode",
                            evidence: [
                                WorkBlockEvidenceInput(
                                    activityId: nil,
                                    contributionStart: 2_000,
                                    contributionEnd: 2_100,
                                    ordinal: 0
                                ),
                                WorkBlockEvidenceInput(
                                    activityId: nil,
                                    contributionStart: 2_100,
                                    contributionEnd: 2_200,
                                    ordinal: 1
                                )
                            ]
                        )
                    ],
                    completion: completion
                )
            }.get()
        }

        let firstProjection = try projectExtendedDraft()
        XCTAssertEqual(firstProjection.count, 2)
        let tail = try XCTUnwrap(firstProjection.first { $0.id != protected.id })
        XCTAssertEqual(tail.startTime, 2_100)
        XCTAssertEqual(tail.endTime, 2_200)
        let tailEvidence = try awaitResult("fetch projected override tail evidence") { completion in
            db.fetchWorkBlockEvidence(workBlockId: tail.id, completion: completion)
        }.get()
        XCTAssertEqual(tailEvidence.map(\.contributionStart), [2_100])
        XCTAssertEqual(tailEvidence.map(\.contributionEnd), [2_200])
        XCTAssertEqual(tailEvidence.map(\.ordinal), [0])

        let repeatedProjection = try projectExtendedDraft()
        XCTAssertEqual(Set(repeatedProjection.map(\.id)), Set(firstProjection.map(\.id)))

        let inbox = try awaitResult("fetch override and continuation review") { completion in
            db.fetchReviewInbox(through: 2_200, completion: completion)
        }.get()
        XCTAssertEqual(inbox.blocks.map(\.id), [protected.id, tail.id])
        XCTAssertEqual(inbox.blocks.map { "\($0.startTime)-\($0.endTime)" }, ["2000-2100", "2100-2200"])
        let completed = try awaitResult("complete override and continuation review") { completion in
            db.completeReview(reviewedInbox: inbox, completion: completion)
        }.get()
        XCTAssertEqual(completed.snapshot.checkpointAfter, 2_200)
        XCTAssertEqual(completed.blocks.count, 2)
    }

    func testProjectionReconcilesNewActivityIntoProtectedOverrideEvidence() throws {
        let db = makeTestDatabase("review-domain-protected-evidence-refresh")
        let originalActivityID = try insertTestActivity(
            db: db,
            start: 2_400,
            end: 2_500,
            appName: "Xcode",
            bundleId: "com.apple.dt.Xcode"
        )
        let projection = WorkBlockProjectionService.makeTestInstance(database: db)
        _ = try awaitResult("project initial protected evidence") { completion in
            projection.refreshNow(through: 2_500, completion: completion)
        }.get()
        let projected = try awaitResult("fetch initial protected evidence block") { completion in
            db.fetchDraftWorkBlocks(
                rangeStart: 2_400,
                rangeEnd: 2_500,
                completion: completion
            )
        }.get()
        let protected = try XCTUnwrap(projected.first)
        _ = try awaitResult("override protected evidence block") { completion in
            db.setWorkBlockOverride(
                workBlockId: protected.id,
                override: WorkBlockOverrideInput(userTitle: "Edited Xcode"),
                completion: completion
            )
        }.get()

        let before = try awaitResult("preview protected evidence before late activity") { completion in
            db.fetchReviewInbox(through: 2_500, completion: completion)
        }.get()
        XCTAssertEqual(before.blocks.map(\.evidenceCount), [1])

        let lateActivityID = try insertTestActivity(
            db: db,
            start: 2_450,
            end: 2_475,
            appName: "Xcode",
            bundleId: "com.apple.dt.Xcode"
        )
        _ = try awaitResult("reproject late protected evidence") { completion in
            projection.refreshNow(through: 2_500, completion: completion)
        }.get()

        let refreshed = try awaitResult("fetch reconciled protected evidence") { completion in
            db.fetchReviewInbox(through: 2_500, completion: completion)
        }.get()
        XCTAssertEqual(refreshed.blocks.map(\.id), [protected.id])
        XCTAssertEqual(refreshed.blocks.map(\.title), ["Edited Xcode"])
        XCTAssertEqual(refreshed.blocks.map { "\($0.startTime)-\($0.endTime)" }, ["2400-2500"])
        XCTAssertEqual(refreshed.blocks.map(\.evidenceCount), [2])
        XCTAssertNotEqual(refreshed.activityDigest, before.activityDigest)

        let evidence = try awaitResult("fetch reconciled protected evidence rows") { completion in
            db.fetchWorkBlockEvidence(workBlockId: protected.id, completion: completion)
        }.get()
        XCTAssertEqual(evidence.map(\.activityId), [originalActivityID, lateActivityID])
        XCTAssertEqual(
            evidence.map { "\($0.contributionStart)-\($0.contributionEnd)" },
            ["2400-2500", "2450-2475"]
        )
        XCTAssertEqual(evidence.map(\.ordinal), [0, 1])

        _ = try awaitResult("repeat protected evidence projection") { completion in
            projection.refreshNow(through: 2_500, completion: completion)
        }.get()
        let repeatedEvidence = try awaitResult("fetch idempotent protected evidence rows") { completion in
            db.fetchWorkBlockEvidence(workBlockId: protected.id, completion: completion)
        }.get()
        XCTAssertEqual(repeatedEvidence, evidence)

        let completed = try awaitResult("complete reconciled protected evidence") { completion in
            db.completeReview(reviewedInbox: refreshed, completion: completion)
        }.get()
        let frozenEvidence = try JSONDecoder().decode(
            [ReviewSnapshotEvidence].self,
            from: Data(try XCTUnwrap(completed.blocks.first?.evidenceSummaryJSON).utf8)
        )
        XCTAssertEqual(Set(frozenEvidence.compactMap(\.activityId)), [originalActivityID, lateActivityID])
        XCTAssertEqual(completed.snapshot.checkpointAfter, 2_500)
    }

    func testProtectedBoundaryRefreshKeepsOverrideAndSeparatesNewTailEvidence() throws {
        let db = makeTestDatabase("review-domain-protected-boundary-evidence-tail")
        let protectedActivityID = try insertTestActivity(
            db: db,
            start: 3_000,
            end: 3_100,
            appName: "Protected context"
        )
        let initial = try awaitResult("insert boundary-protected projection") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 3_000,
                rangeEnd: 3_100,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 3_000,
                        endTime: 3_100,
                        algorithmVersion: "boundary-tail-v1",
                        inferredTitle: "Protected context",
                        primaryAppName: "Protected context",
                        evidence: [
                            WorkBlockEvidenceInput(
                                activityId: protectedActivityID,
                                contributionStart: 3_000,
                                contributionEnd: 3_100,
                                ordinal: 0
                            )
                        ]
                    )
                ],
                completion: completion
            )
        }.get()
        let protected = try XCTUnwrap(initial.first)
        _ = try awaitResult("set protected title and boundary") { completion in
            db.setWorkBlockOverride(
                workBlockId: protected.id,
                override: WorkBlockOverrideInput(
                    userTitle: "Edited protected context",
                    userStartTime: 3_020,
                    userEndTime: 3_080
                ),
                completion: completion
            )
        }.get()

        let tailActivityID = try insertTestActivity(
            db: db,
            start: 3_100,
            end: 3_150,
            appName: "Protected context"
        )
        let refreshed = try awaitResult("extend boundary-protected projection") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 3_000,
                rangeEnd: 3_150,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 3_000,
                        endTime: 3_150,
                        algorithmVersion: "boundary-tail-v1",
                        inferredTitle: "Protected context",
                        primaryAppName: "Protected context",
                        evidence: [
                            WorkBlockEvidenceInput(
                                activityId: protectedActivityID,
                                contributionStart: 3_000,
                                contributionEnd: 3_100,
                                ordinal: 0
                            ),
                            WorkBlockEvidenceInput(
                                activityId: tailActivityID,
                                contributionStart: 3_100,
                                contributionEnd: 3_150,
                                ordinal: 1
                            )
                        ]
                    )
                ],
                completion: completion
            )
        }.get()
        XCTAssertEqual(refreshed.count, 2)
        XCTAssertTrue(refreshed.contains { $0.id == protected.id })
        let tail = try XCTUnwrap(refreshed.first { $0.id != protected.id })
        XCTAssertEqual("\(tail.startTime)-\(tail.endTime)", "3100-3150")

        let persistedOverride = try awaitResult("fetch protected boundary after refresh") { completion in
            db.fetchWorkBlockOverride(workBlockId: protected.id, completion: completion)
        }.get()
        XCTAssertEqual(persistedOverride?.userTitle, "Edited protected context")
        XCTAssertEqual(persistedOverride?.userStartTime, 3_020)
        XCTAssertEqual(persistedOverride?.userEndTime, 3_080)

        let protectedEvidence = try awaitResult("fetch refreshed boundary evidence") { completion in
            db.fetchWorkBlockEvidence(workBlockId: protected.id, completion: completion)
        }.get()
        XCTAssertEqual(protectedEvidence.map(\.activityId), [protectedActivityID])
        XCTAssertEqual(
            protectedEvidence.map { "\($0.contributionStart)-\($0.contributionEnd)" },
            ["3000-3100"]
        )
        let tailEvidence = try awaitResult("fetch separated tail evidence") { completion in
            db.fetchWorkBlockEvidence(workBlockId: tail.id, completion: completion)
        }.get()
        XCTAssertEqual(tailEvidence.map(\.activityId), [tailActivityID])
        XCTAssertEqual(
            tailEvidence.map { "\($0.contributionStart)-\($0.contributionEnd)" },
            ["3100-3150"]
        )

        let inbox = try awaitResult("fetch protected boundary and tail review") { completion in
            db.fetchReviewInbox(through: 3_150, completion: completion)
        }.get()
        XCTAssertEqual(inbox.blocks.map(\.id), [protected.id, tail.id])
        XCTAssertEqual(
            inbox.blocks.map { "\($0.startTime)-\($0.endTime)" },
            ["3020-3080", "3100-3150"]
        )
        let completed = try awaitResult("complete protected boundary and tail review") { completion in
            db.completeReview(reviewedInbox: inbox, completion: completion)
        }.get()
        XCTAssertEqual(completed.snapshot.checkpointAfter, 3_150)
        let frozenEvidence = try completed.blocks.flatMap { block in
            try JSONDecoder().decode(
                [ReviewSnapshotEvidence].self,
                from: Data(block.evidenceSummaryJSON.utf8)
            )
        }
        XCTAssertEqual(Set(frozenEvidence.compactMap(\.activityId)), [protectedActivityID, tailActivityID])
    }

    func testDashboardDepartureGateProtectsUnsavedDraftsEditorsAndBusyOperations() {
        XCTAssertEqual(
            DashboardDepartureGate.decision(
                isLeaving: true,
                protection: .clean
            ),
            .proceed
        )

        let unsavedDraft = DashboardDepartureProtection(
            hasUnsavedChanges: true,
            hasPresentedEditor: false,
            isBusy: false
        )
        XCTAssertEqual(
            DashboardDepartureGate.decision(
                isLeaving: true,
                protection: unsavedDraft
            ),
            .confirmDiscard
        )
        XCTAssertEqual(
            DashboardDepartureGate.decision(
                isLeaving: false,
                protection: unsavedDraft
            ),
            .proceed,
            "Reopening the current destination must not trigger a discard prompt"
        )

        let busy = DashboardDepartureProtection(
            hasUnsavedChanges: true,
            hasPresentedEditor: true,
            isBusy: true
        )
        XCTAssertEqual(
            DashboardDepartureGate.decision(
                isLeaving: true,
                protection: busy
            ),
            .waitUntilIdle
        )

        let presentedEditor = DashboardDepartureProtection(
            hasUnsavedChanges: false,
            hasPresentedEditor: true,
            isBusy: false
        )
        XCTAssertEqual(
            DashboardDepartureGate.decision(
                isLeaving: true,
                protection: presentedEditor
            ),
            .stayInPresentedEditor,
            "A sheet-local draft must remain visible until the user saves or cancels it"
        )

        let preferencesDraft = PreferencesDepartureProtection(
            hasUnsavedChanges: true,
            hasPresentedEditor: false,
            isBusy: false
        )
        XCTAssertEqual(
            PreferencesDepartureGate.decision(
                isLeaving: true,
                protection: preferencesDraft
            ),
            .confirmDiscard
        )
        XCTAssertEqual(
            PreferencesDepartureGate.decision(
                isLeaving: false,
                protection: preferencesDraft
            ),
            .proceed
        )
        XCTAssertEqual(
            PreferencesDepartureGate.decision(
                isLeaving: true,
                protection: PreferencesDepartureProtection(
                    hasUnsavedChanges: true,
                    hasPresentedEditor: true,
                    isBusy: true
                )
            ),
            .waitUntilIdle
        )
        XCTAssertEqual(
            PreferencesDepartureProtection.combining([
                .clean,
                PreferencesDepartureProtection(
                    hasUnsavedChanges: true,
                    hasPresentedEditor: false,
                    isBusy: false
                ),
                PreferencesDepartureProtection(
                    hasUnsavedChanges: false,
                    hasPresentedEditor: true,
                    isBusy: true
                )
            ]),
            PreferencesDepartureProtection(
                hasUnsavedChanges: true,
                hasPresentedEditor: true,
                isBusy: true
            )
        )

        let originalTag = TagRow(id: 7, name: "Writing", color: " #336699 ")
        XCTAssertEqual(
            TagEditorDraftSnapshot(tag: originalTag),
            TagEditorDraftSnapshot(name: " Writing ", colorHex: "#336699")
        )
        XCTAssertNotEqual(
            TagEditorDraftSnapshot(tag: originalTag),
            TagEditorDraftSnapshot(name: "Deep Work", colorHex: "#336699")
        )

        let originalRule = RuleRow(
            id: 9,
            name: "Writing apps",
            enabled: true,
            matchBundleId: "com.example.writer",
            matchAppName: nil,
            matchWindowTitle: " Draft ",
            matchMode: .contains,
            tagId: 7,
            priority: 2
        )
        XCTAssertEqual(
            RuleEditorDraftSnapshot(rule: originalRule),
            RuleEditorDraftSnapshot(
                originalName: originalRule.name,
                name: "   ",
                enabled: true,
                matchBundleId: " com.example.writer ",
                matchAppName: "",
                matchWindowTitle: "Draft",
                matchMode: .contains,
                tagId: 7,
                priority: 2
            ),
            "Whitespace-only values should match the exact normalized save payload."
        )
        XCTAssertNotEqual(
            RuleEditorDraftSnapshot(rule: originalRule),
            RuleEditorDraftSnapshot(
                originalName: originalRule.name,
                name: originalRule.name,
                enabled: false,
                matchBundleId: originalRule.matchBundleId,
                matchAppName: originalRule.matchAppName,
                matchWindowTitle: originalRule.matchWindowTitle,
                matchMode: originalRule.matchMode,
                tagId: originalRule.tagId,
                priority: originalRule.priority
            )
        )
    }

    func testPendingReviewProjectionUpdateWaitsForDraftThenAdvancesCutoff() throws {
        var state = PendingReviewProjectionUpdateState()

        XCTAssertNil(state.receive(
            completedProjection: CompletedWorkBlockProjection(cutoff: 200, revision: 1),
            currentCutoff: 100,
            canApply: false
        ))
        XCTAssertEqual(state.pendingCutoff, 200)
        XCTAssertTrue(state.hasPending)

        XCTAssertNil(state.receive(
            completedProjection: CompletedWorkBlockProjection(cutoff: 180, revision: 2),
            currentCutoff: 100,
            canApply: false
        ))
        XCTAssertEqual(state.pendingCutoff, 200, "A later observer must not shrink queued work")
        XCTAssertNil(state.takePendingIfReady(currentCutoff: 100, canApply: false))

        let queued = state.takePendingIfReady(currentCutoff: 100, canApply: true)
        XCTAssertEqual(queued, CompletedWorkBlockProjection(cutoff: 200, revision: 2))
        XCTAssertNil(state.pendingCutoff)
        XCTAssertTrue(state.markApplied(
            try XCTUnwrap(queued),
            loadedCutoff: 200
        ))

        let sameCutoffUpdate = state.receive(
            completedProjection: CompletedWorkBlockProjection(cutoff: 200, revision: 3),
            currentCutoff: 200,
            canApply: true
        )
        XCTAssertEqual(
            sameCutoffUpdate,
            CompletedWorkBlockProjection(cutoff: 200, revision: 3),
            "A newer projection in the same second must still reload changed content"
        )
        state.restore(try XCTUnwrap(sameCutoffUpdate))
        XCTAssertTrue(state.hasPending, "A failed read must retain the exact projection revision")
        let retried = state.takePendingIfReady(currentCutoff: 200, canApply: true)
        XCTAssertEqual(retried, sameCutoffUpdate)
        XCTAssertTrue(state.markApplied(
            try XCTUnwrap(retried),
            loadedCutoff: 200
        ))
        XCTAssertFalse(state.hasPending)
        XCTAssertNil(state.receive(
            completedProjection: CompletedWorkBlockProjection(cutoff: 250, revision: 3),
            currentCutoff: 200,
            canApply: true
        ), "An already applied projection revision must not replay")

        XCTAssertNil(state.receive(
            completedProjection: CompletedWorkBlockProjection(cutoff: 300, revision: 4),
            currentCutoff: 250,
            canApply: false
        ))
        XCTAssertTrue(state.hasPending)
        let coalescedLargerUpdate = try XCTUnwrap(
            state.takePendingIfReady(currentCutoff: 250, canApply: true)
        )
        state.restore(coalescedLargerUpdate)
        XCTAssertFalse(
            state.markApplied(coalescedLargerUpdate, loadedCutoff: 250),
            "A smaller caller cutoff must not acknowledge a coalesced larger projection"
        )
        XCTAssertTrue(state.hasPending)

        let deferredReload = PendingReviewDeferredInboxReload(
            cutoff: 200,
            reprojectAfterOverlapRepair: false
        ).merging(cutoff: 250, reprojectAfterOverlapRepair: true)
        XCTAssertEqual(deferredReload.cutoff, 250)
        XCTAssertTrue(deferredReload.reprojectAfterOverlapRepair)

        XCTAssertEqual(
            PendingReviewRecoveryState.afterPersistedInboxLoadFailure(
                requiresConfirmation: true
            ),
            .refreshFailed,
            "A failed changed-review fallback must leave the busy state"
        )
        XCTAssertEqual(
            PendingReviewRecoveryState.afterPersistedInboxLoadFailure(
                requiresConfirmation: false
            ),
            .ready
        )
    }

    func testPendingReviewEmptyCaptureStateNeverPresentsFailureAsRecording() {
        XCTAssertEqual(
            PendingReviewEmptyCaptureMode.resolve(.captureSaveFailed),
            .captureFailed
        )
        XCTAssertEqual(
            PendingReviewEmptyCaptureMode.resolve(.paused),
            .paused
        )
        XCTAssertEqual(
            PendingReviewEmptyCaptureMode.resolve(.recording),
            .recording
        )
    }

    func testPendingReviewCompletionRequiresPersistedDrafts() {
        let start = Date(timeIntervalSince1970: 100)
        let end = Date(timeIntervalSince1970: 200)
        let now = Date(timeIntervalSince1970: 300)
        XCTAssertTrue(ManualWorkBlockSubmissionGate.canSubmit(
            title: "Manual context",
            start: start,
            end: end,
            now: now,
            isSaving: false
        ))
        XCTAssertFalse(ManualWorkBlockSubmissionGate.canSubmit(
            title: "Manual context",
            start: start,
            end: end,
            now: now,
            isSaving: true
        ))
        XCTAssertFalse(ManualWorkBlockSubmissionGate.canSubmit(
            title: "   ",
            start: start,
            end: end,
            now: now,
            isSaving: false
        ))
        XCTAssertFalse(ManualWorkBlockSubmissionGate.canSubmit(
            title: "Manual context",
            start: end,
            end: start,
            now: now,
            isSaving: false
        ))

        XCTAssertTrue(PendingReviewCompletionGate.canComplete(
            hasPendingWork: true,
            isLoading: false,
            isCompleting: false,
            isApplyingStructuralEdit: false,
            dirtyBlockCount: 0,
            savingBlockCount: 0
        ))
        XCTAssertFalse(PendingReviewCompletionGate.canComplete(
            hasPendingWork: true,
            isLoading: false,
            isCompleting: false,
            isApplyingStructuralEdit: false,
            dirtyBlockCount: 1,
            savingBlockCount: 0
        ))
        XCTAssertFalse(PendingReviewCompletionGate.canComplete(
            hasPendingWork: true,
            isLoading: false,
            isCompleting: false,
            isApplyingStructuralEdit: false,
            dirtyBlockCount: 0,
            savingBlockCount: 1
        ))
        XCTAssertFalse(PendingReviewCompletionGate.canComplete(
            hasPendingWork: true,
            isLoading: true,
            isCompleting: false,
            isApplyingStructuralEdit: false,
            dirtyBlockCount: 0,
            savingBlockCount: 0
        ))
        XCTAssertFalse(
            PendingReviewCompletedHandoffPresentation.showsAction(
                hasCompletedReviewFocus: false
            )
        )
        XCTAssertTrue(
            PendingReviewCompletedHandoffPresentation.showsAction(
                hasCompletedReviewFocus: true
            )
        )

        let persisted = ReviewInboxBlock(
            id: 1,
            originalStartTime: 100,
            originalEndTime: 200,
            startTime: 100,
            endTime: 200,
            title: "Persisted title",
            tagId: nil,
            tagName: nil,
            source: .manual,
            algorithmVersion: "manual-v1",
            inferredTitle: "Persisted title",
            inferredTagId: nil,
            primaryAppName: nil,
            evidenceCount: 0,
            hasUserOverride: false,
            hasBoundaryOverride: false
        )
        let adjacent = ReviewInboxBlock(
            id: 2,
            originalStartTime: 200,
            originalEndTime: 250,
            startTime: 200,
            endTime: 250,
            title: "Adjacent",
            tagId: nil,
            tagName: nil,
            source: .manual,
            algorithmVersion: "manual-v1",
            inferredTitle: "Adjacent",
            inferredTagId: nil,
            primaryAppName: nil,
            evidenceCount: 0,
            hasUserOverride: false,
            hasBoundaryOverride: false
        )
        let gapped = ReviewInboxBlock(
            id: 3,
            originalStartTime: 201,
            originalEndTime: 250,
            startTime: 201,
            endTime: 250,
            title: "Gapped",
            tagId: nil,
            tagName: nil,
            source: .manual,
            algorithmVersion: "manual-v1",
            inferredTitle: "Gapped",
            inferredTagId: nil,
            primaryAppName: nil,
            evidenceCount: 0,
            hasUserOverride: false,
            hasBoundaryOverride: false
        )

        XCTAssertFalse(ManualWorkBlockSubmissionGate.canSubmit(
            title: "Before checkpoint",
            start: Date(timeIntervalSince1970: 100),
            end: Date(timeIntervalSince1970: 150),
            now: now,
            isSaving: false,
            earliestAllowed: Date(timeIntervalSince1970: 120)
        ))
        XCTAssertFalse(ManualWorkBlockSubmissionGate.canSubmit(
            title: "Overlapping",
            start: Date(timeIntervalSince1970: 150),
            end: Date(timeIntervalSince1970: 225),
            now: now,
            isSaving: false,
            occupiedRanges: [100..<200]
        ))
        XCTAssertTrue(ManualWorkBlockSubmissionGate.canSubmit(
            title: "Exactly adjacent",
            start: Date(timeIntervalSince1970: 200),
            end: Date(timeIntervalSince1970: 250),
            now: now,
            isSaving: false,
            occupiedRanges: [100..<200]
        ))
        XCTAssertEqual(
            ManualWorkBlockSuggestion.latestAvailable(
                now: 400,
                searchStart: 100,
                occupiedRanges: [100..<200, 250..<400]
            ),
            ManualWorkBlockSuggestion(start: 200, end: 250)
        )
        XCTAssertEqual(
            ManualWorkBlockSuggestion.latestAvailable(
                now: 400,
                searchStart: 100,
                occupiedRanges: [100..<200, 250..<300]
            ),
            ManualWorkBlockSuggestion(start: 300, end: 400)
        )
        XCTAssertNil(ManualWorkBlockSuggestion.latestAvailable(
            now: 400,
            searchStart: 100,
            occupiedRanges: [100..<400]
        ))
        XCTAssertEqual(
            ManualWorkBlockSuggestion.latestAvailable(
                now: 4_000,
                searchStart: nil,
                occupiedRanges: []
            ),
            ManualWorkBlockSuggestion(start: 400, end: 4_000)
        )
        XCTAssertEqual(
            ManualWorkBlockSuggestion.reviewSearchStart(
                checkpoint: nil,
                rangeStart: 400,
                hasBlocks: true
            ),
            -3_200
        )
        XCTAssertEqual(
            ManualWorkBlockSuggestion.reviewSearchStart(
                checkpoint: 100,
                rangeStart: 400,
                hasBlocks: true
            ),
            100
        )
        XCTAssertNil(ManualWorkBlockSuggestion.reviewSearchStart(
            checkpoint: nil,
            rangeStart: 400,
            hasBlocks: false
        ))
        XCTAssertEqual(
            ManualWorkBlockSuggestion.latestAvailable(
                now: 4_010,
                searchStart: -3_200,
                occupiedRanges: [400..<4_000]
            ),
            ManualWorkBlockSuggestion(start: -3_200, end: 400)
        )

        XCTAssertTrue(PendingReviewMergeGate.canMerge(
            selectedBlockCount: 2,
            blocks: [persisted, adjacent]
        ))
        XCTAssertFalse(PendingReviewMergeGate.canMerge(
            selectedBlockCount: 2,
            blocks: [persisted, gapped]
        ))
        XCTAssertFalse(PendingReviewMergeGate.canMerge(
            selectedBlockCount: 3,
            blocks: [persisted, adjacent]
        ))

        XCTAssertEqual(
            PendingReviewBoundaryOverrideIntent.make(
                originalStart: 100,
                originalEnd: 200,
                effectiveStart: 100,
                effectiveEnd: 200
            ),
            PendingReviewBoundaryOverrideIntent(startTime: nil, endTime: nil)
        )
        XCTAssertEqual(
            PendingReviewBoundaryOverrideIntent.make(
                originalStart: 100,
                originalEnd: 200,
                effectiveStart: 110,
                effectiveEnd: 200
            ),
            PendingReviewBoundaryOverrideIntent(startTime: 110, endTime: 200)
        )
        XCTAssertEqual(
            PendingReviewBoundaryOverrideIntent.make(
                originalStart: 100,
                originalEnd: 200,
                effectiveStart: 100,
                effectiveEnd: 190
            ),
            PendingReviewBoundaryOverrideIntent(startTime: 100, endTime: 190)
        )

        let clippedTail = ReviewInboxBlock(
            id: 7,
            originalStartTime: 100,
            originalEndTime: 200,
            startTime: 100,
            endTime: 200,
            title: "Still continuing",
            tagId: nil,
            tagName: nil,
            source: .inferred,
            algorithmVersion: "preview-v1",
            inferredTitle: "Still continuing",
            inferredTagId: nil,
            primaryAppName: nil,
            evidenceCount: 0,
            hasUserOverride: false,
            hasBoundaryOverride: false,
            unclippedOriginalStartTime: 100,
            unclippedOriginalEndTime: 260,
            unclippedStartTime: 100,
            unclippedEndTime: 260
        )
        XCTAssertTrue(clippedTail.hasClippedBoundary)
        XCTAssertEqual(
            PendingReviewBoundarySubmission.make(
                block: clippedTail,
                submittedStart: 110,
                submittedEnd: 200
            ),
            PendingReviewBoundarySubmission(startTime: 110, endTime: 260)
        )
        XCTAssertEqual(
            PendingReviewBoundarySubmission.make(
                block: clippedTail,
                submittedStart: 100,
                submittedEnd: 190
            ),
            PendingReviewBoundarySubmission(startTime: 100, endTime: 190)
        )
        XCTAssertEqual(
            PendingReviewBoundarySubmission.observed(block: clippedTail),
            PendingReviewBoundarySubmission(startTime: 100, endTime: 260)
        )

        let changedPersistedTail = ReviewInboxBlock(
            id: 7,
            originalStartTime: 100,
            originalEndTime: 200,
            startTime: 100,
            endTime: 200,
            title: "Still continuing",
            tagId: nil,
            tagName: nil,
            source: .inferred,
            algorithmVersion: "preview-v1",
            inferredTitle: "Still continuing",
            inferredTagId: nil,
            primaryAppName: nil,
            evidenceCount: 0,
            hasUserOverride: false,
            hasBoundaryOverride: false,
            unclippedOriginalStartTime: 100,
            unclippedOriginalEndTime: 270,
            unclippedStartTime: 100,
            unclippedEndTime: 270
        )
        XCTAssertTrue(changedPersistedTail.matchesVisiblePreview(clippedTail))
        XCTAssertNotEqual(changedPersistedTail, clippedTail)

        let shiftedFirst = ReviewInboxBlock(
            id: 12,
            originalStartTime: 100,
            originalEndTime: 200,
            startTime: 110,
            endTime: 200,
            title: "Shifted first block",
            tagId: nil,
            tagName: nil,
            source: .inferred,
            algorithmVersion: "preview-v1",
            inferredTitle: "Shifted first block",
            inferredTagId: nil,
            primaryAppName: nil,
            evidenceCount: 0,
            hasUserOverride: true,
            hasBoundaryOverride: true,
            unclippedOriginalStartTime: 100,
            unclippedOriginalEndTime: 260,
            unclippedStartTime: 110,
            unclippedEndTime: 260
        )
        let observedFirstWindow = PendingReviewBoundaryWindow.make(
            block: shiftedFirst,
            blocks: [shiftedFirst],
            rangeStart: 110,
            rangeEnd: 200
        )
        XCTAssertFalse(observedFirstWindow.requiresRecovery)
        XCTAssertEqual(observedFirstWindow.minimum, 100)
        XCTAssertTrue(observedFirstWindow.allowsObservedEndBeyondMaximum)
        XCTAssertTrue(PendingReviewObservedBoundaryAvailability.canUse(
            block: shiftedFirst,
            window: observedFirstWindow
        ))

        let checkpointWindow = PendingReviewBoundaryWindow.make(
            block: shiftedFirst,
            blocks: [shiftedFirst],
            rangeStart: 110,
            rangeEnd: 200,
            checkpoint: 110
        )
        XCTAssertEqual(checkpointWindow.minimum, 110)
        XCTAssertFalse(PendingReviewObservedBoundaryAvailability.canUse(
            block: shiftedFirst,
            window: checkpointWindow
        ))

        let previousNeighbor = ReviewInboxBlock(
            id: 13,
            originalStartTime: 50,
            originalEndTime: 110,
            startTime: 50,
            endTime: 110,
            title: "Previous neighbor",
            tagId: nil,
            tagName: nil,
            source: .manual,
            algorithmVersion: "manual-v1",
            inferredTitle: "Previous neighbor",
            inferredTagId: nil,
            primaryAppName: nil,
            evidenceCount: 0,
            hasUserOverride: false,
            hasBoundaryOverride: false
        )
        let neighborWindow = PendingReviewBoundaryWindow.make(
            block: shiftedFirst,
            blocks: [previousNeighbor, shiftedFirst],
            rangeStart: 50,
            rangeEnd: 200
        )
        XCTAssertFalse(neighborWindow.requiresRecovery)
        XCTAssertEqual(neighborWindow.minimum, 110)
        XCTAssertFalse(PendingReviewObservedBoundaryAvailability.canUse(
            block: shiftedFirst,
            window: neighborWindow
        ))

        let exactPreviousNeighbor = ReviewInboxBlock(
            id: 14,
            originalStartTime: 50,
            originalEndTime: 100,
            startTime: 50,
            endTime: 100,
            title: "Exactly adjacent previous neighbor",
            tagId: nil,
            tagName: nil,
            source: .manual,
            algorithmVersion: "manual-v1",
            inferredTitle: "Exactly adjacent previous neighbor",
            inferredTagId: nil,
            primaryAppName: nil,
            evidenceCount: 0,
            hasUserOverride: false,
            hasBoundaryOverride: false
        )
        let exactNeighborWindow = PendingReviewBoundaryWindow.make(
            block: shiftedFirst,
            blocks: [exactPreviousNeighbor, shiftedFirst],
            rangeStart: 50,
            rangeEnd: 200
        )
        XCTAssertEqual(exactNeighborWindow.minimum, 100)
        XCTAssertTrue(PendingReviewObservedBoundaryAvailability.canUse(
            block: shiftedFirst,
            window: exactNeighborWindow
        ))
        XCTAssertFalse(PendingReviewObservedBoundaryAvailability.canUse(
            block: clippedTail,
            window: observedFirstWindow
        ))

        let legacyOverlap = ReviewInboxBlock(
            id: 4,
            originalStartTime: 100,
            originalEndTime: 200,
            startTime: 100,
            endTime: 200,
            title: "Legacy overlap",
            tagId: nil,
            tagName: nil,
            source: .inferred,
            algorithmVersion: "legacy-v1",
            inferredTitle: "Legacy overlap",
            inferredTagId: nil,
            primaryAppName: nil,
            evidenceCount: 0,
            hasUserOverride: false,
            hasBoundaryOverride: false
        )
        let overlappingPrevious = ReviewInboxBlock(
            id: 5,
            originalStartTime: 50,
            originalEndTime: 120,
            startTime: 50,
            endTime: 120,
            title: "Previous",
            tagId: nil,
            tagName: nil,
            source: .inferred,
            algorithmVersion: "legacy-v1",
            inferredTitle: "Previous",
            inferredTagId: nil,
            primaryAppName: nil,
            evidenceCount: 0,
            hasUserOverride: false,
            hasBoundaryOverride: false
        )
        let recoveryWindow = PendingReviewBoundaryWindow.make(
            block: legacyOverlap,
            blocks: [overlappingPrevious, legacyOverlap, adjacent],
            rangeStart: 0,
            rangeEnd: 300
        )
        XCTAssertEqual(recoveryWindow.minimum, 120)
        XCTAssertEqual(recoveryWindow.maximum, 200)
        XCTAssertEqual(recoveryWindow.suggestedStart, 120)
        XCTAssertEqual(recoveryWindow.suggestedEnd, 200)
        XCTAssertTrue(recoveryWindow.requiresRecovery)
        XCTAssertEqual(
            PendingReviewOverlapRecovery.affectedBlockIDs(
                in: [overlappingPrevious, legacyOverlap, adjacent]
            ),
            Set([overlappingPrevious.id, legacyOverlap.id])
        )

        let nestedCover = ReviewInboxBlock(
            id: 8,
            originalStartTime: 0,
            originalEndTime: 300,
            startTime: 0,
            endTime: 300,
            title: "Nested cover",
            tagId: nil,
            tagName: nil,
            source: .inferred,
            algorithmVersion: "legacy-v1",
            inferredTitle: "Nested cover",
            inferredTagId: nil,
            primaryAppName: nil,
            evidenceCount: 0,
            hasUserOverride: false,
            hasBoundaryOverride: false
        )
        let nestedInterior = ReviewInboxBlock(
            id: 9,
            originalStartTime: 100,
            originalEndTime: 150,
            startTime: 100,
            endTime: 150,
            title: "Nested interior",
            tagId: nil,
            tagName: nil,
            source: .inferred,
            algorithmVersion: "legacy-v1",
            inferredTitle: "Nested interior",
            inferredTagId: nil,
            primaryAppName: nil,
            evidenceCount: 0,
            hasUserOverride: false,
            hasBoundaryOverride: false
        )
        let nestedTarget = ReviewInboxBlock(
            id: 10,
            originalStartTime: 160,
            originalEndTime: 200,
            startTime: 160,
            endTime: 200,
            title: "Nested target",
            tagId: nil,
            tagName: nil,
            source: .inferred,
            algorithmVersion: "legacy-v1",
            inferredTitle: "Nested target",
            inferredTagId: nil,
            primaryAppName: nil,
            evidenceCount: 0,
            hasUserOverride: false,
            hasBoundaryOverride: false
        )
        let afterNested = ReviewInboxBlock(
            id: 11,
            originalStartTime: 400,
            originalEndTime: 450,
            startTime: 400,
            endTime: 450,
            title: "After nested",
            tagId: nil,
            tagName: nil,
            source: .inferred,
            algorithmVersion: "legacy-v1",
            inferredTitle: "After nested",
            inferredTagId: nil,
            primaryAppName: nil,
            evidenceCount: 0,
            hasUserOverride: false,
            hasBoundaryOverride: false
        )
        let nestedWindow = PendingReviewBoundaryWindow.make(
            block: nestedTarget,
            blocks: [nestedTarget, afterNested, nestedInterior, nestedCover],
            rangeStart: 0,
            rangeEnd: 500
        )
        XCTAssertEqual(nestedWindow.minimum, 300)
        XCTAssertEqual(nestedWindow.maximum, 400)
        XCTAssertEqual(nestedWindow.suggestedStart, 300)
        XCTAssertEqual(nestedWindow.suggestedEnd, 301)
        XCTAssertTrue(nestedWindow.requiresRecovery)
        XCTAssertEqual(
            PendingReviewOverlapRecovery.affectedBlockIDs(
                in: [nestedTarget, nestedInterior, nestedCover]
            ),
            Set([nestedCover.id, nestedInterior.id, nestedTarget.id])
        )
        XCTAssertTrue(PendingReviewOverlapRecovery.shouldLoadPersistedInbox(
            after: ReviewDomainError.pendingWorkBlocksOverlap
        ))
        XCTAssertFalse(PendingReviewOverlapRecovery.shouldLoadPersistedInbox(
            after: ReviewDomainError.invalidRange
        ))
        XCTAssertTrue(PendingReviewOverlapRecovery.shouldReproject(
            wasRepairing: true,
            stillRepairing: false,
            afterSuccessfulRepairSave: true
        ))
        for state in [
            (wasRepairing: false, stillRepairing: false, afterSave: true),
            (wasRepairing: true, stillRepairing: true, afterSave: true),
            (wasRepairing: true, stillRepairing: false, afterSave: false)
        ] {
            XCTAssertFalse(PendingReviewOverlapRecovery.shouldReproject(
                wasRepairing: state.wasRepairing,
                stillRepairing: state.stillRepairing,
                afterSuccessfulRepairSave: state.afterSave
            ))
        }

        let degenerateWindow = PendingReviewBoundaryWindow.make(
            block: legacyOverlap,
            blocks: [
                ReviewInboxBlock(
                    id: 6,
                    originalStartTime: 40,
                    originalEndTime: 240,
                    startTime: 40,
                    endTime: 240,
                    title: "Wide previous",
                    tagId: nil,
                    tagName: nil,
                    source: .inferred,
                    algorithmVersion: "legacy-v1",
                    inferredTitle: "Wide previous",
                    inferredTagId: nil,
                    primaryAppName: nil,
                    evidenceCount: 0,
                    hasUserOverride: false,
                    hasBoundaryOverride: false
                ),
                legacyOverlap,
                gapped
            ],
            rangeStart: 0,
            rangeEnd: 300
        )
        XCTAssertEqual(degenerateWindow.minimum, 0)
        XCTAssertEqual(degenerateWindow.maximum, 300)
        XCTAssertTrue(degenerateWindow.requiresRecovery)
        XCTAssertFalse(
            PendingReviewBlockDraft(title: "Persisted title", tagID: nil)
                .isDirty(comparedTo: persisted)
        )
        XCTAssertTrue(
            PendingReviewBlockDraft(title: "Visible unsaved title", tagID: nil)
                .isDirty(comparedTo: persisted)
        )

        let externallyUpdated = ReviewInboxBlock(
            id: persisted.id,
            originalStartTime: persisted.originalStartTime,
            originalEndTime: persisted.originalEndTime,
            startTime: persisted.startTime,
            endTime: persisted.endTime,
            title: "Externally updated title",
            tagId: 42,
            tagName: "Updated tag",
            source: persisted.source,
            algorithmVersion: persisted.algorithmVersion,
            inferredTitle: persisted.inferredTitle,
            inferredTagId: persisted.inferredTagId,
            primaryAppName: persisted.primaryAppName,
            evidenceCount: persisted.evidenceCount,
            hasUserOverride: true,
            hasBoundaryOverride: persisted.hasBoundaryOverride
        )
        XCTAssertEqual(
            PendingReviewBlockDraft(title: persisted.title, tagID: persisted.tagId)
                .reconciling(previous: persisted, updated: externallyUpdated),
            PendingReviewBlockDraft(
                title: externallyUpdated.title,
                tagID: externallyUpdated.tagId
            )
        )
        let unsavedDraft = PendingReviewBlockDraft(title: "Keep my draft", tagID: nil)
        XCTAssertEqual(
            unsavedDraft.reconciling(previous: persisted, updated: externallyUpdated),
            unsavedDraft
        )

        XCTAssertFalse(
            PendingReviewRecoveryState.ready.requiresConfirmationAfterRefresh(
                explicitRecovery: false
            )
        )
        XCTAssertTrue(
            PendingReviewRecoveryState.ready.requiresConfirmationAfterRefresh(
                explicitRecovery: true
            )
        )
        for state in [
            PendingReviewRecoveryState.refreshingChangedReview,
            .updatedNeedsConfirmation,
            .refreshFailed
        ] {
            XCTAssertTrue(state.requiresConfirmationAfterRefresh(explicitRecovery: false))
        }
    }

    func testCompleteReviewFreezesEffectiveSnapshotAndAdvancesCheckpointAtomically() throws {
        let db = makeTestDatabase("review-domain-complete")
        let draftRows = try awaitResult("insert review draft") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 2_000,
                rangeEnd: 2_200,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 2_000,
                        endTime: 2_100,
                        algorithmVersion: "review-v1",
                        inferredTitle: "Inferred title",
                        inferredTagId: nil,
                        primaryAppName: "Safari",
                        evidence: [
                            WorkBlockEvidenceInput(
                                activityId: nil,
                                contributionStart: 2_000,
                                contributionEnd: 2_100,
                                ordinal: 0
                            )
                        ]
                    )
                ],
                completion: completion
            )
        }.get()
        let workBlock = try XCTUnwrap(draftRows.first)

        _ = try awaitResult("override review draft") { completion in
            db.setWorkBlockOverride(
                workBlockId: workBlock.id,
                override: WorkBlockOverrideInput(
                    userTitle: "  Final title  ",
                    userStartTime: 2_010,
                    userEndTime: 2_090,
                    tagMode: .cleared
                ),
                completion: completion
            )
        }.get()

        let pointNoteID = try awaitResult("insert point note for review snapshot") { completion in
            db.insertMarker(
                timestamp: 2_020,
                text: "Decision captured at review time",
                completion: completion
            )
        }.get()
        let intervalNoteID = try awaitResult("start interval note for review snapshot") { completion in
            db.insertMarkerSpan(
                startTime: 2_030,
                text: "Customer call context",
                completion: completion
            )
        }.get()
        XCTAssertEqual(
            try awaitResult("finish interval note for review snapshot") { completion in
                db.endMarkerSpan(id: intervalNoteID, endTime: 2_070, completion: completion)
            }.get(),
            1
        )

        let reviewedInbox = try awaitResult("preview exact review inbox") { completion in
            db.fetchReviewInbox(through: 2_200, completion: completion)
        }.get()
        XCTAssertEqual(reviewedInbox.notes.map(\.text), [
            "Decision captured at review time",
            "Customer call context"
        ])

        let detail = try awaitResult("complete review") { completion in
            db.completeReview(
                reviewedInbox: reviewedInbox,
                overallNote: "  Weekly note  ",
                completedAt: Date(timeIntervalSince1970: 9_999),
                completion: completion
            )
        }.get()
        XCTAssertEqual(detail.snapshot.rangeStart, 2_010)
        XCTAssertEqual(detail.snapshot.rangeEnd, 2_200)
        XCTAssertEqual(detail.snapshot.completedAt, 9_999)
        XCTAssertEqual(detail.snapshot.overallNote, "Weekly note")
        XCTAssertEqual(detail.snapshot.checkpointAfter, 2_200)
        XCTAssertEqual(detail.snapshot.notesCaptureVersion, 1)
        XCTAssertEqual(detail.blocks.count, 1)
        XCTAssertEqual(detail.notes.count, 2)
        XCTAssertEqual(detail.notes.map(\.kind), [.point, .interval])
        XCTAssertEqual(detail.notes.map(\.sourceID), [pointNoteID, intervalNoteID])
        XCTAssertEqual(detail.notes.map(\.text), [
            "Decision captured at review time",
            "Customer call context"
        ])
        XCTAssertNil(detail.notes[0].endTime)
        XCTAssertEqual(detail.notes[1].sourceStartTime, 2_030)
        XCTAssertEqual(detail.notes[1].sourceEndTime, 2_070)
        XCTAssertEqual(detail.notes[1].startTime, 2_030)
        XCTAssertEqual(detail.notes[1].endTime, 2_070)

        let frozenBlock = try XCTUnwrap(detail.blocks.first)
        XCTAssertEqual(frozenBlock.sourceWorkBlockId, workBlock.id)
        XCTAssertEqual(frozenBlock.startTime, 2_010)
        XCTAssertEqual(frozenBlock.endTime, 2_090)
        XCTAssertEqual(frozenBlock.title, "Final title")
        XCTAssertNil(frozenBlock.tagId)
        XCTAssertEqual(frozenBlock.algorithmVersion, "review-v1")
        let evidence = try JSONDecoder().decode(
            [ReviewSnapshotEvidence].self,
            from: Data(frozenBlock.evidenceSummaryJSON.utf8)
        )
        XCTAssertEqual(evidence, [
            ReviewSnapshotEvidence(
                activityId: nil,
                contributionStart: 2_010,
                contributionEnd: 2_100,
                ordinal: 0
            )
        ])

        let checkpoint = try awaitResult("fetch checkpoint") { completion in
            db.latestReviewCheckpoint(completion: completion)
        }.get()
        XCTAssertEqual(checkpoint, 2_200)
        let remainingDrafts = try awaitResult("fetch remaining drafts") { completion in
            db.fetchDraftWorkBlocks(rangeStart: 2_000, rangeEnd: 2_200, completion: completion)
        }.get()
        XCTAssertTrue(remainingDrafts.isEmpty)

        let overrideResult = awaitResult("reject frozen override") { completion in
            db.setWorkBlockOverride(
                workBlockId: workBlock.id,
                override: WorkBlockOverrideInput(userTitle: "Too late"),
                completion: completion
            )
        }
        XCTAssertThrowsError(try overrideResult.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .reviewedWorkBlockIsFrozen)
        }

        let replacementResult = awaitResult("reject reviewed replacement") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 2_000,
                rangeEnd: 2_200,
                drafts: [],
                completion: completion
            )
        }
        XCTAssertThrowsError(try replacementResult.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .reviewedRangeIsFrozen(checkpoint: 2_200))
        }

        let nonContiguousResult = awaitResult("reject non-contiguous review") { completion in
            db.completeReview(
                rangeStart: 2_250,
                rangeEnd: 2_300,
                completion: completion
            )
        }
        XCTAssertThrowsError(try nonContiguousResult.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .nonContiguousReview(expectedStart: 2_200))
        }
        let snapshots = try awaitResult("fetch snapshots after rollback") { completion in
            db.fetchReviewSnapshots(completion: completion)
        }.get()
        XCTAssertEqual(snapshots.count, 1)

        _ = try awaitResult("edit live point note after review") { completion in
            db.updatePointNote(
                id: pointNoteID,
                expectedTimestamp: 2_020,
                expectedText: "Decision captured at review time",
                newTimestamp: 2_040,
                newText: "  Edited only in Notes  ",
                completion: completion
            )
        }.get()
        let stalePointEdit = awaitResult("reject stale point note editor") { completion in
            db.updatePointNote(
                id: pointNoteID,
                expectedTimestamp: 2_020,
                expectedText: "Decision captured at review time",
                newTimestamp: 2_050,
                newText: "Stale overwrite",
                completion: completion
            )
        }
        XCTAssertThrowsError(try stalePointEdit.get()) { error in
            XCTAssertEqual(error as? NoteUpdateError, .changedOrMissing)
        }
        let invalidPointEdit = awaitResult("reject blank point note edit") { completion in
            db.updatePointNote(
                id: pointNoteID,
                expectedTimestamp: 2_040,
                expectedText: "Edited only in Notes",
                newTimestamp: 2_040,
                newText: "   ",
                completion: completion
            )
        }
        XCTAssertThrowsError(try invalidPointEdit.get()) { error in
            XCTAssertEqual(error as? NoteUpdateError, .invalidContent)
        }

        _ = try awaitResult("edit live interval note after review") { completion in
            db.updateIntervalNote(
                id: intervalNoteID,
                expectedStartTime: 2_030,
                expectedEndTime: 2_070,
                expectedText: "Customer call context",
                newStartTime: 2_035,
                newEndTime: 2_075,
                newText: "  Edited interval only in Notes  ",
                completion: completion
            )
        }.get()
        let staleIntervalEdit = awaitResult("reject stale interval note editor") { completion in
            db.updateIntervalNote(
                id: intervalNoteID,
                expectedStartTime: 2_030,
                expectedEndTime: 2_070,
                expectedText: "Customer call context",
                newStartTime: 2_045,
                newEndTime: 2_080,
                newText: "Stale interval overwrite",
                completion: completion
            )
        }
        XCTAssertThrowsError(try staleIntervalEdit.get()) { error in
            XCTAssertEqual(error as? NoteUpdateError, .changedOrMissing)
        }
        let invalidIntervalEdit = awaitResult("reject inverted interval note edit") { completion in
            db.updateIntervalNote(
                id: intervalNoteID,
                expectedStartTime: 2_035,
                expectedEndTime: 2_075,
                expectedText: "Edited interval only in Notes",
                newStartTime: 2_080,
                newEndTime: 2_080,
                newText: "Invalid interval",
                completion: completion
            )
        }
        XCTAssertThrowsError(try invalidIntervalEdit.get()) { error in
            XCTAssertEqual(error as? NoteUpdateError, .invalidContent)
        }

        let editedPoint = try XCTUnwrap(
            fetchMarkers(db: db, rangeStart: 2_000, rangeEnd: 2_200).first
        )
        XCTAssertEqual(editedPoint.id, pointNoteID)
        XCTAssertEqual(editedPoint.timestamp, 2_040)
        XCTAssertEqual(editedPoint.text, "Edited only in Notes")
        let editedInterval = try XCTUnwrap(
            fetchMarkerSpans(db: db, rangeStart: 2_000, rangeEnd: 2_200).first
        )
        XCTAssertEqual(editedInterval.id, intervalNoteID)
        XCTAssertEqual(editedInterval.startTime, 2_035)
        XCTAssertEqual(editedInterval.endTime, 2_075)
        XCTAssertEqual(editedInterval.text, "Edited interval only in Notes")
        let frozenAfterLiveEdits = try XCTUnwrap(
            try awaitResult("fetch frozen snapshot after live note edits") { completion in
                db.fetchReviewSnapshot(id: detail.snapshot.id, completion: completion)
            }.get()
        )
        XCTAssertEqual(frozenAfterLiveEdits, detail)

        _ = try awaitResult("delete live point note after review") { completion in
            db.deleteMarker(id: pointNoteID, completion: completion)
        }.get()
        _ = try awaitResult("delete live interval note after review") { completion in
            db.deleteMarkerSpan(id: intervalNoteID, completion: completion)
        }.get()
        let frozenNoteHistory = try awaitResult("fetch frozen note timeline") { completion in
            db.fetchReviewNoteHistory(
                rangeStart: 2_000,
                rangeEnd: 2_200,
                completion: completion
            )
        }.get()
        XCTAssertEqual(frozenNoteHistory, detail.notes)
        XCTAssertTrue(fetchMarkers(db: db, rangeStart: 2_000, rangeEnd: 2_200).isEmpty)
        XCTAssertTrue(fetchMarkerSpans(db: db, rangeStart: 2_000, rangeEnd: 2_200).isEmpty)

        let fetchedDetail = try awaitResult("fetch frozen snapshot") { completion in
            db.fetchReviewSnapshot(id: detail.snapshot.id, completion: completion)
        }.get()
        XCTAssertEqual(fetchedDetail, detail)
    }

    func testCompleteReviewRejectsInboxChangedAfterPreviewWithoutAdvancingCheckpoint() throws {
        let db = makeTestDatabase("review-domain-stale-preview")
        let blockID = try awaitResult("create previewed manual block") { completion in
            db.createManualWorkBlock(
                startTime: 100,
                endTime: 200,
                title: "Previewed title",
                completion: completion
            )
        }.get()
        let preview = try awaitResult("fetch preview before concurrent edit") { completion in
            db.fetchReviewInbox(through: 250, completion: completion)
        }.get()
        XCTAssertEqual(preview.blocks.map(\.title), ["Previewed title"])

        _ = try awaitResult("change block after preview") { completion in
            db.setWorkBlockOverride(
                workBlockId: blockID,
                override: WorkBlockOverrideInput(userTitle: "Changed after preview"),
                completion: completion
            )
        }.get()

        let result = awaitResult("reject stale review preview") { completion in
            db.completeReview(
                reviewedInbox: preview,
                completion: completion
            )
        }
        XCTAssertThrowsError(try result.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .reviewInboxChanged)
        }

        let blockRefresh = try awaitResult("refresh preview after block edit") { completion in
            db.fetchReviewInbox(through: 250, completion: completion)
        }.get()
        XCTAssertEqual(blockRefresh.blocks.map(\.title), ["Changed after preview"])
        let pointNoteID = try awaitResult("add note after refreshed preview") { completion in
            db.insertMarker(
                timestamp: 150,
                text: "Added after preview",
                completion: completion
            )
        }.get()
        let addedNoteResult = awaitResult("reject preview after note was added") { completion in
            db.completeReview(reviewedInbox: blockRefresh, completion: completion)
        }
        XCTAssertThrowsError(try addedNoteResult.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .reviewInboxChanged)
        }

        let notePreview = try awaitResult("preview review with point note") { completion in
            db.fetchReviewInbox(through: 250, completion: completion)
        }.get()
        XCTAssertEqual(notePreview.notes.map(\.text), ["Added after preview"])
        _ = try awaitResult("edit note after preview") { completion in
            db.updatePointNote(
                id: pointNoteID,
                expectedTimestamp: 150,
                expectedText: "Added after preview",
                newTimestamp: 160,
                newText: "Changed after preview",
                completion: completion
            )
        }.get()
        let editedNoteResult = awaitResult("reject preview after note was edited") { completion in
            db.completeReview(reviewedInbox: notePreview, completion: completion)
        }
        XCTAssertThrowsError(try editedNoteResult.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .reviewInboxChanged)
        }

        let editedNotePreview = try awaitResult("preview edited point note") { completion in
            db.fetchReviewInbox(through: 250, completion: completion)
        }.get()
        XCTAssertEqual(editedNotePreview.notes.map(\.text), ["Changed after preview"])
        _ = try awaitResult("delete note after preview") { completion in
            db.deleteMarker(id: pointNoteID, completion: completion)
        }.get()
        let deletedNoteResult = awaitResult("reject preview after note was deleted") { completion in
            db.completeReview(reviewedInbox: editedNotePreview, completion: completion)
        }
        XCTAssertThrowsError(try deletedNoteResult.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .reviewInboxChanged)
        }

        let checkpoint = try awaitResult("checkpoint remains unchanged") { completion in
            db.latestReviewCheckpoint(completion: completion)
        }.get()
        XCTAssertNil(checkpoint)
        let snapshots = try awaitResult("no stale snapshot was committed") { completion in
            db.fetchReviewSnapshots(completion: completion)
        }.get()
        XCTAssertTrue(snapshots.isEmpty)
    }

    func testCompleteReviewRejectsActivityChangeHiddenByProtectedProjection() throws {
        let db = makeTestDatabase("review-domain-hidden-activity-digest")
        let originalActivityID = try insertTestActivity(
            db: db,
            start: 2_400,
            end: 2_500,
            appName: "Xcode",
            bundleId: "com.apple.dt.Xcode"
        )
        let projection = WorkBlockProjectionService.makeTestInstance(database: db)
        _ = try awaitResult("project initial protected review") { completion in
            projection.refreshNow(through: 2_500, completion: completion)
        }.get()
        let projected = try awaitResult("fetch projected block") { completion in
            db.fetchDraftWorkBlocks(
                rangeStart: 2_400,
                rangeEnd: 2_500,
                completion: completion
            )
        }.get()
        let protectedBlock = try XCTUnwrap(projected.first)
        _ = try awaitResult("protect projected block with user title") { completion in
            db.setWorkBlockOverride(
                workBlockId: protectedBlock.id,
                override: WorkBlockOverrideInput(userTitle: "Edited Xcode"),
                completion: completion
            )
        }.get()

        let preview = try awaitResult("fetch protected review preview") { completion in
            db.fetchReviewInbox(through: 2_500, completion: completion)
        }.get()
        XCTAssertEqual(preview.blocks.map(\.id), [protectedBlock.id])

        try db.execute(sql: """
        UPDATE Activities
        SET window_title = 'Changed after preview'
        WHERE id = \(originalActivityID);
        """)
        _ = try awaitResult("reproject hidden activity metadata change") { completion in
            projection.refreshNow(through: 2_500, completion: completion)
        }.get()
        let refreshed = try awaitResult("fetch review after hidden activity") { completion in
            db.fetchReviewInbox(through: 2_500, completion: completion)
        }.get()
        XCTAssertEqual(refreshed.blocks, preview.blocks)
        XCTAssertNotEqual(refreshed.activityDigest, preview.activityDigest)

        let result = awaitResult("reject digest-mismatched review") { completion in
            db.completeReview(reviewedInbox: preview, completion: completion)
        }
        XCTAssertThrowsError(try result.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .reviewInboxChanged)
        }
        XCTAssertNil(try awaitResult("hidden change leaves checkpoint unchanged") { completion in
            db.latestReviewCheckpoint(completion: completion)
        }.get())

        let completed = try awaitResult("complete refreshed activity digest") { completion in
            db.completeReview(reviewedInbox: refreshed, completion: completion)
        }.get()
        XCTAssertEqual(completed.snapshot.checkpointAfter, 2_500)
        XCTAssertEqual(try awaitResult("refreshed digest advances checkpoint") { completion in
            db.latestReviewCheckpoint(completion: completion)
        }.get(), 2_500)
    }

    func testFirstReviewRejectsEarlierBlockInsertedAfterPreview() throws {
        let db = makeTestDatabase("review-domain-earlier-after-preview")
        _ = try awaitResult("create initially earliest manual block") { completion in
            db.createManualWorkBlock(
                startTime: 200,
                endTime: 300,
                title: "Initially earliest",
                completion: completion
            )
        }.get()
        let preview = try awaitResult("fetch first review preview") { completion in
            db.fetchReviewInbox(through: 350, completion: completion)
        }.get()
        XCTAssertEqual(preview.rangeStart, 200)

        _ = try awaitResult("insert newly earlier manual block") { completion in
            db.createManualWorkBlock(
                startTime: 100,
                endTime: 150,
                title: "New unseen earlier block",
                completion: completion
            )
        }.get()

        let result = awaitResult("reject preview missing earlier block") { completion in
            db.completeReview(reviewedInbox: preview, completion: completion)
        }
        XCTAssertThrowsError(try result.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .reviewInboxChanged)
        }
        XCTAssertNil(try awaitResult("checkpoint remains nil") { completion in
            db.latestReviewCheckpoint(completion: completion)
        }.get())
        XCTAssertTrue(try awaitResult("no snapshot skips earlier block") { completion in
            db.fetchReviewSnapshots(completion: completion)
        }.get().isEmpty)
    }

    func testCompleteReviewPreservesManualBlockTailBeyondCutoff() throws {
        let db = makeTestDatabase("review-domain-manual-cutoff-tail")
        let originalID = try awaitResult("create spanning manual block") { completion in
            db.createManualWorkBlock(
                startTime: 100,
                endTime: 300,
                title: "Long manual focus",
                completion: completion
            )
        }.get()

        let first = try awaitResult("review manual prefix") { completion in
            db.completeReview(
                rangeStart: 100,
                rangeEnd: 200,
                completedAt: Date(timeIntervalSince1970: 500),
                completion: completion
            )
        }.get()
        XCTAssertEqual(first.blocks.count, 1)
        XCTAssertEqual(first.blocks.first?.sourceWorkBlockId, originalID)
        XCTAssertEqual(first.blocks.first?.startTime, 100)
        XCTAssertEqual(first.blocks.first?.endTime, 200)
        XCTAssertEqual(first.blocks.first?.title, "Long manual focus")

        let pendingTail = try awaitResult("fetch pending manual tail") { completion in
            db.fetchDraftWorkBlocks(rangeStart: 200, rangeEnd: 301, completion: completion)
        }.get()
        XCTAssertEqual(pendingTail.count, 1)
        let tail = try XCTUnwrap(pendingTail.first)
        XCTAssertNotEqual(tail.id, originalID)
        XCTAssertEqual(tail.startTime, 200)
        XCTAssertEqual(tail.endTime, 300)
        XCTAssertEqual(tail.source, .manual)
        XCTAssertEqual(tail.inferredTitle, "Long manual focus")

        let second = try awaitResult("review preserved manual tail") { completion in
            db.completeReview(
                rangeStart: 200,
                rangeEnd: 300,
                completedAt: Date(timeIntervalSince1970: 600),
                completion: completion
            )
        }.get()
        XCTAssertEqual(second.blocks.count, 1)
        XCTAssertEqual(second.blocks.first?.sourceWorkBlockId, tail.id)
        XCTAssertEqual(second.blocks.first?.startTime, 200)
        XCTAssertEqual(second.blocks.first?.endTime, 300)
        XCTAssertEqual(second.blocks.first?.title, "Long manual focus")
    }

    func testCompleteReviewClipsSnapshotAndResidualEvidenceAtCutoff() throws {
        let db = makeTestDatabase("review-domain-cutoff-evidence")
        _ = try awaitResult("insert spanning inferred block") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 100,
                rangeEnd: 300,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 100,
                        endTime: 300,
                        algorithmVersion: "cutoff-v1",
                        inferredTitle: "Spanning evidence",
                        evidence: [
                            WorkBlockEvidenceInput(
                                activityId: nil,
                                contributionStart: 100,
                                contributionEnd: 300,
                                ordinal: 0
                            )
                        ]
                    )
                ],
                completion: completion
            )
        }.get()

        let first = try awaitResult("review inferred prefix") { completion in
            db.completeReview(rangeStart: 100, rangeEnd: 200, completion: completion)
        }.get()
        let frozenEvidence = try JSONDecoder().decode(
            [ReviewSnapshotEvidence].self,
            from: Data(try XCTUnwrap(first.blocks.first?.evidenceSummaryJSON).utf8)
        )
        XCTAssertEqual(frozenEvidence.map(\.contributionStart), [100])
        XCTAssertEqual(frozenEvidence.map(\.contributionEnd), [200])

        let pendingTail = try awaitResult("fetch inferred evidence tail") { completion in
            db.fetchDraftWorkBlocks(rangeStart: 200, rangeEnd: 301, completion: completion)
        }.get()
        let tail = try XCTUnwrap(pendingTail.first)
        let tailEvidence = try awaitResult("fetch clipped tail evidence") { completion in
            db.fetchWorkBlockEvidence(workBlockId: tail.id, completion: completion)
        }.get()
        XCTAssertEqual(tailEvidence.map(\.contributionStart), [200])
        XCTAssertEqual(tailEvidence.map(\.contributionEnd), [300])
    }

    func testSplitWorkBlockUsesEffectiveBoundsAndPartitionsEvidence() throws {
        let db = makeTestDatabase("review-domain-split")
        let firstActivityID = try insertTestActivity(
            db: db,
            start: 100,
            end: 160,
            appName: "First evidence"
        )
        let secondActivityID = try insertTestActivity(
            db: db,
            start: 160,
            end: 200,
            appName: "Second evidence"
        )
        let rows = try awaitResult("insert splittable block") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 100,
                rangeEnd: 200,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 100,
                        endTime: 200,
                        algorithmVersion: "split-v1",
                        inferredTitle: "Inferred focus",
                        evidence: [
                            WorkBlockEvidenceInput(
                                activityId: firstActivityID,
                                contributionStart: 100,
                                contributionEnd: 160,
                                ordinal: 0
                            ),
                            WorkBlockEvidenceInput(
                                activityId: secondActivityID,
                                contributionStart: 160,
                                contributionEnd: 200,
                                ordinal: 1
                            )
                        ]
                    )
                ],
                completion: completion
            )
        }.get()
        let original = try XCTUnwrap(rows.first)
        _ = try awaitResult("set split source override") { completion in
            db.setWorkBlockOverride(
                workBlockId: original.id,
                override: WorkBlockOverrideInput(
                    userTitle: "User focus",
                    userStartTime: 110,
                    userEndTime: 190,
                    tagMode: .cleared
                ),
                completion: completion
            )
        }.get()

        let invalidBoundary = awaitResult("reject effective split boundary") { completion in
            db.splitWorkBlock(workBlockID: original.id, at: 110, completion: completion)
        }
        XCTAssertThrowsError(try invalidBoundary.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .splitPointOutsideEffectiveRange)
        }
        let unchanged = try awaitResult("fetch block after rejected split") { completion in
            db.fetchDraftWorkBlocks(rangeStart: 100, rangeEnd: 200, completion: completion)
        }.get()
        XCTAssertEqual(unchanged.map(\.id), [original.id])

        let split = try awaitResult("split effective work block") { completion in
            db.splitWorkBlock(workBlockID: original.id, at: 150, completion: completion)
        }.get()
        XCTAssertEqual(split.count, 2)
        XCTAssertEqual(split[0].id, original.id)
        XCTAssertEqual(split[0].startTime, 110)
        XCTAssertEqual(split[0].endTime, 150)
        XCTAssertEqual(split[1].startTime, 150)
        XCTAssertEqual(split[1].endTime, 190)

        for block in split {
            let override = try awaitResult("fetch split override") { completion in
                db.fetchWorkBlockOverride(workBlockId: block.id, completion: completion)
            }.get()
            XCTAssertEqual(override?.userTitle, "User focus")
            XCTAssertNil(override?.userStartTime)
            XCTAssertNil(override?.userEndTime)
            XCTAssertEqual(override?.tagMode, .cleared)
        }

        let leftEvidence = try awaitResult("fetch left split evidence") { completion in
            db.fetchWorkBlockEvidence(workBlockId: split[0].id, completion: completion)
        }.get()
        XCTAssertEqual(leftEvidence.map(\.activityId), [firstActivityID])
        XCTAssertEqual(leftEvidence.map(\.contributionStart), [110])
        XCTAssertEqual(leftEvidence.map(\.contributionEnd), [150])
        XCTAssertEqual(leftEvidence.map(\.ordinal), [0])

        let rightEvidence = try awaitResult("fetch right split evidence") { completion in
            db.fetchWorkBlockEvidence(workBlockId: split[1].id, completion: completion)
        }.get()
        XCTAssertEqual(rightEvidence.map(\.activityId), [firstActivityID, secondActivityID])
        XCTAssertEqual(rightEvidence.map(\.contributionStart), [150, 160])
        XCTAssertEqual(rightEvidence.map(\.contributionEnd), [160, 190])
        XCTAssertEqual(rightEvidence.map(\.ordinal), [0, 1])

        _ = try awaitResult("freeze split blocks") { completion in
            db.completeReview(rangeStart: 100, rangeEnd: 200, completion: completion)
        }.get()
        let frozenSplit = awaitResult("reject frozen split") { completion in
            db.splitWorkBlock(workBlockID: split[0].id, at: 130, completion: completion)
        }
        XCTAssertThrowsError(try frozenSplit.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .reviewedWorkBlockIsFrozen)
        }
        let frozenMerge = awaitResult("reject frozen merge") { completion in
            db.mergeWorkBlocks(
                workBlockIDs: split.map(\.id),
                input: WorkBlockMergeInput(userTitle: "Too late"),
                completion: completion
            )
        }
        XCTAssertThrowsError(try frozenMerge.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .reviewedWorkBlockIsFrozen)
        }
    }

    func testSplitWithoutSemanticOverrideSurvivesProjectionRefresh() throws {
        let db = makeTestDatabase("review-domain-split-projection-protection")
        _ = try insertTestActivity(
            db: db,
            start: 30_000,
            end: 30_120,
            appName: "Single inferred session",
            bundleId: "com.example.structural-split"
        )
        let projection = WorkBlockProjectionService.makeTestInstance(database: db)
        let projected = try awaitResult("project source before structural split") { completion in
            projection.refreshNow(through: 30_120, completion: completion)
        }.get()
        let source = try XCTUnwrap(projected.first)
        XCTAssertEqual(projected.count, 1)
        XCTAssertNil(try awaitResult("verify source has no semantic override") { completion in
            db.fetchWorkBlockOverride(workBlockId: source.id, completion: completion)
        }.get())

        let split = try awaitResult("split inferred source without override") { completion in
            db.splitWorkBlock(workBlockID: source.id, at: 30_060, completion: completion)
        }.get()
        XCTAssertEqual(split.map(\.id).first, source.id)
        XCTAssertEqual(split.map(\.startTime), [30_000, 30_060])
        XCTAssertEqual(split.map(\.endTime), [30_060, 30_120])
        XCTAssertEqual(
            try db.fetchCount(sql: "SELECT COUNT(*) FROM WorkBlockStructuralEdits;"),
            2
        )
        for block in split {
            XCTAssertNil(try awaitResult("split half keeps empty semantic override") { completion in
                db.fetchWorkBlockOverride(workBlockId: block.id, completion: completion)
            }.get())
            XCTAssertNil(try awaitResult("all-inherit reset leaves structural intent") { completion in
                db.setWorkBlockOverride(
                    workBlockId: block.id,
                    override: WorkBlockOverrideInput(),
                    completion: completion
                )
            }.get())
        }

        let refreshed = try awaitResult("refresh projection after structural split") { completion in
            projection.refreshNow(through: 30_120, completion: completion)
        }.get()
        XCTAssertEqual(refreshed.map(\.id), split.map(\.id))
        XCTAssertEqual(refreshed.map(\.startTime), [30_000, 30_060])
        XCTAssertEqual(refreshed.map(\.endTime), [30_060, 30_120])
        XCTAssertEqual(
            try db.fetchCount(sql: "SELECT COUNT(*) FROM WorkBlockStructuralEdits;"),
            2
        )
    }

    func testStructuralEditsRejectStaleOpenEditorBoundariesAtomically() throws {
        XCTAssertTrue(PendingReviewStructuralEditRecovery.shouldReload(
            after: ReviewDomainError.workBlockChanged
        ))
        XCTAssertFalse(PendingReviewStructuralEditRecovery.shouldReload(
            after: ReviewDomainError.splitPointOutsideEffectiveRange
        ))

        let splitDB = makeTestDatabase("review-domain-stale-split-boundary")
        let splitID = try awaitResult("insert stale split source") { completion in
            splitDB.createManualWorkBlock(
                startTime: 1_000,
                endTime: 1_200,
                title: "Split source",
                completion: completion
            )
        }.get()
        let staleSplitBoundary = WorkBlockBoundaryExpectation(
            workBlockId: splitID,
            startTime: 1_000,
            endTime: 1_200
        )
        _ = try awaitResult("change split source after editor opens") { completion in
            splitDB.setWorkBlockOverride(
                workBlockId: splitID,
                override: WorkBlockOverrideInput(
                    userStartTime: 990,
                    userEndTime: 1_210
                ),
                completion: completion
            )
        }.get()

        let staleSplit = awaitResult("reject stale split boundary") { completion in
            splitDB.splitWorkBlock(
                workBlockID: splitID,
                at: 1_100,
                expectedBoundary: staleSplitBoundary,
                completion: completion
            )
        }
        XCTAssertThrowsError(try staleSplit.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .workBlockChanged)
        }
        let splitInbox = try awaitResult("verify stale split rolled back") { completion in
            splitDB.fetchReviewInbox(through: 1_300, completion: completion)
        }.get()
        XCTAssertEqual(splitInbox.blocks.map(\.id), [splitID])
        XCTAssertEqual(splitInbox.blocks.map(\.startTime), [990])
        XCTAssertEqual(splitInbox.blocks.map(\.endTime), [1_210])

        let mergeDB = makeTestDatabase("review-domain-stale-merge-boundary")
        let firstMergeID = try awaitResult("insert first stale merge source") { completion in
            mergeDB.createManualWorkBlock(
                startTime: 2_000,
                endTime: 2_100,
                title: "First merge source",
                completion: completion
            )
        }.get()
        let secondMergeID = try awaitResult("insert second stale merge source") { completion in
            mergeDB.createManualWorkBlock(
                startTime: 2_100,
                endTime: 2_200,
                title: "Second merge source",
                completion: completion
            )
        }.get()
        let staleMergeBoundaries = [
            WorkBlockBoundaryExpectation(
                workBlockId: firstMergeID,
                startTime: 2_000,
                endTime: 2_100
            ),
            WorkBlockBoundaryExpectation(
                workBlockId: secondMergeID,
                startTime: 2_100,
                endTime: 2_200
            )
        ]
        _ = try awaitResult("change merge source after editor opens") { completion in
            mergeDB.setWorkBlockOverride(
                workBlockId: firstMergeID,
                override: WorkBlockOverrideInput(
                    userStartTime: 1_990,
                    userEndTime: 2_100
                ),
                completion: completion
            )
        }.get()

        let staleMerge = awaitResult("reject stale merge boundaries") { completion in
            mergeDB.mergeWorkBlocks(
                workBlockIDs: [firstMergeID, secondMergeID],
                input: WorkBlockMergeInput(userTitle: "Merged stale range"),
                expectedBoundaries: staleMergeBoundaries,
                completion: completion
            )
        }
        XCTAssertThrowsError(try staleMerge.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .workBlockChanged)
        }
        let mergeInbox = try awaitResult("verify stale merge rolled back") { completion in
            mergeDB.fetchReviewInbox(through: 2_300, completion: completion)
        }.get()
        XCTAssertEqual(mergeInbox.blocks.map(\.id), [firstMergeID, secondMergeID])
        XCTAssertEqual(mergeInbox.blocks.map(\.startTime), [1_990, 2_100])
        XCTAssertEqual(mergeInbox.blocks.map(\.endTime), [2_100, 2_200])
        XCTAssertEqual(
            try mergeDB.fetchCount(sql: "SELECT COUNT(*) FROM WorkBlockStructuralEdits;"),
            0
        )
    }

    func testCompleteReviewRefreshPreservesSplitWithoutSemanticOverride() throws {
        let db = makeTestDatabase("review-completion-structural-split")
        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        let tracker = ActivityTracker.makeTestInstance(
            normalizer: normalizer,
            pauseBoundaryCheckpointStore: TestPauseBoundaryCheckpointStore()
        )
        let projection = WorkBlockProjectionService.makeTestInstance(database: db)
        let service = ReviewCompletionService.makeTestInstance(
            activityTracker: tracker,
            projection: projection,
            database: db
        )
        _ = try insertTestActivity(
            db: db,
            start: 31_000,
            end: 31_120,
            appName: "Completion split session",
            bundleId: "com.example.completion-structural-split"
        )

        let projected = try awaitResult("project completion split source") { completion in
            projection.refreshNow(through: 31_120, completion: completion)
        }.get()
        let source = try XCTUnwrap(projected.first)
        let split = try awaitResult("split before completion barrier") { completion in
            db.splitWorkBlock(workBlockID: source.id, at: 31_060, completion: completion)
        }.get()
        let reviewedInbox = try awaitResult("fetch split review inbox") { completion in
            db.fetchReviewInbox(through: 31_120, completion: completion)
        }.get()
        XCTAssertEqual(reviewedInbox.blocks.map(\.id), split.map(\.id))

        let completed = try awaitResult("complete split review through refresh barrier") { completion in
            service.completeReview(reviewedInbox: reviewedInbox, completion: completion)
        }.get()
        XCTAssertEqual(completed.inbox, reviewedInbox)
        XCTAssertEqual(completed.snapshot.blocks.map(\.sourceWorkBlockId), split.map { Optional($0.id) })
        XCTAssertEqual(completed.snapshot.blocks.map(\.startTime), [31_000, 31_060])
        XCTAssertEqual(completed.snapshot.blocks.map(\.endTime), [31_060, 31_120])
    }

    func testMergedStructuralIntentSurvivesAllInheritResetAndProjectionReplacement() throws {
        let db = makeTestDatabase("review-domain-merge-projection-protection")
        let sourceDraft = InferredWorkBlockDraft(
            startTime: 32_000,
            endTime: 32_120,
            algorithmVersion: "projection-source-v1",
            inferredTitle: "Merged structure"
        )
        let projected = try awaitResult("insert source for structural merge") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 32_000,
                rangeEnd: 32_120,
                drafts: [sourceDraft],
                completion: completion
            )
        }.get()
        let source = try XCTUnwrap(projected.first)
        let split = try awaitResult("split source before structural merge") { completion in
            db.splitWorkBlock(workBlockID: source.id, at: 32_060, completion: completion)
        }.get()
        XCTAssertEqual(
            try db.fetchCount(sql: "SELECT COUNT(*) FROM WorkBlockStructuralEdits;"),
            2
        )

        let merged = try awaitResult("merge without semantic override") { completion in
            db.mergeWorkBlocks(workBlockIDs: split.map(\.id), completion: completion)
        }.get()
        XCTAssertEqual(merged.id, source.id)
        XCTAssertEqual(merged.algorithmVersion, "merge-v1")
        XCTAssertNil(try awaitResult("reset merged semantic override to inherit") { completion in
            db.setWorkBlockOverride(
                workBlockId: merged.id,
                override: WorkBlockOverrideInput(),
                completion: completion
            )
        }.get())
        XCTAssertEqual(
            try db.fetchCount(sql: "SELECT COUNT(*) FROM WorkBlockStructuralEdits;"),
            1,
            "Deleting the merged-away half must cascade its structural marker"
        )
        XCTAssertEqual(
            try db.fetchCount(sql: "SELECT COUNT(*) FROM pragma_foreign_key_check;"),
            0
        )

        let refreshed = try awaitResult("replace projection after structural merge") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 32_000,
                rangeEnd: 32_120,
                drafts: [sourceDraft],
                completion: completion
            )
        }.get()
        XCTAssertEqual(refreshed.map(\.id), [merged.id])
        XCTAssertEqual(refreshed.first?.algorithmVersion, "merge-v1")
        XCTAssertEqual(
            try db.fetchCount(sql: "SELECT COUNT(*) FROM WorkBlockStructuralEdits;"),
            1
        )
    }

    func testMergeWorkBlocksCombinesAdjacentEvidenceAndAppliesEffectiveValues() throws {
        let db = makeTestDatabase("review-domain-merge-values")
        let firstActivityID = try insertTestActivity(
            db: db,
            start: 300,
            end: 340,
            appName: "First"
        )
        let sharedActivityID = try insertTestActivity(
            db: db,
            start: 350,
            end: 390,
            appName: "Shared"
        )
        let lastActivityID = try insertTestActivity(
            db: db,
            start: 390,
            end: 420,
            appName: "Last"
        )
        let rows = try awaitResult("insert merge candidates") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 300,
                rangeEnd: 430,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 300,
                        endTime: 380,
                        algorithmVersion: "merge-source-v1",
                        inferredTitle: "First",
                        evidence: [
                            WorkBlockEvidenceInput(
                                activityId: firstActivityID,
                                contributionStart: 300,
                                contributionEnd: 340,
                                ordinal: 0
                            ),
                            WorkBlockEvidenceInput(
                                activityId: sharedActivityID,
                                contributionStart: 350,
                                contributionEnd: 380,
                                ordinal: 1
                            )
                        ]
                    ),
                    InferredWorkBlockDraft(
                        startTime: 380,
                        endTime: 420,
                        algorithmVersion: "merge-source-v2",
                        inferredTitle: "Second",
                        evidence: [
                            WorkBlockEvidenceInput(
                                activityId: sharedActivityID,
                                contributionStart: 380,
                                contributionEnd: 390,
                                ordinal: 0
                            ),
                            WorkBlockEvidenceInput(
                                activityId: lastActivityID,
                                contributionStart: 390,
                                contributionEnd: 420,
                                ordinal: 1
                            )
                        ]
                    )
                ],
                completion: completion
            )
        }.get()
        XCTAssertEqual(rows.count, 2)
        _ = try awaitResult("override first merge candidate") { completion in
            db.setWorkBlockOverride(
                workBlockId: rows[0].id,
                override: WorkBlockOverrideInput(
                    userTitle: "First refined",
                    userStartTime: 305,
                    userEndTime: 380,
                    tagMode: .cleared
                ),
                completion: completion
            )
        }.get()
        let tagID = try awaitResult("insert merged tag") { completion in
            db.insertTag(name: "Merged Tag", color: "#ABCDEF", completion: completion)
        }.get()

        let merged = try awaitResult("merge effective work blocks") { completion in
            db.mergeWorkBlocks(
                workBlockIDs: rows.map(\.id),
                input: WorkBlockMergeInput(
                    userTitle: "  Merged focus  ",
                    tagMode: .set,
                    userTagId: tagID
                ),
                completion: completion
            )
        }.get()
        XCTAssertEqual(merged.id, rows[0].id)
        XCTAssertEqual(merged.startTime, 305)
        XCTAssertEqual(merged.endTime, 420)
        XCTAssertEqual(merged.source, .inferred)
        XCTAssertEqual(merged.algorithmVersion, "merge-v1")
        XCTAssertEqual(merged.inferredTitle, "First refined + Second")

        let mergedOverride = try awaitResult("fetch merged override") { completion in
            db.fetchWorkBlockOverride(workBlockId: merged.id, completion: completion)
        }.get()
        XCTAssertEqual(mergedOverride?.userTitle, "Merged focus")
        XCTAssertEqual(mergedOverride?.tagMode, .set)
        XCTAssertEqual(mergedOverride?.userTagId, tagID)
        XCTAssertNil(mergedOverride?.userStartTime)
        XCTAssertNil(mergedOverride?.userEndTime)

        let evidence = try awaitResult("fetch merged evidence") { completion in
            db.fetchWorkBlockEvidence(workBlockId: merged.id, completion: completion)
        }.get()
        XCTAssertEqual(
            evidence.map(\.activityId),
            [firstActivityID, sharedActivityID, sharedActivityID, lastActivityID]
        )
        XCTAssertEqual(evidence.map(\.contributionStart), [305, 350, 380, 390])
        XCTAssertEqual(evidence.map(\.contributionEnd), [340, 380, 390, 420])
        XCTAssertEqual(evidence.map(\.ordinal), [0, 1, 2, 3])

        let remaining = try awaitResult("fetch only merged draft") { completion in
            db.fetchDraftWorkBlocks(rangeStart: 300, rangeEnd: 430, completion: completion)
        }.get()
        XCTAssertEqual(remaining.map(\.id), [merged.id])

        let snapshot = try awaitResult("complete merged review") { completion in
            db.completeReview(rangeStart: 300, rangeEnd: 430, completion: completion)
        }.get()
        XCTAssertEqual(snapshot.blocks.count, 1)
        XCTAssertEqual(snapshot.blocks.first?.title, "Merged focus")
        XCTAssertEqual(snapshot.blocks.first?.tagId, tagID)
        XCTAssertEqual(snapshot.blocks.first?.startTime, 305)
        XCTAssertEqual(snapshot.blocks.first?.endTime, 420)
        let snapshotEvidence = try JSONDecoder().decode(
            [ReviewSnapshotEvidence].self,
            from: Data(try XCTUnwrap(snapshot.blocks.first?.evidenceSummaryJSON).utf8)
        )
        XCTAssertEqual(snapshotEvidence.count, 4)
    }

    func testMergeWorkBlocksRejectsPositiveGapWithoutPartialChanges() throws {
        let db = makeTestDatabase("review-domain-merge-gap")
        let firstID = try awaitResult("insert first gapped block") { completion in
            db.createManualWorkBlock(
                startTime: 600,
                endTime: 650,
                title: "First",
                completion: completion
            )
        }.get()
        let secondID = try awaitResult("insert second gapped block") { completion in
            db.createManualWorkBlock(
                startTime: 651,
                endTime: 700,
                title: "Second",
                completion: completion
            )
        }.get()

        let rejected = awaitResult("reject merge across empty time") { completion in
            db.mergeWorkBlocks(
                workBlockIDs: [firstID, secondID],
                input: WorkBlockMergeInput(userTitle: "Would invent one second"),
                completion: completion
            )
        }
        XCTAssertThrowsError(try rejected.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .workBlocksNotMergeable)
        }

        let unchanged = try awaitResult("fetch blocks after rejected gapped merge") { completion in
            db.fetchDraftWorkBlocks(rangeStart: 600, rangeEnd: 700, completion: completion)
        }.get()
        XCTAssertEqual(unchanged.map(\.id), [firstID, secondID])
        XCTAssertEqual(unchanged.map(\.startTime), [600, 651])
        XCTAssertEqual(unchanged.map(\.endTime), [650, 700])
    }

    func testManualWorkBlockRejectsOverlapAndAllowsExactAdjacency() throws {
        let db = makeTestDatabase("review-domain-manual-overlap")
        let firstID = try awaitResult("insert manual interval") { completion in
            db.createManualWorkBlock(
                startTime: 1_000,
                endTime: 1_100,
                title: "Existing",
                completion: completion
            )
        }.get()

        let rejected = awaitResult("reject overlapping manual interval") { completion in
            db.createManualWorkBlock(
                startTime: 1_099,
                endTime: 1_200,
                title: "Overlapping",
                completion: completion
            )
        }
        XCTAssertThrowsError(try rejected.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .pendingWorkBlocksOverlap)
            XCTAssertEqual(error.localizedDescription, L("user_error.review.pending_overlap"))
        }

        let adjacentID = try awaitResult("insert exactly adjacent manual interval") { completion in
            db.createManualWorkBlock(
                startTime: 1_100,
                endTime: 1_200,
                title: "Adjacent",
                completion: completion
            )
        }.get()
        let rows = try awaitResult("fetch nonoverlapping manual intervals") { completion in
            db.fetchDraftWorkBlocks(rangeStart: 1_000, rangeEnd: 1_200, completion: completion)
        }.get()
        XCTAssertEqual(rows.map(\.id), [firstID, adjacentID])
        XCTAssertEqual(rows.map(\.startTime), [1_000, 1_100])
        XCTAssertEqual(rows.map(\.endTime), [1_100, 1_200])
    }

    func testBoundaryOverrideRejectsOverlapAtomicallyAndAllowsExactAdjacency() throws {
        let db = makeTestDatabase("review-domain-boundary-overlap")
        let firstID = try awaitResult("insert first adjacent boundary block") { completion in
            db.createManualWorkBlock(
                startTime: 2_000,
                endTime: 2_100,
                title: "First",
                completion: completion
            )
        }.get()
        _ = try awaitResult("insert second adjacent boundary block") { completion in
            db.createManualWorkBlock(
                startTime: 2_100,
                endTime: 2_200,
                title: "Second",
                completion: completion
            )
        }.get()

        let rejected = awaitResult("reject overlapping boundary edit") { completion in
            db.setWorkBlockOverride(
                workBlockId: firstID,
                override: WorkBlockOverrideInput(
                    userStartTime: 2_000,
                    userEndTime: 2_101
                ),
                completion: completion
            )
        }
        XCTAssertThrowsError(try rejected.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .pendingWorkBlocksOverlap)
        }
        XCTAssertNil(try awaitResult("overlapping boundary edit rolled back") { completion in
            db.fetchWorkBlockOverride(workBlockId: firstID, completion: completion)
        }.get())

        let adjacent = try awaitResult("accept boundary that remains exactly adjacent") { completion in
            db.setWorkBlockOverride(
                workBlockId: firstID,
                override: WorkBlockOverrideInput(
                    userStartTime: 2_010,
                    userEndTime: 2_100
                ),
                completion: completion
            )
        }.get()
        XCTAssertEqual(adjacent?.userStartTime, 2_010)
        XCTAssertEqual(adjacent?.userEndTime, 2_100)

        let continuationDB = makeTestDatabase("review-domain-boundary-live-continuation")
        let initialRows = try awaitResult("project initial continuing block") { completion in
            continuationDB.replaceDraftWorkBlocks(
                rangeStart: 100,
                rangeEnd: 260,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 100,
                        endTime: 260,
                        algorithmVersion: "continuation-v1",
                        inferredTitle: "Continuing focus"
                    )
                ],
                completion: completion
            )
        }.get()
        let continuingID = try XCTUnwrap(initialRows.first?.id)
        let stalePreview = try awaitResult("fetch clipped continuing preview") { completion in
            continuationDB.fetchReviewInbox(through: 200, completion: completion)
        }.get()
        let staleBlock = try XCTUnwrap(stalePreview.blocks.first)
        XCTAssertEqual(staleBlock.id, continuingID)
        XCTAssertEqual(staleBlock.endTime, 200)
        XCTAssertEqual(staleBlock.unclippedEndTime, 260)

        let extendedRows = try awaitResult("extend continuing block behind open preview") { completion in
            continuationDB.replaceDraftWorkBlocks(
                rangeStart: 100,
                rangeEnd: 300,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 100,
                        endTime: 300,
                        algorithmVersion: "continuation-v1",
                        inferredTitle: "Continuing focus"
                    )
                ],
                completion: completion
            )
        }.get()
        XCTAssertEqual(extendedRows.first?.id, continuingID)
        XCTAssertEqual(extendedRows.first?.endTime, 300)

        let staleSubmission = PendingReviewBoundarySubmission.make(
            block: staleBlock,
            submittedStart: 110,
            submittedEnd: staleBlock.endTime
        )
        XCTAssertEqual(staleSubmission.endTime, 260)
        let preservedContinuation = try awaitResult("preserve live tail during start-only edit") { completion in
            continuationDB.setWorkBlockOverride(
                workBlockId: continuingID,
                override: WorkBlockOverrideInput(
                    userStartTime: staleSubmission.startTime,
                    userEndTime: staleSubmission.endTime
                ),
                preserveCurrentStart: false,
                preserveCurrentEnd: true,
                completion: completion
            )
        }.get()
        XCTAssertEqual(preservedContinuation?.userStartTime, 110)
        XCTAssertEqual(preservedContinuation?.userEndTime, 300)
        let effectiveContinuation = try awaitResult("fetch preserved live tail") { completion in
            continuationDB.fetchReviewInbox(through: 300, completion: completion)
        }.get()
        XCTAssertEqual(effectiveContinuation.rangeStart, 110)
        XCTAssertEqual(effectiveContinuation.blocks.first?.startTime, 110)
        XCTAssertEqual(effectiveContinuation.blocks.first?.endTime, 300)

        let clearedBoundary = try awaitResult("reset one endpoint without losing preserved tail") { completion in
            continuationDB.setWorkBlockOverride(
                workBlockId: continuingID,
                override: WorkBlockOverrideInput(),
                preserveCurrentStart: false,
                preserveCurrentEnd: true,
                completion: completion
            )
        }.get()
        XCTAssertNil(clearedBoundary)

        _ = try awaitResult("set a newer current start before stale end-only edit") { completion in
            continuationDB.setWorkBlockOverride(
                workBlockId: continuingID,
                override: WorkBlockOverrideInput(
                    userStartTime: 120,
                    userEndTime: 300
                ),
                completion: completion
            )
        }.get()
        let preservedStart = try awaitResult("preserve current start during stale end-only edit") { completion in
            continuationDB.setWorkBlockOverride(
                workBlockId: continuingID,
                override: WorkBlockOverrideInput(
                    userStartTime: 100,
                    userEndTime: 290
                ),
                preserveCurrentStart: true,
                preserveCurrentEnd: false,
                completion: completion
            )
        }.get()
        XCTAssertEqual(preservedStart?.userStartTime, 120)
        XCTAssertEqual(preservedStart?.userEndTime, 290)

        let restoredObservedBoundaries = try awaitResult("restore both observed boundaries") { completion in
            continuationDB.setWorkBlockOverride(
                workBlockId: continuingID,
                override: WorkBlockOverrideInput(),
                completion: completion
            )
        }.get()
        XCTAssertNil(restoredObservedBoundaries)
        let restoredContinuation = try awaitResult("fetch restored observed boundaries") { completion in
            continuationDB.fetchReviewInbox(through: 300, completion: completion)
        }.get()
        XCTAssertEqual(restoredContinuation.rangeStart, 100)
        XCTAssertEqual(restoredContinuation.blocks.first?.startTime, 100)
        XCTAssertEqual(restoredContinuation.blocks.first?.endTime, 300)
        XCTAssertFalse(try XCTUnwrap(restoredContinuation.blocks.first).hasBoundaryOverride)

        let resetOverlapDB = makeTestDatabase("review-domain-boundary-reset-overlap")
        let resetOverlapTargetID = try awaitResult("create reset-overlap target") { completion in
            resetOverlapDB.createManualWorkBlock(
                startTime: 100,
                endTime: 200,
                title: "Reset-overlap target",
                completion: completion
            )
        }.get()
        _ = try awaitResult("move target away from predecessor") { completion in
            resetOverlapDB.setWorkBlockOverride(
                workBlockId: resetOverlapTargetID,
                override: WorkBlockOverrideInput(
                    userStartTime: 120,
                    userEndTime: 200
                ),
                completion: completion
            )
        }.get()
        _ = try awaitResult("create predecessor before shifted target") { completion in
            resetOverlapDB.createManualWorkBlock(
                startTime: 50,
                endTime: 110,
                title: "Reset-overlap predecessor",
                completion: completion
            )
        }.get()
        let rejectedOverlapReset = awaitResult("reject reset that creates overlap") { completion in
            resetOverlapDB.setWorkBlockOverride(
                workBlockId: resetOverlapTargetID,
                override: WorkBlockOverrideInput(),
                completion: completion
            )
        }
        XCTAssertThrowsError(try rejectedOverlapReset.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .pendingWorkBlocksOverlap)
        }
        let retainedOverlapOverride = try awaitResult("retain override after overlap rejection") { completion in
            resetOverlapDB.fetchWorkBlockOverride(
                workBlockId: resetOverlapTargetID,
                completion: completion
            )
        }.get()
        XCTAssertEqual(retainedOverlapOverride?.userStartTime, 120)
        XCTAssertEqual(retainedOverlapOverride?.userEndTime, 200)

        let checkpointDB = makeTestDatabase("review-domain-boundary-checkpoint-reset")
        let checkpointTargetID = try awaitResult("create checkpoint-spanning target") { completion in
            checkpointDB.createManualWorkBlock(
                startTime: 150,
                endTime: 300,
                title: "Checkpoint-spanning target",
                completion: completion
            )
        }.get()
        _ = try awaitResult("shift target to checkpoint boundary") { completion in
            checkpointDB.setWorkBlockOverride(
                workBlockId: checkpointTargetID,
                override: WorkBlockOverrideInput(
                    userStartTime: 200,
                    userEndTime: 300
                ),
                completion: completion
            )
        }.get()
        _ = try awaitResult("create completed prefix") { completion in
            checkpointDB.createManualWorkBlock(
                startTime: 100,
                endTime: 200,
                title: "Completed prefix",
                completion: completion
            )
        }.get()
        _ = try awaitResult("complete prefix through checkpoint") { completion in
            checkpointDB.completeReview(
                rangeStart: 100,
                rangeEnd: 200,
                completion: completion
            )
        }.get()

        let rejectedCheckpointReset = awaitResult("reject reset before review checkpoint") { completion in
            checkpointDB.setWorkBlockOverride(
                workBlockId: checkpointTargetID,
                override: WorkBlockOverrideInput(),
                completion: completion
            )
        }
        XCTAssertThrowsError(try rejectedCheckpointReset.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .reviewedRangeIsFrozen(checkpoint: 200))
        }
        let retainedCheckpointOverride = try awaitResult("retain override after checkpoint rejection") { completion in
            checkpointDB.fetchWorkBlockOverride(
                workBlockId: checkpointTargetID,
                completion: completion
            )
        }.get()
        XCTAssertEqual(retainedCheckpointOverride?.userStartTime, 200)
        XCTAssertEqual(retainedCheckpointOverride?.userEndTime, 300)
    }

    func testLegacyOverlapsCanBeRepairedOneBoundaryAtATimeWithoutNewConflicts() throws {
        let db = makeTestDatabase("review-domain-legacy-overlap-recovery")
        try db.openDatabaseIfNeeded()
        try db.execute(sql: """
        INSERT INTO WorkBlocks (
            start_time, end_time, source, algorithm_version, inferred_title,
            inferred_tag_id, primary_app_name, reviewed_snapshot_id, created_at, updated_at
        ) VALUES
            (900, 950, 'manual', 'legacy-v1', 'Risk neighbor', NULL, NULL, NULL, 1, 1),
            (1000, 1100, 'manual', 'legacy-v1', 'First A', NULL, NULL, NULL, 1, 1),
            (1050, 1150, 'manual', 'legacy-v1', 'First B', NULL, NULL, NULL, 1, 1),
            (2000, 2100, 'manual', 'legacy-v1', 'Second A', NULL, NULL, NULL, 1, 1),
            (2050, 2150, 'manual', 'legacy-v1', 'Second B', NULL, NULL, NULL, 1, 1);
        """)
        let legacyRows = try awaitResult("fetch legacy overlapping blocks") { completion in
            db.fetchDraftWorkBlocks(rangeStart: 900, rangeEnd: 2_200, completion: completion)
        }.get()
        let firstA = try XCTUnwrap(legacyRows.first { $0.inferredTitle == "First A" })
        let firstB = try XCTUnwrap(legacyRows.first { $0.inferredTitle == "First B" })
        let secondA = try XCTUnwrap(legacyRows.first { $0.inferredTitle == "Second A" })

        XCTAssertEqual(
            try db.runHealthChecksInternal().metrics["pending_work_blocks_overlap"],
            "2"
        )
        let tradedConflict = awaitResult("reject repair that introduces a new conflict") { completion in
            db.setWorkBlockOverride(
                workBlockId: firstA.id,
                override: WorkBlockOverrideInput(
                    userStartTime: 940,
                    userEndTime: 1_050
                ),
                completion: completion
            )
        }
        XCTAssertThrowsError(try tradedConflict.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .pendingWorkBlocksOverlap)
        }
        XCTAssertNil(try awaitResult("conflict-trading boundary rolled back") { completion in
            db.fetchWorkBlockOverride(workBlockId: firstA.id, completion: completion)
        }.get())

        let firstRepair = try awaitResult("repair first legacy overlap") { completion in
            db.setWorkBlockOverride(
                workBlockId: firstA.id,
                override: WorkBlockOverrideInput(
                    userStartTime: 1_000,
                    userEndTime: 1_050
                ),
                completion: completion
            )
        }.get()
        XCTAssertEqual(firstRepair?.userEndTime, 1_050)
        XCTAssertEqual(
            try db.runHealthChecksInternal().metrics["pending_work_blocks_overlap"],
            "1"
        )

        let unrelatedEdit = awaitResult("reject edit that leaves legacy overlap unchanged") { completion in
            db.setWorkBlockOverride(
                workBlockId: firstB.id,
                override: WorkBlockOverrideInput(userTitle: "Not a repair"),
                completion: completion
            )
        }
        XCTAssertThrowsError(try unrelatedEdit.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .pendingWorkBlocksOverlap)
        }
        XCTAssertNil(try awaitResult("unchanged legacy edit rolled back") { completion in
            db.fetchWorkBlockOverride(workBlockId: firstB.id, completion: completion)
        }.get())

        let finalRepair = try awaitResult("repair second legacy overlap") { completion in
            db.setWorkBlockOverride(
                workBlockId: secondA.id,
                override: WorkBlockOverrideInput(
                    userStartTime: 2_000,
                    userEndTime: 2_050
                ),
                completion: completion
            )
        }.get()
        XCTAssertEqual(finalRepair?.userEndTime, 2_050)
        XCTAssertEqual(
            try db.runHealthChecksInternal().metrics["pending_work_blocks_overlap"],
            "0"
        )

        let normalEdit = try awaitResult("allow normal edit after overlap recovery") { completion in
            db.setWorkBlockOverride(
                workBlockId: firstB.id,
                override: WorkBlockOverrideInput(userTitle: "Recovered title"),
                completion: completion
            )
        }.get()
        XCTAssertEqual(normalEdit?.userTitle, "Recovered title")
    }

    func testDraftReplacementRejectsOverlappingIntervalsAtomically() throws {
        let db = makeTestDatabase("review-domain-replacement-overlap")
        let original = try awaitResult("insert original adjacent projection") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 3_000,
                rangeEnd: 3_200,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 3_000,
                        endTime: 3_100,
                        algorithmVersion: "original-v1",
                        inferredTitle: "First"
                    ),
                    InferredWorkBlockDraft(
                        startTime: 3_100,
                        endTime: 3_200,
                        algorithmVersion: "original-v1",
                        inferredTitle: "Second"
                    )
                ],
                completion: completion
            )
        }.get()

        let rejected = awaitResult("reject overlapping projection replacement") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 3_000,
                rangeEnd: 3_200,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 3_000,
                        endTime: 3_150,
                        algorithmVersion: "overlap-v1",
                        inferredTitle: "Overlapping first"
                    ),
                    InferredWorkBlockDraft(
                        startTime: 3_100,
                        endTime: 3_200,
                        algorithmVersion: "overlap-v1",
                        inferredTitle: "Overlapping second"
                    )
                ],
                completion: completion
            )
        }
        XCTAssertThrowsError(try rejected.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .pendingWorkBlocksOverlap)
        }

        let unchanged = try awaitResult("fetch projection after overlap rollback") { completion in
            db.fetchDraftWorkBlocks(rangeStart: 3_000, rangeEnd: 3_200, completion: completion)
        }.get()
        XCTAssertEqual(unchanged, original)
    }

    func testCompleteReviewRejectsOverlappingPendingIntervalsWithoutSnapshot() throws {
        let db = makeTestDatabase("review-domain-completion-overlap")
        _ = try awaitResult("insert first completion interval") { completion in
            db.createManualWorkBlock(
                startTime: 4_000,
                endTime: 4_100,
                title: "First",
                completion: completion
            )
        }.get()
        let secondID = try awaitResult("insert second completion interval") { completion in
            db.createManualWorkBlock(
                startTime: 4_100,
                endTime: 4_200,
                title: "Second",
                completion: completion
            )
        }.get()
        try db.execute(sql: """
        UPDATE WorkBlocks
        SET start_time = 4050
        WHERE id = \(secondID);
        """)

        let inbox = try awaitResult("fetch legacy overlapping inbox") { completion in
            db.fetchReviewInbox(through: 4_300, completion: completion)
        }.get()
        let rejected = awaitResult("reject overlapping review completion") { completion in
            db.completeReview(reviewedInbox: inbox, completion: completion)
        }
        XCTAssertThrowsError(try rejected.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .pendingWorkBlocksOverlap)
        }
        XCTAssertNil(try awaitResult("overlap leaves checkpoint unchanged") { completion in
            db.latestReviewCheckpoint(completion: completion)
        }.get())
        XCTAssertTrue(try awaitResult("overlap leaves no snapshot") { completion in
            db.fetchReviewSnapshots(completion: completion)
        }.get().isEmpty)
    }

    func testExactlyAdjacentSplitHalvesCanMergeWithoutChangingDuration() throws {
        let db = makeTestDatabase("review-domain-adjacent-split-merge")
        let originalID = try awaitResult("insert block to split and merge") { completion in
            db.createManualWorkBlock(
                startTime: 5_000,
                endTime: 5_200,
                title: "Continuous focus",
                completion: completion
            )
        }.get()
        let halves = try awaitResult("split into exact half-open neighbors") { completion in
            db.splitWorkBlock(workBlockID: originalID, at: 5_100, completion: completion)
        }.get()
        XCTAssertEqual(halves.map(\.startTime), [5_000, 5_100])
        XCTAssertEqual(halves.map(\.endTime), [5_100, 5_200])

        let merged = try awaitResult("merge exact half-open neighbors") { completion in
            db.mergeWorkBlocks(workBlockIDs: halves.map(\.id), completion: completion)
        }.get()
        XCTAssertEqual(merged.id, originalID)
        XCTAssertEqual(merged.startTime, 5_000)
        XCTAssertEqual(merged.endTime, 5_200)
        XCTAssertEqual(merged.endTime - merged.startTime, 200)
    }

    func testMergeWorkBlocksRejectsInterveningDraftWithoutPartialChanges() throws {
        let db = makeTestDatabase("review-domain-merge-atomic")
        let rows = try awaitResult("insert nonconsecutive merge candidates") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 700,
                rangeEnd: 800,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 700,
                        endTime: 720,
                        algorithmVersion: "v1",
                        inferredTitle: "First",
                        evidence: [
                            WorkBlockEvidenceInput(
                                activityId: nil,
                                contributionStart: 700,
                                contributionEnd: 720,
                                ordinal: 0
                            )
                        ]
                    ),
                    InferredWorkBlockDraft(
                        startTime: 730,
                        endTime: 750,
                        algorithmVersion: "v1",
                        inferredTitle: "Intervening"
                    ),
                    InferredWorkBlockDraft(
                        startTime: 760,
                        endTime: 780,
                        algorithmVersion: "v1",
                        inferredTitle: "Last"
                    )
                ],
                completion: completion
            )
        }.get()
        XCTAssertEqual(rows.count, 3)
        let originalEvidence = try awaitResult("fetch evidence before rejected merge") { completion in
            db.fetchWorkBlockEvidence(workBlockId: rows[0].id, completion: completion)
        }.get()

        let rejected = awaitResult("reject nonconsecutive merge") { completion in
            db.mergeWorkBlocks(
                workBlockIDs: [rows[0].id, rows[2].id],
                input: WorkBlockMergeInput(userTitle: "Invalid merge"),
                completion: completion
            )
        }
        XCTAssertThrowsError(try rejected.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .workBlocksNotMergeable)
        }

        let unchanged = try awaitResult("fetch drafts after rejected merge") { completion in
            db.fetchDraftWorkBlocks(rangeStart: 700, rangeEnd: 800, completion: completion)
        }.get()
        XCTAssertEqual(unchanged, rows)
        let unchangedEvidence = try awaitResult("fetch evidence after rejected merge") { completion in
            db.fetchWorkBlockEvidence(workBlockId: rows[0].id, completion: completion)
        }.get()
        XCTAssertEqual(unchangedEvidence, originalEvidence)

        let duplicate = awaitResult("reject duplicate merge selection") { completion in
            db.mergeWorkBlocks(
                workBlockIDs: [rows[0].id, rows[0].id],
                completion: completion
            )
        }
        XCTAssertThrowsError(try duplicate.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .duplicateWorkBlockSelection)
        }
    }

    func testMergeWorkBlocksKeepsManualSourceOnlyWhenAllInputsAreManual() throws {
        let db = makeTestDatabase("review-domain-merge-manual")
        let firstID = try awaitResult("insert first manual block") { completion in
            db.createManualWorkBlock(
                startTime: 500,
                endTime: 550,
                title: "Manual one",
                completion: completion
            )
        }.get()
        let secondID = try awaitResult("insert second manual block") { completion in
            db.createManualWorkBlock(
                startTime: 550,
                endTime: 600,
                title: "Manual two",
                completion: completion
            )
        }.get()

        let merged = try awaitResult("merge manual blocks") { completion in
            db.mergeWorkBlocks(workBlockIDs: [firstID, secondID], completion: completion)
        }.get()
        XCTAssertEqual(merged.source, .manual)
        XCTAssertEqual(merged.startTime, 500)
        XCTAssertEqual(merged.endTime, 600)
        XCTAssertEqual(merged.inferredTitle, "Manual one + Manual two")
    }

    func testReviewRevisionPreviewCommitPreservesAncestorAndSupportsSplitMerge() throws {
        let db = makeTestDatabase("review-revision-split-merge")
        let rangeStart: Int64 = 10_000
        let pointNoteID = try awaitResult("insert revision point note") { completion in
            db.insertMarker(
                timestamp: rangeStart + 20,
                text: "Frozen revision decision",
                completion: completion
            )
        }.get()
        let intervalNoteID = try awaitResult("insert revision interval note") { completion in
            db.insertMarkerSpan(
                startTime: rangeStart + 50,
                text: "Frozen revision context",
                completion: completion
            )
        }.get()
        XCTAssertEqual(
            try awaitResult("finish revision interval note") { completion in
                db.endMarkerSpan(
                    id: intervalNoteID,
                    endTime: rangeStart + 140,
                    completion: completion
                )
            }.get(),
            1
        )
        let base = try makeReviewRevisionFixture(db: db, rangeStart: rangeStart)
        XCTAssertEqual(base.blocks.count, 3)
        XCTAssertEqual(base.snapshot.notesCaptureVersion, 1)
        XCTAssertEqual(base.notes.map(\.kind), [.point, .interval])
        XCTAssertEqual(base.notes.map(\.sourceID), [pointNoteID, intervalNoteID])
        XCTAssertEqual(base.notes.map(\.text), [
            "Frozen revision decision",
            "Frozen revision context"
        ])
        let baseReferenceCounts = try awaitResult("fetch base note reference counts") { completion in
            db.fetchCurrentReviewNoteReferenceCounts(completion: completion)
        }.get()
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: baseReferenceCounts.map { ($0.id, $0.savedReviewCount) }),
            ["point:\(pointNoteID)": 1, "interval:\(intervalNoteID)": 1]
        )
        guard base.blocks.count == 3 else { return }

        _ = try awaitResult("edit live revision point source") { completion in
            db.updatePointNote(
                id: pointNoteID,
                expectedTimestamp: rangeStart + 20,
                expectedText: "Frozen revision decision",
                newTimestamp: rangeStart + 25,
                newText: "Live point changed after base review",
                completion: completion
            )
        }.get()
        _ = try awaitResult("edit live revision interval source") { completion in
            db.updateIntervalNote(
                id: intervalNoteID,
                expectedStartTime: rangeStart + 50,
                expectedEndTime: rangeStart + 140,
                expectedText: "Frozen revision context",
                newStartTime: rangeStart + 55,
                newEndTime: rangeStart + 145,
                newText: "Live interval changed after base review",
                completion: completion
            )
        }.get()

        let preview = try awaitResult("fetch review revision preview") { completion in
            db.fetchReviewRevisionPreview(snapshotID: base.snapshot.id, completion: completion)
        }.get()
        XCTAssertEqual(preview.baseSnapshot, base.snapshot)
        XCTAssertEqual(preview.sourceBlocks, base.blocks)
        XCTAssertEqual(preview.notes, base.notes)
        XCTAssertEqual(
            preview.proposedRevision.blocks.map(\.sourceSnapshotBlockIds),
            base.blocks.map { [$0.id] }
        )

        let revisedTagID = try awaitResult("insert revision tag") { completion in
            db.insertTag(name: "Revised", color: "#123456", completion: completion)
        }.get()
        let checkpointBefore = try awaitResult("fetch checkpoint before revision") { completion in
            db.latestReviewCheckpoint(completion: completion)
        }.get()
        let first = base.blocks[0]
        let second = base.blocks[1]
        let third = base.blocks[2]
        let revisionInput = ReviewRevisionInput(
            overallNote: "  Revised note  ",
            blocks: [
                ReviewRevisionBlockInput(
                    sourceSnapshotBlockIds: [first.id],
                    startTime: rangeStart,
                    endTime: rangeStart + 30,
                    title: "First half",
                    tagId: revisedTagID
                ),
                ReviewRevisionBlockInput(
                    sourceSnapshotBlockIds: [first.id],
                    startTime: rangeStart + 30,
                    endTime: rangeStart + 60,
                    title: "Second half"
                ),
                ReviewRevisionBlockInput(
                    sourceSnapshotBlockIds: [second.id, third.id],
                    startTime: rangeStart + 60,
                    endTime: rangeStart + 180,
                    title: "Merged remainder",
                    tagId: revisedTagID
                )
            ]
        )
        let revision = try awaitResult("commit split and merged review revision") { completion in
            db.commitReviewRevision(
                revisingSnapshotID: base.snapshot.id,
                input: revisionInput,
                completedAt: Date(timeIntervalSince1970: 2_000),
                completion: completion
            )
        }.get()

        XCTAssertEqual(revision.snapshot.revisionOfId, base.snapshot.id)
        XCTAssertEqual(revision.snapshot.rangeStart, base.snapshot.rangeStart)
        XCTAssertEqual(revision.snapshot.rangeEnd, base.snapshot.rangeEnd)
        XCTAssertEqual(revision.snapshot.checkpointAfter, base.snapshot.checkpointAfter)
        XCTAssertEqual(revision.snapshot.overallNote, "Revised note")
        XCTAssertEqual(revision.snapshot.notesCaptureVersion, base.snapshot.notesCaptureVersion)
        XCTAssertEqual(revision.blocks.count, 3)
        XCTAssertEqual(revision.notes.map(\.ordinal), base.notes.map(\.ordinal))
        XCTAssertEqual(revision.notes.map(\.kind), base.notes.map(\.kind))
        XCTAssertEqual(revision.notes.map(\.sourceID), base.notes.map(\.sourceID))
        XCTAssertEqual(revision.notes.map(\.sourceStartTime), base.notes.map(\.sourceStartTime))
        XCTAssertEqual(revision.notes.map(\.sourceEndTime), base.notes.map(\.sourceEndTime))
        XCTAssertEqual(revision.notes.map(\.startTime), base.notes.map(\.startTime))
        XCTAssertEqual(revision.notes.map(\.endTime), base.notes.map(\.endTime))
        XCTAssertEqual(revision.notes.map(\.text), base.notes.map(\.text))
        XCTAssertTrue(revision.notes.allSatisfy { $0.snapshotId == revision.snapshot.id })
        let ancestorNoteIDs = Set(base.notes.map(\.id))
        XCTAssertTrue(revision.notes.allSatisfy { !ancestorNoteIDs.contains($0.id) })
        let revisionReferenceCounts = try awaitResult("fetch revision note reference counts") { completion in
            db.fetchCurrentReviewNoteReferenceCounts(completion: completion)
        }.get()
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: revisionReferenceCounts.map { ($0.id, $0.savedReviewCount) }),
            ["point:\(pointNoteID)": 1, "interval:\(intervalNoteID)": 1]
        )
        XCTAssertEqual(revision.blocks.map(\.title), ["First half", "Second half", "Merged remainder"])
        XCTAssertEqual(revision.blocks.map(\.startTime), [rangeStart, rangeStart + 30, rangeStart + 60])
        XCTAssertEqual(revision.blocks.map(\.endTime), [rangeStart + 30, rangeStart + 60, rangeStart + 180])
        XCTAssertEqual(revision.blocks.map(\.tagName), ["Revised", nil, "Revised"])

        XCTAssertEqual(revision.blocks[0].source, first.source)
        XCTAssertEqual(revision.blocks[0].algorithmVersion, first.algorithmVersion)
        XCTAssertEqual(revision.blocks[0].sourceWorkBlockId, first.sourceWorkBlockId)
        XCTAssertEqual(revision.blocks[1].source, first.source)
        XCTAssertEqual(revision.blocks[1].algorithmVersion, first.algorithmVersion)
        XCTAssertEqual(revision.blocks[1].sourceWorkBlockId, first.sourceWorkBlockId)
        XCTAssertEqual(revision.blocks[2].source, .inferred)
        XCTAssertEqual(revision.blocks[2].algorithmVersion, "revision-source-v1")
        XCTAssertNil(revision.blocks[2].sourceWorkBlockId)

        let firstHalfEvidence = try JSONDecoder().decode(
            [ReviewSnapshotEvidence].self,
            from: Data(revision.blocks[0].evidenceSummaryJSON.utf8)
        )
        let secondHalfEvidence = try JSONDecoder().decode(
            [ReviewSnapshotEvidence].self,
            from: Data(revision.blocks[1].evidenceSummaryJSON.utf8)
        )
        let mergedEvidence = try JSONDecoder().decode(
            [ReviewSnapshotEvidence].self,
            from: Data(revision.blocks[2].evidenceSummaryJSON.utf8)
        )
        XCTAssertEqual(firstHalfEvidence.map(\.contributionStart), [rangeStart])
        XCTAssertEqual(firstHalfEvidence.map(\.contributionEnd), [rangeStart + 30])
        XCTAssertEqual(secondHalfEvidence.map(\.activityId), firstHalfEvidence.map(\.activityId))
        XCTAssertEqual(secondHalfEvidence.map(\.contributionStart), [rangeStart + 30])
        XCTAssertEqual(secondHalfEvidence.map(\.contributionEnd), [rangeStart + 60])
        XCTAssertEqual(mergedEvidence.map(\.contributionStart), [rangeStart + 60, rangeStart + 120])
        XCTAssertEqual(mergedEvidence.map(\.contributionEnd), [rangeStart + 120, rangeStart + 180])
        XCTAssertEqual(mergedEvidence.map(\.ordinal), [0, 1])

        let ancestorAfter = try XCTUnwrap(try awaitResult("fetch immutable revision ancestor") { completion in
            db.fetchReviewSnapshot(id: base.snapshot.id, completion: completion)
        }.get())
        XCTAssertEqual(ancestorAfter, base)
        let checkpointAfter = try awaitResult("fetch checkpoint after revision") { completion in
            db.latestReviewCheckpoint(completion: completion)
        }.get()
        XCTAssertEqual(checkpointAfter, checkpointBefore)

        let currentSnapshots = try awaitResult("fetch current revision snapshots") { completion in
            db.fetchReviewSnapshots(completion: completion)
        }.get()
        XCTAssertEqual(currentSnapshots.map(\.id), [revision.snapshot.id])
        let history = try awaitResult("fetch leaf-only revision history") { completion in
            db.fetchWorkBlockHistory(
                rangeStart: base.snapshot.rangeStart,
                rangeEnd: base.snapshot.rangeEnd,
                completion: completion
            )
        }.get()
        XCTAssertEqual(history.count, revision.blocks.count)
        XCTAssertTrue(history.allSatisfy { $0.reviewSnapshotId == revision.snapshot.id })
        XCTAssertEqual(history.compactMap(\.reviewSnapshotBlockId), revision.blocks.map(\.id))

        let firstHalfHistory = try XCTUnwrap(history.first { $0.title == "First half" })
        let secondHalfHistory = try XCTUnwrap(history.first { $0.title == "Second half" })
        let mergedHistory = try XCTUnwrap(history.first { $0.title == "Merged remainder" })
        XCTAssertEqual(firstHalfHistory.sourceWorkBlockId, secondHalfHistory.sourceWorkBlockId)
        XCTAssertNil(mergedHistory.sourceWorkBlockId)
        let firstHalfSnapshotBlockID = try XCTUnwrap(firstHalfHistory.reviewSnapshotBlockId)
        let secondHalfSnapshotBlockID = try XCTUnwrap(secondHalfHistory.reviewSnapshotBlockId)
        let mergedSnapshotBlockID = try XCTUnwrap(mergedHistory.reviewSnapshotBlockId)

        let firstHalfRows = try awaitResult("fetch first split snapshot evidence") { completion in
            db.fetchReviewSnapshotActivityEvidence(
                snapshotBlockId: firstHalfSnapshotBlockID,
                completion: completion
            )
        }.get()
        XCTAssertEqual(firstHalfRows.map(\.activityId), firstHalfEvidence.compactMap(\.activityId))
        XCTAssertEqual(firstHalfRows.map(\.startTime), [rangeStart])
        XCTAssertEqual(firstHalfRows.map(\.endTime), [rangeStart + 30])

        let secondHalfRows = try awaitResult("fetch second split snapshot evidence") { completion in
            db.fetchReviewSnapshotActivityEvidence(
                snapshotBlockId: secondHalfSnapshotBlockID,
                completion: completion
            )
        }.get()
        XCTAssertEqual(secondHalfRows.map(\.activityId), secondHalfEvidence.compactMap(\.activityId))
        XCTAssertEqual(secondHalfRows.map(\.startTime), [rangeStart + 30])
        XCTAssertEqual(secondHalfRows.map(\.endTime), [rangeStart + 60])

        let mergedRows = try awaitResult("fetch merged snapshot evidence without source work block") { completion in
            db.fetchReviewSnapshotActivityEvidence(
                snapshotBlockId: mergedSnapshotBlockID,
                completion: completion
            )
        }.get()
        XCTAssertEqual(mergedRows.map(\.activityId), mergedEvidence.compactMap(\.activityId))
        XCTAssertEqual(mergedRows.map(\.startTime), [rangeStart + 60, rangeStart + 120])
        XCTAssertEqual(mergedRows.map(\.endTime), [rangeStart + 120, rangeStart + 180])
    }

    func testTitleOnlyReviewRevisionPreservesFrozenTagAcrossRenameAndDeletion() throws {
        let db = makeTestDatabase("review-revision-frozen-tag")
        let originalTagName = "Original reviewed meaning"
        let renamedTagName = "Current renamed meaning"
        let tagID = try awaitResult("insert frozen revision tag") { completion in
            db.insertTag(name: originalTagName, color: "#123456", completion: completion)
        }.get()
        let base = try makeReviewRevisionFixture(
            db: db,
            rangeStart: 15_000,
            tagId: tagID
        )
        XCTAssertTrue(base.blocks.allSatisfy { $0.tagName == originalTagName })

        _ = try awaitResult("rename frozen revision tag") { completion in
            db.updateTag(
                tag: TagRow(id: tagID, name: renamedTagName, color: "#654321"),
                completion: completion
            )
        }.get()
        let renamedPreview = try awaitResult("preview title-only revision after rename") { completion in
            db.fetchReviewRevisionPreview(snapshotID: base.snapshot.id, completion: completion)
        }.get()
        XCTAssertTrue(renamedPreview.proposedRevision.blocks.allSatisfy {
            $0.tagIntent == .preserveSource(tagId: tagID, tagName: originalTagName)
        })
        let afterRenameInput = ReviewRevisionInput(
            overallNote: renamedPreview.proposedRevision.overallNote,
            blocks: renamedPreview.proposedRevision.blocks.enumerated().map { index, block in
                ReviewRevisionBlockInput(
                    sourceSnapshotBlockIds: block.sourceSnapshotBlockIds,
                    startTime: block.startTime,
                    endTime: block.endTime,
                    title: index == 0 ? "Title-only edit after rename" : block.title,
                    tagIntent: block.tagIntent
                )
            }
        )
        let renamedRevision = try awaitResult("commit title-only revision after rename") { completion in
            db.commitReviewRevision(
                revisingSnapshotID: base.snapshot.id,
                input: afterRenameInput,
                completion: completion
            )
        }.get()
        XCTAssertTrue(renamedRevision.blocks.allSatisfy { $0.tagId == tagID })
        XCTAssertTrue(renamedRevision.blocks.allSatisfy { $0.tagName == originalTagName })

        _ = try awaitResult("delete frozen revision tag") { completion in
            db.deleteTag(id: tagID, completion: completion)
        }.get()
        let deletedPreview = try awaitResult("preview title-only revision after deletion") { completion in
            db.fetchReviewRevisionPreview(
                snapshotID: renamedRevision.snapshot.id,
                completion: completion
            )
        }.get()
        XCTAssertTrue(deletedPreview.proposedRevision.blocks.allSatisfy {
            $0.tagIntent == .preserveSource(tagId: nil, tagName: originalTagName)
        })
        let afterDeletionInput = ReviewRevisionInput(
            blocks: deletedPreview.proposedRevision.blocks.enumerated().map { index, block in
                ReviewRevisionBlockInput(
                    sourceSnapshotBlockIds: block.sourceSnapshotBlockIds,
                    startTime: block.startTime,
                    endTime: block.endTime,
                    title: index == 0 ? "Title-only edit after deletion" : block.title,
                    tagIntent: block.tagIntent
                )
            }
        )
        let deletedRevision = try awaitResult("commit title-only revision after deletion") { completion in
            db.commitReviewRevision(
                revisingSnapshotID: renamedRevision.snapshot.id,
                input: afterDeletionInput,
                completion: completion
            )
        }.get()
        XCTAssertTrue(deletedRevision.blocks.allSatisfy { $0.tagId == nil })
        XCTAssertTrue(deletedRevision.blocks.allSatisfy { $0.tagName == originalTagName })

        let clearPreview = try awaitResult("preview explicit frozen tag clear") { completion in
            db.fetchReviewRevisionPreview(
                snapshotID: deletedRevision.snapshot.id,
                completion: completion
            )
        }.get()
        let clearInput = ReviewRevisionInput(
            blocks: clearPreview.proposedRevision.blocks.map { block in
                ReviewRevisionBlockInput(
                    sourceSnapshotBlockIds: block.sourceSnapshotBlockIds,
                    startTime: block.startTime,
                    endTime: block.endTime,
                    title: block.title,
                    tagIntent: .clear
                )
            }
        )
        let clearedRevision = try awaitResult("commit explicit frozen tag clear") { completion in
            db.commitReviewRevision(
                revisingSnapshotID: deletedRevision.snapshot.id,
                input: clearInput,
                completion: completion
            )
        }.get()
        XCTAssertTrue(clearedRevision.blocks.allSatisfy { $0.tagId == nil && $0.tagName == nil })
    }

    func testReviewRevisionRejectsStaleAncestorAndKeepsOnlyLatestLeafCurrent() throws {
        let db = makeTestDatabase("review-revision-leaf-only")
        let base = try makeReviewRevisionFixture(db: db, rangeStart: 20_000)
        let basePreview = try awaitResult("fetch base revision preview") { completion in
            db.fetchReviewRevisionPreview(snapshotID: base.snapshot.id, completion: completion)
        }.get()
        let firstRevision = try awaitResult("commit first revision") { completion in
            db.commitReviewRevision(
                revisingSnapshotID: base.snapshot.id,
                input: basePreview.proposedRevision,
                completedAt: Date(timeIntervalSince1970: 2_100),
                completion: completion
            )
        }.get()

        let stalePreview = awaitResult("reject stale ancestor preview") { completion in
            db.fetchReviewRevisionPreview(snapshotID: base.snapshot.id, completion: completion)
        }
        XCTAssertThrowsError(try stalePreview.get()) { error in
            XCTAssertEqual(
                error as? ReviewDomainError,
                .reviewRevisionMustTargetCurrentLeaf(currentLeafId: firstRevision.snapshot.id)
            )
        }
        let staleCommit = awaitResult("reject stale ancestor revision") { completion in
            db.commitReviewRevision(
                revisingSnapshotID: base.snapshot.id,
                input: basePreview.proposedRevision,
                completion: completion
            )
        }
        XCTAssertThrowsError(try staleCommit.get()) { error in
            XCTAssertEqual(
                error as? ReviewDomainError,
                .reviewRevisionMustTargetCurrentLeaf(currentLeafId: firstRevision.snapshot.id)
            )
        }

        let firstPreview = try awaitResult("fetch current leaf revision preview") { completion in
            db.fetchReviewRevisionPreview(snapshotID: firstRevision.snapshot.id, completion: completion)
        }.get()
        let secondRevision = try awaitResult("commit second revision") { completion in
            db.commitReviewRevision(
                revisingSnapshotID: firstRevision.snapshot.id,
                input: firstPreview.proposedRevision,
                completedAt: Date(timeIntervalSince1970: 2_200),
                completion: completion
            )
        }.get()
        XCTAssertEqual(secondRevision.snapshot.revisionOfId, firstRevision.snapshot.id)

        let current = try awaitResult("fetch only latest revision leaf") { completion in
            db.fetchReviewSnapshots(completion: completion)
        }.get()
        XCTAssertEqual(current.map(\.id), [secondRevision.snapshot.id])
        XCTAssertNotNil(try awaitResult("fetch explicit base ancestor") { completion in
            db.fetchReviewSnapshot(id: base.snapshot.id, completion: completion)
        }.get())
        XCTAssertNotNil(try awaitResult("fetch explicit intermediate ancestor") { completion in
            db.fetchReviewSnapshot(id: firstRevision.snapshot.id, completion: completion)
        }.get())
    }

    func testReviewRevisionValidationRejectsInvalidBoundariesOverlapAndOrderAtomically() throws {
        let db = makeTestDatabase("review-revision-validation")
        let base = try makeReviewRevisionFixture(db: db, rangeStart: 30_000)
        let firstID = try XCTUnwrap(base.blocks.first?.id)
        let secondID = base.blocks[1].id

        func commit(_ input: ReviewRevisionInput) -> Result<ReviewSnapshotDetail, Error> {
            awaitResult("commit invalid review revision") { completion in
                db.commitReviewRevision(
                    revisingSnapshotID: base.snapshot.id,
                    input: input,
                    completion: completion
                )
            }
        }

        XCTAssertThrowsError(try commit(ReviewRevisionInput(blocks: [])).get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .reviewRevisionRequiresAtLeastOneBlock)
        }
        let invalidDuration = ReviewRevisionInput(blocks: [
            ReviewRevisionBlockInput(
                sourceSnapshotBlockIds: [firstID],
                startTime: 30_010,
                endTime: 30_010,
                title: "Invalid"
            )
        ])
        XCTAssertThrowsError(try commit(invalidDuration).get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .invalidReviewRevisionBlock)
        }
        let outsideRange = ReviewRevisionInput(blocks: [
            ReviewRevisionBlockInput(
                sourceSnapshotBlockIds: [firstID],
                startTime: 29_999,
                endTime: 30_010,
                title: "Outside"
            )
        ])
        XCTAssertThrowsError(try commit(outsideRange).get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .reviewRevisionBlockOutsideSnapshotRange)
        }
        let overlapping = ReviewRevisionInput(blocks: [
            ReviewRevisionBlockInput(
                sourceSnapshotBlockIds: [firstID],
                startTime: 30_000,
                endTime: 30_070,
                title: "First"
            ),
            ReviewRevisionBlockInput(
                sourceSnapshotBlockIds: [secondID],
                startTime: 30_060,
                endTime: 30_120,
                title: "Overlap"
            )
        ])
        XCTAssertThrowsError(try commit(overlapping).get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .reviewRevisionBlocksOverlap)
        }
        let unordered = ReviewRevisionInput(blocks: [
            ReviewRevisionBlockInput(
                sourceSnapshotBlockIds: [secondID],
                startTime: 30_060,
                endTime: 30_120,
                title: "Later"
            ),
            ReviewRevisionBlockInput(
                sourceSnapshotBlockIds: [firstID],
                startTime: 30_000,
                endTime: 30_060,
                title: "Earlier"
            )
        ])
        XCTAssertThrowsError(try commit(unordered).get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .reviewRevisionBlocksNotChronological)
        }
        let missingSource = ReviewRevisionInput(blocks: [
            ReviewRevisionBlockInput(
                sourceSnapshotBlockIds: [Int64.max],
                startTime: 30_000,
                endTime: 30_060,
                title: "Missing source"
            )
        ])
        XCTAssertThrowsError(try commit(missingSource).get()) { error in
            XCTAssertEqual(
                error as? ReviewDomainError,
                .reviewRevisionSourceBlockNotFound(id: Int64.max)
            )
        }

        let current = try awaitResult("fetch snapshot after invalid revisions") { completion in
            db.fetchReviewSnapshots(completion: completion)
        }.get()
        XCTAssertEqual(current.map(\.id), [base.snapshot.id])
        let ancestorAfter = try XCTUnwrap(try awaitResult("fetch unchanged review snapshot") { completion in
            db.fetchReviewSnapshot(id: base.snapshot.id, completion: completion)
        }.get())
        XCTAssertEqual(ancestorAfter, base)
    }

    func testReviewRevisionInheritsEvidenceDeletionWithoutAdvancingCheckpoint() throws {
        let db = makeTestDatabase("review-revision-deleted-evidence")
        let base = try makeReviewRevisionFixture(db: db, rangeStart: 40_000)
        let deleted = try awaitResult("delete evidence before revision") { completion in
            db.deleteReviewedEvidence(
                snapshotID: base.snapshot.id,
                deletedAt: Date(timeIntervalSince1970: 5_555),
                completion: completion
            )
        }.get()
        XCTAssertEqual(deleted.evidenceDeletedAt, 5_555)
        let markedAncestor = try XCTUnwrap(try awaitResult("fetch evidence-deleted ancestor") { completion in
            db.fetchReviewSnapshot(id: base.snapshot.id, completion: completion)
        }.get())
        let checkpointBefore = try awaitResult("fetch deleted-evidence checkpoint") { completion in
            db.latestReviewCheckpoint(completion: completion)
        }.get()
        let preview = try awaitResult("preview evidence-deleted revision") { completion in
            db.fetchReviewRevisionPreview(snapshotID: base.snapshot.id, completion: completion)
        }.get()
        let revision = try awaitResult("commit evidence-deleted revision") { completion in
            db.commitReviewRevision(
                revisingSnapshotID: base.snapshot.id,
                input: preview.proposedRevision,
                completedAt: Date(timeIntervalSince1970: 5_600),
                completion: completion
            )
        }.get()
        XCTAssertEqual(revision.snapshot.evidenceDeletedAt, 5_555)
        XCTAssertEqual(revision.snapshot.checkpointAfter, base.snapshot.checkpointAfter)

        let ancestorAfter = try XCTUnwrap(try awaitResult("refetch evidence-deleted ancestor") { completion in
            db.fetchReviewSnapshot(id: base.snapshot.id, completion: completion)
        }.get())
        XCTAssertEqual(ancestorAfter, markedAncestor)
        let checkpointAfter = try awaitResult("fetch checkpoint after evidence-deleted revision") { completion in
            db.latestReviewCheckpoint(completion: completion)
        }.get()
        XCTAssertEqual(checkpointAfter, checkpointBefore)

        let history = try awaitResult("fetch evidence-deleted revision history") { completion in
            db.fetchWorkBlockHistory(
                rangeStart: base.snapshot.rangeStart,
                rangeEnd: base.snapshot.rangeEnd,
                completion: completion
            )
        }.get()
        XCTAssertEqual(history.count, revision.blocks.count)
        XCTAssertTrue(history.allSatisfy { $0.reviewSnapshotId == revision.snapshot.id })
        XCTAssertTrue(history.allSatisfy { $0.evidenceDeleted })
        XCTAssertTrue(revision.blocks.allSatisfy { block in
            ((try? JSONDecoder().decode(
                [ReviewSnapshotEvidence].self,
                from: Data(block.evidenceSummaryJSON.utf8)
            ))?.isEmpty == false)
        })
    }

    func testDeletingEvidenceThroughStaleAncestorMarksEntireRevisionFamilyWithoutMutation() throws {
        let db = makeTestDatabase("review-revision-family-evidence-deletion")
        let base = try makeReviewRevisionFixture(db: db, rangeStart: 50_000)
        let preview = try awaitResult("preview revision before family evidence deletion") { completion in
            db.fetchReviewRevisionPreview(snapshotID: base.snapshot.id, completion: completion)
        }.get()
        let leaf = try awaitResult("commit child before family evidence deletion") { completion in
            db.commitReviewRevision(
                revisingSnapshotID: base.snapshot.id,
                input: preview.proposedRevision,
                completedAt: Date(timeIntervalSince1970: 7_000),
                completion: completion
            )
        }.get()
        let checkpointBefore = try awaitResult("fetch checkpoint before family evidence deletion") { completion in
            db.latestReviewCheckpoint(completion: completion)
        }.get()

        let deleted = try awaitResult("delete evidence through stale ancestor") { completion in
            db.deleteReviewedEvidence(
                snapshotID: base.snapshot.id,
                deletedAt: Date(timeIntervalSince1970: 7_777),
                completion: completion
            )
        }.get()
        XCTAssertEqual(deleted.id, base.snapshot.id)
        XCTAssertEqual(deleted.evidenceDeletedAt, 7_777)

        let ancestorAfter = try XCTUnwrap(try awaitResult("fetch marked stale ancestor") { completion in
            db.fetchReviewSnapshot(id: base.snapshot.id, completion: completion)
        }.get())
        let leafAfter = try XCTUnwrap(try awaitResult("fetch marked current leaf") { completion in
            db.fetchReviewSnapshot(id: leaf.snapshot.id, completion: completion)
        }.get())
        XCTAssertEqual(ancestorAfter.snapshot.evidenceDeletedAt, 7_777)
        XCTAssertEqual(leafAfter.snapshot.evidenceDeletedAt, 7_777)

        XCTAssertEqual(ancestorAfter.snapshot.checkpointAfter, base.snapshot.checkpointAfter)
        XCTAssertEqual(leafAfter.snapshot.checkpointAfter, leaf.snapshot.checkpointAfter)
        XCTAssertEqual(ancestorAfter.blocks, base.blocks)
        XCTAssertEqual(leafAfter.blocks, leaf.blocks)

        let checkpointAfter = try awaitResult("fetch checkpoint after family evidence deletion") { completion in
            db.latestReviewCheckpoint(completion: completion)
        }.get()
        XCTAssertEqual(checkpointAfter, checkpointBefore)

        let currentSnapshots = try awaitResult("fetch leaf after family evidence deletion") { completion in
            db.fetchReviewSnapshots(completion: completion)
        }.get()
        XCTAssertEqual(currentSnapshots.map(\.id), [leaf.snapshot.id])
    }

    func testReviewRevisionHistoryRemainsReadableFromAncestorOrCurrentLeaf() throws {
        let db = makeTestDatabase("review-revision-readable-history")
        let base = try makeReviewRevisionFixture(db: db, rangeStart: 60_000)
        let preview = try awaitResult("preview readable revision history") { completion in
            db.fetchReviewRevisionPreview(snapshotID: base.snapshot.id, completion: completion)
        }.get()
        let revision = try awaitResult("commit readable revision history") { completion in
            db.commitReviewRevision(
                revisingSnapshotID: base.snapshot.id,
                input: ReviewRevisionInput(
                    overallNote: "Visible revised note",
                    blocks: preview.proposedRevision.blocks
                ),
                completedAt: Date(timeIntervalSince1970: 8_000),
                completion: completion
            )
        }.get()

        let fromAncestor = try awaitResult("fetch history from ancestor") { completion in
            db.fetchReviewRevisionHistory(
                snapshotID: base.snapshot.id,
                completion: completion
            )
        }.get()
        let fromLeaf = try awaitResult("fetch history from current leaf") { completion in
            db.fetchReviewRevisionHistory(
                snapshotID: revision.snapshot.id,
                completion: completion
            )
        }.get()

        XCTAssertEqual(fromAncestor, [base, revision])
        XCTAssertEqual(fromLeaf, fromAncestor)
        XCTAssertEqual(fromAncestor.first?.snapshot.revisionOfId, nil)
        XCTAssertEqual(fromAncestor.last?.snapshot.revisionOfId, base.snapshot.id)
        XCTAssertEqual(fromAncestor.last?.snapshot.overallNote, "Visible revised note")
    }

    func testDeleteReviewedEvidencePreservesOutsideActivitySegmentsAndIsIdempotent() throws {
        let db = makeTestDatabase("review-evidence-deletion")
        insertRawEvents(
            [Int64(99), 100, 150, 199, 200].map { timestamp in
                RawEvent(
                    id: nil,
                    timestamp: timestamp,
                    type: .markerAdded,
                    bundleId: nil,
                    appName: nil,
                    windowTitle: nil,
                    payload: nil
                )
            },
            into: db
        )

        _ = try insertTestActivity(db: db, start: 10, end: 90, appName: "outside-left")
        let containedID = try insertTestActivity(db: db, start: 110, end: 190, appName: "contained")
        _ = try insertTestActivity(db: db, start: 50, end: 150, appName: "left-overlap")
        _ = try insertTestActivity(db: db, start: 150, end: 250, appName: "right-overlap")
        _ = try insertTestActivity(db: db, start: 50, end: 250, appName: "spanning")
        _ = try insertTestActivity(db: db, start: 210, end: 260, appName: "outside-right")

        _ = try awaitResult("insert evidence-backed review draft") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 100,
                rangeEnd: 200,
                drafts: [
                    InferredWorkBlockDraft(
                        // The reviewed range starts at the first pending work block. Keep the
                        // block aligned with the deletion boundary this fixture exercises;
                        // its evidence can still begin later inside the block.
                        startTime: 100,
                        endTime: 190,
                        algorithmVersion: "evidence-v1",
                        inferredTitle: "Evidence-backed block",
                        evidence: [
                            WorkBlockEvidenceInput(
                                activityId: containedID,
                                contributionStart: 110,
                                contributionEnd: 190,
                                ordinal: 0
                            )
                        ]
                    )
                ],
                completion: completion
            )
        }.get()

        let completed = try awaitResult("complete evidence review") { completion in
            db.completeReview(
                rangeStart: 100,
                rangeEnd: 200,
                completedAt: Date(timeIntervalSince1970: 1_000),
                completion: completion
            )
        }.get()
        XCTAssertNil(completed.snapshot.evidenceDeletedAt)
        XCTAssertEqual(completed.blocks.count, 1)

        let deleted = try awaitResult("delete reviewed evidence") { completion in
            db.deleteReviewedEvidence(
                snapshotID: completed.snapshot.id,
                deletedAt: Date(timeIntervalSince1970: 2_000),
                completion: completion
            )
        }.get()
        XCTAssertEqual(deleted.evidenceDeletedAt, 2_000)

        let rawEvents = try awaitResult("fetch raw events after evidence deletion") { completion in
            db.fetchRawEvents(start: 0, end: 300, completion: completion)
        }.get()
        XCTAssertEqual(rawEvents.map(\.timestamp), [99, 200])

        let activities = fetchActivities(db: db, rangeStart: 0, rangeEnd: 300)
        XCTAssertEqual(activities.first(where: { $0.appName == "outside-left" })?.startTime, 10)
        XCTAssertEqual(activities.first(where: { $0.appName == "outside-left" })?.endTime, 90)
        XCTAssertFalse(activities.contains(where: { $0.appName == "contained" }))
        XCTAssertEqual(activities.first(where: { $0.appName == "left-overlap" })?.startTime, 50)
        XCTAssertEqual(activities.first(where: { $0.appName == "left-overlap" })?.endTime, 100)
        XCTAssertEqual(activities.first(where: { $0.appName == "right-overlap" })?.startTime, 200)
        XCTAssertEqual(activities.first(where: { $0.appName == "right-overlap" })?.endTime, 250)
        XCTAssertEqual(
            activities
                .filter { $0.appName == "spanning" }
                .map { "\($0.startTime)-\($0.endTime)" }
                .sorted(),
            ["200-250", "50-100"]
        )
        XCTAssertEqual(activities.first(where: { $0.appName == "outside-right" })?.startTime, 210)
        XCTAssertEqual(activities.first(where: { $0.appName == "outside-right" })?.endTime, 260)

        let firstSignature = activities
            .map { "\($0.appName):\($0.startTime)-\($0.endTime)" }
            .sorted()
        let repeated = try awaitResult("repeat reviewed evidence deletion") { completion in
            db.deleteReviewedEvidence(
                snapshotID: completed.snapshot.id,
                deletedAt: Date(timeIntervalSince1970: 3_000),
                completion: completion
            )
        }.get()
        XCTAssertEqual(repeated.evidenceDeletedAt, 2_000)
        XCTAssertEqual(
            fetchActivities(db: db, rangeStart: 0, rangeEnd: 300)
                .map { "\($0.appName):\($0.startTime)-\($0.endTime)" }
                .sorted(),
            firstSignature
        )

        let snapshot = try XCTUnwrap(try awaitResult("fetch snapshot after evidence deletion") { completion in
            db.fetchReviewSnapshot(id: completed.snapshot.id, completion: completion)
        }.get())
        XCTAssertEqual(snapshot.snapshot.evidenceDeletedAt, 2_000)
        XCTAssertEqual(snapshot.blocks, completed.blocks)

        let missingResult = awaitResult("reject missing evidence snapshot") { completion in
            db.deleteReviewedEvidence(snapshotID: 9_999, completion: completion)
        }
        XCTAssertThrowsError(try missingResult.get()) { error in
            XCTAssertEqual(error as? ReviewDomainError, .completedReviewSnapshotNotFound)
        }
    }

    func testDeleteReviewedEvidenceRelinksSpanningActivityToPendingReviewTail() throws {
        let db = makeTestDatabase("review-evidence-spanning-tail")
        let originalActivityID = try insertTestActivity(
            db: db,
            start: 50,
            end: 250,
            appName: "Spanning focus",
            bundleId: "com.example.spanning"
        )

        let draft = try awaitResult("create spanning evidence draft") { completion in
            db.replaceDraftWorkBlocks(
                rangeStart: 50,
                rangeEnd: 250,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 50,
                        endTime: 250,
                        algorithmVersion: "spanning-evidence-v1",
                        inferredTitle: "Spanning focus",
                        evidence: [
                            WorkBlockEvidenceInput(
                                activityId: originalActivityID,
                                contributionStart: 50,
                                contributionEnd: 250,
                                ordinal: 0
                            )
                        ]
                    )
                ],
                completion: completion
            )
        }.get()
        let sourceBlock = try XCTUnwrap(draft.first)
        _ = try awaitResult("move effective review boundary inside spanning activity") { completion in
            db.setWorkBlockOverride(
                workBlockId: sourceBlock.id,
                override: WorkBlockOverrideInput(
                    userStartTime: 100,
                    userEndTime: 250
                ),
                completion: completion
            )
        }.get()

        let preview = try awaitResult("preview spanning review prefix") { completion in
            db.fetchReviewInbox(through: 200, completion: completion)
        }.get()
        XCTAssertEqual(preview.rangeStart, 100)
        XCTAssertEqual(preview.blocks.map { "\($0.startTime)-\($0.endTime)" }, ["100-200"])

        let completed = try awaitResult("complete spanning review prefix") { completion in
            db.completeReview(reviewedInbox: preview, completion: completion)
        }.get()
        let pending = try awaitResult("fetch pending tail before evidence deletion") { completion in
            db.fetchReviewInbox(through: 300, completion: completion)
        }.get()
        let tail = try XCTUnwrap(pending.blocks.first)
        XCTAssertEqual(tail.startTime, 200)
        XCTAssertEqual(tail.endTime, 250)
        XCTAssertEqual(
            try awaitResult("fetch tail evidence links before deletion") { completion in
                db.fetchWorkBlockEvidence(workBlockId: tail.id, completion: completion)
            }.get().map(\.activityId),
            [originalActivityID]
        )

        _ = try awaitResult("delete reviewed prefix evidence") { completion in
            db.deleteReviewedEvidence(
                snapshotID: completed.snapshot.id,
                deletedAt: Date(timeIntervalSince1970: 2_000),
                completion: completion
            )
        }.get()

        let activities = fetchActivities(db: db, rangeStart: 0, rangeEnd: 300)
            .filter { $0.appName == "Spanning focus" }
            .sorted { $0.startTime < $1.startTime }
        XCTAssertEqual(activities.map { "\($0.startTime)-\($0.endTime)" }, ["50-100", "200-250"])
        let rightActivity = try XCTUnwrap(activities.last)
        XCTAssertNotEqual(rightActivity.id, originalActivityID)

        let tailEvidence = try awaitResult("fetch relinked tail evidence") { completion in
            db.fetchWorkBlockEvidence(workBlockId: tail.id, completion: completion)
        }.get()
        XCTAssertEqual(tailEvidence.map(\.activityId), [rightActivity.id])
        XCTAssertEqual(tailEvidence.map(\.contributionStart), [200])
        XCTAssertEqual(tailEvidence.map(\.contributionEnd), [250])

        let visibleTailEvidence = try awaitResult("fetch relinked tail activity") { completion in
            db.fetchActivityEvidence(workBlockId: tail.id, completion: completion)
        }.get()
        XCTAssertEqual(visibleTailEvidence.map(\.id), [rightActivity.id])
        XCTAssertEqual(visibleTailEvidence.map { "\($0.startTime)-\($0.endTime)" }, ["200-250"])
        XCTAssertEqual(
            try db.fetchCount(sql: "SELECT COUNT(*) FROM pragma_foreign_key_check;"),
            0
        )
    }

    func testDeletingMiddleReviewEvidenceKeepsAdjacentSnapshotEvidenceResolvableThroughSplitLineage() throws {
        let db = makeTestDatabase("review-evidence-adjacent-snapshot-lineage")
        let originalActivityID = try insertTestActivity(
            db: db,
            start: 100,
            end: 400,
            appName: "Long lived context",
            bundleId: "com.example.long-lived"
        )

        func completeSegment(
            start: Int64,
            end: Int64,
            title: String
        ) throws -> ReviewSnapshotDetail {
            _ = try awaitResult("project \(title)") { completion in
                db.replaceDraftWorkBlocks(
                    rangeStart: start,
                    rangeEnd: end,
                    drafts: [
                        InferredWorkBlockDraft(
                            startTime: start,
                            endTime: end,
                            algorithmVersion: "adjacent-lineage-v1",
                            inferredTitle: title,
                            primaryAppName: "Long lived context",
                            evidence: [
                                WorkBlockEvidenceInput(
                                    activityId: originalActivityID,
                                    contributionStart: start,
                                    contributionEnd: end,
                                    ordinal: 0
                                )
                            ]
                        )
                    ],
                    completion: completion
                )
            }.get()
            return try awaitResult("complete \(title)") { completion in
                db.completeReview(
                    rangeStart: start,
                    rangeEnd: end,
                    completedAt: Date(timeIntervalSince1970: TimeInterval(end + 1_000)),
                    completion: completion
                )
            }.get()
        }

        let first = try completeSegment(start: 100, end: 200, title: "First review")
        let middle = try completeSegment(start: 200, end: 300, title: "Middle review")
        let last = try completeSegment(start: 300, end: 400, title: "Last review")
        let firstBlock = try XCTUnwrap(first.blocks.first)
        let middleBlock = try XCTUnwrap(middle.blocks.first)
        let lastBlock = try XCTUnwrap(last.blocks.first)

        for block in [firstBlock, middleBlock, lastBlock] {
            let frozen = try JSONDecoder().decode(
                [ReviewSnapshotEvidence].self,
                from: Data(block.evidenceSummaryJSON.utf8)
            )
            XCTAssertEqual(frozen.map(\.activityId), [originalActivityID])
        }

        _ = try awaitResult("delete middle review evidence") { completion in
            db.deleteReviewedEvidence(
                snapshotID: middle.snapshot.id,
                deletedAt: Date(timeIntervalSince1970: 5_000),
                completion: completion
            )
        }.get()

        let history = try awaitResult("fetch adjacent review history") { completion in
            db.fetchWorkBlockHistory(
                rangeStart: 100,
                rangeEnd: 400,
                completion: completion
            )
        }.get()
        let historyBySnapshot = Dictionary(
            uniqueKeysWithValues: history.compactMap { item in
                item.reviewSnapshotId.map { ($0, item) }
            }
        )
        XCTAssertEqual(historyBySnapshot[first.snapshot.id]?.evidenceDeleted, false)
        XCTAssertEqual(historyBySnapshot[middle.snapshot.id]?.evidenceDeleted, true)
        XCTAssertEqual(historyBySnapshot[last.snapshot.id]?.evidenceDeleted, false)

        let firstEvidence = try awaitResult("expand first adjacent snapshot") { completion in
            db.fetchReviewSnapshotActivityEvidence(
                snapshotBlockId: firstBlock.id,
                completion: completion
            )
        }.get()
        let middleEvidence = try awaitResult("resolve deleted middle snapshot") { completion in
            db.fetchReviewSnapshotActivityEvidence(
                snapshotBlockId: middleBlock.id,
                completion: completion
            )
        }.get()
        let lastEvidence = try awaitResult("expand last adjacent snapshot") { completion in
            db.fetchReviewSnapshotActivityEvidence(
                snapshotBlockId: lastBlock.id,
                completion: completion
            )
        }.get()
        XCTAssertEqual(firstEvidence.map { "\($0.startTime)-\($0.endTime)" }, ["100-200"])
        XCTAssertTrue(middleEvidence.isEmpty)
        XCTAssertEqual(lastEvidence.map { "\($0.startTime)-\($0.endTime)" }, ["300-400"])
        XCTAssertEqual(firstEvidence.map(\.activityId), [originalActivityID])
        XCTAssertNotEqual(lastEvidence.first?.activityId, originalActivityID)
        XCTAssertEqual(
            try db.fetchCount(sql: "SELECT COUNT(*) FROM ActivitySplitAliases;"),
            1
        )

        for detail in [first, middle, last] {
            let reloaded = try XCTUnwrap(try awaitResult("reload immutable adjacent snapshot") { completion in
                db.fetchReviewSnapshot(id: detail.snapshot.id, completion: completion)
            }.get())
            XCTAssertEqual(reloaded.blocks, detail.blocks)
        }

        // Deleting the source row later must not erase the historical edge that
        // lets the last snapshot resolve its surviving right-hand segment.
        _ = try awaitResult("delete first review evidence and original activity") { completion in
            db.deleteReviewedEvidence(
                snapshotID: first.snapshot.id,
                deletedAt: Date(timeIntervalSince1970: 6_000),
                completion: completion
            )
        }.get()
        XCTAssertFalse(
            fetchActivities(db: db, rangeStart: 0, rangeEnd: 500)
                .contains { $0.id == originalActivityID }
        )
        let lastEvidenceAfterSourceDeletion = try awaitResult(
            "expand last snapshot after source activity deletion"
        ) { completion in
            db.fetchReviewSnapshotActivityEvidence(
                snapshotBlockId: lastBlock.id,
                completion: completion
            )
        }.get()
        XCTAssertEqual(
            lastEvidenceAfterSourceDeletion.map { "\($0.startTime)-\($0.endTime)" },
            ["300-400"]
        )
        XCTAssertEqual(
            try db.fetchCount(sql: "SELECT COUNT(*) FROM ActivitySplitAliases;"),
            1
        )
        XCTAssertEqual(
            try db.fetchCount(sql: "SELECT COUNT(*) FROM pragma_foreign_key_check;"),
            0
        )
    }

    func testMaintenanceRebuildPreparesLiveBoundaryAndClampsFutureRange() throws {
        var steps: [String] = []
        var observedBoundary: Date?
        var observedRange: (start: Int64, end: Int64)?
        let coordinator = MaintenanceRebuildCoordinator(
            now: { Date(timeIntervalSince1970: 250.75) },
            prepareLiveBoundary: { boundary, completion in
                steps.append("boundary")
                observedBoundary = boundary
                completion(.success(()))
            },
            rebuildSessions: { start, end, completion in
                steps.append("rebuild")
                observedRange = (start, end)
                completion(.success(SessionNormalizer.ReplaySummary(
                    insertedCount: 2,
                    mergedCount: 1,
                    droppedCount: 0
                )))
            }
        )

        let summary = try awaitResult("coordinate live-safe maintenance rebuild") { completion in
            coordinator.run(rangeStart: 100, rangeEnd: 1_000, completion: completion)
        }.get()

        XCTAssertEqual(steps, ["boundary", "rebuild"])
        XCTAssertEqual(
            try XCTUnwrap(observedBoundary).timeIntervalSince1970,
            250.75,
            accuracy: 0.001
        )
        XCTAssertEqual(observedRange?.start, 100)
        XCTAssertEqual(observedRange?.end, 250)
        XCTAssertEqual(summary.insertedCount, 2)
    }

    func testMaintenanceRebuildBoundaryFailureSkipsMutationAndCanRetry() throws {
        var boundaryAttempts = 0
        var rebuildCalls = 0
        let coordinator = MaintenanceRebuildCoordinator(
            now: { Date(timeIntervalSince1970: 500) },
            prepareLiveBoundary: { _, completion in
                boundaryAttempts += 1
                if boundaryAttempts == 1 {
                    completion(.failure(NSError(
                        domain: "ChronicleTests.MaintenanceBoundary",
                        code: 1
                    )))
                } else {
                    completion(.success(()))
                }
            },
            rebuildSessions: { _, _, completion in
                rebuildCalls += 1
                completion(.success(SessionNormalizer.ReplaySummary(
                    insertedCount: 1,
                    mergedCount: 0,
                    droppedCount: 0
                )))
            }
        )

        let first = awaitResult("reject rebuild after boundary failure") { completion in
            coordinator.run(rangeStart: 100, rangeEnd: 400, completion: completion)
        }
        if case .success = first {
            XCTFail("Expected the failed live boundary to block the rebuild")
        }
        XCTAssertEqual(rebuildCalls, 0)

        let retried = try awaitResult("retry rebuild after boundary recovery") { completion in
            coordinator.run(rangeStart: 100, rangeEnd: 400, completion: completion)
        }.get()
        XCTAssertEqual(boundaryAttempts, 2)
        XCTAssertEqual(rebuildCalls, 1)
        XCTAssertEqual(retried.insertedCount, 1)
    }

    func testMaintenanceBoundaryKeepsLiveContinuationWritableAcrossRebuild() throws {
        let db = makeTestDatabase("maintenance-live-continuation")
        let activation = RawEvent(
            id: nil,
            timestamp: 100,
            type: .appActivated,
            bundleId: "com.example.maintenance-live",
            appName: "Maintenance Live",
            windowTitle: nil,
            payload: nil
        )
        insertRawEvents([activation], into: db)

        let normalizer = SessionNormalizer.makeTestInstance(database: db)
        normalizer.updateAggregationConfig(minDuration: 1, mergeGap: 0, debounce: 0)
        normalizer.onRawEvent(activation, immediate: true)
        _ = try awaitResult("checkpoint live activity before maintenance") { completion in
            normalizer.checkpointCurrentSession(
                at: Date(timeIntervalSince1970: 150),
                completion: completion
            )
        }.get()

        let rollover = try XCTUnwrap(try awaitResult("split live maintenance boundary") { completion in
            normalizer.rolloverCurrentSession(
                at: Date(timeIntervalSince1970: 200),
                completion: completion
            )
        }.get())

        _ = try awaitResult("rebuild before live continuation") { completion in
            db.rebuildSessionsFromRawEvents(
                rangeStart: 0,
                rangeEnd: 200,
                completion: completion
            )
        }.get()

        let checkpointedID = try XCTUnwrap(try awaitResult(
            "checkpoint live continuation after maintenance"
        ) { completion in
            normalizer.checkpointCurrentSession(
                at: Date(timeIntervalSince1970: 250),
                completion: completion
            )
        }.get())
        XCTAssertEqual(checkpointedID, rollover.resumedActivityId)

        let rows = fetchActivities(db: db, rangeStart: 0, rangeEnd: 251)
            .sorted { $0.startTime < $1.startTime }
        XCTAssertTrue(rows.contains {
            $0.startTime == 100 && $0.endTime == 200
        })
        XCTAssertTrue(rows.contains {
            $0.id == rollover.resumedActivityId
                && $0.startTime == 200
                && $0.endTime == 250
        })
    }

    func testReviewedCheckpointClampsRawReplayRebuild() throws {
        let db = makeTestDatabase("review-boundary-rebuild")
        let protectedID = try insertTestActivity(
            db: db,
            start: 110,
            end: 150,
            appName: "Protected"
        )
        let replaceableID = try insertTestActivity(
            db: db,
            start: 220,
            end: 260,
            appName: "Replaceable"
        )
        let crossingID = try insertTestActivity(
            db: db,
            start: 170,
            end: 230,
            appName: "Crossing"
        )
        _ = try awaitResult("create rebuild boundary work block") { completion in
            db.createManualWorkBlock(
                startTime: 100,
                endTime: 200,
                title: "Rebuild boundary",
                completion: completion
            )
        }.get()
        _ = try awaitResult("complete rebuild boundary review") { completion in
            db.completeReview(rangeStart: 100, rangeEnd: 200, completion: completion)
        }.get()
        insertRawEvents([
            RawEvent(
                id: nil,
                timestamp: 190,
                type: .appActivated,
                bundleId: "test.new",
                appName: "New",
                windowTitle: nil,
                payload: nil
            ),
            RawEvent(
                id: nil,
                timestamp: 280,
                type: .appActivated,
                bundleId: "test.end",
                appName: "End",
                windowTitle: nil,
                payload: nil
            )
        ], into: db)

        let summary = try awaitResult("clamped raw replay rebuild") { completion in
            db.rebuildSessionsFromRawEvents(
                rangeStart: 100,
                rangeEnd: 300,
                lookbackSeconds: 20,
                completion: completion
            )
        }.get()
        XCTAssertGreaterThan(summary.insertedCount, 0)

        let rows = fetchActivities(db: db, rangeStart: 0, rangeEnd: 300)
        let protected = try XCTUnwrap(rows.first(where: { $0.id == protectedID }))
        XCTAssertEqual(protected.startTime, 110)
        XCTAssertEqual(protected.endTime, 150)
        XCTAssertEqual(protected.appName, "Protected")
        XCTAssertFalse(rows.contains(where: { $0.id == replaceableID }))
        XCTAssertEqual(rows.first(where: { $0.id == crossingID })?.startTime, 170)
        XCTAssertEqual(rows.first(where: { $0.id == crossingID })?.endTime, 200)
        XCTAssertTrue(rows.contains(where: { $0.appName == "New" && $0.startTime == 200 }))
    }

    func testReviewedCheckpointClampsTagRecompute() throws {
        let db = makeTestDatabase("review-boundary-tags")
        let protectedID = try insertTestActivity(
            db: db,
            start: 110,
            end: 150,
            appName: "Boundary App"
        )
        let mutableID = try insertTestActivity(
            db: db,
            start: 220,
            end: 260,
            appName: "Boundary App"
        )
        _ = try awaitResult("create tag boundary work block") { completion in
            db.createManualWorkBlock(
                startTime: 100,
                endTime: 200,
                title: "Tag boundary",
                completion: completion
            )
        }.get()
        _ = try awaitResult("complete tag boundary review") { completion in
            db.completeReview(rangeStart: 100, rangeEnd: 200, completion: completion)
        }.get()

        let tagID = try awaitResult("insert boundary tag") { completion in
            db.insertTag(name: "Boundary Tag", color: "#123456", completion: completion)
        }.get()
        _ = try awaitResult("insert boundary rule") { completion in
            db.insertRule(
                name: "Boundary rule",
                enabled: true,
                matchAppName: "Boundary App",
                matchWindowTitle: nil,
                matchMode: .equals,
                tagId: tagID,
                priority: 100,
                completion: completion
            )
        }.get()

        let updated = try awaitResult("clamped tag recompute") { completion in
            db.recomputeTags(rangeStart: 0, rangeEnd: 300, completion: completion)
        }.get()
        XCTAssertEqual(updated, 1)
        let rows = fetchActivities(db: db, rangeStart: 0, rangeEnd: 300)
        XCTAssertNil(rows.first(where: { $0.id == protectedID })?.effectiveTagId)
        XCTAssertEqual(rows.first(where: { $0.id == mutableID })?.effectiveTagId, tagID)
    }

    func testReviewedCheckpointProtectsAutomaticCompaction() throws {
        let db = makeTestDatabase("review-boundary-compaction")
        let base = Int64(Date().timeIntervalSince1970) - 3_600
        let checkpoint = base + 1_000
        let protectedID = try insertTestActivity(
            db: db,
            start: base + 100,
            end: base + 105,
            appName: "Short"
        )
        let mutableID = try insertTestActivity(
            db: db,
            start: checkpoint + 100,
            end: checkpoint + 105,
            appName: "Short"
        )
        _ = try awaitResult("create compaction boundary work block") { completion in
            db.createManualWorkBlock(
                startTime: base,
                endTime: checkpoint,
                title: "Compaction boundary",
                completion: completion
            )
        }.get()
        _ = try awaitResult("complete compaction boundary review") { completion in
            db.completeReview(rangeStart: base, rangeEnd: checkpoint, completion: completion)
        }.get()

        let shortOutcome = try awaitResult("protect reviewed short session") { completion in
            db.mergeShortActivityIfNeeded(
                activityId: protectedID,
                startTime: base + 100,
                endTime: base + 105,
                appName: "Short",
                bundleId: nil,
                tagId: nil,
                isIdle: false,
                minDurationSeconds: 10,
                mergeGapSeconds: 0,
                completion: completion
            )
        }.get()
        XCTAssertEqual(shortOutcome.mergedCount, 0)
        XCTAssertEqual(shortOutcome.droppedCount, 0)

        let compaction = try awaitResult("compact only unreviewed sessions") { completion in
            db.compactRecentActivities(
                days: 1,
                minDurationSeconds: 10,
                mergeGapSeconds: 0,
                completion: completion
            )
        }.get()
        XCTAssertEqual(compaction.droppedCount, 1)
        let rows = fetchActivities(
            db: db,
            rangeStart: base,
            rangeEnd: Int64(Date().timeIntervalSince1970) + 1
        )
        XCTAssertTrue(rows.contains(where: { $0.id == protectedID }))
        XCTAssertFalse(rows.contains(where: { $0.id == mutableID }))
    }

    func testCleanupDoesNotChargeAShortOffTopicTabToItsNeighbours() throws {
        let db = makeTestDatabase("short-browser-titles")
        func record(_ start: Int64, _ end: Int64, _ title: String) throws -> Int64 {
            try insertTestActivity(db: db, start: start, end: end, appName: "Web", bundleId: "test.web", windowTitle: title)
        }
        _ = try record(100, 200, "ST447")
        let brief = try record(200, 204, "Concert - YouTube")
        _ = try record(204, 300, "ST447")
        let outcome = try awaitResult("discard a separate brief tab") { completion in
            db.mergeShortActivityIfNeeded(activityId: brief, startTime: 200, endTime: 204, appName: "Web",
                                          bundleId: "test.web", tagId: nil, isIdle: false,
                                          minDurationSeconds: 5, mergeGapSeconds: 3, completion: completion)
        }.get()
        XCTAssertEqual(outcome.mergedCount, 0)
        let rows = fetchActivities(db: db, rangeStart: 100, rangeEnd: 300)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(TimeEstimate.calculate(activities: rows, tags: [], start: 100, end: 300).learning, 196)
    }

    func testShortSessionCleanupDoesNotMergeAcrossPauseBoundary() throws {
        let db = makeTestDatabase("short-merge-pause-boundary")
        let base = Int64(Date().timeIntervalSince1970) - 600
        let previousID = try insertTestActivity(
            db: db,
            start: base,
            end: base + 100,
            appName: "Tie App",
            bundleId: "com.example.tie-break"
        )
        let shortID = try insertTestActivity(
            db: db,
            start: base + 101,
            end: base + 103,
            appName: "Tie App",
            bundleId: "com.example.tie-break"
        )
        insertRawEvents([
            RawEvent(
                id: nil,
                // Exercise the full extension span, not only the one-second gap. A short
                // activity that already straddles a restored pause tombstone must be dropped,
                // never absorbed into its matching predecessor.
                timestamp: base + 102,
                type: .trackingPaused,
                bundleId: nil,
                appName: nil,
                windowTitle: nil,
                payload: nil
            )
        ], into: db)

        let outcome = try awaitResult("short cleanup respects pause") { completion in
            db.mergeShortActivityIfNeeded(
                activityId: shortID,
                startTime: base + 101,
                endTime: base + 103,
                appName: "Tie App",
                bundleId: "com.example.tie-break",
                tagId: nil,
                isIdle: false,
                minDurationSeconds: 5,
                mergeGapSeconds: 3,
                completion: completion
            )
        }.get()

        XCTAssertEqual(outcome.mergedCount, 0)
        XCTAssertEqual(outcome.droppedCount, 1)
        let rows = fetchActivities(db: db, rangeStart: base - 1, rangeEnd: base + 110)
        XCTAssertEqual(rows.map(\.id), [previousID])
        XCTAssertEqual(rows.first?.endTime, base + 100)
    }

    func testTimeCorrectionIsExplicitAtomicAndOptionalForMatchingFutureWindows() throws {
        let db = makeTestDatabase("time-correction")
        func add(_ time: Int64, title: String) throws {
            _ = try insertTestActivity(db: db, start: time, end: time + 120, appName: "Safari",
                                       bundleId: "com.apple.Safari", windowTitle: title)
        }
        func estimate() throws -> TimeEstimate {
            try awaitResult("read estimates") {
                db.fetchTimeEstimate(start: 1_000, end: 2_000, includeReading: true, completion: $0)
            }.get()
        }
        try add(1_000, title: "Course portal")
        let original = try XCTUnwrap(estimate().slices.first?.source)
        try awaitResult("correct one record") {
            db.correctTime(original, edit: .set(.study, "Linear algebra", remember: true), completion: $0)
        }.get()
        let stale = awaitResult("stale correction") {
            db.correctTime(original, edit: .set(.light, "Stale", remember: true), completion: $0)
        }
        XCTAssertThrowsError(try stale.get())
        try add(1_120, title: "Course portal")
        try add(1_240, title: "Another window")
        let time = try estimate()
        XCTAssertEqual(time.learning, 240)
        XCTAssertEqual(time.seconds(.other), 120)
        XCTAssertEqual(time.subjects.first?.subject, .named("Linear algebra"))
        XCTAssertEqual(time.slices.map(\.label.basis), [.tag, .tag, .unclear])
        let tags = try awaitResult("settings") { db.fetchTags(completion: $0) }.get()
        XCTAssertFalse(tags.contains { $0.name.contains("Stale") })
        let current = try XCTUnwrap(time.slices.last?.source)
        try awaitResult("one record only") {
            db.correctTime(current, edit: .set(.practice, "Writing", remember: false), completion: $0)
        }.get()
        let changed = try XCTUnwrap(estimate().slices.last?.source)
        XCTAssertEqual(try estimate().seconds(.practice), 120)
        try awaitResult("return to automatic") {
            db.correctTime(changed, edit: .automatic, completion: $0)
        }.get()
        XCTAssertEqual(try estimate().seconds(.other), 120)
    }

    func testMonthWithoutReviewUsesRecordedActivityInsteadOfDefaultBrowserTags() throws {
        let db = makeTestDatabase("automatic-month")
        let start: Int64 = 1_750_032_000
        // Start at the capture boundary. A restored database must still distinguish
        // three successive tabs of the same browser, and must not bill overnight gaps.
        var events: [RawEvent] = []
        for day in 0..<30 {
            let t = start + Int64(day) * 86_400
            for (index, title) in ["ST447 Moodle", "Funny cats — YouTube", nil].enumerated() {
                events.append(RawEvent(id: nil, timestamp: t + Int64(index) * 600, type: .appActivated,
                                       bundleId: "com.apple.Safari", appName: "Safari", windowTitle: title, payload: nil))
            }
            events.append(RawEvent(id: nil, timestamp: t + 1_800, type: .appActivated,
                                   bundleId: "com.apple.dt.Xcode", appName: "Xcode",
                                   windowTitle: "Atlas — Main.swift", payload: nil))
            events.append(RawEvent(id: nil, timestamp: t + 3_600,
                                   type: day.isMultiple(of: 2) ? .trackingPaused : .observationEnded,
                                   bundleId: nil, appName: nil, windowTitle: nil, payload: nil))
        }
        insertRawEvents(events, into: db)
        let replay = rebuild(db: db, rangeStart: start, rangeEnd: start + 30 * 86_400)
        XCTAssertEqual(replay.insertedCount, 30 * 4)
        XCTAssertEqual(replay.droppedCount, 0)

        let time = try awaitResult("unattended month") { completion in
            db.fetchTimeEstimate(start: start, end: start + 30 * 86_400, includeReading: true,
                                 completion: completion)
        }.get()
        XCTAssertEqual(time.observed, 30 * 3_600)
        XCTAssertEqual(time.learning, 5 * 3_600)
        XCTAssertEqual(time.seconds(.project), 15 * 3_600)
        XCTAssertEqual(time.seconds(.other), 5 * 3_600)
        XCTAssertEqual(time.seconds(.leisure), 5 * 3_600)
        XCTAssertEqual(time.subjects.map(\.subject), [.named("Atlas"), .named("ST447")])
        XCTAssertNil(time.reviewCheckpoint)
    }

    func testCompactionPreservesSubjectChangesInsideOneBrowser() throws {
        let db = makeTestDatabase("compaction-window-subjects")
        let start = Int64(Date().timeIntervalSince1970) - 600
        let titles = ["ST447 lecture", "YouTube", "YouTube", "ST445 coursework"]
        for (index, title) in titles.enumerated() {
            let time = start + Int64(index) * 100
            _ = try insertTestActivity(db: db, start: time, end: time + 100,
                                       appName: "Safari", bundleId: "com.apple.Safari", windowTitle: title)
        }
        let summary = try awaitResult("compact adjacent browser tabs") { completion in
            db.compactRecentActivities(days: 1, minDurationSeconds: 5, mergeGapSeconds: 3, completion: completion)
        }.get()
        XCTAssertEqual(summary.mergedCount, 1)
        let rows = fetchActivities(db: db, rangeStart: start, rangeEnd: start + 400)
            .sorted { $0.startTime < $1.startTime }
        XCTAssertEqual(rows.compactMap(\.windowTitle), ["ST447 lecture", "YouTube", "ST445 coursework"])
        XCTAssertEqual(rows.map { $0.endTime - $0.startTime }, [100, 200, 100])
    }

    func testCompactionDoesNotMergeSameAppAcrossPauseBoundary() throws {
        let db = makeTestDatabase("compaction-pause-boundary")
        let base = Int64(Date().timeIntervalSince1970) - 600
        _ = try insertTestActivity(
            db: db,
            start: base,
            end: base + 100,
            appName: "Tie App",
            bundleId: "com.example.tie-break"
        )
        _ = try insertTestActivity(
            db: db,
            start: base + 101,
            end: base + 200,
            appName: "Tie App",
            bundleId: "com.example.tie-break"
        )
        insertRawEvents([
            RawEvent(
                id: nil,
                timestamp: base + 100,
                type: .trackingPaused,
                bundleId: nil,
                appName: nil,
                windowTitle: nil,
                payload: nil
            )
        ], into: db)

        let summary = try awaitResult("compaction respects pause") { completion in
            db.compactRecentActivities(
                days: 1,
                minDurationSeconds: 1,
                mergeGapSeconds: 3,
                completion: completion
            )
        }.get()

        XCTAssertEqual(summary.mergedCount, 0)
        let rows = fetchActivities(db: db, rangeStart: base - 1, rangeEnd: base + 210)
            .sorted { $0.startTime < $1.startTime }
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.map(\.startTime), [base, base + 101])
        XCTAssertEqual(rows.map(\.endTime), [base + 100, base + 200])
    }

    func testShortCleanupUsesStableIDTieBreakForEqualTimeCandidates() throws {
        let db = makeTestDatabase("short-merge-equal-time-order")
        let base = Int64(Date().timeIntervalSince1970) - 600
        let olderID = try insertTestActivity(
            db: db,
            start: base,
            end: base + 100,
            appName: "Tie App",
            bundleId: "com.example.tie-break"
        )
        let newerID = try insertTestActivity(
            db: db,
            start: base + 50,
            end: base + 100,
            appName: "Tie App",
            bundleId: "com.example.tie-break"
        )
        let shortID = try insertTestActivity(
            db: db,
            start: base + 101,
            end: base + 102,
            appName: "Tie App",
            bundleId: "com.example.tie-break"
        )

        let selectedPrevious = try db.fetchPreviousActivity(
            endBefore: base + 101,
            excludingId: shortID
        )
        XCTAssertEqual(selectedPrevious?.id, newerID)
        XCTAssertNotEqual(selectedPrevious?.id, olderID)
        XCTAssertTrue(db.activitySignatureMatches(
            summary: try XCTUnwrap(selectedPrevious),
            appName: "Tie App",
            bundleId: "com.example.tie-break",
            tagId: nil,
            isIdle: false
        ))
        XCTAssertFalse(try db.hasTrackingPauseBoundaryInternal(
            between: base + 100,
            and: base + 102
        ))

        let outcome = try awaitResult("merge against deterministic previous candidate") { completion in
            db.mergeShortActivityIfNeeded(
                activityId: shortID,
                startTime: base + 101,
                endTime: base + 102,
                appName: "Tie App",
                bundleId: "com.example.tie-break",
                tagId: nil,
                isIdle: false,
                minDurationSeconds: 5,
                mergeGapSeconds: 3,
                completion: completion
            )
        }.get()
        XCTAssertEqual(outcome.mergedCount, 1)
        XCTAssertEqual(outcome.droppedCount, 1)

        let rows = fetchActivities(db: db, rangeStart: base - 1, rangeEnd: base + 110)
        XCTAssertEqual(rows.first(where: { $0.id == olderID })?.endTime, base + 100)
        XCTAssertEqual(rows.first(where: { $0.id == newerID })?.endTime, base + 102)
        XCTAssertFalse(rows.contains(where: { $0.id == shortID }))
    }

    func testReviewedRawEvidenceDeletionRetainsPauseBoundaryTombstone() throws {
        let db = makeTestDatabase("review-delete-retains-pause-tombstone")
        let completed = try makeReviewRevisionFixture(db: db, rangeStart: 11_000)
        insertRawEvents([
            RawEvent(
                id: nil,
                timestamp: 11_000,
                type: .appActivated,
                bundleId: "com.apple.Safari",
                appName: "Safari",
                windowTitle: "Sensitive title",
                payload: nil
            ),
            RawEvent(
                id: nil,
                timestamp: 11_010,
                type: .trackingPaused,
                bundleId: nil,
                appName: nil,
                windowTitle: nil,
                payload: nil
            ),
            RawEvent(
                id: nil,
                timestamp: 11_015,
                type: .trackingResumed,
                bundleId: nil,
                appName: nil,
                windowTitle: nil,
                payload: nil
            ),
            RawEvent(
                id: nil,
                timestamp: 11_020,
                type: .idleEnter,
                bundleId: nil,
                appName: nil,
                windowTitle: nil,
                payload: RawEventPayload.idle(idleSeconds: 300).toJSONString()
            )
        ], into: db)

        _ = try awaitResult("delete reviewed evidence while retaining pause tombstone") { completion in
            db.deleteReviewedEvidence(
                snapshotID: completed.snapshot.id,
                deletedAt: Date(timeIntervalSince1970: 12_000),
                completion: completion
            )
        }.get()

        let remaining = try awaitResult("fetch retained pause tombstone") { completion in
            db.fetchRawEvents(start: 11_000, end: 11_180, completion: completion)
        }.get()
        XCTAssertEqual(remaining.map(\.type), [.trackingPaused, .trackingResumed])
        XCTAssertEqual(remaining.map(\.timestamp), [11_010, 11_015])
        XCTAssertTrue(remaining.allSatisfy { $0.bundleId == nil })
        XCTAssertTrue(remaining.allSatisfy { $0.appName == nil })
        XCTAssertTrue(remaining.allSatisfy { $0.windowTitle == nil })
        XCTAssertNil(remaining.first?.payload)
    }

    func testDatabaseInitializationFailureClosesConnection() throws {
        let url = makeTempDatabaseURL("corrupt-initialization")
        try Data("not a sqlite database".utf8).write(to: url, options: .atomic)
        let db = DatabaseService.makeTestInstance(databaseURL: url)

        XCTAssertThrowsError(try db.openDatabaseIfNeeded())
        XCTAssertFalse(db.isInitialized)
        XCTAssertNil(db.db)
    }

    func testV105PublicArchiveUpgradePreservesDataAndRestorablePlaintextBackup() throws {
        let archiveURL = makeTempDatabaseURL("v1-0-5-upgrade")
        let rollbackURL = makeTempDatabaseURL("v1-0-5-rollback")
        let exportFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("chronicle-v1-0-5-upgrade-exports-\(UUID().uuidString)", isDirectory: true)
        let reportDefaultsName = "chronicle-tests-v1-0-5-reports-\(UUID().uuidString)"
        let reportDefaults = try XCTUnwrap(UserDefaults(suiteName: reportDefaultsName))
        let dailyExportFolder = exportFolder.appendingPathComponent("v105-daily", isDirectory: true)
        let weeklyExportFolder = exportFolder.appendingPathComponent("v105-weekly", isDirectory: true)
        let csvExportFolder = exportFolder.appendingPathComponent("v105-csv", isDirectory: true)
        for folder in [dailyExportFolder, weeklyExportFolder, csvExportFolder] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        defer {
            for url in [archiveURL, rollbackURL] {
                try? FileManager.default.removeItem(at: url)
                try? FileManager.default.removeItem(atPath: url.path + "-wal")
                try? FileManager.default.removeItem(atPath: url.path + "-shm")
            }
            reportDefaults.removePersistentDomain(forName: reportDefaultsName)
            try? FileManager.default.removeItem(at: exportFolder)
        }

        // v1.0.5 stored export preferences in UserDefaults rather than its SQLite archive. Seed
        // the exact public-tag keys and security-scoped bookmark format directly, instead of
        // routing through the candidate's bookmark-writing implementation.
        let legacyActivityDate = Date(timeIntervalSince1970: 1_700_001_800)
        let legacyDailyBookmark = try dailyExportFolder.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let legacyWeeklyBookmark = try weeklyExportFolder.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let legacyCsvBookmark = try csvExportFolder.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let legacyDailyStatusDate = Date(timeIntervalSince1970: 1_700_001_801)
        let legacyWeeklyStatusDate = Date(timeIntervalSince1970: 1_700_001_802)
        let legacyCsvStatusDate = Date(timeIntervalSince1970: 1_700_001_803)
        reportDefaults.set(legacyDailyBookmark, forKey: "reports.dailyFolderBookmark")
        reportDefaults.set(legacyWeeklyBookmark, forKey: "reports.weeklyFolderBookmark")
        reportDefaults.set(legacyCsvBookmark, forKey: "reports.csvFolderBookmark")
        reportDefaults.set(true, forKey: "reports.enableAutoDailyExport")
        reportDefaults.set(true, forKey: "reports.enableAutoWeeklyExport")
        reportDefaults.set(false, forKey: "reports.overwriteDailyExports")
        reportDefaults.set(false, forKey: "reports.overwriteWeeklyExports")
        reportDefaults.set(false, forKey: "reports.overwriteCsvExports")
        reportDefaults.set(
            ReportService.dayKey(for: legacyActivityDate),
            forKey: "reports.lastExportedDay"
        )
        reportDefaults.set(
            ReportService.weekKey(for: legacyActivityDate),
            forKey: "reports.lastExportedWeek"
        )
        reportDefaults.set(
            legacyDailyStatusDate.timeIntervalSince1970,
            forKey: "reports.lastDailyExportAt"
        )
        reportDefaults.set(
            legacyWeeklyStatusDate.timeIntervalSince1970,
            forKey: "reports.lastWeeklyExportAt"
        )
        reportDefaults.set(
            legacyCsvStatusDate.timeIntervalSince1970,
            forKey: "reports.lastCsvExportAt"
        )
        reportDefaults.set("V105_DAILY_STATUS", forKey: "reports.lastDailyExportMessage")
        reportDefaults.set("V105_WEEKLY_STATUS", forKey: "reports.lastWeeklyExportMessage")
        reportDefaults.set("V105_CSV_STATUS", forKey: "reports.lastCsvExportMessage")
        reportDefaults.set(true, forKey: "reports.lastDailyExportIsError")
        reportDefaults.set(false, forKey: "reports.lastWeeklyExportIsError")
        reportDefaults.set(true, forKey: "reports.lastCsvExportIsError")
        XCTAssertTrue(reportDefaults.synchronize())

        // Schema copied from the public v1.0.5 tag (build 6), including every
        // table and migration marker that existed before the review domain.
        var legacy: OpaquePointer?
        XCTAssertEqual(sqlite3_open(archiveURL.path, &legacy), SQLITE_OK)
        let legacySQL = """
        PRAGMA journal_mode=DELETE;
        CREATE TABLE Activities (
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
        CREATE TABLE Markers (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            timestamp INTEGER NOT NULL,
            text TEXT NOT NULL
        );
        CREATE TABLE MarkerSpans (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            start_time INTEGER NOT NULL,
            end_time INTEGER,
            text TEXT NOT NULL
        );
        CREATE TABLE Tags (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL UNIQUE,
            color TEXT
        );
        CREATE TABLE Rules (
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
        CREATE TABLE AppMappings (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            bundle_id TEXT NOT NULL UNIQUE,
            app_name TEXT NOT NULL,
            tag_id INTEGER,
            updated_at INTEGER NOT NULL,
            tagging_mode TEXT NOT NULL DEFAULT 'auto'
        );
        CREATE TABLE RawEvents (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            ts INTEGER NOT NULL,
            type TEXT NOT NULL,
            bundle_id TEXT,
            app_name TEXT,
            window_title TEXT,
            payload TEXT
        );
        CREATE TABLE SchemaMigrations (
            name TEXT PRIMARY KEY,
            applied_at INTEGER NOT NULL
        );

        INSERT INTO Tags (id, name, color) VALUES (42, 'Legacy Focus', '#123456');
        INSERT INTO Activities (
            id, start_time, end_time, app_name, bundle_id, window_title, is_idle,
            tag_id, rule_tag_id, user_tag_override_id, effective_tag_id
        ) VALUES (
            7, 1700000000, 1700003600, 'Legacy Editor', 'example.legacy.editor',
            'Release Notes', 0, 42, 42, NULL, 42
        );
        INSERT INTO Markers (id, timestamp, text)
        VALUES (8, 1700000100, 'Legacy point note');
        INSERT INTO MarkerSpans (id, start_time, end_time, text)
        VALUES (9, 1700000200, 1700000300, 'Legacy interval note');
        INSERT INTO Rules (
            id, name, enabled, match_bundle_id, match_app_name, match_window_title,
            match_mode, tag_id, priority
        ) VALUES (
            10, 'Legacy editor rule', 1, 'example.legacy.editor', 'Legacy Editor',
            'Release', 'contains', 42, 50
        );
        INSERT INTO AppMappings (
            id, bundle_id, app_name, tag_id, updated_at, tagging_mode
        ) VALUES (
            11, 'example.legacy.editor', 'Legacy Editor', 42, 1700000000, 'mapping_only'
        );
        INSERT INTO RawEvents (
            id, ts, type, bundle_id, app_name, window_title, payload
        ) VALUES (
            12, 1700000000, 'app_activated', 'example.legacy.editor',
            'Legacy Editor', 'Release Notes', NULL
        );
        INSERT INTO SchemaMigrations (name, applied_at) VALUES
            ('2026_01_add_bundle_id', 1700000000),
            ('2026_02_raw_events', 1700000000),
            ('2026_03_effective_tag_columns', 1700000000),
            ('2026_04_rules_match_bundle_id', 1700000000),
            ('2026_05_app_mappings_tagging_mode', 1700000000);
        """
        XCTAssertEqual(sqlite3_exec(legacy, legacySQL, nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_close(legacy), SQLITE_OK)
        legacy = nil

        try FileManager.default.copyItem(at: archiveURL, to: rollbackURL)
        XCTAssertEqual(try SQLCipherDatabase.fileFormat(at: rollbackURL), .plaintextSQLite)

        let database = DatabaseService.makeTestInstance(databaseURL: archiveURL)
        try database.openDatabaseIfNeeded()

        XCTAssertEqual(try SQLCipherDatabase.fileFormat(at: archiveURL), .encryptedOrUnknown)
        let activity = try XCTUnwrap(
            fetchActivities(db: database, rangeStart: 1_699_999_999, rangeEnd: 1_700_003_601).first
        )
        XCTAssertEqual(activity.id, 7)
        XCTAssertEqual(activity.appName, "Legacy Editor")
        XCTAssertEqual(activity.windowTitle, "Release Notes")
        XCTAssertEqual(activity.effectiveTagId, 42)

        XCTAssertEqual(
            fetchMarkers(db: database, rangeStart: 1_700_000_000, rangeEnd: 1_700_000_200).map(\.text),
            ["Legacy point note"]
        )
        XCTAssertEqual(
            fetchMarkerSpans(db: database, rangeStart: 1_700_000_000, rangeEnd: 1_700_000_400).map(\.text),
            ["Legacy interval note"]
        )
        XCTAssertTrue(fetchTags(db: database).contains { $0.id == 42 && $0.name == "Legacy Focus" })

        let rules = try awaitResult("fetch upgraded legacy rules") { database.fetchRules(completion: $0) }.get()
        XCTAssertTrue(rules.contains {
            $0.id == 10 && $0.matchBundleId == "example.legacy.editor" && $0.tagId == 42
        })
        let mappings = try awaitResult("fetch upgraded legacy mappings") {
            database.fetchAppMappings(completion: $0)
        }.get()
        XCTAssertTrue(mappings.contains {
            $0.id == 11 && $0.bundleId == "example.legacy.editor" && $0.taggingMode == .mappingOnly
        })
        let rawEventCount = try awaitResult("count upgraded legacy raw events") {
            database.fetchRawEventCount(start: 1_699_999_999, end: 1_700_000_001, completion: $0)
        }.get()
        XCTAssertEqual(rawEventCount, 1)

        let expectedMigrations: Set<String> = [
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
            "2026_13_review_snapshot_notes"
        ]
        let appliedMigrations = try database.queue.sync { try database.fetchAppliedMigrationIds() }
        XCTAssertEqual(appliedMigrations, expectedMigrations)
        let requiredNewTables = [
            "ReviewSnapshots",
            "WorkBlocks",
            "WorkBlockOverrides",
            "WorkBlockEvidence",
            "ReviewSnapshotBlocks",
            "ReviewSnapshotNotes",
            "ExportRecords",
            "ActivitySplitAliases",
            "WorkBlockStructuralEdits",
            SQLCipherDatabase.archiveContentIdentityTable
        ]
        for table in requiredNewTables {
            XCTAssertTrue(try database.queue.sync { try database.tableExists(table) }, table)
        }

        let projection = WorkBlockProjectionService.makeTestInstance(database: database)
        let projected = try awaitResult("project upgraded legacy activity") {
            projection.refreshNow(through: 1_700_003_601, completion: $0)
        }.get()
        XCTAssertEqual(projected.count, 1)
        XCTAssertEqual(projected.first?.inferredTitle, "Release Notes")

        let upgradedReportSettings = ReportSettings.makeTestInstance(defaults: reportDefaults)
        XCTAssertEqual(upgradedReportSettings.dailyFolderBookmark, legacyDailyBookmark)
        XCTAssertEqual(upgradedReportSettings.weeklyFolderBookmark, legacyWeeklyBookmark)
        XCTAssertEqual(upgradedReportSettings.csvFolderBookmark, legacyCsvBookmark)
        XCTAssertTrue(upgradedReportSettings.enableAutoDailyExport)
        XCTAssertTrue(upgradedReportSettings.enableAutoWeeklyExport)
        XCTAssertEqual(
            upgradedReportSettings.lastExportedDay,
            ReportService.dayKey(for: legacyActivityDate)
        )
        XCTAssertEqual(
            upgradedReportSettings.lastExportedWeek,
            ReportService.weekKey(for: legacyActivityDate)
        )
        XCTAssertEqual(
            upgradedReportSettings.lastDailyExportAt,
            legacyDailyStatusDate.timeIntervalSince1970
        )
        XCTAssertEqual(
            upgradedReportSettings.lastWeeklyExportAt,
            legacyWeeklyStatusDate.timeIntervalSince1970
        )
        XCTAssertEqual(
            upgradedReportSettings.lastCsvExportAt,
            legacyCsvStatusDate.timeIntervalSince1970
        )
        XCTAssertNil(upgradedReportSettings.lastDailyExportFileName)
        XCTAssertNil(upgradedReportSettings.lastWeeklyExportFileName)
        XCTAssertNil(upgradedReportSettings.lastCsvExportFileName)
        XCTAssertNil(reportDefaults.string(forKey: "reports.lastDailyExportMessage"))
        XCTAssertNil(reportDefaults.string(forKey: "reports.lastWeeklyExportMessage"))
        XCTAssertNil(reportDefaults.string(forKey: "reports.lastCsvExportMessage"))
        XCTAssertTrue(upgradedReportSettings.lastDailyExportIsError)
        XCTAssertFalse(upgradedReportSettings.lastWeeklyExportIsError)
        XCTAssertTrue(upgradedReportSettings.lastCsvExportIsError)
        XCTAssertFalse(upgradedReportSettings.dailyExportSucceeded(for: legacyActivityDate))
        XCTAssertTrue(upgradedReportSettings.dailyExportFailed(for: legacyActivityDate))
        XCTAssertTrue(upgradedReportSettings.weeklyExportSucceeded(for: legacyActivityDate))
        XCTAssertEqual(
            try upgradedReportSettings.resolveDailyFolderURL()?.resolvingSymlinksInPath().path,
            dailyExportFolder.resolvingSymlinksInPath().path
        )
        XCTAssertEqual(
            try upgradedReportSettings.resolveWeeklyFolderURL()?.resolvingSymlinksInPath().path,
            weeklyExportFolder.resolvingSymlinksInPath().path
        )
        XCTAssertEqual(
            try upgradedReportSettings.resolveCsvFolderURL()?.resolvingSymlinksInPath().path,
            csvExportFolder.resolvingSymlinksInPath().path
        )

        let reports = ReportService.makeTestInstance(
            database: database,
            settings: upgradedReportSettings,
            allowedBundleIds: ["example.legacy.editor"]
        )
        let dailyExport = try awaitResult("export daily report from upgraded v1.0.5 archive") {
            reports.generateDailyReport(
                date: legacyActivityDate,
                notes: "Upgraded daily export",
                completion: $0
            )
        }.get()
        let dailyContent = try String(contentsOf: dailyExport.fileURL, encoding: .utf8)
        XCTAssertTrue(dailyContent.contains("Legacy Editor"))
        XCTAssertTrue(dailyContent.contains("Release Notes"))
        XCTAssertTrue(dailyContent.contains("Legacy point note"))
        XCTAssertTrue(dailyContent.contains("Upgraded daily export"))

        let weeklyExport = try awaitResult("export weekly report from upgraded v1.0.5 archive") {
            reports.generateWeeklyReport(
                for: legacyActivityDate,
                notes: "Upgraded weekly export",
                completion: $0
            )
        }.get()
        let weeklyContent = try String(contentsOf: weeklyExport.fileURL, encoding: .utf8)
        XCTAssertTrue(weeklyContent.contains("Legacy Editor"))
        XCTAssertTrue(weeklyContent.contains("Legacy point note"))
        XCTAssertTrue(weeklyContent.contains("Legacy Focus"))
        XCTAssertTrue(weeklyContent.contains("Upgraded weekly export"))

        let defaultCSVExport = try awaitResult("export default CSV from upgraded v1.0.5 archive") {
            reports.exportCSV(range: .day(legacyActivityDate), completion: $0)
        }.get()
        let defaultCSVContent = try String(contentsOf: defaultCSVExport.fileURL, encoding: .utf8)
        XCTAssertEqual(
            defaultCSVContent.components(separatedBy: .newlines).first,
            CSVExportColumn.defaultColumns.map(\.rawValue).joined(separator: ",")
        )
        XCTAssertTrue(defaultCSVContent.contains("Legacy Editor"))
        XCTAssertTrue(defaultCSVContent.contains("example.legacy.editor"))
        XCTAssertTrue(defaultCSVContent.contains("Release Notes"))
        XCTAssertTrue(defaultCSVContent.contains("Legacy Focus"))

        let customCSVExport = try awaitResult("export custom CSV from upgraded v1.0.5 archive") {
            reports.exportCSV(
                range: .day(legacyActivityDate),
                columns: [.appName, .windowTitle, .effectiveTagName],
                completion: $0
            )
        }.get()
        let customCSVContent = try String(contentsOf: customCSVExport.fileURL, encoding: .utf8)
        XCTAssertEqual(
            customCSVContent.components(separatedBy: .newlines).first,
            "app_name,window_title,effective_tag_name"
        )
        XCTAssertTrue(customCSVContent.contains("Legacy Editor,Release Notes,Legacy Focus"))

        // Persist deterministic post-upgrade status through a new settings instance, mirroring
        // an app relaunch after all three export paths have run successfully.
        let restoredDailyStatusDate = Date(timeIntervalSince1970: 1_700_004_101)
        let restoredWeeklyStatusDate = Date(timeIntervalSince1970: 1_700_004_102)
        let restoredCsvStatusDate = Date(timeIntervalSince1970: 1_700_004_103)
        upgradedReportSettings.lastExportedDay = ReportService.dayKey(for: legacyActivityDate)
        upgradedReportSettings.lastExportedWeek = ReportService.weekKey(for: legacyActivityDate)
        upgradedReportSettings.recordExportSuccess(
            kind: .daily,
            fileName: "RESTORED_DAILY_SUCCESS.md",
            date: restoredDailyStatusDate
        )
        upgradedReportSettings.recordExportSuccess(
            kind: .weekly,
            fileName: "RESTORED_WEEKLY_SUCCESS.md",
            date: restoredWeeklyStatusDate
        )
        upgradedReportSettings.recordExportSuccess(
            kind: .csv,
            fileName: "RESTORED_CSV_SUCCESS.csv",
            disposition: .updatedOwnedFile,
            date: restoredCsvStatusDate
        )
        XCTAssertTrue(reportDefaults.synchronize())

        let restoredReportSettings = ReportSettings.makeTestInstance(defaults: reportDefaults)
        XCTAssertEqual(
            restoredReportSettings.lastExportedDay,
            ReportService.dayKey(for: legacyActivityDate)
        )
        XCTAssertEqual(
            restoredReportSettings.lastExportedWeek,
            ReportService.weekKey(for: legacyActivityDate)
        )
        XCTAssertEqual(
            restoredReportSettings.lastDailyExportAt,
            restoredDailyStatusDate.timeIntervalSince1970
        )
        XCTAssertEqual(
            restoredReportSettings.lastWeeklyExportAt,
            restoredWeeklyStatusDate.timeIntervalSince1970
        )
        XCTAssertEqual(
            restoredReportSettings.lastCsvExportAt,
            restoredCsvStatusDate.timeIntervalSince1970
        )
        XCTAssertEqual(restoredReportSettings.lastDailyExportFileName, "RESTORED_DAILY_SUCCESS.md")
        XCTAssertEqual(restoredReportSettings.lastWeeklyExportFileName, "RESTORED_WEEKLY_SUCCESS.md")
        XCTAssertEqual(restoredReportSettings.lastCsvExportFileName, "RESTORED_CSV_SUCCESS.csv")
        XCTAssertEqual(restoredReportSettings.lastCsvExportDisposition, .updatedOwnedFile)
        XCTAssertFalse(restoredReportSettings.lastDailyExportIsError)
        XCTAssertFalse(restoredReportSettings.lastWeeklyExportIsError)
        XCTAssertFalse(restoredReportSettings.lastCsvExportIsError)
        XCTAssertTrue(restoredReportSettings.dailyExportSucceeded(for: legacyActivityDate))
        XCTAssertFalse(restoredReportSettings.dailyExportFailed(for: legacyActivityDate))
        XCTAssertTrue(restoredReportSettings.weeklyExportSucceeded(for: legacyActivityDate))
        XCTAssertEqual(
            try restoredReportSettings.resolveDailyFolderURL()?.resolvingSymlinksInPath().path,
            dailyExportFolder.resolvingSymlinksInPath().path
        )
        XCTAssertEqual(
            try restoredReportSettings.resolveWeeklyFolderURL()?.resolvingSymlinksInPath().path,
            weeklyExportFolder.resolvingSymlinksInPath().path
        )
        XCTAssertEqual(
            try restoredReportSettings.resolveCsvFolderURL()?.resolvingSymlinksInPath().path,
            csvExportFolder.resolvingSymlinksInPath().path
        )

        // The candidate migrates only the working copy. A user-created pre-upgrade
        // backup remains a byte-for-byte v1.0.5 SQLite archive that the old build can read.
        XCTAssertEqual(try SQLCipherDatabase.fileFormat(at: rollbackURL), .plaintextSQLite)
        var rollback: OpaquePointer?
        XCTAssertEqual(
            sqlite3_open_v2(rollbackURL.path, &rollback, SQLITE_OPEN_READONLY, nil),
            SQLITE_OK
        )
        defer { sqlite3_close(rollback) }
        var statement: OpaquePointer?
        XCTAssertEqual(
            sqlite3_prepare_v2(
                rollback,
                "SELECT app_name, window_title FROM Activities WHERE id = 7;",
                -1,
                &statement,
                nil
            ),
            SQLITE_OK
        )
        defer { sqlite3_finalize(statement) }
        XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
        XCTAssertEqual(String(cString: sqlite3_column_text(statement, 0)), "Legacy Editor")
        XCTAssertEqual(String(cString: sqlite3_column_text(statement, 1)), "Release Notes")
    }

    func testWindowTitleMigrationPreservesExtendedTags() throws {
        let url = makeTempDatabaseURL("window-title-migration-tags")
        var legacyDB: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &legacyDB), SQLITE_OK)
        let sql = """
        CREATE TABLE Activities (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            start_time INTEGER NOT NULL,
            end_time INTEGER NOT NULL,
            app_name TEXT NOT NULL,
            bundle_id TEXT,
            window_title TEXT NOT NULL,
            is_idle INTEGER NOT NULL DEFAULT 0,
            tag_id INTEGER,
            rule_tag_id INTEGER,
            user_tag_override_id INTEGER,
            effective_tag_id INTEGER
        );
        INSERT INTO Activities (
            start_time, end_time, app_name, bundle_id, window_title, is_idle,
            tag_id, rule_tag_id, user_tag_override_id, effective_tag_id
        ) VALUES (100, 200, 'Safari', 'com.apple.Safari', 'Project', 0, 12, 11, 12, 12);
        """
        XCTAssertEqual(sqlite3_exec(legacyDB, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(legacyDB)

        let db = DatabaseService.makeTestInstance(databaseURL: url)
        try db.openDatabaseIfNeeded()
        let row = fetchActivities(db: db, rangeStart: 99, rangeEnd: 201).first
        XCTAssertEqual(row?.ruleTagId, 11)
        XCTAssertEqual(row?.userTagOverrideId, 12)
        XCTAssertEqual(row?.effectiveTagId, 12)
    }

    func testLegacyDatabaseMigrationIncludesCommittedWALData() throws {
        let liveURL = makeTempDatabaseURL("legacy-wal-live")
        let sourceURL = makeTempDatabaseURL("legacy-wal-source")
        let destinationURL = makeTempDatabaseURL("legacy-wal-destination")
        defer {
            for databaseURL in [liveURL, sourceURL, destinationURL] {
                for suffix in ["", "-wal", "-shm", "-journal"] {
                    try? FileManager.default.removeItem(
                        at: URL(fileURLWithPath: databaseURL.path + suffix)
                    )
                }
            }
        }
        var source: OpaquePointer?
        XCTAssertEqual(sqlite3_open(liveURL.path, &source), SQLITE_OK)
        defer { sqlite3_close(source) }
        XCTAssertEqual(sqlite3_exec(source, "PRAGMA journal_mode=WAL;", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(source, "PRAGMA wal_autocheckpoint=0;", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(source, "CREATE TABLE Sample (value TEXT NOT NULL);", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(source, "INSERT INTO Sample VALUES ('preserved');", nil, nil, nil), SQLITE_OK)
        let liveWALURL = URL(fileURLWithPath: liveURL.path + "-wal")
        XCTAssertTrue(FileManager.default.fileExists(atPath: liveWALURL.path))

        // Copy a quiescent WAL-mode file set while its committed row still lives in the WAL, then
        // migrate the copy with no live connection. This models crash-recovery input without
        // contradicting the separate fail-closed contract for a still-running previous build.
        try FileManager.default.copyItem(at: liveURL, to: sourceURL)
        try FileManager.default.copyItem(
            at: liveWALURL,
            to: URL(fileURLWithPath: sourceURL.path + "-wal")
        )
        sqlite3_close(source)
        source = nil
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path + "-wal"))

        let testKey = Data(repeating: 0xA5, count: 32)
        try AppRuntime.migrateSQLiteDatabase(
            from: sourceURL,
            to: destinationURL,
            encryptionKey: testKey
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path + "-wal"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path + "-shm"))

        let opened = try SQLCipherDatabase.openEncryptedDatabase(
            at: destinationURL,
            key: testKey,
            createIfMissing: false
        )
        let destination = opened.handle
        defer { sqlite3_close(destination) }
        var statement: OpaquePointer?
        let prepareResult = sqlite3_prepare_v2(destination, "SELECT value FROM Sample;", -1, &statement, nil)
        XCTAssertEqual(prepareResult, SQLITE_OK)
        guard prepareResult == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
        let text = try XCTUnwrap(sqlite3_column_text(statement, 0))
        XCTAssertEqual(String(cString: text), "preserved")

        var integrityStatement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(destination, "PRAGMA integrity_check;", -1, &integrityStatement, nil), SQLITE_OK)
        defer { sqlite3_finalize(integrityStatement) }
        XCTAssertEqual(sqlite3_step(integrityStatement), SQLITE_ROW)
        let integrityResult = try XCTUnwrap(sqlite3_column_text(integrityStatement, 0))
        XCTAssertEqual(String(cString: integrityResult), "ok")
    }

    func testFailedLegacyDatabaseMigrationDoesNotCommitDestination() throws {
        let sourceURL = makeTempDatabaseURL("legacy-corrupt-source")
        let destinationURL = makeTempDatabaseURL("legacy-corrupt-destination")
        try Data("not sqlite".utf8).write(to: sourceURL, options: .atomic)

        XCTAssertThrowsError(try AppRuntime.migrateSQLiteDatabase(
            from: sourceURL,
            to: destinationURL,
            encryptionKey: Data(repeating: 0xA5, count: 32)
        ))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destinationURL.path))
    }

    func testWipeDatabaseDisablesOldServiceUntilProcessRestart() {
        let db = makeTestDatabase("wipe-reopen")
        let databaseURL = URL(fileURLWithPath: db.databasePath)
        let service = QuickMarkerService.makeTestInstance(database: db)
        let markerTimestamp: Int64 = 80_000

        let createExpectation = XCTestExpectation(description: "create marker before wipe")
        service.createPointFromMenu(
            text: "Before Wipe",
            at: Date(timeIntervalSince1970: TimeInterval(markerTimestamp))
        ) { result in
            if case .failure(let error) = result {
                XCTFail("Create marker before wipe failed: \(error)")
            }
            createExpectation.fulfill()
        }
        wait(for: [createExpectation], timeout: 5)

        XCTAssertEqual(fetchMarkers(db: db, rangeStart: markerTimestamp, rangeEnd: markerTimestamp + 1).count, 1)

        let wipeExpectation = XCTestExpectation(description: "wipe database")
        db.wipeDatabase { result in
            if case .failure(let error) = result {
                XCTFail("Wipe database failed: \(error)")
            }
            wipeExpectation.fulfill()
        }
        wait(for: [wipeExpectation], timeout: 5)

        let postWipeAccess = XCTestExpectation(description: "old service rejects access after wipe")
        db.fetchMarkersOverlappingRange(start: markerTimestamp, end: markerTimestamp + 1) { result in
            switch result {
            case .success:
                XCTFail("The wiped service unexpectedly reopened the archive.")
            case .failure(let error):
                guard let databaseError = error as? DatabaseError,
                      case .archiveAccessDisabledAfterWipe = databaseError
                else {
                    XCTFail("Unexpected post-wipe error: \(error)")
                    postWipeAccess.fulfill()
                    return
                }
            }
            postWipeAccess.fulfill()
        }
        wait(for: [postWipeAccess], timeout: 5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: databaseURL.path))

        // A new service models a deliberate process restart and may create a fresh archive.
        db.context.archiveLifecycleLock = nil
        let restarted = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        XCTAssertTrue(fetchMarkers(db: restarted, rangeStart: markerTimestamp, rangeEnd: markerTimestamp + 1).isEmpty)
        XCTAssertEqual(fetchTags(db: restarted).count, DatabaseService.defaultTags.count)
    }

    func testArchiveRecoveryNoticePersistsUntilMatchingExplicitAcknowledgement() throws {
        let suiteName = "chronicle-tests-archive-recovery-notice-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let firstID = "11111111-1111-4111-8111-111111111111"
        let secondID = "22222222-2222-4222-8222-222222222222"
        let firstObservedAt = Date(timeIntervalSince1970: 1_735_689_600)
        let secondObservedAt = Date(timeIntervalSince1970: 1_735_693_200)

        let state = AppState.makeTestInstance(defaults: defaults)
        XCTAssertFalse(state.presentArchiveRecoveryNotice(transactionIDs: ["not-a-uuid"]))
        XCTAssertNil(state.archiveRecoveryNotice)
        XCTAssertTrue(state.presentArchiveRecoveryNotice(
            transactionIDs: [firstID, "not-a-uuid", firstID],
            observedAt: firstObservedAt
        ))
        let firstNotice = try XCTUnwrap(state.archiveRecoveryNotice)
        XCTAssertEqual(firstNotice.transactionIDs, [firstID])
        XCTAssertEqual(state.archiveRecoveryObservedCount, 1)
        XCTAssertEqual(state.lastArchiveRecoveryObservedAt, firstObservedAt)
        XCTAssertTrue(state.shouldAnnounceArchiveRecoveryNotice(id: firstNotice.id))
        XCTAssertFalse(state.shouldAnnounceArchiveRecoveryNotice(id: firstNotice.id))
        XCTAssertFalse(state.presentArchiveRecoveryNotice(transactionIDs: [firstID]))

        let beforeAcknowledgementRelaunch = AppState.makeTestInstance(defaults: defaults)
        XCTAssertTrue(beforeAcknowledgementRelaunch.presentArchiveRecoveryNotice(
            transactionIDs: [firstID]
        ))
        XCTAssertEqual(
            beforeAcknowledgementRelaunch.archiveRecoveryNotice?.transactionIDs,
            [firstID]
        )
        XCTAssertEqual(beforeAcknowledgementRelaunch.archiveRecoveryObservedCount, 1)
        XCTAssertEqual(
            beforeAcknowledgementRelaunch.lastArchiveRecoveryObservedAt,
            firstObservedAt
        )

        XCTAssertTrue(state.presentArchiveRecoveryNotice(
            transactionIDs: [secondID, firstID],
            observedAt: secondObservedAt
        ))
        let combinedNotice = try XCTUnwrap(state.archiveRecoveryNotice)
        XCTAssertEqual(combinedNotice.transactionIDs, [firstID, secondID])
        XCTAssertEqual(state.archiveRecoveryObservedCount, 2)
        XCTAssertEqual(state.lastArchiveRecoveryObservedAt, secondObservedAt)
        state.dismissArchiveRecoveryNotice(id: firstNotice.id)
        XCTAssertEqual(state.archiveRecoveryNotice, combinedNotice)

        state.dismissArchiveRecoveryNotice(id: combinedNotice.id)
        XCTAssertNil(state.archiveRecoveryNotice)

        let acknowledgedRelaunch = AppState.makeTestInstance(defaults: defaults)
        XCTAssertFalse(acknowledgedRelaunch.presentArchiveRecoveryNotice(
            transactionIDs: [firstID, secondID]
        ))
        XCTAssertNil(acknowledgedRelaunch.archiveRecoveryNotice)
    }

    func testWindowTitleCaptureDefaults() {
        let suiteName = "chronicle-tests-window-title-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let state = AppState.makeTestInstance(defaults: defaults)
        XCTAssertFalse(state.windowTitleCaptureEnabled)
        XCTAssertEqual(state.windowTitlePrivacyMode, .hashed)
    }

    func testGlobalHotKeyShortcutRequiresSafeModifiersAndBuildsReadableLabels() throws {
        XCTAssertEqual(GlobalHotKeyShortcut.default.displayName, "⌥⌘M")
        XCTAssertTrue(GlobalHotKeyShortcut.default.isValid)
        XCTAssertTrue(GlobalHotKeyShortcut.default.appKitModifierFlags.contains(.option))
        XCTAssertTrue(GlobalHotKeyShortcut.default.appKitModifierFlags.contains(.command))

        XCTAssertNil(GlobalHotKeyShortcut(
            keyCode: UInt32(kVK_ANSI_K),
            modifiers: UInt32(cmdKey),
            keyLabel: "K"
        ))
        XCTAssertNil(GlobalHotKeyShortcut(
            keyCode: UInt32(kVK_Escape),
            modifiers: UInt32(optionKey | cmdKey),
            keyLabel: "Escape"
        ))

        let recorded = try XCTUnwrap(GlobalHotKeyShortcut.recordingCandidate(
            keyCode: UInt16(kVK_ANSI_K),
            modifierFlags: [.control, .option],
            charactersIgnoringModifiers: "k"
        ))
        XCTAssertEqual(recorded.displayName, "⌃⌥K")
    }

    func testQuickCaptureShortcutSettingsPersistWithoutRegisteringBeforeRuntimeStarts() throws {
        let suiteName = "chronicle-tests-quick-capture-shortcut-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var registrationAttempts: [GlobalHotKeyShortcut] = []
        let manager = HotKeyManager.makeTestInstance { shortcut in
            registrationAttempts.append(shortcut)
            return noErr
        }
        let settings = QuickCaptureShortcutSettings.makeTestInstance(
            defaults: defaults,
            hotKeyManager: manager
        )
        XCTAssertTrue(settings.isEnabled)
        XCTAssertEqual(settings.shortcut, .default)
        XCTAssertEqual(settings.runtimeStatus, .configured)

        let custom = try XCTUnwrap(GlobalHotKeyShortcut(
            keyCode: UInt32(kVK_ANSI_K),
            modifiers: UInt32(controlKey | optionKey),
            keyLabel: "K"
        ))
        XCTAssertNoThrow(try settings.setShortcut(custom).get())
        XCTAssertTrue(registrationAttempts.isEmpty)
        XCTAssertNoThrow(try settings.setEnabled(false).get())

        let reloaded = QuickCaptureShortcutSettings.makeTestInstance(
            defaults: defaults,
            hotKeyManager: manager
        )
        XCTAssertFalse(reloaded.isEnabled)
        XCTAssertEqual(reloaded.shortcut, custom)
        XCTAssertEqual(reloaded.runtimeStatus, .disabled)

        defaults.set(Data("not-json".utf8), forKey: "settings.quickCaptureShortcut")
        let recovered = QuickCaptureShortcutSettings.makeTestInstance(
            defaults: defaults,
            hotKeyManager: manager
        )
        XCTAssertEqual(recovered.shortcut, .default)
    }

    func testGlobalHotKeyConflictRestoresPreviousShortcutAndDoesNotPersistReplacement() throws {
        let suiteName = "chronicle-tests-quick-capture-shortcut-conflict-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let conflictStatus: OSStatus = -9_878
        let conflicting = try XCTUnwrap(GlobalHotKeyShortcut(
            keyCode: UInt32(kVK_ANSI_K),
            modifiers: UInt32(controlKey | optionKey),
            keyLabel: "K"
        ))
        var attempts: [GlobalHotKeyShortcut] = []
        let manager = HotKeyManager.makeTestInstance { shortcut in
            attempts.append(shortcut)
            return shortcut == conflicting ? conflictStatus : noErr
        }
        let settings = QuickCaptureShortcutSettings.makeTestInstance(
            defaults: defaults,
            hotKeyManager: manager
        )
        XCTAssertNoThrow(try settings.activate().get())

        XCTAssertThrowsError(try settings.setShortcut(conflicting).get()) { error in
            XCTAssertEqual(
                error as? GlobalHotKeyRegistrationError,
                .shortcutUnavailable(previousRestored: true)
            )
        }
        XCTAssertEqual(settings.shortcut, .default)
        XCTAssertEqual(settings.runtimeStatus, .registered)
        XCTAssertEqual(manager.registeredShortcut, .default)
        XCTAssertEqual(attempts, [.default, conflicting, .default])

        let reloaded = QuickCaptureShortcutSettings.makeTestInstance(
            defaults: defaults,
            hotKeyManager: HotKeyManager.makeTestInstance { _ in noErr }
        )
        XCTAssertEqual(reloaded.shortcut, .default)

        var fallbackAttempt = 0
        let fallbackFailureManager = HotKeyManager.makeTestInstance { _ in
            fallbackAttempt += 1
            return fallbackAttempt == 1 ? noErr : conflictStatus
        }
        XCTAssertNoThrow(try fallbackFailureManager.register(.default).get())
        XCTAssertThrowsError(try fallbackFailureManager.register(conflicting).get()) { error in
            XCTAssertEqual(
                error as? GlobalHotKeyRegistrationError,
                .shortcutUnavailable(previousRestored: false)
            )
        }
        XCTAssertNil(fallbackFailureManager.registeredShortcut)
    }

    func testTimelineFocusRangeIsTemporaryAndValidated() {
        let suiteName = "chronicle-tests-timeline-focus-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        let state = AppState.makeTestInstance(defaults: defaults)
        XCTAssertNil(state.timelineFocusRange)

        state.focusTimelineRange(title: " Writing ", startTime: 200, endTime: 100)
        XCTAssertNil(state.timelineFocusRange)

        state.focusTimelineRange(title: " Writing ", startTime: 100, endTime: 200)
        XCTAssertEqual(
            state.timelineFocusRange,
            TimelineFocusRange(title: "Writing", startTime: 100, endTime: 200)
        )

        state.focusTimelineRange(
            title: "Saved review",
            startTime: 300,
            endTime: 400,
            source: .savedReview
        )
        XCTAssertEqual(
            state.timelineFocusRange,
            TimelineFocusRange(
                title: "Saved review",
                startTime: 300,
                endTime: 400,
                source: .savedReview
            )
        )

        let reloaded = AppState.makeTestInstance(defaults: defaults)
        XCTAssertNil(reloaded.timelineFocusRange)

        state.clearTimelineFocusRange()
        XCTAssertNil(state.timelineFocusRange)
    }

    func testTelemetryDefaultsOffAndPersists() {
        let suiteName = "chronicle-tests-telemetry-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        let state = AppState.makeTestInstance(defaults: defaults)
        XCTAssertFalse(state.telemetryEnabled)

        state.telemetryEnabled = true
        let reloaded = AppState.makeTestInstance(defaults: defaults)
        XCTAssertTrue(reloaded.telemetryEnabled)
    }

    func testDailyReviewReminderDefaultsAndPersists() {
        let suiteName = "chronicle-tests-review-reminder-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        let state = AppState.makeTestInstance(defaults: defaults)
        XCTAssertFalse(state.dailyReviewReminderEnabled)
        XCTAssertEqual(state.dailyReviewReminderTimeMinutes, 18 * 60)

        state.dailyReviewReminderEnabled = true
        state.dailyReviewReminderTimeMinutes = 9 * 60 + 30

        let reloaded = AppState.makeTestInstance(defaults: defaults)
        XCTAssertTrue(reloaded.dailyReviewReminderEnabled)
        XCTAssertEqual(reloaded.dailyReviewReminderTimeMinutes, 9 * 60 + 30)

        state.dailyReviewReminderTimeMinutes = -15
        XCTAssertEqual(state.dailyReviewReminderTimeMinutes, 0)

        state.dailyReviewReminderTimeMinutes = 24 * 60 + 30
        XCTAssertEqual(state.dailyReviewReminderTimeMinutes, 23 * 60 + 59)

        let clampedReloaded = AppState.makeTestInstance(defaults: defaults)
        XCTAssertEqual(clampedReloaded.dailyReviewReminderTimeMinutes, 23 * 60 + 59)
    }

    func testDailyReviewReminderRequiresPendingReviewAfterScheduledTime() {
        XCTAssertEqual(
            DailyReviewReminderNotificationService.authorizationState(for: .authorized),
            .available
        )
        XCTAssertEqual(
            DailyReviewReminderNotificationService.authorizationState(for: .provisional),
            .available
        )
        XCTAssertEqual(
            DailyReviewReminderNotificationService.authorizationState(for: .denied),
            .denied
        )
        XCTAssertEqual(
            DailyReviewReminderNotificationService.authorizationState(for: .notDetermined),
            .notDetermined
        )

        XCTAssertFalse(DailyReviewReminderNotificationService.shouldShowReminder(
            enabled: false,
            nowMinutes: 18 * 60,
            scheduledMinutes: 18 * 60,
            hasPendingReview: true
        ))
        XCTAssertFalse(DailyReviewReminderNotificationService.shouldShowReminder(
            enabled: true,
            nowMinutes: 17 * 60 + 59,
            scheduledMinutes: 18 * 60,
            hasPendingReview: true
        ))
        XCTAssertFalse(DailyReviewReminderNotificationService.shouldShowReminder(
            enabled: true,
            nowMinutes: 18 * 60,
            scheduledMinutes: 18 * 60,
            hasPendingReview: false
        ))
        XCTAssertTrue(DailyReviewReminderNotificationService.shouldShowReminder(
            enabled: true,
            nowMinutes: 18 * 60,
            scheduledMinutes: 18 * 60,
            hasPendingReview: true
        ))
    }

    func testDailyReviewReminderDispatchAcceptsOnlyLatestInboxEvaluation() {
        var state = DailyReviewReminderDispatchState()
        let firstEvaluation = state.beginEvaluation()
        let latestEvaluation = state.beginEvaluation()

        XCTAssertFalse(state.isCurrentEvaluation(firstEvaluation))
        XCTAssertTrue(state.isCurrentEvaluation(latestEvaluation))
        XCTAssertNil(state.claimNotification(
            for: "2026-07-28",
            evaluationIdentifier: firstEvaluation,
            lastNotifiedDayKey: nil
        ))

        let currentClaim = state.claimNotification(
            for: "2026-07-28",
            evaluationIdentifier: latestEvaluation,
            lastNotifiedDayKey: nil
        )
        XCTAssertNotNil(currentClaim)
    }

    func testDailyReviewReminderDispatchCoalescesAndInvalidatesNotificationCallbacks() {
        var state = DailyReviewReminderDispatchState()
        let firstEvaluation = state.beginEvaluation()
        let firstClaim = state.claimNotification(
            for: "2026-07-28",
            evaluationIdentifier: firstEvaluation,
            lastNotifiedDayKey: nil
        )!

        XCTAssertTrue(state.canSubmitNotification(firstClaim))
        XCTAssertNil(state.claimNotification(
            for: "2026-07-28",
            evaluationIdentifier: firstEvaluation,
            lastNotifiedDayKey: nil
        ))

        _ = state.beginEvaluation()
        XCTAssertFalse(state.canSubmitNotification(firstClaim))

        let latestEvaluation = state.latestEvaluationIdentifier
        let latestClaim = state.claimNotification(
            for: "2026-07-28",
            evaluationIdentifier: latestEvaluation,
            lastNotifiedDayKey: nil
        )!
        XCTAssertTrue(state.canSubmitNotification(latestClaim))
        XCTAssertTrue(state.beginNotificationSubmission(latestClaim))
        XCTAssertFalse(state.beginNotificationSubmission(latestClaim))
        // A superseded authorization callback cannot release the replacement claim.
        state.finishNotification(firstClaim)
        XCTAssertTrue(state.canSubmitNotification(latestClaim))

        let afterSubmissionEvaluation = state.beginEvaluation()
        XCTAssertNil(state.claimNotification(
            for: "2026-07-28",
            evaluationIdentifier: afterSubmissionEvaluation,
            lastNotifiedDayKey: nil
        ))
        state.finishNotification(latestClaim)

        XCTAssertNil(state.claimNotification(
            for: "2026-07-28",
            evaluationIdentifier: afterSubmissionEvaluation,
            lastNotifiedDayKey: "2026-07-28"
        ))
    }

    func testDockFallbackAndTrackingPauseDefaultsAndPersists() {
        let suiteName = "chronicle-tests-dock-pause-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        let state = AppState.makeTestInstance(defaults: defaults)
        XCTAssertFalse(state.showDockIcon)
        XCTAssertFalse(state.trackingPaused)

        state.showDockIcon = true
        state.trackingPaused = true

        let reloaded = AppState.makeTestInstance(defaults: defaults)
        XCTAssertTrue(reloaded.showDockIcon)
        XCTAssertTrue(reloaded.trackingPaused)
    }

    func testDashboardOpensTimeBeforeOptionalReview() {
        XCTAssertEqual(DashboardView.Section.defaultSelection.rawValue, "time")
        XCTAssertEqual(DashboardView.Section.allCases.first?.rawValue, "time")
        XCTAssertEqual(DashboardView.Section.validated(rawValue: "reports"), .integrations)
        XCTAssertEqual(DashboardView.Section.validated(rawValue: "unknown").rawValue, "time")
        XCTAssertEqual(DashboardView.Section.validated(rawValue: "overview"), .pendingReview)

        XCTAssertEqual(
            OnboardingStepProgressState.resolve(isCurrent: true, hasBeenVisited: true),
            .current
        )
        XCTAssertEqual(
            OnboardingStepProgressState.resolve(isCurrent: true, hasBeenVisited: false),
            .current
        )
        XCTAssertEqual(
            OnboardingStepProgressState.resolve(isCurrent: false, hasBeenVisited: true),
            .viewed
        )
        XCTAssertEqual(
            OnboardingStepProgressState.resolve(isCurrent: false, hasBeenVisited: false),
            .upcoming
        )

        XCTAssertEqual(
            OnboardingReadinessPresentation.resolve(.running).primaryAction,
            .waiting
        )
        XCTAssertEqual(
            OnboardingReadinessPresentation.resolve(.preparing).primaryAction,
            .waiting
        )
        XCTAssertEqual(
            OnboardingReadinessPresentation.resolve(.archiveBlocked).primaryAction,
            .openRecovery
        )
        XCTAssertEqual(
            OnboardingReadinessPresentation.resolve(.blocked).primaryAction,
            .openHealthReport
        )
        XCTAssertEqual(
            OnboardingReadinessPresentation.resolve(.blocked).titleLocalizationKey,
            "onboarding.v2.ready.state.blocked.title"
        )
        XCTAssertEqual(
            OnboardingReadinessPresentation.resolve(.failed).primaryAction,
            .continueWithoutCheck
        )
        XCTAssertEqual(
            OnboardingReadinessPresentation.resolve(.failed).titleLocalizationKey,
            "onboarding.v2.ready.state.failed.title"
        )
        XCTAssertEqual(
            OnboardingReadinessPresentation.resolve(.notRun).primaryAction,
            .continueWithoutCheck
        )
        XCTAssertEqual(
            OnboardingReadinessPresentation.resolve(.attention).primaryAction,
            .continueWithWarning
        )
        XCTAssertEqual(
            OnboardingReadinessPresentation.resolve(.ready).primaryAction,
            .openPendingReview
        )

        XCTAssertTrue(LaunchAtLoginStatus.enabled.isEffectivelyEnabled)
        XCTAssertFalse(LaunchAtLoginStatus.disabled.isEffectivelyEnabled)
        XCTAssertFalse(LaunchAtLoginStatus.requiresApproval.isEffectivelyEnabled)
        XCTAssertTrue(LaunchAtLoginStatus.enabled.isRegisteredOrPending)
        XCTAssertTrue(LaunchAtLoginStatus.requiresApproval.isRegisteredOrPending)
        XCTAssertFalse(LaunchAtLoginStatus.disabled.isRegisteredOrPending)

        #if DEBUG
        let launchManager = LaunchAtLoginManager(uiTestStatus: .requiresApproval)
        XCTAssertEqual(launchManager.currentStatus(), .requiresApproval)
        launchManager.openSystemSettings()
        XCTAssertEqual(launchManager.currentStatus(), .requiresApproval)
        XCTAssertEqual(launchManager.uiTestActions, [.openSystemSettings])
        XCTAssertEqual(try? launchManager.setEnabled(false), .disabled)
        XCTAssertEqual(launchManager.currentStatus(), .disabled)
        XCTAssertEqual(try? launchManager.setEnabled(true), .enabled)
        XCTAssertEqual(launchManager.currentStatus(), .enabled)
        XCTAssertEqual(
            launchManager.uiTestActions,
            [.openSystemSettings, .unregister, .register]
        )
        #endif
    }

    func testOnboardingAllowedAppSelectionBlocksDuplicatePanelsAndStaleChoices() throws {
        var state = OnboardingAllowedAppSelectionState()
        let first = try XCTUnwrap(state.begin(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
        ))

        XCTAssertTrue(state.isPresentingPanel)
        XCTAssertNil(state.begin(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000002")!
        ))

        state.invalidatePendingResult()
        XCTAssertTrue(state.isPresentingPanel, "A newer choice must not allow a second panel.")
        XCTAssertEqual(state.finish(ticket: first), false)
        XCTAssertFalse(state.isPresentingPanel)

        let second = try XCTUnwrap(state.begin(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000003")!
        ))
        XCTAssertEqual(state.finish(ticket: second), true)

        let replacement = try XCTUnwrap(state.begin(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000004")!
        ))
        XCTAssertNil(state.finish(ticket: second), "A duplicate callback must not release a newer panel.")
        XCTAssertEqual(state.activeTicket, replacement)
        XCTAssertEqual(state.finish(ticket: replacement), true)
    }

    func testSystemFolderPickerBlocksOverlappingPanelsAndStaleCallbacks() throws {
        var state = SystemFolderPickerPresentationState()
        let first = try XCTUnwrap(state.begin(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000001")!
        ))

        XCTAssertTrue(state.isPresenting)
        XCTAssertNil(state.begin(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000002")!
        ))
        XCTAssertTrue(state.finish(ticket: first))
        XCTAssertFalse(state.isPresenting)

        let second = try XCTUnwrap(state.begin(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000003")!
        ))
        XCTAssertFalse(
            state.finish(ticket: first),
            "A duplicate callback from the old panel must not release the current panel."
        )
        XCTAssertEqual(state.activeTicket, second)
        XCTAssertTrue(state.finish(ticket: second))
        XCTAssertFalse(state.isPresenting)
    }

    @MainActor
    func testBackupVerificationUsesPastRelativeTimesAndHandlesClockSkew() {
        let language = AppLanguageManager.shared
        let saved = language.currentLanguage
        defer { language.currentLanguage = saved }
        let epoch: Int64 = 1_800_000_000
        let now = Date(timeIntervalSince1970: TimeInterval(epoch))
        for id in ["en", "zh-Hans"] {
            language.currentLanguage = id
            let locale = Locale(identifier: id == "en" ? "en_GB" : "zh_Hans_CN")
            func detail(_ status: PortableArchiveBackupFreshness) -> String {
                PrivacyPreferencesView.backupDetail(for: status, locale: locale, relativeTo: now)
            }
            for age: Int64 in [-300, 0, 59] {
                let text = detail(.current(verifiedAt: epoch - age))
                XCTAssertTrue(text.hasPrefix(id == "en" ? "Last verified just now." : "刚刚验证通过。"), text)
            }
            let recent = detail(.changed(verifiedAt: epoch - 3_600))
            XCTAssertTrue(recent.hasPrefix(id == "en" ? "Last verified 1 hour ago." : "1小时前验证通过。"), recent)
            let older = detail(.overdue(verifiedAt: epoch - 604_800))
            XCTAssertTrue(older.hasPrefix(id == "en" ? "Last verified 1 week ago." : "1周前验证通过。"), older)
        }
    }

    func testPrivacyArchiveOperationGateSerializesWipeAndPortableArchiveWork() {
        XCTAssertTrue(
            PrivacyArchiveOperationGate.canBeginWipe(
                isWiping: false,
                isPortableArchiveOperationRunning: false
            )
        )
        XCTAssertFalse(
            PrivacyArchiveOperationGate.canBeginWipe(
                isWiping: true,
                isPortableArchiveOperationRunning: false
            )
        )
        XCTAssertFalse(
            PrivacyArchiveOperationGate.canBeginWipe(
                isWiping: false,
                isPortableArchiveOperationRunning: true
            )
        )

        XCTAssertTrue(
            PrivacyArchiveOperationGate.canBeginPortableArchiveOperation(
                isWiping: false,
                archiveWipeRequested: false,
                isPortableArchiveOperationRunning: false
            )
        )
        XCTAssertFalse(
            PrivacyArchiveOperationGate.canBeginPortableArchiveOperation(
                isWiping: true,
                archiveWipeRequested: true,
                isPortableArchiveOperationRunning: false
            )
        )
        XCTAssertFalse(
            PrivacyArchiveOperationGate.canBeginPortableArchiveOperation(
                isWiping: false,
                archiveWipeRequested: true,
                isPortableArchiveOperationRunning: false
            ),
            "A failed wipe remains terminal for other archive operations while wipe retry stays available."
        )
        XCTAssertFalse(
            PrivacyArchiveOperationGate.canBeginPortableArchiveOperation(
                isWiping: false,
                archiveWipeRequested: false,
                isPortableArchiveOperationRunning: true
            )
        )
    }

    func testArchiveCriticalOperationCoordinatorDrainsAllLeasesAndBlocksNewWork() throws {
        let coordinator = ArchiveCriticalOperationCoordinator()
        let first = try XCTUnwrap(coordinator.begin(.portableArchiveCreate))
        let second = try XCTUnwrap(coordinator.begin(.portableArchiveRestore))
        let becameIdle = expectation(description: "all critical archive operations drained")
        becameIdle.assertForOverFulfill = true
        var callbackCount = 0

        XCTAssertTrue(coordinator.requestTerminationWhenIdle {
            callbackCount += 1
            becameIdle.fulfill()
        })
        XCTAssertNil(
            coordinator.begin(.archiveWipe),
            "A pending Quit request must close admission for new destructive work."
        )
        first.finish()
        XCTAssertEqual(callbackCount, 0)
        second.finish()
        second.finish()
        wait(for: [becameIdle], timeout: 1)
        XCTAssertEqual(callbackCount, 1)
        XCTAssertNil(coordinator.begin(.portableArchiveCreate))

        coordinator.cancelTerminationRequest()
        let resumed = try XCTUnwrap(coordinator.begin(.portableArchiveCreate))
        resumed.finish()
        XCTAssertFalse(coordinator.isRunning)
    }

    func testArchiveCriticalOperationCoordinatorHandlesImmediateAndTerminalQuitStates() throws {
        let cancellable = ArchiveCriticalOperationCoordinator()
        XCTAssertFalse(cancellable.requestTerminationWhenIdle {
            XCTFail("An already-idle coordinator must not retain an idle callback.")
        })
        XCTAssertNil(cancellable.begin(.archiveWipe))
        cancellable.cancelTerminationRequest()
        let resumed = try XCTUnwrap(cancellable.begin(.archiveWipe))
        resumed.finish()

        let terminal = ArchiveCriticalOperationCoordinator()
        let destructive = try XCTUnwrap(terminal.begin(.archiveWipe))
        destructive.finish(requiresUnconditionalTermination: true)
        XCTAssertTrue(terminal.requiresUnconditionalTermination)
        terminal.cancelTerminationRequest()
        XCTAssertTrue(
            terminal.requiresUnconditionalTermination,
            "Cancelling an ordinary Quit prompt must not reopen a completed destructive archive state."
        )
        XCTAssertNil(terminal.begin(.portableArchiveCreate))

        let pendingTerminal = ArchiveCriticalOperationCoordinator()
        let recovery = try XCTUnwrap(pendingTerminal.begin(.archiveWipe))
        let terminalIdle = expectation(description: "terminal recovery reaches idle")
        XCTAssertTrue(pendingTerminal.requestTerminationWhenIdle {
            XCTAssertTrue(
                pendingTerminal.requiresUnconditionalTermination,
                "The terminal flag must be visible before a pending Quit callback runs."
            )
            terminalIdle.fulfill()
        })
        recovery.finish(requiresUnconditionalTermination: true)
        wait(for: [terminalIdle], timeout: 1)
    }

    func testArchiveWipeAtomicallyTakesOverOutputLeasesDefersQuitAndAllowsOnlyRetry() throws {
        let coordinator = ArchiveCriticalOperationCoordinator()
        let reportOutput = try XCTUnwrap(coordinator.begin(.reportExport))
        let feedbackOutput = try XCTUnwrap(coordinator.begin(.feedbackBundleCreation))
        let wipeStarted = expectation(description: "wipe starts after every output drains")
        wipeStarted.assertForOverFulfill = true
        let quitReachedIdle = expectation(description: "pending Quit runs after wipe finishes")
        quitReachedIdle.assertForOverFulfill = true
        let retryStarted = expectation(description: "failed wipe may be retried")
        retryStarted.assertForOverFulfill = true
        let failedAttemptStarted = expectation(description: "first wipe attempt starts")
        failedAttemptStarted.assertForOverFulfill = true
        var wipeLease: ArchiveCriticalOperationCoordinator.Lease?
        var failedAttemptLease: ArchiveCriticalOperationCoordinator.Lease?
        var retryLease: ArchiveCriticalOperationCoordinator.Lease?
        var quitCallbackCount = 0

        XCTAssertTrue(coordinator.requestArchiveWipeWhenIdle { lease in
            XCTAssertTrue(
                coordinator.isRunning,
                "The wipe callback must receive an already-owned lease."
            )
            wipeLease = lease
            wipeStarted.fulfill()
        })
        XCTAssertFalse(coordinator.requestArchiveWipeWhenIdle { lease in
            lease.finish()
            XCTFail("A duplicate pending wipe must not replace the first callback.")
        })
        XCTAssertNil(
            coordinator.begin(.reviewMarkdownExport),
            "Authorizing a wipe must immediately close new plaintext-output admission."
        )
        XCTAssertTrue(coordinator.requestTerminationWhenIdle {
            quitCallbackCount += 1
            XCTAssertFalse(coordinator.isRunning)
            quitReachedIdle.fulfill()
        })

        reportOutput.finish()
        XCTAssertTrue(coordinator.isRunning)
        XCTAssertEqual(quitCallbackCount, 0)
        feedbackOutput.finish(requiresUnconditionalTermination: true)
        XCTAssertTrue(
            coordinator.isRunning,
            "The final output lease must hand off atomically to a wipe lease without an idle gap."
        )
        XCTAssertTrue(coordinator.requiresUnconditionalTermination)
        XCTAssertFalse(
            coordinator.permitsImmediateUnconditionalTermination,
            "An earlier terminal result must not let Quit bypass the promoted wipe lease."
        )
        XCTAssertEqual(quitCallbackCount, 0)

        wait(for: [wipeStarted], timeout: 1)
        XCTAssertFalse(coordinator.requestArchiveWipeWhenIdle { lease in
            lease.finish()
            XCTFail("A live wipe lease must reject concurrent wipe requests.")
        })
        XCTAssertEqual(quitCallbackCount, 0)
        wipeLease?.finish()
        wait(for: [quitReachedIdle], timeout: 1)
        XCTAssertEqual(quitCallbackCount, 1)
        XCTAssertTrue(coordinator.requiresUnconditionalTermination)
        XCTAssertTrue(coordinator.permitsImmediateUnconditionalTermination)
        XCTAssertNil(coordinator.begin(.diagnosticsExport))

        let retryCoordinator = ArchiveCriticalOperationCoordinator()
        XCTAssertTrue(retryCoordinator.requestArchiveWipeWhenIdle { lease in
            failedAttemptLease = lease
            failedAttemptStarted.fulfill()
        })
        wait(for: [failedAttemptStarted], timeout: 1)
        failedAttemptLease?.finish()
        XCTAssertFalse(retryCoordinator.isRunning)
        XCTAssertNil(retryCoordinator.begin(.telemetryExport))

        XCTAssertTrue(retryCoordinator.requestArchiveWipeWhenIdle { lease in
            retryLease = lease
            retryStarted.fulfill()
        })
        XCTAssertTrue(retryCoordinator.isRunning)
        wait(for: [retryStarted], timeout: 1)
        XCTAssertNil(retryCoordinator.begin(.diagnosticsExport))
        retryLease?.finish()
        XCTAssertFalse(retryCoordinator.isRunning)
    }

    func testPreferencesUsesDashboardAsTheOnlyExportEntry() {
        XCTAssertFalse(PreferencesView.Section.allCases.map(\.rawValue).contains("export"))
        XCTAssertTrue(DashboardView.Section.allCases.contains(.integrations))
    }

    func testReportsWorkspacesExposeOnlyTheirReachableSections() {
        XCTAssertEqual(
            ReportsWorkspaceMode.formatsAndTemplates.sections,
            [.exportReadiness, .csv, .dailyTemplate, .weeklyTemplate]
        )
        XCTAssertEqual(
            ReportsWorkspaceMode.reviewReminder.sections,
            [.reviewReminder]
        )
    }

    func testClipboardServiceRejectsEmptyContentAndPropagatesWriterOutcome() {
        var receivedValue: String?
        XCTAssertTrue(ClipboardService.copy("Chronicle summary") { value in
            receivedValue = value
            return true
        })
        XCTAssertEqual(receivedValue, "Chronicle summary")

        XCTAssertFalse(ClipboardService.copy("Chronicle summary") { _ in false })

        var emptyWriterWasCalled = false
        XCTAssertFalse(ClipboardService.copy("") { _ in
            emptyWriterWasCalled = true
            return true
        })
        XCTAssertFalse(emptyWriterWasCalled)
    }

    func testDashboardNavigationDestinationSelectsReviewSurface() {
        let suiteName = "chronicle-tests-dashboard-navigation-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        DashboardNavigationDestination.pendingReview.apply(to: defaults)
        XCTAssertEqual(defaults.string(forKey: "dashboard.selectedSection"), "overview")

        DashboardNavigationDestination.integrations.apply(to: defaults)
        XCTAssertEqual(defaults.string(forKey: "dashboard.selectedSection"), "reports")

        DashboardNavigationDestination.timeline.apply(to: defaults)
        XCTAssertEqual(defaults.string(forKey: "dashboard.selectedSection"), "timeline")

        defaults.removePersistentDomain(forName: suiteName)
    }

    func testPreferencesNavigationDestinationSelectsCategoryWorkbench() {
        let suiteName = "chronicle-tests-preferences-navigation-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        defaults.set("appMappings", forKey: "preferences.tags.selectedSubsection")
        defaults.set("rules", forKey: "preferences.tagsRules.selectedSection")

        XCTAssertTrue(
            PreferencesNavigationDestination.tagsRules.changesSelection(
                currentSectionRawValue: "tags",
                currentTagsSubsectionRawValue: "appMappings",
                currentTagsRulesSectionRawValue: "rules"
            )
        )
        XCTAssertFalse(
            PreferencesNavigationDestination.tagWizard.changesSelection(
                currentSectionRawValue: "tags",
                currentTagsSubsectionRawValue: "appMappings",
                currentTagsRulesSectionRawValue: "rules"
            ),
            "Reopening the active mapping workbench must not ask to discard its draft."
        )
        XCTAssertTrue(
            PreferencesNavigationDestination.tagsRules.changesSelection(
                currentSectionRawValue: "tags",
                currentTagsSubsectionRawValue: "tagsRules",
                currentTagsRulesSectionRawValue: "rules"
            ),
            "The category route changes the nested rules selection and must remain protected."
        )
        XCTAssertFalse(
            PreferencesNavigationDestination.tagsRules.changesSelection(
                currentSectionRawValue: "tags",
                currentTagsSubsectionRawValue: "tagsRules",
                currentTagsRulesSectionRawValue: "tags"
            )
        )

        PreferencesNavigationDestination.tagsRules.apply(to: defaults)

        XCTAssertEqual(defaults.string(forKey: "preferences.selectedSection"), "tags")
        XCTAssertEqual(defaults.string(forKey: "preferences.tags.selectedSubsection"), "tagsRules")
        XCTAssertEqual(defaults.string(forKey: "preferences.tagsRules.selectedSection"), "tags")

        PreferencesNavigationDestination.tagWizard.apply(to: defaults)

        XCTAssertEqual(defaults.string(forKey: "preferences.selectedSection"), "tags")
        XCTAssertEqual(defaults.string(forKey: "preferences.tags.selectedSubsection"), "appMappings")

        PreferencesNavigationDestination.idleDetection.apply(to: defaults)

        XCTAssertEqual(defaults.string(forKey: "preferences.selectedSection"), "general")
        XCTAssertEqual(
            defaults.string(forKey: PreferencesScrollTarget.defaultsKey),
            PreferencesScrollTarget.idleDetection
        )

        PreferencesNavigationDestination.general.apply(to: defaults)
        XCTAssertNil(defaults.string(forKey: PreferencesScrollTarget.defaultsKey))

        PreferencesNavigationDestination.portableArchiveRestore.apply(to: defaults)
        XCTAssertEqual(defaults.string(forKey: "preferences.selectedSection"), "privacy")
        XCTAssertEqual(
            defaults.string(forKey: PreferencesScrollTarget.defaultsKey),
            PreferencesScrollTarget.portableArchive
        )
        XCTAssertFalse(
            defaults.string(forKey: PreferencesPortableArchiveRestoreRequest.defaultsKey)?.isEmpty
                ?? true
        )
        let firstRestoreRequest = defaults.string(
            forKey: PreferencesPortableArchiveRestoreRequest.defaultsKey
        )
        PreferencesNavigationDestination.portableArchiveRestore.apply(to: defaults)
        XCTAssertNotEqual(
            defaults.string(forKey: PreferencesPortableArchiveRestoreRequest.defaultsKey),
            firstRestoreRequest
        )

        PreferencesNavigationDestination.privacy.apply(to: defaults)
        XCTAssertNil(defaults.string(forKey: PreferencesScrollTarget.defaultsKey))
        XCTAssertNil(
            defaults.string(forKey: PreferencesPortableArchiveRestoreRequest.defaultsKey)
        )

        defaults.removePersistentDomain(forName: suiteName)
    }

    func testPreferencesNavigationDestinationSelectsSupportHealthReport() {
        let suiteName = "chronicle-tests-support-health-navigation-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        PreferencesNavigationDestination.supportHealth.apply(to: defaults)

        XCTAssertEqual(defaults.string(forKey: "preferences.selectedSection"), "support")
        XCTAssertTrue(defaults.bool(forKey: "preferences.support.openHealthReport"))

        PreferencesNavigationDestination.support.apply(to: defaults)

        XCTAssertEqual(defaults.string(forKey: "preferences.selectedSection"), "support")
        XCTAssertFalse(defaults.bool(forKey: "preferences.support.openHealthReport"))

        defaults.removePersistentDomain(forName: suiteName)
    }

#if DEBUG
    func testDeveloperDiagnosticsDoNotAppearInDefaultNavigation() {
        XCTAssertFalse(DeveloperDiagnostics.showNavigationItems(environment: [:], arguments: []))
        XCTAssertTrue(DeveloperDiagnostics.showNavigationItems(environment: ["CHRONICLE_SHOW_DEBUG": "1"], arguments: []))
        XCTAssertTrue(DeveloperDiagnostics.showNavigationItems(environment: [:], arguments: ["Chronicle", "--chronicle-show-debug"]))
        XCTAssertFalse(DashboardView.Section.allCases.contains(.debug))
        XCTAssertFalse(PreferencesView.Section.allCases.contains(.debug))
    }
#endif

    func testDiagnosticsRedactionReplacesHomeDirectoryInPaths() {
        let home = "/Users/example"

        XCTAssertEqual(
            DiagnosticsRedaction.redactHomePath(
                "/Users/example/Library/Application Support/Chronicle/activity.sqlite",
                homeDirectory: home
            ),
            "~/Library/Application Support/Chronicle/activity.sqlite"
        )
        XCTAssertEqual(DiagnosticsRedaction.redactHomePath("/Users/example", homeDirectory: home), "~")
        XCTAssertEqual(
            DiagnosticsRedaction.redactHomePath("/Users/example-old/activity.sqlite", homeDirectory: home),
            "/Users/example-old/activity.sqlite"
        )
    }

    func testDiagnosticsRedactionHandlesOptionalMessages() {
        let message = "Cannot open /Users/example/Library/Application Support/Chronicle/activity.sqlite"

        XCTAssertEqual(
            DiagnosticsRedaction.redactHomePath(in: message, homeDirectory: "/Users/example"),
            "Cannot open ~/Library/Application Support/Chronicle/activity.sqlite"
        )
        XCTAssertNil(DiagnosticsRedaction.redactHomePath(in: nil, homeDirectory: "/Users/example"))
    }

    func testRecommendedTrackingSettingsCanBeRestoredAndPersisted() {
        let suiteName = "chronicle-tests-tracking-defaults-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        let state = AppState.makeTestInstance(defaults: defaults)
        XCTAssertTrue(state.usesRecommendedTrackingSettings)
        XCTAssertEqual(state.idleSuppressedBundleIDs, [], "An open browser must not exempt the Mac from idle detection.")
        state.idleSuppressedBundleIDs = ["com.example.meet"]
        XCTAssertEqual(AppState.makeTestInstance(defaults: defaults).idleSuppressedBundleIDs, ["com.example.meet"])

        state.trackingAggregationEnabled = false
        state.minSessionDurationSeconds = 12
        state.mergeGapSeconds = 8
        state.switchDebounceSeconds = 3
        state.rapidSwitchWindowSeconds = 9
        state.rapidSwitchMinHops = 5
        state.compactionEnabled = false
        state.compactionLookbackDays = 21
        state.idleDetectionEnabled = false
        state.suppressIdleWhileMediaPlaying = false
        state.idleThresholdSeconds = 900
        state.idleCheckIntervalSeconds = 8
        state.idleHysteresisCount = 5
        state.idleResumeGraceSeconds = 9
        state.countOverlaysInTotals = true
        XCTAssertFalse(state.usesRecommendedTrackingSettings)

        state.restoreRecommendedTrackingSettings()

        XCTAssertTrue(state.usesRecommendedTrackingSettings)
        XCTAssertEqual(state.minSessionDurationSeconds, AppState.defaultMinSessionDurationSeconds)
        XCTAssertEqual(state.mergeGapSeconds, AppState.defaultMergeGapSeconds)
        XCTAssertEqual(state.idleThresholdSeconds, AppState.defaultIdleThresholdSeconds)
        XCTAssertEqual(state.compactionLookbackDays, AppState.defaultCompactionLookbackDays)
        XCTAssertFalse(state.countOverlaysInTotals)

        let reloaded = AppState.makeTestInstance(defaults: defaults)
        XCTAssertTrue(reloaded.usesRecommendedTrackingSettings)
    }

    func testCaptureTuningProfilesApplyAndPersist() {
        let suiteName = "chronicle-tests-capture-profiles-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: "settings.windowTitleCaptureEnabled")

        let state = AppState.makeTestInstance(defaults: defaults)
        XCTAssertEqual(state.currentCaptureTuningProfile, .balanced)

        state.applyCaptureTuningProfile(.batterySaver)
        XCTAssertTrue(state.matchesCaptureTuningProfile(.batterySaver))
        XCTAssertTrue(state.windowTitleCaptureEnabled, "Capture profiles must not silently change Privacy choices")
        XCTAssertEqual(state.currentCaptureTuningProfile, .batterySaver)
        XCTAssertEqual(state.minSessionDurationSeconds, 15)
        XCTAssertEqual(state.idleCheckIntervalSeconds, 8)
        XCTAssertEqual(state.compactionLookbackDays, 14)
        XCTAssertFalse(state.countOverlaysInTotals)

        state.applyCaptureTuningProfile(.detailedReview)
        XCTAssertTrue(state.matchesCaptureTuningProfile(.detailedReview))
        XCTAssertEqual(state.currentCaptureTuningProfile, .detailedReview)
        XCTAssertEqual(state.minSessionDurationSeconds, 2)
        XCTAssertEqual(state.switchDebounceSeconds, 0)
        XCTAssertEqual(state.rapidSwitchMinHops, 2)
        XCTAssertEqual(state.idleThresholdSeconds, 180)
        XCTAssertTrue(state.countOverlaysInTotals)

        let reloaded = AppState.makeTestInstance(defaults: defaults)
        XCTAssertEqual(reloaded.currentCaptureTuningProfile, .detailedReview)

        reloaded.applyCaptureTuningProfile(.balanced)
        XCTAssertTrue(reloaded.usesRecommendedTrackingSettings)
        XCTAssertEqual(reloaded.currentCaptureTuningProfile, .balanced)
    }

    func testNormalizationAdjustmentReceiptPersistsAndRollsOverByDay() throws {
        let suiteName = "chronicle-tests-normalization-receipt-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let now = Date()
        let state = AppState.makeTestInstance(defaults: defaults)
        state.recordNormalizationAdjustment(merged: 2, dropped: 1, at: now)
        state.recordNormalizationAdjustment(merged: 3, dropped: 0, at: now)
        XCTAssertEqual(state.normalizationAdjustmentCounts(at: now).merged, 5)
        XCTAssertEqual(state.normalizationAdjustmentCounts(at: now).dropped, 1)
        state.recordIdleSuppressionReasons([.mediaPlaying, .frontmostAllowed], at: now)
        state.recordIdleSuppressionReasons([.mediaPlaying], at: now)
        XCTAssertEqual(
            state.idleSuppressionReasonsSeen(at: now),
            [.mediaPlaying, .frontmostAllowed]
        )

        let reloaded = AppState.makeTestInstance(defaults: defaults)
        XCTAssertEqual(reloaded.normalizationAdjustmentCounts(at: now).merged, 5)
        XCTAssertEqual(reloaded.normalizationAdjustmentCounts(at: now).dropped, 1)
        XCTAssertEqual(
            reloaded.idleSuppressionReasonsSeen(at: now),
            [.mediaPlaying, .frontmostAllowed]
        )

        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: now))
        reloaded.recordNormalizationAdjustment(merged: 0, dropped: 2, at: tomorrow)
        XCTAssertEqual(reloaded.normalizationAdjustmentCounts(at: tomorrow).merged, 0)
        XCTAssertEqual(reloaded.normalizationAdjustmentCounts(at: tomorrow).dropped, 2)
        XCTAssertTrue(reloaded.idleSuppressionReasonsSeen(at: tomorrow).isEmpty)
        reloaded.recordIdleSuppressionReasons([.resumeGrace], at: tomorrow)
        XCTAssertEqual(reloaded.idleSuppressionReasonsSeen(at: tomorrow), [.resumeGrace])
    }

    func testNewLocalizationKeysExistInSupportedBundles() {
        let keys = [
            "menu.open_dashboard",
            "menu.welcome",
            "actions.delete",
            "stats.untagged",
            "dashboard.window_title_format",
            "pending_review.complete.view_timeline",
            "pending_review.complete.focus_title",
            "pending_review.manual.saving",
            "pending_review.manual.range_invalid",
            "pending_review.manual.review_changed",
            "pending_review.manual.reviewed_range",
            "timeline.work_blocks.accessibility.summary",
            "timeline.work_blocks.accessibility.category",
            "timeline.work_blocks.accessibility.no_category",
            "menu.quick_marker",
            "menu.closeout_today",
            "menu.about",
            "menu.status.recording",
            "menu.status.paused",
            "menu.status.setup_required",
            "menu.export_now",
            "menu.next_step.resume_capture",
            "menu.next_step.choose_folder",
            "menu.next_step.retry_daily_log",
            "menu.next_step.review_saved_log",
            "menu.next_step.add_context",
            "menu.next_step.saving_daily_log",
            "popover.idle_suppression.title",
            "popover.idle_suppression.detail",
            "popover.idle_suppression.title.today",
            "popover.idle_suppression.detail.today",
            "popover.idle_suppression.reason.media",
            "popover.idle_suppression.reason.allowed_app",
            "popover.idle_suppression.reason.resume_grace",
            "popover.idle_suppression.reason.media_today",
            "popover.idle_suppression.reason.allowed_app_today",
            "popover.idle_suppression.reason.resume_grace_today",
            "popover.idle_suppression.status.now",
            "popover.idle_suppression.status.today",
            "popover.idle_suppression.caveat",
            "popover.idle_suppression.caveat.today",
            "popover.idle_suppression.review",
            "about.credits",
            "status.action_completed",
            "status.in_progress",
            "status.clipboard_copy_failed",
            "status.needs_attention",
            "actions.reset_filters",
            "integrations.history.opened",
            "integrations.history.open_failed",
            "date_navigation.previous",
            "date_navigation.next",
            "date_navigation.previous_range",
            "date_navigation.next_range",
            "date_navigation.pick_date",
            "date_navigation.range",
            "date_navigation.range_help",
            "date_navigation.today",
            "date_navigation.today_help",
            "date_navigation.status.today",
            "date_navigation.status.past",
            "date_navigation.status.future",
            "date_navigation.status.this_week",
            "date_navigation.status.past_week",
            "date_navigation.status.future_week",
            "timeline.work_blocks.reset_filters_help",
            "timeline.work_blocks.focus.title",
            "timeline.work_blocks.focus.detail",
            "timeline.work_blocks.focus.clear",
            "timeline.work_blocks.focus.clear_help",
            "timeline.work_blocks.focus.row_value",
            "timeline.work_blocks.focus.saved_review.title",
            "timeline.work_blocks.focus.saved_review.detail",
            "timeline.work_blocks.focus.saved_review.clear_help",
            "timeline.work_blocks.focus.saved_review.row_value",
            "date_navigation.status.this_month",
            "date_navigation.status.past_month",
            "date_navigation.status.future_month",
            "date_navigation.status.this_year",
            "date_navigation.status.past_year",
            "date_navigation.status.future_year",
            "range.year",
            "range.selected_year",
            "insights.work_blocks.monthly.title",
            "insights.work_blocks.monthly.axis_month",
            "insights.work_blocks.focus.title",
            "insights.work_blocks.focus.detail",
            "insights.work_blocks.focus.empty",
            "insights.work_blocks.hotspots.title",
            "insights.work_blocks.hotspots.detail",
            "insights.work_blocks.hotspots.empty",
            "insights.work_blocks.hotspots.value",
            "insights.work_blocks.hotspots.focus_title",
            "insights.work_blocks.open_timeline",
            "insights.work_blocks.open_timeline.accessibility",
            "insights.work_blocks.weekly_structure.title",
            "insights.work_blocks.weekly_structure.detail",
            "insights.work_blocks.weekly_structure.empty",
            "insights.work_blocks.weekly_structure.axis_category",
            "insights.work_blocks.weekly_structure.other",
            "privacy.portable_archive.heading",
            "privacy.portable_archive.create",
            "privacy.portable_archive.restore",
            "privacy.portable_archive.passphrase",
            "privacy.portable_archive.restore_acknowledgement",
            "privacy.portable_archive.restored",
            "archive.recovery_notice.title",
            "archive.recovery_notice.detail",
            "archive.recovery_notice.retained",
            "archive.recovery_notice.open_health",
            "archive.recovery_notice.review_history",
            "archive.recovery_notice.dismiss",
            "user_error.portable_archive.passphrase_short",
            "user_error.portable_archive.passphrase_long",
            "user_error.portable_archive.passphrase_invalid",
            "user_error.portable_archive.destination_exists",
            "user_error.portable_archive.source_invalid",
            "user_error.portable_archive.restart",
            "preferences.shortcut.title",
            "preferences.shortcut.enabled",
            "preferences.shortcut.recorder.title",
            "preferences.shortcut.recording_help",
            "preferences.shortcut.status.saved",
            "user_error.hotkey.invalid",
            "user_error.hotkey.handler_unavailable",
            "user_error.hotkey.unavailable_previous_restored",
            "user_error.hotkey.unavailable",
            "self_check.details.issue.shortcut_title",
            "self_check.details.issue.shortcut_detail",
            "onboarding.privacy.title",
            "onboarding.finish.setup_title",
            "onboarding.v2.privacy.titles.storage.title",
            "onboarding.v2.privacy.titles.storage.detail",
            "onboarding.v2.privacy.titles.invalid_app",
            "pending_review.batch.title",
            "pending_review.batch.detail",
            "pending_review.batch.target",
            "pending_review.batch.auto",
            "pending_review.batch.no_tag",
            "pending_review.batch.apply",
            "pending_review.batch.applying",
            "pending_review.batch.saved",
            "onboarding.v2.ready.health.title",
            "onboarding.v2.ready.health.status.preparing",
            "onboarding.v2.ready.health.status.archive_blocked",
            "onboarding.v2.ready.health.status.not_run",
            "onboarding.v2.ready.health.status.running",
            "onboarding.v2.ready.health.status.failed",
            "onboarding.v2.ready.health.status.blocked",
            "onboarding.v2.ready.health.status.attention",
            "onboarding.v2.ready.health.status.ready",
            "onboarding.v2.ready.health.detail.preparing",
            "onboarding.v2.ready.health.detail.archive_blocked",
            "onboarding.v2.ready.health.detail.not_run",
            "onboarding.v2.ready.health.detail.running",
            "onboarding.v2.ready.health.detail.failed",
            "onboarding.v2.ready.health.detail.blocked",
            "onboarding.v2.ready.health.detail.attention",
            "onboarding.v2.ready.health.detail.ready",
            "onboarding.v2.ready.health.action.run",
            "onboarding.v2.ready.health.action.run_again",
            "onboarding.v2.ready.health.action.retry_archive",
            "onboarding.v2.ready.health.action.details",
            "onboarding.v2.accessibility.viewed",
            "onboarding.v2.ready.state.checking.title",
            "onboarding.v2.ready.state.checking.summary",
            "onboarding.v2.ready.state.unverified.title",
            "onboarding.v2.ready.state.unverified.summary",
            "onboarding.v2.ready.state.recovery.title",
            "onboarding.v2.ready.state.recovery.summary",
            "onboarding.v2.ready.state.blocked.title",
            "onboarding.v2.ready.state.blocked.summary",
            "onboarding.v2.ready.state.failed.title",
            "onboarding.v2.ready.state.failed.summary",
            "onboarding.v2.ready.state.warning.title",
            "onboarding.v2.ready.state.warning.summary",
            "onboarding.v2.focus.ready.check.title",
            "onboarding.v2.focus.ready.check.detail",
            "onboarding.v2.focus.ready.recovery.title",
            "onboarding.v2.focus.ready.recovery.detail",
            "onboarding.v2.focus.ready.warning.title",
            "onboarding.v2.focus.ready.warning.detail",
            "onboarding.v2.finish.waiting",
            "onboarding.v2.finish.open_recovery",
            "onboarding.v2.finish.open_health_report",
            "archive.unavailable.restore_portable_archive",
            "onboarding.v2.finish.continue_unverified",
            "onboarding.v2.finish.continue_warning",
            "preferences.readiness.headline.login_items",
            "preferences.readiness.detail.login_items",
            "preferences.readiness.status.login_items",
            "preferences.readiness.action.login_items",
            "preferences.status.login_items",
            "login_items.open_settings",
            "login_items.cancel_pending",
            "reports.review_reminder.system_notification.permission_needed",
            "reports.review_reminder.system_notification.authorization_failed",
            "reports.review_reminder.system_notification.delivery_failed",
            "onboarding.path.subtitle",
            "onboarding.path.focus.first_day_title",
            "onboarding.path.focus.first_day_detail",
            "onboarding.path.focus.folder_title",
            "onboarding.path.focus.folder_detail",
            "onboarding.path.focus.folder_ready_title",
            "onboarding.path.focus.folder_ready_detail",
            "onboarding.path.focus.privacy_ready_title",
            "onboarding.path.focus.privacy_ready_detail",
            "onboarding.path.focus.permission_title",
            "onboarding.path.focus.permission_detail",
            "onboarding.path.focus.finish_ready_title",
            "onboarding.path.focus.finish_ready_detail",
            "onboarding.path.focus.finish_folder_title",
            "onboarding.path.focus.finish_folder_detail",
            "onboarding.path.step.value",
            "onboarding.path.step.exports",
            "onboarding.path.step.privacy",
            "onboarding.path.step.finish",
            "onboarding.status.ready",
            "onboarding.trust.self_check",
            "onboarding.skip_setup",
            "onboarding.next.log_folder",
            "onboarding.next.choose_folder",
            "onboarding.next.privacy",
            "onboarding.next.finish",
            "onboarding.next.skip_folder",
            "onboarding.next.continue_for_now",
            "onboarding.first_day.title",
            "onboarding.first_day.capture",
            "onboarding.first_day.capture_detail",
            "onboarding.first_day.context",
            "onboarding.first_day.context_detail",
            "onboarding.first_day.closeout",
            "onboarding.first_day.closeout_detail",
            "onboarding.first_day.footer",
            "onboarding.hero.title",
            "onboarding.hero.detail",
            "onboarding.hero.moment.capture_title",
            "onboarding.hero.moment.note_title",
            "onboarding.hero.moment.focus_title",
            "onboarding.hero.moment.closeout_title",
            "onboarding.day_flow.title",
            "onboarding.day_flow.start_title",
            "onboarding.day_flow.mark_title",
            "onboarding.day_flow.review_title",
            "onboarding.value.ready_title",
            "onboarding.value.timeline_detail",
            "onboarding.exports.outcome.title",
            "onboarding.exports.outcome.detail",
            "onboarding.exports.outcome.review_title",
            "onboarding.exports.outcome.review_detail",
            "onboarding.exports.outcome.markdown_title",
            "onboarding.exports.outcome.markdown_detail",
            "onboarding.exports.outcome.local_title",
            "onboarding.exports.outcome.local_detail",
            "onboarding.exports.auto_title",
            "onboarding.exports.auto_status.needs_folder",
            "onboarding.exports.auto_status.on",
            "onboarding.exports.auto_status.manual",
            "onboarding.exports.auto_detail.needs_folder",
            "onboarding.exports.auto_detail.on",
            "onboarding.exports.auto_detail.manual",
            "onboarding.exports.scope.title",
            "onboarding.exports.scope.detail",
            "onboarding.privacy.outcome.title",
            "onboarding.privacy.outcome.detail",
            "onboarding.privacy.outcome.baseline_title",
            "onboarding.privacy.outcome.baseline_detail",
            "onboarding.privacy.outcome.recall_title",
            "onboarding.privacy.outcome.recall_detail",
            "onboarding.privacy.outcome.permission_title",
            "onboarding.privacy.outcome.permission_detail",
            "onboarding.privacy.outcome.reversible_title",
            "onboarding.privacy.outcome.reversible_detail",
            "onboarding.permissions.recheck",
            "onboarding.finish.next_title",
            "onboarding.finish.open_dashboard",
            "onboarding.summary.exports",
            "popover.next_actions.resume_title",
            "popover.next_actions.resume_detail",
            "popover.next_actions.setup_exports_title",
            "popover.next_actions.setup_exports_detail",
            "popover.next_actions.retry_title",
            "popover.next_actions.retry_detail",
            "popover.next_actions.daily_review_title",
            "popover.next_actions.daily_review_detail",
            "popover.next_actions.tags_title",
            "popover.next_actions.tags_detail",
            "popover.next_actions.first_marker_title",
            "popover.next_actions.first_marker_detail",
            "popover.next_actions.ready_title",
            "popover.next_actions.ready_detail",
            "popover.next_actions.saving_title",
            "popover.next_actions.saving_detail",
            "popover.next_actions.status.paused",
            "popover.next_actions.status.setup",
            "popover.next_actions.status.retry",
            "popover.next_actions.status.review",
            "popover.next_actions.status.labels",
            "popover.next_actions.status.capture",
            "popover.next_actions.status.ready",
            "popover.next_actions.status.saving",
            "popover.positioning.title",
            "popover.positioning.timeline",
            "popover.positioning.context",
            "popover.positioning.markdown",
            "popover.command_center.title",
            "popover.command_center.captured",
            "popover.command_center.context",
            "popover.command_center.context_value",
            "popover.command_center.log_failed",
            "popover.command_center.log_saving",
            "popover.command_center.current_app",
            "popover.export_status.setup_hint",
            "popover.export_status.saving",
            "popover.export_status.ready",
            "popover.export_status.saved_today",
            "popover.export_status.failed_today",
            "popover.export_status.time_unknown",
            "popover.export_status.failure_unknown",
            "popover.action.review_timeline",
            "popover.action.export_daily",
            "popover.action.retry_daily_log",
            "popover.self_check.title",
            "self_check.details.summary_title",
            "self_check.details.evidence_title",
            "self_check.details.evidence.runtime",
            "self_check.details.evidence.runtime_ready",
            "self_check.details.evidence.runtime_active",
            "self_check.details.evidence.tracking_pending_setup",
            "self_check.details.evidence.tracking_paused",
            "self_check.details.evidence.starts_after_setup",
            "self_check.details.evidence.paused",
            "self_check.details.evidence.capture",
            "self_check.details.evidence.capture_not_observed",
            "self_check.details.evidence.capture_ready",
            "self_check.details.evidence.capture_delayed",
            "self_check.details.evidence.capture_failed",
            "self_check.details.evidence.capture_waiting",
            "self_check.details.evidence.capture_saved_value",
            "self_check.details.evidence.capture_delayed_value",
            "self_check.details.evidence.capture_failed_value",
            "self_check.details.evidence.capture_receipt",
            "self_check.details.evidence.capture_receipt_ready",
            "self_check.details.evidence.capture_receipt_empty",
            "self_check.details.evidence.capture_receipt_value",
            "self_check.details.evidence.normalization",
            "self_check.details.evidence.normalization_adjusted",
            "self_check.details.evidence.normalization_unchanged",
            "self_check.details.evidence.normalization_value",
            "self_check.details.status.ready",
            "self_check.details.issue.not_run_detail",
            "self_check.details.issue_triage.title",
            "self_check.details.issue_triage.detail",
            "self_check.details.issue_triage.ready_detail",
            "self_check.details.issue_triage.counts",
            "self_check.details.issue.technical_details",
            "self_check.details.issue.severity.error",
            "self_check.details.issue.severity.warning",
            "self_check.details.issue.action.run_check",
            "self_check.details.issue.action.resume_tracking",
            "self_check.details.issue.action.open_preferences",
            "self_check.details.issue.action.open_export_settings",
            "self_check.details.issue.action.grant_permission",
            "self_check.details.issue.action.open_data",
            "self_check.details.issue.action.create_bundle",
            "self_check.details.issue.failed_title",
            "self_check.details.issue.failed_detail",
            "self_check.details.issue.storage_title",
            "self_check.details.issue.storage_detail",
            "self_check.details.issue.tracker_title",
            "self_check.details.issue.tracker_detail",
            "self_check.details.issue.capture_paused_title",
            "self_check.details.issue.capture_paused_detail",
            "self_check.details.issue.capture_failure_title",
            "self_check.details.issue.capture_failure_detail",
            "self_check.details.issue.capture_delay_title",
            "self_check.details.issue.capture_delay_detail",
            "self_check.details.issue.permission_title",
            "self_check.details.issue.permission_detail",
            "self_check.details.issue.daily_export_title",
            "self_check.details.issue.daily_export_detail",
            "self_check.details.issue.weekly_export_title",
            "self_check.details.issue.weekly_export_detail",
            "self_check.details.issue.markers_title",
            "self_check.details.issue.markers_detail",
            "self_check.details.issue.timeline_title",
            "self_check.details.issue.timeline_detail",
            "self_check.details.issue.database_title",
            "self_check.details.issue.database_detail",
            "self_check.details.issue.performance_title",
            "self_check.details.issue.performance_detail",
            "self_check.details.issue.unknown_title",
            "self_check.details.issue.unknown_detail",
            "self_check.details.next.action.run",
            "self_check.details.next.action.checking",
            "self_check.details.next.action.retry",
            "self_check.details.next.action.fix",
            "self_check.details.next.action.review",
            "self_check.details.support_brief.title",
            "self_check.details.support_brief.heading",
            "self_check.details.support_brief.detail",
            "self_check.details.support_brief.copy",
            "self_check.details.support_brief.status",
            "self_check.details.support_brief.checked",
            "self_check.details.support_brief.share",
            "self_check.details.support_brief.not_checked",
            "self_check.details.support_brief.checking",
            "self_check.details.support_brief.last_failed",
            "self_check.details.support_brief.share_run_first",
            "self_check.details.support_brief.share_checking",
            "self_check.details.support_brief.share_ready",
            "self_check.details.support_brief.share_no_issue",
            "self_check.details.clipboard.title",
            "self_check.details.clipboard.status",
            "self_check.details.clipboard.action",
            "self_check.details.clipboard.checked_at",
            "self_check.details.clipboard.issues",
            "self_check.details.clipboard.none",
            "self_check.details.clipboard.evidence",
            "self_check.details.clipboard.metrics",
            "self_check.details.clipboard.technical_message",
            "self_check.details.clipboard.technical_details",
            "self_check.details.clipboard.error",
            "self_check.details.clipboard.not_checked",
            "self_check.details.clipboard.running",
            "popover.daily_snapshot.active",
            "popover.daily_snapshot.active_share",
            "popover.daily_snapshot.comparison.title",
            "popover.daily_snapshot.comparison.first_day_status",
            "popover.daily_snapshot.comparison.first_day_detail",
            "popover.daily_snapshot.comparison.steady_status",
            "popover.daily_snapshot.comparison.steady_detail",
            "popover.daily_snapshot.comparison.up_status",
            "popover.daily_snapshot.comparison.up_detail",
            "popover.daily_snapshot.comparison.down_status",
            "popover.daily_snapshot.comparison.down_detail",
            "popover.daily_snapshot.empty_title",
            "popover.daily_snapshot.empty_detail",
            "popover.daily_snapshot.empty_status",
            "popover.daily_snapshot.empty_add_marker",
            "popover.daily_snapshot.empty_open_today",
            "popover.daily_snapshot.empty_resume_capture",
            "popover.daily_snapshot.empty_check_capture",
            "popover.daily_snapshot.cues_title",
            "popover.daily_snapshot.cues_empty_detail",
            "popover.daily_snapshot.cues_ready_detail",
            "popover.daily_snapshot.cues_empty_status",
            "popover.daily_snapshot.cues_ready_status",
            "popover.daily_snapshot.cues_add",
            "popover.daily_snapshot.cues_review",
            "popover.daily_snapshot.top_labels.title",
            "popover.daily_snapshot.top_labels.detail",
            "popover.daily_snapshot.top_labels.empty",
            "popover.daily_snapshot.top_labels.value",
            "popover.daily_snapshot.top_labels.status.ready",
            "popover.daily_snapshot.top_labels.status.review",
            "popover.daily_snapshot.top_labels.review",
            "popover.daily_snapshot.top_labels.open_timeline",
            "popover.daily_snapshot.top_labels.open_accessibility",
            "popover.daily_snapshot.top_labels.classify_accessibility",
            "popover.daily_snapshot.work_block.title",
            "popover.daily_snapshot.work_block.empty_detail",
            "popover.daily_snapshot.work_block.ready_detail",
            "popover.daily_snapshot.work_block.empty_status",
            "popover.daily_snapshot.work_block.status",
            "popover.daily_snapshot.work_block.open",
            "popover.daily_snapshot.work_block.open_timeline",
            "popover.daily_snapshot.work_block.time_range",
            "popover.daily_snapshot.guidance.setup_title",
            "popover.daily_snapshot.guidance.setup_detail",
            "popover.daily_snapshot.guidance.failed_title",
            "popover.daily_snapshot.guidance.failed_detail",
            "popover.daily_snapshot.guidance.exporting_title",
            "popover.daily_snapshot.guidance.exporting_detail",
            "popover.daily_snapshot.guidance.status.setup",
            "popover.daily_snapshot.guidance.status.failed",
            "popover.daily_snapshot.guidance.status.exporting",
            "popover.tracking.title",
            "popover.tracking.paused_detail",
            "popover.tracking.setup_required",
            "popover.tracking.current_app",
            "popover.tracking.current_unknown",
            "popover.tracking.current_waiting",
            "popover.tracking.current_changed_at",
            "popover.tracking.current_paused",
            "popover.tracking.mark_now",
            "popover.tracking.open_timeline",
            "quick_marker.status.interval_started",
            "quick_marker.status.save_failed",
            "quick_marker.status.no_change_title",
            "quick_marker.status.saved_title",
            "quick_marker.status.error_title",
            "quick_marker.status.open_health",
            "quick_marker.status.open_notes",
            "quick_marker.status.review_daily_log",
            "quick_marker.status.open_daily_log",
            "quick_marker.status.set_log_folder",
            "quick_marker.status.retry_daily_log",
            "quick_marker.subtitle",
            "quick_marker.side.context_title",
            "quick_marker.side.route_title",
            "quick_marker.context.local_title",
            "quick_marker.context.local_detail",
            "quick_marker.context.time_title",
            "quick_marker.context.time_detail",
            "quick_marker.context.app_title",
            "quick_marker.context.app_unknown",
            "quick_marker.context.log_title",
            "quick_marker.context.log_saved",
            "quick_marker.context.log_ready",
            "quick_marker.context.log_needs_folder",
            "quick_marker.context.log_failed",
            "quick_marker.route.capture_title",
            "quick_marker.route.capture_detail",
            "quick_marker.route.review_title",
            "quick_marker.route.review_detail",
            "quick_marker.route.closeout_title",
            "quick_marker.route.closeout_detail",
            "quick_marker.route.closeout_saved_title",
            "quick_marker.route.closeout_saved_detail",
            "quick_marker.route.closeout_setup_title",
            "quick_marker.route.closeout_setup_detail",
            "quick_marker.route.closeout_failed_title",
            "quick_marker.route.closeout_failed_detail",
            "quick_marker.route.unsaved.title",
            "quick_marker.route.unsaved.message",
            "quick_marker.route.unsaved.leave",
            "quick_marker.route.unsaved.warning_title",
            "quick_marker.route.unsaved.warning_detail",
            "quick_marker.route.unsaved.session_detail",
            "quick_marker.route.unsaved.status",
            "quick_marker.guidance.point_title",
            "quick_marker.guidance.point_detail",
            "quick_marker.guidance.interval_title",
            "quick_marker.guidance.interval_detail",
            "quick_marker.guidance.interval_running_title",
            "quick_marker.guidance.interval_running_detail",
            "quick_marker.placeholder.point",
            "quick_marker.placeholder.interval",
            "quick_marker.placeholder.running",
            "quick_marker.mode.point",
            "quick_marker.mode.interval",
            "quick_marker.capture.mode_label",
            "quick_marker.capture.point_prompt",
            "quick_marker.capture.interval_prompt",
            "quick_marker.capture.running_prompt",
            "quick_marker.capture.local_hint",
            "quick_marker.capture.action_label",
            "quick_marker.capture.action_hint.toggle",
            "quick_marker.capture.action_hint.start",
            "quick_marker.capture.action_hint.stop",
            "quick_marker.capture.point_hint",
            "quick_marker.capture.interval_hint",
            "quick_marker.capture.running_hint",
            "quick_marker.intent.point_empty_title",
            "quick_marker.intent.point_empty_detail",
            "quick_marker.intent.point_ready_title",
            "quick_marker.intent.point_ready_detail",
            "quick_marker.intent.interval_empty_title",
            "quick_marker.intent.interval_empty_detail",
            "quick_marker.intent.interval_start_title",
            "quick_marker.intent.interval_start_detail",
            "quick_marker.intent.interval_stop_title",
            "quick_marker.intent.interval_stop_detail",
            "quick_marker.intent.interval_toggle_title",
            "quick_marker.intent.interval_toggle_detail",
            "quick_marker.starters.title",
            "quick_marker.starters.session_title",
            "quick_marker.starters.decision",
            "quick_marker.starters.takeaway",
            "quick_marker.starters.question",
            "quick_marker.starters.blocked",
            "quick_marker.starters.handoff",
            "quick_marker.starters.follow_up",
            "quick_marker.starters.deep_work",
            "quick_marker.starters.study",
            "quick_marker.starters.meeting",
            "quick_marker.starters.reading",
            "quick_marker.starters.writing",
            "quick_marker.starters.detail.decision",
            "quick_marker.starters.detail.takeaway",
            "quick_marker.starters.detail.question",
            "quick_marker.starters.detail.blocked",
            "quick_marker.starters.detail.handoff",
            "quick_marker.starters.detail.follow_up",
            "quick_marker.starters.detail.deep_work",
            "quick_marker.starters.detail.study",
            "quick_marker.starters.detail.meeting",
            "quick_marker.starters.detail.reading",
            "quick_marker.starters.detail.writing",
            "quick_marker.templates.decision",
            "quick_marker.templates.takeaway",
            "quick_marker.templates.question",
            "quick_marker.templates.blocked",
            "quick_marker.templates.handoff",
            "quick_marker.templates.follow_up",
            "quick_marker.templates.deep_work",
            "quick_marker.templates.study",
            "quick_marker.templates.meeting",
            "quick_marker.templates.reading",
            "quick_marker.templates.writing",
            "quick_marker.action.toggle",
            "quick_marker.action.start",
            "quick_marker.action.stop",
            "quick_marker.action.save_note",
            "quick_marker.action.start_session",
            "quick_marker.action.stop_session",
            "quick_marker.action.type_note_first",
            "quick_marker.action.name_focus_first",
            "quick_marker.action.name_block_to_stop",
            "quick_marker.action.recording",
            "quick_marker.action.clear_input",
            "quick_marker.session_running",
            "quick_marker.session_stop",
            "quick_marker.session_none",
            "quick_marker.recent_detail",
            "quick_marker.recent_empty",
            "quick_marker.recent_empty_title",
            "quick_marker.recent_empty_detail",
            "quick_marker.active.title",
            "quick_marker.active.detail",
            "timeline.empty.no_data_title",
            "timeline.empty.no_data_detail",
            "timeline.empty.status.waiting",
            "timeline.empty.status.filtered",
            "timeline.empty.add_note",
            "timeline.empty.open_today",
            "timeline.empty.resume_capture",
            "timeline.empty.check_capture",
            "timeline.empty.reset_filters",
            "app_mapping.mode.auto",
            "apps.summary.needs_review",
            "apps.review.title",
            "apps.review.status.ready",
            "apps.empty.action.open_today",
            "apps.empty.action.resume_capture",
            "apps.empty.action.check_capture",
            "apps.empty.action.clear_filters",
            "apps.filters.title",
            "apps.filters.all_title",
            "apps.filters.all_detail",
            "apps.filters.focused_title",
            "apps.filters.focused_detail",
            "apps.filters.active_title",
            "apps.filters.active_detail",
            "apps.filters.search_chip",
            "apps.search.placeholder",
            "apps.filter.scope",
            "apps.filter.scope.help",
            "apps.filter.all",
            "apps.row.future_sessions",
            "apps.row.current_state",
            "apps.row.future_sessions_line",
            "apps.backfill.menu",
            "apps.apply.menu",
            "tag.badge.needs_label",
            "tag.picker.detail",
            "tag.picker.no_tags_detail",
            "tag.picker.choose_label",
            "tag.picker.auto_source",
            "tag.picker.manual_source",
            "dashboard.debug.description",
            "debug.issue.title",
            "debug.issue.detail",
            "debug.issue.open_support",
            "debug.runtime.title",
            "debug.runtime.heading",
            "debug.runtime.detail",
            "debug.runtime.status.ready",
            "debug.runtime.status.paused",
            "debug.runtime.status.issue",
            "debug.runtime.current_app",
            "debug.runtime.current_unknown",
            "debug.runtime.tracking",
            "debug.runtime.tracking_active",
            "debug.runtime.tracking_paused",
            "debug.runtime.idle",
            "debug.runtime.idle_seconds",
            "debug.runtime.idle_active",
            "debug.runtime.idle_idle",
            "debug.runtime.db_writes",
            "debug.runtime.aggregation",
            "debug.runtime.latency_value",
            "debug.runtime.path_title",
            "debug.runtime.path_detail",
            "debug.maintenance.title",
            "debug.maintenance.heading",
            "debug.maintenance.detail",
            "debug.maintenance.recompute_prompt",
            "debug.maintenance.today_title",
            "debug.maintenance.today_detail",
            "debug.maintenance.week_title",
            "debug.maintenance.week_detail",
            "debug.maintenance.range_title",
            "debug.maintenance.range_detail",
            "debug.maintenance.range_start",
            "debug.maintenance.range_end",
            "debug.maintenance.rebuild_today",
            "debug.maintenance.rebuild_week",
            "debug.maintenance.rebuild_custom",
            "debug.maintenance.recompute_today",
            "debug.maintenance.recompute_week",
            "debug.maintenance.recompute_custom",
            "debug.maintenance.compact_recent",
            "debug.maintenance.current_title",
            "debug.maintenance.current_job",
            "debug.maintenance.current_idle",
            "debug.maintenance.queued",
            "debug.maintenance.last_completed",
            "debug.maintenance.last_result",
            "debug.maintenance.last_error",
            "debug.maintenance.clear_queue",
            "maintenance.job.rebuild.title",
            "maintenance.job.recompute.title",
            "maintenance.job.compaction.title",
            "maintenance.status.queued",
            "maintenance.status.running",
            "maintenance.status.succeeded",
            "maintenance.status.failed",
            "maintenance.message.queued",
            "maintenance.message.preparing",
            "maintenance.message.rebuilding",
            "maintenance.message.recomputing",
            "maintenance.message.compacting",
            "maintenance.message.finalizing",
            "maintenance.message.invalid_range",
            "maintenance.message.rebuild_succeeded",
            "maintenance.message.recompute_succeeded",
            "maintenance.message.compaction_succeeded",
            "reports.status.previous_failure",
            "debug.health.title",
            "debug.health.heading",
            "debug.health.detail",
            "debug.health.run",
            "debug.health.open_support",
            "debug.health.running",
            "debug.health.status.ok",
            "debug.health.status.issues",
            "debug.health.last_run",
            "debug.health.last_error",
            "debug.health.no_report",
            "timeline.focus.title",
            "timeline.focus.activity_title",
            "timeline.focus.open_markers",
            "timeline.focus.handoff_detail",
            "timeline.focus.add_cue",
            "timeline.focus.closeout",
            "timeline.review.title",
            "timeline.review.cleanup_title",
            "timeline.review.metric.needs_label",
            "timeline.review.action_hint",
            "timeline.review.show_unlabeled",
            "timeline.review.reset_filters",
            "timeline.error.title",
            "timeline.error.detail",
            "timeline.error.status",
            "timeline.error.retry",
            "timeline.error.open_health",
            "timeline.error.support_details",
            "timeline.activity.title",
            "timeline.filters.title",
            "timeline.filters.read_order",
            "timeline.filters.order.latest",
            "timeline.filters.order.morning",
            "timeline.filters.all_title",
            "timeline.filters.all_detail",
            "timeline.filters.filtered_title",
            "timeline.filters.filtered_detail",
            "timeline.filters.status.all",
            "timeline.filters.status.filtered",
            "timeline.filters.active_title",
            "timeline.filters.active_detail",
            "timeline.filters.chip.search",
            "timeline.filters.chip.label",
            "timeline.filters.chip.app",
            "timeline.filters.chip.idle",
            "timeline.filters.chip.idle_hidden",
            "timeline.filters.chip.work_block",
            "timeline.summary.title",
            "timeline.summary.full_title",
            "timeline.summary.full_detail",
            "timeline.summary.filtered_title",
            "timeline.summary.filtered_detail",
            "timeline.summary.visible",
            "timeline.load_more.progress",
            "timeline.debug.title",
            "timeline.debug.heading",
            "timeline.debug.detail",
            "timeline.debug.details",
            "timeline.debug.status.ready",
            "timeline.debug.status.issue",
            "timeline.debug.metric.merged",
            "timeline.debug.metric.idle",
            "timeline.debug.metric.suppression",
            "timeline.debug.metric.refresh",
            "timeline.debug.idle.value",
            "timeline.debug.idle.on",
            "timeline.debug.idle.off",
            "timeline.debug.suppression.value",
            "timeline.debug.boolean.yes",
            "timeline.debug.boolean.no",
            "timeline.debug.refresh.never",
            "timeline.debug.issue.title",
            "timeline.debug.issue.detail",
            "timeline.debug.data_path.title",
            "timeline.debug.data_path.detail",
            "timeline.debug.events.title",
            "timeline.debug.show",
            "timeline.debug.no_events",
            "timeline.debug.self_check_insert",
            "timeline.debug.fetch_recent",
            "timeline.summary.active",
            "timeline.rhythm.title",
            "timeline.rhythm.full_title",
            "timeline.rhythm.full_detail",
            "timeline.rhythm.filtered_title",
            "timeline.rhythm.filtered_detail",
            "timeline.rhythm.status",
            "timeline.group.item_count",
            "timeline.group.active_format",
            "timeline.group.idle_format",
            "timeline.group.unlabeled_format",
            "timeline.group.marker_format",
            "timeline.group.manual_format",
            "timeline.group.hint.unlabeled",
            "timeline.group.hint.markers",
            "timeline.group.hint.active",
            "timeline.group.hint.idle",
            "timeline.marker.interval",
            "timeline.row.add_note",
            "timeline.row.add_note_help",
            "timeline.row.cue.needs_label_title",
            "timeline.row.cue.needs_label_detail",
            "timeline.row.cue.idle_title",
            "timeline.row.cue.idle_detail",
            "timeline.row.cue.manual_title",
            "timeline.row.cue.manual_detail",
            "timeline.row.cue.selected_title",
            "timeline.row.cue.selected_detail",
            "timeline.row.fix_label",
            "timeline.row.change_label",
            "timeline.row.fix_label_help",
            "timeline.row.note_anchor",
            "timeline.row.note_placeholder",
            "timeline.row.save_note",
            "timeline.row.saving_note",
            "timeline.row.note_saved",
            "timeline.row.closeout_cue",
            "timeline.row.focus_block",
            "timeline.row.running_focus",
            "dashboard.sidebar.overview",
            "dashboard.sidebar.timeline",
            "dashboard.sidebar.markers",
            "dashboard.sidebar.reports",
            "dashboard.sidebar.reports_setup_count",
            "dashboard.sidebar.stats",
            "dashboard.sidebar.today_status.status.ready",
            "dashboard.sidebar.today_status.status.recording",
            "dashboard.sidebar.today_status.status.paused",
            "dashboard.sidebar.today_status.status.needs_check",
            "dashboard.sidebar.next_step.needs_folder_detail",
            "dashboard.sidebar.next_step.review_detail",
            "dashboard.sidebar.next_step.failed_detail",
            "dashboard.sidebar.next_step.saved_detail",
            "dashboard.sidebar.next_step.set_log_folder",
            "dashboard.sidebar.next_step.saving_button",
            "dashboard.sidebar.next_step.review_daily_log",
            "dashboard.sidebar.next_step.retry_daily_log",
            "dashboard.sidebar.next_step.open_log_folder",
            "dashboard.sidebar.control_title",
            "dashboard.sidebar.today_evidence.captured_title",
            "dashboard.sidebar.today_evidence.captured_help",
            "dashboard.sidebar.today_evidence.context_title",
            "dashboard.sidebar.today_evidence.context_value",
            "dashboard.sidebar.today_evidence.context_help",
            "dashboard.sidebar.today_evidence.log_title",
            "dashboard.sidebar.today_evidence.log_value.not_set",
            "dashboard.sidebar.today_evidence.log_value.ready",
            "dashboard.sidebar.today_evidence.log_value.failed",
            "dashboard.sidebar.today_evidence.log_value.saved",
            "dashboard.sidebar.today_evidence.log_value.waiting",
            "dashboard.sidebar.today_evidence.log_help",
            "dashboard.sidebar.today_evidence.refreshing",
            "dashboard.sidebar.quick_actions",
            "dashboard.sidebar.quick_actions_detail",
            "dashboard.sidebar.quick_add_note",
            "dashboard.sidebar.quick_closeout",
            "preferences.sidebar.general",
            "preferences.sidebar.tags",
            "preferences.sidebar.export",
            "preferences.sidebar.privacy",
            "preferences.sidebar.support",
            "preferences.debug.description",
            "preferences.debug.status.title",
            "preferences.debug.status.off_title",
            "preferences.debug.status.off_detail",
            "preferences.debug.status.on_title",
            "preferences.debug.status.on_detail",
            "preferences.debug.safety_title",
            "preferences.debug.action.open_support",
            "preferences.debug.action.turn_on",
            "preferences.debug.action.turn_off",
            "preferences.sidebar.support",
            "reports.closeout.brief.blocks_untagged",
            "reports.readiness.title",
            "reports.readiness.cadence.daily_auto_on",
            "reports.readiness.cadence.daily_auto_off",
            "reports.readiness.cadence.weekly_auto_on",
            "reports.readiness.cadence.weekly_auto_off",
            "reports.readiness.cadence.csv_manual",
            "reports.review_reminder.heading",
            "reports.review_reminder.detail",
            "reports.review_reminder.status.off",
            "reports.review_reminder.status.menubar",
            "reports.review_reminder.status.notification",
            "reports.destination.title",
            "reports.csv.fields.presets",
            "reports.csv.fields.preset.review",
            "reports.csv.fields.preset.review_detail",
            "reports.csv.fields.preset.full",
            "reports.csv.fields.preset.full_detail",
            "reports.csv.fields.preset.selected",
            "reports.preview.save",
            "reports.preview.save_daily",
            "reports.preview.save_weekly",
            "reports.preview.copied",
            "reports.preview.loading_detail",
            "reports.preview.empty_detail",
            "reports.preview.failed_detail",
            "reports.preview.issue.title",
            "reports.preview.issue.detail",
            "reports.preview.issue.status",
            "reports.preview.issue.retry",
            "reports.preview.issue.open_health",
            "reports.preview.issue.support_details",
            "reports.preview.ready_detail",
            "reports.preview.status.loading",
            "reports.preview.status.ready",
            "reports.preview.status.failed",
            "reports.preview.status.empty",
            "reports.preview.check.title",
            "reports.preview.check.story_title",
            "reports.preview.check.story_detail",
            "reports.preview.check.context_title",
            "reports.preview.check.context_detail",
            "reports.preview.check.output_title",
            "reports.preview.check.output_detail",
            "reports.preview.document.title",
            "reports.preview.document.detail",
            "reports.preview.document.status",
            "reports.template.editor",
            "reports.template_presets.subtitle",
            "reports.notes.hint",
            "preferences.tags.subsection",
            "tags.color.choose",
            "tags.color.current",
            "tags.color.clear",
            "tags.color.more",
            "tags.color.swatch.accessibility",
            "tags.color.swatch.hint",
            "tags.color.palette.accessibility",
            "tags.color.option.red",
            "tags.color.option.orange",
            "tags.color.option.amber",
            "tags.color.option.yellow",
            "tags.color.option.lime",
            "tags.color.option.green",
            "tags.color.option.emerald",
            "tags.color.option.teal",
            "tags.color.option.cyan",
            "tags.color.option.sky",
            "tags.color.option.blue",
            "tags.color.option.indigo",
            "tags.color.option.violet",
            "tags.color.option.purple",
            "tags.color.option.pink",
            "tags.color.option.rose",
            "tags.color.option.slate",
            "tags.color.option.gray",
            "tags.color.option.silver",
            "tags.color.option.ink",
            "support.readiness.title",
            "support.readiness.open_report",
            "support.readiness.review_fixes",
            "support.readiness.running_detail",
            "support.readiness.failed_detail",
            "support.readiness.blocked_detail",
            "support.readiness.attention_detail",
            "support.readiness.ready_detail",
            "support.readiness.headline.not_run",
            "support.readiness.headline.running",
            "support.readiness.headline.failed",
            "support.readiness.headline.blocked",
            "support.readiness.headline.attention",
            "support.readiness.headline.ready",
            "support.feedback.local_title",
            "support.feedback.local_detail",
            "support.feedback.local_status",
            "support.status.saved_but_open_failed",
            "support.identity.title",
            "support.identity.version",
            "support.identity.detail",
            "support.identity.update_status",
            "support.identity.open_upgrade_guide",
            "support.identity.technical_details",
            "support.identity.copy_summary",
            "support.status.copied_identity",
            "preferences.general.description",
            "preferences.readiness.title",
            "preferences.readiness.headline.ready",
            "preferences.readiness.headline.permission",
            "preferences.readiness.headline.review",
            "preferences.readiness.headline.manual",
            "preferences.readiness.detail.ready",
            "preferences.readiness.detail.permission",
            "preferences.readiness.detail.review",
            "preferences.readiness.detail.manual",
            "preferences.readiness.status.ready",
            "preferences.readiness.status.permission",
            "preferences.readiness.status.review",
            "preferences.readiness.status.manual",
            "preferences.readiness.action.startup",
            "preferences.readiness.action.recommended",
            "preferences.readiness.action.permission",
            "preferences.readiness.action.done",
            "preferences.status.automatic",
            "preferences.setup.title",
            "preferences.setup.launch_at_login",
            "preferences.capture.title",
            "preferences.capture.ignore_self",
            "preferences.capture.privacy_title",
            "preferences.capture.privacy_detail",
            "preferences.capture.privacy_action",
            "preferences.language.heading",
            "preferences.advanced_tracking.description",
            "preferences.capture_profiles.title",
            "preferences.capture_profiles.detail",
            "preferences.capture_profiles.status.custom",
            "preferences.capture_profiles.apply",
            "preferences.capture_profiles.applied",
            "preferences.capture_profiles.status.applied_message",
            "preferences.capture_profiles.balanced.title",
            "preferences.capture_profiles.balanced.short",
            "preferences.capture_profiles.balanced.detail",
            "preferences.capture_profiles.battery.title",
            "preferences.capture_profiles.battery.short",
            "preferences.capture_profiles.battery.detail",
            "preferences.capture_profiles.detailed.title",
            "preferences.capture_profiles.detailed.short",
            "preferences.capture_profiles.detailed.detail",
            "preferences.capture_profiles.impact.title",
            "preferences.capture_profiles.impact.detail",
            "preferences.capture_profiles.impact.sampling_title",
            "preferences.capture_profiles.impact.sampling_detail",
            "preferences.capture_profiles.impact.sampling_off_detail",
            "preferences.capture_profiles.impact.cleanup_title",
            "preferences.capture_profiles.impact.cleanup_value",
            "preferences.capture_profiles.impact.cleanup_detail",
            "preferences.capture_profiles.impact.away_title",
            "preferences.capture_profiles.impact.away_detail",
            "preferences.capture_profiles.impact.away_off_detail",
            "preferences.capture_profiles.impact.shape_title",
            "preferences.capture_profiles.impact.shape.balanced",
            "preferences.capture_profiles.impact.shape.battery",
            "preferences.capture_profiles.impact.shape.detailed",
            "preferences.capture_profiles.impact.shape.custom",
            "preferences.capture_profiles.impact.shape_detail.balanced",
            "preferences.capture_profiles.impact.shape_detail.battery",
            "preferences.capture_profiles.impact.shape_detail.detailed",
            "preferences.capture_profiles.impact.shape_detail.custom",
            "preferences.capture_profiles.impact.titles_title",
            "preferences.capture_profiles.impact.titles_detail.off",
            "preferences.capture_profiles.impact.titles_detail.no_apps",
            "preferences.capture_profiles.impact.titles_detail.battery",
            "preferences.capture_profiles.impact.titles_detail.on",
            "preferences.capture_profiles.impact.titles_action",
            "preferences.advanced_tracking.recommended.title",
            "preferences.advanced_tracking.recommended.detail",
            "preferences.advanced_tracking.status.recommended",
            "preferences.advanced_tracking.status.custom",
            "preferences.advanced_tracking.restore",
            "preferences.advanced_tracking.clean_timeline.toggle",
            "preferences.advanced_tracking.clean_timeline.note",
            "preferences.advanced_tracking.min_session",
            "preferences.advanced_tracking.merge_gap",
            "preferences.advanced_tracking.switch_debounce",
            "preferences.advanced_tracking.rapid_window",
            "preferences.advanced_tracking.rapid_hops",
            "preferences.advanced_tracking.compaction.toggle",
            "preferences.advanced_tracking.compaction_days",
            "preferences.advanced_tracking.idle.toggle",
            "preferences.advanced_tracking.idle.note",
            "preferences.advanced_tracking.idle_threshold",
            "preferences.advanced_tracking.idle_check_interval",
            "preferences.advanced_tracking.idle_confirm",
            "preferences.advanced_tracking.idle_resume_grace",
            "preferences.advanced_tracking.media.toggle",
            "preferences.advanced_tracking.media.note",
            "preferences.advanced_tracking.allowlist.title",
            "preferences.advanced_tracking.allowlist.search",
            "preferences.advanced_tracking.allowlist.empty",
            "preferences.advanced_tracking.allowlist.empty_detail",
            "preferences.advanced_tracking.allowlist.no_results",
            "preferences.advanced_tracking.allowlist.no_results_detail",
            "preferences.advanced_tracking.allowlist.add",
            "preferences.advanced_tracking.allowlist.note",
            "preferences.advanced_tracking.allowlist.row_detail",
            "preferences.advanced_tracking.live_status.title",
            "preferences.advanced_tracking.live_status.active",
            "preferences.advanced_tracking.live_status.away",
            "preferences.advanced_tracking.live_status.off",
            "preferences.advanced_tracking.live_status.media",
            "preferences.advanced_tracking.live_status.allowed_app",
            "preferences.advanced_tracking.live_status.returning",
            "preferences.advanced_tracking.live_status.detail.active",
            "preferences.advanced_tracking.live_status.detail.away",
            "preferences.advanced_tracking.live_status.detail.off",
            "preferences.advanced_tracking.live_status.detail.media",
            "preferences.advanced_tracking.live_status.detail.allowed_app",
            "preferences.advanced_tracking.live_status.detail.returning",
            "preferences.advanced_tracking.live_status.current_app_unknown",
            "preferences.duration.seconds",
            "preferences.duration.minutes_seconds",
            "preferences.duration.days",
            "privacy.page.description",
            "privacy.overview.title",
            "privacy.summary.storage",
            "privacy.summary.title_capture",
            "privacy.trust.local_title",
            "privacy.trust.local_detail",
            "privacy.trust.optional_title",
            "privacy.trust.optional_detail",
            "privacy.trust.review_title",
            "privacy.trust.review_detail",
            "privacy.status.no_upload",
            "privacy.capture.title",
            "privacy.capture.heading",
            "privacy.window_titles.allowed_count.one",
            "privacy.window_titles.allowed_count.many",
            "privacy.window_titles.allowlist.add_detail",
            "privacy.window_titles.allowlist.invalid_app",
            "privacy.window_titles.allowlist.already_allowed",
            "privacy.window_titles.allowlist.added",
            "privacy.storage.title",
            "privacy.storage.folder.heading",
            "privacy.storage.technical_details",
            "privacy.storage.danger.heading",
            "privacy.storage.reset_path.open_title",
            "privacy.storage.reset_path.open_detail",
            "privacy.storage.reset_path.backup_title",
            "privacy.storage.reset_path.backup_detail",
            "privacy.storage.reset_path.delete_title",
            "privacy.storage.reset_path.delete_detail",
            "privacy.sharing.title",
            "privacy.sharing.support_heading",
            "privacy.sharing.support_detail",
            "privacy.sharing.open_support",
            "privacy.telemetry_title",
            "privacy.telemetry.heading",
            "privacy.telemetry_enabled",
            "privacy.telemetry.local_title",
            "privacy.telemetry.local_detail",
            "privacy.export_telemetry",
            "privacy.docs.subtitle",
            "tags.setup.status.apps",
            "tags_rules.page.subtitle",
            "tags_rules.mode.categories_detail",
            "tags_rules.mode.automation_detail",
            "tags.review.title",
            "tags.review.ready_headline",
            "tags.review.review_apps",
            "tags.review.restore_starters",
            "tags.summary.total",
            "tags.create.title",
            "tags.library.title",
            "tags.empty.title",
            "tags.empty.subtitle",
            "tags.row.name_label",
            "tags.row.name_placeholder",
            "tags.row.save_category",
            "tags.row.delete_category",
            "rules.summary.active",
            "rules.review.title",
            "rules.review.empty_headline",
            "rules.review.accept_top_suggestion",
            "rules.review.create_first",
            "rules.review.apply_now",
            "rules.create.title",
            "rules.library.title",
            "rules.empty.title",
            "rules.empty.subtitle",
            "rules.suggestions.count",
            "rules.suggestions.empty",
            "rules.suggestions.empty_hint",
            "rules.suggestions.empty.review_apps",
            "rules.suggestions.preview",
            "rules.suggestions.reason",
            "rules.suggestions.corrections",
            "rules.suggestions.confidence",
            "rules.suggestions.scope_app",
            "rules.suggestions.scope_all",
            "rules.row.active",
            "rules.row.paused",
            "rules.row.name_label",
            "rules.row.name_placeholder",
            "rules.row.enabled",
            "rules.row.destination",
            "rules.row.unassigned",
            "rules.row.scope",
            "rules.row.priority_label",
            "rules.row.priority_value",
            "rules.row.conditions_title",
            "rules.row.conditions_detail",
            "rules.row.app_name_match",
            "rules.row.app_name_placeholder",
            "rules.row.window_title_match",
            "rules.row.window_title_placeholder",
            "rules.row.match_mode",
            "rules.row.save_changes",
            "rules.row.delete_rule",
            "wizard.user_goal",
            "wizard.range.detail",
            "wizard.action.loading",
            "wizard.action.applying",
            "wizard.action.apply_count",
            "wizard.action.waiting",
            "wizard.action.choose_sections",
            "wizard.action.up_to_date",
            "wizard.summary.apps",
            "wizard.loading_detail",
            "wizard.review_queue.title",
            "wizard.row.changed",
            "wizard.row.retry_needed",
            "wizard.row.activity_detail",
            "wizard.row.category_label",
            "wizard.row.mode_label",
            "apps.status.fetch_failed",
            "rules.status.fetch_failed",
            "wizard.discard.title",
            "wizard.discard.detail",
            "wizard.discard.confirm",
            "rules.priority"
        ]
        let bundles = ["en", "zh-Hans"].compactMap { Bundle.main.path(forResource: $0, ofType: "lproj").flatMap(Bundle.init(path:)) }
        XCTAssertEqual(bundles.count, 2)

        for bundle in bundles {
            for key in keys {
                XCTAssertNotEqual(bundle.localizedString(forKey: key, value: nil, table: nil), key, "Missing key \(key) in \(bundle.bundlePath)")
            }
        }
    }

    func testTelemetryExportIncludesCounters() {
        clearTelemetryCounters()
        AppState.shared.telemetryEnabled = true
        defer {
            clearTelemetryCounters()
        }

        TelemetryService.shared.increment("export_daily_success")
        TelemetryService.shared.increment("diagnostics_export_failure", by: 2)
        TelemetryService.shared.increment("support_identity_copied")

        let expectation = XCTestExpectation(description: "export telemetry json")
        var payload: [String: Any] = [:]
        TelemetryService.shared.exportJSON { result in
            switch result {
            case .success(let data):
                if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    payload = object
                } else {
                    XCTFail("Failed to decode telemetry JSON")
                }
            case .failure(let error):
                XCTFail("Export telemetry failed: \(error)")
            }
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)

        let counters = payload["counters"] as? [String: Any]
        XCTAssertEqual(counters?["export_daily_success"] as? Int, 1)
        XCTAssertEqual(counters?["diagnostics_export_failure"] as? Int, 2)
        XCTAssertEqual(counters?["support_identity_copied"] as? Int, 1)
        XCTAssertEqual(payload["telemetryEnabled"] as? Bool, true)
    }

    func testWindowTitleCaptureAuthorizationLogic() {
        let xcodeBundleId = "com.apple.dt.Xcode"
        let allowedBundleIds: Set<String> = [xcodeBundleId]
        XCTAssertFalse(ActivityTracker.shouldCaptureWindowTitle(
            enabled: false,
            authorized: false,
            bundleId: xcodeBundleId,
            allowedBundleIds: allowedBundleIds
        ))
        XCTAssertFalse(ActivityTracker.shouldCaptureWindowTitle(
            enabled: true,
            authorized: false,
            bundleId: xcodeBundleId,
            allowedBundleIds: allowedBundleIds
        ))
        XCTAssertFalse(ActivityTracker.shouldCaptureWindowTitle(
            enabled: false,
            authorized: true,
            bundleId: xcodeBundleId,
            allowedBundleIds: allowedBundleIds
        ))
        XCTAssertFalse(ActivityTracker.shouldCaptureWindowTitle(
            enabled: true,
            authorized: true,
            bundleId: xcodeBundleId,
            allowedBundleIds: []
        ))
        XCTAssertTrue(ActivityTracker.shouldCaptureWindowTitle(
            enabled: true,
            authorized: true,
            bundleId: xcodeBundleId,
            allowedBundleIds: allowedBundleIds
        ))
    }

    func testWindowTitleResolverDoesNotFallBackToUnrelatedFrontmostApplication() {
        struct Application: Equatable {
            let bundleId: String
        }

        let unrelatedFrontmost = Application(bundleId: "com.example.private")
        let missing = AXWindowTitleProvider.resolveApplication(
            requestedBundleId: "com.example.allowed",
            frontmost: unrelatedFrontmost,
            bundleIdentifier: { $0.bundleId },
            matchingApplications: { _ in [unrelatedFrontmost] }
        )
        XCTAssertNil(missing)

        let allowedApplication = Application(bundleId: "com.example.allowed")
        let resolved = AXWindowTitleProvider.resolveApplication(
            requestedBundleId: allowedApplication.bundleId,
            frontmost: unrelatedFrontmost,
            bundleIdentifier: { $0.bundleId },
            matchingApplications: { _ in [allowedApplication] }
        )
        XCTAssertEqual(resolved, allowedApplication)
    }

    func testWindowTitleSanitizationModes() {
        let raw = ActivityTracker.sanitizeWindowTitle(
            "  Chronicle  ",
            bundleId: "com.apple.dt.Xcode",
            mode: .raw,
            allowedBundleIds: ["com.apple.dt.Xcode"]
        )
        XCTAssertEqual(raw, "Chronicle")

        let lengthOnly = ActivityTracker.sanitizeWindowTitle(
            "Hello World",
            bundleId: "com.apple.dt.Xcode",
            mode: .lengthOnly,
            allowedBundleIds: ["com.apple.dt.Xcode"]
        )
        XCTAssertEqual(lengthOnly, "length:11")

        let hashed = ActivityTracker.sanitizeWindowTitle(
            "Secret Plan",
            bundleId: "com.apple.dt.Xcode",
            mode: .hashed,
            allowedBundleIds: ["com.apple.dt.Xcode"]
        )
        XCTAssertNotNil(hashed)
        XCTAssertTrue(hashed?.hasPrefix("sha256:") ?? false)
        XCTAssertEqual(hashed?.count, "sha256:".count + 64)
    }

    func testWindowTitleSanitizationRejectsUnlistedApp() {
        let rejected = ActivityTracker.sanitizeWindowTitle(
            "Visible",
            bundleId: "com.apple.Safari",
            mode: .raw,
            allowedBundleIds: []
        )
        XCTAssertNil(rejected)
    }

    func testWindowTitleSanitizationKeepsExistingTokens() {
        let lengthToken = ActivityTracker.sanitizeWindowTitle(
            "length:11",
            bundleId: "com.apple.dt.Xcode",
            mode: .lengthOnly,
            allowedBundleIds: ["com.apple.dt.Xcode"]
        )
        XCTAssertEqual(lengthToken, "length:11")

        let hashToken = ActivityTracker.sanitizeWindowTitle(
            "sha256:0123456789abcdef",
            bundleId: "com.apple.dt.Xcode",
            mode: .hashed,
            allowedBundleIds: ["com.apple.dt.Xcode"]
        )
        XCTAssertEqual(hashToken, "sha256:0123456789abcdef")

        let fullHashToken = "sha256:" + String(repeating: "a", count: 64)
        XCTAssertEqual(
            ActivityTracker.sanitizeWindowTitle(
                fullHashToken,
                bundleId: "com.apple.dt.Xcode",
                mode: .hashed,
                allowedBundleIds: ["com.apple.dt.Xcode"]
            ),
            fullHashToken
        )
    }

    func testAutoExportAttemptDecision() {
        let date = Date(timeIntervalSince1970: 0)
        let dayKey = ReportService.dayKey(for: date)
        XCTAssertTrue(ReportService.shouldAttemptAutoExport(currentKey: dayKey, lastAttemptKey: nil, lastExportedKey: nil))
        XCTAssertFalse(ReportService.shouldAttemptAutoExport(currentKey: dayKey, lastAttemptKey: dayKey, lastExportedKey: nil))
        XCTAssertFalse(ReportService.shouldAttemptAutoExport(currentKey: dayKey, lastAttemptKey: nil, lastExportedKey: dayKey))

        let retryNow = Date(timeIntervalSince1970: 20_000)
        XCTAssertFalse(ReportService.shouldAttemptAutoExport(
            currentKey: dayKey,
            lastAttemptKey: dayKey,
            lastExportedKey: nil,
            lastAttemptAt: retryNow.timeIntervalSince1970 - ReportService.autoExportRetryInterval + 1,
            lastAttemptFailed: true,
            now: retryNow
        ))
        XCTAssertTrue(ReportService.shouldAttemptAutoExport(
            currentKey: dayKey,
            lastAttemptKey: dayKey,
            lastExportedKey: nil,
            lastAttemptAt: retryNow.timeIntervalSince1970 - ReportService.autoExportRetryInterval,
            lastAttemptFailed: true,
            now: retryNow
        ))
        XCTAssertTrue(ReportService.shouldAttemptAutoExport(
            currentKey: dayKey,
            lastAttemptKey: dayKey,
            lastExportedKey: nil,
            lastAttemptAt: 0,
            lastAttemptFailed: true,
            now: retryNow
        ))
        XCTAssertFalse(ReportService.shouldAttemptAutoExport(
            currentKey: dayKey,
            lastAttemptKey: dayKey,
            lastExportedKey: dayKey,
            lastAttemptAt: 0,
            lastAttemptFailed: true,
            now: retryNow
        ))

        let calendar = Calendar(identifier: .gregorian)
        let nextDay = calendar.date(byAdding: .day, value: 1, to: date)!
        let nextKey = ReportService.dayKey(for: nextDay)
        XCTAssertTrue(ReportService.shouldAttemptAutoExport(currentKey: nextKey, lastAttemptKey: dayKey, lastExportedKey: dayKey))
    }

    func testAutomaticExportsTargetOnlyCompletedDayAndWeek() throws {
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let currentDate = try XCTUnwrap(
            calendar.date(
                from: DateComponents(
                    timeZone: timeZone,
                    year: 2026,
                    month: 3,
                    day: 30,
                    hour: 0,
                    minute: 5
                )
            )
        )

        let dailyTarget = ReportService.completedAutoExportDate(
            for: .daily,
            currentDate: currentDate,
            timeZone: timeZone
        )
        let dailyComponents = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: dailyTarget
        )
        XCTAssertEqual(dailyComponents.year, 2026)
        XCTAssertEqual(dailyComponents.month, 3)
        XCTAssertEqual(dailyComponents.day, 29)
        XCTAssertEqual(dailyComponents.hour, 0)
        XCTAssertEqual(dailyComponents.minute, 0)
        XCTAssertEqual(
            currentDate.timeIntervalSince(dailyTarget),
            23 * 60 * 60 + 5 * 60,
            accuracy: 0.1
        )

        let weeklyTarget = ReportService.completedAutoExportDate(
            for: .weekly,
            currentDate: currentDate,
            timeZone: timeZone
        )
        let weeklyComponents = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: weeklyTarget
        )
        XCTAssertEqual(weeklyComponents.year, 2026)
        XCTAssertEqual(weeklyComponents.month, 3)
        XCTAssertEqual(weeklyComponents.day, 23)
        XCTAssertEqual(weeklyComponents.hour, 0)
        XCTAssertEqual(weeklyComponents.minute, 0)
        XCTAssertNotEqual(
            ReportService.weekKey(for: weeklyTarget, timeZone: timeZone),
            ReportService.weekKey(for: currentDate, timeZone: timeZone)
        )
    }

    func testWorkBlockInsightSummaryPreservesFrozenTagIdentityAfterRenameAndDeletion() throws {
        func historyItem(
            id: String,
            startTime: Int64,
            endTime: Int64,
            tagId: Int64?,
            tagName: String?
        ) -> WorkBlockHistoryItem {
            WorkBlockHistoryItem(
                id: id,
                sourceWorkBlockId: nil,
                reviewSnapshotId: 1,
                reviewSnapshotBlockId: Int64(id) ?? 0,
                startTime: startTime,
                endTime: endTime,
                title: "Focus",
                tagId: tagId,
                tagName: tagName,
                source: .inferred,
                evidenceCount: 0,
                evidenceDeleted: false
            )
        }

        let items = [
            historyItem(id: "1", startTime: 0, endTime: 60, tagId: 7, tagName: "Old Focus"),
            historyItem(id: "2", startTime: 60, endTime: 180, tagId: 7, tagName: "Renamed Focus"),
            historyItem(id: "3", startTime: 180, endTime: 360, tagId: nil, tagName: "Deleted Client"),
            historyItem(id: "4", startTime: 360, endTime: 600, tagId: nil, tagName: "Deleted Personal"),
            historyItem(id: "5", startTime: 600, endTime: 900, tagId: nil, tagName: nil)
        ]

        let summary = WorkBlockInsightSummary.calculate(
            items: items,
            rangeStart: 0,
            rangeEnd: 900
        )
        let categoriesByName = Dictionary(uniqueKeysWithValues: summary.categories.map {
            ($0.tagName ?? "<untagged>", $0)
        })

        XCTAssertEqual(summary.categories.count, 5)
        XCTAssertEqual(Set(summary.categories.map(\.id)).count, 5)
        XCTAssertEqual(try XCTUnwrap(categoriesByName["Old Focus"]).seconds, 60)
        XCTAssertEqual(try XCTUnwrap(categoriesByName["Renamed Focus"]).seconds, 120)
        XCTAssertEqual(try XCTUnwrap(categoriesByName["Deleted Client"]).seconds, 180)
        XCTAssertNil(try XCTUnwrap(categoriesByName["Deleted Client"]).tagId)
        XCTAssertEqual(try XCTUnwrap(categoriesByName["Deleted Personal"]).seconds, 240)
        XCTAssertNil(try XCTUnwrap(categoriesByName["Deleted Personal"]).tagId)
        XCTAssertEqual(try XCTUnwrap(categoriesByName["<untagged>"]).seconds, 300)
        XCTAssertNil(try XCTUnwrap(categoriesByName["<untagged>"]).tagName)
        XCTAssertEqual(summary.contextSwitchCount, 4)
    }

    func testAnnualInsightsUseCalendarYearBoundsAndMonthlyTrendBuckets() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let selectedDate = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026,
            month: 7,
            day: 15,
            hour: 12
        )))
        let yearInterval = DateRangeMode.year.dateInterval(for: selectedDate, calendar: calendar)
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: yearInterval.start), DateComponents(year: 2026, month: 1, day: 1))
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: yearInterval.end), DateComponents(year: 2027, month: 1, day: 1))

        func epoch(_ month: Int, _ day: Int) throws -> Int64 {
            let date = try XCTUnwrap(calendar.date(from: DateComponents(
                year: 2026,
                month: month,
                day: day
            )))
            return Int64(date.timeIntervalSince1970)
        }

        let daily = [
            WorkBlockDayInsight(dayStart: try epoch(1, 2), seconds: 3_600),
            WorkBlockDayInsight(dayStart: try epoch(1, 20), seconds: 1_800),
            WorkBlockDayInsight(dayStart: try epoch(2, 4), seconds: 7_200)
        ]
        let summary = WorkBlockInsightSummary(
            totalSeconds: 12_600,
            blockCount: 3,
            reviewedBlockCount: 0,
            manualBlockCount: 0,
            contextSwitchCount: 0,
            averageBlockSeconds: 4_200,
            daily: daily,
            dailyCategories: [],
            categories: [],
            focusBlocks: [],
            switchingHotspots: []
        )

        let monthly = summary.trendBuckets(for: .year, calendar: calendar)
        XCTAssertEqual(monthly.count, 2)
        XCTAssertEqual(monthly.map(\.seconds), [5_400, 7_200])
        XCTAssertEqual(summary.trendBuckets(for: .month, calendar: calendar), daily)
    }

    func testWorkBlockInsightsExposeLongBlocksAndHourlyTransitionEvidence() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))

        func epoch(_ hour: Int, _ minute: Int) throws -> Int64 {
            let date = try XCTUnwrap(calendar.date(from: DateComponents(
                year: 2026,
                month: 7,
                day: 1,
                hour: hour,
                minute: minute
            )))
            return Int64(date.timeIntervalSince1970)
        }

        func item(
            _ id: String,
            _ title: String,
            _ start: (Int, Int),
            _ end: (Int, Int),
            tagName: String? = nil,
            reviewed: Bool = false,
            source: WorkBlockSource = .inferred
        ) throws -> WorkBlockHistoryItem {
            WorkBlockHistoryItem(
                id: id,
                sourceWorkBlockId: reviewed ? nil : Int64(id),
                reviewSnapshotId: reviewed ? Int64(id) : nil,
                reviewSnapshotBlockId: reviewed ? Int64(id) : nil,
                startTime: try epoch(start.0, start.1),
                endTime: try epoch(end.0, end.1),
                title: title,
                tagId: tagName == nil ? nil : 7,
                tagName: tagName,
                source: source,
                evidenceCount: 0,
                evidenceDeleted: false
            )
        }

        let items = try [
            item("1", "Writing", (9, 0), (9, 30), tagName: "Creative", reviewed: true),
            item("2", "Mail", (9, 35), (9, 45)),
            item("3", "Planning", (9, 50), (10, 0)),
            item("4", "Research", (10, 40), (11, 10)),
            item("5", "Admin", (11, 15), (11, 20), source: .manual)
        ]
        let summary = WorkBlockInsightSummary.calculate(
            items: items,
            rangeStart: try epoch(9, 0),
            rangeEnd: try epoch(12, 0),
            calendar: calendar
        )

        XCTAssertEqual(summary.contextSwitchCount, 3)
        XCTAssertEqual(summary.manualBlockCount, 1)
        XCTAssertEqual(summary.focusBlocks.map(\.id), ["1", "4"])
        XCTAssertEqual(summary.focusBlocks.map(\.durationSeconds), [1_800, 1_800])
        XCTAssertEqual(summary.focusBlocks.first?.tagName, "Creative")
        XCTAssertEqual(summary.focusBlocks.first?.isReviewed, true)
        XCTAssertEqual(summary.focusBlocks.last?.isReviewed, false)

        XCTAssertEqual(summary.switchingHotspots.count, 1)
        let hotspot = try XCTUnwrap(summary.switchingHotspots.first)
        XCTAssertEqual(hotspot.bucketStart, try epoch(9, 0))
        XCTAssertEqual(hotspot.startTime, try epoch(9, 0))
        XCTAssertEqual(hotspot.endTime, try epoch(10, 0))
        XCTAssertEqual(hotspot.switchCount, 2)
        XCTAssertEqual(hotspot.titles, ["Writing", "Mail", "Planning"])
    }

    func testWorkBlockInsightsSplitCategoryEvidenceAcrossMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        func epoch(_ day: Int, _ hour: Int, _ minute: Int) throws -> Int64 {
            let date = try XCTUnwrap(calendar.date(from: DateComponents(
                year: 2026,
                month: 7,
                day: day,
                hour: hour,
                minute: minute
            )))
            return Int64(date.timeIntervalSince1970)
        }
        func item(
            id: String,
            start: Int64,
            end: Int64,
            tagId: Int64?,
            tagName: String?
        ) -> WorkBlockHistoryItem {
            WorkBlockHistoryItem(
                id: id,
                sourceWorkBlockId: Int64(id),
                reviewSnapshotId: nil,
                reviewSnapshotBlockId: nil,
                startTime: start,
                endTime: end,
                title: tagName ?? "Uncategorized",
                tagId: tagId,
                tagName: tagName,
                source: .inferred,
                evidenceCount: 0,
                evidenceDeleted: false
            )
        }

        let summary = WorkBlockInsightSummary.calculate(
            items: [
                item(
                    id: "1",
                    start: try epoch(1, 23, 30),
                    end: try epoch(2, 0, 30),
                    tagId: 7,
                    tagName: "Focus"
                ),
                item(
                    id: "2",
                    start: try epoch(2, 0, 45),
                    end: try epoch(2, 1, 15),
                    tagId: nil,
                    tagName: nil
                )
            ],
            rangeStart: try epoch(1, 0, 0),
            rangeEnd: try epoch(3, 0, 0),
            calendar: calendar
        )

        XCTAssertEqual(summary.daily.map(\.seconds), [1_800, 3_600])
        XCTAssertEqual(summary.dailyCategories.count, 3)
        XCTAssertEqual(summary.dailyCategories.reduce(Int64(0)) { $0 + $1.seconds }, summary.totalSeconds)
        let focusFragments = summary.dailyCategories.filter { $0.tagName == "Focus" }
        XCTAssertEqual(focusFragments.map(\.seconds), [1_800, 1_800])
        XCTAssertEqual(summary.dailyCategories.first(where: { $0.tagName == nil })?.seconds, 30 * 60)
    }

    func testWorkBlockInsightWeeklyCategoryBucketsPreserveTotalsAndUntaggedWork() {
        let base: Int64 = 1_782_896_400
        func item(
            id: String,
            title: String,
            offset: Int64,
            duration: Int64,
            tagId: Int64?,
            tagName: String?
        ) -> WorkBlockHistoryItem {
            WorkBlockHistoryItem(
                id: id,
                sourceWorkBlockId: Int64(id),
                reviewSnapshotId: nil,
                reviewSnapshotBlockId: nil,
                startTime: base + offset,
                endTime: base + offset + duration,
                title: title,
                tagId: tagId,
                tagName: tagName,
                source: .inferred,
                evidenceCount: 0,
                evidenceDeleted: false
            )
        }

        let summary = WorkBlockInsightSummary.calculate(
            items: [
                item(id: "1", title: "A", offset: 0, duration: 1_000, tagId: 1, tagName: "A"),
                item(id: "2", title: "B", offset: 1_100, duration: 800, tagId: 2, tagName: "B"),
                item(id: "3", title: "C", offset: 2_000, duration: 600, tagId: 3, tagName: "C"),
                item(id: "4", title: "No tag", offset: 2_700, duration: 400, tagId: nil, tagName: nil)
            ],
            rangeStart: base,
            rangeEnd: base + 4_000
        )
        let buckets = summary.dailyCategoryChartBuckets(maxVisibleNamedCategories: 2)

        XCTAssertEqual(buckets.count, 4)
        XCTAssertEqual(buckets.reduce(Int64(0)) { $0 + $1.seconds }, summary.totalSeconds)
        XCTAssertEqual(buckets.first(where: { $0.tagName == "A" })?.seconds, 1_000)
        XCTAssertEqual(buckets.first(where: { $0.tagName == "B" })?.seconds, 800)
        XCTAssertEqual(buckets.first(where: { $0.isOther })?.seconds, 600)
        XCTAssertEqual(
            buckets.first(where: { !$0.isOther && $0.tagName == nil })?.seconds,
            400
        )
    }

    func testWorkBlockInsightsDoNotOverstateShortBlocksOrSparseTransitions() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let base = Int64(1_782_896_400) // 2026-07-01 09:00:00 UTC

        func item(_ id: String, title: String, start: Int64, end: Int64) -> WorkBlockHistoryItem {
            WorkBlockHistoryItem(
                id: id,
                sourceWorkBlockId: Int64(id),
                reviewSnapshotId: nil,
                reviewSnapshotBlockId: nil,
                startTime: start,
                endTime: end,
                title: title,
                tagId: nil,
                tagName: nil,
                source: .inferred,
                evidenceCount: 0,
                evidenceDeleted: false
            )
        }

        let items = [
            item("1", title: "Writing", start: base, end: base + WorkBlockInsightSummary.focusBlockMinimumSeconds - 1),
            item("2", title: "Mail", start: base + 30 * 60, end: base + 40 * 60),
            item("3", title: "Planning", start: base + 91 * 60, end: base + 100 * 60)
        ]
        let summary = WorkBlockInsightSummary.calculate(
            items: items,
            rangeStart: base,
            rangeEnd: base + 2 * 60 * 60,
            calendar: calendar
        )

        XCTAssertEqual(summary.contextSwitchCount, 1)
        XCTAssertTrue(summary.focusBlocks.isEmpty)
        XCTAssertTrue(summary.switchingHotspots.isEmpty)
    }

    func testWorkBlockInsightBuilderFallsBackToStoredTagIdForLegacyRows() {
        let tags = [TagRow(id: 42, name: "Writing", color: nil)]
        let rows = [
            ActivityRow(
                id: 1,
                startTime: 0,
                endTime: 20 * 60,
                appName: "Ulysses",
                bundleId: "com.ulyssesapp.mac",
                windowTitle: nil,
                isIdle: false,
                tagId: 42,
                ruleTagId: nil,
                userTagOverrideId: nil,
                effectiveTagId: nil
            ),
            ActivityRow(
                id: 2,
                startTime: 20 * 60 + 30,
                endTime: 35 * 60,
                appName: "Safari",
                bundleId: "com.apple.Safari",
                windowTitle: nil,
                isIdle: false,
                tagId: 42,
                ruleTagId: nil,
                userTagOverrideId: nil,
                effectiveTagId: nil
            )
        ]

        let blocks = WorkBlockInsightBuilder.build(
            activities: rows,
            tags: tags,
            rangeStart: 0,
            rangeEnd: 60 * 60,
            untaggedTitle: "Untagged"
        )

        XCTAssertEqual(blocks.count, 1)
        XCTAssertEqual(blocks.first?.title, "Writing")
        XCTAssertEqual(blocks.first?.sessionCount, 2)
        XCTAssertEqual(blocks.first?.appNames, ["Safari", "Ulysses"])
    }

    func testReportTemplatePresetsIncludeCoreVariables() {
        let inferredClaims = [
            "deep work",
            "burnout",
            "billable",
            "billing",
            "payment",
            "proof",
            "reduce context switching",
            "client/invoice"
        ]
        for preset in ReportTemplatePreset.allCases {
            XCTAssertTrue(preset.dailyTemplate.contains("{{notes}}"))
            XCTAssertTrue(preset.dailyTemplate.contains("{{top_tags_session_table}}"))
            XCTAssertTrue(preset.dailyTemplate.contains("{{long_activity_blocks}}"))
            XCTAssertTrue(preset.dailyTemplate.contains("{{high_switch_frequency_periods}}"))

            XCTAssertTrue(preset.weeklyTemplate.contains("{{notes}}"))
            XCTAssertTrue(preset.weeklyTemplate.contains("{{top_tags_session_table}}"))
            XCTAssertTrue(preset.weeklyTemplate.contains("{{long_activity_blocks}}"))
            XCTAssertTrue(preset.weeklyTemplate.contains("{{high_switch_frequency_periods}}"))

            let renderedPresetText = (preset.dailyTemplate + preset.weeklyTemplate).lowercased()
            for inferredClaim in inferredClaims {
                XCTAssertFalse(renderedPresetText.contains(inferredClaim))
            }
        }
    }

    func testReportTemplatePresetsKeepVariablesEquivalentAcrossLanguages() throws {
        func variables(in template: String) throws -> Set<String> {
            let expression = try NSRegularExpression(pattern: #"\{\{[a-z_]+\}\}"#)
            let range = NSRange(template.startIndex..<template.endIndex, in: template)
            return Set(expression.matches(in: template, range: range).compactMap { match in
                Range(match.range, in: template).map { String(template[$0]) }
            })
        }

        for preset in ReportTemplatePreset.allCases {
            let englishDaily = preset.dailyTemplate(languageIdentifier: "en")
            let chineseDaily = preset.dailyTemplate(languageIdentifier: "zh-Hans")
            let englishWeekly = preset.weeklyTemplate(languageIdentifier: "en")
            let chineseWeekly = preset.weeklyTemplate(languageIdentifier: "zh-Hans")

            XCTAssertEqual(try variables(in: englishDaily), try variables(in: chineseDaily), preset.rawValue)
            XCTAssertEqual(try variables(in: englishWeekly), try variables(in: chineseWeekly), preset.rawValue)
            XCTAssertNotEqual(englishDaily, chineseDaily, preset.rawValue)
            XCTAssertNotEqual(englishWeekly, chineseWeekly, preset.rawValue)
            XCTAssertTrue(chineseDaily.contains("{{notes}}"), preset.rawValue)
            XCTAssertTrue(chineseWeekly.contains("{{notes}}"), preset.rawValue)
        }
    }

    func testReportTemplateConfigurationNeverReclassifiesCustomText() throws {
        let suiteName = "chronicle-tests-localized-template-source-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = ReportSettings.makeTestInstance(
            defaults: defaults,
            languageIdentifier: "zh-Hans"
        )
        XCTAssertTrue(settings.displayedDailyTemplate(languageIdentifier: "zh-Hans").contains("# 每日复盘"))
        XCTAssertTrue(settings.displayedWeeklyTemplate(languageIdentifier: "zh-Hans").contains("# 每周复盘"))
        XCTAssertNotNil(defaults.data(forKey: "reports.dailyTemplateConfiguration"))
        XCTAssertNotNil(defaults.data(forKey: "reports.weeklyTemplateConfiguration"))

        let exactEnglishPreset = ReportTemplatePreset.retrospective.dailyTemplate
        settings.setCustomDailyTemplate(exactEnglishPreset)
        settings.setCustomWeeklyTemplate("")

        let reloadedChinese = ReportSettings.makeTestInstance(
            defaults: defaults,
            languageIdentifier: "zh-Hans"
        )
        XCTAssertTrue(reloadedChinese.dailyTemplateIsCustom)
        XCTAssertTrue(reloadedChinese.weeklyTemplateIsCustom)
        XCTAssertEqual(
            reloadedChinese.displayedDailyTemplate(languageIdentifier: "zh-Hans"),
            exactEnglishPreset
        )
        XCTAssertEqual(reloadedChinese.displayedWeeklyTemplate(languageIdentifier: "en"), "")
        XCTAssertEqual(reloadedChinese.templateSnapshot(for: .weekly, languageIdentifier: "zh-Hans"), "")

        reloadedChinese.applyDailyPreset(.billing, languageIdentifier: "zh-Hans")
        XCTAssertFalse(reloadedChinese.dailyTemplateIsCustom)
        XCTAssertTrue(
            reloadedChinese.displayedDailyTemplate(languageIdentifier: "zh-Hans")
                .contains("# 每日标签活动")
        )
        XCTAssertTrue(
            reloadedChinese.displayedDailyTemplate(languageIdentifier: "en")
                .contains("# Daily Tagged Activity")
        )
    }

    func testCorruptReportTemplateConfigurationRecoversTextAsCustom() throws {
        let suiteName = "chronicle-tests-corrupt-template-source-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let exactEnglishPreset = ReportTemplatePreset.retrospective.dailyTemplate
        defaults.set(exactEnglishPreset, forKey: "reports.dailyTemplateText")
        defaults.set(Data("unsupported-schema".utf8), forKey: "reports.dailyTemplateConfiguration")

        let recovered = ReportSettings.makeTestInstance(
            defaults: defaults,
            languageIdentifier: "zh-Hans"
        )

        XCTAssertTrue(recovered.dailyTemplateIsCustom)
        XCTAssertEqual(
            recovered.displayedDailyTemplate(languageIdentifier: "zh-Hans"),
            exactEnglishPreset
        )

        let reloaded = ReportSettings.makeTestInstance(
            defaults: defaults,
            languageIdentifier: "zh-Hans"
        )
        XCTAssertTrue(reloaded.dailyTemplateIsCustom)
        XCTAssertEqual(reloaded.displayedDailyTemplate(languageIdentifier: "zh-Hans"), exactEnglishPreset)
    }

    func testLegacyShippedReportTemplatesMigrateWithoutRewritingCustomTemplates() {
        func replacing(_ template: String, _ replacements: [(String, String)]) -> String {
            replacements.reduce(template) { partial, replacement in
                partial.replacingOccurrences(of: replacement.0, with: replacement.1)
            }
        }

        let legacyDailyTemplates: [(String, ReportTemplatePreset)] = [
            (replacing(ReportTemplatePreset.retrospective.dailyTemplate, [
                ("## Longer Activity Blocks", "## Deep Work Blocks"),
                ("{{long_activity_blocks}}", "{{deep_work_blocks}}"),
                ("## Higher Switch-Frequency Periods", "## Switching Hotspots"),
                ("{{high_switch_frequency_periods}}", "{{peak_switch_slots}}")
            ]), .retrospective),
            (replacing(ReportTemplatePreset.burnout.dailyTemplate, [
                ("# Daily Activity Pattern", "# Burnout Check"),
                ("## Observed Time", "## Load Check"),
                ("- Sessions: {{sessions_count}}", "- Sessions: {{sessions_count}}\n- Notes: If switch hotspots dominate, reduce context switching tomorrow."),
                ("## Longer Activity Blocks", "## Deep Work Coverage"),
                ("{{long_activity_blocks}}", "{{deep_work_blocks}}"),
                ("## Higher Switch-Frequency Periods", "## Highest Switch Frequency Periods"),
                ("{{high_switch_frequency_periods}}", "{{peak_switch_slots}}")
            ]), .burnout),
            (replacing(ReportTemplatePreset.billing.dailyTemplate, [
                ("# Daily Tagged Activity", "# Billing Draft"),
                ("## Observed Timeline", "## Timeline (Evidence)"),
                ("## Observed Time", "## Work Summary"),
                ("- Active observed:", "- Billable window (active):"),
                ("## Activity by Tag (Session Count)", "## Time by Tag (Session Count)"),
                ("## Longer Activity Blocks", "## Deep Work Blocks"),
                ("{{long_activity_blocks}}", "{{deep_work_blocks}}"),
                ("## Higher Switch-Frequency Periods", "## Switching Hotspots"),
                ("{{high_switch_frequency_periods}}", "{{peak_switch_slots}}"),
                ("## Marker Sessions", "## Marker Sessions (Proof)"),
                ("## User Notes", "## Client/Invoice Notes")
            ]), .billing)
        ]
        for (legacyTemplate, preset) in legacyDailyTemplates {
            XCTAssertEqual(
                ReportTemplatePreset.migratingLegacyDailyTemplate(legacyTemplate),
                preset.dailyTemplate
            )
        }

        let legacyWeeklyTemplates: [(String, ReportTemplatePreset)] = [
            (replacing(ReportTemplatePreset.retrospective.weeklyTemplate, [
                ("## Longer Activity Blocks", "## Deep Work Blocks"),
                ("{{long_activity_blocks}}", "{{deep_work_blocks}}"),
                ("## Higher Switch-Frequency Periods", "## Switching Hotspots"),
                ("{{high_switch_frequency_periods}}", "{{peak_switch_slots}}")
            ]), .retrospective),
            (replacing(ReportTemplatePreset.burnout.weeklyTemplate, [
                ("# Weekly Activity Pattern", "# Weekly Burnout Check"),
                ("## Observed Time", "## Load Trend"),
                ("## Longer Activity Blocks", "## Deep Work Blocks (Top)"),
                ("{{long_activity_blocks}}", "{{deep_work_blocks}}"),
                ("## Higher Switch-Frequency Periods", "## Highest Switch Frequency Periods"),
                ("{{high_switch_frequency_periods}}", "{{peak_switch_slots}}")
            ]), .burnout),
            (replacing(ReportTemplatePreset.billing.weeklyTemplate, [
                ("# Weekly Tagged Activity", "# Weekly Billing Draft"),
                ("## Observed Time", "## Work Summary"),
                ("- Active observed:", "- Active (candidate billable):"),
                ("## Activity by Tag (Session Count)", "## Time by Tag (Session Count)"),
                ("## Longer Activity Blocks", "## Deep Work Blocks"),
                ("{{long_activity_blocks}}", "{{deep_work_blocks}}"),
                ("## Higher Switch-Frequency Periods", "## Switching Hotspots"),
                ("{{high_switch_frequency_periods}}", "{{peak_switch_slots}}"),
                ("## Marker Sessions", "## Marker Sessions (Proof)"),
                ("## User Notes", "## Notes for Client Report")
            ]), .billing)
        ]
        for (legacyTemplate, preset) in legacyWeeklyTemplates {
            XCTAssertEqual(
                ReportTemplatePreset.migratingLegacyWeeklyTemplate(legacyTemplate),
                preset.weeklyTemplate
            )
        }

        let suiteName = "chronicle-tests-template-migration-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defaults.set(legacyDailyTemplates[0].0, forKey: "reports.dailyTemplateText")
        defaults.set(legacyWeeklyTemplates[0].0, forKey: "reports.weeklyTemplateText")
        let migratedSettings = ReportSettings.makeTestInstance(defaults: defaults)
        XCTAssertEqual(migratedSettings.dailyTemplateText, ReportTemplatePreset.retrospective.dailyTemplate)
        XCTAssertEqual(migratedSettings.weeklyTemplateText, ReportTemplatePreset.retrospective.weeklyTemplate)
        XCTAssertEqual(
            defaults.string(forKey: "reports.dailyTemplateText"),
            ReportTemplatePreset.retrospective.dailyTemplate
        )
        XCTAssertEqual(
            defaults.string(forKey: "reports.weeklyTemplateText"),
            ReportTemplatePreset.retrospective.weeklyTemplate
        )

        let customTemplate = "# My explicit template\n{{notes}}"
        XCTAssertEqual(ReportTemplatePreset.migratingLegacyDailyTemplate(customTemplate), customTemplate)
        XCTAssertEqual(ReportTemplatePreset.migratingLegacyWeeklyTemplate(customTemplate), customTemplate)
    }

    func testEarliestShippedReportTemplateFixturesKeepTheirPresetProvenance() {
        let firstDailyDefault = """
        # Daily Report - {{date}}

        ## Summary
        - Total: {{total_time}}
        - Active: {{active_time}}
        - Idle: {{idle_time}}
        - Sessions: {{sessions_count}}

        ## Top Apps
        {{top_apps_table}}

        ## Top Tags
        {{top_tags_table}}

        ## Markers
        {{markers_list}}

        ## Marker Sessions
        {{marker_spans}}

        ## Timeline
        {{timeline_bullets}}

        ## Notes
        {{notes}}
        """
        let firstWeeklyDefault = """
        # Weekly Report - {{week_range}} ({{week_id}})

        ## Summary
        - Total: {{total_time}}
        - Active: {{active_time}}
        - Idle: {{idle_time}}

        ## Top Apps
        {{top_apps_table}}

        ## Top Tags
        {{top_tags_table}}

        ## Marker Highlights
        {{markers_list}}

        ## Marker Sessions
        {{marker_spans}}

        ## Notes
        {{notes}}
        """
        let firstBillingDaily = """
        # Billing Draft - {{date}}

        ## Work Summary
        - Billable window (active): {{active_time}}
        - Total observed: {{total_time}}
        - Sessions: {{sessions_count}}

        ## Time by Tag (Session Count)
        {{top_tags_session_table}}

        ## Switching Hotspots
        {{peak_switch_slots}}

        ## Tag Distribution
        {{top_tags_table}}

        ## Marker Sessions (Proof)
        {{marker_spans}}

        ## Timeline (Evidence)
        {{timeline_bullets}}

        ## Client/Invoice Notes
        {{notes}}
        """
        let firstBillingWeekly = """
        # Weekly Billing Draft - {{week_range}} ({{week_id}})

        ## Work Summary
        - Active (candidate billable): {{active_time}}
        - Total observed: {{total_time}}
        - Sessions: {{sessions_count}}

        ## Time by Tag (Session Count)
        {{top_tags_session_table}}

        ## Switching Hotspots
        {{peak_switch_slots}}

        ## Top Tags (Duration)
        {{top_tags_table}}

        ## Marker Sessions (Proof)
        {{marker_spans}}

        ## Notes for Client Report
        {{notes}}
        """

        XCTAssertEqual(ReportTemplatePreset.matchingDailyPreset(for: firstDailyDefault), .retrospective)
        XCTAssertEqual(ReportTemplatePreset.matchingWeeklyPreset(for: firstWeeklyDefault), .retrospective)
        XCTAssertEqual(ReportTemplatePreset.matchingDailyPreset(for: firstBillingDaily), .billing)
        XCTAssertEqual(ReportTemplatePreset.matchingWeeklyPreset(for: firstBillingWeekly), .billing)
        XCTAssertTrue(
            ReportTemplatePreset.localizedDailyTemplate(migrating: firstDailyDefault, to: "zh-Hans")
                .contains("# 每日复盘")
        )
        XCTAssertTrue(
            ReportTemplatePreset.localizedWeeklyTemplate(migrating: firstBillingWeekly, to: "zh-Hans")
                .contains("# 每周标签活动")
        )
    }

    func testCSVEscapeNeutralizesSpreadsheetFormulas() {
        XCTAssertEqual(ReportService.shared.csvEscape("=1+1"), "'=1+1")
        XCTAssertEqual(ReportService.shared.csvEscape("+SUM(A1:A2)"), "'+SUM(A1:A2)")
        XCTAssertEqual(ReportService.shared.csvEscape("-2+3"), "'-2+3")
        XCTAssertEqual(
            ReportService.shared.csvEscape("@IMPORTDATA(\"https://example.com\")"),
            "\"'@IMPORTDATA(\"\"https://example.com\"\")\""
        )
        XCTAssertEqual(ReportService.shared.csvEscape("  =1+1"), "'  =1+1")
        XCTAssertEqual(ReportService.shared.csvEscape("safe,value"), "\"safe,value\"")
    }

    func testMarkdownEscapeNeutralizesCapturedRemoteResourceMarkup() {
        let escaped = ReportService.escapeUntrustedMarkdownInline(
            "![probe](https://attacker.invalid/pixel) <img src=x> A|B\n# heading &copy;"
        )

        XCTAssertFalse(escaped.contains("![probe]("))
        XCTAssertFalse(escaped.contains("<img"))
        XCTAssertFalse(escaped.contains("\n"))
        XCTAssertTrue(escaped.contains("\\!\\[probe\\]"))
        XCTAssertTrue(escaped.contains("&lt;img src=x&gt;"))
        XCTAssertTrue(escaped.contains("A\\|B"))
        XCTAssertTrue(escaped.contains("\\# heading"))
        XCTAssertTrue(escaped.contains("&amp;copy;"))
    }

    func testSimplifiedChineseReportPreviewLocalizesGeneratedMarkdown() throws {
        let suiteName = "chronicle-tests-report-zh-hans-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = ReportSettings.makeTestInstance(
            defaults: defaults,
            languageIdentifier: "zh-Hans"
        )
        let database = makeTestDatabase("report-zh-hans")
        let calendar = Calendar.current
        let date = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2025, month: 1, day: 15, hour: 12))
        )
        let dayStart = calendar.startOfDay(for: date)
        let nine = Int64(
            try XCTUnwrap(calendar.date(byAdding: .hour, value: 9, to: dayStart))
                .timeIntervalSince1970
        )
        let fixtures: [(String, String, Int64, Int64, Bool)] = [
            ("Safari", "com.apple.Safari", nine, nine + 600, false),
            ("Xcode", "com.apple.dt.Xcode", nine + 600, nine + 1_200, false),
            ("Safari", "com.apple.Safari", nine + 1_200, nine + 1_800, false),
            ("Finder", "com.apple.finder", nine + 1_800, nine + 2_100, true)
        ]
        let inserted = fixtures.enumerated().map { index, fixture in
            let expectation = expectation(description: "insert localized report activity \(index)")
            database.insertActivity(
                start: fixture.2,
                end: fixture.3,
                appName: fixture.0,
                windowTitle: nil,
                isIdle: fixture.4,
                tagId: nil,
                bundleId: fixture.1
            ) { result in
                if case .failure(let error) = result {
                    XCTFail("Activity insert failed: \(error)")
                }
                expectation.fulfill()
            }
            return expectation
        }
        wait(for: inserted, timeout: 5)

        let reports = ReportService.makeTestInstance(
            database: database,
            settings: settings,
            allowedBundleIds: Set(fixtures.map { $0.1 }),
            languageIdentifier: "zh-Hans"
        )
        let dailyContent = try awaitResult("preview Simplified Chinese daily report") {
            reports.previewDailyReport(date: date, completion: $0)
        }.get()

        XCTAssertTrue(dailyContent.contains("# 每日复盘 - 2025-01-15"))
        XCTAssertTrue(dailyContent.contains("## 概览"))
        XCTAssertTrue(dailyContent.contains("| 应用 | 时长 | 活跃占比 |"))
        XCTAssertTrue(dailyContent.contains("| 标签 | 会话数 | 时长 |"))
        XCTAssertTrue(dailyContent.contains("- 无"))
        XCTAssertTrue(dailyContent.contains("(闲置)"))
        XCTAssertTrue(dailyContent.contains("次切换"))
        XCTAssertTrue(dailyContent.contains("分"))
        XCTAssertFalse(dailyContent.contains("_No data_"))
        XCTAssertFalse(dailyContent.contains("- None"))
        XCTAssertFalse(dailyContent.contains("(Idle)"))
        XCTAssertFalse(dailyContent.contains(" sessions"))
        XCTAssertFalse(dailyContent.contains(" switches"))
        XCTAssertFalse(dailyContent.contains("Apps:"))

        let weeklyContent = try awaitResult("preview Simplified Chinese weekly report") {
            reports.previewWeeklyReport(for: date, completion: $0)
        }.get()
        XCTAssertTrue(weeklyContent.contains("# 每周复盘"))
        XCTAssertTrue(weeklyContent.contains(" 至 "))
        XCTAssertFalse(weeklyContent.contains("# Weekly Review"))
    }

    func testReportExportsWriteDailyWeeklyAndSafeCSVFiles() throws {
        let suiteName = "chronicle-tests-report-files-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let exportFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("chronicle-tests-report-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: exportFolder, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: exportFolder)
        }

        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        try settings.updateDailyFolderBookmark(url: exportFolder)
        try settings.updateWeeklyFolderBookmark(url: exportFolder)
        try settings.updateCsvFolderBookmark(url: exportFolder)

        let database = makeTestDatabase("report-files")
        let calendar = Calendar.current
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 1, day: 15, hour: 12)))
        let dayStart = calendar.startOfDay(for: date)
        let activityStart = Int64(try XCTUnwrap(calendar.date(byAdding: .hour, value: 9, to: dayStart)).timeIntervalSince1970)
        let activityEnd = Int64(try XCTUnwrap(calendar.date(byAdding: .hour, value: 10, to: dayStart)).timeIntervalSince1970)

        let insertedActivity = expectation(description: "insert report activity")
        database.insertActivity(
            start: activityStart,
            end: activityEnd,
            appName: "Xcode",
            windowTitle: "![probe](https://attacker.invalid/pixel) <img src=x>",
            isIdle: false,
            tagId: nil,
            bundleId: "com.apple.dt.Xcode"
        ) { result in
            if case .failure(let error) = result { XCTFail("Activity insert failed: \(error)") }
            insertedActivity.fulfill()
        }

        let insertedMarker = expectation(description: "insert report marker")
        database.insertMarker(timestamp: activityStart + 60, text: "Release decision") { result in
            if case .failure(let error) = result { XCTFail("Marker insert failed: \(error)") }
            insertedMarker.fulfill()
        }
        wait(for: [insertedActivity, insertedMarker], timeout: 5)

        var openedFolderURLs: [URL] = []
        let reports = ReportService.makeTestInstance(
            database: database,
            settings: settings,
            allowedBundleIds: ["com.apple.dt.Xcode"],
            openWorkspaceURL: { url in
                openedFolderURLs.append(url)
                return true
            }
        )

        XCTAssertNoThrow(try reports.openDailyFolder().get())
        XCTAssertEqual(
            openedFolderURLs.map { $0.resolvingSymlinksInPath().path },
            [exportFolder.resolvingSymlinksInPath().path]
        )

        let rejectingFolderOpen = ReportService.makeTestInstance(
            database: database,
            settings: settings,
            openWorkspaceURL: { _ in false }
        )
        XCTAssertThrowsError(try rejectingFolderOpen.openDailyFolder().get()) { error in
            guard let reportError = error as? ReportError,
                  case .openFailed = reportError else {
                return XCTFail("Unexpected folder-open error: \(error)")
            }
        }

        let dailyExported = expectation(description: "daily report exported")
        var dailyResult: Result<ReportExportResult, Error>?
        reports.generateDailyReport(date: date, notes: "Ship v0.2.0") { result in
            dailyResult = result
            dailyExported.fulfill()
        }
        wait(for: [dailyExported], timeout: 5)
        let dailyURL = try XCTUnwrap(try dailyResult?.get().fileURL)
        let dailyContent = try String(contentsOf: dailyURL, encoding: .utf8)
        XCTAssertEqual(dailyURL.lastPathComponent, "2025-01-15-report.md")
        XCTAssertTrue(dailyContent.contains("chronicle:managed:start id=\"report-daily-2025-01-15\""))
        XCTAssertTrue(dailyContent.contains("Xcode"))
        XCTAssertTrue(dailyContent.contains("Release decision"))
        XCTAssertTrue(dailyContent.contains("Ship v0.2.0"))
        XCTAssertFalse(dailyContent.contains("![probe]("))
        XCTAssertFalse(dailyContent.contains("<img src=x>"))
        XCTAssertTrue(dailyContent.contains("&lt;img src=x&gt;"))

        let weeklyExported = expectation(description: "weekly report exported")
        var weeklyResult: Result<ReportExportResult, Error>?
        reports.generateWeeklyReport(for: date, notes: "Weekly release review") { result in
            weeklyResult = result
            weeklyExported.fulfill()
        }
        wait(for: [weeklyExported], timeout: 5)
        let weeklyURL = try XCTUnwrap(try weeklyResult?.get().fileURL)
        let weeklyContent = try String(contentsOf: weeklyURL, encoding: .utf8)
        XCTAssertTrue(weeklyContent.contains("Xcode"))
        XCTAssertTrue(weeklyContent.contains("Weekly release review"))

        let csvExported = expectation(description: "csv exported")
        var csvResult: Result<ReportExportResult, Error>?
        reports.exportCSV(
            range: .day(date),
            columns: [.appName, .windowTitle, .duration]
        ) { result in
            csvResult = result
            csvExported.fulfill()
        }
        wait(for: [csvExported], timeout: 5)
        let csvURL = try XCTUnwrap(try csvResult?.get().fileURL)
        let csvContent = try String(contentsOf: csvURL, encoding: .utf8)
        XCTAssertTrue(csvContent.contains("app_name,window_title,duration"))
        XCTAssertTrue(csvContent.contains("Xcode,![probe](https://attacker.invalid/pixel) <img src=x>,3600"))

        let reloadedSettings = ReportSettings.makeTestInstance(defaults: defaults)
        let expectedFolderPath = exportFolder.resolvingSymlinksInPath().path
        XCTAssertEqual(try reloadedSettings.resolveDailyFolderURL()?.resolvingSymlinksInPath().path, expectedFolderPath)
        XCTAssertEqual(try reloadedSettings.resolveWeeklyFolderURL()?.resolvingSymlinksInPath().path, expectedFolderPath)
        XCTAssertEqual(try reloadedSettings.resolveCsvFolderURL()?.resolvingSymlinksInPath().path, expectedFolderPath)
    }

    func testDefaultTemplatesMatchRetrospectivePreset() {
        XCTAssertEqual(ReportSettings.defaultDailyTemplate, ReportTemplatePreset.retrospective.dailyTemplate)
        XCTAssertEqual(ReportSettings.defaultWeeklyTemplate, ReportTemplatePreset.retrospective.weeklyTemplate)
    }

    func testCSVExportOwnershipStoreMatchesExactCommitProof() throws {
        let suiteName = "chronicle-tests-csv-ownership-exact-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("chronicle-tests-csv-ownership-exact-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let fileName = "2025-01-15.csv"
        let fileURL = directory.appendingPathComponent(fileName)
        let data = Data("app_name,duration\nChronicle,60\n".utf8)
        let writer = CoordinatedFileWriter()
        let proof = try writer.write(data, ifUnchanged: writer.newFileBaseline(at: fileURL))
        let baseline = try writer.baseline(at: fileURL)
        let destinationIdentifier = try CSVExportOwnershipStore.destinationIdentifier(for: directory)
        let store = CSVExportOwnershipStore(defaults: defaults)

        XCTAssertEqual(proof.url.standardizedFileURL, fileURL.standardizedFileURL)
        XCTAssertEqual(proof.fileIdentity, baseline.identity)
        XCTAssertEqual(proof.destinationIdentifier, destinationIdentifier)

        store.record(
            artifactKind: .activity,
            fileName: fileName,
            data: data,
            proof: proof,
            now: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let reloadedStore = CSVExportOwnershipStore(defaults: defaults)
        XCTAssertTrue(
            reloadedStore.matches(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                fileName: fileName,
                baseline: baseline
            )
        )
        XCTAssertEqual(
            reloadedStore.matchingFileNames(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                baseFileName: fileName
            ),
            [fileName]
        )
        XCTAssertFalse(
            reloadedStore.matches(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .timesheet,
                fileName: fileName,
                baseline: baseline
            )
        )
        XCTAssertFalse(
            reloadedStore.matches(
                destinationIdentifier: "\(destinationIdentifier)-other",
                artifactKind: .activity,
                fileName: fileName,
                baseline: baseline
            )
        )
        XCTAssertFalse(
            reloadedStore.matches(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                fileName: "other.csv",
                baseline: baseline
            )
        )

        let observedReceipt = try XCTUnwrap(
            reloadedStore.receipt(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                fileName: fileName
            )
        )
        let replacementData = Data("app_name,duration\nChronicle,120\n".utf8)
        let replacementProof = try writer.write(
            replacementData,
            ifUnchanged: baseline
        )
        reloadedStore.record(
            artifactKind: .activity,
            fileName: fileName,
            data: replacementData,
            proof: replacementProof,
            now: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let replacementBaseline = try writer.baseline(at: fileURL)

        XCTAssertFalse(reloadedStore.invalidateIfCurrent(observedReceipt))

        let currentReceipt = try XCTUnwrap(
            reloadedStore.receipt(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                fileName: fileName
            )
        )
        XCTAssertNotEqual(currentReceipt.id, observedReceipt.id)
        XCTAssertTrue(
            reloadedStore.matches(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                fileName: fileName,
                baseline: replacementBaseline
            )
        )
        XCTAssertTrue(reloadedStore.invalidateIfCurrent(currentReceipt))
        XCTAssertFalse(
            reloadedStore.matches(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                fileName: fileName,
                baseline: replacementBaseline
            )
        )
    }

    func testCSVExportOwnershipStoreRejectsByteIdenticalDifferentFileIdentity() throws {
        let suiteName = "chronicle-tests-csv-ownership-aba-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("chronicle-tests-csv-ownership-aba-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let fileName = "2025-01-15.csv"
        let fileURL = directory.appendingPathComponent(fileName)
        let data = Data("app_name,duration\nSame bytes,60\n".utf8)
        let writer = CoordinatedFileWriter()
        let originalProof = try writer.write(
            data,
            ifUnchanged: writer.newFileBaseline(at: fileURL)
        )
        let store = CSVExportOwnershipStore(defaults: defaults)
        store.record(
            artifactKind: .activity,
            fileName: fileName,
            data: data,
            proof: originalProof
        )

        let replacementProof = try writer.write(
            data,
            ifUnchanged: writer.baseline(at: fileURL)
        )
        let replacementBaseline = try writer.baseline(at: fileURL)
        let destinationIdentifier = try CSVExportOwnershipStore.destinationIdentifier(for: directory)

        XCTAssertEqual(replacementBaseline.originalData, data)
        XCTAssertEqual(replacementBaseline.identity, replacementProof.fileIdentity)
        XCTAssertNotEqual(replacementProof.fileIdentity, originalProof.fileIdentity)
        XCTAssertNotEqual(replacementProof.fileIdentity.inode, originalProof.fileIdentity.inode)
        XCTAssertFalse(
            store.matches(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                fileName: fileName,
                baseline: replacementBaseline
            )
        )
    }

    func testCSVExportOwnershipStoreRejectsEditedContent() throws {
        let suiteName = "chronicle-tests-csv-ownership-edited-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("chronicle-tests-csv-ownership-edited-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let fileName = "2025-01-15.csv"
        let fileURL = directory.appendingPathComponent(fileName)
        let originalData = Data("app_name,duration\nChronicle,60\n".utf8)
        let editedData = Data("app_name,duration\nUser edit,120\n".utf8)
        let writer = CoordinatedFileWriter()
        let proof = try writer.write(
            originalData,
            ifUnchanged: writer.newFileBaseline(at: fileURL)
        )
        let store = CSVExportOwnershipStore(defaults: defaults)
        store.record(
            artifactKind: .activity,
            fileName: fileName,
            data: originalData,
            proof: proof
        )

        let handle = try FileHandle(forWritingTo: fileURL)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: editedData)
        try handle.synchronize()

        let editedBaseline = try writer.baseline(at: fileURL)
        let destinationIdentifier = try CSVExportOwnershipStore.destinationIdentifier(for: directory)
        XCTAssertEqual(editedBaseline.originalData, editedData)
        XCTAssertEqual(editedBaseline.identity?.inode, proof.fileIdentity.inode)
        XCTAssertFalse(
            store.matches(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                fileName: fileName,
                baseline: editedBaseline
            )
        )
    }

    func testCSVExportOwnershipStoreTreatsCorruptDefaultsReceiptAsUnowned() throws {
        let suiteName = "chronicle-tests-csv-ownership-corrupt-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("chronicle-tests-csv-ownership-corrupt-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let fileName = "2025-01-15.csv"
        let fileURL = directory.appendingPathComponent(fileName)
        let data = Data("app_name,duration\nChronicle,60\n".utf8)
        let writer = CoordinatedFileWriter()
        let proof = try writer.write(data, ifUnchanged: writer.newFileBaseline(at: fileURL))
        let baseline = try writer.baseline(at: fileURL)
        let destinationIdentifier = try CSVExportOwnershipStore.destinationIdentifier(for: directory)
        let store = CSVExportOwnershipStore(defaults: defaults)
        store.record(
            artifactKind: .activity,
            fileName: fileName,
            data: data,
            proof: proof
        )
        XCTAssertTrue(
            store.matches(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                fileName: fileName,
                baseline: baseline
            )
        )

        let currentLedgerData = try XCTUnwrap(
            defaults.data(forKey: "reports.csvExportOwnershipReceipts")
        )
        var legacyLedger = try XCTUnwrap(
            JSONSerialization.jsonObject(with: currentLedgerData) as? [[String: Any]]
        )
        legacyLedger[0]["schemaVersion"] = 1
        legacyLedger[0].removeValue(forKey: "id")
        defaults.set(
            try JSONSerialization.data(withJSONObject: legacyLedger),
            forKey: "reports.csvExportOwnershipReceipts"
        )
        let legacyStore = CSVExportOwnershipStore(defaults: defaults)
        XCTAssertFalse(
            legacyStore.matches(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                fileName: fileName,
                baseline: baseline
            )
        )
        XCTAssertTrue(
            legacyStore.matchingFileNames(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                baseFileName: fileName
            ).isEmpty
        )

        defaults.set(
            Data("{not-a-valid-ownership-receipt".utf8),
            forKey: "reports.csvExportOwnershipReceipts"
        )
        let reloadedStore = CSVExportOwnershipStore(defaults: defaults)
        XCTAssertFalse(
            reloadedStore.matches(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                fileName: fileName,
                baseline: baseline
            )
        )
        XCTAssertTrue(
            reloadedStore.matchingFileNames(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                baseFileName: fileName
            ).isEmpty
        )
    }

    func testLegacyCSVOverwritePreferenceMigratesOnlyToReplaceOwnedIntent() throws {
        let suiteName = "chronicle-tests-csv-replace-owned-migration-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("chronicle-tests-csv-replace-owned-migration-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defaults.set(true, forKey: "reports.overwriteCsvExports")

        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        XCTAssertTrue(settings.replaceOwnedCsvExports)
        XCTAssertTrue(defaults.bool(forKey: "reports.overwriteCsvExports"))

        let fileName = "legacy.csv"
        let fileURL = directory.appendingPathComponent(fileName)
        let data = Data("app_name,duration\nLegacy,60\n".utf8)
        let writer = CoordinatedFileWriter()
        _ = try writer.write(data, ifUnchanged: writer.newFileBaseline(at: fileURL))
        let baseline = try writer.baseline(at: fileURL)
        let destinationIdentifier = try CSVExportOwnershipStore.destinationIdentifier(for: directory)

        XCTAssertFalse(
            settings.csvExportOwnershipStore.matches(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                fileName: fileName,
                baseline: baseline
            )
        )
        XCTAssertTrue(
            settings.csvExportOwnershipStore.matchingFileNames(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                baseFileName: fileName
            ).isEmpty
        )
    }

    func testReportSettingsPersistenceUsesExistingDefaultsKeys() throws {
        let suiteName = "chronicle-tests-report-settings-persistence-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(CSVExportDisposition.createdNewFile.rawValue, "created_new_file")
        XCTAssertEqual(CSVExportDisposition.updatedOwnedFile.rawValue, "updated_owned_file")
        XCTAssertEqual(CSVExportDisposition.savedNumberedCopy.rawValue, "saved_numbered_copy")

        settings.enableAutoDailyExport = true
        settings.enableAutoWeeklyExport = true
        settings.replaceOwnedCsvExports = true
        settings.lastDailyExportAt = 42
        settings.lastCsvExportAt = 84
        settings.lastDailyExportFileName = "daily-log.md"
        settings.lastCsvExportDisposition = .savedNumberedCopy
        settings.lastTimesheetExportDisposition = .updatedOwnedFile
        settings.lastCsvExportPreservedConflictingFiles = true
        settings.lastTimesheetExportPreservedConflictingFiles = true
        settings.lastDailyExportIsError = true
        defaults.set("Daily log saved: stale-language.md", forKey: "reports.lastDailyExportMessage")
        settings.lastAutoDailyAttemptAt = 21

        XCTAssertTrue(defaults.bool(forKey: "reports.enableAutoDailyExport"))
        XCTAssertTrue(defaults.bool(forKey: "reports.enableAutoWeeklyExport"))
        XCTAssertTrue(defaults.bool(forKey: "reports.overwriteCsvExports"))
        XCTAssertEqual(defaults.double(forKey: "reports.lastDailyExportAt"), 42)
        XCTAssertEqual(defaults.double(forKey: "reports.lastCsvExportAt"), 84)
        XCTAssertEqual(defaults.string(forKey: "reports.lastDailyExportFileName"), "daily-log.md")
        XCTAssertEqual(
            defaults.string(forKey: "reports.lastCsvExportDisposition"),
            CSVExportDisposition.savedNumberedCopy.rawValue
        )
        XCTAssertEqual(
            defaults.string(forKey: "reports.lastTimesheetExportDisposition"),
            CSVExportDisposition.updatedOwnedFile.rawValue
        )
        XCTAssertTrue(defaults.bool(forKey: "reports.lastCsvExportPreservedConflictingFiles"))
        XCTAssertTrue(
            defaults.bool(forKey: "reports.lastTimesheetExportPreservedConflictingFiles")
        )
        XCTAssertEqual(
            defaults.string(forKey: "reports.lastDailyExportMessage"),
            "Daily log saved: stale-language.md"
        )
        XCTAssertTrue(defaults.bool(forKey: "reports.lastDailyExportIsError"))
        XCTAssertEqual(defaults.double(forKey: "reports.lastAutoDailyAttemptAt"), 21)

        let sanitizedReload = ReportSettings.makeTestInstance(defaults: defaults)
        XCTAssertTrue(sanitizedReload.lastDailyExportIsError)
        XCTAssertNil(sanitizedReload.lastDailyExportFileName)
        XCTAssertNil(defaults.string(forKey: "reports.lastDailyExportFileName"))
        XCTAssertNil(defaults.string(forKey: "reports.lastDailyExportMessage"))
        XCTAssertEqual(sanitizedReload.lastCsvExportDisposition, .savedNumberedCopy)
        XCTAssertEqual(
            sanitizedReload.lastTimesheetExportDisposition,
            .updatedOwnedFile
        )
        XCTAssertTrue(sanitizedReload.lastCsvExportPreservedConflictingFiles)
        XCTAssertTrue(sanitizedReload.lastTimesheetExportPreservedConflictingFiles)
        defaults.set("future_disposition", forKey: "reports.lastCsvExportDisposition")
        let compatibilityReload = ReportSettings.makeTestInstance(defaults: defaults)
        XCTAssertNil(compatibilityReload.lastCsvExportDisposition)
        XCTAssertEqual(
            defaults.string(forKey: "reports.lastCsvExportDisposition"),
            "future_disposition"
        )
        compatibilityReload.recordExportSuccess(
            kind: .csv,
            fileName: "conflicted.csv",
            disposition: .updatedOwnedFile,
            preservedConflictingFiles: true,
            date: Date(timeIntervalSince1970: 100)
        )
        compatibilityReload.recordTimesheetExportSuccess(
            fileName: "timesheet-conflicted.csv",
            disposition: .updatedOwnedFile,
            preservedConflictingFiles: true,
            date: Date(timeIntervalSince1970: 101)
        )
        compatibilityReload.recordExportFailure(
            kind: .csv,
            date: Date(timeIntervalSince1970: 102)
        )
        compatibilityReload.recordTimesheetExportFailure(
            date: Date(timeIntervalSince1970: 103)
        )
        XCTAssertNil(compatibilityReload.lastCsvExportFileName)
        XCTAssertNil(compatibilityReload.lastCsvExportDisposition)
        XCTAssertFalse(compatibilityReload.lastCsvExportPreservedConflictingFiles)
        XCTAssertNil(compatibilityReload.lastTimesheetExportFileName)
        XCTAssertNil(compatibilityReload.lastTimesheetExportDisposition)
        XCTAssertFalse(compatibilityReload.lastTimesheetExportPreservedConflictingFiles)

        let bookmarkRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("chronicle-tests-stale-display-bookmark-\(UUID().uuidString)", isDirectory: true)
        let originalFolder = bookmarkRoot.appendingPathComponent("original", isDirectory: true)
        let movedFolder = bookmarkRoot.appendingPathComponent("moved", isDirectory: true)
        try FileManager.default.createDirectory(at: originalFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bookmarkRoot) }

        let staleBookmark = try originalFolder.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        try FileManager.default.moveItem(at: originalFolder, to: movedFolder)
        settings.dailyFolderBookmark = staleBookmark

        var publicationCount = 0
        let publication = settings.objectWillChange.sink { publicationCount += 1 }

        XCTAssertEqual(
            URL(fileURLWithPath: settings.dailyFolderDisplayPath).resolvingSymlinksInPath().path,
            movedFolder.resolvingSymlinksInPath().path
        )
        XCTAssertEqual(publicationCount, 0, "Rendering a display path must not publish observable changes.")
        XCTAssertEqual(settings.dailyFolderBookmark, staleBookmark)

        XCTAssertEqual(
            try settings.resolveDailyFolderURL()?.resolvingSymlinksInPath().path,
            movedFolder.resolvingSymlinksInPath().path
        )
        XCTAssertEqual(publicationCount, 1, "Imperative resolution should still refresh a stale bookmark.")
        XCTAssertNotEqual(settings.dailyFolderBookmark, staleBookmark)
        withExtendedLifetime(publication) {}
    }

    func testReportSettingsExportFolderReadinessRequiresCsvFolder() {
        let suiteName = "chronicle-tests-report-folder-readiness-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)

        XCTAssertEqual(settings.configuredExportFolderKinds, [])
        XCTAssertEqual(settings.missingExportFolderKinds, [.daily, .weekly, .csv])
        XCTAssertFalse(settings.allExportFoldersConfigured)

        settings.dailyFolderBookmark = Data([1])
        settings.weeklyFolderBookmark = Data([2])

        XCTAssertEqual(settings.configuredExportFolderKinds, [.daily, .weekly])
        XCTAssertEqual(settings.missingExportFolderKinds, [.csv])
        XCTAssertFalse(settings.allExportFoldersConfigured)

        settings.csvFolderBookmark = Data([3])

        XCTAssertEqual(settings.configuredExportFolderKinds, [.daily, .weekly, .csv])
        XCTAssertEqual(settings.missingExportFolderKinds, [])
        XCTAssertTrue(settings.allExportFoldersConfigured)

        defaults.removePersistentDomain(forName: suiteName)
    }

    func testReportSettingsExportSuccessHelpersHonorFailureStateAndFallbackTimestamps() {
        let suiteName = "chronicle-tests-report-export-success-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)

        let selectedDate = Date(timeIntervalSince1970: 1_800_000_000)
        let laterSameDay = selectedDate.addingTimeInterval(3_600)
        let differentDay = selectedDate.addingTimeInterval(9 * 86_400)

        settings.lastExportedDay = ReportService.dayKey(for: selectedDate)
        settings.lastDailyExportAt = laterSameDay.timeIntervalSince1970
        settings.lastDailyExportIsError = false
        XCTAssertTrue(settings.dailyExportSucceeded(for: selectedDate))

        settings.lastDailyExportIsError = true
        XCTAssertFalse(settings.dailyExportSucceeded(for: selectedDate))
        XCTAssertTrue(settings.dailyExportFailed(for: selectedDate))

        settings.lastDailyExportIsError = false
        settings.lastExportedDay = ReportService.dayKey(for: differentDay)
        XCTAssertFalse(settings.dailyExportSucceeded(for: selectedDate))
        XCTAssertFalse(settings.dailyExportFailed(for: selectedDate))

        settings.lastExportedDay = nil
        settings.lastDailyExportAt = laterSameDay.timeIntervalSince1970
        settings.lastDailyExportIsError = false
        XCTAssertTrue(settings.dailyExportSucceeded(for: selectedDate))

        settings.lastDailyExportIsError = true
        settings.lastDailyExportAt = differentDay.timeIntervalSince1970
        XCTAssertFalse(settings.dailyExportFailed(for: selectedDate))

        settings.lastExportedWeek = ReportService.weekKey(for: selectedDate)
        settings.lastWeeklyExportAt = laterSameDay.timeIntervalSince1970
        settings.lastWeeklyExportIsError = false
        XCTAssertTrue(settings.weeklyExportSucceeded(for: selectedDate))

        settings.lastWeeklyExportIsError = true
        XCTAssertFalse(settings.weeklyExportSucceeded(for: selectedDate))

        settings.lastWeeklyExportIsError = false
        settings.lastExportedWeek = nil
        settings.lastWeeklyExportAt = laterSameDay.timeIntervalSince1970
        XCTAssertTrue(settings.weeklyExportSucceeded(for: selectedDate))

        defaults.removePersistentDomain(forName: suiteName)
    }

    func testDailyLogMenuPresentationTracksExportState() {
        let suiteName = "chronicle-tests-daily-log-menu-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        let selectedDate = Date(timeIntervalSince1970: 1_800_000_000)
        let laterSameDay = selectedDate.addingTimeInterval(3_600)

        var presentation = DailyLogExportAction.presentation(settings: settings, now: selectedDate)
        XCTAssertEqual(presentation.titleKey, "menu.export_setup")
        XCTAssertEqual(presentation.symbolName, "folder.badge.plus")

        presentation = DailyLogExportAction.presentation(settings: settings, now: selectedDate, isRunning: true)
        XCTAssertEqual(presentation.titleKey, "menu.exporting")
        XCTAssertEqual(presentation.symbolName, "arrow.clockwise")

        settings.dailyFolderBookmark = Data([1])
        presentation = DailyLogExportAction.presentation(settings: settings, now: selectedDate)
        XCTAssertEqual(presentation.titleKey, "menu.export_now")
        XCTAssertEqual(presentation.symbolName, "doc.badge.plus")

        settings.lastDailyExportAt = laterSameDay.timeIntervalSince1970
        settings.lastDailyExportIsError = true
        presentation = DailyLogExportAction.presentation(settings: settings, now: selectedDate)
        XCTAssertEqual(presentation.titleKey, "menu.export_retry")
        XCTAssertEqual(presentation.symbolName, "exclamationmark.triangle")

        settings.lastDailyExportIsError = false
        settings.lastExportedDay = ReportService.dayKey(for: selectedDate)
        presentation = DailyLogExportAction.presentation(settings: settings, now: selectedDate)
        XCTAssertEqual(presentation.titleKey, "menu.export_saved_today")
        XCTAssertEqual(presentation.symbolName, "checkmark.seal")

        settings.lastExportedDay = ReportService.dayKey(for: selectedDate.addingTimeInterval(86_400))
        presentation = DailyLogExportAction.presentation(settings: settings, now: selectedDate)
        XCTAssertEqual(presentation.titleKey, "menu.export_now")
        XCTAssertEqual(presentation.symbolName, "doc.badge.plus")

        defaults.removePersistentDomain(forName: suiteName)
    }

    func testPopoverSummaryPresentationUsesTruthfulBoundaries() {
        XCTAssertEqual(
            PopoverTodayComparison.resolve(activeSeconds: 1_800, previousActiveSeconds: nil),
            .unavailable
        )
        XCTAssertEqual(
            PopoverTodayComparison.resolve(activeSeconds: 1_800, previousActiveSeconds: 0),
            .firstBaseline
        )
        XCTAssertEqual(
            PopoverTodayComparison.resolve(activeSeconds: 2_099, previousActiveSeconds: 1_800),
            .steady
        )
        XCTAssertEqual(
            PopoverTodayComparison.resolve(activeSeconds: 2_100, previousActiveSeconds: 1_800),
            .up(300)
        )
        XCTAssertEqual(
            PopoverTodayComparison.resolve(activeSeconds: 1_500, previousActiveSeconds: 1_800),
            .down(300)
        )

        XCTAssertEqual(PopoverDurationPresentation.resolve(-1), .zero)
        XCTAssertEqual(PopoverDurationPresentation.resolve(0), .zero)
        XCTAssertEqual(PopoverDurationPresentation.resolve(1), .lessThanMinute)
        XCTAssertEqual(PopoverDurationPresentation.resolve(59), .lessThanMinute)
        XCTAssertEqual(PopoverDurationPresentation.resolve(60), .minutes(1))
        XCTAssertEqual(PopoverDurationPresentation.resolve(3_599), .minutes(59))
        XCTAssertEqual(
            PopoverDurationPresentation.resolve(3_600),
            .hoursMinutes(hours: 1, minutes: 0)
        )
        XCTAssertEqual(
            PopoverDurationPresentation.resolve(3_660),
            .hoursMinutes(hours: 1, minutes: 1)
        )

        typealias Inbox = PopoverPendingReviewPresentation
        XCTAssertTrue(Inbox(sessions: -1, notes: 0).isEmpty)
        XCTAssertTrue(Inbox(sessions: 0, notes: 0).isEmpty)
        XCTAssertFalse(Inbox(sessions: 1, notes: 0).isEmpty)
        XCTAssertEqual(Inbox(sessions: 3, notes: 2), .sessions(3))
        let notes = Inbox(sessions: 0, notes: 2)
        XCTAssertFalse(notes.isEmpty)
        XCTAssertEqual(notes, .notes(2))
        XCTAssertEqual(notes.count, 2)
        XCTAssertEqual(notes.label, "popover.controller.pending_notes")
        XCTAssertEqual(Inbox(sessions: 0, notes: 0).label, "popover.controller.pending_count")

        XCTAssertEqual(
            PopoverDailyLogReceiptPresentation.resolve(
                hasFolderActionStatus: false,
                folderActionStatusIsError: false,
                fallbackStatusIsError: false
            ),
            .base
        )
        XCTAssertEqual(
            PopoverDailyLogReceiptPresentation.resolve(
                hasFolderActionStatus: true,
                folderActionStatusIsError: false,
                fallbackStatusIsError: true
            ),
            .success
        )
        XCTAssertEqual(
            PopoverDailyLogReceiptPresentation.resolve(
                hasFolderActionStatus: true,
                folderActionStatusIsError: true,
                fallbackStatusIsError: false
            ),
            .error
        )
        XCTAssertEqual(
            PopoverDailyLogReceiptPresentation.resolve(
                hasFolderActionStatus: false,
                folderActionStatusIsError: false,
                fallbackStatusIsError: true
            ),
            .error
        )
    }

    func testBatchUserTagOverrideUpdatesAndClears() {
        let db = makeTestDatabase("batch-override")

        let tagsExpectation = XCTestExpectation(description: "insert tags")
        var codingId: Int64 = 0
        db.insertTag(name: "Batch Coding", color: "#4A90E2") { result in
            if case .success(let id) = result {
                codingId = id
            }
            tagsExpectation.fulfill()
        }
        wait(for: [tagsExpectation], timeout: 5)
        XCTAssertGreaterThan(codingId, 0)

        let insertExpectation = XCTestExpectation(description: "insert activities")
        let insertGroup = DispatchGroup()
        var activityIds: [Int64] = []
        for index in 0..<3 {
            insertGroup.enter()
            db.insertActivity(
                start: Int64(12_000 + index * 100),
                end: Int64(12_050 + index * 100),
                appName: "Xcode",
                windowTitle: "Batch \(index)",
                isIdle: false,
                tagId: nil,
                bundleId: "com.apple.dt.Xcode"
            ) { result in
                if case .success(let id) = result {
                    activityIds.append(id)
                }
                insertGroup.leave()
            }
        }
        insertGroup.notify(queue: .main) {
            insertExpectation.fulfill()
        }
        wait(for: [insertExpectation], timeout: 5)
        XCTAssertEqual(activityIds.count, 3)

        let updatedToCoding = setUserTagOverrideBatch(db: db, activityIds: activityIds, tagId: codingId)
        XCTAssertEqual(updatedToCoding, 3)

        var rows = fetchActivities(db: db, rangeStart: 11_900, rangeEnd: 12_500)
        XCTAssertEqual(rows.count, 3)
        XCTAssertTrue(rows.allSatisfy { $0.userTagOverrideId == codingId })
        XCTAssertTrue(rows.allSatisfy { $0.effectiveTagId == codingId })

        let idsToClear = Array(activityIds.prefix(2))
        let cleared = setUserTagOverrideBatch(db: db, activityIds: idsToClear, tagId: nil)
        XCTAssertEqual(cleared, 2)

        rows = fetchActivities(db: db, rangeStart: 11_900, rangeEnd: 12_500)
        let clearedRows = rows.filter { idsToClear.contains($0.id) }
        XCTAssertEqual(clearedRows.count, 2)
        XCTAssertTrue(clearedRows.allSatisfy { $0.userTagOverrideId == nil })
        XCTAssertTrue(clearedRows.allSatisfy { $0.effectiveTagId == nil })

        let remainingRows = rows.filter { !idsToClear.contains($0.id) }
        XCTAssertEqual(remainingRows.count, 1)
        XCTAssertEqual(remainingRows.first?.userTagOverrideId, codingId)
        XCTAssertEqual(remainingRows.first?.effectiveTagId, codingId)
    }

    func testRuleSuggestionsFromManualOverrides() {
        let db = makeTestDatabase("rule-suggestions")

        let tagsExpectation = XCTestExpectation(description: "insert tags")
        var codingId: Int64 = 0
        var writingId: Int64 = 0
        db.insertTag(name: "Coding Test", color: "#4A90E2") { result in
            if case .success(let id) = result { codingId = id }
            db.insertTag(name: "Writing Test", color: "#D0021B") { result in
                if case .success(let id) = result { writingId = id }
                tagsExpectation.fulfill()
            }
        }
        wait(for: [tagsExpectation], timeout: 5)

        let insertExpectation = XCTestExpectation(description: "insert activities")
        let insertGroup = DispatchGroup()
        var activityIds: [Int64] = []
        for index in 0..<5 {
            insertGroup.enter()
            db.insertActivity(
                start: Int64(10_000 + index * 100),
                end: Int64(10_050 + index * 100),
                appName: "Xcode",
                windowTitle: "File \(index)",
                isIdle: false,
                tagId: nil,
                bundleId: "com.apple.dt.Xcode"
            ) { result in
                if case .success(let id) = result {
                    activityIds.append(id)
                }
                insertGroup.leave()
            }
        }
        insertGroup.notify(queue: .main) { insertExpectation.fulfill() }
        wait(for: [insertExpectation], timeout: 5)
        XCTAssertEqual(activityIds.count, 5)

        let overrideExpectation = XCTestExpectation(description: "set overrides")
        let overrideGroup = DispatchGroup()
        for (index, id) in activityIds.enumerated() {
            overrideGroup.enter()
            let tagId = index == 0 ? writingId : codingId
            db.setUserTagOverride(activityId: id, tagId: tagId) { _ in
                overrideGroup.leave()
            }
        }
        overrideGroup.notify(queue: .main) { overrideExpectation.fulfill() }
        wait(for: [overrideExpectation], timeout: 5)

        let suggestionExpectation = XCTestExpectation(description: "fetch suggestions")
        var suggestions: [RuleSuggestionRow] = []
        db.fetchRuleSuggestions(minSamples: 3, minConfidence: 0.6, limit: 10) { result in
            if case .success(let rows) = result {
                suggestions = rows
            }
            suggestionExpectation.fulfill()
        }
        wait(for: [suggestionExpectation], timeout: 5)

        let xcodeSuggestion = suggestions.first(where: { $0.bundleId == "com.apple.dt.Xcode" })
        XCTAssertNotNil(xcodeSuggestion)
        XCTAssertEqual(xcodeSuggestion?.tagId, codingId)
        XCTAssertEqual(xcodeSuggestion?.overrideCount, 4)
        XCTAssertEqual(xcodeSuggestion?.totalOverrides, 5)
        XCTAssertGreaterThanOrEqual(xcodeSuggestion?.confidence ?? 0, 0.8)
    }
}

private final class DashboardWindowCloseGuardTestDelegate: NSObject, NSWindowDelegate {
    var allowsClose = true
    private(set) var shouldCloseCallCount = 0

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        shouldCloseCallCount += 1
        return allowsClose
    }
}

final class DashboardWindowCloseGuardTests: XCTestCase {
    func testRequestCenterOwnsNavigationAndDeferredDismissalContinuations() {
        let registrationID = UUID()
        var requestedDestination: DashboardNavigationDestination?
        var capturedContinuation: DashboardDismissalContinuation?
        DashboardNavigationRequestCenter.shared.register(
            id: registrationID,
            navigationHandler: { requestedDestination = $0 },
            dismissalHandler: { continuation in
                capturedContinuation = continuation
                return .awaitingConfirmation
            }
        )
        defer {
            DashboardNavigationRequestCenter.shared.unregister(id: registrationID)
        }

        XCTAssertTrue(DashboardNavigationRequestCenter.shared.request(.timeline))
        XCTAssertEqual(requestedDestination?.persistedSectionRawValue, "timeline")

        var approvalCount = 0
        var cancellationCount = 0
        XCTAssertEqual(
            DashboardNavigationRequestCenter.shared.requestDismissal(
                DashboardDismissalContinuation(
                    approve: { approvalCount += 1 },
                    cancel: { cancellationCount += 1 }
                )
            ),
            .awaitingConfirmation
        )
        capturedContinuation?.approve()
        XCTAssertEqual(approvalCount, 1)
        XCTAssertEqual(cancellationCount, 0)

        DashboardNavigationRequestCenter.shared.unregister(id: registrationID)
        XCTAssertFalse(DashboardNavigationRequestCenter.shared.request(.notes))
        XCTAssertEqual(
            DashboardNavigationRequestCenter.shared.requestDismissal(
                DashboardDismissalContinuation(approve: {}, cancel: {})
            ),
            .allow
        )

        let preferencesRegistrationID = UUID()
        var preferencesDestination: PreferencesNavigationDestination?
        var preparesApplicationDeparture = false
        var preparedCancellationCount = 0
        var preferencesDismissalContinuation: DashboardDismissalContinuation?
        PreferencesNavigationRequestCenter.shared.register(
            id: preferencesRegistrationID,
            navigationHandler: { preferencesDestination = $0 },
            dismissalHandler: { continuation, preparesApplication in
                preferencesDismissalContinuation = continuation
                preparesApplicationDeparture = preparesApplication
                return .awaitingConfirmation
            },
            cancelPreparedDismissalHandler: {
                preparedCancellationCount += 1
            }
        )
        defer {
            PreferencesNavigationRequestCenter.shared.unregister(
                id: preferencesRegistrationID
            )
        }

        XCTAssertTrue(PreferencesNavigationRequestCenter.shared.request(.supportHealth))
        XCTAssertEqual(preferencesDestination?.persistedSectionRawValue, "support")
        XCTAssertEqual(
            PreferencesNavigationRequestCenter.shared.requestDismissal(
                DashboardDismissalContinuation(approve: {}, cancel: {}),
                preparesApplicationDeparture: true
            ),
            .awaitingConfirmation
        )
        XCTAssertTrue(preparesApplicationDeparture)
        preferencesDismissalContinuation?.approve()
        XCTAssertFalse(
            PreferencesNavigationRequestCenter.shared.consumeApprovedWindowClose(),
            "Application departure approval must not authorize a later window close."
        )

        XCTAssertEqual(
            PreferencesNavigationRequestCenter.shared.requestDismissal(
                DashboardDismissalContinuation(approve: {}, cancel: {})
            ),
            .awaitingConfirmation
        )
        preferencesDismissalContinuation?.approve()
        XCTAssertTrue(
            PreferencesNavigationRequestCenter.shared.consumeApprovedWindowClose(),
            "An approved programmatic close must bypass exactly one delegate re-entry."
        )
        XCTAssertFalse(PreferencesNavigationRequestCenter.shared.consumeApprovedWindowClose())
        PreferencesNavigationRequestCenter.shared.cancelPreparedDismissal()
        XCTAssertEqual(preparedCancellationCount, 1)
    }

    func testWindowCloseGuardForwardsAndDetachesWithoutReplacingNewerDelegate() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 320),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let downstream = DashboardWindowCloseGuardTestDelegate()
        window.delegate = downstream
        let token = DashboardWindowCloseGuardToken()
        token.attach(to: window)
        let installedProxy = window.delegate as AnyObject?

        token.attach(to: window)
        XCTAssertTrue((window.delegate as AnyObject?) === installedProxy)

        let registrationID = UUID()
        DashboardNavigationRequestCenter.shared.register(
            id: registrationID,
            navigationHandler: { _ in },
            dismissalHandler: { _ in .deny }
        )
        XCTAssertFalse(window.delegate?.windowShouldClose?(window) ?? true)
        XCTAssertEqual(downstream.shouldCloseCallCount, 0)

        DashboardNavigationRequestCenter.shared.unregister(id: registrationID)
        XCTAssertTrue(window.delegate?.windowShouldClose?(window) ?? false)
        XCTAssertEqual(downstream.shouldCloseCallCount, 1)

        token.detach()
        XCTAssertTrue((window.delegate as AnyObject?) === downstream)

        token.attach(to: window)
        let newerDelegate = DashboardWindowCloseGuardTestDelegate()
        window.delegate = newerDelegate
        token.detach()
        XCTAssertTrue((window.delegate as AnyObject?) === newerDelegate)
    }
}

final class ApplicationProtectedDepartureCoordinatorTests: XCTestCase {
    func testQuickMarkerCancellationStopsBeforeDashboardAndRestoresHiddenDraft() throws {
        let quickMarker = QuickMarkerProtectedDepartureCoordinator()
        var panelIsVisible = false
        quickMarker.registerPanelActions(
            isVisible: { panelIsVisible },
            present: { panelIsVisible = true },
            hide: { panelIsVisible = false }
        )
        quickMarker.updateDraft("unsaved quick note")
        var quickMarkerContinuation: DashboardDismissalContinuation?
        quickMarker.registerDismissalHandler {
            quickMarkerContinuation = $0
            return .awaitingConfirmation
        }

        var dashboardRequestCount = 0
        let coordinator = ApplicationProtectedDepartureCoordinator(
            quickMarkerCoordinator: quickMarker,
            dashboardDismissalRequest: { _ in
                dashboardRequestCount += 1
                return .allow
            }
        )
        var approvalCount = 0
        var cancellationCount = 0
        var blockCount = 0
        XCTAssertEqual(
            coordinator.requestDismissal(
                ApplicationProtectedDepartureContinuation(
                    approve: { approvalCount += 1 },
                    cancel: { cancellationCount += 1 },
                    block: { blockCount += 1 }
                )
            ),
            .awaitingConfirmation
        )
        XCTAssertTrue(panelIsVisible, "A hidden in-memory draft must be shown for confirmation.")

        try XCTUnwrap(quickMarkerContinuation).cancel()
        try XCTUnwrap(quickMarkerContinuation).approve()
        XCTAssertEqual(dashboardRequestCount, 0)
        XCTAssertEqual(approvalCount, 0)
        XCTAssertEqual(cancellationCount, 1)
        XCTAssertEqual(blockCount, 0)
        XCTAssertFalse(panelIsVisible)
        XCTAssertTrue(quickMarker.hasUnsavedDraft)
        XCTAssertTrue(quickMarker.allowsPresentation)
    }

    func testDashboardCancellationRollsBackPreparedEditorsAndIgnoresLateApproval() throws {
        let quickMarker = QuickMarkerProtectedDepartureCoordinator()
        var panelIsVisible = true
        quickMarker.registerPanelActions(
            isVisible: { panelIsVisible },
            present: { panelIsVisible = true },
            hide: { panelIsVisible = false }
        )
        quickMarker.updateDraft("draft survives a cancelled departure")
        var quickMarkerContinuation: DashboardDismissalContinuation?
        quickMarker.registerDismissalHandler {
            quickMarkerContinuation = $0
            return .awaitingConfirmation
        }
        var preferencesContinuation: DashboardDismissalContinuation?
        var preparedPreferencesCancellationCount = 0
        var dashboardContinuation: DashboardDismissalContinuation?
        let coordinator = ApplicationProtectedDepartureCoordinator(
            quickMarkerCoordinator: quickMarker,
            preferencesDismissalRequest: {
                preferencesContinuation = $0
                return .awaitingConfirmation
            },
            cancelPreparedPreferencesDismissal: {
                preparedPreferencesCancellationCount += 1
            },
            dashboardDismissalRequest: {
                dashboardContinuation = $0
                return .awaitingConfirmation
            }
        )
        var approvalCount = 0
        var cancellationCount = 0
        XCTAssertEqual(
            coordinator.requestDismissal(
                ApplicationProtectedDepartureContinuation(
                    approve: { approvalCount += 1 },
                    cancel: { cancellationCount += 1 },
                    block: { XCTFail("The deferred Dashboard request was not blocked.") }
                )
            ),
            .awaitingConfirmation
        )

        try XCTUnwrap(quickMarkerContinuation).approve()
        XCTAssertFalse(panelIsVisible)
        XCTAssertFalse(quickMarker.allowsPresentation)
        XCTAssertNil(dashboardContinuation)
        try XCTUnwrap(preferencesContinuation).approve()
        try XCTUnwrap(dashboardContinuation).cancel()
        try XCTUnwrap(dashboardContinuation).approve()

        XCTAssertEqual(approvalCount, 0)
        XCTAssertEqual(cancellationCount, 1)
        XCTAssertTrue(panelIsVisible)
        XCTAssertTrue(quickMarker.hasUnsavedDraft)
        XCTAssertTrue(quickMarker.allowsPresentation)
        XCTAssertEqual(preparedPreferencesCancellationCount, 1)

        let invalidatedQuickMarker = QuickMarkerProtectedDepartureCoordinator()
        var invalidatedDashboardContinuation: DashboardDismissalContinuation?
        var invalidatedPreferencesCancellationCount = 0
        let invalidatedCoordinator = ApplicationProtectedDepartureCoordinator(
            quickMarkerCoordinator: invalidatedQuickMarker,
            preferencesDismissalRequest: { _ in .allow },
            cancelPreparedPreferencesDismissal: {
                invalidatedPreferencesCancellationCount += 1
            },
            dashboardDismissalRequest: {
                invalidatedDashboardContinuation = $0
                return .awaitingConfirmation
            }
        )
        var invalidatedCallbackCount = 0
        XCTAssertEqual(
            invalidatedCoordinator.requestDismissal(
                ApplicationProtectedDepartureContinuation(
                    approve: { invalidatedCallbackCount += 1 },
                    cancel: { invalidatedCallbackCount += 1 },
                    block: { invalidatedCallbackCount += 1 }
                )
            ),
            .awaitingConfirmation
        )
        invalidatedQuickMarker.cancelPreparedDeparture()
        try XCTUnwrap(invalidatedDashboardContinuation).approve()
        XCTAssertEqual(invalidatedPreferencesCancellationCount, 1)
        XCTAssertEqual(invalidatedCallbackCount, 0, "A stale approval must not complete departure.")
    }

    func testApprovedDepartureCommitsQuickMarkerReservationAndBlocksReopening() {
        let quickMarker = QuickMarkerProtectedDepartureCoordinator()
        var panelIsVisible = true
        var presentationCount = 0
        var dashboardRequestCount = 0
        quickMarker.registerPanelActions(
            isVisible: { panelIsVisible },
            present: {
                presentationCount += 1
                panelIsVisible = true
            },
            hide: { panelIsVisible = false }
        )
        let coordinator = ApplicationProtectedDepartureCoordinator(
            quickMarkerCoordinator: quickMarker,
            dashboardDismissalRequest: { _ in
                dashboardRequestCount += 1
                return .allow
            }
        )

        XCTAssertEqual(
            coordinator.requestDismissal(
                ApplicationProtectedDepartureContinuation(
                    approve: { XCTFail("A synchronous allow is returned to the caller.") },
                    cancel: { XCTFail("The clean departure was not cancelled.") },
                    block: { XCTFail("The clean departure was not blocked.") }
                )
            ),
            .allow
        )
        quickMarker.cancelPreparedDeparture()

        XCTAssertEqual(
            coordinator.requestDismissal(
                ApplicationProtectedDepartureContinuation(
                    approve: { XCTFail("The retry also returns its synchronous allow.") },
                    cancel: { XCTFail("The committed authorization is reusable.") },
                    block: { XCTFail("The committed authorization is reusable.") }
                )
            ),
            .allow,
            "A failed destructive transition must be able to retry or Quit without reopening Quick Capture."
        )

        XCTAssertFalse(panelIsVisible)
        XCTAssertEqual(presentationCount, 0)
        XCTAssertEqual(dashboardRequestCount, 2)
        XCTAssertFalse(quickMarker.allowsPresentation)
    }
}

final class AppActivationCoordinatorTests: XCTestCase {
    func testStandardMainWindowQualificationExcludesPanelsAndUntitledWindows() {
        let standardWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 320),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let quickMarkerPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let untitledTransientWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        XCTAssertTrue(AppActivationCoordinator.isStandardMainWindow(standardWindow))
        XCTAssertFalse(AppActivationCoordinator.isStandardMainWindow(quickMarkerPanel))
        XCTAssertFalse(AppActivationCoordinator.isStandardMainWindow(untitledTransientWindow))
    }
}

final class ManagedMarkdownBlockWriterTests: XCTestCase {
    private let writer = ManagedMarkdownBlockWriter(blockID: "daily-2026-07-23")

    func testCreateDocumentEscapesExactManagedMarkersInsideContent() {
        let content = """
        A user note
        \(writer.startMarker)
        nested text
        \(writer.endMarker)
        """

        let document = writer.createDocument(content: content)

        XCTAssertEqual(document.components(separatedBy: writer.startMarker).count - 1, 1)
        XCTAssertEqual(document.components(separatedBy: writer.endMarker).count - 1, 1)
        XCTAssertTrue(document.contains("&lt;!-- chronicle:managed:start"))
        XCTAssertTrue(document.contains("&lt;!-- chronicle:managed:end"))
    }

    func testReplacementTouchesOnlyOneTopLevelExactBlock() throws {
        let existing = """
        User prefix
        ```markdown
        \(writer.startMarker)
        fenced example
        \(writer.endMarker)
        ```
        Inline example: \(writer.startMarker)
        \(writer.startMarker)
        stale Chronicle text
        \(writer.endMarker)
        User suffix
        """

        let updated = try writer.replacingManagedBlock(in: existing, content: "fresh Chronicle text")

        XCTAssertTrue(updated.contains("User prefix"))
        XCTAssertTrue(updated.contains("User suffix"))
        XCTAssertTrue(updated.contains("fenced example"))
        XCTAssertTrue(updated.contains("Inline example: \(writer.startMarker)"))
        XCTAssertFalse(updated.contains("stale Chronicle text"))
        XCTAssertTrue(updated.contains("fresh Chronicle text"))
    }

    func testMissingOrMalformedTopLevelDelimitersFailClosed() {
        let fencedOnly = """
        ```
        \(writer.startMarker)
        example
        \(writer.endMarker)
        ```
        """
        XCTAssertThrowsError(
            try writer.replacingManagedBlock(in: fencedOnly, content: "replacement")
        ) { error in
            XCTAssertEqual(
                error as? ManagedMarkdownBlockWriter.Error,
                .missingDelimiters(blockID: writer.blockID)
            )
        }

        let duplicated = """
        \(writer.startMarker)
        one
        \(writer.endMarker)
        \(writer.startMarker)
        two
        \(writer.endMarker)
        """
        XCTAssertThrowsError(
            try writer.replacingManagedBlock(in: duplicated, content: "replacement")
        ) { error in
            XCTAssertEqual(
                error as? ManagedMarkdownBlockWriter.Error,
                .malformedDelimiters(blockID: writer.blockID)
            )
        }
    }
}

final class LatestLoadStateTests: XCTestCase {
    private enum StubError: Error {
        case refreshFailed
    }

    func testNewestRequestWinsAndFailureRetainsLastSuccessfulValue() {
        var state = LatestValueLoadState<[Int]>(initialValue: [])

        let baselineToken = state.begin()
        XCTAssertTrue(state.complete(
            token: baselineToken,
            result: Result<[Int], StubError>.success([1, 2]),
            describeFailure: { _ in "failed" }
        ))
        XCTAssertEqual(state.value, [1, 2])
        XCTAssertTrue(state.hasSuccessfulValue)
        XCTAssertFalse(state.complete(
            token: baselineToken,
            result: Result<[Int], StubError>.success([7]),
            describeFailure: { _ in "failed" }
        ))
        XCTAssertEqual(state.value, [1, 2])

        let staleToken = state.begin()
        let newestToken = state.begin()
        XCTAssertFalse(state.complete(
            token: staleToken,
            result: Result<[Int], StubError>.success([99]),
            describeFailure: { _ in "failed" }
        ))
        XCTAssertEqual(state.value, [1, 2])
        XCTAssertTrue(state.isLoading)

        XCTAssertTrue(state.complete(
            token: newestToken,
            result: Result<[Int], StubError>.failure(.refreshFailed),
            describeFailure: { _ in "refresh failed" }
        ))
        XCTAssertEqual(state.value, [1, 2])
        XCTAssertFalse(state.isLoading)
        XCTAssertEqual(state.errorDescription, "refresh failed")
        XCTAssertTrue(state.hasSuccessfulValue)
    }

    func testLaterSuccessReplacesValueAndClearsStaleError() {
        var state = LatestValueLoadState(initialValue: "baseline")
        let failedToken = state.begin()
        XCTAssertTrue(state.complete(
            token: failedToken,
            result: Result<String, StubError>.failure(.refreshFailed),
            describeFailure: { _ in "refresh failed" }
        ))
        XCTAssertEqual(state.value, "baseline")
        XCTAssertEqual(state.errorDescription, "refresh failed")

        let successToken = state.begin()
        XCTAssertEqual(state.errorDescription, "refresh failed")
        XCTAssertTrue(state.complete(
            token: successToken,
            result: Result<String, StubError>.success("fresh"),
            describeFailure: { _ in "refresh failed" }
        ))
        XCTAssertEqual(state.value, "fresh")
        XCTAssertNil(state.errorDescription)
        XCTAssertTrue(state.hasSuccessfulValue)
    }

    func testCurrentTokenGateRejectsSupersededAndCompletedRequests() {
        var state = LatestValueLoadState(initialValue: "baseline")

        let staleToken = state.begin()
        XCTAssertTrue(state.isCurrent(token: staleToken))

        let newestToken = state.begin()
        XCTAssertFalse(state.isCurrent(token: staleToken))
        XCTAssertTrue(state.isCurrent(token: newestToken))

        XCTAssertTrue(state.complete(
            token: newestToken,
            result: Result<String, StubError>.success("fresh"),
            describeFailure: { _ in "failed" }
        ))
        XCTAssertFalse(state.isCurrent(token: newestToken))
    }

    func testPartialLoadFailurePreservesOnlyFailedSection() {
        let successfulSection = PartialLoadResult<[Int]>.success([3, 4])
        let failedSection = PartialLoadResult<[Int]>.failure("offline")

        XCTAssertEqual(successfulSection.resolving(preserving: [1, 2]), [3, 4])
        XCTAssertEqual(failedSection.resolving(preserving: [1, 2]), [1, 2])
        XCTAssertTrue(successfulSection.didSucceed)
        XCTAssertFalse(failedSection.didSucceed)
        XCTAssertNil(successfulSection.errorDescription)
        XCTAssertEqual(failedSection.errorDescription, "offline")
    }
}

final class TaggingComposerSubmissionStateTests: XCTestCase {
    func testCompletionClearsOnlyItsOwnCategoryOrRuleDraftAndKeepsOneSubmissionInFlight() throws {
        var state = TaggingComposerSubmissionState()
        let categoryID = UUID(uuidString: "00000000-0000-0000-0000-000000000601")!
        let ruleID = UUID(uuidString: "00000000-0000-0000-0000-000000000602")!
        let retryID = UUID(uuidString: "00000000-0000-0000-0000-000000000603")!

        let category = try XCTUnwrap(state.begin(
            draft: TaggingComposerDraft(text: "Client", colorHex: "#123456"),
            id: categoryID
        ))
        XCTAssertTrue(state.isSubmitting)
        XCTAssertNil(state.begin(draft: TaggingComposerDraft(text: "Duplicate"), id: retryID))
        XCTAssertEqual(
            state.finish(
                ticket: category,
                currentDraft: TaggingComposerDraft(text: "Client", colorHex: "#654321")
            ),
            false
        )
        XCTAssertFalse(state.isSubmitting)

        let rule = try XCTUnwrap(state.begin(
            draft: TaggingComposerDraft(text: "  Focus tools  "),
            id: ruleID
        ))
        XCTAssertNil(
            state.finish(
                ticket: category,
                currentDraft: TaggingComposerDraft(text: "Focus tools")
            )
        )
        XCTAssertTrue(state.isSubmitting)
        XCTAssertFalse(state.fail(ticket: category))
        XCTAssertEqual(
            state.finish(
                ticket: rule,
                currentDraft: TaggingComposerDraft(text: "Focus tools\n")
            ),
            true
        )
        XCTAssertFalse(state.isSubmitting)

        let retry = try XCTUnwrap(state.begin(
            draft: TaggingComposerDraft(text: "Retry"),
            id: retryID
        ))
        XCTAssertTrue(state.fail(ticket: retry))
        XCTAssertFalse(state.isSubmitting)
    }
}

final class NotesLibrarySaveStateTests: XCTestCase {
    func testDraftProtectionTreatsWhitespaceAsCleanAndSavingAsBusy() {
        XCTAssertEqual(
            NotesLibraryDraftProtection.resolve(draftText: "", isSaving: false),
            .clean
        )
        XCTAssertEqual(
            NotesLibraryDraftProtection.resolve(draftText: "  \n", isSaving: false),
            .clean
        )

        let draft = NotesLibraryDraftProtection.resolve(
            draftText: "Decision",
            isSaving: false
        )
        XCTAssertTrue(draft.hasUnsavedChanges)
        XCTAssertFalse(draft.isBusy)
        XCTAssertEqual(
            DashboardDepartureGate.decision(isLeaving: true, protection: draft),
            .confirmDiscard
        )

        let saving = NotesLibraryDraftProtection.resolve(
            draftText: "Decision",
            isSaving: true
        )
        XCTAssertTrue(saving.hasUnsavedChanges)
        XCTAssertTrue(saving.isBusy)
        XCTAssertEqual(
            DashboardDepartureGate.decision(isLeaving: true, protection: saving),
            .waitUntilIdle
        )

        let editor = NotesLibraryDraftProtection.resolve(
            draftText: "",
            isSaving: false,
            hasPresentedEditor: true,
            isEditing: false
        )
        XCTAssertFalse(editor.hasUnsavedChanges)
        XCTAssertTrue(editor.hasPresentedEditor)
        XCTAssertFalse(editor.isBusy)
        XCTAssertEqual(
            DashboardDepartureGate.decision(isLeaving: true, protection: editor),
            .stayInPresentedEditor
        )

        let updating = NotesLibraryDraftProtection.resolve(
            draftText: "",
            isSaving: false,
            hasPresentedEditor: true,
            isEditing: true
        )
        XCTAssertTrue(updating.hasPresentedEditor)
        XCTAssertTrue(updating.isBusy)
        XCTAssertEqual(
            DashboardDepartureGate.decision(isLeaving: true, protection: updating),
            .waitUntilIdle
        )
    }

    func testCompletionClearsOnlyItsOwnDraftAndCannotUnlockANewerSave() throws {
        var state = NotesLibrarySaveState()
        let firstID = UUID(uuidString: "00000000-0000-0000-0000-000000000401")!
        let secondID = UUID(uuidString: "00000000-0000-0000-0000-000000000402")!
        let duplicateID = UUID(uuidString: "00000000-0000-0000-0000-000000000403")!

        let first = try XCTUnwrap(state.begin(text: "First note", id: firstID))
        XCTAssertTrue(state.isSaving)
        XCTAssertNil(state.begin(text: "Duplicate", id: duplicateID))
        XCTAssertEqual(state.finish(ticket: first, currentDraft: "Second note"), false)
        XCTAssertFalse(state.isSaving)

        let second = try XCTUnwrap(state.begin(text: "Second note", id: secondID))
        XCTAssertNil(state.finish(ticket: first, currentDraft: "Second note"))
        XCTAssertTrue(state.isSaving)
        XCTAssertFalse(state.fail(ticket: first))
        XCTAssertTrue(state.isSaving)
        XCTAssertEqual(state.finish(ticket: second, currentDraft: "  Second note\n"), true)
        XCTAssertFalse(state.isSaving)

        let retry = try XCTUnwrap(state.begin(text: "Retry", id: duplicateID))
        XCTAssertTrue(state.fail(ticket: retry))
        XCTAssertFalse(state.isSaving)
    }
}

final class ReportNotesDraftProtectionTests: XCTestCase {
    func testReportNotesDraftProtectionCombinesDraftsEditorsAndOperations() {
        XCTAssertEqual(
            ReportNotesDraftProtection.resolve(
                dailyNotes: " \n",
                weeklyNotes: "\t"
            ),
            .clean
        )

        let dailyDraft = ReportNotesDraftProtection.resolve(
            dailyNotes: "Decision and follow-up",
            weeklyNotes: ""
        )
        XCTAssertTrue(dailyDraft.hasUnsavedChanges)
        XCTAssertEqual(
            DashboardDepartureGate.decision(isLeaving: true, protection: dailyDraft),
            .confirmDiscard
        )

        let presentedEditor = ReportNotesDraftProtection.resolve(
            dailyNotes: "",
            weeklyNotes: "Weekly reflection",
            workspaceProtection: DashboardDepartureProtection(
                hasUnsavedChanges: false,
                hasPresentedEditor: true,
                isBusy: false
            )
        )
        XCTAssertTrue(presentedEditor.hasUnsavedChanges)
        XCTAssertTrue(presentedEditor.hasPresentedEditor)
        XCTAssertEqual(
            DashboardDepartureGate.decision(isLeaving: true, protection: presentedEditor),
            .stayInPresentedEditor
        )

        let exporting = ReportNotesDraftProtection.resolve(
            dailyNotes: "Decision",
            weeklyNotes: "",
            snapshotOperationIsRunning: true
        )
        XCTAssertTrue(exporting.isBusy)
        XCTAssertEqual(
            DashboardDepartureGate.decision(isLeaving: true, protection: exporting),
            .waitUntilIdle
        )
    }
}

final class ReviewSnapshotOperationStateTests: XCTestCase {
    func testExportAndEvidenceDeletionAreMutuallyExclusiveAndCompletionOwned() throws {
        var state = ReviewSnapshotOperationState()
        let deleteID = UUID(uuidString: "00000000-0000-0000-0000-000000000501")!
        let exportID = UUID(uuidString: "00000000-0000-0000-0000-000000000502")!

        let deletion = try XCTUnwrap(state.begin(
            snapshotID: 41,
            kind: .deleteEvidence,
            id: deleteID
        ))
        XCTAssertTrue(state.isRunning)
        XCTAssertNil(state.begin(snapshotID: 41, kind: .export, id: exportID))

        let unrelated = ReviewSnapshotOperationTicket(
            id: exportID,
            snapshotID: 41,
            kind: .export
        )
        XCTAssertFalse(state.finish(ticket: unrelated))
        XCTAssertTrue(state.isRunning)
        XCTAssertTrue(state.finish(ticket: deletion))
        XCTAssertFalse(state.isRunning)

        let export = try XCTUnwrap(state.begin(snapshotID: 41, kind: .export, id: exportID))
        XCTAssertEqual(state.activeTicket, export)
        XCTAssertFalse(state.finish(ticket: deletion))
        XCTAssertTrue(state.finish(ticket: export))
        XCTAssertFalse(state.isRunning)
    }
}

final class TaggingWizardInteractionGateTests: XCTestCase {
    func testReloadAndApplyBothBlockDraftMutationAndDuplicateOperations() {
        let idle = TaggingWizardInteractionGate(isLoading: false, isApplying: false)
        XCTAssertTrue(idle.allowsDraftMutation)
        XCTAssertTrue(idle.allowsOperationStart)

        let reloading = TaggingWizardInteractionGate(isLoading: true, isApplying: false)
        XCTAssertFalse(reloading.allowsDraftMutation)
        XCTAssertFalse(reloading.allowsOperationStart)

        let applying = TaggingWizardInteractionGate(isLoading: false, isApplying: true)
        XCTAssertFalse(applying.allowsDraftMutation)
        XCTAssertFalse(applying.allowsOperationStart)

        let invalidDoubleBusy = TaggingWizardInteractionGate(isLoading: true, isApplying: true)
        XCTAssertFalse(invalidDoubleBusy.allowsDraftMutation)
        XCTAssertFalse(invalidDoubleBusy.allowsOperationStart)
    }
}

final class AppMappingEditStateTests: XCTestCase {
    func testFailedEditsRollbackOnlyTheirVisibleIntentAndFieldsAreSingleFlight() throws {
        var state = AppMappingEditState()
        XCTAssertFalse(state.hasPendingUpdates)

        let tagTicket = try XCTUnwrap(state.beginTagUpdate(
            mappingID: 41,
            previousValue: 7,
            requestedValue: 8
        ))
        XCTAssertTrue(state.isTagUpdatePending(for: 41))
        XCTAssertTrue(state.hasPendingUpdates)
        XCTAssertNil(state.beginTagUpdate(
            mappingID: 41,
            previousValue: 8,
            requestedValue: 9
        ))

        // A category write and a mode write are independent, but each field is single-flight.
        let modeTicket = try XCTUnwrap(state.beginModeUpdate(
            mappingID: 41,
            previousValue: .auto,
            requestedValue: .manualOnly
        ))
        XCTAssertTrue(state.isModeUpdatePending(for: 41))
        XCTAssertNil(state.beginModeUpdate(
            mappingID: 41,
            previousValue: .manualOnly,
            requestedValue: .mappingOnly
        ))

        XCTAssertEqual(
            tagTicket.resolvedVisibleValue(afterSucceeded: false, currentValue: 8),
            7
        )
        XCTAssertEqual(
            tagTicket.resolvedVisibleValue(afterSucceeded: false, currentValue: 9),
            9,
            "An old failure must not overwrite a newer visible value."
        )
        XCTAssertEqual(
            modeTicket.resolvedVisibleValue(afterSucceeded: false, currentValue: .manualOnly),
            .auto
        )
        XCTAssertEqual(
            modeTicket.resolvedVisibleValue(afterSucceeded: true, currentValue: .manualOnly),
            .manualOnly
        )

        let unrelatedTagTicket = AppMappingTagUpdateTicket(
            mappingID: 41,
            requestID: UUID(),
            previousValue: 7,
            requestedValue: 8
        )
        XCTAssertFalse(state.finishTagUpdate(unrelatedTagTicket))
        XCTAssertTrue(state.isTagUpdatePending(for: 41))
        XCTAssertTrue(state.finishTagUpdate(tagTicket))
        XCTAssertFalse(state.isTagUpdatePending(for: 41))
        XCTAssertTrue(state.hasPendingUpdates, "The independent mode write is still in flight.")

        XCTAssertTrue(state.finishModeUpdate(modeTicket))
        XCTAssertFalse(state.isModeUpdatePending(for: 41))
        XCTAssertFalse(state.hasPendingUpdates)
        XCTAssertNotNil(state.beginTagUpdate(
            mappingID: 41,
            previousValue: 7,
            requestedValue: 9
        ))
    }
}
