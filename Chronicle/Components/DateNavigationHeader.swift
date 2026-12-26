//
//  DateNavigationHeader.swift
//  Chronicle
//
//  Created by Chronicle on 2026/02/16.
//

import SwiftUI

struct DateNavigationHeader: View {
    let title: LocalizedStringKey
    let subtitle: String
    @Binding var dateRangeMode: DateRangeMode
    var availableRangeModes: [DateRangeMode] = DateRangeMode.allCases
    @Binding var selectedDate: Date
    let isLoading: Bool
    let isTodaySelected: Bool
    let accessibilityPrefix: String
    let onPreviousDay: () -> Void
    let onNextDay: () -> Void
    let onToday: () -> Void
    var onRefresh: (() -> Void)? = nil

    @State private var showsCalendar = false

    var body: some View {
        AdaptiveRow(leadingWidth: 232, spacing: 16, rowSpacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                titleText
                HStack(spacing: 10) {
                    datePicker
                    dateStatusPill
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("\(accessibilityPrefix).rangeContext")
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    if availableRangeModes.count > 1 { rangePicker.controlSize(.large).fixedSize() }
                    navigation
                }
                HStack(spacing: 8) {
                    if availableRangeModes.count > 1 { rangePicker.controlSize(.small) }
                    navigation.controlSize(.small)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(accessibilityPrefix).dateControls")
    }

    private var navigation: some View {
        HStack(spacing: 5) {
            HStack(spacing: 4) {
                previousButton
                todayButton
                nextButton
            }
            .buttonStyle(SubtleButtonStyle(tint: DesignSystem.Colors.secondaryText))
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(DesignSystem.Colors.primaryText)
            refreshButton
            if isLoading { loadingIndicator }
        }
        .fixedSize()
    }

    @ViewBuilder
    private var refreshButton: some View {
        if let onRefresh {
            Button(action: onRefresh) {
                Image(systemName: "arrow.clockwise")
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(SubtleButtonStyle())
            .foregroundStyle(DesignSystem.Colors.secondaryText)
            .disabled(isLoading)
            .help(L("actions.refresh"))
            .accessibilityLabel(L("actions.refresh"))
            .accessibilityIdentifier("\(accessibilityPrefix).refresh")
        }
    }

    private var titleText: some View {
        Text(title)
            .font(DesignSystem.Typography.pageTitle)
            .foregroundStyle(DesignSystem.Colors.primaryText)
            .accessibilityAddTraits(.isHeader)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var dateStatusPill: some View {
        StatusPill(dateStatusText, systemImage: dateStatusIconName, tone: dateStatusTone)
            .accessibilityIdentifier("\(accessibilityPrefix).dateStatus")
            .fixedSize(horizontal: true, vertical: false)
    }

    private var loadingIndicator: some View {
        ProgressView()
            .controlSize(.mini)
            .accessibilityLabel(L("date_navigation.status.refreshing"))
            .accessibilityIdentifier("\(accessibilityPrefix).refreshing")
    }

    private var previousButton: some View {
        Button(action: onPreviousDay) {
            Image(systemName: "chevron.left")
                .frame(width: 24, height: 24)
        }
        .accessibilityLabel(previousRangeLabel)
        .help(previousRangeLabel)
        .accessibilityIdentifier("\(accessibilityPrefix).previous")
    }

    private var nextButton: some View {
        Button(action: onNextDay) {
            Image(systemName: "chevron.right")
                .frame(width: 24, height: 24)
        }
        .accessibilityLabel(nextRangeLabel)
        .help(nextRangeLabel)
        .disabled(!canAdvanceDate)
        .accessibilityIdentifier("\(accessibilityPrefix).next")
    }

    // AppKit can echo a selection while SwiftUI updates its controls.
    // Only publish actual user changes, after the current SwiftUI update has finished.
    private var daySelection: Binding<Date> {
        Binding(get: { selectedDate }, set: { day in
            guard !Calendar.current.isDate(selectedDate, inSameDayAs: day) else { return }
            DispatchQueue.main.async {
                if !Calendar.current.isDate(selectedDate, inSameDayAs: day) { selectedDate = day }
            }
        })
    }

    private var rangeSelection: Binding<DateRangeMode> {
        Binding(get: { dateRangeMode }, set: { mode in
            guard mode != dateRangeMode else { return }
            DispatchQueue.main.async {
                if mode != dateRangeMode { dateRangeMode = mode }
            }
        })
    }

    private var datePicker: some View {
        Button { showsCalendar.toggle() } label: {
            HStack(spacing: 6) {
                Text(displaySubtitle)
                    .font(.body.weight(.medium)).monospacedDigit()
                    .foregroundStyle(DesignSystem.Colors.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityValue(rangeModeText)
                    .accessibilityIdentifier("\(accessibilityPrefix).rangeContext.status")
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
            }
        }
        .buttonStyle(SubtleButtonStyle())
        .accessibilityLabel(Text(verbatim: "\(L("date_navigation.pick_date")), \(displaySubtitle)"))
        .accessibilityHint(L(rangeContextDetailKey))
        .help(L("date_navigation.pick_date"))
        .accessibilityIdentifier("\(accessibilityPrefix).date")
        .popover(isPresented: $showsCalendar) {
            DatePicker(L("date_navigation.pick_date"), selection: daySelection, in: ...Date(), displayedComponents: .date)
                .labelsHidden()
                .datePickerStyle(.graphical)
                .accessibilityIdentifier("\(accessibilityPrefix).calendar")
                .padding(12)
                .onChange(of: selectedDate) { _, _ in showsCalendar = false }
        }
    }

    private var todayButton: some View {
        Button(action: onToday) {
            Text(L("date_navigation.today"))
                .padding(.horizontal, 5).frame(height: 24)
        }
        .disabled(dateRangeMode == .day ? isTodaySelected : selectedRangeContainsToday)
        .help(L("date_navigation.today_help"))
        .accessibilityLabel(L("date_navigation.today_help"))
        .accessibilityIdentifier("\(accessibilityPrefix).today")
    }

    private var rangePicker: some View {
        Picker("date_navigation.range", selection: rangeSelection) {
            ForEach(availableRangeModes) { range in
                Text(range.titleKey).tag(range)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .help(L("date_navigation.range_help"))
        .accessibilityIdentifier("\(accessibilityPrefix).range")
    }

    private var rangeModeText: String {
        switch dateRangeMode {
        case .day:
            return L("range.day")
        case .week:
            return L("range.week")
        case .month:
            return L("range.month")
        case .year:
            return L("range.year")
        }
    }

    private var rangeContextDetailKey: String {
        if selectedDateIsFuture {
            return "date_navigation.context.future_detail"
        }
        if selectedRangeContainsToday {
            return "date_navigation.context.current_detail"
        }
        return "date_navigation.context.history_detail"
    }

    private var displaySubtitle: String {
        if dateRangeMode == .day {
            return subtitle
        }
        return dateRangeMode.displaySubtitle(for: selectedDate)
    }

    private var previousRangeLabel: String {
        dateRangeMode == .day ? L("date_navigation.previous") : L("date_navigation.previous_range")
    }

    private var nextRangeLabel: String {
        dateRangeMode == .day ? L("date_navigation.next") : L("date_navigation.next_range")
    }

    private var canAdvanceDate: Bool {
        let nextDate = dateRangeMode.date(byShifting: selectedDate, value: 1)
        let nextInterval = dateRangeMode.dateInterval(for: nextDate)
        return nextInterval.start <= Calendar.current.startOfDay(for: Date())
    }

    private var selectedDateIsFuture: Bool {
        dateRangeMode.dateInterval(for: selectedDate).start > Calendar.current.startOfDay(for: Date())
    }

    private var selectedRangeContainsToday: Bool {
        let interval = dateRangeMode.dateInterval(for: selectedDate)
        let today = Date()
        return interval.start <= today && today < interval.end
    }

    private var dateStatusText: String {
        switch dateRangeMode {
        case .day:
            if isTodaySelected {
                return L("date_navigation.status.today")
            }
            if selectedDateIsFuture {
                return L("date_navigation.status.future")
            }
            return L("date_navigation.status.past")
        case .week:
            if selectedRangeContainsToday {
                return L("date_navigation.status.this_week")
            }
            if selectedDateIsFuture {
                return L("date_navigation.status.future_week")
            }
            return L("date_navigation.status.past_week")
        case .month:
            if selectedRangeContainsToday {
                return L("date_navigation.status.this_month")
            }
            if selectedDateIsFuture {
                return L("date_navigation.status.future_month")
            }
            return L("date_navigation.status.past_month")
        case .year:
            if selectedRangeContainsToday {
                return L("date_navigation.status.this_year")
            }
            if selectedDateIsFuture {
                return L("date_navigation.status.future_year")
            }
            return L("date_navigation.status.past_year")
        }
    }

    private var dateStatusIconName: String {
        if selectedRangeContainsToday {
            return "sun.max"
        }
        if selectedDateIsFuture {
            return "calendar.badge.exclamationmark"
        }
        return "clock.arrow.circlepath"
    }

    private var dateStatusTone: DesignSystem.StatusTone {
        if selectedRangeContainsToday {
            return .info
        }
        if selectedDateIsFuture {
            return .warning
        }
        return .neutral
    }
}
