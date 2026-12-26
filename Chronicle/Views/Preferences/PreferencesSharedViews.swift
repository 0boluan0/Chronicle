//
//  PreferencesSharedViews.swift
//  Chronicle
//
//  Created by Codex on 2026/4/17.
//

import SwiftUI

struct PreferencesPageLayout<Content: View>: View {
    let titleKey: LocalizedStringKey
    let descriptionKey: LocalizedStringKey
    let illustration: JournalVignette?
    let statusText: String?
    let statusSystemImage: String?
    let tone: DesignSystem.StatusTone
    let content: Content

    init(
        titleKey: LocalizedStringKey,
        descriptionKey: LocalizedStringKey,
        illustration: JournalVignette? = nil,
        statusText: String? = nil,
        statusSystemImage: String? = nil,
        tone: DesignSystem.StatusTone = .info,
        @ViewBuilder content: () -> Content
    ) {
        self.titleKey = titleKey
        self.descriptionKey = descriptionKey
        self.illustration = illustration
        self.statusText = statusText
        self.statusSystemImage = statusSystemImage
        self.tone = tone
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 21) {
            HStack(spacing: 14) {
                AdaptiveRow(leadingWidth: 242, alignTop: true) {
                    PageHeading(title: titleKey, detail: descriptionKey)
                    if let statusText {
                        StatusPill(statusText, systemImage: statusSystemImage, tone: tone)
                    }
                }
                illustration?.image(side: 64)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("preferences.pageHeader")

            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PreferenceLabel: View {
    let icon: String
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?
    var tone: DesignSystem.StatusTone = .info

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(tone.color)
                .frame(width: 19)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(DesignSystem.Colors.primaryText)
                if let detail {
                    Text(detail)
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                        .lineSpacing(2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct PreferencesSectionScrollView<Content: View>: View {
    let content: Content
    let acceptedScrollTargets: Set<String>
    private let readableContentWidth: CGFloat = 920
    @AppStorage(PreferencesScrollTarget.defaultsKey) private var requestedScrollTarget = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        acceptedScrollTargets: [String] = [],
        @ViewBuilder content: () -> Content
    ) {
        self.acceptedScrollTargets = Set(acceptedScrollTargets)
        self.content = content()
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                content
                    .frame(maxWidth: readableContentWidth, alignment: .leading)
                    .padding(21)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(DesignSystem.Colors.paper)
            .accessibilityIdentifier("preferences.page.scroll")
            .onAppear {
                fulfillScrollRequest(using: proxy, animated: false)
            }
            .onChange(of: requestedScrollTarget) { _, _ in
                fulfillScrollRequest(using: proxy, animated: !reduceMotion)
            }
        }
    }

    private func fulfillScrollRequest(using proxy: ScrollViewProxy, animated: Bool) {
        let target = requestedScrollTarget
        guard acceptedScrollTargets.contains(target) else { return }

        DispatchQueue.main.async {
            if animated {
                withAnimation { proxy.scrollTo(target, anchor: .top) }
            } else {
                proxy.scrollTo(target, anchor: .top)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                guard requestedScrollTarget == target else { return }
                requestedScrollTarget = ""
            }
        }
    }
}
