//
//  ReviewMarkdownExportService.swift
//  Chronicle
//

import Foundation

struct ReviewMarkdownExportResult: Equatable {
    let snapshotID: Int64
    let files: [URL]
    let historyWarning: String?

    init(snapshotID: Int64, files: [URL], historyWarning: String? = nil) {
        self.snapshotID = snapshotID
        self.files = files
        self.historyWarning = historyWarning
    }

    func addingHistoryWarning(_ warning: String) -> ReviewMarkdownExportResult {
        ReviewMarkdownExportResult(
            snapshotID: snapshotID,
            files: files,
            historyWarning: warning
        )
    }
}

enum ReviewMarkdownExportError: LocalizedError, Equatable {
    case snapshotNotFound
    case noFolderSelected
    case noBlocks
    case folderPermissionDenied
    case writeFailed(String)
    case partialWrite(writtenFileCount: Int, totalFileCount: Int, message: String)
    case historyWriteFailed(exportError: String, historyError: String)

    var writtenFileCount: Int {
        if case .partialWrite(let writtenFileCount, _, _) = self {
            return writtenFileCount
        }
        return 0
    }

    var errorDescription: String? {
        UserFacingErrorMessage.message(for: self)
    }
}

private struct ReviewMarkdownRenderingContext {
    let languageIdentifier: String
    let locale: Locale

    func text(_ key: String) -> String {
        AppLanguageManager.localizedString(key, languageIdentifier: languageIdentifier)
    }

    func timestampText(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.locale = locale
        formatter.timeZone = .autoupdatingCurrent
        return formatter.string(from: date)
    }

    func timeText(for timestamp: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = .autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate("j:mm")
        return formatter.string(
            from: Date(timeIntervalSince1970: TimeInterval(timestamp))
        )
    }
}

final class ReviewMarkdownExportService {
    static let shared = ReviewMarkdownExportService(
        database: .shared,
        settings: .shared,
        languageIdentifier: { AppLanguageManager.shared.currentLanguage },
        locale: { AppLanguageManager.shared.currentLocale }
    )

    typealias ExportRecordWriter = (
        _ snapshotID: Int64?,
        _ format: ExportRecordFormat,
        _ destinationPath: String,
        _ fileCount: Int,
        _ exportedAt: Date,
        _ status: ExportRecordStatus,
        _ errorMessage: String?,
        _ completion: @escaping (Result<ExportRecord, Error>) -> Void
    ) -> Void

    private let database: DatabaseService
    private let settings: ReportSettings
    private let archiveCriticalOperationCoordinator: ArchiveCriticalOperationCoordinator
    private let exportRecordWriter: ExportRecordWriter
    private let fileWriter: CoordinatedFileWriter
    private let folderAccessCoordinator: ReportFolderAccessCoordinator
    private let languageIdentifier: () -> String
    private let locale: () -> Locale
    private let queue: DispatchQueue

    private init(
        database: DatabaseService,
        settings: ReportSettings,
        languageIdentifier: @escaping () -> String,
        locale: @escaping () -> Locale,
        archiveCriticalOperationCoordinator: ArchiveCriticalOperationCoordinator = .shared,
        exportRecordWriter: ExportRecordWriter? = nil,
        fileWriter: CoordinatedFileWriter = CoordinatedFileWriter(),
        folderAccessCoordinator: ReportFolderAccessCoordinator = .live,
        queue: DispatchQueue = DispatchQueue(
            label: "com.chronicle.review-markdown-export",
            qos: .utility
        )
    ) {
        self.database = database
        self.settings = settings
        self.archiveCriticalOperationCoordinator = archiveCriticalOperationCoordinator
        self.languageIdentifier = languageIdentifier
        self.locale = locale
        self.fileWriter = fileWriter
        self.folderAccessCoordinator = folderAccessCoordinator
        self.queue = queue
        self.exportRecordWriter = exportRecordWriter ?? { [database] snapshotID, format, destinationPath, fileCount, exportedAt, status, errorMessage, completion in
            database.recordExport(
                snapshotID: snapshotID,
                format: format,
                destinationPath: destinationPath,
                fileCount: fileCount,
                exportedAt: exportedAt,
                status: status,
                errorMessage: errorMessage,
                completion: completion
            )
        }
    }

    #if DEBUG
    static func makeTestInstance(
        database: DatabaseService,
        settings: ReportSettings,
        languageIdentifier: String = ReportTemplatePreset.defaultLanguageIdentifier,
        baseLocale: Locale = .autoupdatingCurrent,
        archiveCriticalOperationCoordinator: ArchiveCriticalOperationCoordinator = .init(),
        exportRecordWriter: ExportRecordWriter? = nil,
        fileWriter: CoordinatedFileWriter = CoordinatedFileWriter(),
        folderAccessCoordinator: ReportFolderAccessCoordinator = .live,
        queue: DispatchQueue = DispatchQueue(
            label: "com.chronicle.review-markdown-export.test",
            qos: .utility
        )
    ) -> ReviewMarkdownExportService {
        ReviewMarkdownExportService(
            database: database,
            settings: settings,
            languageIdentifier: { languageIdentifier },
            locale: {
                AppLanguageLocale.resolve(
                    languageIdentifier: languageIdentifier,
                    preserving: baseLocale
                )
            },
            archiveCriticalOperationCoordinator: archiveCriticalOperationCoordinator,
            exportRecordWriter: exportRecordWriter,
            fileWriter: fileWriter,
            folderAccessCoordinator: folderAccessCoordinator,
            queue: queue
        )
    }
    #endif

    func exportSnapshot(
        id: Int64,
        completion: @escaping (Result<ReviewMarkdownExportResult, Error>) -> Void
    ) {
        guard let criticalOperation = archiveCriticalOperationCoordinator.begin(
            .reviewMarkdownExport
        ) else {
            completion(.failure(ReviewMarkdownExportError.writeFailed(
                "Archive output admission is closed."
            )))
            return
        }
        let renderingContext = ReviewMarkdownRenderingContext(
            languageIdentifier: languageIdentifier(),
            locale: locale()
        )
        let destination = settings.destinationSnapshot(for: .daily)
        let attemptedDestinationPath = destination.displayPath
        database.fetchReviewSnapshot(id: id) { [weak self] snapshotResult in
            guard let self else {
                defer { criticalOperation.finish() }
                completion(.failure(ReviewMarkdownExportError.writeFailed(
                    "Reviewed Markdown export service became unavailable."
                )))
                return
            }
            switch snapshotResult {
            case .failure(let error):
                self.finishAttempt(
                    snapshotID: nil,
                    destinationPath: attemptedDestinationPath,
                    result: .failure(error),
                    criticalOperation: criticalOperation,
                    completion: completion
                )
            case .success(nil):
                self.finishAttempt(
                    snapshotID: nil,
                    destinationPath: attemptedDestinationPath,
                    result: .failure(ReviewMarkdownExportError.snapshotNotFound),
                    criticalOperation: criticalOperation,
                    completion: completion
                )
            case .success(let detail?):
                guard let dayWindow = self.exportDayWindow(for: detail) else {
                    self.finishAttempt(
                        snapshotID: detail.snapshot.id,
                        destinationPath: attemptedDestinationPath,
                        result: .failure(ReviewMarkdownExportError.noBlocks),
                        criticalOperation: criticalOperation,
                        completion: completion
                    )
                    return
                }
                self.database.fetchCurrentReviewSnapshotDetails(
                    overlappingRangeStart: dayWindow.rangeStart,
                    rangeEnd: dayWindow.rangeEnd
                ) { currentResult in
                    switch currentResult {
                    case .failure(let error):
                        self.finishAttempt(
                            snapshotID: detail.snapshot.id,
                            destinationPath: attemptedDestinationPath,
                            result: .failure(error),
                            criticalOperation: criticalOperation,
                            completion: completion
                        )
                    case .success(let currentDetails):
                        self.queue.async {
                            do {
                                let result = try self.writeSnapshot(
                                    detail,
                                    days: dayWindow.days,
                                    currentDetails: currentDetails,
                                    renderingContext: renderingContext,
                                    destination: destination
                                )
                                self.finishAttempt(
                                    snapshotID: detail.snapshot.id,
                                    destinationPath: result.files.first?.deletingLastPathComponent().path
                                        ?? attemptedDestinationPath,
                                    result: .success(result),
                                    criticalOperation: criticalOperation,
                                    completion: completion
                                )
                            } catch {
                                self.finishAttempt(
                                    snapshotID: detail.snapshot.id,
                                    destinationPath: attemptedDestinationPath,
                                    result: .failure(error),
                                    criticalOperation: criticalOperation,
                                    completion: completion
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    private func finishAttempt(
        snapshotID: Int64?,
        destinationPath: String,
        result: Result<ReviewMarkdownExportResult, Error>,
        criticalOperation: ArchiveCriticalOperationCoordinator.Lease,
        completion: @escaping (Result<ReviewMarkdownExportResult, Error>) -> Void
    ) {
        let status: ExportRecordStatus
        let fileCount: Int
        let errorMessage: String?
        switch result {
        case .success(let value):
            status = .succeeded
            fileCount = value.files.count
            errorMessage = nil
        case .failure(let error):
            status = .failed
            fileCount = (error as? ReviewMarkdownExportError)?.writtenFileCount ?? 0
            errorMessage = UserFacingErrorMessage.message(for: error)
        }

        exportRecordWriter(
            snapshotID,
            .markdown,
            destinationPath,
            fileCount,
            Date(),
            status,
            errorMessage
        ) { historyResult in
            defer { criticalOperation.finish() }
            if case .failure(let error) = historyResult {
                AppLogger.log(
                    "Reviewed Markdown export history was not saved: \(UserFacingErrorMessage.technicalDescription(for: error))",
                    category: "db"
                )
                switch result {
                case .success(let value):
                    completion(.success(value.addingHistoryWarning(
                        UserFacingErrorMessage.message(for: error)
                    )))
                case .failure(let exportError):
                    completion(.failure(ReviewMarkdownExportError.historyWriteFailed(
                        exportError: UserFacingErrorMessage.technicalDescription(for: exportError),
                        historyError: UserFacingErrorMessage.technicalDescription(for: error)
                    )))
                }
                return
            }
            completion(result)
        }
    }

    private func writeSnapshot(
        _ detail: ReviewSnapshotDetail,
        days: [Date],
        currentDetails: [ReviewSnapshotDetail],
        renderingContext: ReviewMarkdownRenderingContext,
        destination: ReportFolderSelectionSnapshot
    ) throws -> ReviewMarkdownExportResult {
        guard !detail.blocks.isEmpty || !detail.notes.isEmpty else {
            throw ReviewMarkdownExportError.noBlocks
        }
        guard let bookmarkData = destination.bookmarkData else {
            throw ReviewMarkdownExportError.noFolderSelected
        }

        do {
            return try folderAccessCoordinator.withAccess(
                bookmarkData: bookmarkData,
                sandboxed: AppRuntime.isAppSandboxed
            ) { folderURL, metadata in
                if let refreshed = metadata.refreshedBookmarkData {
                    _ = settings.replaceBookmarkData(
                        refreshed,
                        for: .daily,
                        ifCurrent: bookmarkData
                    )
                }
                return try writeSnapshotFiles(
                    detail,
                    days: days,
                    currentDetails: currentDetails,
                    renderingContext: renderingContext,
                    folderURL: folderURL
                )
            }.value
        } catch let error as ReportFolderAccessError {
            switch error {
            case .securityScopeDenied:
                throw ReviewMarkdownExportError.folderPermissionDenied
            case .resolutionFailed, .refreshFailed:
                throw ReviewMarkdownExportError.writeFailed(error.technicalMessage)
            }
        }
    }

    private func writeSnapshotFiles(
        _ detail: ReviewSnapshotDetail,
        days: [Date],
        currentDetails: [ReviewSnapshotDetail],
        renderingContext: ReviewMarkdownRenderingContext,
        folderURL: URL
    ) throws -> ReviewMarkdownExportResult {

        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let documents = dailyDocuments(
            for: days,
            currentDetails: currentDetails,
            renderingContext: renderingContext
        )
        guard !documents.isEmpty else { throw ReviewMarkdownExportError.noBlocks }
        var prepared: [(baseline: CoordinatedFileWriter.Baseline, data: Data)] = []

        for document in documents {
            let url = folderURL.appendingPathComponent("\(document.dayKey).md")
            let writer = ManagedMarkdownBlockWriter(blockID: "daily-\(document.dayKey)")
            do {
                let output: String
                let baseline = try fileWriter.baseline(at: url)
                if let originalData = baseline.originalData {
                    guard let existing = String(data: originalData, encoding: .utf8) else {
                        throw ReviewMarkdownExportError.writeFailed(
                            "The existing export is not valid UTF-8: \(url.path)"
                        )
                    }
                    do {
                        output = try writer.replacingManagedBlock(
                            in: existing,
                            content: document.markdown
                        )
                    } catch let error as ManagedMarkdownBlockWriter.Error {
                        if case .missingDelimiters = error, !document.hasReviews {
                            // This day is part of the immutable review window only so a revision
                            // can clear an older Chronicle projection. A user-owned file with no
                            // matching managed block is unrelated and must remain untouched.
                            continue
                        }
                        throw error
                    }
                } else {
                    // Do not create placeholder files for empty days. Existing managed files are
                    // still rewritten above so a cross-midnight revision cannot leave stale work
                    // duplicated under its former date.
                    guard document.hasReviews else { continue }
                    output = writer.createDocument(content: document.markdown)
                }
                prepared.append((baseline, Data(output.utf8)))
            } catch let error as ManagedMarkdownBlockWriter.Error {
                throw error
            } catch let error as CoordinatedFileWriter.Error {
                throw error
            } catch {
                throw ReviewMarkdownExportError.writeFailed(
                    UserFacingErrorMessage.technicalDescription(for: error)
                )
            }
        }

        guard !prepared.isEmpty else { throw ReviewMarkdownExportError.noBlocks }

        var writtenFiles: [URL] = []
        for item in prepared {
            do {
                try fileWriter.write(item.data, ifUnchanged: item.baseline)
                writtenFiles.append(item.baseline.url)
            } catch {
                if writtenFiles.isEmpty {
                    if let error = error as? CoordinatedFileWriter.Error {
                        throw error
                    }
                    throw ReviewMarkdownExportError.writeFailed(
                        UserFacingErrorMessage.technicalDescription(for: error)
                    )
                }
                throw ReviewMarkdownExportError.partialWrite(
                    writtenFileCount: writtenFiles.count,
                    totalFileCount: prepared.count,
                    message: UserFacingErrorMessage.technicalDescription(for: error)
                )
            }
        }

        return ReviewMarkdownExportResult(
            snapshotID: detail.snapshot.id,
            files: writtenFiles
        )
    }

    private func exportDayWindow(
        for detail: ReviewSnapshotDetail
    ) -> (days: [Date], rangeStart: Int64, rangeEnd: Int64)? {
        let calendar = Calendar.autoupdatingCurrent
        let snapshotStart = detail.snapshot.rangeStart
        let snapshotEnd = detail.snapshot.rangeEnd
        guard snapshotEnd > snapshotStart,
              !detail.blocks.isEmpty || !detail.notes.isEmpty else { return nil }

        var day = calendar.startOfDay(
            for: Date(timeIntervalSince1970: TimeInterval(snapshotStart))
        )
        let finalDay = calendar.startOfDay(
            for: Date(timeIntervalSince1970: TimeInterval(snapshotEnd - 1))
        )
        var days: [Date] = []
        while day <= finalDay {
            days.append(day)
            day = calendar.date(byAdding: .day, value: 1, to: day)
                ?? day.addingTimeInterval(86_400)
        }

        guard let firstDay = days.first, let lastDay = days.last else { return nil }
        let rangeEnd = calendar.date(byAdding: .day, value: 1, to: lastDay)
            ?? lastDay.addingTimeInterval(86_400)
        return (
            days: days,
            rangeStart: Int64(firstDay.timeIntervalSince1970),
            rangeEnd: Int64(rangeEnd.timeIntervalSince1970)
        )
    }

    private func dailyDocuments(
        for days: [Date],
        currentDetails: [ReviewSnapshotDetail],
        renderingContext: ReviewMarkdownRenderingContext
    ) -> [DailyDocument] {
        let calendar = Calendar.autoupdatingCurrent
        var documents: [DailyDocument] = []

        for day in days {
            let nextDay = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            let dayStart = Int64(day.timeIntervalSince1970)
            let dayEnd = Int64(nextDay.timeIntervalSince1970)
            let reviews = currentDetails.compactMap { detail -> DailyReview? in
                let blocks = detail.blocks.compactMap { block -> DailyBlock? in
                    let start = max(block.startTime, dayStart)
                    let end = min(block.endTime, dayEnd)
                    guard end > start else { return nil }
                    return DailyBlock(
                        start: start,
                        end: end,
                        ordinal: block.ordinal,
                        title: block.title,
                        tagName: block.tagName,
                        source: block.source
                    )
                }.sorted {
                    if $0.start != $1.start { return $0.start < $1.start }
                    if $0.end != $1.end { return $0.end < $1.end }
                    return $0.ordinal < $1.ordinal
                }
                let notes = detail.notes.compactMap { note -> DailyNote? in
                    switch note.kind {
                    case .point:
                        guard note.startTime >= dayStart, note.startTime < dayEnd else {
                            return nil
                        }
                        return DailyNote(
                            start: note.startTime,
                            end: nil,
                            ordinal: note.ordinal,
                            kind: note.kind,
                            text: note.text,
                            continuesBefore: false,
                            continuesAfter: false
                        )
                    case .interval:
                        guard let noteEnd = note.endTime else { return nil }
                        let start = max(note.startTime, dayStart)
                        let end = min(noteEnd, dayEnd)
                        guard end > start else { return nil }
                        return DailyNote(
                            start: start,
                            end: end,
                            ordinal: note.ordinal,
                            kind: note.kind,
                            text: note.text,
                            continuesBefore: note.sourceStartTime < start,
                            continuesAfter: note.sourceEndTime == nil
                                || (note.sourceEndTime ?? end) > end
                        )
                    }
                }.sorted {
                    if $0.start != $1.start { return $0.start < $1.start }
                    return $0.ordinal < $1.ordinal
                }
                guard !blocks.isEmpty || !notes.isEmpty else { return nil }
                return DailyReview(
                    snapshotID: detail.snapshot.id,
                    completedAt: detail.snapshot.completedAt,
                    reviewNote: detail.snapshot.overallNote,
                    notesCaptureVersion: detail.snapshot.notesCaptureVersion,
                    blocks: blocks,
                    notes: notes
                )
            }.sorted {
                let lhsStart = min(
                    $0.blocks.first?.start ?? Int64.max,
                    $0.notes.first?.start ?? Int64.max
                )
                let rhsStart = min(
                    $1.blocks.first?.start ?? Int64.max,
                    $1.notes.first?.start ?? Int64.max
                )
                if lhsStart != rhsStart { return lhsStart < rhsStart }
                if $0.completedAt != $1.completedAt { return $0.completedAt < $1.completedAt }
                return $0.snapshotID < $1.snapshotID
            }

            documents.append(DailyDocument(
                dayKey: ReportService.dayKey(for: day),
                markdown: render(reviews: reviews, renderingContext: renderingContext),
                hasReviews: !reviews.isEmpty
            ))
        }
        return documents
    }

    private func render(
        reviews: [DailyReview],
        renderingContext: ReviewMarkdownRenderingContext
    ) -> String {
        var lines = [
            "## \(renderingContext.text("review_markdown.content.title"))",
            ""
        ]

        for (index, review) in reviews.enumerated() {
            if index > 0 { lines.append("") }
            lines.append(
                "### \(String(format: renderingContext.text("review_markdown.content.review"), review.snapshotID))"
            )
            lines.append("")
            let confirmedText = String(
                format: renderingContext.text("review_markdown.content.confirmed"),
                renderingContext.timestampText(
                    for: Date(timeIntervalSince1970: TimeInterval(review.completedAt))
                )
            )
            lines.append("> \(confirmedText)")
            lines.append("")
            for block in review.blocks {
                let start = renderingContext.timeText(for: block.start)
                let end = renderingContext.timeText(for: block.end)
                let tag = block.tagName.flatMap { value -> String? in
                    let safeTag = Self.markdownTag(value)
                    return safeTag.isEmpty ? nil : " · #\(safeTag)"
                } ?? ""
                let sourceKey = block.source == .manual
                    ? "review_markdown.content.source.manual"
                    : "review_markdown.content.source.automatic"
                let source = renderingContext.text(sourceKey)
                lines.append("- **\(start)–\(end)** \(ReportService.escapeUntrustedMarkdownInline(block.title))\(tag) · _\(source)_")
            }
            if review.notesCaptureVersion == nil {
                lines.append(contentsOf: [
                    "",
                    "> \(renderingContext.text("review_markdown.content.legacy_notes_unavailable"))"
                ])
            } else if !review.notes.isEmpty {
                lines.append(contentsOf: [
                    "",
                    "#### \(renderingContext.text("review_markdown.content.notes"))",
                    ""
                ])
                for note in review.notes {
                    let start = renderingContext.timeText(for: note.start)
                    let time: String
                    if let end = note.end {
                        time = "\(start)–\(renderingContext.timeText(for: end))"
                    } else {
                        time = start
                    }
                    let kindKey = note.kind == .point
                        ? "review_markdown.content.note.point"
                        : "review_markdown.content.note.interval"
                    var continuation: [String] = []
                    if note.continuesBefore {
                        continuation.append(renderingContext.text(
                            "review_markdown.content.note.continues_before"
                        ))
                    }
                    if note.continuesAfter {
                        continuation.append(renderingContext.text(
                            "review_markdown.content.note.continues_after"
                        ))
                    }
                    let continuationText = continuation.isEmpty
                        ? ""
                        : " · _\(continuation.joined(separator: ", "))_"
                    lines.append(
                        "- **\(time)** \(ReportService.escapeUntrustedMarkdownInline(note.text)) · _\(renderingContext.text(kindKey))_\(continuationText)"
                    )
                }
            }
            if let reviewNote = review.reviewNote, !reviewNote.isEmpty {
                lines.append(contentsOf: [
                    "",
                    "#### \(renderingContext.text("review_markdown.content.review_note"))",
                    "",
                    reviewNote
                ])
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func markdownTag(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = ""
        var lastWasSeparator = false
        for character in trimmed {
            if character.isLetter || character.isNumber || character == "_" || character == "-" {
                result.append(character)
                lastWasSeparator = false
            } else if !lastWasSeparator {
                result.append("-")
                lastWasSeparator = true
            }
        }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    private struct DailyDocument {
        let dayKey: String
        let markdown: String
        let hasReviews: Bool
    }

    private struct DailyBlock {
        let start: Int64
        let end: Int64
        let ordinal: Int
        let title: String
        let tagName: String?
        let source: WorkBlockSource
    }

    private struct DailyReview {
        let snapshotID: Int64
        let completedAt: Int64
        let reviewNote: String?
        let notesCaptureVersion: Int?
        let blocks: [DailyBlock]
        let notes: [DailyNote]
    }

    private struct DailyNote {
        let start: Int64
        let end: Int64?
        let ordinal: Int
        let kind: ReviewNoteKind
        let text: String
        let continuesBefore: Bool
        let continuesAfter: Bool
    }

}
