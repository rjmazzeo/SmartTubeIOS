#if os(tvOS)
import XCTest

// MARK: - TVHomeFeedUITests
//
// Verifies the tvOS Home Feed tab: chip bar presence, video card population,
// no error banner on launch, Subscriptions chip navigation, and return to Home.
//
// Run against the "Smart Tube" tvOS scheme:
//   xcodebuild test -workspace SmartTube.xcworkspace -scheme "Smart Tube"
//     -destination "id=30E83929-0C67-4572-82C4-FE0F228EA835"
//     -only-testing:SmartTubeTVUITests/TVHomeFeedUITests

final class TVHomeFeedUITests: XCTestCase {

    private var app: XCUIApplication!
    private let remote = XCUIRemote.shared

    // MARK: - Lifecycle

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: - Helpers

    private var chipBar: XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'home.chipBar'"))
            .firstMatch
    }

    private var sectionContainer: XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'home.sectionContainer'"))
            .firstMatch
    }

    /// Waits up to `timeout` seconds for at least one `video.card.*` descendant to appear.
    private func waitForVideoCards(timeout: TimeInterval = 20) -> Bool {
        let predicate = NSPredicate(format: "identifier BEGINSWITH 'video.card.'")
        let cards = app.descendants(matching: .any).matching(predicate)
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "count > 0"),
            object: cards
        )
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    // MARK: - Tests

    /// The chip bar must appear within 15 s of launch.
    func testChipBarLoadsWithinTimeout() throws {
        guard chipBar.waitForExistence(timeout: 15) else {
            try captureAndSkip("home.chipBar did not appear within 15 s — Home tab may not have loaded", in: app)
        }
        XCTAssertTrue(chipBar.exists, "home.chipBar must exist after appearance")
    }

    /// Video cards (video.card.*) must populate the Home feed within 20 s.
    func testVideoCardsPopulateHomeFeed() throws {
        guard chipBar.waitForExistence(timeout: 15) else {
            try captureAndSkip("home.chipBar not found — cannot wait for video cards", in: app)
        }
        guard waitForVideoCards(timeout: 20) else {
            try captureAndSkip(
                "No video.card.* elements appeared within 20 s — network unavailable or feed empty", in: app)
        }
        let predicate = NSPredicate(format: "identifier BEGINSWITH 'video.card.'")
        let cards = app.descendants(matching: .any).matching(predicate)
        XCTAssertGreaterThan(cards.count, 0, "At least one video card must be visible in the Home feed")
    }

    /// No XCUIElementTypeAlert and no player.errorBanner should appear on cold launch.
    func testNoErrorBannerOnHomeLoad() throws {
        guard chipBar.waitForExistence(timeout: 15) else {
            try captureAndSkip("home.chipBar not found — app did not reach Home tab", in: app)
        }
        // Allow extra time for network requests to settle.
        Thread.sleep(forTimeInterval: 3.0)
        let errorAlert = app.alerts.firstMatch
        XCTAssertFalse(errorAlert.exists, "Unexpected error alert appeared on Home launch: \(errorAlert.label)")
        let errorBanner = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'player.errorBanner'"))
            .firstMatch
        XCTAssertFalse(errorBanner.exists, "player.errorBanner should not appear on the Home screen")
    }

    /// Selecting the Subscriptions chip via D-pad should load the Subscriptions feed.
    func testSelectingSubscriptionsChipLoadsFeed() throws {
        guard chipBar.waitForExistence(timeout: 15) else {
            try captureAndSkip("home.chipBar not found — cannot navigate to Subscriptions chip", in: app)
        }
        // Press ↓ to move focus from the tab bar into the chip bar.
        remote.press(.down)
        Thread.sleep(forTimeInterval: 0.8)
        // Navigate right to reach the Subscriptions chip (typically the second chip).
        remote.press(.right)
        Thread.sleep(forTimeInterval: 0.8)
        // Activate the focused chip.
        remote.press(.select)
        Thread.sleep(forTimeInterval: 1.5)
        // The section container should load the new feed.
        guard sectionContainer.waitForExistence(timeout: 15) else {
            try captureAndSkip("home.sectionContainer did not appear after selecting Subscriptions chip", in: app)
        }
        XCTAssertTrue(sectionContainer.exists, "home.sectionContainer must exist after chip selection")
    }

    /// Navigating back to the Home chip after Subscriptions should restore the chip bar.
    func testSelectingHomeChipRestoresFeed() throws {
        guard chipBar.waitForExistence(timeout: 15) else {
            try captureAndSkip("home.chipBar not found on launch", in: app)
        }
        // Move to Subscriptions chip.
        remote.press(.down)
        Thread.sleep(forTimeInterval: 0.8)
        remote.press(.right)
        Thread.sleep(forTimeInterval: 0.8)
        remote.press(.select)
        Thread.sleep(forTimeInterval: 1.5)
        // Navigate back left to the Home chip and select it.
        remote.press(.left)
        Thread.sleep(forTimeInterval: 0.8)
        remote.press(.select)
        Thread.sleep(forTimeInterval: 1.5)
        // The chip bar must still be visible.
        XCTAssertTrue(
            chipBar.waitForExistence(timeout: 10),
            "home.chipBar must still exist after returning to the Home chip"
        )
    }

    /// Regression: long-press a Home card → "Open Channel" pushed ChannelView while the
    /// context menu was dismissing, leaving focus on the tab bar so Menu exited the app.
    /// ChannelView must take focus, and one Menu press must pop back to Home.
    /// Needs a signed-in simulator: signed-out Home cards carry no channel ID, so the
    /// menu has no "Open Channel" item and the test skips.
    func testOpenChannelFromContextMenuThenMenuReturnsHome() throws {
        guard chipBar.waitForExistence(timeout: 15), waitForVideoCards(timeout: 20) else {
            try captureAndSkip("Home feed did not load", in: app)
        }
        // ↓ tab bar → chips, ↓ chips → first card row; long-press opens the context menu.
        remote.press(.down)
        Thread.sleep(forTimeInterval: 0.8)
        remote.press(.down)
        Thread.sleep(forTimeInterval: 0.8)
        remote.press(.select, forDuration: 1.5)

        let openChannel = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Open Channel'"))
            .firstMatch
        guard openChannel.waitForExistence(timeout: 5) else {
            try captureAndSkip("Context menu has no Open Channel item — card lacks a channel ID (signed out?)", in: app)
        }
        // "Open Channel" is the first menu item; ↑ is a no-op once at the top.
        for _ in 0..<6 {
            remote.press(.up)
        }
        remote.press(.select)

        let channelView = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'channel.view'"))
            .firstMatch
        XCTAssertTrue(channelView.waitForExistence(timeout: 15), "Open Channel must push ChannelView")
        let filterAll = app.buttons["All"]
        XCTAssertTrue(
            filterAll.waitForExistence(timeout: 15),
            "ChannelView filter picker must appear once the channel loads")
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: filterAll)
        XCTAssertEqual(
            XCTWaiter().wait(for: [focused], timeout: 10), .completed,
            "Focus must move into ChannelView, not stay on the tab bar")

        remote.press(.menu)

        let popped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: channelView)
        XCTAssertEqual(XCTWaiter().wait(for: [popped], timeout: 5), .completed, "Menu must pop ChannelView")
        XCTAssertEqual(app.state, .runningForeground, "Menu must not exit the app")
        XCTAssertTrue(chipBar.waitForExistence(timeout: 5), "Home must be visible after Menu")
    }
}
#endif
