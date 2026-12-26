import SwiftUI

/// The distribution covers the same retained seconds as the Records button.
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

struct TimeActivityList: View {
    let data: TimeEstimate
    let compact: Bool
    let inspect: (TimeRecordFilter) -> Void

    var body: some View {
        let shares = ActivityShare.segments(in: data)
        VStack(alignment: .leading, spacing: compact ? 11 : 15) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("time.breakdown")
                    .font(DesignSystem.Typography.panelTitle)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { inspect(.deep) } label: {
                    HStack(spacing: 5) {
                        Text("time.deep")
                        Text(TimeText.duration(data.deep, compact: true)).fontWeight(.medium)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    }
                    .font(DesignSystem.Typography.caption.monospacedDigit())
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                }
                .buttonStyle(SubtleButtonStyle(horizontalInset: 6))
                .modifier(TimeEmphasisSource(filter: .deep, available: data.deep > 0))
                .help("time.deep.help")
                .accessibilityIdentifier("time.deep")
            }
            distribution(shares)
            legend(shares)
        }
    }

    private func distribution(_ shares: [ActivityShare]) -> some View {
        Button { inspect(.all) } label: {
            HStack(spacing: 12) {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        ForEach(shares) { share in
                            TimeKindFill(kind: share.kind)
                                .frame(width: proxy.size.width * (share.end - share.start))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .frame(minWidth: 98, idealWidth: 120, maxWidth: .infinity)
                .frame(height: 16)
                .accessibilityHidden(true)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("time.observed")
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                    DurationLabel(seconds: data.observed, size: 16, compact: true)
                }
                .fixedSize()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(SubtleButtonStyle(horizontalInset: 6))
        .help(L("time.evidence.all"))
        .accessibilityLabel("\(L("time.observed")), \(TimeText.duration(data.observed))")
        .accessibilityIdentifier("time.observed")
    }

    private func legend(_ shares: [ActivityShare]) -> some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            ForEach(shares) { item in
                Button { inspect(.kind(item.kind)) } label: {
                    HStack(spacing: 9) {
                        TimeKindMark(kind: item.kind)
                        Text(TimeText.kind(item.kind)).fixedSize()
                        Spacer(minLength: 2)
                        Text(TimeText.duration(data.seconds(item.kind), compact: true))
                            .fontWeight(.medium)
                            .monospacedDigit().fixedSize()
                    }
                    .font(.system(size: compact ? 13 : 14))
                    .contentShape(Rectangle())
                }
                .buttonStyle(SubtleButtonStyle(horizontalInset: 6))
                .modifier(TimeEmphasisSource(filter: .kind(item.kind)))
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
                let visible = data.subjects.prefix(showAll ? data.subjects.count : 5)
                let column = SubjectMeasure.durationWidth(for: visible)
                VStack(spacing: compact ? 10 : 15) {
                    ForEach(visible) { item in
                        subject(item, durationWidth: column)
                    }
                }
            }
        }
    }

    private func subject(_ item: SubjectTotal, durationWidth: CGFloat) -> some View {
        let detail = TimeText.subjectBreakdown(item)
        let help = [TimeText.subject(item.subject), detail].filter { !$0.isEmpty }.joined(separator: "\n")
        return Button { open(item.subject) } label: {
            SubjectMeasure(item: item, total: data.invested, durationColumn: durationWidth)
        }
        .buttonStyle(SubtleButtonStyle(horizontalInset: 6))
        .help(Text(verbatim: help))
        .accessibilityHint(Text(verbatim: detail))
        .accessibilityIdentifier("time.subject")
    }
}

/// A subject may contain several kinds of work. Its icon describes the
/// subject while the meter preserves each kind's actual share of the total.
enum SubjectSymbol {
    static func name(_ subject: TimeSubject, primary: TimeKind) -> String {
        if case let .topic(topic) = subject {
            switch topic {
            case .machineLearning: return "cpu"
            case .quantum: return "atom"
            case .statistics: return "chart.bar.xaxis"
            case .programming: return "chevron.left.forwardslash.chevron.right"
            case .research: return "doc.text.magnifyingglass"
            case .reading: return "book"
            case .writing: return "pencil.line"
            case .course: return "graduationcap"
            case .practice: return "square.stack.3d.up"
            case .mail: return "envelope"
            case .meeting: return "person.2"
            case .messaging: return "bubble.left.and.bubble.right"
            case .video: return "play.rectangle"
            case .music: return "music.note"
            case .social: return "person.3"
            case .games: return "gamecontroller"
            }
        }
        switch primary {
        case .study: return "book"
        case .project: return "folder"
        case .practice: return "square.stack.3d.up"
        case .light: return "tray"
        case .leisure: return "cup.and.saucer"
        case .other: return "app"
        case .idle: return "moon"
        }
    }
}

struct SubjectSeal: View {
    let subject: TimeSubject
    let kind: TimeKind
    var side: CGFloat = 30
    var amounts: [TimeKind: Int64] = [:]
    @Environment(\.colorScheme) private var appearance
    @Environment(TimeEmphasis.self) private var emphasis: TimeEmphasis?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func ink(_ kind: TimeKind) -> Color {
        if kind == .idle { return DesignSystem.Colors.primaryText }
        if appearance == .light && (kind == .other || kind == .light || kind == .leisure) {
            return DesignSystem.Colors.primaryText
        }
        return appearance == .dark ? DesignSystem.Colors.paper : .white
    }

    var body: some View {
        let visible = emphasis == nil ? kind : emphasis?.visibleKind(primary: kind, amounts: amounts)
        Image(systemName: kind == .idle ? "moon" : SubjectSymbol.name(subject, primary: kind))
            .font(.system(size: side * 0.46, weight: .medium))
            .foregroundStyle(visible.map(ink) ?? DesignSystem.Colors.secondaryText)
            .frame(width: side, height: side)
            .background(visible?.tint ?? DesignSystem.Colors.inset, in: Circle())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: visible)
            .accessibilityHidden(true)
    }
}

/// A labelled share of the total, also used in the static first-run example.
struct SubjectMeasure: View {
    let item: SubjectTotal
    let total: Int64
    let durationColumn: CGFloat
    private static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .medium)

    /// Measure once per list. A shorter label such as "1h" must not make
    /// the underlying scale longer than the one next to "1h 01m".
    static func durationWidth(for items: some Sequence<SubjectTotal>) -> CGFloat {
        items.reduce(CGFloat(0)) { width, item in
            let value = TimeText.duration(item.seconds, compact: true) as NSString
            return max(width, ceil(value.size(withAttributes: [.font: labelFont]).width) + 2)
        }
    }

    var body: some View {
        HStack(spacing: 11) {
            let dominant = TimeKind.allCases.max { item.byKind[$0, default: 0] < item.byKind[$1, default: 0] }
            SubjectSeal(subject: item.subject, kind: dominant ?? .other, amounts: item.byKind)
            VStack(alignment: .leading, spacing: 6) {
                Text(TimeText.subject(item.subject))
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1).truncationMode(.middle)
                meter
            }
            Text(TimeText.duration(item.seconds, compact: true))
                .font(Font(Self.labelFont))
                .fixedSize()
                .frame(width: durationColumn, alignment: .trailing)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var meter: some View {
        GeometryReader { geo in
            Capsule().fill(DesignSystem.Colors.hairline)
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
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}
