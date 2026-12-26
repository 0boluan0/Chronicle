import SwiftUI

struct TimeActivityList: View {
    let data: TimeEstimate
    let compact: Bool
    let inspect: (TimeRecordFilter) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 12) {
            HStack {
                Text("time.breakdown").font(DesignSystem.Typography.panelTitle).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { inspect(.deep) } label: {
                    Text("\(L("time.deep"))  \(TimeText.duration(data.deep, compact: true))")
                        .font(DesignSystem.Typography.caption).foregroundStyle(DesignSystem.Colors.secondaryText)
                }
                .buttonStyle(SubtleButtonStyle())
            }
            .padding(.bottom, 3)
            ForEach(TimeKind.allCases) { kind in
                let seconds = data.seconds(kind)
                Button { inspect(.kind(kind)) } label: {
                    HStack(spacing: 10) {
                        Circle().fill(kind.tint).frame(width: 9, height: 9)
                        Text(TimeText.kind(kind)).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 5)
                        Text(TimeText.duration(seconds, compact: true)).font(.system(size: 13, weight: .medium)).monospacedDigit()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(SubtleButtonStyle())
                .disabled(seconds == 0)
                .accessibilityIdentifier("time.kind.\(kind.rawValue)")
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
        VStack(alignment: .leading, spacing: compact ? 11 : 14) {
            HStack {
                Text("time.subjects").font(DesignSystem.Typography.panelTitle).accessibilityAddTraits(.isHeader)
                Spacer()
                if data.subjects.count > 5 {
                    Button(showAll ? L("time.subjects.less") : String(format: L("time.subjects.count"), data.subjects.count)) {
                        showAll.toggle()
                    }
                    .buttonStyle(.link).font(.caption)
                }
            }
            if data.subjects.isEmpty {
                Text("time.subjects.empty").foregroundStyle(.secondary).padding(.vertical)
            } else {
                ForEach(data.subjects.prefix(showAll ? data.subjects.count : 5)) { item in
                    Button { open(item.subject) } label: {
                        VStack(spacing: 6) {
                            HStack {
                                Text(TimeText.subject(item.subject)).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(TimeText.duration(item.seconds, compact: true)).font(.system(size: 13, weight: .medium)).monospacedDigit()
                            }
                            GeometryReader { geo in
                                Capsule().fill(DesignSystem.Colors.hairline.opacity(0.76))
                                    .overlay(alignment: .leading) {
                                        HStack(spacing: 0) {
                                            ForEach(TimeKind.allCases.filter(\.isInvested)) { kind in
                                                let seconds = item.byKind[kind, default: 0]
                                                Rectangle().fill(kind.tint)
                                                    .frame(width: geo.size.width * CGFloat(seconds) / CGFloat(max(data.invested, 1)))
                                            }
                                        }
                                        .clipShape(Capsule())
                                    }
                            }.frame(height: 5)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(SubtleButtonStyle())
                    .help(TimeText.subject(item.subject))
                    .accessibilityIdentifier("time.subject")
                }
            }
        }
    }
}
