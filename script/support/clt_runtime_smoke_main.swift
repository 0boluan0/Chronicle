import AppKit
import Darwin

private enum CLTRuntimeSmokeError: Error, CustomStringConvertible {
    case failed(String)

    var description: String {
        switch self {
        case .failed(let message):
            return message
        }
    }
}

private final class CLTRuntimeSmokeWindowDelegate: NSObject, NSWindowDelegate {
    var allowsClose = true
    private(set) var shouldCloseCallCount = 0

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        shouldCloseCallCount += 1
        return allowsClose
    }
}

@main
struct ChronicleCLTRuntimeSmoke {
    @MainActor
    static func main() {
        let cases: [(String, @MainActor () throws -> Void)] = [
            ("navigation.no_live_handler", navigationWithoutLiveHandler),
            ("navigation.live_handler_exact_destination", liveNavigationUsesExactDestination),
            ("dismissal.no_live_handler_allows", dismissalWithoutLiveHandlerAllows),
            ("dismissal.deferred_approval", deferredDismissalPreservesApproval),
            ("departure.quick_cancel_preserves_hidden_draft", quickDepartureCancellationPreservesHiddenDraft),
            ("departure.dashboard_cancel_restores_quick_draft", dashboardCancellationRestoresQuickDraft),
            ("departure.committed_retry", committedDepartureAllowsRetry),
            ("departure.quick_approve_dashboard_immediate_block", quickApprovalThenImmediateDashboardBlock),
            ("departure.quick_immediate_dashboard_deferred_cancel", immediateQuickApprovalThenDashboardCancellation),
            ("departure.panel_close_cancels_once", quickPanelCloseCancelsOnce),
            ("departure.committed_retry_dashboard_cancel_keeps_lock", committedRetryDashboardCancellationKeepsQuickLocked),
            ("capture_entry.unready_or_terminal_denied", unavailableOrTerminalCaptureEntryIsDenied),
            ("archive_startup.marker_probe_precedes_prepare", archiveStartupMarkerProbePrecedesPreparation),
            ("startup_recovery.diagnostics_secure_export", startupRecoveryDiagnosticsSecureExport),
            ("defaults_gate.post_freeze_writeback_denied", defaultsGatePreventsPostFreezeWriteback),
            ("sqlcipher.version_matches_pin", sqlcipherVersionMatchesPin),
            ("sqlcipher.encrypted_round_trip", sqlcipherEncryptedRoundTrip),
            ("sqlcipher.wrong_key_rejected", sqlcipherWrongKeyRejected),
            ("wipe_control.exact_marker_lifecycle", exactWipeMarkerLifecycle),
            ("wipe_receipt.mismatch_rejected_readonly", mismatchedWipeReceiptIsRejectedReadOnly),
            ("wipe_binding.retained_parent_replacement_rejected", retainedWipeParentReplacementIsRejected),
            ("wipe_resume.replaced_parent_rejected_without_lock", resumedWipeRejectsReplacementWithoutCreatingLock),
            ("erase_barrier.outputs_drain_before_wipe", archiveOutputsDrainBeforeWipe),
            ("erase_barrier.atomic_wipe_handoff", archiveWipeHandoffIsAtomic),
            ("pending_review.clean_navigation", cleanPendingReviewNavigationProceeds),
            ("pending_review.dirty_title_confirmation", dirtyTitleRequiresConfirmation),
            ("pending_review.note_only_confirmation", noteOnlyRequiresConfirmation),
            ("pending_review.presented_editor_stays", presentedEditorStaysVisible),
            ("pending_review.busy_save_waits", busySaveWaits),
            ("pending_review.same_destination_proceeds", sameDestinationProceeds),
            ("pending_review.live_projection_truth", liveProjectionStaysTruthful),
            ("notes.whitespace_draft_clean", whitespaceNoteDraftIsClean),
            ("notes.text_draft_confirmation", textNoteDraftRequiresConfirmation),
            ("notes.saving_waits", savingNoteWaits),
            ("reports.whitespace_notes_clean", whitespaceReportNotesAreClean),
            ("reports.text_notes_confirmation", textReportNotesRequireConfirmation),
            ("reports.operation_waits", reportOperationWaits),
            ("csv_ownership.committed_proof_matches", committedCSVProofMatches),
            ("csv_ownership.external_change_rejected", externalCSVChangeIsRejected),
            ("csv_ownership.corrupt_ledger_rejected", corruptCSVLedgerIsRejected),
            ("csv_ownership.stale_token_preserves_newer_receipt", staleCSVTokenPreservesNewerReceipt),
            ("window_close.denied_does_not_forward", deniedCloseDoesNotForward),
            ("window_close.allowed_forwards_once", allowedCloseForwardsOnce),
            ("window_close.repeat_attach_no_proxy_stack", repeatedAttachDoesNotStack),
            ("window_close.detach_restores_delegate", detachRestoresDelegate),
            ("window_close.detach_preserves_newer_delegate", detachPreservesNewerDelegate),
        ]

        do {
            for (name, body) in cases {
                try body()
                print("CHRONICLE_CLT_RUNTIME_CASE \(name) PASS")
            }
        } catch {
            fputs("CHRONICLE_CLT_RUNTIME_SMOKE_FAILED: \(error)\n", stderr)
            Darwin.exit(1)
        }
    }

    @MainActor
    private static func navigationWithoutLiveHandler() throws {
        try require(
            !DashboardNavigationRequestCenter.shared.request(.timeline),
            "A missing live dashboard handler must be reported to the caller."
        )
    }

    @MainActor
    private static func liveNavigationUsesExactDestination() throws {
        let registrationID = UUID()
        var requestedRawValue: String?
        DashboardNavigationRequestCenter.shared.register(
            id: registrationID,
            navigationHandler: { destination in
                requestedRawValue = destination.persistedSectionRawValue
            },
            dismissalHandler: { _ in .allow }
        )
        defer {
            DashboardNavigationRequestCenter.shared.unregister(id: registrationID)
        }

        try require(
            DashboardNavigationRequestCenter.shared.request(.notes),
            "The live dashboard handler was not reached."
        )
        try require(
            requestedRawValue == "markers",
            "The live dashboard handler received a different destination."
        )
    }

    @MainActor
    private static func dismissalWithoutLiveHandlerAllows() throws {
        let result = DashboardNavigationRequestCenter.shared.requestDismissal(
            DashboardDismissalContinuation(approve: {}, cancel: {})
        )
        try require(result == .allow, "A dashboard-free dismissal must be allowed.")
    }

    @MainActor
    private static func deferredDismissalPreservesApproval() throws {
        let registrationID = UUID()
        var captured: DashboardDismissalContinuation?
        DashboardNavigationRequestCenter.shared.register(
            id: registrationID,
            navigationHandler: { _ in },
            dismissalHandler: { continuation in
                captured = continuation
                return .awaitingConfirmation
            }
        )
        defer {
            DashboardNavigationRequestCenter.shared.unregister(id: registrationID)
        }

        var approvalCount = 0
        var cancellationCount = 0
        let result = DashboardNavigationRequestCenter.shared.requestDismissal(
            DashboardDismissalContinuation(
                approve: { approvalCount += 1 },
                cancel: { cancellationCount += 1 }
            )
        )
        try require(result == .awaitingConfirmation, "Dismissal was not deferred.")
        captured?.approve()
        try require(approvalCount == 1, "Deferred approval was not delivered exactly once.")
        try require(cancellationCount == 0, "Approval unexpectedly delivered cancellation.")

        let preferencesRegistrationID = UUID()
        var preferencesCaptured: DashboardDismissalContinuation?
        PreferencesNavigationRequestCenter.shared.register(
            id: preferencesRegistrationID,
            navigationHandler: { _ in },
            dismissalHandler: { continuation, _ in
                preferencesCaptured = continuation
                return .awaitingConfirmation
            },
            cancelPreparedDismissalHandler: {}
        )
        defer {
            PreferencesNavigationRequestCenter.shared.unregister(
                id: preferencesRegistrationID
            )
        }
        try require(
            PreferencesNavigationRequestCenter.shared.requestDismissal(
                DashboardDismissalContinuation(approve: {}, cancel: {})
            ) == .awaitingConfirmation,
            "Preferences window dismissal was not deferred."
        )
        preferencesCaptured?.approve()
        try require(
            PreferencesNavigationRequestCenter.shared.consumeApprovedWindowClose(),
            "Approved Preferences dismissal did not authorize delegate re-entry."
        )
        try require(
            !PreferencesNavigationRequestCenter.shared.consumeApprovedWindowClose(),
            "Preferences window-close authorization was not single-use."
        )
    }

    @MainActor
    private static func quickDepartureCancellationPreservesHiddenDraft() throws {
        let quickMarker = QuickMarkerProtectedDepartureCoordinator()
        var panelIsVisible = false
        quickMarker.registerPanelActions(
            isVisible: { panelIsVisible },
            present: { panelIsVisible = true },
            hide: { panelIsVisible = false }
        )
        quickMarker.updateDraft("unsaved quick capture")
        var quickContinuation: DashboardDismissalContinuation?
        quickMarker.registerDismissalHandler {
            quickContinuation = $0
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
        var cancellationCount = 0
        var unexpectedCallbackCount = 0
        let result = coordinator.requestDismissal(
            ApplicationProtectedDepartureContinuation(
                approve: { unexpectedCallbackCount += 1 },
                cancel: { cancellationCount += 1 },
                block: { unexpectedCallbackCount += 1 }
            )
        )
        try require(result == .awaitingConfirmation, "Dirty hidden Quick Capture did not request confirmation.")
        try require(panelIsVisible, "Dirty hidden Quick Capture was not presented for confirmation.")
        guard let quickContinuation else {
            throw CLTRuntimeSmokeError.failed("Quick Capture confirmation continuation was not retained.")
        }
        quickContinuation.cancel()
        quickContinuation.approve()

        try require(dashboardRequestCount == 0, "Dashboard was consulted after Quick Capture cancellation.")
        try require(cancellationCount == 1, "Quick Capture cancellation was not delivered exactly once.")
        try require(unexpectedCallbackCount == 0, "Quick Capture cancellation delivered an unexpected callback.")
        try require(!panelIsVisible, "A previously hidden Quick Capture was not restored to hidden state.")
        try require(quickMarker.hasUnsavedDraft, "Quick Capture cancellation discarded the draft.")
        try require(quickMarker.allowsPresentation, "Quick Capture remained reserved after cancellation.")
    }

    @MainActor
    private static func dashboardCancellationRestoresQuickDraft() throws {
        let quickMarker = QuickMarkerProtectedDepartureCoordinator()
        var panelIsVisible = true
        quickMarker.registerPanelActions(
            isVisible: { panelIsVisible },
            present: { panelIsVisible = true },
            hide: { panelIsVisible = false }
        )
        quickMarker.updateDraft("draft survives Dashboard cancellation")
        var quickContinuation: DashboardDismissalContinuation?
        quickMarker.registerDismissalHandler {
            quickContinuation = $0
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
        var cancellationCount = 0
        var unexpectedCallbackCount = 0
        let result = coordinator.requestDismissal(
            ApplicationProtectedDepartureContinuation(
                approve: { unexpectedCallbackCount += 1 },
                cancel: { cancellationCount += 1 },
                block: { unexpectedCallbackCount += 1 }
            )
        )
        try require(result == .awaitingConfirmation, "Dirty Quick Capture did not defer departure.")
        guard let quickContinuation else {
            throw CLTRuntimeSmokeError.failed("Quick Capture approval continuation was not retained.")
        }
        quickContinuation.approve()
        try require(!panelIsVisible, "Prepared Quick Capture was not hidden before Dashboard confirmation.")
        guard let preferencesContinuation else {
            throw CLTRuntimeSmokeError.failed("Preferences continuation was not retained after Quick Capture approval.")
        }
        try require(dashboardContinuation == nil, "Dashboard was asked before Preferences approved departure.")
        preferencesContinuation.approve()
        guard let dashboardContinuation else {
            throw CLTRuntimeSmokeError.failed("Dashboard continuation was not retained after Preferences approval.")
        }
        dashboardContinuation.cancel()
        dashboardContinuation.approve()

        try require(cancellationCount == 1, "Dashboard cancellation was not delivered exactly once.")
        try require(unexpectedCallbackCount == 0, "Dashboard cancellation delivered an unexpected callback.")
        try require(panelIsVisible, "Dashboard cancellation did not restore the visible Quick Capture.")
        try require(quickMarker.hasUnsavedDraft, "Dashboard cancellation discarded the Quick Capture draft.")
        try require(quickMarker.allowsPresentation, "Dashboard cancellation left Quick Capture reserved.")
        try require(
            preparedPreferencesCancellationCount == 1,
            "Dashboard cancellation did not release the prepared Preferences editor."
        )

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
        let invalidatedResult = invalidatedCoordinator.requestDismissal(
            ApplicationProtectedDepartureContinuation(
                approve: { invalidatedCallbackCount += 1 },
                cancel: { invalidatedCallbackCount += 1 },
                block: { invalidatedCallbackCount += 1 }
            )
        )
        try require(invalidatedResult == .awaitingConfirmation, "Invalidation fixture did not defer at Dashboard.")
        invalidatedQuickMarker.cancelPreparedDeparture()
        guard let invalidatedDashboardContinuation else {
            throw CLTRuntimeSmokeError.failed("Invalidation fixture did not retain Dashboard continuation.")
        }
        invalidatedDashboardContinuation.approve()
        try require(
            invalidatedPreferencesCancellationCount == 1,
            "A failed Quick Capture commit did not release prepared Preferences."
        )
        try require(invalidatedCallbackCount == 0, "A stale Dashboard approval completed departure.")
    }

    @MainActor
    private static func committedDepartureAllowsRetry() throws {
        let quickMarker = QuickMarkerProtectedDepartureCoordinator()
        var panelIsVisible = true
        quickMarker.registerPanelActions(
            isVisible: { panelIsVisible },
            present: { panelIsVisible = true },
            hide: { panelIsVisible = false }
        )
        var dashboardRequestCount = 0
        let coordinator = ApplicationProtectedDepartureCoordinator(
            quickMarkerCoordinator: quickMarker,
            dashboardDismissalRequest: { _ in
                dashboardRequestCount += 1
                return .allow
            }
        )
        var unexpectedCallbackCount = 0
        let continuation = ApplicationProtectedDepartureContinuation(
            approve: { unexpectedCallbackCount += 1 },
            cancel: { unexpectedCallbackCount += 1 },
            block: { unexpectedCallbackCount += 1 }
        )
        try require(coordinator.requestDismissal(continuation) == .allow, "Clean departure was not allowed.")
        quickMarker.cancelPreparedDeparture()
        try require(coordinator.requestDismissal(continuation) == .allow, "Committed departure was not reusable for retry.")
        try require(dashboardRequestCount == 2, "Committed retry did not revalidate Dashboard dismissal.")
        try require(unexpectedCallbackCount == 0, "Synchronous committed departure invoked a continuation callback.")
        try require(!panelIsVisible, "Committed Quick Capture reservation was reopened.")
        try require(!quickMarker.allowsPresentation, "Committed Quick Capture reservation became presentable.")
    }

    @MainActor
    private static func quickApprovalThenImmediateDashboardBlock() throws {
        let quickMarker = QuickMarkerProtectedDepartureCoordinator()
        var panelIsVisible = true
        quickMarker.registerPanelActions(
            isVisible: { panelIsVisible },
            present: { panelIsVisible = true },
            hide: { panelIsVisible = false }
        )
        quickMarker.updateDraft("restore after Dashboard block")
        var quickContinuation: DashboardDismissalContinuation?
        quickMarker.registerDismissalHandler {
            quickContinuation = $0
            return .awaitingConfirmation
        }
        let coordinator = ApplicationProtectedDepartureCoordinator(
            quickMarkerCoordinator: quickMarker,
            dashboardDismissalRequest: { _ in .deny }
        )
        var blockCount = 0
        var unexpectedCallbackCount = 0
        let result = coordinator.requestDismissal(
            ApplicationProtectedDepartureContinuation(
                approve: { unexpectedCallbackCount += 1 },
                cancel: { unexpectedCallbackCount += 1 },
                block: { blockCount += 1 }
            )
        )
        try require(result == .awaitingConfirmation, "Dirty Quick Capture did not defer before Dashboard block.")
        guard let quickContinuation else {
            throw CLTRuntimeSmokeError.failed("Quick approval continuation was not retained before Dashboard block.")
        }
        quickContinuation.approve()

        try require(blockCount == 1, "Immediate Dashboard deny did not report exactly one block.")
        try require(unexpectedCallbackCount == 0, "Dashboard block delivered an unexpected callback.")
        try require(panelIsVisible, "Dashboard block did not restore the Quick Capture panel.")
        try require(quickMarker.hasUnsavedDraft, "Dashboard block discarded the Quick Capture draft.")
        try require(quickMarker.allowsPresentation, "Dashboard block left Quick Capture reserved.")
    }

    @MainActor
    private static func immediateQuickApprovalThenDashboardCancellation() throws {
        let quickMarker = QuickMarkerProtectedDepartureCoordinator()
        var panelIsVisible = true
        quickMarker.registerPanelActions(
            isVisible: { panelIsVisible },
            present: { panelIsVisible = true },
            hide: { panelIsVisible = false }
        )
        var dashboardContinuation: DashboardDismissalContinuation?
        let coordinator = ApplicationProtectedDepartureCoordinator(
            quickMarkerCoordinator: quickMarker,
            dashboardDismissalRequest: {
                dashboardContinuation = $0
                return .awaitingConfirmation
            }
        )
        var cancellationCount = 0
        var unexpectedCallbackCount = 0
        let result = coordinator.requestDismissal(
            ApplicationProtectedDepartureContinuation(
                approve: { unexpectedCallbackCount += 1 },
                cancel: { cancellationCount += 1 },
                block: { unexpectedCallbackCount += 1 }
            )
        )
        try require(result == .awaitingConfirmation, "Dashboard did not defer after immediate clean Quick preparation.")
        try require(!panelIsVisible, "Clean Quick Capture was not hidden while Dashboard confirmation waited.")
        guard let dashboardContinuation else {
            throw CLTRuntimeSmokeError.failed("Deferred Dashboard continuation was not retained.")
        }
        dashboardContinuation.cancel()
        dashboardContinuation.approve()

        try require(cancellationCount == 1, "Deferred Dashboard cancellation was not delivered exactly once.")
        try require(unexpectedCallbackCount == 0, "Deferred Dashboard cancellation delivered an unexpected callback.")
        try require(panelIsVisible, "Deferred Dashboard cancellation did not restore Quick Capture.")
        try require(quickMarker.allowsPresentation, "Deferred Dashboard cancellation left Quick Capture reserved.")
    }

    @MainActor
    private static func quickPanelCloseCancelsOnce() throws {
        let quickMarker = QuickMarkerProtectedDepartureCoordinator()
        var panelIsVisible = false
        quickMarker.registerPanelActions(
            isVisible: { panelIsVisible },
            present: { panelIsVisible = true },
            hide: { panelIsVisible = false }
        )
        quickMarker.updateDraft("hidden draft")
        var quickContinuation: DashboardDismissalContinuation?
        quickMarker.registerDismissalHandler {
            quickContinuation = $0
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
        var cancellationCount = 0
        var unexpectedCallbackCount = 0
        let result = coordinator.requestDismissal(
            ApplicationProtectedDepartureContinuation(
                approve: { unexpectedCallbackCount += 1 },
                cancel: { cancellationCount += 1 },
                block: { unexpectedCallbackCount += 1 }
            )
        )
        try require(result == .awaitingConfirmation, "Dirty Quick Capture did not await confirmation before panel close.")
        quickMarker.panelDidClose()
        quickContinuation?.approve()
        quickContinuation?.cancel()

        try require(cancellationCount == 1, "Quick panel close did not cancel exactly once.")
        try require(unexpectedCallbackCount == 0, "Quick panel close delivered an unexpected callback.")
        try require(dashboardRequestCount == 0, "Dashboard was consulted after the Quick panel closed.")
        try require(!panelIsVisible, "Closed Quick Capture was reopened by cancellation cleanup.")
        try require(quickMarker.hasUnsavedDraft, "Closing the confirmation panel discarded its hidden draft.")
        try require(quickMarker.allowsPresentation, "Quick panel close left a departure reservation active.")
    }

    @MainActor
    private static func committedRetryDashboardCancellationKeepsQuickLocked() throws {
        let quickMarker = QuickMarkerProtectedDepartureCoordinator()
        var panelIsVisible = true
        quickMarker.registerPanelActions(
            isVisible: { panelIsVisible },
            present: { panelIsVisible = true },
            hide: { panelIsVisible = false }
        )
        var dashboardRequestCount = 0
        var retryDashboardContinuation: DashboardDismissalContinuation?
        let coordinator = ApplicationProtectedDepartureCoordinator(
            quickMarkerCoordinator: quickMarker,
            dashboardDismissalRequest: {
                dashboardRequestCount += 1
                if dashboardRequestCount == 1 {
                    return .allow
                }
                retryDashboardContinuation = $0
                return .awaitingConfirmation
            }
        )
        var cancellationCount = 0
        var unexpectedCallbackCount = 0
        let continuation = ApplicationProtectedDepartureContinuation(
            approve: { unexpectedCallbackCount += 1 },
            cancel: { cancellationCount += 1 },
            block: { unexpectedCallbackCount += 1 }
        )
        try require(coordinator.requestDismissal(continuation) == .allow, "Initial clean departure was not committed.")
        try require(coordinator.requestDismissal(continuation) == .awaitingConfirmation, "Committed retry did not await the new Dashboard decision.")
        guard let retryDashboardContinuation else {
            throw CLTRuntimeSmokeError.failed("Committed retry Dashboard continuation was not retained.")
        }
        retryDashboardContinuation.cancel()
        retryDashboardContinuation.approve()

        try require(cancellationCount == 1, "Committed retry Dashboard cancellation was not delivered exactly once.")
        try require(unexpectedCallbackCount == 0, "Committed retry Dashboard cancellation delivered an unexpected callback.")
        try require(!panelIsVisible, "Committed Quick Capture was reopened after retry cancellation.")
        try require(!quickMarker.allowsPresentation, "Committed Quick Capture lock was released after retry cancellation.")
    }

    @MainActor
    private static func unavailableOrTerminalCaptureEntryIsDenied() throws {
        try require(
            !CaptureEntryAvailabilityPolicy.isAvailable(
                onboardingCompleted: true,
                archiveReady: false,
                isUITestMode: false,
                requiresUnconditionalTermination: false
            ),
            "Capture entry was available before the archive became ready."
        )
        try require(
            !CaptureEntryAvailabilityPolicy.isAvailable(
                onboardingCompleted: true,
                archiveReady: true,
                isUITestMode: false,
                requiresUnconditionalTermination: true
            ),
            "Capture entry was available during unconditional termination."
        )
        try require(
            !CaptureEntryAvailabilityPolicy.isAvailable(
                onboardingCompleted: false,
                archiveReady: false,
                isUITestMode: true,
                requiresUnconditionalTermination: false
            ),
            "UI-test onboarding bypass also bypassed archive readiness."
        )
        try require(
            CaptureEntryAvailabilityPolicy.isAvailable(
                onboardingCompleted: true,
                archiveReady: true,
                isUITestMode: false,
                requiresUnconditionalTermination: false
            ),
            "Ready nonterminal capture entry was denied."
        )
        try require(
            AppRuntime.isolatedStartupBypassPolicy(
                isRunningUnitTests: true,
                isUITestMode: false,
                didRequestRuntimeFixture: false
            ),
            "A unit-test host unexpectedly entered production archive startup."
        )
        try require(
            AppRuntime.isolatedStartupBypassPolicy(
                isRunningUnitTests: true,
                isUITestMode: true,
                didRequestRuntimeFixture: false
            ),
            "An ordinary UI smoke unexpectedly entered production archive startup."
        )
        try require(
            !AppRuntime.isolatedStartupBypassPolicy(
                isRunningUnitTests: true,
                isUITestMode: true,
                didRequestRuntimeFixture: true
            ),
            "A requested production-like runtime fixture bypassed archive/defaults startup."
        )
        try require(
            AppRuntime.runtimeServicesDisabledPolicy(
                isRunningUnitTests: true,
                isUITestMode: true,
                hasValidatedRuntimeFixture: false
            ),
            "An unvalidated UI runtime fixture enabled application services."
        )
        try require(
            !AppRuntime.runtimeServicesDisabledPolicy(
                isRunningUnitTests: true,
                isUITestMode: true,
                hasValidatedRuntimeFixture: true
            ),
            "A validated production-like UI runtime fixture remained disabled by XCTest inheritance."
        )
    }

    @MainActor
    private static func archiveStartupMarkerProbePrecedesPreparation() throws {
        let marker = Data("startup wipe marker".utf8)
        var events: [String] = []
        let disposition = AppRuntime.resolveArchiveStartup(
            isIsolatedRuntime: false,
            loadStableMarker: {
                events.append("marker")
                return marker
            },
            prepareArchive: { observedMarker in
                events.append("archive")
                try require(
                    observedMarker == marker,
                    "Archive preparation received different wipe authority."
                )
                return .interruptedWipeCompleted
            }
        )
        try require(events == ["marker", "archive"], "Archive preparation ran before marker discovery.")
        try require(
            disposition == .interruptedWipeCompleted
                && !disposition.permitsLocalStateInitialization,
            "Completed wipe recovery still authorized local-state initialization."
        )
    }

    @MainActor
    private static func startupRecoveryDiagnosticsSecureExport() throws {
        let sensitiveSentinel = "/Users/private/Chronicle-SECRET.sqlite"
        let payload = try ArchiveStartupDiagnosticsEncoder.encode(
            metadata: ArchiveStartupDiagnosticsMetadata(
                generatedAt: Date(timeIntervalSince1970: 0),
                appVersion: "1.2.3\(sensitiveSentinel)",
                appBuild: "42\(sensitiveSentinel)",
                bundleIdentifier: "com.Chronicle.Chronicle.\(sensitiveSentinel)",
                operatingSystemMajorVersion: -1,
                operatingSystemMinorVersion: 15,
                operatingSystemPatchVersion: 7,
                isSandboxed: true
            ),
            context: ArchiveStartupDiagnosticsContext(
                stageCode: .archivePreparationFailed,
                attempt: 0,
                portableRecoveryOffered: true
            )
        )

        try require(
            ArchiveStartupDiagnosticsEncoder.schemaVersion == 1,
            "Startup diagnostics changed schema without updating source-bound coverage."
        )
        guard let root = try JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let schemaVersion = root["schemaVersion"] as? NSNumber,
              let metadata = root["metadata"] as? [String: Any],
              let operatingSystem = metadata["operatingSystem"] as? [String: Any],
              let context = root["context"] as? [String: Any] else {
            throw CLTRuntimeSmokeError.failed("Startup diagnostics did not encode the fixed JSON schema.")
        }
        try require(
            Set(root.keys) == Set(["schemaVersion", "metadata", "context"])
                && Set(metadata.keys) == Set([
                    "generatedAt",
                    "appVersion",
                    "appBuild",
                    "bundleIdentifier",
                    "operatingSystem",
                    "sandboxed",
                ])
                && Set(operatingSystem.keys) == Set([
                    "majorVersion",
                    "minorVersion",
                    "patchVersion",
                ])
                && Set(context.keys) == Set([
                    "stageCode",
                    "attempt",
                    "portableRecoveryOffered",
                ]),
            "Startup diagnostics added or removed an unreviewed JSON field."
        )
        try require(
            schemaVersion.intValue == 1
                && metadata["generatedAt"] as? String == "1970-01-01T00:00:00.000Z"
                && metadata["appVersion"] as? String == "unknown"
                && metadata["appBuild"] as? String == "unknown"
                && metadata["bundleIdentifier"] as? String == "unknown"
                && (operatingSystem["majorVersion"] as? NSNumber)?.intValue == 0
                && (operatingSystem["minorVersion"] as? NSNumber)?.intValue == 15
                && (operatingSystem["patchVersion"] as? NSNumber)?.intValue == 7
                && (metadata["sandboxed"] as? NSNumber)?.boolValue == true
                && context["stageCode"] as? String == "archive_preparation_failed"
                && (context["attempt"] as? NSNumber)?.intValue == 1
                && (context["portableRecoveryOffered"] as? NSNumber)?.boolValue == true,
            "Startup diagnostics did not preserve the reviewed, normalized values."
        )
        guard let payloadText = String(data: payload, encoding: .utf8) else {
            throw CLTRuntimeSmokeError.failed("Startup diagnostics were not UTF-8 JSON.")
        }
        try require(
            !payloadText.contains(sensitiveSentinel)
                && !payloadText.contains("Chronicle-SECRET")
                && !payloadText.contains("/Users/"),
            "Startup diagnostics leaked a caller-supplied path sentinel."
        )

        let rootURL = FileManager.default.temporaryDirectory.appendingPathComponent(
            "chronicle-clt-startup-diagnostics-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let writer = ArchiveStartupDiagnosticsSafeWriter()
        let successfulURL = rootURL.appendingPathComponent("startup-diagnostics.json")
        try writer.write(payload, to: successfulURL)
        let successfulBytes = try Data(contentsOf: successfulURL)
        try require(
            successfulBytes == payload,
            "Startup diagnostics writer did not commit the exact encoded bytes."
        )
        var successfulMetadata = stat()
        try require(
            Darwin.lstat(successfulURL.path, &successfulMetadata) == 0
                && successfulMetadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG)
                && successfulMetadata.st_mode & mode_t(0o777) == mode_t(0o600),
            "Startup diagnostics were not committed as an owner-only regular file."
        )

        let existingURL = rootURL.appendingPathComponent("existing-diagnostics.json")
        let existingBytes = Data("existing destination sentinel".utf8)
        try existingBytes.write(to: existingURL)
        var existingError: ArchiveStartupDiagnosticsWriteError?
        do {
            try writer.write(payload, to: existingURL)
        } catch let error as ArchiveStartupDiagnosticsWriteError {
            existingError = error
        }
        try require(
            existingError == .destinationExists,
            "Startup diagnostics writer did not reject an existing destination."
        )
        let preservedExistingBytes = try Data(contentsOf: existingURL)
        try require(
            preservedExistingBytes == existingBytes,
            "Startup diagnostics writer changed existing destination bytes."
        )

        let symlinkTargetURL = rootURL.appendingPathComponent("symlink-target.json")
        let symlinkTargetBytes = Data("symlink target sentinel".utf8)
        try symlinkTargetBytes.write(to: symlinkTargetURL)
        let symlinkURL = rootURL.appendingPathComponent("symlink-diagnostics.json")
        try FileManager.default.createSymbolicLink(
            at: symlinkURL,
            withDestinationURL: symlinkTargetURL
        )
        var symlinkError: ArchiveStartupDiagnosticsWriteError?
        do {
            try writer.write(payload, to: symlinkURL)
        } catch let error as ArchiveStartupDiagnosticsWriteError {
            symlinkError = error
        }
        try require(
            symlinkError == .destinationExists,
            "Startup diagnostics writer did not reject a symlink destination."
        )
        let preservedSymlinkTargetBytes = try Data(contentsOf: symlinkTargetURL)
        try require(
            preservedSymlinkTargetBytes == symlinkTargetBytes,
            "Startup diagnostics writer changed symlink target bytes."
        )
    }

    @MainActor
    private static func defaultsGatePreventsPostFreezeWriteback() throws {
        let suiteName = "com.Chronicle.Chronicle.clt-defaults-gate.\(UUID().uuidString)"
        guard let backing = UserDefaults(suiteName: suiteName) else {
            throw CLTRuntimeSmokeError.failed("Could not create isolated defaults gate fixtures.")
        }
        defer { backing.removePersistentDomain(forName: suiteName) }
        backing.removePersistentDomain(forName: suiteName)

        let gate = ChronicleDefaultsWriteGate()
        let accessGate = ChronicleDefaultsBackedRuntimeGate()
        guard let writeDefaults = ChronicleGatedUserDefaults(
            suiteName: suiteName,
            writeGate: gate,
            accessGate: accessGate
        ) else {
            throw CLTRuntimeSmokeError.failed("Could not create the gated defaults object.")
        }
        backing.set("persisted", forKey: "probe")
        try require(backing.synchronize(), "Could not persist the defaults access fixture.")
        try require(
            writeDefaults.object(forKey: "probe") == nil,
            "Defaults became readable before archive startup authorized local state."
        )
        writeDefaults.set("too-early", forKey: "probe")
        try require(
            backing.string(forKey: "probe") == "persisted",
            "A defaults write escaped before archive startup authorization."
        )

        accessGate.activate()
        try require(
            writeDefaults.string(forKey: "probe") == "persisted",
            "Authorized defaults did not reveal the persisted domain."
        )
        writeDefaults.set("before", forKey: "probe")
        if gate.freezeAndDrain() {
            try require(backing.synchronize(), "Could not drain pre-freeze defaults writes.")
        }
        backing.removePersistentDomain(forName: suiteName)
        try require(backing.synchronize(), "Could not clear the defaults fixture.")
        writeDefaults.set("after", forKey: "probe")
        try require(writeDefaults.synchronize(), "A suppressed post-freeze synchronize failed.")
        try require(
            backing.persistentDomain(forName: suiteName)?["probe"] == nil,
            "A post-freeze defaults writer recreated cleared local state."
        )
    }

    @MainActor
    private static func sqlcipherVersionMatchesPin() throws {
        let expected = ProcessInfo.processInfo.environment["CHRONICLE_EXPECTED_SQLCIPHER_VERSION"] ?? ""
        try require(!expected.isEmpty, "The pinned SQLCipher version was not supplied to the runtime harness.")

        let fixture = try makeEncryptedDatabaseFixture()
        defer { _ = sqlite3_close_v2(fixture.connection) }
        defer { try? FileManager.default.removeItem(at: fixture.url) }
        let actual = try scalarText(on: fixture.connection, sql: "PRAGMA cipher_version;")
        let versionToken = actual.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
        try require(versionToken == expected, "Linked SQLCipher version \(actual) does not match pin \(expected).")
        try require(
            actual == expected || actual == "\(expected) community",
            "Linked SQLCipher returned an unexpected edition marker: \(actual)."
        )
        print("CHRONICLE_CLT_SQLCIPHER_VERSION \(actual)")
    }

    @MainActor
    private static func sqlcipherEncryptedRoundTrip() throws {
        let fixture = try makeEncryptedDatabaseFixture()
        let url = fixture.url
        let key = fixture.key
        do {
            defer { _ = sqlite3_close_v2(fixture.connection) }
            try execute(on: fixture.connection, sql: "CREATE TABLE smoke(value INTEGER NOT NULL);")
            try execute(on: fixture.connection, sql: "INSERT INTO smoke(value) VALUES (42);")
        }
        defer { try? FileManager.default.removeItem(at: url) }

        let reopened = try openDatabase(at: url, key: key)
        defer { _ = sqlite3_close_v2(reopened) }
        let value = try scalarInt(on: reopened, sql: "SELECT value FROM smoke;")
        try require(value == 42, "Encrypted SQLCipher content did not survive a keyed reopen.")
    }

    @MainActor
    private static func sqlcipherWrongKeyRejected() throws {
        let fixture = try makeEncryptedDatabaseFixture()
        let url = fixture.url
        do {
            defer { _ = sqlite3_close_v2(fixture.connection) }
            try execute(on: fixture.connection, sql: "CREATE TABLE smoke(value INTEGER NOT NULL);")
            try execute(on: fixture.connection, sql: "INSERT INTO smoke(value) VALUES (7);")
        }
        defer { try? FileManager.default.removeItem(at: url) }

        let wrongKey = Data(repeating: 0xA5, count: 32)
        let connection = try openDatabase(at: url, key: wrongKey)
        defer { _ = sqlite3_close_v2(connection) }
        var statement: OpaquePointer?
        let prepareStatus = sqlite3_prepare_v2(
            connection,
            "SELECT value FROM smoke;",
            -1,
            &statement,
            nil
        )
        defer { _ = sqlite3_finalize(statement) }
        let stepStatus = prepareStatus == SQLITE_OK ? sqlite3_step(statement) : prepareStatus
        try require(
            prepareStatus != SQLITE_OK || stepStatus != SQLITE_ROW,
            "A wrong SQLCipher key unexpectedly exposed encrypted content."
        )
    }

    @MainActor
    private static func exactWipeMarkerLifecycle() throws {
        let store = InMemoryArchiveWipeControlStore()
        let marker = Data("exact wipe marker".utf8)
        let differentMarker = Data("different wipe marker".utf8)
        try store.installArchiveWipeMarker(marker)
        try store.installArchiveWipeMarker(marker)
        let retainedMarker = try store.loadArchiveWipeMarker()
        try require(retainedMarker == marker, "Exact wipe marker was not retained.")

        var replacementWasRejected = false
        do {
            try store.installArchiveWipeMarker(differentMarker)
        } catch ArchiveWipeControlStoreError.stateChanged {
            replacementWasRejected = true
        }
        try require(replacementWasRejected, "A different wipe marker replaced existing authority.")

        var mismatchedRemovalWasRejected = false
        do {
            try store.removeArchiveWipeMarker(expecting: differentMarker)
        } catch ArchiveWipeControlStoreError.stateChanged {
            mismatchedRemovalWasRejected = true
        }
        try require(mismatchedRemovalWasRejected, "A mismatched wipe marker removed existing authority.")
        try store.removeArchiveWipeMarker(expecting: marker)
        let removedMarker = try store.loadArchiveWipeMarker()
        try require(removedMarker == nil, "Exact wipe marker was not removed last.")
    }

    @MainActor
    private static func mismatchedWipeReceiptIsRejectedReadOnly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "chronicle-clt-wipe-receipt-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let databaseURL = root.appendingPathComponent("activity.sqlite")
        let receiptURL = root.appendingPathComponent(
            ".\(databaseURL.lastPathComponent).chronicle-wipe-intent-v1.json"
        )
        let scope = SQLCipherDatabase.TrustedPathScope(trustedRoots: [root])
        let plan = try SQLCipherDatabase.makeArchiveWipeIntentPlan(
            for: databaseURL,
            databaseURLs: [databaseURL],
            trustedRoots: scope
        )
        try SQLCipherDatabase.ensureArchiveWipeIntent(
            for: databaseURL,
            plan: plan,
            trustedRoots: scope
        )
        var mismatchedData = plan.markerData
        mismatchedData.append(0x0A)
        try mismatchedData.write(to: receiptURL, options: .atomic)

        var mismatchWasRejected = false
        do {
            try SQLCipherDatabase.validateExistingArchiveWipeIntentIfPresent(
                for: databaseURL,
                plan: plan,
                trustedRoots: scope
            )
        } catch {
            mismatchWasRejected = true
        }
        try require(mismatchWasRejected, "A mismatched local wipe receipt was accepted.")
        let preservedReceiptData = try Data(contentsOf: receiptURL)
        try require(
            preservedReceiptData == mismatchedData,
            "Read-only receipt validation changed mismatched bytes."
        )
    }

    @MainActor
    private static func retainedWipeParentReplacementIsRejected() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "chronicle-clt-wipe-binding-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let currentParent = root.appendingPathComponent("current", isDirectory: true)
        let legacyParent = root.appendingPathComponent("legacy", isDirectory: true)
        let parkedLegacyParent = root.appendingPathComponent("parked-legacy", isDirectory: true)
        let currentURL = currentParent.appendingPathComponent("activity.sqlite")
        let legacyURL = legacyParent.appendingPathComponent("activity.sqlite")
        let replacementSentinel = legacyParent.appendingPathComponent("replacement.txt")
        let replacementLock = legacyParent.appendingPathComponent(
            ".\(legacyURL.lastPathComponent).archive-lifecycle.lock"
        )
        try FileManager.default.createDirectory(at: currentParent, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: legacyParent, withIntermediateDirectories: true)
        let scope = SQLCipherDatabase.TrustedPathScope(trustedRoots: [root])
        let cachedLock = try SQLCipherDatabase.acquireArchiveLifecycleLock(
            for: legacyURL,
            mode: .shared,
            trustedRoots: scope
        )
        cachedLock.release()
        try FileManager.default.moveItem(at: legacyParent, to: parkedLegacyParent)
        try FileManager.default.createDirectory(at: legacyParent, withIntermediateDirectories: true)
        let replacementBytes = Data("replacement survives".utf8)
        try replacementBytes.write(to: replacementSentinel)

        var replacementWasRejected = false
        do {
            _ = try SQLCipherDatabase.makeArchiveWipeIntentPlan(
                for: currentURL,
                databaseURLs: [currentURL, legacyURL],
                trustedRoots: scope
            )
        } catch {
            replacementWasRejected = true
        }
        try require(replacementWasRejected, "A freshly named parent bypassed the retained wipe binding.")
        try require(!FileManager.default.fileExists(atPath: replacementLock.path), "Wipe created a lock in the replacement namespace.")
        let preservedBytes = try Data(contentsOf: replacementSentinel)
        try require(preservedBytes == replacementBytes, "Wipe changed the replacement namespace sentinel.")
    }

    @MainActor
    private static func resumedWipeRejectsReplacementWithoutCreatingLock() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "chronicle-clt-wipe-resume-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let currentParent = root.appendingPathComponent("current", isDirectory: true)
        let legacyParent = root.appendingPathComponent("legacy", isDirectory: true)
        let parkedLegacyParent = root.appendingPathComponent("parked-legacy", isDirectory: true)
        let currentURL = currentParent.appendingPathComponent("activity.sqlite")
        let legacyURL = legacyParent.appendingPathComponent("activity.sqlite")
        let replacementSentinel = legacyParent.appendingPathComponent("replacement.txt")
        let replacementLock = legacyParent.appendingPathComponent(
            ".\(legacyURL.lastPathComponent).archive-lifecycle.lock"
        )
        try FileManager.default.createDirectory(at: currentParent, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: legacyParent, withIntermediateDirectories: true)
        let originalScope = SQLCipherDatabase.TrustedPathScope(trustedRoots: [root])
        let plan = try SQLCipherDatabase.makeArchiveWipeIntentPlan(
            for: currentURL,
            databaseURLs: [currentURL, legacyURL],
            trustedRoots: originalScope
        )
        try FileManager.default.moveItem(at: legacyParent, to: parkedLegacyParent)
        try FileManager.default.createDirectory(at: legacyParent, withIntermediateDirectories: true)
        let replacementBytes = Data("replacement survives resume".utf8)
        try replacementBytes.write(to: replacementSentinel)

        var replacementWasRejected = false
        do {
            _ = try SQLCipherDatabase.loadArchiveWipeResumePlan(
                markerData: plan.markerData,
                for: currentURL,
                databaseURLs: [currentURL, legacyURL],
                trustedRoots: SQLCipherDatabase.TrustedPathScope(trustedRoots: [root])
            )
        } catch {
            replacementWasRejected = true
        }
        try require(replacementWasRejected, "Resume accepted a parent outside the stable wipe marker.")
        try require(!FileManager.default.fileExists(atPath: replacementLock.path), "Resume created a lifecycle lock in the replacement namespace.")
        let preservedBytes = try Data(contentsOf: replacementSentinel)
        try require(preservedBytes == replacementBytes, "Resume changed the replacement namespace sentinel.")
    }

    @MainActor
    private static func archiveOutputsDrainBeforeWipe() throws {
        let coordinator = ArchiveCriticalOperationCoordinator()
        guard let report = coordinator.begin(.reportExport),
              let reviewedMarkdown = coordinator.begin(.reviewMarkdownExport) else {
            throw CLTRuntimeSmokeError.failed("Archive output leases were not admitted before wipe.")
        }

        var wipeLease: ArchiveCriticalOperationCoordinator.Lease?
        var wipeCallbackCount = 0
        try require(
            coordinator.requestArchiveWipeWhenIdle { lease in
                wipeCallbackCount += 1
                wipeLease = lease
            },
            "The archive wipe barrier rejected its first request."
        )
        try require(
            coordinator.begin(.diagnosticsExport) == nil,
            "A new archive-derived output was admitted after wipe closed admission."
        )

        report.finish()
        runMainLoopSlice()
        try require(
            wipeCallbackCount == 0,
            "Wipe started before every admitted archive output drained."
        )

        reviewedMarkdown.finish()
        try waitForMainActorCondition(
            { wipeCallbackCount == 1 && wipeLease != nil },
            message: "Wipe did not receive its lease after the final output drained."
        )
        try require(coordinator.isRunning, "The live wipe lease was lost during handoff.")
        wipeLease?.finish()
        runMainLoopSlice()
        try require(!coordinator.isRunning, "The completed wipe lease remained active.")
    }

    @MainActor
    private static func archiveWipeHandoffIsAtomic() throws {
        let coordinator = ArchiveCriticalOperationCoordinator()
        guard let diagnostics = coordinator.begin(.diagnosticsExport),
              let feedback = coordinator.begin(.feedbackBundleCreation) else {
            throw CLTRuntimeSmokeError.failed("Archive outputs were not admitted for handoff coverage.")
        }

        var wipeLease: ArchiveCriticalOperationCoordinator.Lease?
        var wipeCallbackCount = 0
        var quitCallbackCount = 0
        try require(
            coordinator.requestArchiveWipeWhenIdle { lease in
                wipeCallbackCount += 1
                wipeLease = lease
            },
            "The atomic wipe request was rejected."
        )
        try require(
            !coordinator.requestArchiveWipeWhenIdle { lease in lease.finish() },
            "A duplicate pending wipe replaced the accepted request."
        )
        try require(
            coordinator.requestTerminationWhenIdle {
                quitCallbackCount += 1
            },
            "Quit did not wait for active archive output and the pending wipe."
        )

        diagnostics.finish()
        runMainLoopSlice()
        try require(wipeCallbackCount == 0, "Wipe started after only one output drained.")
        try require(quitCallbackCount == 0, "Quit escaped while archive output remained active.")

        feedback.finish(requiresUnconditionalTermination: true)
        try require(
            coordinator.requiresUnconditionalTermination,
            "The earlier terminal result was not recorded during wipe handoff."
        )
        try require(
            !coordinator.permitsImmediateUnconditionalTermination,
            "Quit could bypass a promoted wipe after an earlier terminal result."
        )
        try waitForMainActorCondition(
            { wipeCallbackCount == 1 && wipeLease != nil },
            message: "The final output did not atomically hand authority to wipe."
        )
        try require(
            quitCallbackCount == 0,
            "The coordinator exposed a false idle window between output and wipe."
        )
        try require(
            !coordinator.requestArchiveWipeWhenIdle { lease in lease.finish() },
            "A live wipe lease admitted a concurrent wipe request."
        )

        wipeLease?.finish()
        wipeLease?.finish()
        try waitForMainActorCondition(
            { quitCallbackCount == 1 },
            message: "Quit did not resume after the wipe lease finished."
        )
        try require(
            coordinator.permitsImmediateUnconditionalTermination,
            "The terminal result was not actionable after the wipe lease finished."
        )
        try require(wipeCallbackCount == 1, "The wipe callback was delivered more than once.")

        let retryCoordinator = ArchiveCriticalOperationCoordinator()
        var firstRetryLease: ArchiveCriticalOperationCoordinator.Lease?
        try require(
            retryCoordinator.requestArchiveWipeWhenIdle { firstRetryLease = $0 },
            "An immediate wipe lease was not accepted."
        )
        try waitForMainActorCondition(
            { firstRetryLease != nil },
            message: "The immediate wipe lease was not delivered."
        )
        firstRetryLease?.finish()
        firstRetryLease = nil

        var secondRetryLease: ArchiveCriticalOperationCoordinator.Lease?
        try require(
            retryCoordinator.requestArchiveWipeWhenIdle { secondRetryLease = $0 },
            "A terminally closed coordinator rejected an idempotent wipe retry."
        )
        try waitForMainActorCondition(
            { secondRetryLease != nil },
            message: "The wipe retry lease was not delivered."
        )
        secondRetryLease?.finish()
    }

    @MainActor
    private static func runMainLoopSlice() {
        _ = RunLoop.main.run(
            mode: .default,
            before: Date().addingTimeInterval(0.02)
        )
    }

    @MainActor
    private static func waitForMainActorCondition(
        _ condition: () -> Bool,
        timeout: TimeInterval = 1,
        message: String
    ) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            runMainLoopSlice()
        }
        try require(condition(), message)
    }

    @MainActor
    private static func makeEncryptedDatabaseFixture() throws -> (
        url: URL,
        key: Data,
        connection: OpaquePointer
    ) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("chronicle-clt-sqlcipher-\(UUID().uuidString).sqlite")
        let key = Data((0..<32).map { UInt8(($0 * 17 + 11) & 0xFF) })
        let connection = try openDatabase(at: url, key: key)
        return (url, key, connection)
    }

    @MainActor
    private static func openDatabase(at url: URL, key: Data) throws -> OpaquePointer {
        var database: OpaquePointer?
        let openStatus = sqlite3_open_v2(
            url.path,
            &database,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard openStatus == SQLITE_OK, let connection = database else {
            if let database { _ = sqlite3_close_v2(database) }
            throw CLTRuntimeSmokeError.failed("Could not open SQLCipher fixture: status \(openStatus).")
        }
        do {
            let keyStatus = key.withUnsafeBytes { bytes in
                sqlite3_key(connection, bytes.baseAddress, Int32(bytes.count))
            }
            try require(keyStatus == SQLITE_OK, "Could not key SQLCipher fixture: status \(keyStatus).")
            return connection
        } catch {
            _ = sqlite3_close_v2(connection)
            throw error
        }
    }

    @MainActor
    private static func execute(on connection: OpaquePointer, sql: String) throws {
        let status = sqlite3_exec(connection, sql, nil, nil, nil)
        try require(status == SQLITE_OK, "SQLCipher statement failed with status \(status): \(sql)")
    }

    @MainActor
    private static func scalarText(on connection: OpaquePointer, sql: String) throws -> String {
        var statement: OpaquePointer?
        let prepareStatus = sqlite3_prepare_v2(connection, sql, -1, &statement, nil)
        try require(prepareStatus == SQLITE_OK, "Could not prepare SQLCipher text query: status \(prepareStatus).")
        defer { _ = sqlite3_finalize(statement) }
        try require(sqlite3_step(statement) == SQLITE_ROW, "SQLCipher text query returned no row.")
        guard let text = sqlite3_column_text(statement, 0) else {
            throw CLTRuntimeSmokeError.failed("SQLCipher text query returned NULL.")
        }
        return String(cString: text)
    }

    @MainActor
    private static func scalarInt(on connection: OpaquePointer, sql: String) throws -> Int64 {
        var statement: OpaquePointer?
        let prepareStatus = sqlite3_prepare_v2(connection, sql, -1, &statement, nil)
        try require(prepareStatus == SQLITE_OK, "Could not prepare SQLCipher integer query: status \(prepareStatus).")
        defer { _ = sqlite3_finalize(statement) }
        try require(sqlite3_step(statement) == SQLITE_ROW, "SQLCipher integer query returned no row.")
        return sqlite3_column_int64(statement, 0)
    }

    @MainActor
    private static func cleanPendingReviewNavigationProceeds() throws {
        try require(
            DashboardDepartureGate.decision(
                isLeaving: true,
                protection: .clean
            ) == .proceed,
            "Clean Pending Review navigation was blocked."
        )
        let preferencesDraft = PreferencesDepartureProtection(
            hasUnsavedChanges: true,
            hasPresentedEditor: false,
            isBusy: false
        )
        try require(
            PreferencesDepartureGate.decision(
                isLeaving: true,
                protection: preferencesDraft
            ) == .confirmDiscard,
            "A dirty Preferences editor did not require explicit discard."
        )
        try require(
            PreferencesDepartureGate.decision(
                isLeaving: false,
                protection: preferencesDraft
            ) == .proceed,
            "Reopening the active Preferences editor was treated as leaving it."
        )
        try require(
            !PreferencesNavigationDestination.tagWizard.changesSelection(
                currentSectionRawValue: "tags",
                currentTagsSubsectionRawValue: "appMappings",
                currentTagsRulesSectionRawValue: "rules"
            ),
            "Reopening the active mapping workbench was treated as nested navigation."
        )
        try require(
            PreferencesNavigationDestination.tagsRules.changesSelection(
                currentSectionRawValue: "tags",
                currentTagsSubsectionRawValue: "tagsRules",
                currentTagsRulesSectionRawValue: "rules"
            ),
            "The category route did not detect its nested rules-to-categories change."
        )
        var mappingEditState = AppMappingEditState()
        try require(!mappingEditState.hasPendingUpdates, "Clean app mappings reported a pending write.")
        guard let mappingTicket = mappingEditState.beginTagUpdate(
            mappingID: 9,
            previousValue: nil,
            requestedValue: 3
        ) else {
            throw CLTRuntimeSmokeError.failed("Could not begin app-mapping busy-state fixture.")
        }
        try require(mappingEditState.hasPendingUpdates, "An app-mapping write was not departure-busy.")
        try require(mappingEditState.finishTagUpdate(mappingTicket), "App-mapping busy fixture did not finish.")
        try require(!mappingEditState.hasPendingUpdates, "Completed app-mapping write remained departure-busy.")
        let originalTag = TagRow(id: 1, name: "Writing", color: " #336699 ")
        try require(
            TagEditorDraftSnapshot(tag: originalTag)
                == TagEditorDraftSnapshot(name: " Writing ", colorHex: "#336699"),
            "Category draft normalization reported a false change."
        )
        let originalRule = RuleRow(
            id: 2,
            name: "Writing apps",
            enabled: true,
            matchBundleId: "com.example.writer",
            matchAppName: nil,
            matchWindowTitle: "Draft",
            matchMode: .contains,
            tagId: 1,
            priority: 0
        )
        try require(
            RuleEditorDraftSnapshot(rule: originalRule)
                != RuleEditorDraftSnapshot(
                    originalName: originalRule.name,
                    name: originalRule.name,
                    enabled: false,
                    matchBundleId: originalRule.matchBundleId,
                    matchAppName: originalRule.matchAppName,
                    matchWindowTitle: originalRule.matchWindowTitle,
                    matchMode: originalRule.matchMode,
                    tagId: originalRule.tagId,
                    priority: originalRule.priority
                ),
            "A rule enabled-state edit was not reported as dirty."
        )
    }

    @MainActor
    private static func dirtyTitleRequiresConfirmation() throws {
        let protection = DashboardDepartureProtection(
            hasUnsavedChanges: true,
            hasPresentedEditor: false,
            isBusy: false
        )
        try require(
            DashboardDepartureGate.decision(
                isLeaving: true,
                protection: protection
            ) == .confirmDiscard,
            "A dirty title did not require explicit discard."
        )
    }

    @MainActor
    private static func noteOnlyRequiresConfirmation() throws {
        let protection = DashboardDepartureProtection(
            hasUnsavedChanges: true,
            hasPresentedEditor: false,
            isBusy: false
        )
        try require(
            DashboardDepartureGate.decision(
                isLeaving: true,
                protection: protection
            ) == .confirmDiscard,
            "A note-only draft did not require explicit discard."
        )
    }

    @MainActor
    private static func presentedEditorStaysVisible() throws {
        let protection = DashboardDepartureProtection(
            hasUnsavedChanges: false,
            hasPresentedEditor: true,
            isBusy: false
        )
        try require(
            DashboardDepartureGate.decision(
                isLeaving: true,
                protection: protection
            ) == .stayInPresentedEditor,
            "A presented editor was allowed to disappear."
        )
    }

    @MainActor
    private static func busySaveWaits() throws {
        let protection = DashboardDepartureProtection(
            hasUnsavedChanges: true,
            hasPresentedEditor: true,
            isBusy: true
        )
        try require(
            DashboardDepartureGate.decision(
                isLeaving: true,
                protection: protection
            ) == .waitUntilIdle,
            "An in-flight save did not dominate every departure decision."
        )
    }

    @MainActor
    private static func sameDestinationProceeds() throws {
        let protection = DashboardDepartureProtection(
            hasUnsavedChanges: true,
            hasPresentedEditor: true,
            isBusy: true
        )
        try require(
            DashboardDepartureGate.decision(
                isLeaving: false,
                protection: protection
            ) == .proceed,
            "Reopening Pending Review was treated as leaving it."
        )
    }

    @MainActor
    private static func liveProjectionStaysTruthful() throws {
        var update = PendingReviewProjectionUpdateState()
        try require(
            update.receive(
                completedProjection: CompletedWorkBlockProjection(
                    cutoff: 200,
                    revision: 1
                ),
                currentCutoff: 100,
                canApply: false
            ) == nil,
            "A live projection replaced an active Pending Review draft."
        )
        try require(
            update.hasPending,
            "A projection completed during editing was not retained."
        )
        guard let firstUpdate = update.takePendingIfReady(
            currentCutoff: 100,
            canApply: true
        ) else {
            throw CLTRuntimeSmokeError.failed(
                "A retained projection did not advance after editing became clean."
            )
        }
        try require(
            firstUpdate == CompletedWorkBlockProjection(cutoff: 200, revision: 1),
            "A retained projection did not advance after editing became clean."
        )
        try require(
            update.markApplied(firstUpdate, loadedCutoff: 200),
            "A fully loaded projection revision was not acknowledged."
        )
        try require(
            update.receive(
                completedProjection: CompletedWorkBlockProjection(
                    cutoff: 200,
                    revision: 2
                ),
                currentCutoff: 200,
                canApply: true
            ) != nil,
            "A newer projection in the same second was discarded as an old cutoff."
        )
        try require(
            PendingReviewEmptyCaptureMode.resolve(.captureSaveFailed) == .captureFailed,
            "A capture-delivery failure retained the recording empty state."
        )

        let frozenPointNote = ReviewInboxNote(
            kind: .point,
            sourceID: 17,
            sourceStartTime: 120,
            sourceEndTime: nil,
            startTime: 120,
            endTime: nil,
            text: "Frozen point Note"
        )
        let noteOnlyInbox = ReviewInbox(
            checkpoint: nil,
            rangeStart: 100,
            rangeEnd: 200,
            activityDigest: "note-only",
            blocks: [],
            notes: [frozenPointNote]
        )
        let emptyInbox = ReviewInbox(
            checkpoint: nil,
            rangeStart: 100,
            rangeEnd: 200,
            activityDigest: "note-only",
            blocks: [],
            notes: []
        )
        try require(
            !noteOnlyInbox.isEmpty,
            "A note-only Pending Review was incorrectly treated as empty."
        )
        try require(
            emptyInbox.isEmpty,
            "A Pending Review without blocks or Notes was not empty."
        )
        try require(
            noteOnlyInbox != emptyInbox,
            "ReviewInbox equality ignored the presence of a Note."
        )
        let changedPointNote = ReviewInboxNote(
            kind: .point,
            sourceID: frozenPointNote.sourceID,
            sourceStartTime: frozenPointNote.sourceStartTime,
            sourceEndTime: frozenPointNote.sourceEndTime,
            startTime: frozenPointNote.startTime,
            endTime: frozenPointNote.endTime,
            text: "Changed point Note"
        )
        let changedNoteInbox = ReviewInbox(
            checkpoint: noteOnlyInbox.checkpoint,
            rangeStart: noteOnlyInbox.rangeStart,
            rangeEnd: noteOnlyInbox.rangeEnd,
            activityDigest: noteOnlyInbox.activityDigest,
            blocks: noteOnlyInbox.blocks,
            notes: [changedPointNote]
        )
        try require(
            noteOnlyInbox != changedNoteInbox,
            "ReviewInbox equality ignored a changed Note payload."
        )
    }

    @MainActor
    private static func whitespaceNoteDraftIsClean() throws {
        let protection = NotesLibraryDraftProtection.resolve(
            draftText: "  \n",
            isSaving: false
        )
        try require(protection == .clean, "Whitespace-only Notes text was treated as a draft.")
        try require(
            DashboardDepartureGate.decision(
                isLeaving: true,
                protection: protection
            ) == .proceed,
            "Whitespace-only Notes text blocked departure."
        )
    }

    @MainActor
    private static func textNoteDraftRequiresConfirmation() throws {
        let protection = NotesLibraryDraftProtection.resolve(
            draftText: "Decision",
            isSaving: false
        )
        try require(
            DashboardDepartureGate.decision(
                isLeaving: true,
                protection: protection
            ) == .confirmDiscard,
            "A real Notes draft did not require explicit discard."
        )
    }

    @MainActor
    private static func savingNoteWaits() throws {
        let protection = NotesLibraryDraftProtection.resolve(
            draftText: "Decision",
            isSaving: true
        )
        try require(
            DashboardDepartureGate.decision(
                isLeaving: true,
                protection: protection
            ) == .waitUntilIdle,
            "An in-flight Notes save did not block departure."
        )
    }

    @MainActor
    private static func whitespaceReportNotesAreClean() throws {
        let protection = ReportNotesDraftProtection.resolve(
            dailyNotes: " \n",
            weeklyNotes: "\t"
        )
        try require(protection == .clean, "Whitespace-only report notes were treated as drafts.")
        try require(
            DashboardDepartureGate.decision(
                isLeaving: true,
                protection: protection
            ) == .proceed,
            "Whitespace-only report notes blocked departure."
        )
    }

    @MainActor
    private static func textReportNotesRequireConfirmation() throws {
        let protection = ReportNotesDraftProtection.resolve(
            dailyNotes: "Decision",
            weeklyNotes: ""
        )
        try require(
            DashboardDepartureGate.decision(
                isLeaving: true,
                protection: protection
            ) == .confirmDiscard,
            "A real report-note draft did not require explicit discard."
        )
    }

    @MainActor
    private static func reportOperationWaits() throws {
        let protection = ReportNotesDraftProtection.resolve(
            dailyNotes: "Decision",
            weeklyNotes: "",
            snapshotOperationIsRunning: true
        )
        try require(
            DashboardDepartureGate.decision(
                isLeaving: true,
                protection: protection
            ) == .waitUntilIdle,
            "An in-flight report operation did not block departure."
        )
    }

    @MainActor
    private static func committedCSVProofMatches() throws {
        let fixture = try makeCSVOwnershipFixture()
        defer { fixture.cleanup() }

        let baseline = try CoordinatedFileWriter().baseline(at: fixture.fileURL)
        try require(
            fixture.store.matches(
                destinationIdentifier: fixture.destinationIdentifier,
                artifactKind: .activity,
                fileName: fixture.fileURL.lastPathComponent,
                baseline: baseline
            ),
            "An exact CSV commit proof did not authorize its unchanged installed bytes."
        )
        try require(
            fixture.store.matchingFileNames(
                destinationIdentifier: fixture.destinationIdentifier,
                artifactKind: .activity,
                baseFileName: fixture.fileURL.lastPathComponent
            ) == [fixture.fileURL.lastPathComponent],
            "The exact CSV ownership receipt was not returned as the stable-name candidate."
        )
        try require(
            !fixture.store.matches(
                destinationIdentifier: fixture.destinationIdentifier,
                artifactKind: .timesheet,
                fileName: fixture.fileURL.lastPathComponent,
                baseline: baseline
            ),
            "A CSV ownership receipt crossed artifact-kind boundaries."
        )
    }

    @MainActor
    private static func externalCSVChangeIsRejected() throws {
        let fixture = try makeCSVOwnershipFixture()
        defer { fixture.cleanup() }

        let tamperedData = Data("external,content\n".utf8)
        try tamperedData.write(to: fixture.fileURL)
        let tamperedBaseline = try CoordinatedFileWriter().baseline(at: fixture.fileURL)
        try require(
            !fixture.store.matches(
                destinationIdentifier: fixture.destinationIdentifier,
                artifactKind: .activity,
                fileName: fixture.fileURL.lastPathComponent,
                baseline: tamperedBaseline
            ),
            "Externally changed CSV bytes retained overwrite authority."
        )

        let replacementProof = try CoordinatedFileWriter().write(
            fixture.data,
            ifUnchanged: tamperedBaseline
        )
        let identityChangedBaseline = try CoordinatedFileWriter().baseline(at: fixture.fileURL)
        try require(
            identityChangedBaseline.originalData == fixture.data,
            "The identity-change fixture did not restore the originally committed CSV bytes."
        )
        try require(
            replacementProof.fileIdentity != fixture.proof.fileIdentity,
            "The identity-change fixture did not install a distinct file identity."
        )
        try require(
            !fixture.store.matches(
                destinationIdentifier: fixture.destinationIdentifier,
                artifactKind: .activity,
                fileName: fixture.fileURL.lastPathComponent,
                baseline: identityChangedBaseline
            ),
            "Byte-identical CSV content with a different file identity retained overwrite authority."
        )
    }

    @MainActor
    private static func corruptCSVLedgerIsRejected() throws {
        let fixture = try makeCSVOwnershipFixture()
        defer { fixture.cleanup() }

        fixture.defaults.set(
            Data("[{\"schemaVersion\":".utf8),
            forKey: "reports.csvExportOwnershipReceipts"
        )
        let store = CSVExportOwnershipStore(defaults: fixture.defaults)
        let baseline = try CoordinatedFileWriter().baseline(at: fixture.fileURL)
        try require(
            !store.matches(
                destinationIdentifier: fixture.destinationIdentifier,
                artifactKind: .activity,
                fileName: fixture.fileURL.lastPathComponent,
                baseline: baseline
            ),
            "A corrupt CSV ownership ledger authorized replacement."
        )
        try require(
            store.matchingFileNames(
                destinationIdentifier: fixture.destinationIdentifier,
                artifactKind: .activity,
                baseFileName: fixture.fileURL.lastPathComponent
            ).isEmpty,
            "A corrupt CSV ownership ledger exposed replacement candidates."
        )
    }

    @MainActor
    private static func staleCSVTokenPreservesNewerReceipt() throws {
        let fixture = try makeCSVOwnershipFixture()
        defer { fixture.cleanup() }

        guard let oldReceipt = fixture.store.receipt(
            destinationIdentifier: fixture.destinationIdentifier,
            artifactKind: .activity,
            fileName: fixture.fileURL.lastPathComponent
        ) else {
            throw CLTRuntimeSmokeError.failed("The original CSV ownership token was missing.")
        }
        let writer = CoordinatedFileWriter()
        let oldBaseline = try writer.baseline(at: fixture.fileURL)
        try require(
            fixture.store.authorizes(oldReceipt, baseline: oldBaseline),
            "The original CSV ownership token did not authorize its own baseline."
        )

        let replacementData = Data("start_time,duration\n2,120\n".utf8)
        let replacementProof = try writer.write(replacementData, ifUnchanged: oldBaseline)
        fixture.store.record(
            artifactKind: .activity,
            fileName: fixture.fileURL.lastPathComponent,
            data: replacementData,
            proof: replacementProof,
            now: Date(timeIntervalSince1970: 1_775_779_200)
        )
        guard let newReceipt = fixture.store.receipt(
            destinationIdentifier: fixture.destinationIdentifier,
            artifactKind: .activity,
            fileName: fixture.fileURL.lastPathComponent
        ) else {
            throw CLTRuntimeSmokeError.failed("The replacement CSV ownership token was missing.")
        }
        let newBaseline = try writer.baseline(at: fixture.fileURL)

        try require(oldReceipt.id != newReceipt.id, "A replacement reused the stale receipt token.")
        try require(
            !fixture.store.authorizes(oldReceipt, baseline: newBaseline),
            "A stale CSV token adopted the newer file baseline."
        )
        try require(
            !fixture.store.invalidateIfCurrent(oldReceipt),
            "A stale CSV token removed the newer ownership receipt."
        )
        try require(
            fixture.store.authorizes(newReceipt, baseline: newBaseline),
            "The newer CSV receipt lost authority after stale invalidation."
        )
    }

    private struct CSVOwnershipFixture {
        let directory: URL
        let fileURL: URL
        let data: Data
        let proof: CoordinatedFileWriter.CommitProof
        let destinationIdentifier: String
        let defaults: UserDefaults
        let defaultsSuiteName: String
        let store: CSVExportOwnershipStore

        func cleanup() {
            defaults.removePersistentDomain(forName: defaultsSuiteName)
            try? FileManager.default.removeItem(at: directory)
        }
    }

    @MainActor
    private static func makeCSVOwnershipFixture() throws -> CSVOwnershipFixture {
        let defaultsSuiteName = "chronicle-clt-csv-ownership-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: defaultsSuiteName) else {
            throw CLTRuntimeSmokeError.failed("Could not create isolated CSV ownership defaults.")
        }
        defaults.removePersistentDomain(forName: defaultsSuiteName)

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("chronicle-clt-csv-ownership-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let fileURL = directory.appendingPathComponent("2026-08-07.csv")
            let data = Data("start_time,duration\n1,60\n".utf8)
            let writer = CoordinatedFileWriter()
            let proof = try writer.write(data, ifUnchanged: writer.newFileBaseline(at: fileURL))
            let destinationIdentifier = try CSVExportOwnershipStore.destinationIdentifier(for: directory)
            try require(
                proof.destinationIdentifier == destinationIdentifier,
                "CSV commit proof was not bound to the installed parent directory."
            )
            let store = CSVExportOwnershipStore(defaults: defaults)
            store.record(
                artifactKind: .activity,
                fileName: fileURL.lastPathComponent,
                data: data,
                proof: proof,
                now: Date(timeIntervalSince1970: 1_775_779_200)
            )
            return CSVOwnershipFixture(
                directory: directory,
                fileURL: fileURL,
                data: data,
                proof: proof,
                destinationIdentifier: destinationIdentifier,
                defaults: defaults,
                defaultsSuiteName: defaultsSuiteName,
                store: store
            )
        } catch {
            defaults.removePersistentDomain(forName: defaultsSuiteName)
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    @MainActor
    private static func deniedCloseDoesNotForward() throws {
        let registrationID = UUID()
        DashboardNavigationRequestCenter.shared.register(
            id: registrationID,
            navigationHandler: { _ in },
            dismissalHandler: { _ in .deny }
        )
        defer {
            DashboardNavigationRequestCenter.shared.unregister(id: registrationID)
        }

        let fixture = makeGuardedWindow()
        defer { fixture.token.detach() }
        try require(
            fixture.window.delegate?.windowShouldClose?(fixture.window) == false,
            "A denied protected close was allowed."
        )
        try require(
            fixture.downstream.shouldCloseCallCount == 0,
            "A denied protected close reached the downstream delegate."
        )
    }

    @MainActor
    private static func allowedCloseForwardsOnce() throws {
        let fixture = makeGuardedWindow()
        defer { fixture.token.detach() }
        try require(
            fixture.window.delegate?.windowShouldClose?(fixture.window) == true,
            "A clean protected close was denied."
        )
        try require(
            fixture.downstream.shouldCloseCallCount == 1,
            "A clean protected close did not reach the downstream delegate exactly once."
        )
    }

    @MainActor
    private static func repeatedAttachDoesNotStack() throws {
        let fixture = makeGuardedWindow()
        defer { fixture.token.detach() }
        let firstProxy = fixture.window.delegate as AnyObject?
        fixture.token.attach(to: fixture.window)
        try require(
            (fixture.window.delegate as AnyObject?) === firstProxy,
            "Repeated attach stacked or replaced the close proxy."
        )
    }

    @MainActor
    private static func detachRestoresDelegate() throws {
        let fixture = makeGuardedWindow()
        fixture.token.detach()
        try require(
            (fixture.window.delegate as AnyObject?) === fixture.downstream,
            "Detach did not restore the original window delegate."
        )
    }

    @MainActor
    private static func detachPreservesNewerDelegate() throws {
        let fixture = makeGuardedWindow()
        let newerDelegate = CLTRuntimeSmokeWindowDelegate()
        fixture.window.delegate = newerDelegate
        fixture.token.detach()
        try require(
            (fixture.window.delegate as AnyObject?) === newerDelegate,
            "Detach overwrote a delegate installed after the close proxy."
        )
    }

    @MainActor
    private static func makeGuardedWindow() -> (
        window: NSWindow,
        downstream: CLTRuntimeSmokeWindowDelegate,
        token: DashboardWindowCloseGuardToken
    ) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 320),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let downstream = CLTRuntimeSmokeWindowDelegate()
        window.delegate = downstream
        let token = DashboardWindowCloseGuardToken()
        token.attach(to: window)
        return (window, downstream, token)
    }

    private static func require(
        _ condition: @autoclosure () -> Bool,
        _ message: String
    ) throws {
        guard condition() else { throw CLTRuntimeSmokeError.failed(message) }
    }
}
