import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Child accounts (multi-account plan, Phase 8)
//
// Detection of Family Link children from accounts_list, and the "YouTube approves each video
// for a child first" check. Fixtures mirror the shape captured live on 2026-12-23.

private final class PlayerStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responseBody = Data("{}".utf8)
    nonisolated(unsafe) static var statusCode = 200
    nonisolated(unsafe) static var playerRequests: [(headers: [String: String], body: [String: Any])] = []

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        if url.path.hasSuffix("/player") {
            let data = request.httpBody ?? request.httpBodyStream.map(Self.read) ?? Data()
            let body = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            Self.playerRequests.append((request.allHTTPHeaderFields ?? [:], body))
        }
        let response = HTTPURLResponse(
            url: url, statusCode: Self.statusCode, httpVersion: "HTTP/1.1", headerFields: nil)
        if let response { client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed) }
        client?.urlProtocol(self, didLoad: Self.responseBody)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

private func childItem() -> [String: Any] {
    [
        "accountName": ["simpleText": "Kid"],
        "allowedAccesses": ["KIDS_ALLOWED_ACCESS_BROADER_YT"],
        "serviceEndpoint": [
            "selectActiveIdentityEndpoint": [
                "supportedTokens": [
                    [
                        "accountStateToken": [
                            "obfuscatedGaiaId": "2",
                            "registeredGaiaServices": ["REGISTERED_GAIA_SERVICES_IS_UNICORN_CHILD_ACCOUNT"],
                        ]
                    ],
                    ["ulpIdToken": ["ulpId": "2", "parentId": "1"]],
                ]
            ]
        ],
    ]
}

private func parentItem() -> [String: Any] {
    [
        "accountName": ["simpleText": "Parent"],
        "canSuperviseInForceKidsMode": true,
        "serviceEndpoint": [
            "selectActiveIdentityEndpoint": [
                "supportedTokens": [["accountStateToken": ["obfuscatedGaiaId": "1", "hasChannel": true]]]
            ]
        ],
    ]
}

@Suite("Child accounts — detection")
struct ChildAccountDetectionTests {

    @Test("a Family Link child is supervised; a parent who can supervise is not")
    func detectsChild() {
        #expect(AccountKind.isSupervised(accountItem: childItem()))
        #expect(!AccountKind.isSupervised(accountItem: parentItem()))
    }

    @Test("either marker alone identifies a child")
    func eitherMarker() {
        var accessOnly = childItem()
        accessOnly["serviceEndpoint"] = nil
        #expect(AccountKind.isSupervised(accountItem: accessOnly))

        var serviceOnly = childItem()
        serviceOnly["allowedAccesses"] = nil
        #expect(AccountKind.isSupervised(accountItem: serviceOnly))
    }

    @Test("the saved kind is read synchronously at launch")
    func storedKind() async throws {
        let suite = "test-child-kind-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let registry = AccountRegistry(suiteName: suite, keychainService: "test-child-kind-kc")
        let kid = ProfileID(rawValue: "kid-\(UUID().uuidString)")
        await registry.upsert(SavedAccount(id: kid, name: "Kid", kind: .supervised))

        #expect(AccountRegistry.storedKind(of: kid, in: defaults) == .supervised)
        #expect(AccountRegistry.storedKind(of: ProfileID(rawValue: "unknown"), in: defaults) == .standard)
    }
}

@Suite("Child accounts — playback check", .serialized)
struct ChildPlaybackCheckTests {

    private func makeAPI(authToken: String?, response: [String: Any], status: Int = 200) throws -> InnerTubeAPI {
        PlayerStubURLProtocol.responseBody = try JSONSerialization.data(withJSONObject: response)
        PlayerStubURLProtocol.statusCode = status
        PlayerStubURLProtocol.playerRequests = []
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PlayerStubURLProtocol.self]
        return InnerTubeAPI(authToken: authToken, session: URLSession(configuration: config))
    }

    @Test("only an OK playability status allows playback")
    func parsing() {
        #expect(PlaybackPermission(playerResponse: ["playabilityStatus": ["status": "OK"]]) == .allowed)
        #expect(
            PlaybackPermission(playerResponse: ["playabilityStatus": ["status": "LOGIN_REQUIRED", "reason": "No"]])
                == .blocked(reason: "No"))
        #expect(PlaybackPermission(playerResponse: [:]) == .blocked(reason: nil))
    }

    @Test("asks as the account, without the content-check overrides")
    func requestShape() async throws {
        let api = try makeAPI(authToken: "child-token", response: ["playabilityStatus": ["status": "OK"]])

        let permission = try await api.checkAccountPlaybackPermission(videoId: "abc")

        #expect(permission == .allowed)
        let request = try #require(PlayerStubURLProtocol.playerRequests.last)
        #expect(request.headers["Authorization"] == "Bearer child-token")
        #expect(request.body["videoId"] as? String == "abc")
        #expect(request.body["racyCheckOk"] == nil)
        #expect(request.body["contentCheckOk"] == nil)
    }

    @Test("passes on YouTube's refusal")
    func blocked() async throws {
        let api = try makeAPI(
            authToken: "child-token",
            response: ["playabilityStatus": ["status": "UNPLAYABLE", "reason": "Not for kids"]])
        #expect(try await api.checkAccountPlaybackPermission(videoId: "abc") == .blocked(reason: "Not for kids"))
    }

    @Test("fails without a token and on HTTP errors, so the caller fails closed")
    func failures() async throws {
        let signedOut = try makeAPI(authToken: nil, response: ["playabilityStatus": ["status": "OK"]])
        await #expect(throws: APIError.self) { try await signedOut.checkAccountPlaybackPermission(videoId: "abc") }
        #expect(PlayerStubURLProtocol.playerRequests.isEmpty)

        let failing = try makeAPI(authToken: "child-token", response: [:], status: 500)
        await #expect(throws: APIError.self) { try await failing.checkAccountPlaybackPermission(videoId: "abc") }
    }
}

@MainActor
@Suite("Child accounts — profile kind follows the active account", .serialized)
struct ChildAccountKindSwitchTests {

    @Test("switching to a child sets the kind; a standard account clears it")
    func kindFollowsSwitch() async {
        let suite = "test-child-switch-\(UUID().uuidString)"
        let kid = ProfileID(rawValue: "kid-\(UUID().uuidString)")
        let adult = ProfileID(rawValue: "adult-\(UUID().uuidString)")
        let registry = AccountRegistry(suiteName: suite, keychainService: TokenManager.defaultKeychainService)
        await registry.upsert(SavedAccount(id: kid, name: "Kid", kind: .supervised))
        await registry.upsert(SavedAccount(id: adult, name: "Adult"))
        let auth = AuthService(registry: registry, webCookies: WebSessionCookies(includesWebKit: false))

        await auth.activate(profile: kid)
        #expect(ActiveProfile.shared.kind == .supervised)

        await auth.activate(profile: adult)
        #expect(ActiveProfile.shared.kind == .standard)

        await auth.activate(profile: .signedOut)
        #expect(ActiveProfile.shared.kind == .standard)
        for id in [kid, adult] {
            TokenManager.deleteAll(profile: id)
            UserDefaults.standard.removePersistentDomain(forName: ProfileStorage(profile: id).defaultsSuiteName ?? "")
        }
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    @Test("detection from accounts_list updates the saved account and the active kind")
    func detectionRecordsKind() async {
        let suite = "test-child-detect-\(UUID().uuidString)"
        let kid = ProfileID(rawValue: "kid-\(UUID().uuidString)")
        let registry = AccountRegistry(suiteName: suite, keychainService: TokenManager.defaultKeychainService)
        await registry.upsert(SavedAccount(id: kid, name: "Kid"))
        let auth = AuthService(registry: registry, webCookies: WebSessionCookies(includesWebKit: false))
        await auth.activate(profile: kid)
        #expect(ActiveProfile.shared.kind == .standard)

        await auth.recordActiveAccountDetails(kind: .supervised)

        #expect(ActiveProfile.shared.kind == .supervised)
        #expect(await registry.account(for: kid)?.kind == .supervised)
        await auth.activate(profile: .signedOut)
        TokenManager.deleteAll(profile: kid)
        UserDefaults.standard.removePersistentDomain(forName: ProfileStorage(profile: kid).defaultsSuiteName ?? "")
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
}
