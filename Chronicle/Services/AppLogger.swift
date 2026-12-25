//
//  AppLogger.swift
//  Chronicle
//
//  Created by Chronicle on 2026/1/13.
//

import Foundation
import OSLog

enum AppLogger {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.Chronicle.Chronicle"

    static func log(_ message: String, category: String = "app") {
        // Archive bootstrap must not initialize AppState merely to decide whether to log. The
        // app activates this read only after the archive holds its final shared lifecycle lease
        // and defaults-backed runtime state has been constructed safely.
        guard AppRuntime.permitsDefaultsBackedRuntimeAccess else { return }
        guard AppState.shared.debugLoggingEnabled else { return }
        Logger(subsystem: subsystem, category: normalizedCategory(category))
            .info("\(message, privacy: .private)")
    }

    private static func normalizedCategory(_ category: String) -> String {
        let trimmedCategory = category.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedCategory.isEmpty ? "app" : trimmedCategory
    }
}
