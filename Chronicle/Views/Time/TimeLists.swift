import SwiftUI

/// The circle covers the same retained seconds as the Records button.
/// Course totals overlap these classifications and must never be added here.
struct ActivityShare: Identifiable {
    let kind: TimeKind
    let start: Double
    let end: Double
    var id: TimeKind { kind }

    static func segments(in data: TimeEstimate) -> [Self] {
        guard data.observed > 0 else { return [] }
        var offset: Int64 = 0
        let total = Double(data.observed)
        return TimeKind.allCases.compactMap { kind in
            let value = data.seconds(kind)
            guard value > 0 else { return nil }
            let start = offset
            offset += value
            return Self(kind: kind, start: Double(start) / total, end: Double(offset) / total)
        }
    }
}

private struct ActivityDial: View {
    let shares: [ActivityShare]
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { proxy in
            let diameter = min(proxy.size.width, proxy.size.height)
            let band = diameter * 0.091
            let gap = shares.count == 1 ? 0 : 0.88 / max(1, .pi * (diameter - band))
            ZStack {
                ForEach(shares) { share in
                    let inset = min(gap, (share.end - share.start) * 0.1)
                    let arc = Circle().inset(by: band / 2)
                        .trim(from: share.start + inset, to: share.end - inset)
                        .stroke(style: StrokeStyle(lineWidth: band))
                    ZStack {
                        share.kind.tint
                        if differentiate { TimeKindPattern(kind: share.kind) }
                    }
                    .mask(arc.rotation(.degrees(-90)))
                    .overlay {
                        if share.kind == .idle || contrast == .increased || differentiate {
                            arc.stroke(share.kind == .idle ? share.kind.chartEdge : DesignSystem.Colors.primaryText, lineWidth: 1)
                                .rotationEffect(.degrees(-90))
                        }
                    }
                }
            }
            .frame(width: diameter, height: diameter)
            .position(x: proxy.size.width * 0.5, y: proxy.size.height * 0.5)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

struct TimeActivityList: View {
    let data: TimeEstimate
    let compact: Bool
    let inspect: (TimeRecordFilter) -> Void
    @State private var hoveringTotal = false

    var body: some View {
        let shares = ActivityShare.segments(in: data)
        VStack(alignment: .leading, spacing: compact ? 13 : 18) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("time.breakdown")
                    .font(DesignSystem.Typography.panelTitle)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { inspect(.deep) } label: {
                    HStack(spacing: 4) {
                        Text("time.deep")
                        Text(TimeText.duration(data.deep, compact: true)).fontWeight(.medium)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    }
                    .font(DesignSystem.Typography.caption.monospacedDigit())
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                }
                .buttonStyle(SubtleButtonStyle())
            }
            TimePairLayout(content: .distribution, compact: compact, shortKey: shares.count < 3) {
                total(shares)
                legend(shares)
            }
        }
    }

    private func total(_ shares: [ActivityShare]) -> some View {
        Button { inspect(.all) } label: {
            VStack(spacing: 4) {
                Text("time.observed")
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                DurationLabel(seconds: data.observed, size: 18, compact: true)
            }
            .padding(.horizontal, 21)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                Circle().fill(DesignSystem.Colors.accentSkyBlue.opacity(hoveringTotal ? 0.085 : 0))
                ActivityDial(shares: shares)
            }
            .contentShape(Circle())
            .onHover { hoveringTotal = $0 }
        }
        .buttonStyle(.plain)
        .help(L("time.evidence.all"))
        .accessibilityLabel("\(L("time.observed")), \(TimeText.duration(data.observed))")
        .accessibilityIdentifier("time.observed")
    }

    private func legend(_ shares: [ActivityShare]) -> some View {
        VStack(alignment: .leading, spacing: compact ? 9 : 11) {
            ForEach(shares) { item in
                Button { inspect(.kind(item.kind)) } label: {
                    HStack(spacing: 8) {
                        TimeKindMark(kind: item.kind)
                        Text(TimeText.kind(item.kind))
                            .fixedSize()
                        Spacer(minLength: 2)
                        Text(TimeText.duration(data.seconds(item.kind), compact: true))
                            .font(.system(size: 13, weight: .medium))
                            .monospacedDigit().fixedSize()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(SubtleButtonStyle())
                .accessibilityIdentifier("time.kind.\(item.kind.rawValue)")
            }
        }
    }
}

struct TimeSubjectList: View {
    let data: TimeEstimate
    @Binding var showAll: Bool
    let compact: Bool
    let open: (TimeSubject) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 13 : 18) {
            HStack(alignment: .firstTextBaseline) {
                Text("time.subjects").font(DesignSystem.Typography.panelTitle).accessibilityAddTraits(.isHeader)
                Spacer()
                if data.subjects.count > 5 {
                    Button(showAll ? L("time.subjects.less") : String(format: L("time.subjects.count"), data.subjects.count)) {
                        showAll.toggle()
                    }
                    .buttonStyle(.link).font(DesignSystem.Typography.caption)
                }
            }
            if data.subjects.isEmpty {
                Text("time.subjects.empty")
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
            } else {
                VStack(spacing: compact ? 11 : 14) {
                    ForEach(data.subjects.prefix(showAll ? data.subjects.count : 5)) { item in
                        subject(item)
                    }
                }
            }
        }
    }

    private func subject(_ item: SubjectTotal) -> some View {
        Button { open(item.subject) } label: {
            SubjectMeasure(item: item, total: data.invested)
        }
        .buttonStyle(SubtleButtonStyle())
        .help(TimeText.subject(item.subject))
        .accessibilityIdentifier("time.subject")
    }
}

/// A labelled share of the total, also used in the static first-run example.
struct SubjectMeasure: View {
    let item: SubjectTotal
    let total: Int64

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(TimeText.subject(item.subject)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Text(TimeText.duration(item.seconds, compact: true))
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit().fixedSize()
            }
            GeometryReader { geo in
                Capsule().fill(DesignSystem.Colors.hairline.opacity(0.76))
                    .overlay(alignment: .leading) {
                        HStack(spacing: 0) {
                            ForEach(TimeKind.allCases.filter(\.isInvested)) { kind in
                                let seconds = item.byKind[kind, default: 0]
                                if seconds > 0 {
                                    TimeKindFill(kind: kind)
                                        .frame(width: geo.size.width * CGFloat(seconds) / CGFloat(max(total, 1)))
                                }
                            }
                        }
                        .clipShape(Capsule())
                    }
            }.frame(height: 4)
        }.contentShape(Rectangle())
    }
}
