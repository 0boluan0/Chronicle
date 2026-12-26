import SwiftUI

struct WelcomeHeading: View {
    let title: String
    let summary: String
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            Text(LocalizedStringKey(title))
                .font(.system(size: compact ? 24 : 31, weight: .semibold, design: .serif))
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
        .accessibilityLabel("\(L(title))\n\(L(summary))")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("onboarding.header")
    }
}

struct WelcomeGuide: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) {
                    sampleTotal.fixedSize(horizontal: true, vertical: false)
                    Rectangle().fill(DesignSystem.Colors.separator).frame(width: 1, height: 82)
                    sampleSubjects.frame(minWidth: 162)
                }
                VStack(alignment: .leading, spacing: 18) {
                    sampleTotal
                    sampleSubjects
                }
            }
            .padding(.vertical, 20)
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DesignSystem.Colors.inset, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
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

    // No activity is fetched while setting up a Mac. The example uses
    // the same duration labels and proportions as the real Overview.
    static let sample = [
        SubjectTotal(subject: .named("ST447"), byKind: [.study: 5_400]),
        SubjectTotal(subject: .topic(.machineLearning), byKind: [.study: 3_600]),
        SubjectTotal(subject: .topic(.quantum), byKind: [.study: 2_400]),
        SubjectTotal(subject: .named("Anki"), byKind: [.practice: 1_800])
    ]
    private static let total = sample.reduce(0) { $0 + $1.seconds }

    private var sampleTotal: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("onboarding.v2.value.truth.title")
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
            Text("time.learning").font(DesignSystem.Typography.sectionHeader)
            DurationLabel(seconds: Self.total, size: 46)
                .accessibilityLabel(TimeText.duration(Self.total))
        }
        .accessibilityElement(children: .combine)
    }

    private var sampleSubjects: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Self.sample) { item in
                SubjectMeasure(item: item, total: Self.total)
                    .accessibilityElement(children: .combine)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.value.flow")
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
        .accessibilityLabel("\(title)\n\(detail)")
        .accessibilityIdentifier("onboarding.value.\(key)")
    }
}
