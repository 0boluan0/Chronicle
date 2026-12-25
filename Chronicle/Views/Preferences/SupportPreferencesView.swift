//
//  SupportPreferencesView.swift
//  Chronicle
//
//  Created by Codex on 2026/4/17.
//

import AppKit
import SwiftUI

struct SupportPreferencesView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var languageManager: AppLanguageManager
    @ObservedObject private var healthCheck = HealthCheckService.shared
    @ObservedObject private var feedbackBundleService = FeedbackBundleService.shared

    @State private var readinessStatus: StatusMessage?
    @State private var identityStatus: StatusMessage?
    @State private var docsStatus: StatusMessage?
    @State private var feedbackStatus: StatusMessage?
    @State private var hasTrackedOpen = false
    @State private var showHealthReport = false
    @AppStorage("preferences.support.openHealthReport") private var shouldOpenHealthReport = false

    private let releasesPageURL = URL(string: "https://github.com/0boluan0/Chronicle/releases")!
    private let dataSafetyGuideURL = URL(string: "https://github.com/0boluan0/Chronicle/blob/main/docs/data-safety.md")!
    private let migrationGuideURL = URL(string: "https://github.com/0boluan0/Chronicle/blob/main/docs/migrations-and-upgrades.md")!
    private let privacyPermissionsGuideURL = URL(string: "https://github.com/0boluan0/Chronicle/blob/main/docs/privacy-and-permissions.md")!

    private var isCreatingFeedbackBundle: Bool {
        feedbackBundleService.isCreating
    }

    var body: some View {
        PreferencesPageLayout(
            titleKey: "preferences.support",
            descriptionKey: "support.page.description",
            systemImage: readinessIconName,
            statusText: readinessText,
            statusSystemImage: readinessStatusIconName,
            tone: readinessTone
        ) {
            SectionCard(title: "support.readiness.title") {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                    supportStatusHeader(
                        systemImage: readinessIconName,
                        tone: readinessTone,
                        title: readinessHeadline,
                        detail: readinessDetail,
                        status: readinessText,
                        statusIcon: readinessStatusIconName,
                        accessibilityIdentifier: "support.readiness.header"
                    )

                    Divider()

                    supportReadinessFacts

                    readinessActionGroup

                    StatusBannerView(status: readinessStatus, accessibilityIdentifier: "support.readinessStatus")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            SectionCard(title: "support.identity.title") {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                    supportStatusHeader(
                        systemImage: "arrow.down.app",
                        tone: .info,
                        title: String(format: L("support.identity.version"), versionString),
                        detail: L("support.identity.detail"),
                        status: L("support.identity.update_status"),
                        statusIcon: "hand.tap",
                        accessibilityIdentifier: "support.identity.header"
                    )

                    Divider()

                    responsiveActionGroup {
                        Button {
                            TelemetryService.shared.increment("check_updates_opened")
                            open(
                                url: releasesPageURL,
                                target: .identity,
                                successKey: "support.status.opened_releases",
                                failureKey: "support.status.open_failed_url"
                            )
                        } label: {
                            supportActionLabel(L("support.actions.check_updates"), systemImage: "arrow.down.circle")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(DesignSystem.Colors.accentSkyBlue)
                        .accessibilityIdentifier("support.identity.checkUpdates")

                        Button {
                            open(
                                url: migrationGuideURL,
                                target: .identity,
                                successKey: "support.status.opened_migration_guide",
                                failureKey: "support.status.open_failed_url"
                            )
                        } label: {
                            supportActionLabel(L("support.identity.open_upgrade_guide"), systemImage: "arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("support.identity.openUpgradeGuide")

                        Button {
                            copyIdentitySummary()
                        } label: {
                            supportActionLabel(L("support.identity.copy_summary"), systemImage: "doc.on.doc")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("support.identity.copySummary")

                        Button {
                            openAppSupportFolder(target: .identity)
                        } label: {
                            supportActionLabel(L("support.actions.open_app_support"), systemImage: "folder")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("support.identity.openDataFolder")
                    }
                    .accessibilityIdentifier("support.identity.actions")

                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 8) {
                            supportInfoRow(systemImage: "number", text: String(format: L("support.about.bundle_id"), Bundle.main.bundleIdentifier ?? "unknown"))
                            supportInfoRow(systemImage: "externaldrive", text: String(format: L("support.about.database_path"), DatabaseService.shared.databasePath))
                        }
                        .padding(.top, 4)
                    } label: {
                        Label(L("support.identity.technical_details"), systemImage: "wrench.and.screwdriver")
                            .font(.caption.weight(.medium))
                    }

                    StatusBannerView(status: identityStatus, accessibilityIdentifier: "support.identityStatus")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            SectionCard(title: "support.docs.title") {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                    supportStatusHeader(
                        systemImage: "book.closed",
                        tone: .info,
                        title: L("support.docs.heading"),
                        detail: L("support.docs.detail"),
                        status: L("support.docs.status"),
                        statusIcon: "doc.text.magnifyingglass",
                        accessibilityIdentifier: "support.docs.header"
                    )

                    Divider()

                    responsiveActionGroup {
                        Button {
                            open(
                                url: dataSafetyGuideURL,
                                target: .docs,
                                successKey: "support.status.opened_data_safety_guide",
                                failureKey: "support.status.open_failed_url"
                            )
                        } label: {
                            supportActionLabel(L("privacy.open_data_safety_guide"), systemImage: "lock.shield")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            open(
                                url: migrationGuideURL,
                                target: .docs,
                                successKey: "support.status.opened_migration_guide",
                                failureKey: "support.status.open_failed_url"
                            )
                        } label: {
                            supportActionLabel(L("support.identity.open_upgrade_guide"), systemImage: "arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            open(
                                url: privacyPermissionsGuideURL,
                                target: .docs,
                                successKey: "support.status.opened_privacy_guide",
                                failureKey: "support.status.open_failed_url"
                            )
                        } label: {
                            supportActionLabel(L("privacy.open_privacy_permissions_guide"), systemImage: "hand.raised")
                        }
                        .buttonStyle(.bordered)
                    }
                    .accessibilityIdentifier("support.docs.group")

                    StatusBannerView(status: docsStatus, accessibilityIdentifier: "support.docsStatus")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            SectionCard(title: "support.feedback.title") {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                    supportStatusHeader(
                        systemImage: "shippingbox",
                        tone: .info,
                        title: L("support.feedback.heading"),
                        detail: L("support.feedback.note"),
                        status: L("support.feedback.status"),
                        statusIcon: "lock.doc",
                        accessibilityIdentifier: "support.feedback.header"
                    )

                    supportPackageTrustRow

                    responsiveActionGroup {
                        Button {
                            createFeedbackBundle(target: .feedback)
                        } label: {
                            feedbackBundleActionLabel
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(DesignSystem.Colors.accentSkyBlue)
                        .disabled(isCreatingFeedbackBundle)
                        .accessibilityIdentifier("support.feedback.createBundle")
                    }

                    StatusBannerView(status: feedbackStatus, accessibilityIdentifier: "support.feedbackStatus")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear {
            if !hasTrackedOpen {
                hasTrackedOpen = true
                TelemetryService.shared.increment("support_opened")
            }
            openPendingHealthReportIfNeeded()
        }
        .onChange(of: shouldOpenHealthReport) { _, _ in
            openPendingHealthReportIfNeeded()
        }
        .sheet(isPresented: $showHealthReport) {
            HealthCheckDetailsView {
                showHealthReport = false
            }
            .environmentObject(appState)
            .environmentObject(languageManager)
            .environment(\.locale, languageManager.currentLocale)
        }
    }

    private func openPendingHealthReportIfNeeded() {
        guard shouldOpenHealthReport else { return }
        shouldOpenHealthReport = false
        showHealthReport = true
    }

    private var supportReadinessFacts: some View {
        LazyVGrid(
            columns: adaptiveColumns(minimum: 160, spacing: DesignSystem.Spacing.sm),
            alignment: .leading,
            spacing: DesignSystem.Spacing.sm
        ) {
            supportFact(
                titleKey: "support.readiness.facts.checked_title",
                value: supportReadinessCheckedText,
                systemImage: "clock",
                tone: supportReadinessCheckedTone,
                accessibilityIdentifier: "support.readiness.facts.checked"
            )

            supportFact(
                titleKey: "support.readiness.facts.issues_title",
                value: supportReadinessIssueText,
                systemImage: readinessIssueFactIconName,
                tone: supportReadinessIssueTone,
                accessibilityIdentifier: "support.readiness.facts.issues"
            )

            supportFact(
                titleKey: "support.readiness.facts.package_title",
                value: supportReadinessPackageText,
                systemImage: "shippingbox",
                tone: supportReadinessPackageTone,
                accessibilityIdentifier: "support.readiness.facts.package"
            )
        }
        .accessibilityIdentifier("support.readiness.facts")
    }

    private func supportFact(
        titleKey: LocalizedStringKey,
        value: String,
        systemImage: String,
        tone: DesignSystem.StatusTone,
        accessibilityIdentifier: String
    ) -> some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundColor(tone.color)
                .frame(width: 16, height: 18)

            VStack(alignment: .leading, spacing: 2) {
                Text(titleKey)
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(value)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(value)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, DesignSystem.Spacing.sm)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.sm)
                .fill(tone.color.opacity(0.065))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.sm)
                .stroke(tone.color.opacity(0.16), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private var supportPackageTrustRow: some View {
        RowSurface(tone: .success) {
            supportStatusHeader(
                systemImage: "lock.doc",
                tone: .success,
                title: L("support.feedback.local_title"),
                detail: L("support.feedback.local_detail"),
                status: L("support.feedback.local_status"),
                statusIcon: "checkmark.shield",
                accessibilityIdentifier: "support.feedback.localPromise"
            )
        }
    }

    private func supportStatusHeader(
        systemImage: String,
        tone: DesignSystem.StatusTone,
        title: String,
        detail: String,
        status: String? = nil,
        statusIcon: String? = nil,
        accessibilityIdentifier: String
    ) -> some View {
        supportStatusHeader(
            systemImage: systemImage,
            tone: tone,
            title: title,
            detail: detail,
            status: status,
            statusIcon: statusIcon,
            accessibilityIdentifier: accessibilityIdentifier
        ) {
            EmptyView()
        }
    }

    private func supportStatusHeader<Trailing: View>(
        systemImage: String,
        tone: DesignSystem.StatusTone,
        title: String,
        detail: String,
        status: String? = nil,
        statusIcon: String? = nil,
        accessibilityIdentifier: String,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                supportStatusLead(systemImage: systemImage, tone: tone, title: title, detail: detail)
                    .frame(maxWidth: .infinity, alignment: .leading)

                supportStatusTrailing(status: status, statusIcon: statusIcon, tone: tone, trailing: trailing)
                    .fixedSize(horizontal: true, vertical: false)
            }

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                supportStatusLead(systemImage: systemImage, tone: tone, title: title, detail: detail)

                supportStatusTrailing(status: status, statusIcon: statusIcon, tone: tone, trailing: trailing)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private func supportStatusLead(
        systemImage: String,
        tone: DesignSystem.StatusTone,
        title: String,
        detail: String
    ) -> some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
            IconWell(systemImage: systemImage, tone: tone)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(detail)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(detail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func supportStatusTrailing<Trailing: View>(
        status: String?,
        statusIcon: String?,
        tone: DesignSystem.StatusTone,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: DesignSystem.Spacing.sm) {
                supportStatusPill(status: status, statusIcon: statusIcon, tone: tone)
                trailing()
            }

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                supportStatusPill(status: status, statusIcon: statusIcon, tone: tone)
                trailing()
            }
        }
    }

    @ViewBuilder
    private func supportStatusPill(
        status: String?,
        statusIcon: String?,
        tone: DesignSystem.StatusTone
    ) -> some View {
        if let status, let statusIcon {
            StatusPill(status, systemImage: statusIcon, tone: tone)
        }
    }

    @ViewBuilder
    private var primaryReadinessAction: some View {
        switch readinessState {
        case .notRun, .failed:
            Button {
                healthCheck.runQuickChecks()
            } label: {
                supportActionLabel(L("popover.self_check.run"), systemImage: "stethoscope")
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.Colors.accentSkyBlue)
            .disabled(healthCheck.isRunning)
            .accessibilityIdentifier("support.runSelfCheck")
        case .running:
            Button {} label: {
                supportProgressActionLabel(L("popover.self_check.running"))
            }
            .buttonStyle(.borderedProminent)
            .disabled(true)
            .accessibilityIdentifier("support.running")
        case .blocked, .attention:
            Button {
                showHealthReport = true
            } label: {
                supportActionLabel(L("support.readiness.review_fixes"), systemImage: "wrench.and.screwdriver")
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.Colors.accentSkyBlue)
            .accessibilityIdentifier("support.reviewFixes")
        case .ready:
            Button {
                showHealthReport = true
            } label: {
                supportActionLabel(L("support.readiness.open_report"), systemImage: "doc.text.magnifyingglass")
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.Colors.accentSkyBlue)
            .accessibilityIdentifier("support.openHealthReport")
        }
    }

    private var readinessActionGroup: some View {
        responsiveActionGroup {
            primaryReadinessAction

            if readinessState != .ready {
                Button {
                    showHealthReport = true
                } label: {
                    supportActionLabel(L("support.readiness.open_report"), systemImage: "doc.text.magnifyingglass")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("support.openHealthReport")
            }

            Button {
                openAppSupportFolder(target: .readiness)
            } label: {
                supportActionLabel(L("support.actions.open_app_support"), systemImage: "folder")
            }
            .buttonStyle(.bordered)

            feedbackBundleButton(target: .readiness)
        }
    }

    private func feedbackBundleButton(target: SupportStatusTarget) -> some View {
        Button {
            createFeedbackBundle(target: target)
        } label: {
            feedbackBundleActionLabel
        }
        .buttonStyle(.bordered)
        .disabled(isCreatingFeedbackBundle)
    }

    @ViewBuilder
    private var feedbackBundleActionLabel: some View {
        if isCreatingFeedbackBundle {
            supportProgressActionLabel(L("support.feedback.creating"))
        } else {
            supportActionLabel(L("support.feedback.create_bundle"), systemImage: "shippingbox")
        }
    }

    private func supportActionLabel(_ title: String, systemImage: String) -> some View {
        ActionButtonLabel(title, systemImage: systemImage, fillsWidth: false)
    }

    private func supportProgressActionLabel(_ title: String) -> some View {
        ProgressActionButtonLabel(title, fillsWidth: false)
    }

    private func responsiveActionGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ActionButtonGrid(minimumItemWidth: 180) {
            content()
        }
    }

    private func adaptiveColumns(minimum: CGFloat, spacing: CGFloat) -> [GridItem] {
        [GridItem(.adaptive(minimum: minimum), spacing: spacing, alignment: .leading)]
    }

    private var versionString: String {
        let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let buildVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(shortVersion) (\(buildVersion))"
    }

    private enum ReadinessState: Equatable {
        case notRun
        case running
        case failed
        case blocked
        case attention
        case ready
    }

    private enum SupportStatusTarget {
        case readiness
        case identity
        case docs
        case feedback
    }

    private var readinessState: ReadinessState {
        if healthCheck.isRunning {
            return .running
        }
        if let error = healthCheck.lastError, !error.isEmpty {
            return .failed
        }
        guard let report = healthCheck.lastReport else {
            return .notRun
        }
        let counts = issueCounts(for: report)
        if counts.errors > 0 {
            return .blocked
        }
        if counts.warnings > 0 {
            return .attention
        }
        return .ready
    }

    private var readinessHeadline: String {
        switch readinessState {
        case .notRun:
            return L("support.readiness.headline.not_run")
        case .running:
            return L("support.readiness.headline.running")
        case .failed:
            return L("support.readiness.headline.failed")
        case .blocked:
            return L("support.readiness.headline.blocked")
        case .attention:
            return L("support.readiness.headline.attention")
        case .ready:
            return L("support.readiness.headline.ready")
        }
    }

    private var readinessText: String {
        switch readinessState {
        case .running:
            return L("popover.self_check.running")
        case .failed:
            return L("self_check.details.status.failed")
        case .notRun:
            return L("popover.self_check.not_run")
        case .blocked:
            if let report = healthCheck.lastReport {
                return String(format: L("popover.self_check.error_count"), issueCounts(for: report).errors)
            }
            return L("self_check.details.status.blocked")
        case .attention:
            if let report = healthCheck.lastReport {
                return String(format: L("popover.self_check.warning_count"), issueCounts(for: report).warnings)
            }
            return L("self_check.details.status.attention")
        case .ready:
            return L("popover.self_check.ok")
        }
    }

    private var readinessDetail: String {
        switch readinessState {
        case .notRun:
            return L("support.readiness.not_run_detail")
        case .running:
            return L("support.readiness.running_detail")
        case .failed:
            return L("support.readiness.failed_detail")
        case .blocked:
            return checkedReadinessDetail(fallback: "support.readiness.blocked_detail")
        case .attention:
            return checkedReadinessDetail(fallback: "support.readiness.attention_detail")
        case .ready:
            return checkedReadinessDetail(fallback: "support.readiness.ready_detail")
        }
    }

    private var readinessTone: DesignSystem.StatusTone {
        switch readinessState {
        case .running:
            return .info
        case .notRun:
            return .neutral
        case .failed, .blocked:
            return .critical
        case .attention:
            return .warning
        case .ready:
            return .success
        }
    }

    private var readinessIconName: String {
        switch readinessState {
        case .running:
            return "waveform.path.ecg"
        case .notRun:
            return "stethoscope"
        case .failed, .blocked:
            return "xmark.octagon.fill"
        case .attention:
            return "exclamationmark.triangle.fill"
        case .ready:
            return "checkmark.seal.fill"
        }
    }

    private var readinessStatusIconName: String {
        switch readinessState {
        case .notRun:
            return "circle"
        case .running:
            return "waveform.path.ecg"
        case .failed, .blocked:
            return "xmark"
        case .attention:
            return "exclamationmark"
        case .ready:
            return "checkmark"
        }
    }

    private func checkedReadinessDetail(fallback key: String) -> String {
        guard let report = healthCheck.lastReport else {
            return L(key)
        }
        let checkedAt = String(format: L("popover.self_check.checked_at"), Self.timeFormatter.string(from: report.checkedAt))
        return "\(L(key)) \(checkedAt)"
    }

    private func issueCounts(for report: HealthCheckReport) -> (errors: Int, warnings: Int) {
        report.issues.reduce(into: (errors: 0, warnings: 0)) { result, issue in
            switch issue.severity {
            case .error:
                result.errors += 1
            case .warning:
                result.warnings += 1
            }
        }
    }

    private var supportReadinessCheckedText: String {
        switch readinessState {
        case .running:
            return L("support.readiness.facts.checked.running")
        case .failed:
            return L("support.readiness.facts.checked.failed")
        case .notRun:
            return L("support.readiness.facts.checked.not_run")
        case .blocked, .attention, .ready:
            guard let report = healthCheck.lastReport else {
                return L("support.readiness.facts.checked.not_run")
            }
            return Self.timeFormatter.string(from: report.checkedAt)
        }
    }

    private var supportReadinessCheckedTone: DesignSystem.StatusTone {
        switch readinessState {
        case .running:
            return .info
        case .failed:
            return .critical
        case .notRun:
            return .neutral
        case .blocked, .attention, .ready:
            return readinessTone
        }
    }

    private var supportReadinessIssueText: String {
        switch readinessState {
        case .running:
            return L("support.readiness.facts.issues.running")
        case .failed:
            return L("support.readiness.facts.issues.failed")
        case .notRun:
            return L("support.readiness.facts.issues.not_run")
        case .blocked, .attention, .ready:
            guard let report = healthCheck.lastReport else {
                return L("support.readiness.facts.issues.not_run")
            }
            let counts = issueCounts(for: report)
            if counts.errors == 0 && counts.warnings == 0 {
                return L("support.readiness.facts.issues.none")
            }
            if counts.errors > 0 && counts.warnings > 0 {
                return String(format: L("support.readiness.facts.issues.errors_warnings"), counts.errors, counts.warnings)
            }
            if counts.errors > 0 {
                return String(format: L("support.readiness.facts.issues.errors"), counts.errors)
            }
            return String(format: L("support.readiness.facts.issues.warnings"), counts.warnings)
        }
    }

    private var supportReadinessIssueTone: DesignSystem.StatusTone {
        switch readinessState {
        case .blocked, .failed:
            return .critical
        case .attention:
            return .warning
        case .running:
            return .info
        case .ready:
            return .success
        case .notRun:
            return .neutral
        }
    }

    private var readinessIssueFactIconName: String {
        switch readinessState {
        case .blocked, .failed:
            return "xmark.octagon.fill"
        case .attention:
            return "exclamationmark.triangle.fill"
        case .running:
            return "waveform.path.ecg"
        case .ready:
            return "checkmark.seal.fill"
        case .notRun:
            return "list.bullet.clipboard"
        }
    }

    private var supportReadinessPackageText: String {
        switch readinessState {
        case .running:
            return L("support.readiness.facts.package.wait")
        case .failed, .blocked, .attention:
            return L("support.readiness.facts.package.useful")
        case .ready:
            return L("support.readiness.facts.package.optional")
        case .notRun:
            return L("support.readiness.facts.package.run_first")
        }
    }

    private var supportReadinessPackageTone: DesignSystem.StatusTone {
        switch readinessState {
        case .failed, .blocked, .attention:
            return .info
        case .running:
            return .neutral
        case .ready:
            return .success
        case .notRun:
            return .neutral
        }
    }

    private func supportInfoRow(systemImage: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: systemImage)
                .foregroundColor(DesignSystem.Colors.secondaryText)
                .frame(width: 16, height: 18)

            Text(text)
                .font(.caption.monospaced())
                .foregroundColor(DesignSystem.Colors.primaryText)
                .lineLimit(3)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .help(text)
        }
        .padding(DesignSystem.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.sm)
                .fill(DesignSystem.Colors.separator.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.sm)
                .stroke(DesignSystem.Colors.separator.opacity(0.18), lineWidth: 1)
        )
    }

    private func open(
        url: URL,
        target: SupportStatusTarget,
        successKey: String,
        failureKey: String
    ) {
        let opened = NSWorkspace.shared.open(url)
        setStatus(
            StatusMessage(
                text: opened
                    ? L(successKey)
                    : String(format: L(failureKey), url.absoluteString),
                isError: !opened
            ),
            target: target
        )
    }

    private func openAppSupportFolder(target: SupportStatusTarget) {
        let dbURL = URL(fileURLWithPath: DatabaseService.shared.databasePath)
        let folderURL = dbURL.deletingLastPathComponent()
        let opened = NSWorkspace.shared.open(folderURL)
        setStatus(
            StatusMessage(
                text: opened
                    ? L("support.status.opened_data_folder")
                    : String(format: L("support.status.open_failed_path"), folderURL.path),
                isError: !opened
            ),
            target: target
        )
    }

    private func copyIdentitySummary() {
        let lines = [
            String(format: L("support.identity.version"), versionString),
            String(format: L("support.about.bundle_id"), Bundle.main.bundleIdentifier ?? "unknown"),
            String(format: L("support.about.database_path"), DatabaseService.shared.databasePath)
        ]

        let copied = ClipboardService.copy(lines.joined(separator: "\n"))
        setStatus(
            StatusMessage(
                text: L(copied ? "support.status.copied_identity" : "status.clipboard_copy_failed"),
                isError: !copied
            ),
            target: .identity
        )
        if copied {
            TelemetryService.shared.increment("support_identity_copied")
        }
    }

    private func createFeedbackBundle(target: SupportStatusTarget) {
        guard !feedbackBundleService.isCreating else { return }
        let started = feedbackBundleService.createBundle { result in
            switch result {
            case .success(let bundle):
                let opened = NSWorkspace.shared.open(bundle.folderURL)
                self.setStatus(
                    StatusMessage(
                        text: opened
                            ? String(format: L("support.feedback.saved"), bundle.folderURL.path)
                            : String(format: L("support.status.saved_but_open_failed"), bundle.folderURL.path),
                        isError: !opened
                    ),
                    target: target
                )
                TelemetryService.shared.increment("feedback_bundle_success")
            case .failure(let error):
                self.setStatus(
                    StatusMessage(
                        text: UserFacingErrorMessage.loggedFormattedMessage(
                            for: error,
                            formatKey: "support.feedback.failed",
                            context: "Create support feedback bundle failed",
                            category: "support"
                        ),
                        isError: true
                    ),
                    target: target
                )
                TelemetryService.shared.increment("feedback_bundle_failure")
            }
        }
        guard started else { return }
        setStatus(StatusMessage(text: L("support.feedback.creating"), isError: false), target: target)
    }

    private func setStatus(_ status: StatusMessage, target: SupportStatusTarget) {
        switch target {
        case .readiness:
            readinessStatus = status
        case .identity:
            identityStatus = status
        case .docs:
            docsStatus = status
        case .feedback:
            feedbackStatus = status
        }
    }

    private static var timeFormatter: DateFormatter {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        formatter.timeZone = .current
        return formatter
    }
}
