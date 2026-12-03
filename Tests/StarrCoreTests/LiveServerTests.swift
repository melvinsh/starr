import Foundation
import Testing
@testable import StarrCore

/// Runs against a real Jellyfin server only when STARR_LIVE_URL is set.
///
/// Environment:
/// - `STARR_LIVE_URL`: server base URL, e.g. `http://127.0.0.1:8096`.
/// - `STARR_LIVE_USER`: username; defaults to `tester`.
/// - `STARR_LIVE_PASSWORD`: password; defaults to empty.
/// - `STARR_LIVE_HEADERS`: JSON object of extra request headers.
/// - `STARR_LIVE_ITEM_ID`: an item on the server used by the stream and outbox tests.
/// - `STARR_LIVE_WRITE=1`: allows the outbox test to write user data.
@Suite(.serialized)
struct LiveServerTests {
  private static var liveURL: URL? {
    guard let raw = ProcessInfo.processInfo.environment["STARR_LIVE_URL"] else { return nil }
    return URL(string: raw)
  }

  private static var liveEnabled: Bool { liveURL != nil }

  /// Item the stream and outbox tests operate on.
  private static var liveItemId: String? {
    guard let raw = ProcessInfo.processInfo.environment["STARR_LIVE_ITEM_ID"],
      !raw.isEmpty
    else { return nil }
    return raw
  }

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

    #expect(!items.isEmpty)
    #expect(items.allSatisfy { ItemType(rawValue: $0.type) != nil })
  }

  @Test(
    .enabled(
      if: liveEnabled && liveItemId != nil,
      "STARR_LIVE_URL or STARR_LIVE_ITEM_ID not set"
    )
  )
  func rangeFetchReturns206() async throws {
    let session = try await Self.liveSession()
    let client = JellyfinClient()
    await client.setSession(session)

    let wanted = try #require(Self.liveItemId)
    let items = try await client.fetchItems(types: [.episode])
    let demo = try #require(items.first { $0.id == wanted })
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

  @Test(
    .enabled(
      if: writeEnabled && liveItemId != nil,
      "STARR_LIVE_WRITE=1 and STARR_LIVE_ITEM_ID not set"
    )
  )
  func outboxRoundTrip() async throws {
    let session = try await Self.liveSession()
    let client = JellyfinClient()
    await client.setSession(session)

    let itemId = try #require(Self.liveItemId)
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
