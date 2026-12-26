import SwiftUI

struct WelcomeHeading: View {
    let title: String
    let summary: String
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            Text(LocalizedStringKey(title))
                .font(.system(size: compact ? 23 : 30, weight: .semibold))
                .foregroundStyle(DesignSystem.Colors.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Text(LocalizedStringKey(summary))
                .font(.system(size: compact ? 13 : 14))
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(L(title)). \(L(summary))")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("onboarding.header")
    }
}

struct WelcomeGuide: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 9) {
                Text("onboarding.v2.value.truth.title")
                    .font(DesignSystem.Typography.panelTitle)
                Text("onboarding.v2.value.truth.detail")
                    .lineSpacing(3)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        stage("onboarding.v2.flow.capture", icon: "macwindow")
                        arrow
                        stage("onboarding.v2.flow.blocks", icon: "square.stack")
                        arrow
                        stage("onboarding.v2.flow.review", icon: "chart.bar")
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        stage("onboarding.v2.flow.capture", icon: "macwindow")
                        stage("onboarding.v2.flow.blocks", icon: "square.stack")
                        stage("onboarding.v2.flow.review", icon: "chart.bar")
                    }
                }
                .padding(.top, 6)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("onboarding.value.flow")
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DesignSystem.Colors.inset, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("onboarding.value.truth")

            VStack(alignment: .leading, spacing: 22) {
                note("local", icon: "lock")
                note("blocks", icon: "books.vertical")
                note("review", icon: "square.and.pencil")
            }
            .padding(.horizontal, 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("onboarding.value.cards")
        }
        .foregroundStyle(DesignSystem.Colors.primaryText)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.page.value")
    }

    private var arrow: some View {
        Image(systemName: "arrow.right")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(DesignSystem.Colors.mutedText)
            .accessibilityHidden(true)
    }

    private func stage(_ title: LocalizedStringKey, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.body.weight(.medium))
            .foregroundStyle(DesignSystem.Colors.accentSkyBlue)
    }

    private func note(_ key: String, icon: String) -> some View {
        let prefix = "onboarding.v2.value.\(key)"
        let title = L("\(prefix).title")
        let detail = L("\(prefix).detail")
        return HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(DesignSystem.Colors.accentSkyBlue)
                .frame(width: 28, height: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title)
                    .font(DesignSystem.Typography.sectionHeader)
                Text(verbatim: detail)
                    .font(.body)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(detail)")
        .accessibilityIdentifier("onboarding.value.\(key)")
    }
}
