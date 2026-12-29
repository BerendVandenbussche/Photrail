import Foundation

/// When the Year in Travel is out: from December 15 through January 15, so it stays something
/// to look forward to. Late enough to hold nearly the whole year, and with two weeks of January
/// for the trips around New Year. Afterwards it's in the Me tab, with the other years.
enum YearRecapSeason {
    /// December 15 at 19:00 for the notification; the recap itself is there all that day.
    private static let openingDay = 15
    private static let closingDay = 15
    private static let notificationHour = 19

    /// The year whose recap is out on this date, or nil for the rest of the year. In January
    /// that's the year just ended.
    static func year(on date: Date, calendar: Calendar = .current) -> Int? {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        if month == 12, day >= openingDay { return year }
        if month == 1, day <= closingDay { return year - 1 }
        return nil
    }

    /// The most recent year whose recap has come out, whether or not its season is over.
    static func latestYear(on date: Date, calendar: Calendar = .current) -> Int {
        year(on: date, calendar: calendar) ?? calendar.component(.year, from: date) - 1
    }

    /// When the notification for a year's recap goes out.
    static func notificationDate(for year: Int, calendar: Calendar = .current) -> Date? {
        calendar.date(from: DateComponents(year: year, month: 12, day: openingDay, hour: notificationHour))
    }

    /// The recap to notify about: the one that's out, else the next one, planned ahead so that
    /// it arrives even when the app isn't opened in December.
    static func yearToNotify(on date: Date, calendar: Calendar = .current) -> Int {
        year(on: date, calendar: calendar) ?? calendar.component(.year, from: date)
    }
}
