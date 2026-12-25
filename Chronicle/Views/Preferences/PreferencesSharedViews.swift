//
//  PreferencesSharedViews.swift
//  Chronicle
//
//  Created by Codex on 2026/4/17.
//

import SwiftUI

struct PreferencesPageLayout<Content: View>: View {
    let titleKey: LocalizedStringKey
    let descriptionKey: LocalizedStringKey?
    let systemImage: String
    let statusText: String?
    let statusSystemImage: String?
    let tone: DesignSystem.StatusTone
    let content: Content

    init(
        titleKey: LocalizedStringKey,
        descriptionKey: LocalizedStringKey? = nil,
        systemImage: String = "slider.horizontal.3",
        statusText: String? = nil,
        statusSystemImage: String? = nil,
        tone: DesignSystem.StatusTone = .info,
        @ViewBuilder content: () -> Content
    ) {
        self.titleKey = titleKey
        self.descriptionKey = descriptionKey
        self.systemImage = systemImage
        self.statusText = statusText
        self.statusSystemImage = statusSystemImage
        self.tone = tone
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
            pageHeader

            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                    pageHeaderLead
                        .frame(maxWidth: .infinity, alignment: .leading)

                    pageHeaderStatus
                        .fixedSize(horizontal: true, vertical: false)
                }

                VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                    pageHeaderLead
                    pageHeaderStatus
                }
            }

            Rectangle()
                .fill(tone.color.opacity(0.18))
                .frame(height: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("preferences.pageHeader")
    }

    private var pageHeaderLead: some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
            IconWell(
                systemImage: systemImage,
                tone: tone,
                accessibilityLabel: L("preferences.page.header")
            )

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                Text(titleKey)
                    .font(DesignSystem.Typography.title)
                    .foregroundColor(DesignSystem.Colors.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if let descriptionKey {
                    Text(descriptionKey)
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var pageHeaderStatus: some View {
        if let statusText {
            StatusPill(statusText, systemImage: statusSystemImage, tone: tone)
        }
    }
}

struct PreferencesSectionScrollView<Content: View>: View {
    let content: Content
    let acceptedScrollTargets: Set<String>
    private let readableContentWidth: CGFloat = 920
    @AppStorage(PreferencesScrollTarget.defaultsKey) private var requestedScrollTarget = ""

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
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .accessibilityIdentifier("preferences.page.scroll")
            .onAppear {
                fulfillScrollRequest(using: proxy, animated: false)
            }
            .onChange(of: requestedScrollTarget) { _, _ in
                fulfillScrollRequest(using: proxy, animated: true)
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
