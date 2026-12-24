import Foundation
import Testing

@testable import SmartTubeIOSCore

@Suite("Feed max age setting")
struct FeedMaxAgeSettingTests {

    @Test("Defaults to FeedFreshness.defaultMaxAgeMinutes, which is a picker choice")
    func defaultIsAChoice() {
        let settings = AppSettings()
        #expect(settings.feedMaxAgeMinutes == FeedFreshness.defaultMaxAgeMinutes)
        #expect(FeedFreshness.maxAgeChoices.contains(settings.feedMaxAgeMinutes))
    }

    @Test("Settings saved before the field existed decode to the default")
    func missingKeyDecodesToDefault() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(settings.feedMaxAgeMinutes == FeedFreshness.defaultMaxAgeMinutes)
    }

    @Test("A chosen value round-trips through encoding")
    func roundTrips() throws {
        var settings = AppSettings()
        settings.feedMaxAgeMinutes = 30
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded.feedMaxAgeMinutes == 30)
    }

    @Test("Threshold is the minutes in seconds, never below one minute")
    func thresholdSeconds() {
        #expect(FeedFreshness.maxAge(minutes: 15) == 900)
        #expect(FeedFreshness.maxAge(minutes: 0) == 60)
    }
}
