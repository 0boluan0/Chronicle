//
//  DesignSystem.swift
//  Chronicle
//
//  Created by Chronicle on 2026/02/03.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum DesignSystem {
    enum Colors {
        // Use an appearance-aware NSColor so secondary windows, popovers and
        // off-screen hosts all resolve the same sRGB values at draw time.
        static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
            Color(nsColor: NSColor(name: nil) { appearance in
                let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
                return NSColor(
                    srgbRed: CGFloat((value >> 16) & 255) / 255,
                    green: CGFloat((value >> 8) & 255) / 255,
                    blue: CGFloat(value & 255) / 255,
                    alpha: 1
                )
            })
        }

        static let background = adaptive(0xF6F5F1, 0x0F1521)
        static let paper = adaptive(0xFFFDF9, 0x101928)
        static let cardBackground = adaptive(0xFFFFFF, 0x182335)
        static let inset = adaptive(0xF4F4F2, 0x223046)
        static let separator = adaptive(0xD4D7DA, 0x445168)
        static let hairline = adaptive(0xE7E6E2, 0x2B3A50)
        static let primaryText = adaptive(0x142239, 0xF0F5FF)
        static let secondaryText = adaptive(0x535F74, 0xB8C6DC)
        static let mutedText = adaptive(0x606B7D, 0xA1B2CB)
        static let accentSkyBlue = adaptive(0x285EB4, 0x94BBFF)
        static let accentWash = adaptive(0xE9F1FF, 0x213858)
        static let positive = adaptive(0x146F54, 0x78DAB4)
        static let caution = adaptive(0x91500D, 0xFFC372)
        static let danger = adaptive(0xB22B3A, 0xFF979B)
    }

    enum Typography {
        static let pageTitle = Font.system(size: 24, weight: .semibold, design: .serif)
        static let wordmark = Font.system(size: 18, weight: .bold, design: .serif)
        static let title = Font.system(size: 21, weight: .semibold, design: .serif)
        static let sectionHeader = Font.system(size: 14, weight: .semibold)
        static let body = Font.body
        static let caption = Font.system(size: 12)
        static let smallLabel = Font.system(size: 12, weight: .medium)
        static let panelTitle = Font.system(size: 17, weight: .semibold)
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 20
    }

    enum Radius {
        static let sm: CGFloat = 6
        static let md: CGFloat = 8
        static let lg: CGFloat = 12
    }

    enum Images {
        static var genericAppIcon: NSImage {
            if let systemIcon = NSImage(systemSymbolName: "app.fill", accessibilityDescription: nil) {
                return systemIcon
            }
            return NSWorkspace.shared.icon(for: .applicationBundle)
        }
    }

    enum StatusTone: Equatable, CaseIterable {
        case neutral
        case info
        case success
        case warning
        case critical

        private enum ButtonFill {
            static let neutral = Colors.adaptive(0x566178, 0x626F88)
            static let info = Colors.adaptive(0x335CC8, 0x406AD0)
            static let success = Colors.adaptive(0x146F54, 0x16815E)
            static let warning = Colors.adaptive(0x91500D, 0xA45D12)
            static let critical = Colors.adaptive(0xB22B3A, 0xC83C4B)
        }

        /// Prominent buttons retain white labels in both appearances.
        /// Lighter accents are intended for text drawn directly on dark paper.
        var buttonFill: Color {
            switch self {
            case .neutral: return ButtonFill.neutral
            case .info: return ButtonFill.info
            case .success: return ButtonFill.success
            case .warning: return ButtonFill.warning
            case .critical: return ButtonFill.critical
            }
        }

        var color: Color {
            switch self {
            case .neutral:
                return Colors.secondaryText
            case .info:
                return Colors.accentSkyBlue
            case .success:
                return Colors.positive
            case .warning:
                return Colors.caution
            case .critical:
                return Colors.danger
            }
        }
    }
}

struct IconWell: View {
    let systemImage: String?
    let image: NSImage?
    let tone: DesignSystem.StatusTone
    let accessibilityLabel: String?

    init(systemImage: String, tone: DesignSystem.StatusTone = .neutral, accessibilityLabel: String? = nil) {
        self.systemImage = systemImage
        self.image = nil
        self.tone = tone
        self.accessibilityLabel = accessibilityLabel
    }

    init(image: NSImage, tone: DesignSystem.StatusTone = .neutral, accessibilityLabel: String? = nil) {
        self.systemImage = nil
        self.image = image
        self.tone = tone
        self.accessibilityLabel = accessibilityLabel
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 31, height: 31)
            } else if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(tone.color)
                    .frame(width: 34, height: 34)
                    .background(tone == .neutral ? DesignSystem.Colors.inset : tone.color.opacity(0.09),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .frame(width: 36, height: 36)
        .accessibilityLabel(accessibilityLabel ?? "")
        .accessibilityHidden(accessibilityLabel == nil)
    }
}

private struct InsideSectionKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var insideSection: Bool {
        get { self[InsideSectionKey.self] }
        set { self[InsideSectionKey.self] = newValue }
    }
}

struct RowSurface<Content: View>: View {
    @Environment(\.insideSection) private var insideSection
    @Environment(\.colorSchemeContrast) private var contrast
    let tone: DesignSystem.StatusTone
    let isHovering: Bool
    let isSelected: Bool
    let content: Content

    init(
        tone: DesignSystem.StatusTone = .neutral,
        isHovering: Bool = false,
        isSelected: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.tone = tone
        self.isHovering = isHovering
        self.isSelected = isSelected
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let accent = tone == .neutral ? DesignSystem.Colors.accentSkyBlue : tone.color
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(insideSection ? DesignSystem.Colors.inset : DesignSystem.Colors.cardBackground, in: shape)
            .overlay {
                shape.fill(accent.opacity(isSelected ? 0.1 : isHovering ? 0.055 : 0))
                    .allowsHitTesting(false)
                if isSelected || contrast == .increased {
                    shape.strokeBorder(isSelected ? accent : DesignSystem.Colors.mutedText, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(shape)
    }
}

struct SectionCard<Content: View>: View {
    @Environment(\.insideSection) private var insideSection
    @Environment(\.colorSchemeContrast) private var contrast
    private let title: LocalizedStringKey?
    private let content: Content

    init(title: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(title)
                    .font(DesignSystem.Typography.sectionHeader)
                    .foregroundStyle(DesignSystem.Colors.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            content
                .environment(\.insideSection, true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(insideSection ? 0 : DesignSystem.Spacing.lg)
        .background(insideSection ? Color.clear : DesignSystem.Colors.cardBackground, in: shape)
        .overlay {
            if !insideSection {
                shape.strokeBorder(contrast == .increased ? DesignSystem.Colors.mutedText : DesignSystem.Colors.hairline,
                                   lineWidth: contrast == .increased ? 1 : 0.7)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct EmptyStateView: View {
    let title: String
    let subtitle: String?
    let systemImage: String?
    let tone: DesignSystem.StatusTone

    init(
        title: String,
        subtitle: String? = nil,
        systemImage: String? = "tray",
        tone: DesignSystem.StatusTone = .neutral
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.tone = tone
    }

    var body: some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
            if let systemImage {
                IconWell(
                    systemImage: systemImage,
                    tone: tone,
                    accessibilityLabel: nil
                )
                .frame(width: 36, height: 36)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(title)

                if let subtitle {
                    Text(subtitle)
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(subtitle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct ErrorStateView: View {
    let title: String
    let message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            HStack(spacing: DesignSystem.Spacing.sm) {
                Image(systemName: "xmark.octagon.fill")
                    .foregroundStyle(DesignSystem.Colors.danger)
                    .frame(width: 18, height: 18)

                Text(title)
                    .font(DesignSystem.Typography.sectionHeader)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message {
                Text(message)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct ActionButtonLabel: View {
    private let title: Text
    private let systemImage: String
    private let maxLines: Int
    private let minimumScaleFactor: CGFloat
    private let fillsWidth: Bool

    init(
        _ title: String,
        systemImage: String,
        maxLines: Int = 2,
        minimumScaleFactor: CGFloat = 0.86,
        fillsWidth: Bool = true
    ) {
        self.title = Text(verbatim: title)
        self.systemImage = systemImage
        self.maxLines = maxLines
        self.minimumScaleFactor = minimumScaleFactor
        self.fillsWidth = fillsWidth
    }

    init(
        _ titleKey: LocalizedStringKey,
        systemImage: String,
        maxLines: Int = 2,
        minimumScaleFactor: CGFloat = 0.86,
        fillsWidth: Bool = true
    ) {
        self.title = Text(titleKey)
        self.systemImage = systemImage
        self.maxLines = maxLines
        self.minimumScaleFactor = minimumScaleFactor
        self.fillsWidth = fillsWidth
    }

    var body: some View {
        Label {
            title
                .lineLimit(maxLines)
                .minimumScaleFactor(minimumScaleFactor)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage)
        }
        .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
    }
}

struct ProgressActionButtonLabel: View {
    private let title: Text
    private let maxLines: Int
    private let minimumScaleFactor: CGFloat
    private let fillsWidth: Bool

    init(
        _ title: String,
        maxLines: Int = 2,
        minimumScaleFactor: CGFloat = 0.86,
        fillsWidth: Bool = true
    ) {
        self.title = Text(verbatim: title)
        self.maxLines = maxLines
        self.minimumScaleFactor = minimumScaleFactor
        self.fillsWidth = fillsWidth
    }

    init(
        _ titleKey: LocalizedStringKey,
        maxLines: Int = 2,
        minimumScaleFactor: CGFloat = 0.86,
        fillsWidth: Bool = true
    ) {
        self.title = Text(titleKey)
        self.maxLines = maxLines
        self.minimumScaleFactor = minimumScaleFactor
        self.fillsWidth = fillsWidth
    }

    var body: some View {
        HStack(spacing: DesignSystem.Spacing.xs) {
            ProgressView()
                .controlSize(.small)
                .accessibilityHidden(true)

            title
                .lineLimit(maxLines)
                .minimumScaleFactor(minimumScaleFactor)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
    }
}

struct ActionButtonGrid<Content: View>: View {
    private let minimumItemWidth: CGFloat
    private let spacing: CGFloat
    private let content: Content

    init(
        minimumItemWidth: CGFloat = 180,
        spacing: CGFloat = DesignSystem.Spacing.sm,
        @ViewBuilder content: () -> Content
    ) {
        self.minimumItemWidth = minimumItemWidth
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        LazyVGrid(
            columns: [
                GridItem(
                    .adaptive(minimum: minimumItemWidth),
                    spacing: spacing,
                    alignment: .leading
                )
            ],
            alignment: .leading,
            spacing: spacing
        ) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ActionButtonStack<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content

    init(
        spacing: CGFloat = DesignSystem.Spacing.sm,
        @ViewBuilder content: () -> Content
    ) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct StatusPill: View {

    let text: String
    let systemImage: String?
    let tone: DesignSystem.StatusTone

    init(_ text: String, systemImage: String? = nil, tone: DesignSystem.StatusTone = .neutral) {
        self.text = text
        self.systemImage = systemImage
        self.tone = tone
    }

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .semibold))
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.88)
        }
        .foregroundStyle(tone.color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tone.color.opacity(0.09), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .fixedSize(horizontal: false, vertical: true)
        .help(text)
        .accessibilityLabel(text)
    }
}

struct MetricValueView: View {
    let title: LocalizedStringKey
    let value: String
    let systemImage: String
    let tone: DesignSystem.StatusTone

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.caption)
                    .foregroundColor(tone.color)
                    .frame(width: 14)

                Text(title)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(2)
                    .minimumScaleFactor(0.86)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(value)
                .font(value.contains(where: \.isNumber) ?
                      .system(size: 22, weight: .medium, design: .serif) : .system(size: 18, weight: .semibold))
                .foregroundColor(DesignSystem.Colors.primaryText)
                .monospacedDigit()
                .lineLimit(2)
                .minimumScaleFactor(0.86)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct TagBadge: View {

    @Environment(\.locale) private var locale

    let tag: TagRow?
    let isManualOverride: Bool
    let popoverPresented: Binding<Bool>?
    let popoverContent: AnyView?

    init(
        tag: TagRow?,
        isManualOverride: Bool = false,
        popoverPresented: Binding<Bool>? = nil,
        popoverContent: AnyView? = nil
    ) {
        self.tag = tag
        self.isManualOverride = isManualOverride
        self.popoverPresented = popoverPresented
        self.popoverContent = popoverContent
    }

    var body: some View {
        if let popoverPresented, let popoverContent {
            Button {
                popoverPresented.wrappedValue = true
            } label: {
                badgeContent
            }
            .buttonStyle(.plain)
            .popover(isPresented: popoverPresented) {
                popoverContent
                    .environment(\.locale, locale)
            }
        } else {
            badgeContent
        }
    }

    private var badgeContent: some View {
        HStack(spacing: 4) {
            if let tagColor {
                Circle().fill(tagColor).frame(width: 8, height: 8)
            } else if tag == nil {
                Image(systemName: "tag.slash")
            }
            Text(label)
                .lineLimit(1)
                .truncationMode(.tail)
            if isManualOverride {
                Image(systemName: "hand.point.left.fill")
                    .font(.caption2)
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(tag == nil ? DesignSystem.Colors.caution : DesignSystem.Colors.primaryText)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(backgroundColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .help(label)
        .accessibilityLabel(accessibilityLabelText)
    }

    private var label: String {
        tag?.name ?? L("tag.badge.needs_label")
    }

    private var accessibilityLabelText: String {
        if isManualOverride {
            return "\(label), \(L("timeline.row.manual"))"
        }
        return label
    }

    private var backgroundColor: Color {
        if let color = tagColor {
            return color.opacity(0.12)
        }
        if tag == nil {
            return DesignSystem.StatusTone.warning.color.opacity(0.12)
        }
        return DesignSystem.Colors.separator.opacity(0.35)
    }

    private var tagColor: Color? {
        guard let hex = tag?.color else { return nil }
        return Color(hex: hex)
    }
}
