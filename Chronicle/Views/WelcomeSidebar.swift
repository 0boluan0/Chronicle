import SwiftUI

/// Looking at a setup page does not mean that its checks have passed.
struct WelcomeSidebar: View {
    typealias Step = OnboardingView.Step
    @Binding var selected: Step
    let visited: Set<Step>
    let focusTitle: String
    let focusDetail: String
    @State private var hovered: Step?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { space in
            let compact = space.size.height < 550 || space.size.width < 208
            let landscape: CGFloat = compact ? 0 : min(170, space.size.height * 0.24, space.size.width * 0.60)
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 14 : 22) {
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
                            .foregroundStyle(DesignSystem.Colors.secondaryText)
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
                .padding(.bottom, landscape + (compact ? 18 : 3))
                .frame(maxWidth: .infinity, minHeight: space.size.height, alignment: .topLeading)
                .background(alignment: .bottom) {
                    if !compact {
                        Image("Lake")
                            .resizable()
                            .interpolation(.high)
                            .frame(width: landscape * LakeScene.aspect, height: landscape)
                            .frame(width: space.size.width, alignment: .trailing)
                            .clipped()
                            .mask {
                                LinearGradient(stops: [
                                    .init(color: .clear, location: 0),
                                    .init(color: .white, location: 0.32)
                                ], startPoint: .top, endPoint: .bottom)
                            }
                            .accessibilityHidden(true)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .foregroundStyle(DesignSystem.Colors.primaryText)
        .background(LakeScene.sky)
    }

    private var identity: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().scaledToFit().frame(width: 37, height: 37)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("app.name")
                    .font(DesignSystem.Typography.wordmark)
                Text("onboarding.v2.rail.subtitle")
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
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
                        Circle().fill(DesignSystem.Colors.accentSkyBlue)
                    } else {
                        Circle().strokeBorder(DesignSystem.Colors.secondaryText.opacity(0.55))
                    }
                    Text(verbatim: "\(number)")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(active ? DesignSystem.Colors.paper : DesignSystem.Colors.secondaryText)
                }
                .frame(width: 24, height: 24)
                Text(verbatim: title)
                    .font(.system(size: 14, weight: active ? .semibold : .regular))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(active ? DesignSystem.Colors.accentSkyBlue : DesignSystem.Colors.primaryText)
                Spacer(minLength: 0)
                if state == .viewed {
                    Image(systemName: "eye").font(.caption).foregroundStyle(DesignSystem.Colors.mutedText)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(active ? DesignSystem.Colors.accentWash : DesignSystem.Colors.secondaryText.opacity(hovered == step ? 0.09 : 0),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                if active && contrast == .increased {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(DesignSystem.Colors.accentSkyBlue, lineWidth: 1.5)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered == step)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over in
            if over { hovered = step }
            else if hovered == step { hovered = nil }
        }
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
        .foregroundStyle(DesignSystem.Colors.secondaryText)
    }
}
