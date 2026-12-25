//
//  ReportPresentationViews.swift
//  Chronicle
//
//  Created by Codex on 2026/4/17.
//

import SwiftUI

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
