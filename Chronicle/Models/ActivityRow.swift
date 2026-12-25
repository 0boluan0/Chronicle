//
//  ActivityRow.swift
//  Chronicle
//
//  Created by Chronicle on 2026/1/13.
//

import Foundation

nonisolated struct ActivityRow: Identifiable, Equatable, Sendable {
    let id: Int64
    let startTime: Int64
    let endTime: Int64
    let appName: String
    let bundleId: String?
    let windowTitle: String?
    let isIdle: Bool
    let tagId: Int64?
    let ruleTagId: Int64?
    let userTagOverrideId: Int64?
    let effectiveTagId: Int64?
}
