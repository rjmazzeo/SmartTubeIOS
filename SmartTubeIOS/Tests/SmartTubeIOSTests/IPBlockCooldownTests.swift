import Foundation
import Testing

@testable import SmartTubeIOSCore

@Suite("IP block cool-down")
struct IPBlockCooldownTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000)

    @Test("inactive until a block is recorded")
    func inactiveByDefault() {
        #expect(!IPBlockCooldown().isActive(at: start))
    }

    @Test("active for the cool-down window after a block, then inactive")
    func activeForDuration() {
        var cooldown = IPBlockCooldown()
        cooldown.record(at: start)
        #expect(cooldown.isActive(at: start))
        #expect(cooldown.isActive(at: start.addingTimeInterval(IPBlockCooldown.duration - 1)))
        #expect(!cooldown.isActive(at: start.addingTimeInterval(IPBlockCooldown.duration)))
    }

    @Test("a second block restarts the window")
    func secondBlockExtends() {
        var cooldown = IPBlockCooldown()
        cooldown.record(at: start)
        let later = start.addingTimeInterval(IPBlockCooldown.duration - 10)
        cooldown.record(at: later)
        #expect(cooldown.isActive(at: start.addingTimeInterval(IPBlockCooldown.duration + 10)))
    }
}
