//
//  ChronicleApp.swift
//  Chronicle
//
//  Created by 冯一航 on 2026/1/13.
//

import Combine
import SwiftUI

@MainActor
final class ArchiveStartupCoordinator: ObservableObject {
    static let shared = ArchiveStartupCoordinator()

    @Published private(set) var appState: AppState?
    @Published private(set) var languageManager: AppLanguageManager?
    @Published private(set) var failure: ArchiveStartupFailure?
    private(set) var disposition: ArchiveStartupDisposition?

    private var activeAttemptID: UUID?
    private var attemptCount = 0

    var permitsLocalStateInitialization: Bool {
        disposition?.permitsLocalStateInitialization == true
    }

    func prepare(completion: @escaping (ArchiveStartupDisposition) -> Void) {
        if let disposition, disposition != .blocked {
            completion(disposition)
            return
        }
        guard activeAttemptID == nil else { return }

        let attemptID = UUID()
        if attemptCount < Int.max {
            attemptCount += 1
        }
        let attemptNumber = attemptCount
        activeAttemptID = attemptID
        disposition = nil
        guard let criticalOperation = ArchiveCriticalOperationCoordinator.shared.begin(
            .archiveStartup
        ) else {
            finish(
                attemptID: attemptID,
                disposition: .blocked,
                failure: makeFailure(
                    stage: .criticalOperationUnavailable,
                    attemptNumber: attemptNumber
                ),
                criticalOperation: nil,
                completion: completion
            )
            return
        }

        #if DEBUG
        if AppRuntime.hasInvalidUITestRuntimeFixtureRequest {
            // Fail closed before observing Keychain or filesystem state. The UI test then sees
            // the normal blocked-startup surface instead of silently falling back to a fake-ready
            // launch or touching the user's production archive.
            finish(
                attemptID: attemptID,
                disposition: .blocked,
                failure: makeFailure(
                    stage: .invalidTestFixture,
                    attemptNumber: attemptNumber
                ),
                criticalOperation: criticalOperation,
                completion: completion
            )
            return
        }
        #endif

        if AppRuntime.bypassesArchiveStartupPreparation {
            finish(
                attemptID: attemptID,
                disposition: .ready,
                failure: nil,
                criticalOperation: criticalOperation,
                completion: completion
            )
            return
        }

        #if DEBUG
        if AppRuntime.usesProductionLikeRuntimeFixture {
            // The production-like UI gate keeps the archive in its validated isolated root and
            // never reads Chronicle's production Keychain. A nil stable marker is the clean-start
            // observation; DatabaseService still performs the real lifecycle lock, recovery,
            // SQLCipher open, schema, and marker-consistency preparation before Defaults unlock.
            prepareArchive(
                attemptID: attemptID,
                attemptNumber: attemptNumber,
                markerData: nil,
                criticalOperation: criticalOperation,
                completion: completion
            )
            return
        }
        #endif

        // The filesystem-independent Keychain marker remains the first production storage
        // observation. Only its successful result permits DatabaseService construction.
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let markerData = try KeychainArchiveWipeControlStore.shared
                    .loadArchiveWipeMarker()
                DispatchQueue.main.async { [weak self] in
                    self?.prepareArchive(
                        attemptID: attemptID,
                        attemptNumber: attemptNumber,
                        markerData: markerData,
                        criticalOperation: criticalOperation,
                        completion: completion
                    )
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.finish(
                        attemptID: attemptID,
                        disposition: .blocked,
                        failure: self?.makeFailure(
                            stage: .wipeMarkerUnavailable,
                            attemptNumber: attemptNumber
                        ),
                        criticalOperation: criticalOperation,
                        completion: completion
                    )
                }
            }
        }
    }

    private func prepareArchive(
        attemptID: UUID,
        attemptNumber: Int,
        markerData: Data?,
        criticalOperation: ArchiveCriticalOperationCoordinator.Lease,
        completion: @escaping (ArchiveStartupDisposition) -> Void
    ) {
        guard activeAttemptID == attemptID else {
            criticalOperation.finish()
            return
        }
        DatabaseService.shared.prepareArchiveForLocalStateInitialization(
            stableMarkerData: markerData
        ) { [weak self] result in
            guard let self else {
                criticalOperation.finish()
                return
            }
            let resolvedDisposition: ArchiveStartupDisposition
            let resolvedFailure: ArchiveStartupFailure?
            switch result {
            case .success(.ready):
                resolvedDisposition = .ready
                resolvedFailure = nil
            case .success(.interruptedWipeCompleted):
                resolvedDisposition = .interruptedWipeCompleted
                resolvedFailure = nil
            case .failure(let preparationFailure):
                resolvedDisposition = .blocked
                resolvedFailure = self.makeFailure(
                    stage: .archivePreparationFailed,
                    attemptNumber: attemptNumber,
                    portableArchiveRecoveryOffered:
                        preparationFailure.portableArchiveRecoveryOffered
                )
            }
            self.finish(
                attemptID: attemptID,
                disposition: resolvedDisposition,
                failure: resolvedFailure,
                criticalOperation: criticalOperation,
                completion: completion
            )
        }
    }

    private func finish(
        attemptID: UUID,
        disposition: ArchiveStartupDisposition,
        failure: ArchiveStartupFailure?,
        criticalOperation: ArchiveCriticalOperationCoordinator.Lease?,
        completion: @escaping (ArchiveStartupDisposition) -> Void
    ) {
        guard activeAttemptID == attemptID else {
            criticalOperation?.finish()
            return
        }
        activeAttemptID = nil

        if disposition.permitsLocalStateInitialization {
            AppRuntime.authorizeLocalStateInitialization()
            let resolvedAppState = AppState.shared
            let resolvedLanguageManager = AppLanguageManager.shared
            AppRuntime.activateDefaultsBackedRuntimeAccess()
            appState = resolvedAppState
            languageManager = resolvedLanguageManager
        }
        self.disposition = disposition
        self.failure = disposition == .blocked ? failure : nil

        criticalOperation?.finish(
            requiresUnconditionalTermination: disposition == .interruptedWipeCompleted
        )
        completion(disposition)
    }

    private func makeFailure(
        stage: ArchiveStartupFailureStage,
        attemptNumber: Int,
        portableArchiveRecoveryOffered: Bool = false
    ) -> ArchiveStartupFailure {
        ArchiveStartupFailure(
            stage: stage,
            attemptNumber: attemptNumber,
            occurredAt: Date(),
            portableArchiveRecoveryOffered: portableArchiveRecoveryOffered
        )
    }
}

private struct ArchiveStartupProtectedRoot<Content: View>: View {
    @ObservedObject var archiveStartupCoordinator: ArchiveStartupCoordinator
    private let content: () -> Content

    init(
        archiveStartupCoordinator: ArchiveStartupCoordinator,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.archiveStartupCoordinator = archiveStartupCoordinator
        self.content = content
    }

    @ViewBuilder
    var body: some View {
        if let appState = archiveStartupCoordinator.appState,
           let languageManager = archiveStartupCoordinator.languageManager {
            content()
                .environmentObject(appState)
                .environmentObject(languageManager)
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(width: 180, height: 96)
        }
    }
}

private extension Scene {
    /// Only the router knows whether this launch needs Welcome, a recovery
    /// surface, or just the menu bar. Keep macOS 14's AppKit delegate fallback.
    func openedByChronicle() -> some Scene {
        // SceneBuilder has no if/else overload. Its availability wrapper lets
        // both branches return the same scene type without duplicating a window.
        if #available(macOS 15.0, *) {
            return SceneBuilder.buildOptional(
                SceneBuilder.buildLimitedAvailability(self.defaultLaunchBehavior(.suppressed))
            )
        }
        return SceneBuilder.buildOptional(SceneBuilder.buildLimitedAvailability(self))
    }
}

@main
struct ChronicleApp: App {
    // This process-local coordinator has no storage dependency. AppDelegate starts its
    // Keychain-first preparation only after duplicate-instance election has completed.
    @ObservedObject private var archiveStartupCoordinator = ArchiveStartupCoordinator.shared
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Dashboard", id: AppWindowSceneID.dashboard) {
            ArchiveStartupProtectedRoot(
                archiveStartupCoordinator: archiveStartupCoordinator
            ) {
                DashboardWindowSceneRoot()
            }
        }
        .defaultSize(
            width: AppWindowMetrics.dashboardDefault.width,
            height: AppWindowMetrics.dashboardDefault.height
        )
        .openedByChronicle()
        .commands {
            AppWindowRouterCommands(
                archiveStartupCoordinator: archiveStartupCoordinator
            )
        }

        Window("Preferences", id: AppWindowSceneID.settings) {
            ArchiveStartupProtectedRoot(
                archiveStartupCoordinator: archiveStartupCoordinator
            ) {
                PreferencesWindowSceneRoot()
            }
        }
        .defaultSize(
            width: AppWindowMetrics.preferencesDefault.width,
            height: AppWindowMetrics.preferencesDefault.height
        )
        .openedByChronicle()

        Window("Welcome", id: AppWindowSceneID.welcome) {
            ArchiveStartupProtectedRoot(
                archiveStartupCoordinator: archiveStartupCoordinator
            ) {
                WelcomeWindowSceneRoot()
            }
        }
        .defaultSize(
            width: AppWindowMetrics.welcomeDefault.width,
            height: AppWindowMetrics.welcomeDefault.height
        )
        .openedByChronicle()
    }
}
