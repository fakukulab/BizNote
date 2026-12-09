import SwiftUI

struct MonthlyCalendarEvent: Identifiable {
    let id: UUID
    let range: ClosedRange<Date>
}

/// A lightweight month-grid calendar that marks days falling inside any of
/// the given exhibition date ranges with a small dot. Shown at the top of
/// the exhibitions list.
struct MonthlyCalendarView: View {
    let events: [MonthlyCalendarEvent]

    @Binding var displayedMonth: Date
    @Binding private var selectedEventID: UUID?

    @ScaledMetric private var todayMarkerSize: CGFloat = 22
    @ScaledMetric private var emptyCellHeight: CGFloat = 34

    private let calendar = Calendar.current

    init(eventRanges: [ClosedRange<Date>], displayedMonth: Binding<Date>) {
        self.events = eventRanges.map { MonthlyCalendarEvent(id: UUID(), range: $0) }
        self._displayedMonth = displayedMonth
        self._selectedEventID = .constant(nil)
    }

    init(events: [MonthlyCalendarEvent], displayedMonth: Binding<Date>, selectedEventID: Binding<UUID?>) {
        self.events = events
        self._displayedMonth = displayedMonth
        self._selectedEventID = selectedEventID
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button {
                    changeMonth(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "calendar.previousMonth", defaultValue: "이전 달"))

                Spacer()
                Text(displayedMonth, format: .dateTime.year().month())
                    .font(.headline)
                Spacer()

                Button {
                    changeMonth(by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "calendar.nextMonth", defaultValue: "다음 달"))
            }

            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    // Symbols repeat (e.g. "T", "S"), so identity is the position in the week.
                    ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                        Text(symbol)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }

                ForEach(weeks) { week in
                    GridRow {
                        ForEach(week.cells) { cell in
                            dayCell(cell.date)
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    /// Weekday symbols rotated so the first column matches the locale's first weekday.
    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let shift = calendar.firstWeekday - 1
        return Array(symbols[shift...] + symbols[..<shift])
    }

    private func changeMonth(by delta: Int) {
        displayedMonth = calendar.date(byAdding: .month, value: delta, to: displayedMonth) ?? displayedMonth
    }

    private struct CalendarCell: Identifiable {
        /// Day of month for real days; negative placeholder for padding cells.
        let id: Int
        let date: Date?
    }

    private struct CalendarWeek: Identifiable {
        let id: Int
        let cells: [CalendarCell]
    }

    private var weeks: [CalendarWeek] {
        guard let monthInterval = calendar.dateInterval(of: .month, for: displayedMonth) else { return [] }
        let firstOfMonth = monthInterval.start
        let firstWeekday = calendar.component(.weekday, from: firstOfMonth)
        // Number of padding cells before day 1, relative to the locale's first weekday.
        let leadingEmpty = (firstWeekday - calendar.firstWeekday + 7) % 7
        let daysInMonth = calendar.range(of: .day, in: .month, for: displayedMonth)?.count ?? 30

        var cells: [CalendarCell] = (0..<leadingEmpty).map { CalendarCell(id: -($0 + 1), date: nil) }
        for d in 1...daysInMonth {
            cells.append(CalendarCell(id: d, date: calendar.date(byAdding: .day, value: d - 1, to: firstOfMonth)))
        }
        var trailing = 0
        while cells.count % 7 != 0 {
            trailing += 1
            cells.append(CalendarCell(id: -(leadingEmpty + trailing), date: nil))
        }

        return stride(from: 0, to: cells.count, by: 7).map { start in
            CalendarWeek(id: start / 7, cells: Array(cells[start..<start + 7]))
        }
    }

    @ViewBuilder
    private func dayCell(_ day: Date?) -> some View {
        if let day {
            let matchingEvents = events(on: day)
            let isSelected = matchingEvents.contains { $0.id == selectedEventID }
            Button {
                if let firstEvent = matchingEvents.first {
                    selectedEventID = firstEvent.id
                }
            } label: {
                VStack(spacing: 2) {
                    Text("\(calendar.component(.day, from: day))")
                        .font(.caption)
                        .foregroundStyle(calendar.isDateInToday(day) ? Color.white : Color.primary)
                        .frame(width: todayMarkerSize, height: todayMarkerSize)
                        .background(Circle().fill(calendar.isDateInToday(day) ? Color.accentColor : Color.clear))
                    Circle()
                        .fill(matchingEvents.isEmpty ? Color.clear : Color.orange)
                        .frame(width: 4, height: 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
                .background(isSelected ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .disabled(matchingEvents.isEmpty)
        } else {
            Color.clear.frame(maxWidth: .infinity, minHeight: emptyCellHeight)
        }
    }

    private func events(on day: Date) -> [MonthlyCalendarEvent] {
        let start = calendar.startOfDay(for: day)
        return events.filter { $0.range.contains(start) }
    }
}
