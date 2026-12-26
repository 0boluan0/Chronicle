import SwiftUI

struct TimeOverviewHeader: View {
    @Binding var mode: DateRangeMode
    @Binding var date: Date
    let loading: Bool
    let reload: () -> Void
    @State private var calendarShown = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                dateButton
                Spacer(minLength: 8)
                rangePicker.controlSize(.large).fixedSize()
                navigation
            }
            VStack(alignment: .leading, spacing: 10) {
                dateButton
                HStack(spacing: 8) {
                    rangePicker.controlSize(.small).fixedSize()
                    Spacer(minLength: 0)
                    navigation.controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 5)
    }

    private var dateButton: some View {
        Button { calendarShown.toggle() } label: {
            HStack(spacing: 7) {
                Text(dateHeading).font(.system(size: 24, weight: .semibold, design: .serif)).foregroundStyle(DesignSystem.Colors.primaryText).fixedSize()
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(DesignSystem.Colors.secondaryText)
            }
        }
        .buttonStyle(SubtleButtonStyle())
        .accessibilityIdentifier("time.date")
        .help("time.pick")
        .popover(isPresented: $calendarShown) {
            DatePicker("time.pick", selection: $date, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .padding(12)
                .onChange(of: date) { _, _ in calendarShown = false }
        }
    }

    private var dateHeading: String {
        if mode == .day {
            let formatter = AppLanguageManager.shared.makeDateFormatter()
            formatter.setLocalizedDateFormatFromTemplate(
                Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) ? "EEEMMMd" : "EEEMMMdy"
            )
            return formatter.string(from: date)
        }
        return mode.displaySubtitle(for: date)
    }

    private var rangePicker: some View {
        Picker("time.title", selection: $mode) {
            ForEach(DateRangeMode.allCases) { item in Text(item.titleKey).tag(item) }
        }
        .labelsHidden().pickerStyle(.segmented)
        .accessibilityIdentifier("time.range")
    }

    private var navigation: some View {
        HStack(spacing: 5) {
            HStack(spacing: 4) {
                Button { date = mode.date(byShifting: date, value: -1) } label: { Image(systemName: "chevron.left").frame(width: 24, height: 24) }
                    .accessibilityLabel(L("time.previous")).accessibilityIdentifier("time.previous")
                Button { date = Date(); mode = .day } label: { Text("time.now").padding(.horizontal, 5).frame(height: 24) }
                    .accessibilityIdentifier("time.today")
                Button { date = mode.date(byShifting: date, value: 1) } label: { Image(systemName: "chevron.right").frame(width: 24, height: 24) }
                    .accessibilityLabel(L("time.next")).accessibilityIdentifier("time.next")
            }
            .buttonStyle(SubtleButtonStyle(tint: DesignSystem.Colors.secondaryText))
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(DesignSystem.Colors.primaryText)
            Button(action: reload) { Image(systemName: "arrow.clockwise").frame(width: 24, height: 24) }
                .buttonStyle(SubtleButtonStyle())
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .disabled(loading).accessibilityLabel(L("actions.refresh"))
                .accessibilityIdentifier("time.refresh")
        }
        .fixedSize()
    }
}
