import Foundation

/// Formats how long ago a video was published as one number in its largest whole unit:
/// hours, days, months or years ("5h", "3d", "2mo", "1y").
///
/// Months and years use fixed 30- and 365-day lengths, the same ones `parseRelativeDate`
/// uses to turn "2 months ago" into a `Date`. Calendar arithmetic would turn a parsed
/// "1 year ago" into "11mo".
public enum VideoAge {
    private static let hour: TimeInterval = 3_600
    private static let day: TimeInterval = 86_400
    private static let month: TimeInterval = 30 * day
    private static let year: TimeInterval = 365 * day

    /// The largest whole unit that fits `publishedAt`'s age, as date components with one field
    /// set. Videos less than an hour old count as one hour; future dates return nil.
    public static func components(publishedAt: Date, now: Date = Date()) -> DateComponents? {
        let elapsed = now.timeIntervalSince(publishedAt)
        guard elapsed >= 0 else { return nil }
        if elapsed >= year { return DateComponents(year: Int(elapsed / year)) }
        if elapsed >= month { return DateComponents(month: Int(elapsed / month)) }
        if elapsed >= day { return DateComponents(day: Int(elapsed / day)) }
        return DateComponents(hour: max(1, Int(elapsed / hour)))
    }

    /// Abbreviated, localized label for `publishedAt`'s age ("5h", "3d", "2mo", "1y").
    public static func label(publishedAt: Date, now: Date = Date(), locale: Locale = .autoupdatingCurrent) -> String? {
        guard let parts = components(publishedAt: publishedAt, now: now) else { return nil }
        let formatter = DateComponentsFormatter()
        var calendar = Calendar.current
        calendar.locale = locale
        formatter.calendar = calendar
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = [.year, .month, .day, .hour]
        formatter.maximumUnitCount = 1
        return formatter.string(from: parts)
    }
}
