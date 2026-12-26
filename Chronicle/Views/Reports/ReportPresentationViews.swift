//
//  ReportPresentationViews.swift
//  Chronicle
//
//  Created by Codex on 2026/4/17.
//

import SwiftUI

/// Keep the full path selectable and spoken, even when the middle is
/// truncated. The last component distinguishes nearby export destinations.
struct ExportFolderLabel: View {
    let location: String
    var hasIssue = false
    var lines = 2

    var displayText: AttributedString {
        var text = AttributedString(location)
        if !hasIssue, location.hasPrefix("/"), !location.hasSuffix("/"),
           let slash = text.characters.lastIndex(of: "/") {
            let name = text.characters.index(after: slash)..<text.endIndex
            text[name].font = DesignSystem.Typography.smallLabel
            text[name].foregroundColor = DesignSystem.Colors.primaryText
        }
        return text
    }

    var body: some View {
        Text(displayText)
            .font(DesignSystem.Typography.caption)
            .foregroundStyle(hasIssue ? DesignSystem.Colors.caution : DesignSystem.Colors.secondaryText)
            .lineLimit(hasIssue ? nil : lines)
            .truncationMode(.middle)
            .fixedSize(horizontal: false, vertical: true)
            .help(Text(verbatim: location))
    }
}

struct ExportFormatsAndTemplatesView: View {
    var showTitle: Bool = false
    var useScrollView: Bool = true

    @Binding private var dailyNotes: String
    @Binding private var weeklyNotes: String
    private let onDepartureProtectionChange: (DashboardDepartureProtection) -> Void

    init(
        showTitle: Bool = false,
        useScrollView: Bool = true,
        dailyNotes: Binding<String> = .constant(""),
        weeklyNotes: Binding<String> = .constant(""),
        onDepartureProtectionChange: @escaping (DashboardDepartureProtection) -> Void = { _ in }
    ) {
        self.showTitle = showTitle
        self.useScrollView = useScrollView
        _dailyNotes = dailyNotes
        _weeklyNotes = weeklyNotes
        self.onDepartureProtectionChange = onDepartureProtectionChange
    }

    var body: some View {
        ReportsWorkspaceView(
            showTitle: showTitle,
            useScrollView: useScrollView,
            mode: .formatsAndTemplates,
            dailyNotes: $dailyNotes,
            weeklyNotes: $weeklyNotes,
            onDepartureProtectionChange: onDepartureProtectionChange
        )
    }
}

struct ReviewReminderSettingsView: View {
    var body: some View {
        ReportsWorkspaceView(
            showTitle: false,
            useScrollView: false,
            mode: .reviewReminder
        )
    }
}

#Preview {
    ExportFormatsAndTemplatesView(showTitle: true)
        .environmentObject(AppState.shared)
}
