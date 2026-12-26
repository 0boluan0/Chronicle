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

extension ReportFolderKind {
    var locationID: String {
        switch self {
        case .daily:
            return "daily"
        case .weekly:
            return "weekly"
        case .csv:
            return "csv"
        }
    }

    var locationTitle: String {
        switch self {
        case .daily:
            return L("reports.daily.title")
        case .weekly:
            return L("reports.weekly.title")
        case .csv:
            return L("reports.csv.title")
        }
    }

    var locationIcon: String {
        switch self {
        case .daily: "doc.text"
        case .weekly: "calendar"
        case .csv: "tablecells"
        }
    }
}

/// On first use each picker names the file it affects. Keep the same
/// identities as the full rows for users who already have a destination.
struct ExportFolderChoices: View {
    let choose: (ReportFolderKind) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("reports.folder.first_use")
                .font(.body)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            MetadataLine(spacing: 10, lineSpacing: 10) {
                ForEach(ReportFolderKind.allCases, id: \.self) { kind in
                    choice(kind)
                }
            }
        }
    }

    private func choice(_ kind: ReportFolderKind) -> some View {
        let label = String(format: L("reports.folder.choose_for"), kind.locationTitle)
        return Button {
            choose(kind)
        } label: {
            Label(kind.locationTitle + "…", systemImage: kind.locationIcon)
        }
        .buttonStyle(.bordered)
        .help(Text(verbatim: label))
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityIdentifier("reports.readiness.choose.\(kind.locationID)")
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
