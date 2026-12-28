import Foundation
import Testing
@testable import Dicta

@Suite struct HeatMapTests {
    @Test(arguments: [1, 2]) func gridCentersTheMonthInFullWeeks(firstWeekday: Int) throws {
        var calendar = Calendar(identifier: .gregorian)
        // Has daylight saving time changes.
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.firstWeekday = firstWeekday
        // Enough years for every month to start on every weekday.
        for year in 2024...2051 { for month in 1...12 {
            let day = try #require(calendar.date(from: DateComponents(year: year, month: month, day: 15)))
            let dates = HeatMap.dates(aroundMonthOf: day, calendar: calendar)
            #expect(Set(dates).count == 42)
            #expect(calendar.component(.weekday, from: dates[0]) == firstWeekday)
            #expect(dates.allSatisfy { $0 == calendar.startOfDay(for: $0) })
            let days = try #require(calendar.range(of: .day, in: .month, for: day))
            #expect(dates.filter { calendar.component(.month, from: $0) == month }.count == days.count)
            #expect(dates[7..<35].filter { calendar.component(.month, from: $0) == month }.count >= 25)
        } }
    }
}
