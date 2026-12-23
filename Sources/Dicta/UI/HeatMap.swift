import SwiftUI

/// The history window as a small calendar, colored by words per day.
struct HeatMap: View {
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
    private static let maxWords = 7_500
    private static let recordWords = maxWords * 9 / 10
    private static let cellSize: CGFloat = 28
    private static let spacing: CGFloat = 4
    private static let labelHeight: CGFloat = 14
    private static let width = cellSize * 7 + spacing * 6

    var body: some View {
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
            ForEach(0..<leadingBlanks, id: \.self) { _ in
                Color.clear.frame(height: Self.cellSize)
            }
            ForEach(days) { day in
                cell(for: day)
            }
        }
        .frame(width: Self.width)
        .overlay { tooltip }
    }

    private func cell(for day: HistoryStore.DayTotal) -> some View {
        Button {
            onSelect(day.date)
        } label: {
            background(for: day)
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
    @ViewBuilder private var tooltip: some View {
        if let index = days.firstIndex(where: { $0.date == hoveredDay }) {
            let position = leadingBlanks + index
            let step = Self.cellSize + Self.spacing
            let x = CGFloat(position % 7) * step + Self.cellSize / 2
            let rowTop = Self.labelHeight + Self.spacing + CGFloat(position / 7) * step
            Text(description(of: days[index]))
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
        } else {
            RoundedRectangle(cornerRadius: 5).fill(fill(for: day.words))
        }
    }

    private func fill(for words: Int) -> AnyShapeStyle {
        guard let level = Self.levels.last(where: { words >= $0.minWords }) else { return AnyShapeStyle(.quaternary) }
        return AnyShapeStyle(level.color)
    }

    private func description(of day: HistoryStore.DayTotal) -> String {
        let date = day.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        return "\(date): \(day.words == 0 ? "No dictations" : wordCountLabel(day.words))"
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    private var leadingBlanks: Int {
        guard let first = days.first else { return 0 }
        return (calendar.component(.weekday, from: first.date) - calendar.firstWeekday + 7) % 7
    }
}
