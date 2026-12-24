import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - Profile primitives (multi-account plan, Phase 1)

@Suite("Profile — ProfileID, AccountKind and ProfileStorage")
struct ProfileTests {

    private let documents = URL(fileURLWithPath: "/tmp/docs")

    @Test("signed-out profile keeps the legacy app-wide storage locations")
    func signedOutUsesLegacyLocations() {
        let storage = ProfileStorage(profile: .signedOut)
        #expect(storage.defaultsSuiteName == nil)
        #expect(storage.downloadsDirectory(documents: documents).path == "/tmp/docs/SmartTubeDownloads")
        #expect(storage.iCloudKeyPrefix == "smarttube_")
        #expect(storage.keychainKeyPrefix.isEmpty)
    }

    @Test("account profile namespaces every storage location by its ID")
    func accountProfileIsNamespaced() {
        let storage = ProfileStorage(profile: ProfileID(rawValue: "1234"))
        #expect(storage.defaultsSuiteName == "smarttube.profile.1234")
        #expect(
            storage.downloadsDirectory(documents: documents).path
                == "/tmp/docs/Profiles/1234/SmartTubeDownloads")
        #expect(storage.iCloudKeyPrefix == "smarttube_1234_")
        #expect(storage.keychainKeyPrefix == "1234.")
    }

    @Test("kid profile ID is derived from the parent and is distinct from it")
    func kidProfileID() {
        let parent = ProfileID(rawValue: "1234")
        let kid = ProfileID.kid("abc", parent: parent)
        #expect(kid.rawValue == "1234.kid.abc")
        #expect(kid != parent)
    }

    @Test("only supervised and kid profiles count as child accounts")
    func childKinds() {
        let parent = ProfileID(rawValue: "1")
        #expect(!AccountKind.standard.isChild)
        #expect(AccountKind.supervised.isChild)
        #expect(AccountKind.kidProfile(parent: parent).isChild)
        #expect(AccountKind.kidProfile(parent: parent).parent == parent)
        #expect(AccountKind.supervised.parent == nil)
    }

    @Test("SavedAccount round-trips through JSON, including the kid-profile parent")
    func savedAccountCodable() throws {
        let account = SavedAccount(
            id: .kid("k", parent: ProfileID(rawValue: "p")),
            name: "Kid",
            avatarURL: URL(string: "https://example.com/a.jpg"),
            lastPageId: nil,
            kind: .kidProfile(parent: ProfileID(rawValue: "p")),
            addedAt: Date(timeIntervalSince1970: 1_000)
        )
        let data = try JSONEncoder().encode(account)
        #expect(try JSONDecoder().decode(SavedAccount.self, from: data) == account)
    }

    @Test("ProfileID encodes as a bare JSON string")
    func profileIDEncodesAsString() throws {
        let data = try JSONEncoder().encode(ProfileID(rawValue: "42"))
        #expect(String(decoding: data, as: UTF8.self) == "\"42\"")
    }

    @Test("ActiveProfile posts activeProfileDidChange only when the profile changes")
    func activeProfileNotifiesOnChange() {
        let center = NotificationCenter()
        let active = ActiveProfile()
        var posts = 0
        let token = center.addObserver(forName: .activeProfileDidChange, object: nil, queue: nil) { _ in
            posts += 1
        }
        defer { center.removeObserver(token) }

        let account = ProfileStorage(profile: ProfileID(rawValue: "1"))
        active.activate(account, notificationCenter: center)
        active.activate(account, notificationCenter: center)

        #expect(active.current == account)
        #expect(posts == 1)
    }
}
