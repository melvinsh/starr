import Foundation
import Testing
@testable import StarrCore

/// Runs against a real Jellyfin server only when STARR_LIVE_URL is set.
/// Writes user data only when STARR_LIVE_WRITE=1.
@Suite(.serialized)
struct LiveServerTests {
  private static var liveURL: URL? {
    guard let raw = ProcessInfo.processInfo.environment["STARR_LIVE_URL"] else { return nil }
    return URL(string: raw)
  }

  private static var liveEnabled: Bool { liveURL != nil }

  /// JSON object, e.g. {"CF-Access-Client-Id":"…","CF-Access-Client-Secret":"…"}.
  private static var liveHeaders: [String: String] {
    guard let raw = ProcessInfo.processInfo.environment["STARR_LIVE_HEADERS"],
      let data = raw.data(using: .utf8),
      let headers = try? JSONDecoder().decode([String: String].self, from: data)
    else { return [:] }
    return headers
  }

  private static func liveSession() async throws -> JellyfinSession {
    let env = ProcessInfo.processInfo.environment
    let url = try #require(liveURL)
    return try await JellyfinClient.authenticate(
      serverURL: url,
      username: env["STARR_LIVE_USER"] ?? "tester",
      password: env["STARR_LIVE_PASSWORD"] ?? "",
      deviceId: "starr-live-test",
      customHeaders: liveHeaders
    )
  }

  private static var writeEnabled: Bool {
    liveEnabled && ProcessInfo.processInfo.environment["STARR_LIVE_WRITE"] == "1"
  }

  @Test(.enabled(if: liveEnabled, "STARR_LIVE_URL not set"))
  func libraryCounts() async throws {
    let session = try await Self.liveSession()
    let client = JellyfinClient()
    await client.setSession(session)

    let views = try await client.fetchViews()
    print("views: \(views.map(\.name))")

    let items = try await client.fetchItems(types: ItemType.allCases)
    let movies = items.filter { $0.type == "Movie" }.count
    let series = items.filter { $0.type == "Series" }.count
    print("items=\(items.count) movies=\(movies) series=\(series)")

    #expect(items.count == 300)
    #expect(movies == 7)
    #expect(series == 7)
  }

  @Test(.enabled(if: liveEnabled, "STARR_LIVE_URL not set"))
  func rangeFetchReturns206() async throws {
    let session = try await Self.liveSession()
    let client = JellyfinClient()
    await client.setSession(session)

    let items = try await client.fetchItems(types: [.episode])
    let demo = try #require(items.first { $0.id == "11111111111111111111111111111111" })
    let sourceId = demo.mediaSources?.first?.id

    var request = URLRequest(
      url: Endpoints.streamURL(
        baseURL: session.serverURL,
        itemId: demo.id,
        mediaSourceId: sourceId
      )
    )
    request.setValue("bytes=0-65535", forHTTPHeaderField: "Range")
    Endpoints.apply(
      headers: Endpoints.mergedHeaders(
        custom: session.customHeaders,
        authorization: Endpoints.authHeader(session: session)
      ),
      to: &request
    )

    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 20
    let urlSession = URLSession(configuration: configuration)
    defer { urlSession.invalidateAndCancel() }

    let (data, response) = try await urlSession.data(for: request)
    let http = try #require(response as? HTTPURLResponse)
    #expect(http.statusCode == 206)
    #expect(data.count == 65_536)
  }

  @Test(.enabled(if: writeEnabled, "STARR_LIVE_WRITE=1 not set"))
  func outboxRoundTrip() async throws {
    let session = try await Self.liveSession()
    let client = JellyfinClient()
    await client.setSession(session)

    let itemId = "33333333333333333333333333333333"
    let original = try await client.userData(itemId: itemId)
    let originalPosition = original.playbackPositionTicks ?? 0
    let originalPlayed = original.played ?? false

    let root = FileManager.default.temporaryDirectory
      .appending(path: "starr-live-outbox-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    do {
      let db = try StarrDatabase(url: root.appending(path: "test.sqlite"))
      let store = LibraryStore(db: db)
      try await store.markPlayback(itemId: itemId, positionTicks: 456_000_000, played: false)

      let sync = ProgressSync(db: db, store: store, api: client)
      let result = await sync.flush()
      #expect(result == .success(1))
      #expect(try await store.pendingCount() == 0)

      let remote = try await client.userData(itemId: itemId)
      #expect(remote.playbackPositionTicks == 456_000_000)
      #expect(remote.played == false)
    } catch {
      _ = try? await client.updateUserData(
        itemId: itemId,
        positionTicks: originalPosition,
        played: originalPlayed
      )
      throw error
    }

    _ = try await client.updateUserData(
      itemId: itemId,
      positionTicks: originalPosition,
      played: originalPlayed
    )
    let restored = try await client.userData(itemId: itemId)
    #expect(restored.playbackPositionTicks == originalPosition)
    #expect((restored.played ?? false) == originalPlayed)
  }
}
