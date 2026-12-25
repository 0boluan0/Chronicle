import Darwin
import CryptoKit
import Foundation
import SQLCipher
import XCTest
@testable import Chronicle

@MainActor
final class ExportHistoryTests: XCTestCase {
    func testCompleteExportHistoryReadsMoreThanFiveHundredRecordsInStableNewestFirstOrder() throws {
        let databaseURL = temporaryDatabaseURL("complete-history")
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            removeDatabase(at: databaseURL)
        }
        try database.openDatabaseIfNeeded()

        try database.execute(sql: """
        WITH RECURSIVE generated(sequence) AS (
            SELECT 0
            UNION ALL
            SELECT sequence + 1 FROM generated WHERE sequence < 600
        )
        INSERT INTO ExportRecords (
            snapshot_id, format, destination_path, file_count, exported_at, status, error_message
        )
        SELECT
            NULL,
            'markdown',
            '/tmp/complete-history-' || sequence,
            sequence % 4,
            10000 + CAST(sequence / 2 AS INTEGER),
            CASE WHEN sequence % 2 = 0 THEN 'succeeded' ELSE 'failed' END,
            CASE WHEN sequence % 2 = 0 THEN NULL ELSE 'generated failure ' || sequence END
        FROM generated;
        """)

        let allRecords = try awaitResult("fetch complete export history") { completion in
            database.fetchExportRecords(completion: completion)
        }.get()
        XCTAssertEqual(allRecords.count, 601)
        XCTAssertEqual(
            allRecords.map(\.destinationPath),
            (0...600).reversed().map { "/tmp/complete-history-\($0)" }
        )

        let recentRecords = try awaitResult("fetch explicit recent export history") { completion in
            database.fetchRecentExportRecords(limit: 7, completion: completion)
        }.get()
        XCTAssertEqual(recentRecords, Array(allRecords.prefix(7)))
    }

    func testExportHistoryMigrationDAOOrderingAndSnapshotDeletion() throws {
        let databaseURL = temporaryDatabaseURL("dao")
        defer { removeDatabase(at: databaseURL) }
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        try database.openDatabaseIfNeeded()

        XCTAssertTrue(try database.tableExists("ExportRecords"))
        XCTAssertTrue(try database.fetchAppliedMigrationIds().contains("2026_08_export_history"))
        XCTAssertTrue(
            try database.fetchIndexNames(table: "ExportRecords")
                .contains("idx_export_records_exported_at")
        )

        try database.execute(sql: """
        INSERT INTO ReviewSnapshots (
            range_start, range_end, completed_at, overall_note, checkpoint_after,
            revision_of_id, evidence_deleted_at
        ) VALUES (100, 200, 201, NULL, 200, NULL, NULL);
        """)
        let snapshotID = sqlite3_last_insert_rowid(database.db)

        let succeeded = try awaitResult("record successful export") { completion in
            database.recordExport(
                snapshotID: snapshotID,
                format: .markdown,
                destinationPath: "/tmp/chronicle-export",
                fileCount: 2,
                exportedAt: Date(timeIntervalSince1970: 100),
                status: .succeeded,
                errorMessage: nil,
                completion: completion
            )
        }.get()
        XCTAssertEqual(succeeded.snapshotId, snapshotID)
        XCTAssertEqual(succeeded.fileCount, 2)

        try database.execute(sql: "DELETE FROM ReviewSnapshots WHERE id = \(snapshotID);")

        _ = try awaitResult("record failed export") { completion in
            database.recordExport(
                snapshotID: nil,
                format: .markdown,
                destinationPath: "",
                fileCount: 0,
                exportedAt: Date(timeIntervalSince1970: 200),
                status: .failed,
                errorMessage: "No destination selected",
                completion: completion
            )
        }.get()

        let records = try awaitResult("fetch export history") { completion in
            database.fetchRecentExportRecords(limit: 10, completion: completion)
        }.get()
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(records.map(\.status), [.failed, .succeeded])
        XCTAssertEqual(records.first?.errorMessage, "No destination selected")
        XCTAssertNil(records.last?.snapshotId, "ON DELETE SET NULL must retain export history")
        XCTAssertEqual(
            try awaitResult("fetch zero export records") { completion in
                database.fetchRecentExportRecords(limit: 0, completion: completion)
            }.get(),
            []
        )

        close(database)
    }

    func testReviewedMarkdownAttemptsPersistFailureAndSuccess() throws {
        let databaseURL = temporaryDatabaseURL("service")
        let exportDirectory = temporaryDirectoryURL("service-files")
        let defaultsName = "chronicle-export-history-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer {
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        let snapshot = try createReviewedSnapshot(in: database)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        let service = ReviewMarkdownExportService.makeTestInstance(
            database: database,
            settings: settings,
            languageIdentifier: "zh-Hans"
        )

        let failedResult = awaitResult("export without folder") { completion in
            service.exportSnapshot(id: snapshot.snapshot.id, completion: completion)
        }
        XCTAssertThrowsError(try failedResult.get()) { error in
            XCTAssertEqual(error as? ReviewMarkdownExportError, .noFolderSelected)
        }

        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        try settings.updateDailyFolderBookmark(url: exportDirectory)
        let successfulResult = try awaitResult("export reviewed Markdown") { completion in
            service.exportSnapshot(id: snapshot.snapshot.id, completion: completion)
        }.get()
        XCTAssertEqual(successfulResult.snapshotID, snapshot.snapshot.id)
        XCTAssertEqual(successfulResult.files.count, 1)
        XCTAssertNil(successfulResult.historyWarning)
        XCTAssertTrue(successfulResult.files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        let localizedMarkdown = try String(
            contentsOf: try XCTUnwrap(successfulResult.files.first),
            encoding: .utf8
        )
        XCTAssertTrue(localizedMarkdown.contains("## Chronicle 工作日志"))
        XCTAssertTrue(localizedMarkdown.contains("### 复盘 #\(snapshot.snapshot.id)"))
        XCTAssertTrue(localizedMarkdown.contains("> 确认于 "))
        XCTAssertTrue(localizedMarkdown.contains("_自动_"))
        XCTAssertFalse(localizedMarkdown.contains("Chronicle work log"))
        XCTAssertFalse(localizedMarkdown.contains("### Review #"))
        XCTAssertFalse(localizedMarkdown.contains("> Confirmed "))
        XCTAssertFalse(localizedMarkdown.contains("_automatic_"))

        let records = try awaitResult("fetch attempted exports") { completion in
            database.fetchRecentExportRecords(limit: 10, completion: completion)
        }.get()
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(records.map(\.status), [.succeeded, .failed])
        XCTAssertEqual(records[0].snapshotId, snapshot.snapshot.id)
        XCTAssertEqual(records[0].format, .markdown)
        XCTAssertEqual(
            URL(fileURLWithPath: records[0].destinationPath).resolvingSymlinksInPath().path,
            exportDirectory.resolvingSymlinksInPath().path
        )
        XCTAssertEqual(records[0].fileCount, 1)
        XCTAssertNil(records[0].errorMessage)
        XCTAssertEqual(records[1].snapshotId, snapshot.snapshot.id)
        XCTAssertEqual(records[1].destinationPath, "")
        XCTAssertEqual(records[1].fileCount, 0)
        XCTAssertNotNil(records[1].errorMessage)

        close(database)
    }

    func testReviewedMarkdownExportPinsFolderSelectedWhenTheUserStartsIt() throws {
        let databaseURL = temporaryDatabaseURL("reviewed-destination-snapshot")
        let originalDirectory = temporaryDirectoryURL("reviewed-destination-original")
        let replacementDirectory = temporaryDirectoryURL("reviewed-destination-replacement")
        let defaultsName = "chronicle-reviewed-destination-snapshot-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: originalDirectory)
            try? FileManager.default.removeItem(at: replacementDirectory)
            removeDatabase(at: databaseURL)
        }

        try FileManager.default.createDirectory(at: originalDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: replacementDirectory, withIntermediateDirectories: true)
        let snapshot = try createReviewedSnapshot(in: database)
        let originalBookmark = Data("reviewed-original".utf8)
        let replacementBookmark = Data("reviewed-replacement".utf8)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        settings.dailyFolderBookmark = originalBookmark
        let coordinator = ReportFolderAccessCoordinator(
            bookmarkResolver: { data, _ in
                let url: URL
                if data == originalBookmark {
                    url = originalDirectory
                } else if data == replacementBookmark {
                    url = replacementDirectory
                } else {
                    throw NSError(domain: "reviewed-destination-snapshot", code: 1)
                }
                return .init(url: url, isStale: false)
            },
            bookmarkRefresher: { _, _ in Data() },
            securityScopeStarter: { _ in true },
            securityScopeStopper: { _ in }
        )
        let exportQueue = DispatchQueue(label: "chronicle-tests.reviewed-destination-snapshot")
        exportQueue.suspend()
        let service = ReviewMarkdownExportService.makeTestInstance(
            database: database,
            settings: settings,
            folderAccessCoordinator: coordinator,
            queue: exportQueue
        )

        let result = awaitResult("export to the admitted reviewed folder") { completion in
            service.exportSnapshot(id: snapshot.snapshot.id, completion: completion)
            settings.dailyFolderBookmark = replacementBookmark
            exportQueue.resume()
        }
        let exported = try result.get()
        XCTAssertTrue(exported.files.allSatisfy {
            $0.deletingLastPathComponent().standardizedFileURL == originalDirectory.standardizedFileURL
        })
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: replacementDirectory.path).isEmpty)
    }

    func testCSVExportPinsDestinationAndDoesNotPublishDiagnosticsForAReplacementFolder() throws {
        let databaseURL = temporaryDatabaseURL("csv-destination-snapshot")
        let originalDirectory = temporaryDirectoryURL("csv-destination-original")
        let replacementDirectory = temporaryDirectoryURL("csv-destination-replacement")
        let defaultsName = "chronicle-csv-destination-snapshot-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: originalDirectory)
            try? FileManager.default.removeItem(at: replacementDirectory)
            removeDatabase(at: databaseURL)
        }

        try FileManager.default.createDirectory(at: originalDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: replacementDirectory, withIntermediateDirectories: true)
        let originalBookmark = Data("csv-original".utf8)
        let replacementBookmark = Data("csv-replacement".utf8)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        settings.csvFolderBookmark = originalBookmark
        let coordinator = ReportFolderAccessCoordinator(
            bookmarkResolver: { data, _ in
                let url: URL
                if data == originalBookmark {
                    url = originalDirectory
                } else if data == replacementBookmark {
                    url = replacementDirectory
                } else {
                    throw NSError(domain: "csv-destination-snapshot", code: 1)
                }
                return .init(url: url, isStale: false)
            },
            bookmarkRefresher: { _, _ in Data() },
            securityScopeStarter: { _ in true },
            securityScopeStopper: { _ in }
        )
        let exportQueue = DispatchQueue(label: "chronicle-tests.csv-destination-snapshot")
        exportQueue.suspend()
        let service = ReportService.makeTestInstance(
            database: database,
            settings: settings,
            folderAccessCoordinator: coordinator,
            queue: exportQueue
        )
        let date = try XCTUnwrap(
            Calendar.current.date(from: DateComponents(year: 2025, month: 1, day: 15, hour: 12))
        )
        let range = CSVExportRange.day(date)

        let result = awaitResult("export to the admitted CSV folder") { completion in
            XCTAssertTrue(service.exportCSV(range: range, completion: completion))
            settings.csvFolderBookmark = replacementBookmark
            settings.csvDiagnostics = ReportExportDiagnostics(
                resolvedURL: "replacement-folder-diagnostics",
                bookmarkStale: false,
                startAccessing: nil,
                userFacingErrorMessage: nil
            )
            exportQueue.resume()
        }
        let exported = try result.get()
        XCTAssertEqual(
            exported.fileURL.deletingLastPathComponent().standardizedFileURL,
            originalDirectory.standardizedFileURL
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: replacementDirectory.appendingPathComponent(range.fileName).path
            )
        )
        XCTAssertEqual(settings.csvDiagnostics?.resolvedURL, "replacement-folder-diagnostics")
    }

    func testReviewedMarkdownPreservesRegionalDateAndHourPreferences() throws {
        let databaseURL = temporaryDatabaseURL("regional-locale")
        let exportDirectory = temporaryDirectoryURL("regional-locale-files")
        let defaultsName = "chronicle-export-history-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        let snapshot = try createReviewedSnapshot(in: database)
        try FileManager.default.createDirectory(
            at: exportDirectory,
            withIntermediateDirectories: true
        )
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        try settings.updateDailyFolderBookmark(url: exportDirectory)

        let baseLocale = Locale(identifier: "en_GB@hours=h12")
        let resolvedLocale = AppLanguageLocale.resolve(
            languageIdentifier: "en",
            preserving: baseLocale
        )
        let service = ReviewMarkdownExportService.makeTestInstance(
            database: database,
            settings: settings,
            languageIdentifier: "en",
            baseLocale: baseLocale
        )
        let export = try awaitResult("export review with regional locale") { completion in
            service.exportSnapshot(id: snapshot.snapshot.id, completion: completion)
        }.get()
        let markdown = try String(
            contentsOf: try XCTUnwrap(export.files.first),
            encoding: .utf8
        )

        let timestampFormatter = DateFormatter()
        timestampFormatter.dateStyle = .medium
        timestampFormatter.timeStyle = .short
        timestampFormatter.locale = resolvedLocale
        timestampFormatter.timeZone = .autoupdatingCurrent
        let expectedTimestamp = timestampFormatter.string(
            from: Date(timeIntervalSince1970: TimeInterval(snapshot.snapshot.completedAt))
        )
        XCTAssertTrue(markdown.contains("> Confirmed \(expectedTimestamp)"))

        let timeFormatter = DateFormatter()
        timeFormatter.locale = resolvedLocale
        timeFormatter.timeZone = .autoupdatingCurrent
        timeFormatter.setLocalizedDateFormatFromTemplate("j:mm")
        let block = try XCTUnwrap(snapshot.blocks.first)
        let expectedRange = "\(timeFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(block.startTime))))–\(timeFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(block.endTime))))"
        XCTAssertTrue(markdown.contains(expectedRange))
    }

    func testReviewedTagMeaningSurvivesRenameAndDeletionInSnapshotHistoryAndMarkdown() throws {
        let databaseURL = temporaryDatabaseURL("frozen-tag")
        let exportDirectory = temporaryDirectoryURL("frozen-tag-files")
        let defaultsName = "chronicle-frozen-reviewed-tag-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        let originalName = "Frozen Focus"
        let renamedName = "Renamed Focus"
        let tagID = try awaitResult("create tag to freeze") { completion in
            database.insertTag(name: originalName, color: "#123456", completion: completion)
        }.get()
        _ = try awaitResult("create tagged reviewed draft") { completion in
            database.replaceDraftWorkBlocks(
                rangeStart: 2_000,
                rangeEnd: 2_200,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 2_000,
                        endTime: 2_100,
                        algorithmVersion: "frozen-tag-v1",
                        inferredTitle: "Keep historical meaning",
                        inferredTagId: tagID
                    )
                ],
                completion: completion
            )
        }.get()
        let pointNoteID = try awaitResult("create point note to freeze") { completion in
            database.insertMarker(
                timestamp: 2_020,
                text: "Frozen decision note",
                completion: completion
            )
        }.get()
        let intervalNoteID = try awaitResult("create interval note to freeze") { completion in
            database.insertMarkerSpan(
                startTime: 2_040,
                text: "Frozen customer context",
                completion: completion
            )
        }.get()
        XCTAssertEqual(
            try awaitResult("finish interval note to freeze") { completion in
                database.endMarkerSpan(
                    id: intervalNoteID,
                    endTime: 2_080,
                    completion: completion
                )
            }.get(),
            1
        )
        let snapshot = try awaitResult("complete tagged review") { completion in
            database.completeReview(
                rangeStart: 2_000,
                rangeEnd: 2_200,
                completedAt: Date(timeIntervalSince1970: 2_201),
                completion: completion
            )
        }.get()
        XCTAssertEqual(snapshot.blocks.first?.tagId, tagID)
        XCTAssertEqual(snapshot.blocks.first?.tagName, originalName)
        XCTAssertEqual(snapshot.notes.map(\.text), [
            "Frozen decision note",
            "Frozen customer context"
        ])

        _ = try awaitResult("rename tag after review") { completion in
            database.updateTag(
                tag: TagRow(id: tagID, name: renamedName, color: "#654321"),
                completion: completion
            )
        }.get()
        let afterRename = try XCTUnwrap(try awaitResult("fetch snapshot after tag rename") { completion in
            database.fetchReviewSnapshot(id: snapshot.snapshot.id, completion: completion)
        }.get())
        XCTAssertEqual(afterRename.blocks.first?.tagId, tagID)
        XCTAssertEqual(afterRename.blocks.first?.tagName, originalName)

        _ = try awaitResult("delete tag after review") { completion in
            database.deleteTag(id: tagID, completion: completion)
        }.get()
        let afterDeletion = try XCTUnwrap(try awaitResult("fetch snapshot after tag deletion") { completion in
            database.fetchReviewSnapshot(id: snapshot.snapshot.id, completion: completion)
        }.get())
        XCTAssertNil(afterDeletion.blocks.first?.tagId)
        XCTAssertEqual(afterDeletion.blocks.first?.tagName, originalName)

        _ = try awaitResult("delete live point note after review") { completion in
            database.deleteMarker(id: pointNoteID, completion: completion)
        }.get()
        _ = try awaitResult("delete live interval note after review") { completion in
            database.deleteMarkerSpan(id: intervalNoteID, completion: completion)
        }.get()
        let frozenAfterLiveDeletion = try XCTUnwrap(
            try awaitResult("fetch frozen notes after live deletion") { completion in
                database.fetchReviewSnapshot(id: snapshot.snapshot.id, completion: completion)
            }.get()
        )
        XCTAssertEqual(frozenAfterLiveDeletion.notes, snapshot.notes)
        let frozenNoteHistory = try awaitResult("fetch frozen note history after live deletion") { completion in
            database.fetchReviewNoteHistory(
                rangeStart: 2_000,
                rangeEnd: 2_200,
                completion: completion
            )
        }.get()
        XCTAssertEqual(frozenNoteHistory, snapshot.notes)

        let history = try awaitResult("fetch timeline history after tag deletion") { completion in
            database.fetchWorkBlockHistory(
                rangeStart: 2_000,
                rangeEnd: 2_200,
                completion: completion
            )
        }.get()
        XCTAssertEqual(history.count, 1)
        XCTAssertTrue(history[0].isReviewed)
        XCTAssertNil(history[0].tagId)
        XCTAssertEqual(history[0].tagName, originalName)

        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        try settings.updateDailyFolderBookmark(url: exportDirectory)
        let service = ReviewMarkdownExportService.makeTestInstance(
            database: database,
            settings: settings
        )
        let export = try awaitResult("export snapshot with deleted source tag") { completion in
            service.exportSnapshot(id: snapshot.snapshot.id, completion: completion)
        }.get()
        let markdownURL = try XCTUnwrap(export.files.first)
        let markdown = try String(contentsOf: markdownURL, encoding: .utf8)
        XCTAssertTrue(markdown.contains("#Frozen-Focus"))
        XCTAssertFalse(markdown.contains("#Renamed-Focus"))
        XCTAssertTrue(markdown.contains("Frozen decision note"))
        XCTAssertTrue(markdown.contains("Frozen customer context"))
        XCTAssertTrue(markdown.contains("point note"))
        XCTAssertTrue(markdown.contains("interval note"))
    }

    func testReviewedMarkdownRebuildsDayFromAllCurrentLeavesWithoutTouchingUserContent() throws {
        let databaseURL = temporaryDatabaseURL("same-day-leaves")
        let exportDirectory = temporaryDirectoryURL("same-day-leaves-files")
        let defaultsName = "chronicle-reviewed-day-projection-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(makeTestDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        let calendar = Calendar.current
        let day = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2025,
            month: 1,
            day: 15,
            hour: 12
        )))
        let dayStart = calendar.startOfDay(for: day)
        func timestamp(hour: Int, minute: Int = 0) throws -> Int64 {
            let date = try XCTUnwrap(calendar.date(
                byAdding: DateComponents(hour: hour, minute: minute),
                to: dayStart
            ))
            return Int64(date.timeIntervalSince1970)
        }

        let firstRangeStart = try timestamp(hour: 9)
        let firstRangeEnd = try timestamp(hour: 10)
        let firstBlockStart = try timestamp(hour: 9, minute: 5)
        let firstBlockEnd = try timestamp(hour: 9, minute: 25)
        _ = try awaitResult("create first same-day draft") { completion in
            database.replaceDraftWorkBlocks(
                rangeStart: firstRangeStart,
                rangeEnd: firstRangeEnd,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: firstBlockStart,
                        endTime: firstBlockEnd,
                        algorithmVersion: "same-day-first-v1",
                        inferredTitle: "First reviewed block"
                    )
                ],
                completion: completion
            )
        }.get()
        let firstSnapshot = try awaitResult("complete first same-day review") { completion in
            database.completeReview(
                rangeStart: firstRangeStart,
                rangeEnd: firstRangeEnd,
                overallNote: "First original note",
                completedAt: Date(timeIntervalSince1970: TimeInterval(firstRangeEnd)),
                completion: completion
            )
        }.get()

        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        try settings.updateDailyFolderBookmark(url: exportDirectory)
        let service = ReviewMarkdownExportService.makeTestInstance(
            database: database,
            settings: settings
        )
        let firstExport = try awaitResult("export first same-day review") { completion in
            service.exportSnapshot(id: firstSnapshot.snapshot.id, completion: completion)
        }.get()
        let canonicalURL = try XCTUnwrap(firstExport.files.first)
        let initialMarkdown = try String(contentsOf: canonicalURL, encoding: .utf8)
        let userSuffix = "\n\n# User-authored notes\nKeep this exact text.\n"
        try (initialMarkdown + userSuffix).write(to: canonicalURL, atomically: true, encoding: .utf8)

        let secondRangeStart = firstRangeEnd
        let secondRangeEnd = try timestamp(hour: 11)
        let secondBlockStart = try timestamp(hour: 10, minute: 10)
        let secondBlockEnd = try timestamp(hour: 10, minute: 35)
        _ = try awaitResult("create second same-day draft") { completion in
            database.replaceDraftWorkBlocks(
                rangeStart: secondRangeStart,
                rangeEnd: secondRangeEnd,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: secondBlockStart,
                        endTime: secondBlockEnd,
                        algorithmVersion: "same-day-second-v1",
                        inferredTitle: "Second reviewed block"
                    )
                ],
                completion: completion
            )
        }.get()
        let secondSnapshot = try awaitResult("complete second same-day review") { completion in
            database.completeReview(
                rangeStart: secondRangeStart,
                rangeEnd: secondRangeEnd,
                overallNote: "Second leaf note",
                completedAt: Date(timeIntervalSince1970: TimeInterval(secondRangeEnd)),
                completion: completion
            )
        }.get()

        let firstPreview = try awaitResult("preview first review revision") { completion in
            database.fetchReviewRevisionPreview(
                snapshotID: firstSnapshot.snapshot.id,
                completion: completion
            )
        }.get()
        let revisionCompletedAt = try timestamp(hour: 11, minute: 5)
        let firstRevision = try awaitResult("commit first review revision") { completion in
            database.commitReviewRevision(
                revisingSnapshotID: firstSnapshot.snapshot.id,
                input: ReviewRevisionInput(
                    overallNote: "First revised leaf note",
                    blocks: firstPreview.proposedRevision.blocks
                ),
                completedAt: Date(timeIntervalSince1970: TimeInterval(revisionCompletedAt)),
                completion: completion
            )
        }.get()

        let pendingRangeEnd = try timestamp(hour: 12)
        let pendingBlockStart = try timestamp(hour: 11, minute: 10)
        let pendingBlockEnd = try timestamp(hour: 11, minute: 30)
        _ = try awaitResult("create pending same-day draft") { completion in
            database.replaceDraftWorkBlocks(
                rangeStart: secondRangeEnd,
                rangeEnd: pendingRangeEnd,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: pendingBlockStart,
                        endTime: pendingBlockEnd,
                        algorithmVersion: "same-day-pending-v1",
                        inferredTitle: "Pending block must stay out"
                    )
                ],
                completion: completion
            )
        }.get()

        let secondExport = try awaitResult("export second same-day review") { completion in
            service.exportSnapshot(id: secondSnapshot.snapshot.id, completion: completion)
        }.get()
        XCTAssertEqual(secondExport.files, [canonicalURL])
        let rebuiltMarkdown = try String(contentsOf: canonicalURL, encoding: .utf8)
        XCTAssertEqual(occurrences(of: "First reviewed block", in: rebuiltMarkdown), 1)
        XCTAssertEqual(occurrences(of: "Second reviewed block", in: rebuiltMarkdown), 1)
        XCTAssertTrue(rebuiltMarkdown.contains("### Review #\(firstRevision.snapshot.id)"))
        XCTAssertTrue(rebuiltMarkdown.contains("### Review #\(secondSnapshot.snapshot.id)"))
        XCTAssertTrue(rebuiltMarkdown.contains("First revised leaf note"))
        XCTAssertTrue(rebuiltMarkdown.contains("Second leaf note"))
        XCTAssertFalse(rebuiltMarkdown.contains("First original note"))
        XCTAssertFalse(rebuiltMarkdown.contains("Pending block must stay out"))
        XCTAssertTrue(rebuiltMarkdown.hasSuffix(userSuffix))

        let reportService = ReportService.makeTestInstance(database: database, settings: settings)
        let legacyReport = try awaitResult("export isolated template daily report") { completion in
            reportService.generateDailyReport(
                date: day,
                notes: "Template report note",
                completion: completion
            )
        }.get()
        let dayKey = ReportService.dayKey(for: day)
        XCTAssertEqual(canonicalURL.lastPathComponent, "\(dayKey).md")
        XCTAssertEqual(legacyReport.fileURL.lastPathComponent, "\(dayKey)-report.md")
        XCTAssertNotEqual(legacyReport.fileURL, canonicalURL)
        XCTAssertEqual(try String(contentsOf: canonicalURL, encoding: .utf8), rebuiltMarkdown)
        let legacyMarkdown = try String(contentsOf: legacyReport.fileURL, encoding: .utf8)
        XCTAssertTrue(legacyMarkdown.contains("chronicle:managed:start id=\"report-daily-\(dayKey)\""))

        let history = try awaitResult("fetch both reviewed export attempts") { completion in
            database.fetchRecentExportRecords(limit: 10, completion: completion)
        }.get()
        XCTAssertEqual(history.map(\.snapshotId), [secondSnapshot.snapshot.id, firstSnapshot.snapshot.id])
        XCTAssertTrue(history.allSatisfy { $0.status == .succeeded })
    }

    func testReviewedMarkdownCrossDayRevisionClearsStaleManagedDayWithoutTouchingUserContent() throws {
        let databaseURL = temporaryDatabaseURL("cross-day-revision-projection")
        let exportDirectory = temporaryDirectoryURL("cross-day-revision-projection-files")
        let defaultsName = "chronicle-reviewed-day-projection-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(makeTestDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let firstDay = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2025,
            month: 1,
            day: 15
        )))
        func timestamp(dayOffset: Int, hour: Int, minute: Int = 0) throws -> Int64 {
            let date = try XCTUnwrap(calendar.date(
                byAdding: DateComponents(day: dayOffset, hour: hour, minute: minute),
                to: firstDay
            ))
            return Int64(date.timeIntervalSince1970)
        }

        let rangeStart = try timestamp(dayOffset: 0, hour: 23)
        let rangeEnd = try timestamp(dayOffset: 1, hour: 1)
        let originalStart = try timestamp(dayOffset: 0, hour: 23, minute: 30)
        let originalEnd = try timestamp(dayOffset: 1, hour: 0, minute: 30)
        _ = try awaitResult("create cross-day revision draft") { completion in
            database.replaceDraftWorkBlocks(
                rangeStart: rangeStart,
                rangeEnd: rangeEnd,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: originalStart,
                        endTime: originalEnd,
                        algorithmVersion: "cross-day-revision-v1",
                        inferredTitle: "Original cross-midnight work"
                    )
                ],
                completion: completion
            )
        }.get()
        let original = try awaitResult("complete cross-day revision review") { completion in
            database.completeReview(
                rangeStart: rangeStart,
                rangeEnd: rangeEnd,
                completedAt: Date(timeIntervalSince1970: TimeInterval(rangeEnd)),
                completion: completion
            )
        }.get()

        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        try settings.updateDailyFolderBookmark(url: exportDirectory)
        let service = ReviewMarkdownExportService.makeTestInstance(
            database: database,
            settings: settings
        )
        let originalExport = try awaitResult("export original cross-day review") { completion in
            service.exportSnapshot(id: original.snapshot.id, completion: completion)
        }.get()
        XCTAssertEqual(originalExport.files.count, 2)

        let secondDay = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: firstDay))
        let firstDayURL = exportDirectory.appendingPathComponent(
            "\(ReportService.dayKey(for: firstDay)).md"
        )
        let secondDayURL = exportDirectory.appendingPathComponent(
            "\(ReportService.dayKey(for: secondDay)).md"
        )
        let firstDayBeforeRevision = try String(contentsOf: firstDayURL, encoding: .utf8)
        let userSuffix = "\n\n# User-owned first-day notes\nKeep this after revision.\n"
        try (firstDayBeforeRevision + userSuffix).write(
            to: firstDayURL,
            atomically: true,
            encoding: .utf8
        )

        let sourceBlock = try XCTUnwrap(original.blocks.first)
        let movedStart = try timestamp(dayOffset: 1, hour: 0, minute: 10)
        let movedEnd = try timestamp(dayOffset: 1, hour: 0, minute: 40)
        let revision = try awaitResult("move reviewed block across midnight") { completion in
            database.commitReviewRevision(
                revisingSnapshotID: original.snapshot.id,
                input: ReviewRevisionInput(
                    overallNote: "Moved after midnight",
                    blocks: [
                        ReviewRevisionBlockInput(
                            sourceSnapshotBlockIds: [sourceBlock.id],
                            startTime: movedStart,
                            endTime: movedEnd,
                            title: "Moved after midnight work"
                        )
                    ]
                ),
                completedAt: Date(timeIntervalSince1970: TimeInterval(rangeEnd + 60)),
                completion: completion
            )
        }.get()

        let revisedExport = try awaitResult("export moved cross-day revision") { completion in
            service.exportSnapshot(id: revision.snapshot.id, completion: completion)
        }.get()
        XCTAssertEqual(
            revisedExport.files.map { $0.resolvingSymlinksInPath() },
            [firstDayURL, secondDayURL].map { $0.resolvingSymlinksInPath() }
        )

        let firstDayAfterRevision = try String(contentsOf: firstDayURL, encoding: .utf8)
        XCTAssertFalse(firstDayAfterRevision.contains("Original cross-midnight work"))
        XCTAssertFalse(firstDayAfterRevision.contains("Moved after midnight work"))
        XCTAssertTrue(firstDayAfterRevision.hasSuffix(userSuffix))

        let secondDayAfterRevision = try String(contentsOf: secondDayURL, encoding: .utf8)
        XCTAssertFalse(secondDayAfterRevision.contains("Original cross-midnight work"))
        XCTAssertEqual(occurrences(of: "Moved after midnight work", in: secondDayAfterRevision), 1)

        let latestHistory = try awaitResult("fetch revised cross-day export receipt") { completion in
            database.fetchRecentExportRecords(limit: 1, completion: completion)
        }.get()
        XCTAssertEqual(latestHistory.first?.snapshotId, revision.snapshot.id)
        XCTAssertEqual(latestHistory.first?.status, .succeeded)
        XCTAssertEqual(latestHistory.first?.fileCount, 2)
    }

    func testHistoryWriteFailureReturnsSuccessfulFilesWithVisibleWarning() throws {
        struct HistoryWriteError: LocalizedError {
            var errorDescription: String? { "synthetic history failure" }
        }

        let databaseURL = temporaryDatabaseURL("best-effort")
        let exportDirectory = temporaryDirectoryURL("best-effort-files")
        let defaultsName = "chronicle-export-best-effort-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer {
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        let snapshot = try createReviewedSnapshot(in: database)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        try settings.updateDailyFolderBookmark(url: exportDirectory)
        let service = ReviewMarkdownExportService.makeTestInstance(
            database: database,
            settings: settings,
            exportRecordWriter: { _, _, _, _, _, _, _, completion in
                completion(.failure(HistoryWriteError()))
            }
        )

        let result = try awaitResult("export with failed history write") { completion in
            service.exportSnapshot(id: snapshot.snapshot.id, completion: completion)
        }.get()
        XCTAssertEqual(result.snapshotID, snapshot.snapshot.id)
        XCTAssertEqual(result.files.count, 1)
        XCTAssertEqual(
            result.historyWarning,
            UserFacingErrorMessage.message(for: HistoryWriteError())
        )
        XCTAssertFalse(result.historyWarning?.contains("synthetic history failure") == true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(result.files.first).path))

        close(database)
    }

    func testCrossDayPartialWriteRecordsTheActualCompletedFileCount() throws {
        struct SyntheticWriteError: LocalizedError {
            var errorDescription: String? { "synthetic second-file failure" }
        }

        let databaseURL = temporaryDatabaseURL("partial-write")
        let exportDirectory = temporaryDirectoryURL("partial-write-files")
        let defaultsName = "chronicle-export-partial-write-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let calendar = Calendar.current
        let day = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2025,
            month: 1,
            day: 15,
            hour: 23,
            minute: 30
        )))
        let end = try XCTUnwrap(calendar.date(byAdding: .hour, value: 1, to: day))
        let rangeStart = Int64(day.timeIntervalSince1970)
        let rangeEnd = Int64(end.timeIntervalSince1970)
        _ = try awaitResult("create cross-day draft") { completion in
            database.replaceDraftWorkBlocks(
                rangeStart: rangeStart,
                rangeEnd: rangeEnd,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: rangeStart,
                        endTime: rangeEnd,
                        algorithmVersion: "partial-export-v1",
                        inferredTitle: "Cross-day work"
                    )
                ],
                completion: completion
            )
        }.get()
        let snapshot = try awaitResult("complete cross-day review") { completion in
            database.completeReview(
                rangeStart: rangeStart,
                rangeEnd: rangeEnd,
                completedAt: end,
                completion: completion
            )
        }.get()

        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        try settings.updateDailyFolderBookmark(url: exportDirectory)
        var commitCount = 0
        let writer = CoordinatedFileWriter(beforeCommitHook: { _ in
            commitCount += 1
            if commitCount == 2 { throw SyntheticWriteError() }
        })
        let service = ReviewMarkdownExportService.makeTestInstance(
            database: database,
            settings: settings,
            fileWriter: writer
        )

        let result = awaitResult("partially export cross-day review") { completion in
            service.exportSnapshot(id: snapshot.snapshot.id, completion: completion)
        }
        XCTAssertThrowsError(try result.get()) { error in
            guard let reviewError = error as? ReviewMarkdownExportError,
                  case .partialWrite(let written, let total, let message) = reviewError else {
                return XCTFail("Expected partialWrite, got \(error)")
            }
            XCTAssertEqual(written, 1)
            XCTAssertEqual(total, 2)
            XCTAssertTrue(message.contains("synthetic second-file failure"))
        }

        let dayKey = ReportService.dayKey(for: day)
        let nextDay = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: exportDirectory.appendingPathComponent("\(dayKey).md").path
        ))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: exportDirectory.appendingPathComponent("\(ReportService.dayKey(for: nextDay)).md").path
        ))

        let history = try awaitResult("fetch partial export history") { completion in
            database.fetchRecentExportRecords(limit: 1, completion: completion)
        }.get()
        XCTAssertEqual(history.first?.status, .failed)
        XCTAssertEqual(history.first?.fileCount, 1)
        XCTAssertEqual(
            history.first?.errorMessage,
            UserFacingErrorMessage.message(
                for: ReviewMarkdownExportError.partialWrite(
                    writtenFileCount: 1,
                    totalFileCount: 2,
                    message: "ignored by user-facing copy"
                )
            )
        )
        XCTAssertFalse(history.first?.errorMessage?.contains("synthetic second-file failure") == true)
    }

    func testReviewedMarkdownEscapesCapturedTitleMarkup() throws {
        let databaseURL = temporaryDatabaseURL("escaped-title")
        let exportDirectory = temporaryDirectoryURL("escaped-title-files")
        let defaultsName = "chronicle-export-escaped-title-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer {
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        let injectedTitle = "![probe](https://attacker.invalid/pixel) <img src=x> *bold*"
        let injectedPointNote = "![note](https://attacker.invalid/note) <script>probe</script> *context*"
        let injectedIntervalNote = "[interval](https://attacker.invalid/span) _focus_"
        _ = try awaitResult("insert escaped point note") { completion in
            database.insertMarker(
                timestamp: 1_050,
                text: injectedPointNote,
                completion: completion
            )
        }.get()
        let intervalNoteID = try awaitResult("insert escaped interval note") { completion in
            database.insertMarkerSpan(
                startTime: 1_080,
                text: injectedIntervalNote,
                completion: completion
            )
        }.get()
        XCTAssertEqual(
            try awaitResult("finish escaped interval note") { completion in
                database.endMarkerSpan(
                    id: intervalNoteID,
                    endTime: 1_120,
                    completion: completion
                )
            }.get(),
            1
        )
        let snapshot = try createReviewedSnapshot(in: database, title: injectedTitle)
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        try settings.updateDailyFolderBookmark(url: exportDirectory)
        let service = ReviewMarkdownExportService.makeTestInstance(
            database: database,
            settings: settings
        )

        let result = try awaitResult("export escaped reviewed title") { completion in
            service.exportSnapshot(id: snapshot.snapshot.id, completion: completion)
        }.get()
        let markdown = try String(
            contentsOf: try XCTUnwrap(result.files.first),
            encoding: .utf8
        )
        XCTAssertFalse(markdown.contains("![probe]("))
        XCTAssertFalse(markdown.contains("![note]("))
        XCTAssertFalse(markdown.contains("<img src=x>"))
        XCTAssertFalse(markdown.contains("<script>probe</script>"))
        XCTAssertFalse(markdown.contains("[interval](https://attacker.invalid/span)"))
        XCTAssertTrue(markdown.contains("\\!\\[probe\\]\\(https://attacker\\.invalid/pixel\\)"))
        XCTAssertTrue(markdown.contains("\\!\\[note\\]\\(https://attacker\\.invalid/note\\)"))
        XCTAssertTrue(markdown.contains("&lt;img src=x&gt;"))
        XCTAssertTrue(markdown.contains("&lt;script&gt;probe&lt;/script&gt;"))
        XCTAssertTrue(markdown.contains("\\*bold\\*"))
        XCTAssertTrue(markdown.contains("\\*context\\*"))
        XCTAssertTrue(markdown.contains("\\[interval\\]\\(https://attacker\\.invalid/span\\) \\_focus\\_"))

        close(database)
    }

    func testReviewedMarkdownConflictPreservesExternalEdit() throws {
        let databaseURL = temporaryDatabaseURL("reviewed-existing-conflict")
        let exportDirectory = temporaryDirectoryURL("reviewed-existing-conflict-files")
        let defaultsName = "chronicle-reviewed-existing-conflict-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let snapshot = try createReviewedSnapshot(in: database)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        try settings.updateDailyFolderBookmark(url: exportDirectory)

        let initialService = ReviewMarkdownExportService.makeTestInstance(
            database: database,
            settings: settings
        )
        let initialExport = try awaitResult("create reviewed Markdown before conflict") { completion in
            initialService.exportSnapshot(id: snapshot.snapshot.id, completion: completion)
        }.get()
        let markdownURL = try XCTUnwrap(initialExport.files.first)
        let permissions = try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: markdownURL.path)[.posixPermissions] as? NSNumber
        )
        XCTAssertEqual(permissions.intValue & 0o777, 0o600)

        let externalData = Data("External editor content must survive exactly.\n".utf8)
        let conflictingWriter = CoordinatedFileWriter(beforeCommitHook: { baseline in
            try externalData.write(to: baseline.url, options: .atomic)
        })
        let conflictingService = ReviewMarkdownExportService.makeTestInstance(
            database: database,
            settings: settings,
            fileWriter: conflictingWriter
        )

        let result = awaitResult("reject stale reviewed Markdown replacement") { completion in
            conflictingService.exportSnapshot(id: snapshot.snapshot.id, completion: completion)
        }
        XCTAssertThrowsError(try result.get()) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .concurrentModification(let path) = fileError
            else {
                return XCTFail("Expected coordinated file conflict, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: path).resolvingSymlinksInPath(),
                markdownURL.resolvingSymlinksInPath()
            )
        }
        XCTAssertEqual(try Data(contentsOf: markdownURL), externalData)
    }

    func testReportMarkdownNewFileRacePreservesExternalFile() throws {
        let databaseURL = temporaryDatabaseURL("report-new-file-conflict")
        let exportDirectory = temporaryDirectoryURL("report-new-file-conflict-files")
        let defaultsName = "chronicle-report-new-file-conflict-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        settings.overwriteDailyExports = false
        try settings.updateDailyFolderBookmark(url: exportDirectory)
        let date = try XCTUnwrap(
            Calendar.current.date(from: DateComponents(year: 2025, month: 1, day: 15, hour: 12))
        )
        let expectedURL = exportDirectory.appendingPathComponent(
            "\(ReportService.dayKey(for: date))-report.md"
        )
        let externalData = Data("Created by another app during export.\n".utf8)
        let conflictingWriter = CoordinatedFileWriter(beforeCommitHook: { baseline in
            try externalData.write(to: baseline.url, options: .atomic)
        })
        let service = ReportService.makeTestInstance(
            database: database,
            settings: settings,
            fileWriter: conflictingWriter
        )

        let result = awaitResult("reject raced report creation") { completion in
            service.generateDailyReport(date: date, notes: "Chronicle content", completion: completion)
        }
        XCTAssertThrowsError(try result.get()) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .concurrentModification(let path) = fileError
            else {
                return XCTFail("Expected coordinated file conflict, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: path).resolvingSymlinksInPath(),
                expectedURL.resolvingSymlinksInPath()
            )
        }
        XCTAssertEqual(try Data(contentsOf: expectedURL), externalData)
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: exportDirectory.appendingPathComponent("2025-01-15-report (1).md").path
            )
        )
        let temporaryArtifacts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-") }
        XCTAssertTrue(temporaryArtifacts.isEmpty)
    }

    func testCoordinatedWriterFinalExclusiveInstallRaceCleansStagedPlaintext() throws {
        let exportDirectory = temporaryDirectoryURL("writer-final-install-race")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let externalData = Data("Created by another app at the final install boundary.\n".utf8)
        let writer = CoordinatedFileWriter(
            beforeExclusiveInstallHook: { url in
                try externalData.write(to: url, options: .atomic)
            }
        )
        let baseline = try writer.newFileBaseline(at: destination)

        XCTAssertThrowsError(
            try writer.write(Data("Private Chronicle export.\n".utf8), ifUnchanged: baseline)
        ) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .concurrentModification(let path) = fileError else {
                return XCTFail("Expected final exclusive-install conflict, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: path).standardizedFileURL,
                destination.standardizedFileURL
            )
        }

        XCTAssertEqual(try Data(contentsOf: destination), externalData)
        let temporaryArtifacts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-") }
        XCTAssertTrue(temporaryArtifacts.isEmpty)
    }

    func testCoordinatedWriterNewFileWritesDirectlyWithoutStagedPlaintext() throws {
        let exportDirectory = temporaryDirectoryURL("writer-new-file-direct-create")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let chronicleData = Data("Private Chronicle direct export.\n".utf8)
        var observedInstallBoundary = false
        let writer = CoordinatedFileWriter(
            beforeExclusiveInstallHook: { _ in
                observedInstallBoundary = true
                let stagedPlaintext = try FileManager.default.contentsOfDirectory(
                    at: exportDirectory,
                    includingPropertiesForKeys: nil
                ).filter {
                    $0.lastPathComponent.hasPrefix(".chronicle-export-")
                        && $0.pathExtension == "tmp"
                }
                XCTAssertTrue(stagedPlaintext.isEmpty)
            }
        )
        let baseline = try writer.newFileBaseline(at: destination)

        try writer.write(chronicleData, ifUnchanged: baseline)

        XCTAssertTrue(observedInstallBoundary)
        XCTAssertEqual(try Data(contentsOf: destination), chronicleData)
        let temporaryArtifacts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-") }
        XCTAssertTrue(temporaryArtifacts.isEmpty)
    }

    func testCoordinatedWriterNewFileFailureAfterExclusiveCreatePreservesInPlaceExternalBytes() throws {
        let exportDirectory = temporaryDirectoryURL("writer-new-file-created-external-bytes")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let externalData = Data("External X written in place after exclusive create.\n".utf8)
        let writer = CoordinatedFileWriter(afterExclusiveCreateHook: { createdURL in
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: createdURL.path
            )
            try externalData.write(to: createdURL)
            throw NSError(domain: "InjectedWriteFailure", code: 1)
        })
        let baseline = try writer.newFileBaseline(at: destination)

        XCTAssertThrowsError(
            try writer.write(Data("Private Chronicle export.\n".utf8), ifUnchanged: baseline)
        ) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(_, let recoveryPath, _, _) = fileError else {
                return XCTFail("Expected recovery-preserving failure, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: recoveryPath).standardizedFileURL,
                destination.standardizedFileURL
            )
        }
        XCTAssertEqual(try Data(contentsOf: destination), externalData)
        let receipts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-transaction-") }
        XCTAssertEqual(receipts.count, 1)
    }

    func testCoordinatedWriterNewFileFailurePreservesExternalModeWhenBytesMatchIntendedData() throws {
        let exportDirectory = temporaryDirectoryURL("writer-new-file-created-external-mode")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let intendedData = Data("Private Chronicle export with externally owned mode.\n".utf8)
        let writer = CoordinatedFileWriter(afterExclusiveCreateHook: { createdURL in
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o644],
                ofItemAtPath: createdURL.path
            )
            try intendedData.write(to: createdURL)
            throw NSError(domain: "InjectedModeOnlyFailure", code: 1)
        })
        let baseline = try writer.newFileBaseline(at: destination)

        XCTAssertThrowsError(
            try writer.write(intendedData, ifUnchanged: baseline)
        ) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(_, let recoveryPath, _, _) = fileError else {
                return XCTFail("Expected mode-preserving recovery failure, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: recoveryPath).standardizedFileURL,
                destination.standardizedFileURL
            )
        }

        XCTAssertEqual(try Data(contentsOf: destination), intendedData)
        let permissions = try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: destination.path)[.posixPermissions]
                as? NSNumber
        )
        XCTAssertEqual(permissions.intValue & 0o777, 0o644)
        let receipts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-transaction-") }
        XCTAssertEqual(receipts.count, 1)
    }

    func testCoordinatedWriterNewFileParentDirectorySwapCleansAnchoredTempWithoutTouchingReplacement() throws {
        let exportDirectory = temporaryDirectoryURL("writer-new-file-parent-swap")
        let movedDirectory = exportDirectory.deletingLastPathComponent().appendingPathComponent(
            "\(exportDirectory.lastPathComponent)-moved"
        )
        defer {
            try? FileManager.default.removeItem(at: exportDirectory)
            try? FileManager.default.removeItem(at: movedDirectory)
        }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let externalData = Data("Replacement-parent U2 stays at the requested path.\n".utf8)
        let writer = CoordinatedFileWriter(
            beforeExclusiveInstallHook: { _ in
                try FileManager.default.moveItem(at: exportDirectory, to: movedDirectory)
                try FileManager.default.createDirectory(
                    at: exportDirectory,
                    withIntermediateDirectories: true
                )
                try externalData.write(to: destination)
            }
        )
        let baseline = try writer.newFileBaseline(at: destination)

        XCTAssertThrowsError(
            try writer.write(Data("Private Chronicle staged export.\n".utf8), ifUnchanged: baseline)
        ) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .concurrentModification(let path) = fileError else {
                return XCTFail("Expected parent-directory conflict, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: path).standardizedFileURL,
                destination.standardizedFileURL
            )
        }

        XCTAssertEqual(try Data(contentsOf: destination), externalData)
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: movedDirectory.appendingPathComponent("review.md").path
            )
        )
        for directory in [exportDirectory, movedDirectory] {
            let temporaryArtifacts = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil
            ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-") }
            XCTAssertTrue(temporaryArtifacts.isEmpty)
        }
    }

    func testCoordinatedWriterExistingFileReplacementInstallsExactBytesAndRemovesDisplacedBaseline() throws {
        let exportDirectory = temporaryDirectoryURL("writer-existing-success")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let replacementData = Data("Exact Chronicle replacement.\n".utf8)
        try Data("User version U1.\n".utf8).write(to: destination)
        let writer = CoordinatedFileWriter()
        let baseline = try writer.baseline(at: destination)

        try writer.write(replacementData, ifUnchanged: baseline)

        XCTAssertEqual(try Data(contentsOf: destination), replacementData)
        let permissions = try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: destination.path)[.posixPermissions]
                as? NSNumber
        )
        XCTAssertEqual(permissions.intValue & 0o777, 0o600)
        let temporaryArtifacts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-") }
        XCTAssertTrue(temporaryArtifacts.isEmpty)
    }

    func testCoordinatedWriterExistingFileAtomicSaveAfterFinalCheckPreservesExternalVersion() throws {
        let exportDirectory = temporaryDirectoryURL("writer-existing-final-check-race")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let baselineData = Data("User version U1.\n".utf8)
        let externalData = Data("Obsidian atomic save U2 must survive exactly.\n".utf8)
        let chronicleData = Data("Private Chronicle staged export.\n".utf8)
        try baselineData.write(to: destination)

        let writer = CoordinatedFileWriter(
            afterFinalExistingCheckHook: { url, _ in
                try self.replaceFileAtomically(at: url, with: externalData)
            }
        )
        let baseline = try writer.baseline(at: destination)

        XCTAssertThrowsError(try writer.write(chronicleData, ifUnchanged: baseline)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .concurrentModification(let path) = fileError else {
                return XCTFail("Expected final existing-file conflict, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: path).standardizedFileURL,
                destination.standardizedFileURL
            )
        }

        XCTAssertEqual(try Data(contentsOf: destination), externalData)
        let temporaryArtifacts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-") }
        XCTAssertTrue(temporaryArtifacts.isEmpty)
    }

    func testCoordinatedWriterExistingFileAtomicSaveAtValidatedSwapBoundaryLeavesBothVersions() throws {
        let exportDirectory = temporaryDirectoryURL("writer-existing-validated-swap-race")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let baselineData = Data("User version U1.\n".utf8)
        let externalData = Data("Obsidian atomic save U2 must remain recoverable.\n".utf8)
        let chronicleData = Data("Private Chronicle replacement C.\n".utf8)
        try baselineData.write(to: destination)

        let writer = CoordinatedFileWriter(afterExistingPreSwapValidationHook: { url, _ in
            try self.replaceFileAtomically(at: url, with: externalData)
        })
        let baseline = try writer.baseline(at: destination)

        var reportedRecoveryURL: URL?
        XCTAssertThrowsError(try writer.write(chronicleData, ifUnchanged: baseline)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(let path, let temporaryPath, let message, _) = fileError else {
                return XCTFail("Expected recovery-preserving swap-boundary failure, got \(error)")
            }
            XCTAssertEqual(URL(fileURLWithPath: path).standardizedFileURL, destination.standardizedFileURL)
            reportedRecoveryURL = URL(fileURLWithPath: temporaryPath).standardizedFileURL
            XCTAssertTrue(message.contains(destination.path))
            XCTAssertTrue(message.contains(temporaryPath))
            XCTAssertTrue(message.contains("Receipt:"))
        }

        XCTAssertEqual(try Data(contentsOf: destination), chronicleData)
        let artifacts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        )
        let recovery = try XCTUnwrap(
            artifacts.first {
                $0.lastPathComponent.hasPrefix(".chronicle-export-")
                    && $0.pathExtension == "tmp"
            }
        )
        XCTAssertEqual(recovery.standardizedFileURL, reportedRecoveryURL)
        XCTAssertEqual(try Data(contentsOf: recovery), externalData)
        XCTAssertEqual(
            artifacts.filter { $0.lastPathComponent.hasPrefix(".chronicle-export-transaction-") }.count,
            1
        )
    }

    func testCoordinatedWriterExistingFileRestoresDisplacedVersionWhenStagedEntryAlsoChanges() throws {
        let exportDirectory = temporaryDirectoryURL("writer-existing-combined-race")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let baselineData = Data("User version U1.\n".utf8)
        let externalData = Data("Obsidian atomic save U2 must return to the destination.\n".utf8)
        let unexpectedStagedData = Data("Unexpected staged entry X must remain recoverable.\n".utf8)
        let chronicleData = Data("Private Chronicle staged export.\n".utf8)
        try baselineData.write(to: destination)

        let writer = CoordinatedFileWriter(
            afterFinalExistingCheckHook: { url, temporaryURL in
                try self.replaceFileAtomically(at: url, with: externalData)
                try self.replaceFileAtomically(at: temporaryURL, with: unexpectedStagedData)
            }
        )
        let baseline = try writer.baseline(at: destination)

        var reportedRecoveryURL: URL?
        XCTAssertThrowsError(try writer.write(chronicleData, ifUnchanged: baseline)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(let path, let temporaryPath, _, _) = fileError else {
                return XCTFail("Expected recovery-preserving cleanup failure, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: path).standardizedFileURL,
                destination.standardizedFileURL
            )
            reportedRecoveryURL = URL(fileURLWithPath: temporaryPath).standardizedFileURL
        }

        XCTAssertEqual(try Data(contentsOf: destination), externalData)
        let temporaryArtifacts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-") }
        XCTAssertEqual(temporaryArtifacts.count, 1)
        let recoveryURL = try XCTUnwrap(temporaryArtifacts.first)
        XCTAssertEqual(recoveryURL.standardizedFileURL, reportedRecoveryURL)
        XCTAssertEqual(try Data(contentsOf: recoveryURL), unexpectedStagedData)
        XCTAssertNotEqual(try Data(contentsOf: recoveryURL), chronicleData)
    }

    func testCoordinatedWriterExistingFileParentDirectorySwapRestoresOriginalAndCleansAnchoredTemp() throws {
        let exportDirectory = temporaryDirectoryURL("writer-existing-parent-swap")
        let movedDirectory = exportDirectory.deletingLastPathComponent().appendingPathComponent(
            "\(exportDirectory.lastPathComponent)-moved"
        )
        defer {
            try? FileManager.default.removeItem(at: exportDirectory)
            try? FileManager.default.removeItem(at: movedDirectory)
        }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let movedDestination = movedDirectory.appendingPathComponent("review.md")
        let baselineData = Data("User version U1 stays with the moved directory.\n".utf8)
        let externalData = Data("Replacement-parent U2 stays at the requested path.\n".utf8)
        let chronicleData = Data("Private Chronicle staged export.\n".utf8)
        try baselineData.write(to: destination)

        let writer = CoordinatedFileWriter(
            afterFinalExistingCheckHook: { _, _ in
                try FileManager.default.moveItem(at: exportDirectory, to: movedDirectory)
                try FileManager.default.createDirectory(
                    at: exportDirectory,
                    withIntermediateDirectories: true
                )
                try externalData.write(to: destination)
            }
        )
        let baseline = try writer.baseline(at: destination)

        XCTAssertThrowsError(try writer.write(chronicleData, ifUnchanged: baseline)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .concurrentModification(let path) = fileError else {
                return XCTFail("Expected parent-directory conflict, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: path).standardizedFileURL,
                destination.standardizedFileURL
            )
        }

        XCTAssertEqual(try Data(contentsOf: destination), externalData)
        XCTAssertEqual(try Data(contentsOf: movedDestination), baselineData)
        for directory in [exportDirectory, movedDirectory] {
            let temporaryArtifacts = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil
            ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-") }
            XCTAssertTrue(temporaryArtifacts.isEmpty)
        }
    }

    func testCoordinatedWriterExistingFileTemporarySymlinkNeverRemainsAtDestination() throws {
        let exportDirectory = temporaryDirectoryURL("writer-existing-temp-symlink")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let externalTarget = exportDirectory.appendingPathComponent("external.md")
        let baselineData = Data("User version U1.\n".utf8)
        let externalData = Data("External symlink target must remain untouched.\n".utf8)
        try baselineData.write(to: destination)
        try externalData.write(to: externalTarget)

        let writer = CoordinatedFileWriter(
            afterFinalExistingCheckHook: { _, temporaryURL in
                try FileManager.default.removeItem(at: temporaryURL)
                try FileManager.default.createSymbolicLink(
                    at: temporaryURL,
                    withDestinationURL: externalTarget
                )
            }
        )
        let baseline = try writer.baseline(at: destination)

        var reportedRecoveryURL: URL?
        XCTAssertThrowsError(
            try writer.write(Data("Private Chronicle staged export.\n".utf8), ifUnchanged: baseline)
        ) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(_, let temporaryPath, _, _) = fileError else {
                return XCTFail("Expected recovery-preserving cleanup failure, got \(error)")
            }
            reportedRecoveryURL = URL(fileURLWithPath: temporaryPath).standardizedFileURL
        }

        XCTAssertEqual(try Data(contentsOf: destination), baselineData)
        XCTAssertEqual(try Data(contentsOf: externalTarget), externalData)
        let temporaryArtifacts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-") }
        XCTAssertEqual(temporaryArtifacts.count, 1)
        let recoveryURL = try XCTUnwrap(temporaryArtifacts.first)
        XCTAssertEqual(recoveryURL.standardizedFileURL, reportedRecoveryURL)
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: recoveryURL.path),
            externalTarget.path
        )
    }

    func testCoordinatedWriterExistingFileTemporaryDirectoryNeverRemainsAtDestination() throws {
        let exportDirectory = temporaryDirectoryURL("writer-existing-temp-directory")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let baselineData = Data("User version U1.\n".utf8)
        let directoryPayload = Data("Unexpected directory payload must remain recoverable.\n".utf8)
        try baselineData.write(to: destination)

        let writer = CoordinatedFileWriter(
            afterFinalExistingCheckHook: { _, temporaryURL in
                try FileManager.default.removeItem(at: temporaryURL)
                try FileManager.default.createDirectory(
                    at: temporaryURL,
                    withIntermediateDirectories: false
                )
                try directoryPayload.write(
                    to: temporaryURL.appendingPathComponent("payload.txt")
                )
            }
        )
        let baseline = try writer.baseline(at: destination)

        var reportedRecoveryURL: URL?
        XCTAssertThrowsError(
            try writer.write(Data("Private Chronicle staged export.\n".utf8), ifUnchanged: baseline)
        ) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(_, let temporaryPath, _, _) = fileError else {
                return XCTFail("Expected recovery-preserving cleanup failure, got \(error)")
            }
            reportedRecoveryURL = URL(fileURLWithPath: temporaryPath).standardizedFileURL
        }

        XCTAssertEqual(try Data(contentsOf: destination), baselineData)
        let temporaryArtifacts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-") }
        XCTAssertEqual(temporaryArtifacts.count, 1)
        let recoveryURL = try XCTUnwrap(temporaryArtifacts.first)
        XCTAssertEqual(recoveryURL.standardizedFileURL, reportedRecoveryURL)
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: recoveryURL.path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
        XCTAssertEqual(
            try Data(contentsOf: recoveryURL.appendingPathComponent("payload.txt")),
            directoryPayload
        )
    }

    func testCoordinatedWriterExistingFileInPlaceSaveAfterFinalCheckPreservesExternalVersion() throws {
        let exportDirectory = temporaryDirectoryURL("writer-existing-in-place-race")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let baselineData = Data("User version U1.\n".utf8)
        let externalData = Data("External in-place save U2 must survive exactly.\n".utf8)
        let chronicleData = Data("Private Chronicle staged export.\n".utf8)
        try baselineData.write(to: destination)

        let writer = CoordinatedFileWriter(
            afterFinalExistingCheckHook: { url, _ in
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.truncate(atOffset: 0)
                try handle.write(contentsOf: externalData)
                try handle.synchronize()
            }
        )
        let baseline = try writer.baseline(at: destination)

        XCTAssertThrowsError(try writer.write(chronicleData, ifUnchanged: baseline)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .concurrentModification(let path) = fileError else {
                return XCTFail("Expected final existing-file conflict, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: path).standardizedFileURL,
                destination.standardizedFileURL
            )
        }

        XCTAssertEqual(try Data(contentsOf: destination), externalData)
        let temporaryArtifacts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-") }
        XCTAssertTrue(temporaryArtifacts.isEmpty)
    }

    func testCoordinatedWriterExistingFileChangedAgainAfterSwapPreservesDestinationAndRecoveryCopy() throws {
        let exportDirectory = temporaryDirectoryURL("writer-existing-post-swap-race")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let baselineData = Data("User version U1.\n".utf8)
        let displacedExternalData = Data("Obsidian atomic save U2 must remain recoverable.\n".utf8)
        let finalExternalData = Data("Obsidian atomic save U3 must remain at the destination.\n".utf8)
        let chronicleData = Data("Private Chronicle staged export.\n".utf8)
        try baselineData.write(to: destination)

        let writer = CoordinatedFileWriter(
            afterExistingPreSwapValidationHook: { url, _ in
                try self.replaceFileAtomically(at: url, with: displacedExternalData)
            },
            afterExistingSwapHook: { url, _ in
                try self.replaceFileAtomically(at: url, with: finalExternalData)
            }
        )
        let baseline = try writer.baseline(at: destination)

        var reportedRecoveryURL: URL?
        XCTAssertThrowsError(try writer.write(chronicleData, ifUnchanged: baseline)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(let path, let temporaryPath, _, _) = fileError else {
                return XCTFail("Expected recovery-preserving cleanup failure, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: path).standardizedFileURL,
                destination.standardizedFileURL
            )
            reportedRecoveryURL = URL(fileURLWithPath: temporaryPath).standardizedFileURL
        }

        XCTAssertEqual(try Data(contentsOf: destination), finalExternalData)
        let temporaryArtifacts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        ).filter {
            $0.lastPathComponent.hasPrefix(".chronicle-export-")
                && $0.pathExtension == "tmp"
        }
        XCTAssertEqual(temporaryArtifacts.count, 1)
        let recoveryURL = try XCTUnwrap(temporaryArtifacts.first)
        XCTAssertEqual(recoveryURL.standardizedFileURL, reportedRecoveryURL)
        XCTAssertEqual(try Data(contentsOf: recoveryURL), displacedExternalData)
        XCTAssertNotEqual(try Data(contentsOf: recoveryURL), chronicleData)

        let receipts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-transaction-") }
        XCTAssertEqual(receipts.count, 1)
    }

    func testCoordinatedWriterPostSwapRecoveryModeChangePreservesRecoveryAndReceipt() throws {
        let exportDirectory = temporaryDirectoryURL("writer-existing-post-swap-recovery-mode")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let baselineData = Data("User version U1 with private mode.\n".utf8)
        let chronicleData = Data("Private Chronicle replacement.\n".utf8)
        try baselineData.write(to: destination)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: destination.path
        )

        let writer = CoordinatedFileWriter(afterExistingSwapHook: { _, recoveryURL in
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o644],
                ofItemAtPath: recoveryURL.path
            )
        })
        let baseline = try writer.baseline(at: destination)

        var reportedRecovery: URL?
        XCTAssertThrowsError(try writer.write(chronicleData, ifUnchanged: baseline)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(_, let temporaryPath, let message, _) = fileError else {
                return XCTFail("Expected recovery-mode conflict, got \(error)")
            }
            reportedRecovery = URL(fileURLWithPath: temporaryPath).standardizedFileURL
            XCTAssertTrue(message.contains("preserved"))
        }

        XCTAssertEqual(try Data(contentsOf: destination), chronicleData)
        let recovery = try XCTUnwrap(reportedRecovery)
        XCTAssertEqual(try Data(contentsOf: recovery), baselineData)
        let permissions = try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: recovery.path)[.posixPermissions]
                as? NSNumber
        )
        XCTAssertEqual(permissions.intValue & 0o777, 0o644)
        XCTAssertTrue(FileManager.default.fileExists(atPath: canonicalReceiptURL(for: destination).path))
    }

    func testCoordinatedWriterPostSwapParentMoveReportsAnchoredRecoveryPaths() throws {
        let exportDirectory = temporaryDirectoryURL("writer-existing-post-swap-parent")
        let movedDirectory = exportDirectory.deletingLastPathComponent().appendingPathComponent(
            "\(exportDirectory.lastPathComponent)-moved"
        )
        defer {
            try? FileManager.default.removeItem(at: exportDirectory)
            try? FileManager.default.removeItem(at: movedDirectory)
        }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let movedDestination = movedDirectory.appendingPathComponent("review.md")
        let baselineData = Data("User version U1.\n".utf8)
        let chronicleData = Data("Private Chronicle replacement C.\n".utf8)
        let externalData = Data("Replacement-parent U2 stays at the requested path.\n".utf8)
        try baselineData.write(to: destination)

        let writer = CoordinatedFileWriter(afterExistingSwapHook: { _, _ in
            try FileManager.default.moveItem(at: exportDirectory, to: movedDirectory)
            try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
            try externalData.write(to: destination)
        })
        let baseline = try writer.baseline(at: destination)

        var recoveryURL: URL?
        var receiptPath: String?
        XCTAssertThrowsError(try writer.write(chronicleData, ifUnchanged: baseline)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(let path, let temporaryPath, let message, _) = fileError else {
                return XCTFail("Expected anchored-parent recovery failure, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: path).resolvingSymlinksInPath(),
                movedDestination.resolvingSymlinksInPath()
            )
            recoveryURL = URL(fileURLWithPath: temporaryPath)
            XCTAssertEqual(
                recoveryURL?.deletingLastPathComponent().resolvingSymlinksInPath().path,
                movedDirectory.resolvingSymlinksInPath().path
            )
            receiptPath = message.components(separatedBy: "Receipt: ").last?
                .components(separatedBy: " [").first
        }

        XCTAssertEqual(try Data(contentsOf: destination), externalData)
        XCTAssertEqual(try Data(contentsOf: movedDestination), chronicleData)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(recoveryURL)), baselineData)
        let receiptURL = URL(fileURLWithPath: try XCTUnwrap(receiptPath))
        XCTAssertEqual(
            receiptURL.deletingLastPathComponent().resolvingSymlinksInPath().path,
            movedDirectory.resolvingSymlinksInPath().path
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: receiptURL.path))
    }

    func testCoordinatedWriterCrashAfterSwapLeavesReceiptThatNewWriterReports() throws {
        let exportDirectory = temporaryDirectoryURL("writer-existing-crash-receipt")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let baselineData = Data("User version U1.\n".utf8)
        let externalData = Data("Obsidian U2 remains recoverable after a crash.\n".utf8)
        let chronicleData = Data("Private Chronicle replacement.\n".utf8)
        try baselineData.write(to: destination)

        let writer = CoordinatedFileWriter(
            afterExistingPreSwapValidationHook: { url, _ in
                try self.replaceFileAtomically(at: url, with: externalData)
            },
            afterExistingSwapHook: { _, _ in
                throw NSError(domain: "CrashAfterSwap", code: 1)
            }
        )
        let baseline = try writer.baseline(at: destination)

        XCTAssertThrowsError(try writer.write(chronicleData, ifUnchanged: baseline)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed = fileError else {
                return XCTFail("Expected a receipt-preserving failure, got \(error)")
            }
        }

        XCTAssertEqual(try Data(contentsOf: destination), chronicleData)
        let artifacts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        )
        let receipt = try XCTUnwrap(
            artifacts.first { $0.lastPathComponent.hasPrefix(".chronicle-export-transaction-") }
        )
        let recovery = try XCTUnwrap(
            artifacts.first {
                $0.lastPathComponent.hasPrefix(".chronicle-export-")
                    && $0.pathExtension == "tmp"
            }
        )
        XCTAssertEqual(try Data(contentsOf: recovery), externalData)
        let receiptText = try String(contentsOf: receipt, encoding: .utf8)
        XCTAssertFalse(receiptText.contains(String(decoding: baselineData, as: UTF8.self)))
        XCTAssertFalse(receiptText.contains(String(decoding: externalData, as: UTF8.self)))
        XCTAssertFalse(receiptText.contains(String(decoding: chronicleData, as: UTF8.self)))
        let permissions = try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: receipt.path)[.posixPermissions] as? NSNumber
        )
        XCTAssertEqual(permissions.intValue & 0o777, 0o600)

        let newWriter = CoordinatedFileWriter()
        for operation in [
            { try newWriter.baseline(at: destination) },
            { try newWriter.newFileBaseline(at: destination) }
        ] {
            XCTAssertThrowsError(try operation()) { error in
                guard let fileError = error as? CoordinatedFileWriter.Error,
                      case .cleanupFailed(let path, let temporaryPath, let message, _) = fileError else {
                    return XCTFail("Expected unfinished-transaction failure, got \(error)")
                }
                XCTAssertEqual(URL(fileURLWithPath: path).standardizedFileURL, destination.standardizedFileURL)
                XCTAssertEqual(URL(fileURLWithPath: temporaryPath).standardizedFileURL, recovery.standardizedFileURL)
                XCTAssertTrue(message.contains(receipt.path))
                XCTAssertTrue(message.contains(destination.path))
                XCTAssertTrue(message.contains(recovery.path))
            }
        }
        XCTAssertThrowsError(try newWriter.write(chronicleData, ifUnchanged: baseline)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(_, let temporaryPath, let message, _) = fileError else {
                return XCTFail("Expected write to fail closed on the receipt, got \(error)")
            }
            XCTAssertEqual(URL(fileURLWithPath: temporaryPath).standardizedFileURL, recovery.standardizedFileURL)
            XCTAssertTrue(message.contains(receipt.path))
        }
    }

    func testCoordinatedWriterCanonicalClaimBlocksSecondWriterAtExistingCommit() throws {
        let exportDirectory = temporaryDirectoryURL("writer-canonical-claim-race")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let baselineData = Data("User version U1.\n".utf8)
        try baselineData.write(to: destination)
        let claimURL = canonicalReceiptURL(for: destination)
        var observedCanonicalClaim = false
        var secondWriterWasBlocked = false
        let writer = CoordinatedFileWriter()
        let secondWriter = CoordinatedFileWriter()
        let baseline = try writer.baseline(at: destination)
        let secondBaseline = try secondWriter.baseline(at: destination)

        let claimingWriter = CoordinatedFileWriter(afterExistingPreSwapValidationHook: { _, _ in
            observedCanonicalClaim = FileManager.default.fileExists(atPath: claimURL.path)
            XCTAssertThrowsError(
                try secondWriter.write(
                    Data("Second Chronicle replacement must not commit.\n".utf8),
                    ifUnchanged: secondBaseline
                )
            ) { error in
                guard let fileError = error as? CoordinatedFileWriter.Error,
                      case .cleanupFailed = fileError else {
                    return XCTFail("Expected canonical claim to block the second writer, got \(error)")
                }
                secondWriterWasBlocked = true
            }
            throw NSError(domain: "LeaveCanonicalClaim", code: 1)
        })
        XCTAssertThrowsError(
            try claimingWriter.write(
                Data("Private Chronicle replacement.\n".utf8),
                ifUnchanged: baseline
            )
        )

        XCTAssertTrue(observedCanonicalClaim)
        XCTAssertTrue(secondWriterWasBlocked)
        XCTAssertTrue(FileManager.default.fileExists(atPath: claimURL.path))
    }

    func testCoordinatedWriterCanonicalClaimWithTamperedDestinationNameStillBlocks() throws {
        let exportDirectory = temporaryDirectoryURL("writer-canonical-claim-tampered")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        try Data("User version U1.\n".utf8).write(to: destination)
        let claimURL = canonicalReceiptURL(for: destination)
        let claimingWriter = CoordinatedFileWriter(afterExistingPreSwapValidationHook: { _, _ in
            throw NSError(domain: "LeaveClaimForTamper", code: 1)
        })
        let baseline = try claimingWriter.baseline(at: destination)
        XCTAssertThrowsError(
            try claimingWriter.write(
                Data("Private Chronicle replacement.\n".utf8),
                ifUnchanged: baseline
            )
        )
        var payload = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: claimURL)) as? [String: Any]
        )
        payload["destinationName"] = "other.md"
        try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]).write(to: claimURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: claimURL.path)

        XCTAssertThrowsError(try CoordinatedFileWriter().baseline(at: destination)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(_, let recoveryPath, let message, _) = fileError else {
                return XCTFail("Expected tampered canonical claim to fail closed, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: recoveryPath).standardizedFileURL,
                claimURL.standardizedFileURL
            )
            XCTAssertTrue(message.contains(claimURL.path))
        }
    }

    func testCoordinatedWriterTamperedRecoveryNameCannotRedirectPendingClaim() throws {
        let exportDirectory = temporaryDirectoryURL("writer-canonical-claim-recovery-route")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        try Data("User version U1.\n".utf8).write(to: destination)
        let claimURL = canonicalReceiptURL(for: destination)
        let claimingWriter = CoordinatedFileWriter(afterExistingPreSwapValidationHook: { _, _ in
            throw NSError(domain: "LeaveClaimForRecoveryRouteTamper", code: 1)
        })
        let baseline = try claimingWriter.baseline(at: destination)
        XCTAssertThrowsError(
            try claimingWriter.write(
                Data("Private Chronicle replacement.\n".utf8),
                ifUnchanged: baseline
            )
        )

        let redirectedRecovery = exportDirectory.appendingPathComponent(
            ".chronicle-export-\(UUID().uuidString).tmp"
        )
        try Data("Unrelated sibling must never be reported as recovery.\n".utf8)
            .write(to: redirectedRecovery)
        var payload = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: claimURL)) as? [String: Any]
        )
        payload["recoveryName"] = redirectedRecovery.lastPathComponent
        try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]).write(to: claimURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: claimURL.path)

        XCTAssertThrowsError(try CoordinatedFileWriter().baseline(at: destination)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(_, let recoveryPath, let message, _) = fileError else {
                return XCTFail("Expected invalid canonical claim to block, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: recoveryPath).standardizedFileURL,
                claimURL.standardizedFileURL
            )
            XCTAssertNotEqual(
                URL(fileURLWithPath: recoveryPath).standardizedFileURL,
                redirectedRecovery.standardizedFileURL
            )
            XCTAssertTrue(message.contains("invalid"))
        }
        XCTAssertEqual(
            try Data(contentsOf: redirectedRecovery),
            Data("Unrelated sibling must never be reported as recovery.\n".utf8)
        )
    }

    func testCoordinatedWriterOccupiedDeterministicRecoveryNameFailsClosedWithoutMutation() throws {
        let exportDirectory = temporaryDirectoryURL("writer-deterministic-recovery-occupied")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let baselineData = Data("User version U1.\n".utf8)
        try baselineData.write(to: destination)
        let recovery = exportDirectory.appendingPathComponent(
            ".chronicle-export-recovery-\(destinationDigest(for: destination)).tmp"
        )
        let externalRecoveryData = Data("External recovery-name occupant.\n".utf8)
        try externalRecoveryData.write(to: recovery)
        let writer = CoordinatedFileWriter()
        let baseline = try writer.baseline(at: destination)

        XCTAssertThrowsError(
            try writer.write(
                Data("Private Chronicle replacement.\n".utf8),
                ifUnchanged: baseline
            )
        ) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(_, let recoveryPath, let message, _) = fileError else {
                return XCTFail("Expected deterministic recovery collision, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: recoveryPath).standardizedFileURL,
                recovery.standardizedFileURL
            )
            XCTAssertTrue(message.contains("already occupied"))
        }

        XCTAssertEqual(try Data(contentsOf: destination), baselineData)
        XCTAssertEqual(try Data(contentsOf: recovery), externalRecoveryData)
        XCTAssertFalse(FileManager.default.fileExists(atPath: canonicalReceiptURL(for: destination).path))
    }

    func testCoordinatedWriterNewCreateCrashLeavesCanonicalReceiptForNextWriter() throws {
        let exportDirectory = temporaryDirectoryURL("writer-new-create-crash-claim")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let writer = CoordinatedFileWriter(afterExclusiveCreateHook: { _ in
            throw NSError(domain: "CrashAfterExclusiveCreate", code: 1)
        })
        let baseline = try writer.newFileBaseline(at: destination)

        XCTAssertThrowsError(
            try writer.write(Data("Private Chronicle export.\n".utf8), ifUnchanged: baseline)
        ) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed = fileError else {
                return XCTFail("Expected durable new-create failure, got \(error)")
            }
        }

        let claimURL = canonicalReceiptURL(for: destination)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: claimURL.path))
        XCTAssertThrowsError(try CoordinatedFileWriter().newFileBaseline(at: destination)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(let path, _, let message, _) = fileError else {
                return XCTFail("Expected next writer to fail closed, got \(error)")
            }
            XCTAssertEqual(URL(fileURLWithPath: path).standardizedFileURL, destination.standardizedFileURL)
            XCTAssertTrue(message.contains(destination.path))
            XCTAssertTrue(message.contains(claimURL.path))
            XCTAssertTrue(message.contains("[present]"))
        }
    }

    func testCoordinatedWriterIgnoresNonCanonicalReceiptDecoyButRejectsCanonicalMalformedClaim() throws {
        let exportDirectory = temporaryDirectoryURL("writer-receipt-name-scope")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let baselineData = Data("User version U1.\n".utf8)
        try baselineData.write(to: destination)
        let decoy = exportDirectory.appendingPathComponent(
            ".chronicle-export-transaction-not-a-writer-uuid.json"
        )
        try Data("Unrelated application file.\n".utf8).write(to: decoy)

        XCTAssertEqual(
            try CoordinatedFileWriter().baseline(at: destination).originalData,
            baselineData
        )

        let malformedReceipt = canonicalReceiptURL(for: destination)
        try Data("malformed".utf8).write(to: malformedReceipt)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o644],
            ofItemAtPath: malformedReceipt.path
        )
        XCTAssertThrowsError(try CoordinatedFileWriter().baseline(at: destination)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(_, let temporaryPath, let message, _) = fileError else {
                return XCTFail("Expected strict malformed receipt to fail closed, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: temporaryPath).standardizedFileURL,
                malformedReceipt.standardizedFileURL
            )
            XCTAssertTrue(message.contains(malformedReceipt.path))
        }
    }

    func testCoordinatedWriterCleanupReplacementIsQuarantinedAndNeverUnlinked() throws {
        let exportDirectory = temporaryDirectoryURL("writer-cleanup-replacement")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let baselineData = Data("User version U1.\n".utf8)
        let chronicleData = Data("Private Chronicle replacement.\n".utf8)
        let externalData = Data("Cleanup replacement X must never be unlinked.\n".utf8)
        try baselineData.write(to: destination)
        var replacedCleanupEntry = false

        let writer = CoordinatedFileWriter(beforeQuarantineMoveHook: { entryURL in
            guard !replacedCleanupEntry, entryURL.pathExtension == "tmp" else { return }
            replacedCleanupEntry = true
            try self.replaceFileAtomically(at: entryURL, with: externalData)
        })
        let baseline = try writer.baseline(at: destination)

        var reportedRecoveryURL: URL?
        XCTAssertThrowsError(try writer.write(chronicleData, ifUnchanged: baseline)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(_, let temporaryPath, _, _) = fileError else {
                return XCTFail("Expected cleanup replacement failure, got \(error)")
            }
            reportedRecoveryURL = URL(fileURLWithPath: temporaryPath).standardizedFileURL
        }

        XCTAssertTrue(replacedCleanupEntry)
        XCTAssertEqual(try Data(contentsOf: destination), chronicleData)
        let recoveryURL = try XCTUnwrap(reportedRecoveryURL)
        XCTAssertEqual(try Data(contentsOf: recoveryURL), externalData)
        let receipts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-transaction-") }
        XCTAssertEqual(receipts.count, 1)
    }

    func testCoordinatedWriterReportsMissingRecoveryWhenDestinationChangesAfterCleanup() throws {
        let exportDirectory = temporaryDirectoryURL("writer-post-recovery-cleanup-race")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let baselineData = Data("User version U1.\n".utf8)
        let chronicleData = Data("Private Chronicle replacement C.\n".utf8)
        let externalData = Data("External U3 wins after recovery cleanup starts.\n".utf8)
        try baselineData.write(to: destination)
        var injectedDestinationChange = false

        let writer = CoordinatedFileWriter(beforeQuarantineMoveHook: { entryURL in
            guard !injectedDestinationChange, entryURL.pathExtension == "tmp" else { return }
            injectedDestinationChange = true
            try self.replaceFileAtomically(at: destination, with: externalData)
        })
        let baseline = try writer.baseline(at: destination)

        var recoveryURL: URL?
        XCTAssertThrowsError(try writer.write(chronicleData, ifUnchanged: baseline)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(_, let temporaryPath, let message, _) = fileError else {
                return XCTFail("Expected post-cleanup destination conflict, got \(error)")
            }
            recoveryURL = URL(fileURLWithPath: temporaryPath)
            XCTAssertTrue(message.contains("Recovery: \(temporaryPath) [missing]"))
            XCTAssertTrue(message.contains("[present]"))
        }

        XCTAssertTrue(injectedDestinationChange)
        XCTAssertEqual(try Data(contentsOf: destination), externalData)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(recoveryURL).path))
        let receipts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-transaction-") }
        XCTAssertEqual(receipts.count, 1)

        XCTAssertThrowsError(try CoordinatedFileWriter().baseline(at: destination)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(_, let temporaryPath, let message, _) = fileError else {
                return XCTFail("Expected pending receipt with missing recovery, got \(error)")
            }
            XCTAssertEqual(URL(fileURLWithPath: temporaryPath).standardizedFileURL, recoveryURL?.standardizedFileURL)
            XCTAssertTrue(message.contains("Recovery: \(temporaryPath) [missing]"))
        }
    }

    func testCoordinatedWriterRecoveryQuarantineCrashRemainsCanonicallyLocatable() throws {
        let exportDirectory = temporaryDirectoryURL("writer-recovery-quarantine-crash")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destination = exportDirectory.appendingPathComponent("review.md")
        let baselineData = Data("User version U1.\n".utf8)
        let chronicleData = Data("Private Chronicle replacement C.\n".utf8)
        try baselineData.write(to: destination)
        let expectedQuarantine = recoveryQuarantineURL(for: destination)
        var injectedCrash = false

        let writer = CoordinatedFileWriter(afterQuarantineMoveHook: { original, quarantine in
            guard !injectedCrash, original.pathExtension == "tmp" else { return }
            injectedCrash = true
            XCTAssertEqual(quarantine.standardizedFileURL, expectedQuarantine.standardizedFileURL)
            throw NSError(domain: "CrashAfterRecoveryQuarantineFsync", code: 1)
        })
        let baseline = try writer.baseline(at: destination)

        XCTAssertThrowsError(try writer.write(chronicleData, ifUnchanged: baseline)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(_, let recoveryPath, let message, _) = fileError else {
                return XCTFail("Expected durable recovery-quarantine failure, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: recoveryPath).standardizedFileURL,
                expectedQuarantine.standardizedFileURL
            )
            XCTAssertTrue(message.contains(expectedQuarantine.path))
        }

        XCTAssertTrue(injectedCrash)
        XCTAssertEqual(try Data(contentsOf: destination), chronicleData)
        XCTAssertEqual(try Data(contentsOf: expectedQuarantine), baselineData)
        XCTAssertTrue(FileManager.default.fileExists(atPath: canonicalReceiptURL(for: destination).path))

        XCTAssertThrowsError(try CoordinatedFileWriter().baseline(at: destination)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .cleanupFailed(_, let recoveryPath, let message, _) = fileError else {
                return XCTFail("Expected the next writer to locate quarantined recovery, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: recoveryPath).standardizedFileURL,
                expectedQuarantine.standardizedFileURL
            )
            XCTAssertTrue(message.contains("Recovery quarantine: \(recoveryPath) [present]"))
        }
    }

    func testCoordinatedWriterRejectsSymlinkAtBaselineAndCommit() throws {
        let exportDirectory = temporaryDirectoryURL("writer-symlink")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let targetURL = exportDirectory.appendingPathComponent("report.md")
        let externalURL = exportDirectory.appendingPathComponent("external.md")
        let externalData = Data("External file must never be overwritten.\n".utf8)
        try externalData.write(to: externalURL)
        try FileManager.default.createSymbolicLink(at: targetURL, withDestinationURL: externalURL)

        XCTAssertThrowsError(try CoordinatedFileWriter().baseline(at: targetURL)) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .unsupportedFileType(let path) = fileError else {
                return XCTFail("Expected non-regular-file rejection, got \(error)")
            }
            XCTAssertEqual(URL(fileURLWithPath: path).standardizedFileURL, targetURL.standardizedFileURL)
        }

        try FileManager.default.removeItem(at: targetURL)
        let originalData = Data("Original regular report.\n".utf8)
        try originalData.write(to: targetURL)
        let writer = CoordinatedFileWriter(beforeCommitHook: { baseline in
            try FileManager.default.removeItem(at: baseline.url)
            try FileManager.default.createSymbolicLink(
                at: baseline.url,
                withDestinationURL: externalURL
            )
        })
        let baseline = try writer.baseline(at: targetURL)

        XCTAssertThrowsError(
            try writer.write(Data("Chronicle replacement.\n".utf8), ifUnchanged: baseline)
        ) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .unsupportedFileType(let path) = fileError else {
                return XCTFail("Expected commit-time symlink rejection, got \(error)")
            }
            XCTAssertEqual(URL(fileURLWithPath: path).standardizedFileURL, targetURL.standardizedFileURL)
        }
        XCTAssertEqual(try Data(contentsOf: externalURL), externalData)
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: targetURL.path),
            externalURL.path
        )
    }

    func testCoordinatedWriterRejectsHardLinkedDestinationBeforeSwapWithoutChangingEitherLink() throws {
        let exportDirectory = temporaryDirectoryURL("writer-hard-link")
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)

        let destinationURL = exportDirectory.appendingPathComponent("report.csv")
        let linkedURL = exportDirectory.appendingPathComponent("linked-report.csv")
        let originalData = Data("External hard-linked bytes must survive exactly.\n".utf8)
        try originalData.write(to: destinationURL)
        try FileManager.default.linkItem(at: destinationURL, to: linkedURL)

        let writer = CoordinatedFileWriter()
        let destinationBefore = try writer.baseline(at: destinationURL)
        let linkedBefore = try writer.baseline(at: linkedURL)
        XCTAssertEqual(destinationBefore.identity, linkedBefore.identity)
        XCTAssertEqual(destinationBefore.originalData, originalData)
        XCTAssertEqual(linkedBefore.originalData, originalData)

        XCTAssertThrowsError(
            try writer.write(
                Data("Chronicle must not install these replacement bytes.\n".utf8),
                ifUnchanged: destinationBefore
            )
        ) { error in
            guard let fileError = error as? CoordinatedFileWriter.Error,
                  case .unsupportedFileType(let path) = fileError else {
                return XCTFail("Expected hard-link rejection before swap, got \(error)")
            }
            XCTAssertEqual(
                URL(fileURLWithPath: path).standardizedFileURL,
                destinationURL.standardizedFileURL
            )
        }

        let destinationAfter = try writer.baseline(at: destinationURL)
        let linkedAfter = try writer.baseline(at: linkedURL)
        XCTAssertEqual(destinationAfter.originalData, originalData)
        XCTAssertEqual(linkedAfter.originalData, originalData)
        XCTAssertEqual(destinationAfter.identity, destinationBefore.identity)
        XCTAssertEqual(linkedAfter.identity, linkedBefore.identity)
        XCTAssertEqual(destinationAfter.identity, linkedAfter.identity)

        let transactionArtifacts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-") }
        XCTAssertTrue(transactionArtifacts.isEmpty)
    }

    func testReportCSVReplaceOwnedPreservesUnknownSameNameAndCreatesNumberedCopy() throws {
        let databaseURL = temporaryDatabaseURL("csv-unknown-collision")
        let exportDirectory = temporaryDirectoryURL("csv-unknown-collision-files")
        let defaultsName = "chronicle-csv-unknown-collision-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        settings.replaceOwnedCsvExports = true
        try settings.updateCsvFolderBookmark(url: exportDirectory)
        let date = try XCTUnwrap(
            Calendar.current.date(from: DateComponents(year: 2025, month: 1, day: 15, hour: 12))
        )
        let range = CSVExportRange.day(date)
        let unknownURL = exportDirectory.appendingPathComponent(range.fileName)
        let unknownData = Data("Created by another product; Chronicle must preserve this exactly.\n".utf8)
        try unknownData.write(to: unknownURL)
        let identityBefore = try XCTUnwrap(
            CoordinatedFileWriter().baseline(at: unknownURL).identity
        )

        let service = ReportService.makeTestInstance(database: database, settings: settings)
        let export = try awaitResult("preserve unknown same-name CSV") { completion in
            service.exportCSV(range: range, completion: completion)
        }.get()

        XCTAssertEqual(export.disposition, .savedNumberedCopy)
        XCTAssertTrue(export.preservedConflictingFiles)
        XCTAssertEqual(export.fileName, "2025-01-15 (1).csv")
        XCTAssertEqual(
            export.fileURL.standardizedFileURL,
            exportDirectory.appendingPathComponent("2025-01-15 (1).csv").standardizedFileURL
        )
        XCTAssertEqual(try Data(contentsOf: unknownURL), unknownData)
        XCTAssertEqual(
            try CoordinatedFileWriter().baseline(at: unknownURL).identity,
            identityBefore
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: export.fileURL.path))
        XCTAssertNotEqual(try Data(contentsOf: export.fileURL), unknownData)

        let receiptData = try XCTUnwrap(
            defaults.data(forKey: "reports.csvExportOwnershipReceipts")
        )
        let receipts = try JSONDecoder().decode([CSVExportOwnershipReceipt].self, from: receiptData)
        XCTAssertEqual(receipts.count, 1)
        XCTAssertEqual(receipts.first?.artifactKind, .activity)
        XCTAssertEqual(receipts.first?.fileName, export.fileName)
        XCTAssertFalse(receipts.contains { $0.fileName == range.fileName })
    }

    func testReportCSVReplaceOwnedUpdatesReceiptOwnedNumberedCopyBehindUnknownBase() throws {
        let databaseURL = temporaryDatabaseURL("csv-owned-numbered-update")
        let exportDirectory = temporaryDirectoryURL("csv-owned-numbered-update-files")
        let defaultsName = "chronicle-csv-owned-numbered-update-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        settings.replaceOwnedCsvExports = true
        try settings.updateCsvFolderBookmark(url: exportDirectory)
        let date = try XCTUnwrap(
            Calendar.current.date(from: DateComponents(year: 2025, month: 1, day: 15, hour: 12))
        )
        let range = CSVExportRange.day(date)
        let unknownURL = exportDirectory.appendingPathComponent(range.fileName)
        let numberedURL = exportDirectory.appendingPathComponent("2025-01-15 (1).csv")
        let unknownData = Data("Another product owns the stable CSV name.\n".utf8)
        try unknownData.write(to: unknownURL)
        let unknownIdentity = try XCTUnwrap(
            CoordinatedFileWriter().baseline(at: unknownURL).identity
        )
        let service = ReportService.makeTestInstance(database: database, settings: settings)

        let first = try awaitResult("create receipt-owned numbered CSV") { completion in
            service.exportCSV(range: range, columns: [.appName], completion: completion)
        }.get()
        XCTAssertEqual(first.disposition, .savedNumberedCopy)
        XCTAssertTrue(first.preservedConflictingFiles)
        XCTAssertEqual(first.fileURL.standardizedFileURL, numberedURL.standardizedFileURL)
        let firstData = try Data(contentsOf: numberedURL)
        let firstIdentity = try XCTUnwrap(
            CoordinatedFileWriter().baseline(at: numberedURL).identity
        )

        let second = try awaitResult("update receipt-owned numbered CSV in place") { completion in
            service.exportCSV(range: range, columns: [.duration], completion: completion)
        }.get()

        XCTAssertEqual(second.disposition, .updatedOwnedFile)
        XCTAssertTrue(second.preservedConflictingFiles)
        XCTAssertEqual(second.fileURL.standardizedFileURL, numberedURL.standardizedFileURL)
        XCTAssertEqual(second.fileName, numberedURL.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: unknownURL), unknownData)
        XCTAssertEqual(
            try CoordinatedFileWriter().baseline(at: unknownURL).identity,
            unknownIdentity
        )
        let secondData = try Data(contentsOf: numberedURL)
        let secondIdentity = try XCTUnwrap(
            CoordinatedFileWriter().baseline(at: numberedURL).identity
        )
        XCTAssertNotEqual(secondData, firstData)
        XCTAssertNotEqual(secondIdentity, firstIdentity)
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: exportDirectory.appendingPathComponent("2025-01-15 (2).csv").path
            )
        )

        let receiptData = try XCTUnwrap(
            defaults.data(forKey: "reports.csvExportOwnershipReceipts")
        )
        let receipts = try JSONDecoder().decode([CSVExportOwnershipReceipt].self, from: receiptData)
        XCTAssertEqual(receipts.count, 1)
        XCTAssertEqual(receipts.first?.artifactKind, .activity)
        XCTAssertEqual(receipts.first?.fileName, numberedURL.lastPathComponent)
        XCTAssertEqual(receipts.first?.fileIdentity, secondIdentity)
        XCTAssertEqual(
            receipts.first?.contentSHA256,
            CSVExportOwnershipStore.contentSHA256(secondData)
        )
        XCTAssertFalse(receipts.contains { $0.fileName == range.fileName })

        try FileManager.default.removeItem(at: unknownURL)
        let externallyEditedNumberedData = Data(
            "External edit to old numbered export; preserve this exactly.\n".utf8
        )
        try replaceFileAtomically(at: numberedURL, with: externallyEditedNumberedData)
        let externallyEditedNumberedIdentity = try XCTUnwrap(
            CoordinatedFileWriter().baseline(at: numberedURL).identity
        )

        let third = try awaitResult("create base behind stale numbered receipt") { completion in
            service.exportCSV(range: range, columns: [.startTime], completion: completion)
        }.get()

        XCTAssertEqual(third.disposition, .createdNewFile)
        XCTAssertTrue(third.preservedConflictingFiles)
        XCTAssertEqual(third.fileURL.standardizedFileURL, unknownURL.standardizedFileURL)
        XCTAssertEqual(try Data(contentsOf: numberedURL), externallyEditedNumberedData)
        XCTAssertEqual(
            try CoordinatedFileWriter().baseline(at: numberedURL).identity,
            externallyEditedNumberedIdentity
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: exportDirectory.appendingPathComponent("2025-01-15 (2).csv").path
            )
        )
    }

    func testReportCSVOwnershipReceiptReplacesExactFileThenPreservesExternalEdit() throws {
        let databaseURL = temporaryDatabaseURL("csv-owned-lifecycle")
        let exportDirectory = temporaryDirectoryURL("csv-owned-lifecycle-files")
        let defaultsName = "chronicle-csv-owned-lifecycle-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        settings.replaceOwnedCsvExports = true
        try settings.updateCsvFolderBookmark(url: exportDirectory)
        let date = try XCTUnwrap(
            Calendar.current.date(from: DateComponents(year: 2025, month: 1, day: 15, hour: 12))
        )
        let range = CSVExportRange.day(date)
        let expectedURL = exportDirectory.appendingPathComponent(range.fileName)
        let service = ReportService.makeTestInstance(database: database, settings: settings)

        let first = try awaitResult("create first owned CSV and receipt") { completion in
            service.exportCSV(range: range, columns: [.appName], completion: completion)
        }.get()
        XCTAssertEqual(first.disposition, .createdNewFile)
        XCTAssertFalse(first.preservedConflictingFiles)
        XCTAssertEqual(first.fileURL.standardizedFileURL, expectedURL.standardizedFileURL)
        let firstData = try Data(contentsOf: expectedURL)
        let firstIdentity = try XCTUnwrap(
            CoordinatedFileWriter().baseline(at: expectedURL).identity
        )
        let firstReceiptData = try XCTUnwrap(
            defaults.data(forKey: "reports.csvExportOwnershipReceipts")
        )
        let firstReceipts = try JSONDecoder().decode(
            [CSVExportOwnershipReceipt].self,
            from: firstReceiptData
        )
        XCTAssertEqual(firstReceipts.count, 1)
        XCTAssertEqual(firstReceipts.first?.artifactKind, .activity)
        XCTAssertEqual(firstReceipts.first?.fileName, range.fileName)
        XCTAssertEqual(
            firstReceipts.first?.destinationIdentifier,
            try CSVExportOwnershipStore.destinationIdentifier(for: exportDirectory)
        )
        XCTAssertEqual(firstReceipts.first?.fileIdentity, firstIdentity)
        XCTAssertEqual(firstReceipts.first?.contentSHA256, CSVExportOwnershipStore.contentSHA256(firstData))

        let second = try awaitResult("replace exact receipt-backed CSV") { completion in
            service.exportCSV(range: range, columns: [.duration], completion: completion)
        }.get()
        XCTAssertEqual(second.disposition, .updatedOwnedFile)
        XCTAssertFalse(second.preservedConflictingFiles)
        XCTAssertEqual(second.fileURL.standardizedFileURL, expectedURL.standardizedFileURL)
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: exportDirectory.appendingPathComponent("2025-01-15 (1).csv").path
            )
        )
        let secondData = try Data(contentsOf: expectedURL)
        let secondIdentity = try XCTUnwrap(
            CoordinatedFileWriter().baseline(at: expectedURL).identity
        )
        XCTAssertNotEqual(secondData, firstData)
        XCTAssertNotEqual(secondIdentity, firstIdentity)
        let secondReceiptData = try XCTUnwrap(
            defaults.data(forKey: "reports.csvExportOwnershipReceipts")
        )
        let secondReceipts = try JSONDecoder().decode(
            [CSVExportOwnershipReceipt].self,
            from: secondReceiptData
        )
        XCTAssertEqual(secondReceipts.count, 1)
        XCTAssertEqual(
            secondReceipts.first?.destinationIdentifier,
            try CSVExportOwnershipStore.destinationIdentifier(for: exportDirectory)
        )
        XCTAssertEqual(secondReceipts.first?.fileIdentity, secondIdentity)
        XCTAssertEqual(secondReceipts.first?.contentSHA256, CSVExportOwnershipStore.contentSHA256(secondData))

        let externalData = Data("duration\nEdited outside Chronicle; preserve this version.\n".utf8)
        try externalData.write(to: expectedURL, options: .atomic)
        let externalIdentity = try XCTUnwrap(
            CoordinatedFileWriter().baseline(at: expectedURL).identity
        )

        let third = try awaitResult("preserve externally edited owned CSV") { completion in
            service.exportCSV(range: range, columns: [.startTime], completion: completion)
        }.get()
        XCTAssertEqual(third.disposition, .savedNumberedCopy)
        XCTAssertTrue(third.preservedConflictingFiles)
        XCTAssertEqual(third.fileName, "2025-01-15 (1).csv")
        XCTAssertEqual(try Data(contentsOf: expectedURL), externalData)
        XCTAssertEqual(
            try CoordinatedFileWriter().baseline(at: expectedURL).identity,
            externalIdentity
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: third.fileURL.path))
        XCTAssertNotEqual(try Data(contentsOf: third.fileURL), externalData)

        let finalReceiptData = try XCTUnwrap(
            defaults.data(forKey: "reports.csvExportOwnershipReceipts")
        )
        let finalReceipts = try JSONDecoder().decode(
            [CSVExportOwnershipReceipt].self,
            from: finalReceiptData
        )
        XCTAssertEqual(finalReceipts.count, 1)
        XCTAssertEqual(finalReceipts.first?.fileName, third.fileName)
        XCTAssertFalse(finalReceipts.contains { $0.fileName == range.fileName })
    }

    func testReportTimesheetReplaceOwnedPreservesUnknownSameNameAndCreatesNumberedCopy() throws {
        let databaseURL = temporaryDatabaseURL("timesheet-unknown-collision")
        let exportDirectory = temporaryDirectoryURL("timesheet-unknown-collision-files")
        let defaultsName = "chronicle-timesheet-unknown-collision-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        settings.replaceOwnedCsvExports = true
        try settings.updateCsvFolderBookmark(url: exportDirectory)
        let date = try XCTUnwrap(
            Calendar.current.date(from: DateComponents(year: 2025, month: 1, day: 15, hour: 12))
        )
        let range = CSVExportRange.day(date)
        let unknownURL = exportDirectory.appendingPathComponent("timesheet-\(range.fileName)")
        let unknownData = Data("Private payroll export from another app.\n".utf8)
        try unknownData.write(to: unknownURL)
        let identityBefore = try XCTUnwrap(
            CoordinatedFileWriter().baseline(at: unknownURL).identity
        )

        let service = ReportService.makeTestInstance(database: database, settings: settings)
        let export = try awaitResult("preserve unknown same-name timesheet") { completion in
            service.exportTimesheet(range: range, completion: completion)
        }.get()

        XCTAssertEqual(export.disposition, .savedNumberedCopy)
        XCTAssertTrue(export.preservedConflictingFiles)
        XCTAssertEqual(export.fileName, "timesheet-2025-01-15 (1).csv")
        XCTAssertEqual(try Data(contentsOf: unknownURL), unknownData)
        XCTAssertEqual(
            try CoordinatedFileWriter().baseline(at: unknownURL).identity,
            identityBefore
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: export.fileURL.path))
        let exportedData = try Data(contentsOf: export.fileURL)
        XCTAssertTrue(
            String(decoding: exportedData, as: UTF8.self)
                .hasPrefix("tag_id,tag_name,session_count,active_seconds,active_hours")
        )

        let receiptData = try XCTUnwrap(
            defaults.data(forKey: "reports.csvExportOwnershipReceipts")
        )
        let receipts = try JSONDecoder().decode([CSVExportOwnershipReceipt].self, from: receiptData)
        XCTAssertEqual(receipts.count, 1)
        XCTAssertEqual(receipts.first?.artifactKind, .timesheet)
        XCTAssertEqual(receipts.first?.fileName, export.fileName)
        XCTAssertFalse(receipts.contains { $0.fileName == unknownURL.lastPathComponent })
    }

    func testReportTimesheetOwnershipLifecycleReplacesExactFileThenPreservesExternalEdit() throws {
        let databaseURL = temporaryDatabaseURL("timesheet-owned-lifecycle")
        let exportDirectory = temporaryDirectoryURL("timesheet-owned-lifecycle-files")
        let defaultsName = "chronicle-timesheet-owned-lifecycle-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        settings.replaceOwnedCsvExports = true
        try settings.updateCsvFolderBookmark(url: exportDirectory)
        let exportCalendar = Calendar.current
        let date = try XCTUnwrap(
            exportCalendar.date(from: DateComponents(year: 2025, month: 1, day: 15, hour: 12))
        )
        let range = CSVExportRange.day(date)
        let bounds = range.bounds(calendar: exportCalendar)
        let expectedURL = exportDirectory.appendingPathComponent("timesheet-\(range.fileName)")
        let numberedURL = exportDirectory.appendingPathComponent("timesheet-2025-01-15 (1).csv")
        let service = ReportService.makeTestInstance(database: database, settings: settings)

        let first = try awaitResult("create first owned timesheet and receipt") { completion in
            service.exportTimesheet(range: range, completion: completion)
        }.get()
        XCTAssertEqual(first.disposition, .createdNewFile)
        XCTAssertFalse(first.preservedConflictingFiles)
        XCTAssertEqual(first.fileURL.standardizedFileURL, expectedURL.standardizedFileURL)
        let firstData = try Data(contentsOf: expectedURL)
        let firstIdentity = try XCTUnwrap(
            CoordinatedFileWriter().baseline(at: expectedURL).identity
        )

        _ = try awaitResult("insert activity before updating owned timesheet") { completion in
            database.insertActivity(
                start: bounds.start + 3_600,
                end: bounds.start + 7_200,
                appName: "Timesheet lifecycle",
                windowTitle: nil,
                isIdle: false,
                tagId: nil,
                completion: completion
            )
        }.get()

        let second = try awaitResult("replace exact receipt-backed timesheet") { completion in
            service.exportTimesheet(range: range, completion: completion)
        }.get()
        XCTAssertEqual(second.disposition, .updatedOwnedFile)
        XCTAssertFalse(second.preservedConflictingFiles)
        XCTAssertEqual(second.fileURL.standardizedFileURL, expectedURL.standardizedFileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: numberedURL.path))
        let secondData = try Data(contentsOf: expectedURL)
        let secondIdentity = try XCTUnwrap(
            CoordinatedFileWriter().baseline(at: expectedURL).identity
        )
        XCTAssertNotEqual(secondData, firstData)
        XCTAssertTrue(String(decoding: secondData, as: UTF8.self).contains("Untagged"))
        XCTAssertNotEqual(secondIdentity, firstIdentity)

        let secondReceiptData = try XCTUnwrap(
            defaults.data(forKey: "reports.csvExportOwnershipReceipts")
        )
        let secondReceipts = try JSONDecoder().decode(
            [CSVExportOwnershipReceipt].self,
            from: secondReceiptData
        )
        XCTAssertEqual(secondReceipts.count, 1)
        XCTAssertEqual(secondReceipts.first?.artifactKind, .timesheet)
        XCTAssertEqual(secondReceipts.first?.fileName, expectedURL.lastPathComponent)
        XCTAssertEqual(secondReceipts.first?.fileIdentity, secondIdentity)
        XCTAssertEqual(
            secondReceipts.first?.contentSHA256,
            CSVExportOwnershipStore.contentSHA256(secondData)
        )

        let externalData = Data("Private payroll edit; Chronicle must preserve this exactly.\n".utf8)
        try replaceFileAtomically(at: expectedURL, with: externalData)
        let externalIdentity = try XCTUnwrap(
            CoordinatedFileWriter().baseline(at: expectedURL).identity
        )

        let third = try awaitResult("preserve externally edited owned timesheet") { completion in
            service.exportTimesheet(range: range, completion: completion)
        }.get()
        XCTAssertEqual(third.disposition, .savedNumberedCopy)
        XCTAssertTrue(third.preservedConflictingFiles)
        XCTAssertEqual(third.fileURL.standardizedFileURL, numberedURL.standardizedFileURL)
        XCTAssertEqual(third.fileName, numberedURL.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: expectedURL), externalData)
        XCTAssertEqual(
            try CoordinatedFileWriter().baseline(at: expectedURL).identity,
            externalIdentity
        )
        XCTAssertEqual(try Data(contentsOf: numberedURL), secondData)
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: exportDirectory.appendingPathComponent("timesheet-2025-01-15 (2).csv").path
            )
        )

        let finalReceiptData = try XCTUnwrap(
            defaults.data(forKey: "reports.csvExportOwnershipReceipts")
        )
        let finalReceipts = try JSONDecoder().decode(
            [CSVExportOwnershipReceipt].self,
            from: finalReceiptData
        )
        let numberedIdentity = try XCTUnwrap(
            CoordinatedFileWriter().baseline(at: numberedURL).identity
        )
        XCTAssertEqual(finalReceipts.count, 1)
        XCTAssertEqual(finalReceipts.first?.artifactKind, .timesheet)
        XCTAssertEqual(finalReceipts.first?.fileName, numberedURL.lastPathComponent)
        XCTAssertEqual(finalReceipts.first?.fileIdentity, numberedIdentity)
        XCTAssertEqual(
            finalReceipts.first?.contentSHA256,
            CSVExportOwnershipStore.contentSHA256(secondData)
        )
        XCTAssertFalse(finalReceipts.contains { $0.fileName == expectedURL.lastPathComponent })
    }

    func testReportCSVStaleWriterPreservesWinnerReceiptAndSavesNumberedCopy() throws {
        let databaseURL = temporaryDatabaseURL("csv-stale-writer-winner-receipt")
        let exportDirectory = temporaryDirectoryURL("csv-stale-writer-winner-receipt-files")
        let defaultsName = "chronicle-csv-stale-writer-winner-receipt-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        settings.replaceOwnedCsvExports = true
        try settings.updateCsvFolderBookmark(url: exportDirectory)
        let date = try XCTUnwrap(
            Calendar.current.date(from: DateComponents(year: 2025, month: 1, day: 15, hour: 12))
        )
        let range = CSVExportRange.day(date)
        let baseURL = exportDirectory.appendingPathComponent(range.fileName)
        let numberedURL = exportDirectory.appendingPathComponent("2025-01-15 (1).csv")
        let ownershipStore = settings.csvExportOwnershipStore
        let destinationIdentifier = try CSVExportOwnershipStore.destinationIdentifier(
            for: exportDirectory
        )

        let initialService = ReportService.makeTestInstance(
            database: database,
            settings: settings,
            csvOwnershipStore: ownershipStore
        )
        let initial = try awaitResult("establish CSV base receipt R0") { completion in
            initialService.exportCSV(range: range, columns: [.appName], completion: completion)
        }.get()
        XCTAssertEqual(initial.disposition, .createdNewFile)
        XCTAssertFalse(initial.preservedConflictingFiles)
        XCTAssertEqual(initial.fileURL.standardizedFileURL, baseURL.standardizedFileURL)
        let baseDataR0 = try Data(contentsOf: baseURL)
        let receiptR0 = try XCTUnwrap(
            ownershipStore.receipt(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                fileName: baseURL.lastPathComponent
            )
        )
        XCTAssertEqual(
            receiptR0.contentSHA256,
            CSVExportOwnershipStore.contentSHA256(baseDataR0)
        )

        let winnerData = Data("winner_column\nwinner committed before stale CAS\n".utf8)
        let winnerWriter = CoordinatedFileWriter()
        var injectedWinner = false
        var committedReceiptR1: CSVExportOwnershipReceipt?
        let staleWriter = CoordinatedFileWriter(beforeCommitHook: { baseline in
            guard !injectedWinner else { return }
            injectedWinner = true
            guard baseline.url.standardizedFileURL == baseURL.standardizedFileURL,
                  baseline.identity == receiptR0.fileIdentity,
                  baseline.originalData == baseDataR0 else {
                throw NSError(
                    domain: "ChronicleTests.CSVStaleWriter",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "The stale writer did not observe base receipt R0."]
                )
            }

            let winnerProof = try winnerWriter.write(winnerData, ifUnchanged: baseline)
            ownershipStore.record(
                artifactKind: .activity,
                fileName: baseURL.lastPathComponent,
                data: winnerData,
                proof: winnerProof
            )
            committedReceiptR1 = try XCTUnwrap(
                ownershipStore.receipt(
                    destinationIdentifier: destinationIdentifier,
                    artifactKind: .activity,
                    fileName: baseURL.lastPathComponent
                )
            )
        })
        let staleService = ReportService.makeTestInstance(
            database: database,
            settings: settings,
            fileWriter: staleWriter,
            csvOwnershipStore: ownershipStore
        )

        let staleResult = try awaitResult("save stale CSV as a numbered copy") { completion in
            staleService.exportCSV(range: range, columns: [.duration], completion: completion)
        }.get()

        XCTAssertTrue(injectedWinner)
        let receiptR1 = try XCTUnwrap(committedReceiptR1)
        XCTAssertNotEqual(receiptR1.id, receiptR0.id)
        XCTAssertEqual(staleResult.disposition, .savedNumberedCopy)
        XCTAssertTrue(staleResult.preservedConflictingFiles)
        XCTAssertEqual(staleResult.fileURL.standardizedFileURL, numberedURL.standardizedFileURL)
        XCTAssertEqual(staleResult.fileName, numberedURL.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: baseURL), winnerData)

        let currentBaseReceipt = try XCTUnwrap(
            ownershipStore.receipt(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                fileName: baseURL.lastPathComponent
            )
        )
        XCTAssertEqual(currentBaseReceipt, receiptR1)
        XCTAssertEqual(
            currentBaseReceipt.contentSHA256,
            CSVExportOwnershipStore.contentSHA256(winnerData)
        )
        XCTAssertTrue(
            ownershipStore.authorizes(
                currentBaseReceipt,
                baseline: try winnerWriter.baseline(at: baseURL)
            )
        )

        let numberedData = try Data(contentsOf: numberedURL)
        XCTAssertEqual(String(decoding: numberedData, as: UTF8.self), "duration")
        let numberedReceipt = try XCTUnwrap(
            ownershipStore.receipt(
                destinationIdentifier: destinationIdentifier,
                artifactKind: .activity,
                fileName: numberedURL.lastPathComponent
            )
        )
        XCTAssertNotEqual(numberedReceipt.id, receiptR0.id)
        XCTAssertNotEqual(numberedReceipt.id, receiptR1.id)
        XCTAssertEqual(
            numberedReceipt.contentSHA256,
            CSVExportOwnershipStore.contentSHA256(numberedData)
        )
        XCTAssertTrue(
            ownershipStore.authorizes(
                numberedReceipt,
                baseline: try winnerWriter.baseline(at: numberedURL)
            )
        )

        let receiptData = try XCTUnwrap(
            defaults.data(forKey: "reports.csvExportOwnershipReceipts")
        )
        let receipts = try JSONDecoder().decode([CSVExportOwnershipReceipt].self, from: receiptData)
        XCTAssertEqual(receipts.count, 2)
        XCTAssertEqual(
            Set(receipts.map(\.fileName)),
            Set([baseURL.lastPathComponent, numberedURL.lastPathComponent])
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: exportDirectory.appendingPathComponent("2025-01-15 (2).csv").path
            )
        )
    }

    func testReportCSVOwnedReplacementByteIdenticalABAPreservesReplacementAndFallsBackToNumberedCopy() throws {
        let databaseURL = temporaryDatabaseURL("csv-identical-aba")
        let exportDirectory = temporaryDirectoryURL("csv-identical-aba-files")
        let defaultsName = "chronicle-csv-identical-aba-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        settings.replaceOwnedCsvExports = true
        try settings.updateCsvFolderBookmark(url: exportDirectory)
        let date = try XCTUnwrap(
            Calendar.current.date(from: DateComponents(year: 2025, month: 1, day: 15, hour: 12))
        )
        let range = CSVExportRange.day(date)
        let expectedURL = exportDirectory.appendingPathComponent(range.fileName)
        let initialService = ReportService.makeTestInstance(
            database: database,
            settings: settings
        )
        let initialExport = try awaitResult("establish owned CSV before ABA") { completion in
            initialService.exportCSV(range: range, completion: completion)
        }.get()
        XCTAssertEqual(initialExport.fileURL.standardizedFileURL, expectedURL.standardizedFileURL)
        let chronicleData = try Data(contentsOf: expectedURL)
        let originalIdentity = try XCTUnwrap(
            CoordinatedFileWriter().baseline(at: expectedURL).identity
        )

        var injectedABA = false
        let conflictingWriter = CoordinatedFileWriter(beforeCommitHook: { baseline in
            guard !injectedABA, let originalData = baseline.originalData else { return }
            injectedABA = true
            try self.replaceFileAtomically(
                at: baseline.url,
                with: originalData
            )
            let replacementIdentity = try XCTUnwrap(
                CoordinatedFileWriter().baseline(at: baseline.url).identity
            )
            guard replacementIdentity.inode != baseline.identity?.inode else {
                throw AsyncTestError.fileIdentityDidNotChange
            }
        })
        let service = ReportService.makeTestInstance(
            database: database,
            settings: settings,
            fileWriter: conflictingWriter
        )

        let result = try awaitResult("preserve byte-identical CSV ABA replacement") { completion in
            service.exportCSV(range: range, completion: completion)
        }.get()

        XCTAssertTrue(injectedABA)
        XCTAssertEqual(result.disposition, .savedNumberedCopy)
        XCTAssertTrue(result.preservedConflictingFiles)
        XCTAssertEqual(result.fileName, "2025-01-15 (1).csv")
        XCTAssertEqual(try Data(contentsOf: expectedURL), chronicleData)
        XCTAssertEqual(try Data(contentsOf: result.fileURL), chronicleData)
        let replacementIdentity = try XCTUnwrap(
            CoordinatedFileWriter().baseline(at: expectedURL).identity
        )
        XCTAssertEqual(replacementIdentity.device, originalIdentity.device)
        XCTAssertNotEqual(replacementIdentity.inode, originalIdentity.inode)
    }

    func testReportCSVNewFileRacePreservesExternalFileAndRetriesWithNumberedCopy() throws {
        let databaseURL = temporaryDatabaseURL("csv-new-file-conflict")
        let exportDirectory = temporaryDirectoryURL("csv-new-file-conflict-files")
        let defaultsName = "chronicle-csv-new-file-conflict-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        settings.replaceOwnedCsvExports = false
        try settings.updateCsvFolderBookmark(url: exportDirectory)
        let date = try XCTUnwrap(
            Calendar.current.date(from: DateComponents(year: 2025, month: 1, day: 15, hour: 12))
        )
        let range = CSVExportRange.day(date)
        let expectedURL = exportDirectory.appendingPathComponent(range.fileName)
        let externalData = Data("Created by another app during CSV export.\n".utf8)
        var injectedRace = false
        let conflictingWriter = CoordinatedFileWriter(beforeCommitHook: { baseline in
            guard !injectedRace, !baseline.existed else { return }
            injectedRace = true
            try externalData.write(to: baseline.url, options: .atomic)
        })
        let service = ReportService.makeTestInstance(
            database: database,
            settings: settings,
            fileWriter: conflictingWriter
        )

        let result = try awaitResult("retry raced CSV creation with a numbered copy") { completion in
            service.exportCSV(range: range, completion: completion)
        }.get()

        XCTAssertTrue(injectedRace)
        XCTAssertEqual(result.disposition, .savedNumberedCopy)
        XCTAssertTrue(result.preservedConflictingFiles)
        XCTAssertEqual(result.fileName, "2025-01-15 (1).csv")
        XCTAssertEqual(try Data(contentsOf: expectedURL), externalData)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.fileURL.path))
        XCTAssertNotEqual(try Data(contentsOf: result.fileURL), externalData)
        let temporaryArtifacts = try FileManager.default.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(".chronicle-export-") }
        XCTAssertTrue(temporaryArtifacts.isEmpty)
    }

    func testReportCSVCommitWindowDrainsBeforeWipeAndRejectsNewExports() throws {
        let databaseURL = temporaryDatabaseURL("csv-wipe-drain")
        let exportDirectory = temporaryDirectoryURL("csv-wipe-drain-files")
        let defaultsName = "chronicle-csv-wipe-drain-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let database = DatabaseService.makeTestInstance(databaseURL: databaseURL)
        defer {
            close(database)
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: exportDirectory)
            removeDatabase(at: databaseURL)
        }

        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        settings.replaceOwnedCsvExports = false
        try settings.updateCsvFolderBookmark(url: exportDirectory)
        let date = try XCTUnwrap(
            Calendar.current.date(from: DateComponents(year: 2025, month: 1, day: 15, hour: 12))
        )
        let range = CSVExportRange.day(date)
        let commitWindowEntered = expectation(description: "CSV reached coordinated commit window")
        commitWindowEntered.assertForOverFulfill = true
        let releaseCommit = DispatchSemaphore(value: 0)
        let writer = CoordinatedFileWriter(beforeCommitHook: { _ in
            commitWindowEntered.fulfill()
            if releaseCommit.wait(timeout: .now() + 5) == .timedOut {
                throw NSError(
                    domain: "ChronicleTests.ReportCSVWipeDrain",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Timed out waiting to release CSV commit"]
                )
            }
        })
        let coordinator = ArchiveCriticalOperationCoordinator()
        let service = ReportService.makeTestInstance(
            database: database,
            settings: settings,
            fileWriter: writer,
            archiveCriticalOperationCoordinator: coordinator
        )
        let stateLock = NSLock()
        var exportCompletionDelivered = false
        var exportResult: Result<ReportExportResult, Error>?
        var wipeCallbackCount = 0
        let exportCompletionEntered = expectation(description: "CSV user completion entered")
        exportCompletionEntered.assertForOverFulfill = true
        let releaseExportCompletion = DispatchSemaphore(value: 0)
        let exportCompleted = expectation(description: "CSV user completion delivered")
        exportCompleted.assertForOverFulfill = true

        XCTAssertTrue(service.exportCSV(range: range) { result in
            exportCompletionEntered.fulfill()
            if releaseExportCompletion.wait(timeout: .now() + 5) == .timedOut {
                XCTFail("Timed out waiting to release the CSV user completion.")
            }
            stateLock.lock()
            exportCompletionDelivered = true
            exportResult = result
            stateLock.unlock()
            exportCompleted.fulfill()
        })
        wait(for: [commitWindowEntered], timeout: 5)

        let wipeStarted = expectation(description: "wipe starts after CSV completion releases its lease")
        wipeStarted.assertForOverFulfill = true
        XCTAssertTrue(coordinator.requestArchiveWipeWhenIdle { lease in
            stateLock.lock()
            wipeCallbackCount += 1
            let completionWasDelivered = exportCompletionDelivered
            stateLock.unlock()
            XCTAssertTrue(
                completionWasDelivered,
                "The wipe lease must not start before the export's user completion returns."
            )
            lease.finish()
            wipeStarted.fulfill()
        })
        XCTAssertFalse(service.exportTimesheet(range: range) { _ in
            XCTFail("An export rejected after wipe authorization must not invoke completion.")
        })

        let mainQueueObserved = expectation(description: "main queue observed blocked commit")
        DispatchQueue.main.async {
            stateLock.lock()
            let callbackCount = wipeCallbackCount
            let completionWasDelivered = exportCompletionDelivered
            stateLock.unlock()
            XCTAssertEqual(callbackCount, 0)
            XCTAssertFalse(completionWasDelivered)
            mainQueueObserved.fulfill()
        }
        wait(for: [mainQueueObserved], timeout: 1)

        releaseCommit.signal()
        wait(for: [exportCompletionEntered], timeout: 5)
        let completionBarrierObserved = expectation(
            description: "wipe remains queued while CSV completion is running"
        )
        DispatchQueue.main.async {
            stateLock.lock()
            let callbackCount = wipeCallbackCount
            let completionWasDelivered = exportCompletionDelivered
            stateLock.unlock()
            XCTAssertEqual(
                callbackCount,
                0,
                "The report lease must remain active until the user completion returns."
            )
            XCTAssertFalse(completionWasDelivered)
            releaseExportCompletion.signal()
            completionBarrierObserved.fulfill()
        }
        wait(for: [completionBarrierObserved], timeout: 1)
        wait(for: [exportCompleted, wipeStarted], timeout: 5)
        stateLock.lock()
        let completedResult = exportResult
        let finalWipeCallbackCount = wipeCallbackCount
        stateLock.unlock()
        XCTAssertNoThrow(try XCTUnwrap(completedResult).get())
        XCTAssertEqual(finalWipeCallbackCount, 1)
        XCTAssertFalse(coordinator.isRunning)
    }

    private enum AsyncTestError: Error {
        case missingResult
        case fileIdentityDidNotChange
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

    private func createReviewedSnapshot(
        in database: DatabaseService,
        title: String = "Focused work"
    ) throws -> ReviewSnapshotDetail {
        _ = try awaitResult("create reviewed export draft") { completion in
            database.replaceDraftWorkBlocks(
                rangeStart: 1_000,
                rangeEnd: 1_200,
                drafts: [
                    InferredWorkBlockDraft(
                        startTime: 1_000,
                        endTime: 1_100,
                        algorithmVersion: "export-test-v1",
                        inferredTitle: title
                    )
                ],
                completion: completion
            )
        }.get()
        return try awaitResult("complete reviewed export snapshot") { completion in
            database.completeReview(
                rangeStart: 1_000,
                rangeEnd: 1_200,
                completedAt: Date(timeIntervalSince1970: 1_201),
                completion: completion
            )
        }.get()
    }

    private func occurrences(of needle: String, in haystack: String) -> Int {
        haystack.components(separatedBy: needle).count - 1
    }

    private func makeTestDefaults(suiteName: String) -> UserDefaults? {
        UserDefaults(suiteName: suiteName)
    }

    private func replaceFileAtomically(at url: URL, with data: Data) throws {
        let replacementURL = url.deletingLastPathComponent().appendingPathComponent(
            ".chronicle-test-replacement-\(UUID().uuidString)"
        )
        defer { try? FileManager.default.removeItem(at: replacementURL) }
        try data.write(to: replacementURL)
        let result = replacementURL.withUnsafeFileSystemRepresentation { replacementPath -> Int32 in
            guard let replacementPath else {
                errno = EINVAL
                return -1
            }
            return url.withUnsafeFileSystemRepresentation { destinationPath -> Int32 in
                guard let destinationPath else {
                    errno = EINVAL
                    return -1
                }
                return Darwin.rename(replacementPath, destinationPath)
            }
        }
        guard result == 0 else {
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(errno),
                userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(errno))]
            )
        }
    }

    private func temporaryDatabaseURL(_ name: String) -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("chronicle-export-history-\(name)-\(UUID().uuidString).sqlite")
    }

    private func canonicalReceiptURL(for destination: URL) -> URL {
        return destination.deletingLastPathComponent().appendingPathComponent(
            ".chronicle-export-transaction-\(destinationDigest(for: destination)).json"
        )
    }

    private func recoveryQuarantineURL(for destination: URL) -> URL {
        destination.deletingLastPathComponent().appendingPathComponent(
            ".chronicle-export-recovery-quarantine-\(destinationDigest(for: destination)).tmp"
        )
    }

    private func destinationDigest(for destination: URL) -> String {
        SHA256.hash(data: Data(destination.lastPathComponent.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private func temporaryDirectoryURL(_ name: String) -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("chronicle-export-history-\(name)-\(UUID().uuidString)", isDirectory: true)
    }

    private func close(_ database: DatabaseService) {
        if let handle = database.db {
            sqlite3_close(handle)
            database.db = nil
        }
        database.isInitialized = false
    }

    private func removeDatabase(at databaseURL: URL) {
        for suffix in ["", "-wal", "-shm", "-journal"] {
            try? FileManager.default.removeItem(atPath: databaseURL.path + suffix)
        }
    }
}

final class ReportFolderAccessHealthTests: XCTestCase {
    func testCoordinatorResolvesScopesRefreshesAndStopsInStrictOrder() throws {
        let originalBookmark = Data("original".utf8)
        let refreshedBookmark = Data("refreshed".utf8)
        let folderURL = URL(fileURLWithPath: "/tmp/chronicle-report-folder-access-order")
        var events: [String] = []
        var scopeIsActive = false

        let coordinator = ReportFolderAccessCoordinator(
            bookmarkResolver: { data, sandboxed in
                XCTAssertEqual(data, originalBookmark)
                XCTAssertTrue(sandboxed)
                events.append("resolve")
                return .init(url: folderURL, isStale: true)
            },
            bookmarkRefresher: { url, sandboxed in
                XCTAssertEqual(url, folderURL)
                XCTAssertTrue(sandboxed)
                XCTAssertTrue(scopeIsActive)
                events.append("refresh")
                return refreshedBookmark
            },
            securityScopeStarter: { url in
                XCTAssertEqual(url, folderURL)
                events.append("start")
                scopeIsActive = true
                return true
            },
            securityScopeStopper: { url in
                XCTAssertEqual(url, folderURL)
                XCTAssertTrue(scopeIsActive)
                events.append("stop")
                scopeIsActive = false
            }
        )

        let result = try coordinator.withAccess(
            bookmarkData: originalBookmark,
            sandboxed: true
        ) { url, metadata in
            XCTAssertEqual(url, folderURL)
            XCTAssertTrue(scopeIsActive)
            XCTAssertEqual(metadata.securityScopeState, .acquired)
            XCTAssertTrue(metadata.bookmarkWasStale)
            XCTAssertEqual(metadata.refreshedBookmarkData, refreshedBookmark)
            events.append("body")
            return "finished"
        }

        XCTAssertEqual(result.value, "finished")
        XCTAssertEqual(events, ["resolve", "start", "refresh", "body", "stop"])
        XCTAssertFalse(scopeIsActive)
    }

    func testCoordinatorPermissionDenialDoesNotRefreshOrRunBody() {
        let folderURL = URL(fileURLWithPath: "/tmp/chronicle-report-folder-access-denied")
        var events: [String] = []
        let coordinator = ReportFolderAccessCoordinator(
            bookmarkResolver: { _, _ in
                events.append("resolve")
                return .init(url: folderURL, isStale: true)
            },
            bookmarkRefresher: { _, _ in
                XCTFail("A denied scope must not refresh the bookmark.")
                return Data()
            },
            securityScopeStarter: { _ in
                events.append("start")
                return false
            },
            securityScopeStopper: { _ in
                XCTFail("A scope that was never acquired must not be stopped.")
            }
        )

        XCTAssertThrowsError(
            try coordinator.withAccess(bookmarkData: Data([1]), sandboxed: true) { _, _ in
                XCTFail("A denied scope must not run the folder operation.")
            }
        ) { error in
            guard let accessError = error as? ReportFolderAccessError,
                  case .securityScopeDenied(let url, let stale) = accessError else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(url, folderURL)
            XCTAssertTrue(stale)
        }
        XCTAssertEqual(events, ["resolve", "start"])
    }

    func testLiveDestinationHealthProbeIsReadOnlyAndLeavesDirectoryUnchanged() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("chronicle-report-health-read-only-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sentinel = root.appendingPathComponent("existing.txt")
        try Data("keep".utf8).write(to: sentinel)
        let bookmark = try root.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let before = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()

        let result = ReportDestinationHealthProbe.live.check(
            bookmarkData: bookmark,
            sandboxed: false
        )

        let after = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
        XCTAssertEqual(result.status, .ready)
        XCTAssertEqual(before, after)
        XCTAssertEqual(try Data(contentsOf: sentinel), Data("keep".utf8))
    }

    func testDestinationHealthProbeClassifiesFailuresWithoutAWriteAttempt() {
        let bookmark = Data([7])
        let folderURL = URL(fileURLWithPath: "/tmp/chronicle-report-health-classification")
        func coordinator(scopeAllowed: Bool = true) -> ReportFolderAccessCoordinator {
            ReportFolderAccessCoordinator(
                bookmarkResolver: { _, _ in .init(url: folderURL, isStale: false) },
                bookmarkRefresher: { _, _ in Data([8]) },
                securityScopeStarter: { _ in scopeAllowed },
                securityScopeStopper: { _ in }
            )
        }
        func probe(
            scopeAllowed: Bool = true,
            reachable: @escaping (URL) throws -> Bool = { _ in true },
            values: @escaping (URL) throws -> ReportDestinationResourceValues
        ) -> ReportDestinationHealthStatus {
            ReportDestinationHealthProbe(
                accessCoordinator: coordinator(scopeAllowed: scopeAllowed),
                reachabilityChecker: reachable,
                resourceValuesProvider: values
            ).check(bookmarkData: bookmark, sandboxed: !scopeAllowed).status
        }

        XCTAssertEqual(
            probe(reachable: { _ in false }, values: { _ in
                XCTFail("Unreachable folders must not request resource values.")
                return .init(isDirectory: true, isWritable: true, volumeIsReadOnly: false)
            }),
            .unreachable
        )
        XCTAssertEqual(
            probe(values: { _ in .init(isDirectory: false, isWritable: true, volumeIsReadOnly: false) }),
            .notDirectory
        )
        XCTAssertEqual(
            probe(values: { _ in .init(isDirectory: true, isWritable: false, volumeIsReadOnly: false) }),
            .notWritable
        )
        XCTAssertEqual(
            probe(values: { _ in throw NSError(domain: "health-test", code: 1) }),
            .verificationFailed
        )
        XCTAssertEqual(
            probe(scopeAllowed: false, values: { _ in
                XCTFail("Denied scopes must not inspect resource values.")
                return .init(isDirectory: true, isWritable: true, volumeIsReadOnly: false)
            }),
            .permissionDenied
        )
    }

    @MainActor
    func testReportSettingsStaleBookmarkCompareAndSwapPreservesNewSelection() {
        let suiteName = "chronicle-tests-report-bookmark-cas-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = ReportSettings.makeTestInstance(defaults: defaults)
        let original = Data("original".utf8)
        let firstRefresh = Data("first-refresh".utf8)
        let newerSelection = Data("new-selection".utf8)
        let lateRefresh = Data("late-refresh".utf8)

        settings.dailyFolderBookmark = original
        XCTAssertTrue(settings.replaceBookmarkData(firstRefresh, for: .daily, ifCurrent: original))
        XCTAssertEqual(settings.dailyFolderBookmark, firstRefresh)

        settings.dailyFolderBookmark = newerSelection
        XCTAssertFalse(settings.replaceBookmarkData(lateRefresh, for: .daily, ifCurrent: original))
        XCTAssertEqual(settings.dailyFolderBookmark, newerSelection)

        let reconciled = HealthCheckService.reconcileDestinationHealth(
            ReportDestinationHealthEvaluation(
                daily: ReportDestinationHealthResult(
                    status: .ready,
                    bookmarkWasStale: true,
                    refreshedBookmarkData: lateRefresh
                ),
                weekly: .notConfigured
            ),
            snapshot: ReportDestinationHealthSnapshot(
                dailyBookmark: original,
                weeklyBookmark: nil
            ),
            settings: settings
        )
        XCTAssertEqual(reconciled.daily.status, .verificationFailed)
        XCTAssertEqual(settings.dailyFolderBookmark, newerSelection)
    }

    func testHealthAugmentationWarnsForConfiguredUnreadyFolderEvenWhenAutoExportIsOff() {
        let destinationHealth = ReportDestinationHealthEvaluation(
            daily: ReportDestinationHealthResult(
                status: .permissionDenied,
                bookmarkWasStale: false,
                refreshedBookmarkData: nil
            ),
            weekly: .notConfigured
        )
        let report = HealthCheckService.augmentedReport(
            from: HealthCheckReport(
                checkedAt: Date(timeIntervalSince1970: 0),
                issues: [],
                metrics: [:]
            ),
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

        XCTAssertEqual(report.metrics["daily_export_folder_configured"], "true")
        XCTAssertEqual(report.metrics["daily_export_folder_status"], "permission_denied")
        XCTAssertEqual(report.metrics["weekly_export_folder_status"], "not_configured")
        XCTAssertEqual(report.metrics["export_folder_check_mode"], "read_only")
        XCTAssertTrue(report.issues.contains {
            $0.severity == .warning
                && $0.message == "Daily export folder failed its read-only health check."
        })
    }
}

final class UserFacingErrorMessageTests: XCTestCase {
    private let rawDetail = "DETAIL_SENTINEL_do_not_show"
    private let rawSQL = "SELECT SQL_SENTINEL_do_not_show FROM SecretTable"
    private let rawPath = "/private/chronicle/PATH_SENTINEL_do_not_show.md"
    private let rawTemporaryPath = "/private/chronicle/TEMP_PATH_SENTINEL_do_not_show.tmp"
    private let rawBlockID = "BLOCK_ID_SENTINEL_do_not_show"
    private let rawDomainID: Int64 = 987_654_321

    func testEverySupportedErrorCaseIsSafeAndLocalizedInEnglishAndSimplifiedChinese() throws {
        let en = try localizationBundle("en")
        let zhHans = try localizationBundle("zh-Hans")
        let forbiddenFragments = [
            rawDetail,
            rawSQL,
            rawPath,
            rawTemporaryPath,
            rawBlockID,
            String(rawDomainID)
        ]

        for (name, error) in everySupportedErrorCase {
            let english = UserFacingErrorMessage.message(for: error, bundle: en)
            let chinese = UserFacingErrorMessage.message(for: error, bundle: zhHans)

            XCTAssertFalse(english.isEmpty, "Missing English message for \(name)")
            XCTAssertFalse(chinese.isEmpty, "Missing Chinese message for \(name)")
            XCTAssertNotEqual(english, chinese, "\(name) did not switch localization bundles")
            XCTAssertFalse(english.hasPrefix("user_error."), "Missing English key for \(name)")
            XCTAssertFalse(chinese.hasPrefix("user_error."), "Missing Chinese key for \(name)")

            for fragment in forbiddenFragments {
                XCTAssertFalse(english.contains(fragment), "English \(name) exposed \(fragment)")
                XCTAssertFalse(chinese.contains(fragment), "Chinese \(name) exposed \(fragment)")
                XCTAssertFalse(
                    error.localizedDescription.contains(fragment),
                    "LocalizedError for \(name) exposed \(fragment)"
                )
            }
        }
    }

    func testSafeErrorLocalizationKeysExistWithMatchingFormatPlaceholders() throws {
        let en = try localizationBundle("en")
        let zhHans = try localizationBundle("zh-Hans")
        let requiredKeys = UserFacingErrorMessage.requiredLocalizationKeys.union([
            "integrations.history.failure_detail"
        ])

        for key in requiredKeys.sorted() {
            let english = en.localizedString(forKey: key, value: nil, table: nil)
            let chinese = zhHans.localizedString(forKey: key, value: nil, table: nil)
            XCTAssertNotEqual(english, key, "Missing English localization for \(key)")
            XCTAssertNotEqual(chinese, key, "Missing Chinese localization for \(key)")
            XCTAssertEqual(
                formatTokens(in: english),
                formatTokens(in: chinese),
                "Format placeholders differ for \(key)"
            )
        }
    }

    func testPartialWriteFormattingSubstitutesBothCountsInBothLanguages() throws {
        let error = ReviewMarkdownExportError.partialWrite(
            writtenFileCount: 2,
            totalFileCount: 5,
            message: rawDetail
        )

        for language in ["en", "zh-Hans"] {
            let message = UserFacingErrorMessage.message(
                for: error,
                bundle: try localizationBundle(language)
            )
            XCTAssertTrue(message.contains("2"), "Missing written count in \(language)")
            XCTAssertTrue(message.contains("5"), "Missing total count in \(language)")
            XCTAssertFalse(message.contains("%d"), "Unexpanded placeholder in \(language)")
            XCTAssertFalse(message.contains(rawDetail), "Raw write error exposed in \(language)")
        }
    }

    func testDatabaseSQLAndFileDetailsAreAvailableOnlyToLoggerDescription() throws {
        let databaseError = DatabaseError.prepareFailed(rawDetail, sql: rawSQL)
        let trackingError = ActivityTrackerPauseError.captureControlRecoveryFailed(rawDetail)
        let fileError = CoordinatedFileWriter.Error.cleanupFailed(
            path: rawPath,
            temporaryPath: rawTemporaryPath,
            message: rawDetail,
            originalMessage: "ORIGINAL_SENTINEL_do_not_show"
        )

        let databaseLog = UserFacingErrorMessage.technicalDescription(for: databaseError)
        XCTAssertTrue(databaseLog.contains(rawDetail))
        XCTAssertTrue(databaseLog.contains(rawSQL))
        let trackingLog = UserFacingErrorMessage.technicalDescription(for: trackingError)
        XCTAssertTrue(trackingLog.contains(rawDetail))
        let fileLog = UserFacingErrorMessage.technicalDescription(for: fileError)
        XCTAssertTrue(fileLog.contains(rawPath))
        XCTAssertTrue(fileLog.contains(rawTemporaryPath))
        XCTAssertTrue(fileLog.contains(rawDetail))

        for language in ["en", "zh-Hans"] {
            let bundle = try localizationBundle(language)
            let databaseUI = UserFacingErrorMessage.message(for: databaseError, bundle: bundle)
            let trackingUI = UserFacingErrorMessage.message(for: trackingError, bundle: bundle)
            let fileUI = UserFacingErrorMessage.message(for: fileError, bundle: bundle)
            let formattedDatabaseUI = UserFacingErrorMessage.loggedFormattedMessage(
                for: databaseError,
                formatKey: "export.now.failed",
                context: "Verify safe formatted user error",
                category: "test",
                bundle: bundle
            )
            let autoExportUI = ReportService.autoExportFailureMessage(
                kind: .daily,
                error: ReportError.writeFailed(rawDetail),
                bundle: bundle
            )
            for fragment in [rawDetail, rawSQL, rawPath, rawTemporaryPath, "ORIGINAL_SENTINEL_do_not_show"] {
                XCTAssertFalse(databaseUI.contains(fragment))
                XCTAssertFalse(trackingUI.contains(fragment))
                XCTAssertFalse(fileUI.contains(fragment))
                XCTAssertFalse(formattedDatabaseUI.contains(fragment))
                XCTAssertFalse(autoExportUI.contains(fragment))
            }
            XCTAssertFalse(formattedDatabaseUI.contains("export.now.failed"))
            XCTAssertFalse(autoExportUI.contains("reports.auto_daily.failed"))
        }
    }

    private var everySupportedErrorCase: [(String, Swift.Error)] {
        [
            ("tracking.boundaryCheckpointFailed", ActivityTrackerPauseError.boundaryCheckpointFailed(rawDetail)),
            ("tracking.boundaryPersistenceFailed", ActivityTrackerPauseError.boundaryPersistenceFailed(rawDetail)),
            ("tracking.sessionTransitionFailed", ActivityTrackerPauseError.sessionTransitionFailed(rawDetail)),
            ("tracking.captureControlRecoveryFailed", ActivityTrackerPauseError.captureControlRecoveryFailed(rawDetail)),
            ("tracking.resumePersistenceFailed", ActivityTrackerPauseError.resumePersistenceFailed(rawDetail)),
            ("tracking.boundaryNotDurable", ActivityTrackerPauseError.boundaryNotDurable),
            ("tracking.trackerStopped", ActivityTrackerPauseError.trackerStopped),
            ("database.archiveAccessDisabledAfterWipe", DatabaseError.archiveAccessDisabledAfterWipe),
            ("database.archiveInUse", DatabaseError.archiveInUse),
            ("database.openFailed", DatabaseError.openFailed(rawDetail)),
            ("database.keyManagementFailed", DatabaseError.keyManagementFailed(rawDetail)),
            ("database.encryptionFailed", DatabaseError.encryptionFailed(rawDetail)),
            ("database.migrationFailed", DatabaseError.migrationFailed(rawDetail)),
            ("database.prepareFailed", DatabaseError.prepareFailed(rawDetail, sql: rawSQL)),
            ("database.bindFailed", DatabaseError.bindFailed(rawDetail, sql: rawSQL)),
            ("database.stepFailed", DatabaseError.stepFailed(rawDetail, sql: rawSQL)),
            ("database.executeFailed", DatabaseError.executeFailed(rawDetail, sql: rawSQL)),
            ("database.unknown", DatabaseError.unknown(rawDetail)),
            ("note.invalidContent", NoteUpdateError.invalidContent),
            ("note.changedOrMissing", NoteUpdateError.changedOrMissing),
            ("review.invalidRange", ReviewDomainError.invalidRange),
            ("review.invalidDraft", ReviewDomainError.invalidDraft),
            ("review.draftOutsideReplacementRange", ReviewDomainError.draftOutsideReplacementRange),
            ("review.invalidEvidenceRange", ReviewDomainError.invalidEvidenceRange),
            ("review.invalidOverride", ReviewDomainError.invalidOverride),
            ("review.workBlockNotFound", ReviewDomainError.workBlockNotFound),
            ("review.completedReviewSnapshotNotFound", ReviewDomainError.completedReviewSnapshotNotFound),
            ("review.reviewedWorkBlockIsFrozen", ReviewDomainError.reviewedWorkBlockIsFrozen),
            ("review.reviewedRangeIsFrozen", ReviewDomainError.reviewedRangeIsFrozen(checkpoint: rawDomainID)),
            ("review.nonContiguousReview", ReviewDomainError.nonContiguousReview(expectedStart: rawDomainID)),
            ("review.reviewInboxChanged", ReviewDomainError.reviewInboxChanged),
            ("review.splitPointOutsideEffectiveRange", ReviewDomainError.splitPointOutsideEffectiveRange),
            ("review.mergeRequiresAtLeastTwoBlocks", ReviewDomainError.mergeRequiresAtLeastTwoBlocks),
            ("review.duplicateWorkBlockSelection", ReviewDomainError.duplicateWorkBlockSelection),
            ("review.workBlocksNotMergeable", ReviewDomainError.workBlocksNotMergeable),
            ("review.invalidMergeIntent", ReviewDomainError.invalidMergeIntent),
            ("review.reviewRevisionSnapshotNotFound", ReviewDomainError.reviewRevisionSnapshotNotFound),
            ("review.reviewRevisionMustTargetCurrentLeaf", ReviewDomainError.reviewRevisionMustTargetCurrentLeaf(currentLeafId: rawDomainID)),
            ("review.reviewRevisionRequiresAtLeastOneBlock", ReviewDomainError.reviewRevisionRequiresAtLeastOneBlock),
            ("review.invalidReviewRevisionBlock", ReviewDomainError.invalidReviewRevisionBlock),
            ("review.reviewRevisionBlockOutsideSnapshotRange", ReviewDomainError.reviewRevisionBlockOutsideSnapshotRange),
            ("review.reviewRevisionBlocksNotChronological", ReviewDomainError.reviewRevisionBlocksNotChronological),
            ("review.reviewRevisionBlocksOverlap", ReviewDomainError.reviewRevisionBlocksOverlap),
            ("review.reviewRevisionSourceBlockNotFound", ReviewDomainError.reviewRevisionSourceBlockNotFound(id: rawDomainID)),
            ("review.reviewRevisionTagNotFound", ReviewDomainError.reviewRevisionTagNotFound(id: rawDomainID)),
            ("review.invalidReviewRevisionEvidence", ReviewDomainError.invalidReviewRevisionEvidence),
            ("completion.invalidCutoff", ReviewCompletionError.invalidCutoff),
            ("completion.completionAlreadyInProgress", ReviewCompletionError.completionAlreadyInProgress),
            ("completion.noPendingWorkAtCutoff", ReviewCompletionError.noPendingWorkAtCutoff),
            ("reviewMarkdown.snapshotNotFound", ReviewMarkdownExportError.snapshotNotFound),
            ("reviewMarkdown.noFolderSelected", ReviewMarkdownExportError.noFolderSelected),
            ("reviewMarkdown.noBlocks", ReviewMarkdownExportError.noBlocks),
            ("reviewMarkdown.folderPermissionDenied", ReviewMarkdownExportError.folderPermissionDenied),
            ("reviewMarkdown.writeFailed", ReviewMarkdownExportError.writeFailed(rawDetail)),
            ("reviewMarkdown.partialWrite", ReviewMarkdownExportError.partialWrite(writtenFileCount: 2, totalFileCount: 5, message: rawDetail)),
            ("reviewMarkdown.historyWriteFailed", ReviewMarkdownExportError.historyWriteFailed(exportError: rawDetail, historyError: rawSQL)),
            ("report.missingFolderSelection", ReportError.missingFolderSelection),
            ("report.permissionDenied", ReportError.permissionDenied),
            ("report.openFailed", ReportError.openFailed),
            ("report.writeFailed", ReportError.writeFailed(rawDetail)),
            ("report.bookmarkResolveFailed", ReportError.bookmarkResolveFailed(rawDetail)),
            ("file.concurrentModification", CoordinatedFileWriter.Error.concurrentModification(path: rawPath)),
            ("file.unsupportedFileType", CoordinatedFileWriter.Error.unsupportedFileType(path: rawPath)),
            ("file.coordinatedURLChanged", CoordinatedFileWriter.Error.coordinatedURLChanged(path: rawPath, coordinatedPath: rawTemporaryPath)),
            ("file.coordinationFailed", CoordinatedFileWriter.Error.coordinationFailed(path: rawPath, message: rawDetail)),
            ("file.readFailed", CoordinatedFileWriter.Error.readFailed(path: rawPath, message: rawDetail)),
            ("file.writeFailed", CoordinatedFileWriter.Error.writeFailed(path: rawPath, message: rawDetail)),
            ("file.cleanupFailed", CoordinatedFileWriter.Error.cleanupFailed(path: rawPath, temporaryPath: rawTemporaryPath, message: rawDetail, originalMessage: rawSQL)),
            ("markdown.missingDelimiters", ManagedMarkdownBlockWriter.Error.missingDelimiters(blockID: rawBlockID)),
            ("markdown.malformedDelimiters", ManagedMarkdownBlockWriter.Error.malformedDelimiters(blockID: rawBlockID))
        ]
    }

    private func localizationBundle(_ language: String) throws -> Bundle {
        let path = try XCTUnwrap(
            Bundle.main.path(forResource: language, ofType: "lproj"),
            "Missing \(language).lproj in the app test host"
        )
        return try XCTUnwrap(Bundle(path: path))
    }

    private func formatTokens(in value: String) -> [String] {
        let expression = try! NSRegularExpression(pattern: #"%(?:\d+\$)?(?:lld|ld|d|@)"#)
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return expression.matches(in: value, range: range).compactMap { match in
            guard let tokenRange = Range(match.range, in: value) else { return nil }
            return String(value[tokenRange])
        }
    }
}
