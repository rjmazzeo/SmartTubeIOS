import Foundation

// MARK: - FeedFreshness
//
// How long a loaded feed (Home shelves, a Browse section) may be shown before it is
// reloaded. Apple TV apps stay resident for days, so without this the feed would only
// change on sign-in or account switch. The user picks the age in Settings
// (`AppSettings.feedMaxAgeMinutes`).

public enum FeedFreshness {
    /// Minutes offered by the Settings picker.
    public static let maxAgeChoices: [Int] = [1, 5, 15, 30, 60]
    /// Default for `AppSettings.feedMaxAgeMinutes`.
    public static let defaultMaxAgeMinutes = 5

    /// The staleness threshold for `minutes`, in seconds.
    public static func maxAge(minutes: Int) -> TimeInterval {
        TimeInterval(max(minutes, 1) * 60)
    }
}

public extension Notification.Name {
    /// Posted when the user leaves Settings after changing something, so loaded feeds
    /// drop their contents and reload under the new settings.
    static let feedSettingsDidChange = Notification.Name("com.smarttube.feedSettingsDidChange")
}
