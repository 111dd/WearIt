import SwiftUI

//
//  CalendarDateStrip.swift
//  WearIt
//
//  Time navigation for the calendar tab. Expanded: a month where every day
//  shows its look (solid = worn, faded = planned) and the most worn piece.
//  Tapping a day there opens it. Collapsed: a single week row with indicator
//  dots, so the selected day's look stays above the fold.
//

// MARK: - Day Indicators

struct CalendarDayIndicators: Equatable {
    var hasOutfit: Bool = false
    var wasWorn: Bool = false
    var hasPhotos: Bool = false

    var isEmpty: Bool { !hasOutfit && !wasWorn && !hasPhotos }
}

// MARK: - Month Content

/// What the month grid asks for. Called only for the days it shows.
struct CalendarMonthContent {
    /// The day passed in is normalized to start-of-day.
    let look: (Date) -> CalendarDayLook?
    let mostWorn: (DateInterval) -> (garment: Garment, days: Int)?
    let onMissingPhotos: ([UUID]) -> Void
}

// MARK: - Date Strip

struct CalendarDateStrip: View {
    @Binding var selectedDate: Date
    @Binding var isExpanded: Bool
    /// Keys must be normalized to start-of-day.
    let indicators: [Date: CalendarDayIndicators]
    let month: CalendarMonthContent

    /// Start of the displayed week (collapsed) or month (expanded).
    @State private var anchor: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection

    private let calendar = Calendar.current
    private static let cellHeight: CGFloat = 50

    init(selectedDate: Binding<Date>, isExpanded: Binding<Bool>,
         indicators: [Date: CalendarDayIndicators], month: CalendarMonthContent) {
        _selectedDate = selectedDate
        _isExpanded = isExpanded
        self.indicators = indicators
        self.month = month
        let calendar = Calendar.current
        let start = isExpanded.wrappedValue
            ? calendar.dateInterval(of: .month, for: selectedDate.wrappedValue)?.start
            : calendar.dateInterval(of: .weekOfYear, for: selectedDate.wrappedValue)?.start
        _anchor = State(initialValue: start ?? selectedDate.wrappedValue)
    }

    var body: some View {
        VStack(spacing: DS.Spacing.xs) {
            header
            weekdayHeader
            if isExpanded {
                VStack(spacing: DS.Spacing.sm) {
                    monthGrid
                    mostWornRow
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                weekRow
                    .transition(.opacity)
            }
        }
        .padding(DS.Spacing.sm)
        .liquidGlassSurface(cornerRadius: DS.Radius.card, castsShadow: true)
        .gesture(periodSwipeGesture)
        .onChange(of: selectedDate) { _, newValue in
            snapAnchor(to: newValue)
        }
        .onChange(of: isExpanded) { _, _ in
            snapAnchor(to: selectedDate)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: DS.Spacing.xs) {
            navButton(systemImage: "chevron.backward", direction: -1)

            Spacer(minLength: 0)

            Button {
                DS.haptic(0.3)
                show(selectedDate, expanded: !isExpanded)
            } label: {
                HStack(spacing: DS.Spacing.xxs) {
                    Text(periodTitle)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .contentTransition(.numericText())
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(periodTitle)
            .accessibilityValue(String(localized: isExpanded ? "calendar_show_week" : "calendar_show_month"))
            .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)

            navButton(systemImage: "chevron.forward", direction: 1)
        }
    }

    private func navButton(systemImage: String, direction: Int) -> some View {
        Button {
            shiftPeriod(by: direction)
        } label: {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(navAccessibilityLabel(direction: direction))
    }

    private func navAccessibilityLabel(direction: Int) -> String {
        if isExpanded {
            return String(localized: direction < 0 ? "calendar_previous_month" : "calendar_next_month")
        }
        return String(localized: direction < 0 ? "calendar_previous_week" : "calendar_next_week")
    }

    /// Month + year. In week mode the week may straddle two months; the
    /// title follows the selected day when it is inside the visible week.
    private var periodTitle: String {
        let formatter = Self.periodTitleFormatter
        let reference: Date
        if isExpanded {
            reference = anchor
        } else if let interval = calendar.dateInterval(of: .weekOfYear, for: anchor),
                  interval.contains(selectedDate) {
            reference = selectedDate
        } else {
            reference = calendar.date(byAdding: .day, value: 3, to: anchor) ?? anchor
        }
        return formatter.string(from: reference)
    }

    // MARK: Weekday Row

    private var weekdayHeader: some View {
        HStack(spacing: 0) {
            // By position: two weekdays can share a letter (S, T).
            ForEach(Array(orderedWeekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    private var orderedWeekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    // MARK: Week Row

    private var weekRow: some View {
        HStack(spacing: 0) {
            ForEach(weekDays(), id: \.self) { day in
                dayCell(for: day)
            }
        }
        .animation(reduceMotion ? nil : DS.Animation.fast, value: anchor)
    }

    // MARK: Month Grid

    private var monthGrid: some View {
        let days = monthDays()
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0, alignment: .top), count: 7)
        return LazyVGrid(columns: columns, spacing: DS.Spacing.xs) {
            ForEach(days.indices, id: \.self) { index in
                if let day = days[index] {
                    monthDayCell(for: day)
                } else {
                    Color.clear.frame(height: Self.cellHeight)
                }
            }
        }
        .animation(reduceMotion ? nil : DS.Animation.fast, value: anchor)
    }

    /// A day in the month: its number and, when there is one, the look itself.
    /// A week without any look keeps the short height of a plain number row.
    private func monthDayCell(for day: Date) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: selectedDate)
        let isToday = calendar.isDateInToday(day)
        let look = month.look(day)
        // VoiceOver describes the look on screen, which may be the evening's.
        var dayIndicators = indicators[day] ?? CalendarDayIndicators()
        dayIndicators.hasOutfit = look != nil
        dayIndicators.wasWorn = look?.isWorn == true

        return Button {
            // The day's card sits below the tall month, so opening a day folds the month.
            DS.haptic(0.3)
            show(day, expanded: false)
        } label: {
            VStack(spacing: DS.Spacing.xxs) {
                Text("\(calendar.component(.day, from: day))")
                    .font(.footnote.weight(isSelected || isToday ? .bold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(numberColor(isSelected: isSelected, isToday: isToday))
                    .frame(width: 26, height: 26)
                    .background { numberBackground(isSelected: isSelected, isToday: isToday) }
                    .overlay(alignment: .topTrailing) {
                        if dayIndicators.hasPhotos { indicatorDot(.purple) }
                    }

                if let look {
                    CalendarLookThumbnail(look: look, onMissingPhotos: month.onMissingPhotos)
                        .padding(.horizontal, 1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: Self.cellHeight, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel(for: day, indicators: dayIndicators, look: look))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    /// Switches between month and week in one step. Letting `onChange` fix the
    /// anchor afterwards would flash the first week of the month.
    private func show(_ day: Date, expanded: Bool) {
        withAnimation(reduceMotion ? nil : DS.Animation.standard) {
            anchor = calendar.dateInterval(of: expanded ? .month : .weekOfYear, for: day)?.start ?? day
            selectedDate = day
            isExpanded = expanded
        }
    }

    // MARK: Most Worn

    @ViewBuilder
    private var mostWornRow: some View {
        if let interval = calendar.dateInterval(of: .month, for: anchor), let best = month.mostWorn(interval) {
            let monthName = Self.monthNameFormatter.string(from: anchor)
            HStack(spacing: DS.Spacing.sm) {
                DSGarmentThumbnail(best.garment, size: .small)
                VStack(alignment: .leading, spacing: DS.Spacing.xxxs) {
                    Text(String(format: String(localized: "calendar_most_worn_format"), monthName))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(best.garment.displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                }
                Spacer(minLength: DS.Spacing.xs)
                Text(String(format: String(localized: "calendar_most_worn_days_format"), best.days))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.top, DS.Spacing.sm)
            .overlay(alignment: .top) { Divider() }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Day Cell

    private func dayCell(for day: Date) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: selectedDate)
        let isToday = calendar.isDateInToday(day)
        let dayIndicators = indicators[day] ?? CalendarDayIndicators()

        return Button {
            DS.haptic(0.3)
            withAnimation(reduceMotion ? nil : DS.Animation.fast) {
                selectedDate = day
            }
        } label: {
            VStack(spacing: 3) {
                Text("\(calendar.component(.day, from: day))")
                    .font(.subheadline.weight(isSelected || isToday ? .bold : .regular))
                    .foregroundStyle(numberColor(isSelected: isSelected, isToday: isToday))
                    .frame(width: 34, height: 34)
                    .background { numberBackground(isSelected: isSelected, isToday: isToday) }

                indicatorDots(dayIndicators)
            }
            .frame(maxWidth: .infinity, minHeight: Self.cellHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel(for: day, indicators: dayIndicators))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func numberColor(isSelected: Bool, isToday: Bool) -> Color {
        if isSelected { return DS.Accent.onFill }
        if isToday { return .accentColor }
        return .primary
    }

    @ViewBuilder
    private func numberBackground(isSelected: Bool, isToday: Bool) -> some View {
        if isSelected {
            Circle().fill(Color.accentColor)
        } else if isToday {
            Circle().strokeBorder(Color.accentColor, lineWidth: 1.5)
        }
    }

    private func indicatorDots(_ dayIndicators: CalendarDayIndicators) -> some View {
        HStack(spacing: 3) {
            if dayIndicators.wasWorn {
                indicatorDot(.green)
            } else if dayIndicators.hasOutfit {
                indicatorDot(.accentColor)
            }
            if dayIndicators.hasPhotos {
                indicatorDot(.purple)
            }
        }
        .frame(height: 5)
    }

    private func indicatorDot(_ color: Color) -> some View {
        Circle()
            .fill(color)
            .frame(width: 5, height: 5)
    }

    // MARK: Date Math

    private func snapAnchor(to date: Date) {
        let component: Calendar.Component = isExpanded ? .month : .weekOfYear
        guard let start = calendar.dateInterval(of: component, for: date)?.start, start != anchor else { return }
        withAnimation(reduceMotion ? nil : DS.Animation.fast) {
            anchor = start
        }
    }

    private func weekDays() -> [Date] {
        (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: anchor) }
    }

    /// Cells for the displayed month: leading nils pad up to the first weekday.
    private func monthDays() -> [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: anchor),
              let dayCount = calendar.range(of: .day, in: .month, for: anchor)?.count else {
            return []
        }
        let firstWeekday = calendar.component(.weekday, from: interval.start)
        let leading = (firstWeekday - calendar.firstWeekday + 7) % 7

        var cells: [Date?] = Array(repeating: nil, count: leading)
        for offset in 0..<dayCount {
            cells.append(calendar.date(byAdding: .day, value: offset, to: interval.start))
        }
        return cells
    }

    private func shiftPeriod(by value: Int) {
        let component: Calendar.Component = isExpanded ? .month : .weekOfYear
        guard let next = calendar.date(byAdding: component, value: value, to: anchor) else { return }
        DS.haptic(0.3)
        withAnimation(reduceMotion ? nil : DS.Animation.fast) {
            anchor = next
        }
    }

    /// UIKit pan rather than a `DragGesture`: the strip sits in a vertical
    /// scroll view, where a drag gesture competes with scrolling.
    private var periodSwipeGesture: HorizontalSwipeGesture {
        HorizontalSwipeGesture(
            onChanged: { _ in },
            onEnded: { travel, speed in
                let isFling = abs(travel) >= 24 && speed >= 700
                guard abs(travel) >= 56 || isFling else { return }
                let leftward = travel < 0
                let forward = layoutDirection == .rightToLeft ? !leftward : leftward
                shiftPeriod(by: forward ? 1 : -1)
            },
            onCancelled: {}
        )
    }

    // MARK: Accessibility

    /// Shared formatters: built per call these ran once per visible day
    /// (42 in month mode) on every redraw.
    private static let periodTitleFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        return formatter
    }()

    /// Month name on its own, for "Most worn in December".
    private static let monthNameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("LLLL")
        return formatter
    }()

    private static let fullDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .full
        return formatter
    }()

    private func accessibilityLabel(for day: Date, indicators dayIndicators: CalendarDayIndicators,
                                    look: CalendarDayLook? = nil) -> String {
        var parts = [Self.fullDateFormatter.string(from: day)]
        if dayIndicators.wasWorn {
            parts.append(String(localized: "a11y_day_worn"))
        } else if dayIndicators.hasOutfit {
            parts.append(String(localized: "a11y_day_has_outfit"))
        }
        if dayIndicators.hasPhotos {
            parts.append(String(localized: "a11y_day_has_photos"))
        }
        parts += look?.pieces.map(\.title) ?? []
        return parts.joined(separator: ", ")
    }
}
