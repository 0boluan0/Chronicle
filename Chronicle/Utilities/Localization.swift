//
//  Localization.swift
//  Chronicle
//
//  Created by Chronicle on 2026/1/29.
//

import Foundation
import SwiftUI

func L(_ key: String) -> String {
    AppLanguageManager.shared.localizedString(key)
}

/// Combines Chronicle's selected language with the user's regional formatting
/// preferences. Replacing the entire locale with `Locale(identifier: "en")`,
/// for example, would silently turn an English (UK), 24-hour user into an
/// English (US), 12-hour user.
nonisolated enum AppLanguageLocale {
    static func resolve(
        languageIdentifier: String,
        preserving baseLocale: Locale
    ) -> Locale {
        var components = Locale.Components(locale: baseLocale)
        let requestedLanguage = Locale.Language.Components(
            identifier: languageIdentifier
        )

        // The in-app choice owns only language and script. Region remains a
        // user preference, while clearing the old script is important when
        // moving from (for example) zh-Hant to English.
        components.languageComponents.languageCode = requestedLanguage.languageCode
        components.languageComponents.script = requestedLanguage.script
        components.languageComponents.region = baseLocale.region

        // Materialize resolved preferences before changing language so defaults
        // inferred from that language cannot overwrite the user's choices.
        components.calendar = baseLocale.calendar.identifier
        components.collation = baseLocale.collation
        components.currency = baseLocale.currency
        components.numberingSystem = baseLocale.numberingSystem
        components.firstDayOfWeek = baseLocale.firstDayOfWeek
        components.hourCycle = baseLocale.hourCycle
        components.measurementSystem = baseLocale.measurementSystem

        return Locale(components: components)
    }

    /// DateIntervalFormatter can fall back to root month codes ("M12") when
    /// passed a locale with many unrelated keywords. Keep only date preferences.
    static func intervalLocale(_ locale: Locale) -> Locale {
        var components = Locale.Components()
        components.languageComponents = Locale.Components(locale: locale).languageComponents
        components.calendar = locale.calendar.identifier
        components.hourCycle = locale.hourCycle
        components.numberingSystem = locale.numberingSystem
        return Locale(components: components)
    }

    static func activityIntervalFormatter(locale: Locale) -> DateIntervalFormatter {
        let formatter = DateIntervalFormatter()
        formatter.locale = intervalLocale(locale)
        formatter.dateTemplate = "yMMMdjm"
        return formatter
    }
}

/// Foundation formatters do not inherit SwiftUI's `EnvironmentValues.locale`.
/// Always create user-facing date formatters through this bridge so their
/// language follows Chronicle's in-app language while regional preferences
/// continue to follow macOS.
extension AppLanguageManager {
    var currentLocale: Locale {
        AppLanguageLocale.resolve(
            languageIdentifier: currentLanguage,
            preserving: .autoupdatingCurrent
        )
    }

    func makeDateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = currentLocale
        return formatter
    }

    func makeDateIntervalFormatter() -> DateIntervalFormatter {
        AppLanguageLocale.activityIntervalFormatter(locale: currentLocale)
    }
}

/// The only supported bridge from an operational error to text shown in the UI.
///
/// Error payloads can contain SQL, file-system paths, bookmark failures, or other
/// implementation details. Those payloads belong in AppLogger, never in a view or
/// persisted export-history message. Keep the localized copy here intentionally
/// independent from `LocalizedError.errorDescription` so tests can load each
/// supported localization bundle directly.
enum UserFacingErrorMessage {
    static let requiredLocalizationKeys: Set<String> = [
        "user_error.generic",
        "user_error.database.archive_disabled",
        "user_error.database.archive_in_use",
        "user_error.database.open_failed",
        "user_error.database.key_unavailable",
        "user_error.database.encryption_failed",
        "user_error.database.migration_failed",
        "user_error.database.operation_failed",
        "user_error.note.invalid",
        "user_error.note.changed",
        "user_error.tracking.pause_failed",
        "user_error.tracking.recovery_failed",
        "user_error.tracking.resume_failed",
        "user_error.tracking.boundary_not_durable",
        "user_error.tracking.unavailable",
        "user_error.review.invalid_range",
        "user_error.review.invalid_draft",
        "user_error.review.draft_outside_range",
        "user_error.review.invalid_evidence_range",
        "user_error.review.invalid_override",
        "user_error.review.block_not_found",
        "user_error.review.snapshot_not_found",
        "user_error.review.block_frozen",
        "user_error.review.range_frozen",
        "user_error.review.noncontiguous",
        "user_error.review.inbox_changed",
        "user_error.review.invalid_split",
        "user_error.review.merge_needs_blocks",
        "user_error.review.duplicate_selection",
        "user_error.review.blocks_not_mergeable",
        "user_error.review.pending_overlap",
        "user_error.review.invalid_merge",
        "user_error.review.revision_not_found",
        "user_error.review.revision_not_current",
        "user_error.review.revision_empty",
        "user_error.review.revision_block_invalid",
        "user_error.review.revision_block_outside_range",
        "user_error.review.revision_order",
        "user_error.review.revision_overlap",
        "user_error.review.revision_source_missing",
        "user_error.review.revision_tag_missing",
        "user_error.review.revision_evidence_invalid",
        "user_error.review_completion.invalid_cutoff",
        "user_error.review_completion.in_progress",
        "user_error.review_completion.no_pending_work",
        "user_error.review_markdown.snapshot_not_found",
        "user_error.review_markdown.folder_not_selected",
        "user_error.review_markdown.no_blocks",
        "user_error.review_markdown.folder_permission",
        "user_error.review_markdown.write_failed",
        "user_error.review_markdown.partial_write",
        "user_error.review_markdown.history_failed",
        "user_error.report.folder_not_selected",
        "user_error.report.folder_permission",
        "user_error.report.open_failed",
        "user_error.report.write_failed",
        "user_error.report.bookmark_failed",
        "user_error.file.concurrent_modification",
        "user_error.file.unsupported_type",
        "user_error.file.redirected",
        "user_error.file.coordination_failed",
        "user_error.file.read_failed",
        "user_error.file.write_failed",
        "user_error.file.cleanup_failed",
        "user_error.portable_archive.passphrase_short",
        "user_error.portable_archive.passphrase_long",
        "user_error.portable_archive.passphrase_invalid",
        "user_error.portable_archive.destination_exists",
        "user_error.portable_archive.source_invalid",
        "user_error.portable_archive.source_changed",
        "user_error.portable_archive.restart",
        "user_error.hotkey.invalid",
        "user_error.hotkey.handler_unavailable",
        "user_error.hotkey.unavailable_previous_restored",
        "user_error.hotkey.unavailable",
        "user_error.markdown.missing_delimiters",
        "user_error.markdown.malformed_delimiters"
    ]

    static func message(
        for error: Swift.Error,
        bundle: Bundle = AppLanguageManager.shared.bundle
    ) -> String {
        switch error {
        case let error as ActivityTrackerPauseError:
            return activityTrackerMessage(error, bundle: bundle)
        case let error as DatabaseError:
            return databaseMessage(error, bundle: bundle)
        case let error as NoteUpdateError:
            return noteUpdateMessage(error, bundle: bundle)
        case let error as ReviewDomainError:
            return reviewDomainMessage(error, bundle: bundle)
        case let error as ReviewCompletionError:
            return reviewCompletionMessage(error, bundle: bundle)
        case let error as ReviewMarkdownExportError:
            return reviewMarkdownMessage(error, bundle: bundle)
        case let error as ReportError:
            return reportMessage(error, bundle: bundle)
        case let error as PortableArchiveError:
            return portableArchiveMessage(error, bundle: bundle)
        case let error as GlobalHotKeyRegistrationError:
            return globalHotKeyMessage(error, bundle: bundle)
        case let error as CoordinatedFileWriter.Error:
            return coordinatedFileMessage(error, bundle: bundle)
        case let error as ManagedMarkdownBlockWriter.Error:
            return managedMarkdownMessage(error, bundle: bundle)
        default:
            return localized("user_error.generic", bundle: bundle)
        }
    }

    /// Logs the complete operational detail, then returns only safe localized copy.
    @discardableResult
    static func loggedMessage(
        for error: Swift.Error,
        context: String,
        category: String,
        bundle: Bundle = AppLanguageManager.shared.bundle
    ) -> String {
        AppLogger.log(
            "\(context): \(technicalDescription(for: error))",
            category: category
        )
        return message(for: error, bundle: bundle)
    }

    /// Logs the operational detail and inserts only safe localized copy into a
    /// localized one-argument status format such as "Save failed: %@".
    static func loggedFormattedMessage(
        for error: Swift.Error,
        formatKey: String,
        context: String,
        category: String,
        bundle: Bundle = AppLanguageManager.shared.bundle
    ) -> String {
        let safeMessage = loggedMessage(
            for: error,
            context: context,
            category: category,
            bundle: bundle
        )
        return String(format: localized(formatKey, bundle: bundle), safeMessage)
    }

    /// This value must only be passed to AppLogger. It is deliberately unsuitable
    /// for UI, notifications, settings, or database-backed history.
    static func technicalDescription(for error: Swift.Error) -> String {
        if let databaseError = error as? DatabaseError {
            return databaseError.logDescription
        }
        switch error {
        case let error as ActivityTrackerPauseError:
            switch error {
            case .boundaryCheckpointFailed(let detail):
                return "Tracking pause boundary checkpoint failed: \(detail)"
            case .boundaryPersistenceFailed(let detail):
                return "Tracking pause boundary persistence failed: \(detail)"
            case .sessionTransitionFailed(let detail):
                return "Tracking pause session transition failed: \(detail)"
            case .captureControlRecoveryFailed(let detail):
                return "Tracking capture-control recovery failed: \(detail)"
            case .resumePersistenceFailed(let detail):
                return "Tracking resume persistence failed: \(detail)"
            case .boundaryNotDurable:
                return "Tracking pause boundary is not durable."
            case .trackerStopped:
                return "The activity tracker is stopped."
            }
        case let error as ReviewMarkdownExportError:
            switch error {
            case .snapshotNotFound:
                return "Review snapshot was not found."
            case .noFolderSelected:
                return "No reviewed Markdown folder was selected."
            case .noBlocks:
                return "The review snapshot had no frozen blocks or context Notes."
            case .folderPermissionDenied:
                return "Security-scoped access to the reviewed Markdown folder was denied."
            case .writeFailed(let message):
                return "Reviewed Markdown write failed: \(message)"
            case .partialWrite(let written, let total, let message):
                return "Reviewed Markdown partially wrote \(written) of \(total) files: \(message)"
            case .historyWriteFailed(let exportError, let historyError):
                return "Reviewed Markdown export failed (\(exportError)); history write also failed (\(historyError))."
            }
        case let error as ReportError:
            switch error {
            case .missingFolderSelection:
                return "No report folder was selected."
            case .permissionDenied:
                return "Security-scoped access to the report folder was denied."
            case .openFailed:
                return "The workspace rejected the report-folder open request."
            case .writeFailed(let message):
                return "Report write failed: \(message)"
            case .bookmarkResolveFailed(let message):
                return "Report folder bookmark resolution failed: \(message)"
            }
        case let error as PortableArchiveError:
            return String(reflecting: error)
        case let error as GlobalHotKeyRegistrationError:
            return String(reflecting: error)
        case let error as CoordinatedFileWriter.Error:
            switch error {
            case .concurrentModification(let path):
                return "Concurrent file modification at \(path)."
            case .unsupportedFileType(let path):
                return "Unsupported export file type at \(path)."
            case .coordinatedURLChanged(let path, let coordinatedPath):
                return "Coordinated URL changed from \(path) to \(coordinatedPath)."
            case .coordinationFailed(let path, let message):
                return "File coordination failed at \(path): \(message)"
            case .readFailed(let path, let message):
                return "Coordinated read failed at \(path): \(message)"
            case .writeFailed(let path, let message):
                return "Coordinated write failed at \(path): \(message)"
            case .cleanupFailed(let path, let temporaryPath, let message, let originalMessage):
                return "Temporary export cleanup failed at \(temporaryPath) while writing \(path): \(message). Original operation: \(originalMessage)"
            }
        case let error as ManagedMarkdownBlockWriter.Error:
            switch error {
            case .missingDelimiters(let blockID):
                return "Managed Markdown delimiters are missing for block \(blockID)."
            case .malformedDelimiters(let blockID):
                return "Managed Markdown delimiters are malformed for block \(blockID)."
            }
        case let error as ReviewDomainError:
            return String(reflecting: error)
        case let error as ReviewCompletionError:
            return String(reflecting: error)
        case let error as NoteUpdateError:
            return String(reflecting: error)
        default:
            return error.localizedDescription
        }
    }

    private static func databaseMessage(_ error: DatabaseError, bundle: Bundle) -> String {
        let key: String
        switch error {
        case .archiveAccessDisabledAfterWipe:
            key = "user_error.database.archive_disabled"
        case .archiveInUse:
            key = "user_error.database.archive_in_use"
        case .openFailed:
            key = "user_error.database.open_failed"
        case .keyManagementFailed:
            key = "user_error.database.key_unavailable"
        case .encryptionFailed:
            key = "user_error.database.encryption_failed"
        case .migrationFailed:
            key = "user_error.database.migration_failed"
        case .prepareFailed, .bindFailed, .stepFailed, .executeFailed, .unknown:
            key = "user_error.database.operation_failed"
        }
        return localized(key, bundle: bundle)
    }

    private static func noteUpdateMessage(_ error: NoteUpdateError, bundle: Bundle) -> String {
        switch error {
        case .invalidContent:
            return localized("user_error.note.invalid", bundle: bundle)
        case .changedOrMissing:
            return localized("user_error.note.changed", bundle: bundle)
        }
    }

    private static func activityTrackerMessage(
        _ error: ActivityTrackerPauseError,
        bundle: Bundle
    ) -> String {
        let key: String
        switch error {
        case .boundaryCheckpointFailed, .boundaryPersistenceFailed, .sessionTransitionFailed:
            key = "user_error.tracking.pause_failed"
        case .captureControlRecoveryFailed:
            key = "user_error.tracking.recovery_failed"
        case .resumePersistenceFailed:
            key = "user_error.tracking.resume_failed"
        case .boundaryNotDurable:
            key = "user_error.tracking.boundary_not_durable"
        case .trackerStopped:
            key = "user_error.tracking.unavailable"
        }
        return localized(key, bundle: bundle)
    }

    private static func reviewDomainMessage(_ error: ReviewDomainError, bundle: Bundle) -> String {
        let key: String
        switch error {
        case .invalidRange: key = "user_error.review.invalid_range"
        case .invalidDraft: key = "user_error.review.invalid_draft"
        case .draftOutsideReplacementRange: key = "user_error.review.draft_outside_range"
        case .invalidEvidenceRange: key = "user_error.review.invalid_evidence_range"
        case .invalidOverride: key = "user_error.review.invalid_override"
        case .workBlockNotFound: key = "user_error.review.block_not_found"
        case .completedReviewSnapshotNotFound: key = "user_error.review.snapshot_not_found"
        case .reviewedWorkBlockIsFrozen: key = "user_error.review.block_frozen"
        case .reviewedRangeIsFrozen: key = "user_error.review.range_frozen"
        case .nonContiguousReview: key = "user_error.review.noncontiguous"
        case .reviewInboxChanged: key = "user_error.review.inbox_changed"
        case .workBlockChanged: key = "user_error.review.block_changed"
        case .splitPointOutsideEffectiveRange: key = "user_error.review.invalid_split"
        case .mergeRequiresAtLeastTwoBlocks: key = "user_error.review.merge_needs_blocks"
        case .duplicateWorkBlockSelection: key = "user_error.review.duplicate_selection"
        case .workBlocksNotMergeable: key = "user_error.review.blocks_not_mergeable"
        case .pendingWorkBlocksOverlap: key = "user_error.review.pending_overlap"
        case .invalidMergeIntent: key = "user_error.review.invalid_merge"
        case .reviewRevisionSnapshotNotFound: key = "user_error.review.revision_not_found"
        case .reviewRevisionMustTargetCurrentLeaf: key = "user_error.review.revision_not_current"
        case .reviewRevisionRequiresAtLeastOneBlock: key = "user_error.review.revision_empty"
        case .invalidReviewRevisionBlock: key = "user_error.review.revision_block_invalid"
        case .reviewRevisionBlockOutsideSnapshotRange: key = "user_error.review.revision_block_outside_range"
        case .reviewRevisionBlocksNotChronological: key = "user_error.review.revision_order"
        case .reviewRevisionBlocksOverlap: key = "user_error.review.revision_overlap"
        case .reviewRevisionSourceBlockNotFound: key = "user_error.review.revision_source_missing"
        case .reviewRevisionTagNotFound: key = "user_error.review.revision_tag_missing"
        case .invalidReviewRevisionEvidence: key = "user_error.review.revision_evidence_invalid"
        }
        return localized(key, bundle: bundle)
    }

    private static func reviewCompletionMessage(_ error: ReviewCompletionError, bundle: Bundle) -> String {
        let key: String
        switch error {
        case .invalidCutoff: key = "user_error.review_completion.invalid_cutoff"
        case .completionAlreadyInProgress: key = "user_error.review_completion.in_progress"
        case .noPendingWorkAtCutoff: key = "user_error.review_completion.no_pending_work"
        }
        return localized(key, bundle: bundle)
    }

    private static func reviewMarkdownMessage(_ error: ReviewMarkdownExportError, bundle: Bundle) -> String {
        switch error {
        case .snapshotNotFound:
            return localized("user_error.review_markdown.snapshot_not_found", bundle: bundle)
        case .noFolderSelected:
            return localized("user_error.review_markdown.folder_not_selected", bundle: bundle)
        case .noBlocks:
            return localized("user_error.review_markdown.no_blocks", bundle: bundle)
        case .folderPermissionDenied:
            return localized("user_error.review_markdown.folder_permission", bundle: bundle)
        case .writeFailed:
            return localized("user_error.review_markdown.write_failed", bundle: bundle)
        case .partialWrite(let written, let total, _):
            return localized(
                "user_error.review_markdown.partial_write",
                bundle: bundle,
                written,
                total
            )
        case .historyWriteFailed:
            return localized("user_error.review_markdown.history_failed", bundle: bundle)
        }
    }

    private static func reportMessage(_ error: ReportError, bundle: Bundle) -> String {
        let key: String
        switch error {
        case .missingFolderSelection: key = "user_error.report.folder_not_selected"
        case .permissionDenied: key = "user_error.report.folder_permission"
        case .openFailed: key = "user_error.report.open_failed"
        case .writeFailed: key = "user_error.report.write_failed"
        case .bookmarkResolveFailed: key = "user_error.report.bookmark_failed"
        }
        return localized(key, bundle: bundle)
    }

    private static func portableArchiveMessage(
        _ error: PortableArchiveError,
        bundle: Bundle
    ) -> String {
        let key: String
        switch error {
        case .passphraseTooShort:
            key = "user_error.portable_archive.passphrase_short"
        case .passphraseTooLong:
            key = "user_error.portable_archive.passphrase_long"
        case .invalidPassphrase:
            key = "user_error.portable_archive.passphrase_invalid"
        case .destinationAlreadyExists:
            key = "user_error.portable_archive.destination_exists"
        case .sourceIsNotRegularFile:
            key = "user_error.portable_archive.source_invalid"
        case .sourceChangedAfterInspection:
            key = "user_error.portable_archive.source_changed"
        case .restoreRequiresRestart:
            key = "user_error.portable_archive.restart"
        case .applicationTerminationInProgress:
            key = "user_error.portable_archive.termination_in_progress"
        case .dashboardDismissalCancelled:
            key = "user_error.portable_archive.dashboard_cancelled"
        case .dashboardDismissalBlocked:
            key = "user_error.portable_archive.dashboard_blocked"
        }
        return localized(key, bundle: bundle)
    }

    private static func globalHotKeyMessage(
        _ error: GlobalHotKeyRegistrationError,
        bundle: Bundle
    ) -> String {
        let key: String
        switch error {
        case .invalidShortcut:
            key = "user_error.hotkey.invalid"
        case .eventHandlerUnavailable:
            key = "user_error.hotkey.handler_unavailable"
        case .shortcutUnavailable(previousRestored: true):
            key = "user_error.hotkey.unavailable_previous_restored"
        case .shortcutUnavailable(previousRestored: false):
            key = "user_error.hotkey.unavailable"
        }
        return localized(key, bundle: bundle)
    }

    private static func coordinatedFileMessage(
        _ error: CoordinatedFileWriter.Error,
        bundle: Bundle
    ) -> String {
        let key: String
        switch error {
        case .concurrentModification: key = "user_error.file.concurrent_modification"
        case .unsupportedFileType: key = "user_error.file.unsupported_type"
        case .coordinatedURLChanged: key = "user_error.file.redirected"
        case .coordinationFailed: key = "user_error.file.coordination_failed"
        case .readFailed: key = "user_error.file.read_failed"
        case .writeFailed: key = "user_error.file.write_failed"
        case .cleanupFailed: key = "user_error.file.cleanup_failed"
        }
        return localized(key, bundle: bundle)
    }

    private static func managedMarkdownMessage(
        _ error: ManagedMarkdownBlockWriter.Error,
        bundle: Bundle
    ) -> String {
        let key: String
        switch error {
        case .missingDelimiters: key = "user_error.markdown.missing_delimiters"
        case .malformedDelimiters: key = "user_error.markdown.malformed_delimiters"
        }
        return localized(key, bundle: bundle)
    }

    private static func localized(
        _ key: String,
        bundle: Bundle,
        _ arguments: CVarArg...
    ) -> String {
        let format = bundle.localizedString(forKey: key, value: nil, table: nil)
        guard !arguments.isEmpty else { return format }
        return String(format: format, arguments: arguments)
    }
}

struct LocalizedRootView<Content: View>: View {
    @EnvironmentObject private var languageManager: AppLanguageManager
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .environment(\.locale, languageManager.currentLocale)
            .defaultAppStorage(AppRuntime.configuredDefaults())
    }
}
