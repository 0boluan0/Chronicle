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
        VStack(alignment: .leading, spacing: 24) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 26) {
                    sampleTotal(size: 64)
                    Rectangle().fill(DesignSystem.Colors.hairline).frame(width: 1, height: 134)
                    sampleSubjects.frame(minWidth: 270)
                }
                VStack(alignment: .leading, spacing: 12) {
                    sampleTotal(size: 44)
                    sampleSubjects
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("onboarding.value.truth")

            Rectangle().fill(DesignSystem.Colors.hairline).frame(height: 1)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 26) {
                    principles(inColumns: true)
                }
                VStack(alignment: .leading, spacing: 16) {
                    principles(inColumns: false)
                }
            }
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

    private func sampleTotal(size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("onboarding.v2.value.truth.title")
                .font(DesignSystem.Typography.smallLabel)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
            Text("time.learning").font(DesignSystem.Typography.panelTitle)
            DurationLabel(seconds: Self.total, size: size, unitColor: DesignSystem.Colors.primaryText)
                .accessibilityLabel(TimeText.duration(Self.total))
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private var sampleSubjects: some View {
        let width = SubjectMeasure.durationWidth(for: Self.sample)
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(Self.sample) { item in
                SubjectMeasure(item: item, total: Self.total, durationColumn: width)
                    .accessibilityElement(children: .combine)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.value.flow")
    }

    @ViewBuilder private func principles(inColumns: Bool) -> some View {
        note("local", icon: .notebook, inColumns: inColumns)
        note("blocks", icon: .telescope, inColumns: inColumns)
        note("review", icon: .watch, inColumns: inColumns)
    }

    private func note(_ key: String, icon: JournalVignette, inColumns: Bool) -> some View {
        let prefix = "onboarding.v2.value.\(key)"
        let title = L("\(prefix).title")
        let detail = L("\(prefix).detail")
        let layout = inColumns ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                               : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return layout {
            icon.image(side: inColumns ? 64 : 43)
            VStack(alignment: .leading, spacing: 7) {
                Text(verbatim: title)
                    .font(.system(size: inColumns ? 16 : 14, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: detail)
                    .font(.system(size: inColumns ? 14 : 13))
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(minWidth: inColumns ? 182 : 0, idealWidth: inColumns ? 182 : nil,
               maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title)\n\(detail)")
        .accessibilityIdentifier("onboarding.value.\(key)")
    }
}
