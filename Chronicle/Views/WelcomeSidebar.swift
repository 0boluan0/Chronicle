import SwiftUI

/// Looking at a setup page does not mean that its checks have passed.
struct WelcomeSidebar: View {
    typealias Step = OnboardingView.Step
    @Binding var selected: Step
    let visited: Set<Step>
    let focusTitle: String
    let focusDetail: String
    @State private var hovered: Step?

    var body: some View {
        GeometryReader { space in
            let compact = space.size.height < 550 || space.size.width < 208
            let landscape: CGFloat = compact ? 0 : min(120, space.size.height * 0.18)
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 14 : 24) {
                    identity
                    VStack(alignment: .leading, spacing: compact ? 2 : 6) {
                        ForEach(Step.allCases) { step in
                            stepButton(step)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("onboarding.rail.steps")
                    VStack(alignment: .leading, spacing: 7) {
                        Text(LocalizedStringKey(focusTitle))
                            .font(.body.weight(.semibold))
                        Text(LocalizedStringKey(focusDetail))
                            .font(DesignSystem.Typography.caption)
                            .foregroundStyle(.white.opacity(0.81))
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 10)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("onboarding.rail.focus")
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: 9) {
                        trustRow("onboarding.v2.trust.local", systemImage: "internaldrive")
                        trustRow("onboarding.v2.trust.no_account", systemImage: "person")
                        trustRow("onboarding.v2.trust.no_network", systemImage: "network.slash")
                    }
                    .padding(.horizontal, 10)
                    .accessibilityIdentifier("onboarding.rail.trust")
                }
                .padding(.horizontal, compact ? 10 : 16)
                .padding(.top, compact ? 18 : 32)
                .padding(.bottom, landscape + (compact ? 18 : 8))
                .frame(maxWidth: .infinity, minHeight: space.size.height, alignment: .topLeading)
                .background(alignment: .bottom) {
                    if !compact {
                        DawnIllustration(bleedsToEdge: true)
                            .frame(height: landscape)
                            .offset(x: -4, y: 5)
                    }
                }
            }
            .foregroundStyle(.white)
        }
        .background(
            LinearGradient(
                colors: [Color(red: 0.061, green: 0.106, blue: 0.209),
                         Color(red: 0.135, green: 0.23, blue: 0.411),
                         Color(red: 0.211, green: 0.359, blue: 0.603)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        )
    }

    private var identity: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().scaledToFit().frame(width: 37, height: 37)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("app.name")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                Text("onboarding.v2.rail.subtitle")
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(.white.opacity(0.77))
            }
        }
        .padding(.leading, 5)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(L("app.name")). \(L("onboarding.v2.rail.subtitle"))")
        .accessibilityIdentifier("onboarding.rail.header")
    }

    private func stepButton(_ step: Step) -> some View {
        let state = OnboardingStepProgressState.resolve(isCurrent: step == selected, hasBeenVisited: visited.contains(step))
        let active = state == .current
        let title = L("onboarding.v2.rail.\(step.rawValue)")
        let number = (Step.allCases.firstIndex(of: step) ?? 0) + 1
        let position = String(format: L("onboarding.v2.rail.step"), number, Step.allCases.count)
        return Button { selected = step } label: {
            HStack(spacing: 10) {
                ZStack {
                    if active {
                        Circle().fill(.white)
                    } else {
                        Circle().strokeBorder(.white.opacity(0.5))
                    }
                    Text(verbatim: "\(number)")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(active ? Color(red: 0.075, green: 0.138, blue: 0.27) : .white)
                }
                .frame(width: 22, height: 22)
                Text(verbatim: title)
                    .font(.system(size: 13, weight: active ? .semibold : .regular))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.white.opacity(active ? 1 : 0.86))
                Spacer(minLength: 0)
                if state == .viewed {
                    Image(systemName: "eye").font(.caption).foregroundStyle(.white.opacity(0.72))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(Color.white.opacity(active ? 0.14 : hovered == step ? 0.08 : 0),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? step : nil }
        .accessibilityLabel("\(title), \(position)")
        .accessibilityValue(L(state.accessibilityLocalizationKey))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityRemoveTraits(active ? [] : .isSelected)
        .accessibilityIdentifier("onboarding.step.\(step.rawValue)")
    }

    private func trustRow(_ key: LocalizedStringKey, systemImage: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: systemImage)
                .frame(width: 15)
                .accessibilityHidden(true)
            Text(key).fixedSize(horizontal: false, vertical: true)
        }
        .font(DesignSystem.Typography.caption)
        .foregroundStyle(.white.opacity(0.86))
    }
}
