import SwiftUI

/// The current month as a small calendar, colored by words per day. The grid
/// always has the same size; faint days of the months around fill it up.
struct HeatMap: View {
    let today: Date
    /// The history window, oldest first. Older days are no longer known.
    let days: [HistoryStore.DayTotal]
    let onSelect: (Date) -> Void

    @Environment(\.calendar) private var calendar
    @State private var hoveredDay: Date?

    /// Word counts at which a day moves up one color. Fixed rather than based
    /// on the user's average, so a day never changes color later. Busier days
    /// stand out more: darker in light mode, lighter in dark mode. Days close to
    /// `maxWords` are rare, so they burn instead.
    private static let levels: [(minWords: Int, color: Color)] = [
        (1, Color(light: 0xD5D9FB, dark: 0x30345C)),
        (2_000, Color(light: 0xA9B1F5, dark: 0x474F94)),
        (5_000, Color(light: 0x7E89EF, dark: 0x6470CF)),
    ]
    private static let maxWords = 10_000
    private static let recordWords = maxWords * 9 / 10
    private static let cellSize: CGFloat = 28
    private static let spacing: CGFloat = 4
    private static let labelHeight: CGFloat = 14
    private static let rows = 6
    /// For days outside the month. Lower for days with a color, or a busy one
    /// would look like a quiet day of this month.
    private static let outsideOpacity = (empty: 0.3, colored: 0.16)
    private static let width = cellSize * 7 + spacing * 6

    var body: some View {
        let dates = Self.dates(aroundMonthOf: today, calendar: calendar)
        let words = Dictionary(uniqueKeysWithValues: days.map { ($0.date, $0.words) })
        LazyVGrid(
            columns: Array(repeating: GridItem(.fixed(Self.cellSize), spacing: Self.spacing), count: 7),
            spacing: Self.spacing
        ) {
            ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(height: Self.labelHeight)
                    .accessibilityHidden(true)
            }
            ForEach(dates, id: \.self) { date in
                cell(for: HistoryStore.DayTotal(date: date, words: words[date] ?? 0))
            }
        }
        .frame(width: Self.width)
        .overlay { tooltip(dates: dates, words: words) }
    }

    /// The days of six full weeks, placed so that the four in the middle hold as
    /// much of the month as possible.
    static func dates(aroundMonthOf day: Date, calendar: Calendar) -> [Date] {
        guard let month = calendar.dateInterval(of: .month, for: day)?.start,
              let length = calendar.range(of: .day, in: .month, for: day)?.count else { return [] }
        var leading = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        // Starting in the second row leaves `leading` days of the middle rows to
        // the previous month; starting in the first leaves `35 - leading - length`
        // to the next one.
        if leading <= 35 - leading - length { leading += 7 }
        return (0..<rows * 7).compactMap { calendar.date(byAdding: .day, value: $0 - leading, to: month) }
    }

    private func cell(for day: HistoryStore.DayTotal) -> some View {
        Button {
            onSelect(day.date)
        } label: {
            background(for: day)
                .opacity(opacity(of: day))
                .overlay {
                    if hoveredDay == day.date {
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(.secondary, lineWidth: 1.5)
                    }
                }
                .frame(height: Self.cellSize)
        }
        .buttonStyle(.plain)
        .disabled(day.words == 0)
        .onHover { hovering in
            if hovering {
                hoveredDay = day.date
            } else if hoveredDay == day.date {
                hoveredDay = nil
            }
        }
        .accessibilityLabel(description(of: day))
    }

    /// Drawn here because the system tooltip only appears after a delay, which
    /// makes comparing days tedious.
    @ViewBuilder private func tooltip(dates: [Date], words: [Date: Int]) -> some View {
        if let position = dates.firstIndex(where: { $0 == hoveredDay }) {
            let date = dates[position]
            let step = Self.cellSize + Self.spacing
            let x = CGFloat(position % 7) * step + Self.cellSize / 2
            let rowTop = Self.labelHeight + Self.spacing + CGFloat(position / 7) * step
            Text(description(of: HistoryStore.DayTotal(date: date, words: words[date] ?? 0)))
                .font(.caption)
                .monospacedDigit()
                .fixedSize()
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
                .shadow(color: .black.opacity(0.15), radius: 4, y: 1)
                // Kept near the middle so it never runs past the window edge.
                .position(x: min(max(x, 80), Self.width - 80), y: rowTop - 15)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private func background(for day: HistoryStore.DayTotal) -> some View {
        if day.words >= Self.recordWords {
            BurningTile(cornerRadius: 5, phase: Double(calendar.component(.day, from: day.date)))
        } else if let level = Self.levels.last(where: { day.words >= $0.minWords }) {
            RoundedRectangle(cornerRadius: 5).pressedFill(level.color)
        } else {
            RoundedRectangle(cornerRadius: 5).fill(.quaternary)
        }
    }

    private func opacity(of day: HistoryStore.DayTotal) -> Double {
        if calendar.isDate(day.date, equalTo: today, toGranularity: .month) { return 1 }
        return day.words == 0 ? Self.outsideOpacity.empty : Self.outsideOpacity.colored
    }

    private func description(of day: HistoryStore.DayTotal) -> String {
        let date = day.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        if day.date > today { return date }
        if let oldest = days.first?.date, day.date < oldest {
            return "\(date): Older than \(HistoryStore.retentionDays) days"
        }
        return "\(date): \(day.words == 0 ? "No dictations" : wordCountLabel(day.words))"
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }
}
