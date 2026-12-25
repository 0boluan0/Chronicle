//
//  ReportSettings.swift
//  Chronicle
//
//  Created by Chronicle on 2026/1/13.
//

import Combine
import Foundation

@MainActor
final class ReportSettings: ObservableObject {
    static let shared = ReportSettings()

    private struct StoredTemplateConfiguration: Codable, Equatable {
        enum SourceKind: String, Codable {
            case builtIn
            case custom
        }

        static let currentSchemaVersion = 1

        let schemaVersion: Int
        let source: SourceKind
        let presetID: String?
        let customText: String?

        static func builtIn(_ preset: ReportTemplatePreset) -> Self {
            Self(
                schemaVersion: currentSchemaVersion,
                source: .builtIn,
                presetID: preset.rawValue,
                customText: nil
            )
        }

        static func custom(_ text: String) -> Self {
            Self(
                schemaVersion: currentSchemaVersion,
                source: .custom,
                presetID: nil,
                customText: text
            )
        }
    }

    private let defaults: UserDefaults
    nonisolated let csvExportOwnershipStore: CSVExportOwnershipStore
    private let compatibilityLanguageIdentifier: String
    private var dailyTemplateConfiguration: StoredTemplateConfiguration
    private var weeklyTemplateConfiguration: StoredTemplateConfiguration

    @Published var dailyDiagnostics: ReportExportDiagnostics?
    @Published var weeklyDiagnostics: ReportExportDiagnostics?
    @Published var csvDiagnostics: ReportExportDiagnostics?

    @Published var dailyFolderBookmark: Data? {
        didSet { saveData(dailyFolderBookmark, key: Keys.dailyFolderBookmark) }
    }
    @Published var weeklyFolderBookmark: Data? {
        didSet { saveData(weeklyFolderBookmark, key: Keys.weeklyFolderBookmark) }
    }
    @Published var csvFolderBookmark: Data? {
        didSet { saveData(csvFolderBookmark, key: Keys.csvFolderBookmark) }
    }
    @Published private(set) var templateRevision: UInt64 = 0

    var dailyTemplateText: String {
        get {
            templateText(
                configuration: dailyTemplateConfiguration,
                kind: .daily,
                languageIdentifier: compatibilityLanguageIdentifier
            )
        }
        set { setCustomDailyTemplate(newValue) }
    }

    var weeklyTemplateText: String {
        get {
            templateText(
                configuration: weeklyTemplateConfiguration,
                kind: .weekly,
                languageIdentifier: compatibilityLanguageIdentifier
            )
        }
        set { setCustomWeeklyTemplate(newValue) }
    }

    var dailyTemplateIsCustom: Bool {
        dailyTemplateConfiguration.source == .custom
    }

    var weeklyTemplateIsCustom: Bool {
        weeklyTemplateConfiguration.source == .custom
    }
    @Published var enableAutoDailyExport: Bool {
        didSet { defaults.set(enableAutoDailyExport, forKey: Keys.enableAutoDailyExport) }
    }
    @Published var enableAutoWeeklyExport: Bool {
        didSet { defaults.set(enableAutoWeeklyExport, forKey: Keys.enableAutoWeeklyExport) }
    }
    @Published var overwriteDailyExports: Bool {
        didSet { defaults.set(overwriteDailyExports, forKey: Keys.overwriteDailyExports) }
    }
    @Published var overwriteWeeklyExports: Bool {
        didSet { defaults.set(overwriteWeeklyExports, forKey: Keys.overwriteWeeklyExports) }
    }
    @Published var replaceOwnedCsvExports: Bool {
        didSet { defaults.set(replaceOwnedCsvExports, forKey: Keys.overwriteCsvExports) }
    }
    @Published var lastExportedDay: String? {
        didSet { saveString(lastExportedDay, key: Keys.lastExportedDay) }
    }
    @Published var lastExportedWeek: String? {
        didSet { saveString(lastExportedWeek, key: Keys.lastExportedWeek) }
    }
    @Published var lastAutoDailyAttemptDay: String? {
        didSet { saveString(lastAutoDailyAttemptDay, key: Keys.lastAutoDailyAttemptDay) }
    }
    @Published var lastAutoWeeklyAttemptWeek: String? {
        didSet { saveString(lastAutoWeeklyAttemptWeek, key: Keys.lastAutoWeeklyAttemptWeek) }
    }
    @Published var lastAutoDailyAttemptAt: Double {
        didSet { defaults.set(lastAutoDailyAttemptAt, forKey: Keys.lastAutoDailyAttemptAt) }
    }
    @Published var lastAutoWeeklyAttemptAt: Double {
        didSet { defaults.set(lastAutoWeeklyAttemptAt, forKey: Keys.lastAutoWeeklyAttemptAt) }
    }
    @Published var lastDailyExportAt: Double {
        didSet { defaults.set(lastDailyExportAt, forKey: Keys.lastDailyExportAt) }
    }
    @Published var lastWeeklyExportAt: Double {
        didSet { defaults.set(lastWeeklyExportAt, forKey: Keys.lastWeeklyExportAt) }
    }
    @Published var lastCsvExportAt: Double {
        didSet { defaults.set(lastCsvExportAt, forKey: Keys.lastCsvExportAt) }
    }
    @Published var lastTimesheetExportAt: Double {
        didSet { defaults.set(lastTimesheetExportAt, forKey: Keys.lastTimesheetExportAt) }
    }
    @Published var lastDailyExportFileName: String? {
        didSet { saveString(lastDailyExportFileName, key: Keys.lastDailyExportFileName) }
    }
    @Published var lastWeeklyExportFileName: String? {
        didSet { saveString(lastWeeklyExportFileName, key: Keys.lastWeeklyExportFileName) }
    }
    @Published var lastCsvExportFileName: String? {
        didSet { saveString(lastCsvExportFileName, key: Keys.lastCsvExportFileName) }
    }
    @Published var lastTimesheetExportFileName: String? {
        didSet { saveString(lastTimesheetExportFileName, key: Keys.lastTimesheetExportFileName) }
    }
    @Published var lastCsvExportDisposition: CSVExportDisposition? {
        didSet {
            saveString(lastCsvExportDisposition?.rawValue, key: Keys.lastCsvExportDisposition)
        }
    }
    @Published var lastTimesheetExportDisposition: CSVExportDisposition? {
        didSet {
            saveString(
                lastTimesheetExportDisposition?.rawValue,
                key: Keys.lastTimesheetExportDisposition
            )
        }
    }
    @Published var lastCsvExportPreservedConflictingFiles: Bool {
        didSet {
            defaults.set(
                lastCsvExportPreservedConflictingFiles,
                forKey: Keys.lastCsvExportPreservedConflictingFiles
            )
        }
    }
    @Published var lastTimesheetExportPreservedConflictingFiles: Bool {
        didSet {
            defaults.set(
                lastTimesheetExportPreservedConflictingFiles,
                forKey: Keys.lastTimesheetExportPreservedConflictingFiles
            )
        }
    }
    @Published var lastDailyExportIsError: Bool {
        didSet { defaults.set(lastDailyExportIsError, forKey: Keys.lastDailyExportIsError) }
    }
    @Published var lastWeeklyExportIsError: Bool {
        didSet { defaults.set(lastWeeklyExportIsError, forKey: Keys.lastWeeklyExportIsError) }
    }
    @Published var lastCsvExportIsError: Bool {
        didSet { defaults.set(lastCsvExportIsError, forKey: Keys.lastCsvExportIsError) }
    }
    @Published var lastTimesheetExportIsError: Bool {
        didSet { defaults.set(lastTimesheetExportIsError, forKey: Keys.lastTimesheetExportIsError) }
    }

    static let defaultDailyTemplate = ReportTemplatePreset.retrospective.dailyTemplate
    static let defaultWeeklyTemplate = ReportTemplatePreset.retrospective.weeklyTemplate

    static func defaultDailyTemplate(languageIdentifier: String) -> String {
        ReportTemplatePreset.retrospective.dailyTemplate(languageIdentifier: languageIdentifier)
    }

    static func defaultWeeklyTemplate(languageIdentifier: String) -> String {
        ReportTemplatePreset.retrospective.weeklyTemplate(languageIdentifier: languageIdentifier)
    }

    private enum Keys {
        static let dailyFolderBookmark = "reports.dailyFolderBookmark"
        static let weeklyFolderBookmark = "reports.weeklyFolderBookmark"
        static let csvFolderBookmark = "reports.csvFolderBookmark"
        static let dailyTemplateText = "reports.dailyTemplateText"
        static let weeklyTemplateText = "reports.weeklyTemplateText"
        static let dailyTemplateConfiguration = "reports.dailyTemplateConfiguration"
        static let weeklyTemplateConfiguration = "reports.weeklyTemplateConfiguration"
        static let enableAutoDailyExport = "reports.enableAutoDailyExport"
        static let enableAutoWeeklyExport = "reports.enableAutoWeeklyExport"
        static let overwriteDailyExports = "reports.overwriteDailyExports"
        static let overwriteWeeklyExports = "reports.overwriteWeeklyExports"
        static let overwriteCsvExports = "reports.overwriteCsvExports"
        static let lastExportedDay = "reports.lastExportedDay"
        static let lastExportedWeek = "reports.lastExportedWeek"
        static let lastAutoDailyAttemptDay = "reports.lastAutoDailyAttemptDay"
        static let lastAutoWeeklyAttemptWeek = "reports.lastAutoWeeklyAttemptWeek"
        static let lastAutoDailyAttemptAt = "reports.lastAutoDailyAttemptAt"
        static let lastAutoWeeklyAttemptAt = "reports.lastAutoWeeklyAttemptAt"
        static let lastDailyExportAt = "reports.lastDailyExportAt"
        static let lastWeeklyExportAt = "reports.lastWeeklyExportAt"
        static let lastCsvExportAt = "reports.lastCsvExportAt"
        static let lastTimesheetExportAt = "reports.lastTimesheetExportAt"
        static let lastDailyExportFileName = "reports.lastDailyExportFileName"
        static let lastWeeklyExportFileName = "reports.lastWeeklyExportFileName"
        static let lastCsvExportFileName = "reports.lastCsvExportFileName"
        static let lastTimesheetExportFileName = "reports.lastTimesheetExportFileName"
        static let lastCsvExportDisposition = "reports.lastCsvExportDisposition"
        static let lastTimesheetExportDisposition = "reports.lastTimesheetExportDisposition"
        static let lastCsvExportPreservedConflictingFiles =
            "reports.lastCsvExportPreservedConflictingFiles"
        static let lastTimesheetExportPreservedConflictingFiles =
            "reports.lastTimesheetExportPreservedConflictingFiles"
        // Compatibility-only keys. Older builds persisted already-localized
        // presentation copy here; it must never be replayed in a new language.
        static let lastDailyExportMessage = "reports.lastDailyExportMessage"
        static let lastWeeklyExportMessage = "reports.lastWeeklyExportMessage"
        static let lastCsvExportMessage = "reports.lastCsvExportMessage"
        static let lastTimesheetExportMessage = "reports.lastTimesheetExportMessage"
        static let lastDailyExportIsError = "reports.lastDailyExportIsError"
        static let lastWeeklyExportIsError = "reports.lastWeeklyExportIsError"
        static let lastCsvExportIsError = "reports.lastCsvExportIsError"
        static let lastTimesheetExportIsError = "reports.lastTimesheetExportIsError"
    }

    private convenience init() {
        self.init(
            defaults: AppRuntime.configuredDefaults(),
            languageIdentifier: AppLanguageManager.shared.currentLanguage
        )
    }

    private init(defaults: UserDefaults, languageIdentifier: String) {
        self.defaults = defaults
        csvExportOwnershipStore = CSVExportOwnershipStore(defaults: defaults)
        compatibilityLanguageIdentifier = languageIdentifier
        dailyTemplateConfiguration = Self.loadTemplateConfiguration(
            dataKey: Keys.dailyTemplateConfiguration,
            legacyTextKey: Keys.dailyTemplateText,
            defaults: defaults,
            matchingPreset: ReportTemplatePreset.matchingDailyPreset(for:)
        )
        weeklyTemplateConfiguration = Self.loadTemplateConfiguration(
            dataKey: Keys.weeklyTemplateConfiguration,
            legacyTextKey: Keys.weeklyTemplateText,
            defaults: defaults,
            matchingPreset: ReportTemplatePreset.matchingWeeklyPreset(for:)
        )
        Self.persistTemplateConfiguration(
            dailyTemplateConfiguration,
            dataKey: Keys.dailyTemplateConfiguration,
            legacyTextKey: Keys.dailyTemplateText,
            defaults: defaults,
            template: { $0.dailyTemplate(languageIdentifier: languageIdentifier) }
        )
        Self.persistTemplateConfiguration(
            weeklyTemplateConfiguration,
            dataKey: Keys.weeklyTemplateConfiguration,
            legacyTextKey: Keys.weeklyTemplateText,
            defaults: defaults,
            template: { $0.weeklyTemplate(languageIdentifier: languageIdentifier) }
        )
        dailyFolderBookmark = defaults.data(forKey: Keys.dailyFolderBookmark)
        weeklyFolderBookmark = defaults.data(forKey: Keys.weeklyFolderBookmark)
        csvFolderBookmark = defaults.data(forKey: Keys.csvFolderBookmark)
        enableAutoDailyExport = defaults.bool(forKey: Keys.enableAutoDailyExport)
        enableAutoWeeklyExport = defaults.bool(forKey: Keys.enableAutoWeeklyExport)
        overwriteDailyExports = defaults.bool(forKey: Keys.overwriteDailyExports)
        overwriteWeeklyExports = defaults.bool(forKey: Keys.overwriteWeeklyExports)
        // Preserve the old preference key, but narrow its meaning. A legacy
        // `true` now authorizes only exact, receipt-backed Chronicle exports;
        // unknown and edited files are always kept.
        replaceOwnedCsvExports = defaults.bool(forKey: Keys.overwriteCsvExports)
        lastExportedDay = defaults.string(forKey: Keys.lastExportedDay)
        lastExportedWeek = defaults.string(forKey: Keys.lastExportedWeek)
        lastAutoDailyAttemptDay = defaults.string(forKey: Keys.lastAutoDailyAttemptDay)
        lastAutoWeeklyAttemptWeek = defaults.string(forKey: Keys.lastAutoWeeklyAttemptWeek)
        lastAutoDailyAttemptAt = defaults.double(forKey: Keys.lastAutoDailyAttemptAt)
        lastAutoWeeklyAttemptAt = defaults.double(forKey: Keys.lastAutoWeeklyAttemptAt)
        lastDailyExportAt = defaults.double(forKey: Keys.lastDailyExportAt)
        lastWeeklyExportAt = defaults.double(forKey: Keys.lastWeeklyExportAt)
        lastCsvExportAt = defaults.double(forKey: Keys.lastCsvExportAt)
        lastTimesheetExportAt = defaults.double(forKey: Keys.lastTimesheetExportAt)
        lastDailyExportFileName = defaults.string(forKey: Keys.lastDailyExportFileName)
        lastWeeklyExportFileName = defaults.string(forKey: Keys.lastWeeklyExportFileName)
        lastCsvExportFileName = defaults.string(forKey: Keys.lastCsvExportFileName)
        lastTimesheetExportFileName = defaults.string(forKey: Keys.lastTimesheetExportFileName)
        lastCsvExportDisposition = Self.loadExportDisposition(
            key: Keys.lastCsvExportDisposition,
            defaults: defaults
        )
        lastTimesheetExportDisposition = Self.loadExportDisposition(
            key: Keys.lastTimesheetExportDisposition,
            defaults: defaults
        )
        lastCsvExportPreservedConflictingFiles = defaults.bool(
            forKey: Keys.lastCsvExportPreservedConflictingFiles
        )
        lastTimesheetExportPreservedConflictingFiles = defaults.bool(
            forKey: Keys.lastTimesheetExportPreservedConflictingFiles
        )
        lastDailyExportIsError = defaults.bool(forKey: Keys.lastDailyExportIsError)
        lastWeeklyExportIsError = defaults.bool(forKey: Keys.lastWeeklyExportIsError)
        lastCsvExportIsError = defaults.bool(forKey: Keys.lastCsvExportIsError)
        lastTimesheetExportIsError = defaults.bool(forKey: Keys.lastTimesheetExportIsError)

        // Older builds persisted already-localized success and failure copy.
        // Retain timestamps, neutral artifact names, and recognized disposition
        // state, but discard localized presentation payload unconditionally. The
        // UI derives fresh copy from those neutral values in the active language.
        defaults.removeObject(forKey: Keys.lastDailyExportMessage)
        defaults.removeObject(forKey: Keys.lastWeeklyExportMessage)
        defaults.removeObject(forKey: Keys.lastCsvExportMessage)
        defaults.removeObject(forKey: Keys.lastTimesheetExportMessage)

        if lastDailyExportIsError {
            lastDailyExportFileName = nil
        }
        if lastWeeklyExportIsError {
            lastWeeklyExportFileName = nil
        }
        if lastCsvExportIsError {
            lastCsvExportFileName = nil
            lastCsvExportDisposition = nil
            lastCsvExportPreservedConflictingFiles = false
        }
        if lastTimesheetExportIsError {
            lastTimesheetExportFileName = nil
            lastTimesheetExportDisposition = nil
            lastTimesheetExportPreservedConflictingFiles = false
        }
    }

#if DEBUG
    static func makeTestInstance(
        defaults: UserDefaults,
        languageIdentifier: String? = nil
    ) -> ReportSettings {
        ReportSettings(
            defaults: defaults,
            languageIdentifier: languageIdentifier
                ?? ReportTemplatePreset.defaultLanguageIdentifier
        )
    }
#endif

    func displayedDailyTemplate(languageIdentifier: String) -> String {
        templateText(
            configuration: dailyTemplateConfiguration,
            kind: .daily,
            languageIdentifier: languageIdentifier
        )
    }

    func displayedWeeklyTemplate(languageIdentifier: String) -> String {
        templateText(
            configuration: weeklyTemplateConfiguration,
            kind: .weekly,
            languageIdentifier: languageIdentifier
        )
    }

    func setCustomDailyTemplate(_ text: String) {
        guard dailyTemplateConfiguration != .custom(text) else { return }
        dailyTemplateConfiguration = .custom(text)
        persistDailyTemplate(languageIdentifier: AppLanguageManager.shared.currentLanguage)
        templateRevision &+= 1
    }

    func setCustomWeeklyTemplate(_ text: String) {
        guard weeklyTemplateConfiguration != .custom(text) else { return }
        weeklyTemplateConfiguration = .custom(text)
        persistWeeklyTemplate(languageIdentifier: AppLanguageManager.shared.currentLanguage)
        templateRevision &+= 1
    }

    func applyDailyPreset(_ preset: ReportTemplatePreset, languageIdentifier: String) {
        let configuration = StoredTemplateConfiguration.builtIn(preset)
        guard dailyTemplateConfiguration != configuration else { return }
        dailyTemplateConfiguration = configuration
        persistDailyTemplate(languageIdentifier: languageIdentifier)
        templateRevision &+= 1
    }

    func applyWeeklyPreset(_ preset: ReportTemplatePreset, languageIdentifier: String) {
        let configuration = StoredTemplateConfiguration.builtIn(preset)
        guard weeklyTemplateConfiguration != configuration else { return }
        weeklyTemplateConfiguration = configuration
        persistWeeklyTemplate(languageIdentifier: languageIdentifier)
        templateRevision &+= 1
    }

    func resetDailyTemplate(languageIdentifier: String) {
        applyDailyPreset(.retrospective, languageIdentifier: languageIdentifier)
    }

    func resetWeeklyTemplate(languageIdentifier: String) {
        applyWeeklyPreset(.retrospective, languageIdentifier: languageIdentifier)
    }

    func templateSnapshot(for kind: ReportKind, languageIdentifier: String) -> String {
        switch kind {
        case .daily:
            return displayedDailyTemplate(languageIdentifier: languageIdentifier)
        case .weekly:
            return displayedWeeklyTemplate(languageIdentifier: languageIdentifier)
        }
    }

    private func templateText(
        configuration: StoredTemplateConfiguration,
        kind: ReportKind,
        languageIdentifier: String
    ) -> String {
        switch configuration.source {
        case .builtIn:
            guard let presetID = configuration.presetID,
                  let preset = ReportTemplatePreset(rawValue: presetID) else {
                return ""
            }
            switch kind {
            case .daily:
                return preset.dailyTemplate(languageIdentifier: languageIdentifier)
            case .weekly:
                return preset.weeklyTemplate(languageIdentifier: languageIdentifier)
            }
        case .custom:
            return configuration.customText ?? ""
        }
    }

    private func persistDailyTemplate(languageIdentifier: String) {
        Self.persistTemplateConfiguration(
            dailyTemplateConfiguration,
            dataKey: Keys.dailyTemplateConfiguration,
            legacyTextKey: Keys.dailyTemplateText,
            defaults: defaults,
            template: { $0.dailyTemplate(languageIdentifier: languageIdentifier) }
        )
    }

    private func persistWeeklyTemplate(languageIdentifier: String) {
        Self.persistTemplateConfiguration(
            weeklyTemplateConfiguration,
            dataKey: Keys.weeklyTemplateConfiguration,
            legacyTextKey: Keys.weeklyTemplateText,
            defaults: defaults,
            template: { $0.weeklyTemplate(languageIdentifier: languageIdentifier) }
        )
    }

    private static func loadTemplateConfiguration(
        dataKey: String,
        legacyTextKey: String,
        defaults: UserDefaults,
        matchingPreset: (String) -> ReportTemplatePreset?
    ) -> StoredTemplateConfiguration {
        let configurationKeyExists = defaults.object(forKey: dataKey) != nil
        if let data = defaults.data(forKey: dataKey),
           let decoded = try? JSONDecoder().decode(StoredTemplateConfiguration.self, from: data),
           decoded.schemaVersion == StoredTemplateConfiguration.currentSchemaVersion {
            switch decoded.source {
            case .builtIn:
                if let presetID = decoded.presetID,
                   ReportTemplatePreset(rawValue: presetID) != nil {
                    return decoded
                }
            case .custom:
                if decoded.customText != nil {
                    return decoded
                }
            }
        }

        // Once the provenance key exists, never infer source from its text mirror.
        // If a future/invalid payload cannot be decoded, treating that mirror as
        // custom is the only recovery path that cannot silently rewrite user text.
        if configurationKeyExists {
            return .custom(defaults.string(forKey: legacyTextKey) ?? "")
        }

        guard let legacyText = defaults.string(forKey: legacyTextKey) else {
            return .builtIn(.retrospective)
        }
        if let preset = matchingPreset(legacyText) {
            return .builtIn(preset)
        }
        return .custom(legacyText)
    }

    private static func persistTemplateConfiguration(
        _ configuration: StoredTemplateConfiguration,
        dataKey: String,
        legacyTextKey: String,
        defaults: UserDefaults,
        template: (ReportTemplatePreset) -> String
    ) {
        if let data = try? JSONEncoder().encode(configuration) {
            defaults.set(data, forKey: dataKey)
        }

        let compatibilityText: String
        switch configuration.source {
        case .builtIn:
            if let presetID = configuration.presetID,
               let preset = ReportTemplatePreset(rawValue: presetID) {
                compatibilityText = template(preset)
            } else {
                compatibilityText = ""
            }
        case .custom:
            compatibilityText = configuration.customText ?? ""
        }
        defaults.set(compatibilityText, forKey: legacyTextKey)
    }

    func dailyExportSucceeded(for date: Date, calendar: Calendar = .current) -> Bool {
        guard !lastDailyExportIsError else { return false }

        let selectedDay = ReportService.dayKey(for: date)
        if let lastExportedDay {
            return lastExportedDay == selectedDay
        }

        guard lastDailyExportAt > 0 else { return false }
        let exportedDate = Date(timeIntervalSince1970: lastDailyExportAt)
        return calendar.isDate(exportedDate, inSameDayAs: date)
    }

    func dailyExportFailed(for date: Date, calendar: Calendar = .current) -> Bool {
        guard lastDailyExportIsError, lastDailyExportAt > 0 else { return false }

        let exportedDate = Date(timeIntervalSince1970: lastDailyExportAt)
        return calendar.isDate(exportedDate, inSameDayAs: date)
    }

    func weeklyExportSucceeded(for date: Date) -> Bool {
        guard !lastWeeklyExportIsError else { return false }

        let selectedWeek = ReportService.weekKey(for: date)
        if let lastExportedWeek {
            return lastExportedWeek == selectedWeek
        }

        guard lastWeeklyExportAt > 0 else { return false }
        let exportedDate = Date(timeIntervalSince1970: lastWeeklyExportAt)
        return ReportService.weekKey(for: exportedDate) == selectedWeek
    }

    func updateDailyFolderBookmark(url: URL) throws {
        let data = try url.bookmarkData(
            options: bookmarkCreationOptions,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        dailyFolderBookmark = data
        TelemetryService.shared.increment("export_folder_set_daily")
    }

    func updateWeeklyFolderBookmark(url: URL) throws {
        let data = try url.bookmarkData(
            options: bookmarkCreationOptions,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        weeklyFolderBookmark = data
        TelemetryService.shared.increment("export_folder_set_weekly")
    }

    func updateCsvFolderBookmark(url: URL) throws {
        let data = try url.bookmarkData(
            options: bookmarkCreationOptions,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        csvFolderBookmark = data
        TelemetryService.shared.increment("export_folder_set_csv")
    }

    func resolveDailyFolderURL() throws -> URL? {
        try resolveFolderURL(from: dailyFolderBookmark) { refreshed in
            self.dailyFolderBookmark = refreshed
        }
    }

    func resolveWeeklyFolderURL() throws -> URL? {
        try resolveFolderURL(from: weeklyFolderBookmark) { refreshed in
            self.weeklyFolderBookmark = refreshed
        }
    }

    func resolveCsvFolderURL() throws -> URL? {
        try resolveFolderURL(from: csvFolderBookmark) { refreshed in
            self.csvFolderBookmark = refreshed
        }
    }

    var dailyFolderDisplayPath: String {
        displayPath(from: dailyFolderBookmark)
    }

    var weeklyFolderDisplayPath: String {
        displayPath(from: weeklyFolderBookmark)
    }

    var csvFolderDisplayPath: String {
        displayPath(from: csvFolderBookmark)
    }

    private func displayPath(from data: Data?) -> String {
        (try? resolveFolderURL(from: data, refresh: nil)?.path) ?? L("reports.folder.not_set")
    }

    private func resolveFolderURL(from data: Data?, refresh: ((Data) -> Void)?) throws -> URL? {
        guard let data else { return nil }
        var stale = false
        let url = try URL(
            resolvingBookmarkData: data,
            options: bookmarkResolutionOptions,
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        )
        if stale, let refresh {
            let refreshed = try url.bookmarkData(
                options: bookmarkCreationOptions,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            refresh(refreshed)
        }
        return url
    }

    private var bookmarkCreationOptions: URL.BookmarkCreationOptions {
        AppRuntime.isAppSandboxed ? [.withSecurityScope] : []
    }

    private var bookmarkResolutionOptions: URL.BookmarkResolutionOptions {
        AppRuntime.isAppSandboxed ? [.withSecurityScope, .withoutUI] : [.withoutUI]
    }

    private func saveData(_ data: Data?, key: String) {
        if let data {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    private func saveString(_ value: String?, key: String) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    private static func loadExportDisposition(
        key: String,
        defaults: UserDefaults
    ) -> CSVExportDisposition? {
        guard let rawValue = defaults.string(forKey: key) else { return nil }
        // Preserve unknown future values so opening the same profile in an older
        // build cannot erase state a newer build still understands.
        return CSVExportDisposition(rawValue: rawValue)
    }

    func bookmarkData(for kind: ReportFolderKind) -> Data? {
        switch kind {
        case .daily:
            return dailyFolderBookmark
        case .weekly:
            return weeklyFolderBookmark
        case .csv:
            return csvFolderBookmark
        }
    }

    /// Captures the destination that belongs to a user action. Long-running
    /// exports must keep using this selection even if a later action changes the
    /// configured folder before the file is written.
    func destinationSnapshot(for kind: ReportFolderKind) -> ReportFolderSelectionSnapshot {
        let bookmarkData = bookmarkData(for: kind)
        return ReportFolderSelectionSnapshot(
            kind: kind,
            bookmarkData: bookmarkData,
            displayPath: bookmarkData == nil ? "" : displayPath(from: bookmarkData)
        )
    }

    func setBookmarkData(_ data: Data?, for kind: ReportFolderKind) {
        let update = {
            switch kind {
            case .daily:
                self.dailyFolderBookmark = data
            case .weekly:
                self.weeklyFolderBookmark = data
            case .csv:
                self.csvFolderBookmark = data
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

    /// Replaces a stale bookmark only when it is still the selection that was
    /// originally resolved. A background export or health probe must never
    /// overwrite a newer folder chosen while its check was in flight.
    @discardableResult
    func replaceBookmarkData(
        _ replacement: Data,
        for kind: ReportFolderKind,
        ifCurrent expected: Data
    ) -> Bool {
        let replace = { () -> Bool in
            guard self.bookmarkData(for: kind) == expected else { return false }
            switch kind {
            case .daily:
                self.dailyFolderBookmark = replacement
            case .weekly:
                self.weeklyFolderBookmark = replacement
            case .csv:
                self.csvFolderBookmark = replacement
            }
            return true
        }

        if Thread.isMainThread {
            return replace()
        }
        return DispatchQueue.main.sync(execute: replace)
    }

    func setDiagnostics(_ diagnostics: ReportExportDiagnostics?, for kind: ReportFolderKind) {
        let update = {
            switch kind {
            case .daily:
                self.dailyDiagnostics = diagnostics
            case .weekly:
                self.weeklyDiagnostics = diagnostics
            case .csv:
                self.csvDiagnostics = diagnostics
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

    /// Publishes destination diagnostics only while they still describe the
    /// configured folder that initiated the check or export.
    @discardableResult
    func setDiagnostics(
        _ diagnostics: ReportExportDiagnostics?,
        for kind: ReportFolderKind,
        ifCurrent expectedBookmarkData: Data?
    ) -> Bool {
        let update = { () -> Bool in
            guard self.bookmarkData(for: kind) == expectedBookmarkData else { return false }
            switch kind {
            case .daily:
                self.dailyDiagnostics = diagnostics
            case .weekly:
                self.weeklyDiagnostics = diagnostics
            case .csv:
                self.csvDiagnostics = diagnostics
            }
            return true
        }

        if Thread.isMainThread {
            return update()
        }
        return DispatchQueue.main.sync(execute: update)
    }

    func recordExportSuccess(
        kind: ReportFolderKind,
        fileName: String,
        disposition: CSVExportDisposition? = nil,
        preservedConflictingFiles: Bool = false,
        date: Date = Date()
    ) {
        updateExportResult(
            kind: kind,
            fileName: fileName,
            disposition: disposition,
            preservedConflictingFiles: preservedConflictingFiles,
            isError: false,
            date: date
        )
    }

    func recordExportFailure(kind: ReportFolderKind, date: Date = Date()) {
        updateExportResult(
            kind: kind,
            fileName: nil,
            disposition: nil,
            preservedConflictingFiles: false,
            isError: true,
            date: date
        )
    }

    private func updateExportResult(
        kind: ReportFolderKind,
        fileName: String?,
        disposition: CSVExportDisposition?,
        preservedConflictingFiles: Bool,
        isError: Bool,
        date: Date
    ) {
        let update = {
            let timestamp = date.timeIntervalSince1970
            switch kind {
            case .daily:
                self.lastDailyExportAt = timestamp
                self.lastDailyExportFileName = fileName
                self.lastDailyExportIsError = isError
            case .weekly:
                self.lastWeeklyExportAt = timestamp
                self.lastWeeklyExportFileName = fileName
                self.lastWeeklyExportIsError = isError
            case .csv:
                self.lastCsvExportAt = timestamp
                self.lastCsvExportFileName = fileName
                self.lastCsvExportDisposition = isError ? nil : disposition
                self.lastCsvExportPreservedConflictingFiles = isError
                    ? false
                    : preservedConflictingFiles
                self.lastCsvExportIsError = isError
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

    func recordTimesheetExportSuccess(
        fileName: String,
        disposition: CSVExportDisposition? = nil,
        preservedConflictingFiles: Bool = false,
        date: Date = Date()
    ) {
        updateTimesheetExportResult(
            fileName: fileName,
            disposition: disposition,
            preservedConflictingFiles: preservedConflictingFiles,
            isError: false,
            date: date
        )
    }

    func recordTimesheetExportFailure(date: Date = Date()) {
        updateTimesheetExportResult(
            fileName: nil,
            disposition: nil,
            preservedConflictingFiles: false,
            isError: true,
            date: date
        )
    }

    private func updateTimesheetExportResult(
        fileName: String?,
        disposition: CSVExportDisposition?,
        preservedConflictingFiles: Bool,
        isError: Bool,
        date: Date
    ) {
        let update = {
            self.lastTimesheetExportAt = date.timeIntervalSince1970
            self.lastTimesheetExportFileName = fileName
            self.lastTimesheetExportDisposition = isError ? nil : disposition
            self.lastTimesheetExportPreservedConflictingFiles = isError
                ? false
                : preservedConflictingFiles
            self.lastTimesheetExportIsError = isError
        }

        if Thread.isMainThread {
            update()
        } else {
            DispatchQueue.main.async {
                update()
            }
        }
    }

    func recordAutoAttempt(kind: ReportFolderKind, key: String, date: Date = Date()) {
        let update = {
            let timestamp = date.timeIntervalSince1970
            switch kind {
            case .daily:
                self.lastAutoDailyAttemptDay = key
                self.lastAutoDailyAttemptAt = timestamp
            case .weekly:
                self.lastAutoWeeklyAttemptWeek = key
                self.lastAutoWeeklyAttemptAt = timestamp
            case .csv:
                break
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

    func lastAutoAttemptKey(for kind: ReportFolderKind) -> String? {
        switch kind {
        case .daily:
            return lastAutoDailyAttemptDay
        case .weekly:
            return lastAutoWeeklyAttemptWeek
        case .csv:
            return nil
        }
    }

    func lastAutoAttemptAt(for kind: ReportFolderKind) -> Double {
        switch kind {
        case .daily:
            return lastAutoDailyAttemptAt
        case .weekly:
            return lastAutoWeeklyAttemptAt
        case .csv:
            return 0
        }
    }

    var configuredExportFolderKinds: [ReportFolderKind] {
        ReportFolderKind.allCases.filter { bookmarkData(for: $0) != nil }
    }

    var missingExportFolderKinds: [ReportFolderKind] {
        ReportFolderKind.allCases.filter { bookmarkData(for: $0) == nil }
    }

    var allExportFoldersConfigured: Bool {
        missingExportFolderKinds.isEmpty
    }
}

nonisolated enum ReportFolderKind: CaseIterable, Hashable, Sendable {
    case daily
    case weekly
    case csv
}

nonisolated struct ReportFolderSelectionSnapshot: Equatable, Sendable {
    let kind: ReportFolderKind
    let bookmarkData: Data?
    let displayPath: String
}

struct ReportExportDiagnostics: Identifiable {
    let id = UUID()
    let resolvedURL: String?
    let bookmarkStale: Bool?
    let startAccessing: Bool?
    /// Safe localized recovery copy only. Technical bookmark and file errors
    /// belong in AppLogger and must never cross this observable UI boundary.
    let userFacingErrorMessage: String?
}
