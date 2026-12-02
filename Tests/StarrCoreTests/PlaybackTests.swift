import Foundation
import Testing
@testable import StarrCore

struct PlaybackRulesTests {
  @Test func resumeDecision() {
    let duration: Int64 = 1_500 * 10_000_000 // 25 minutes
    #expect(PlaybackRules.startPositionSeconds(positionTicks: 0, durationTicks: duration, played: false, resume: true) == 0)
    #expect(PlaybackRules.startPositionSeconds(positionTicks: 290_000_000, durationTicks: duration, played: false, resume: true) == 29)
    #expect(PlaybackRules.startPositionSeconds(positionTicks: duration - 200_000_000, durationTicks: duration, played: false, resume: true) == 0)
    #expect(PlaybackRules.startPositionSeconds(positionTicks: 600_000_000, durationTicks: duration, played: true, resume: true) == 0)
    #expect(PlaybackRules.startPositionSeconds(positionTicks: 600_000_000, durationTicks: nil, played: false, resume: true) == 60)
    #expect(PlaybackRules.startPositionSeconds(positionTicks: 600_000_000, durationTicks: duration, played: false, resume: false) == 0)
  }

  @Test func playedThreshold() {
    #expect(!PlaybackRules.played(positionTicks: 899, durationTicks: 1000))
    #expect(PlaybackRules.played(positionTicks: 900, durationTicks: 1000))
    #expect(!PlaybackRules.played(positionTicks: 100, durationTicks: 0))
  }
}

struct PlaybackPayloadTests {
  private func object<T: Encodable>(_ value: T) throws -> [String: Any] {
    let data = try JSONEncoder().encode(value)
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  @Test func startPayloadUsesPascalCaseAndDirectPlay() throws {
    let payload = PlaybackStartPayload(
      itemId: "item",
      mediaSourceId: "source",
      playSessionId: "session",
      positionTicks: 123,
      isPaused: false
    )
    let json = try object(payload)
    #expect(json["ItemId"] as? String == "item")
    #expect(json["MediaSourceId"] as? String == "source")
    #expect(json["PlaySessionId"] as? String == "session")
    #expect(json["PositionTicks"] as? Int64 == 123)
    #expect(json["CanSeek"] as? Bool == true)
    #expect(json["IsPaused"] as? Bool == false)
    #expect(json["IsMuted"] as? Bool == false)
    #expect(json["PlayMethod"] as? String == "DirectPlay")
  }

  @Test func progressPayloadCarriesPaused() throws {
    let payload = PlaybackProgressPayload(
      itemId: "item",
      mediaSourceId: nil,
      playSessionId: "session",
      positionTicks: 456,
      isPaused: true
    )
    let json = try object(payload)
    #expect(json["ItemId"] as? String == "item")
    #expect(json["PositionTicks"] as? Int64 == 456)
    #expect(json["IsPaused"] as? Bool == true)
    #expect(json["PlayMethod"] as? String == "DirectPlay")
    #expect(json["MediaSourceId"] == nil)
  }

  @Test func stopPayloadHasFailedFalse() throws {
    let payload = PlaybackStopPayload(
      itemId: "item",
      mediaSourceId: "source",
      playSessionId: "session",
      positionTicks: 789
    )
    let json = try object(payload)
    #expect(json["ItemId"] as? String == "item")
    #expect(json["PositionTicks"] as? Int64 == 789)
    #expect(json["Failed"] as? Bool == false)
    #expect(json["PlayMethod"] == nil)
  }
}

// MARK: - ProgressSync

struct ProgressSyncTests {
  private func makeStore() throws -> (LibraryStore, StarrDatabase, URL) {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "starr-sync-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let db = try StarrDatabase(url: root.appending(path: "test.sqlite"))
    return (LibraryStore(db: db), db, root)
  }

  private func item(_ id: String) -> MediaItem {
    MediaItem(id: id, name: id, type: .episode, sortName: id, runtimeTicks: 1_500_000_000)
  }

  private func userData(position: Int64, played: Bool = false) throws -> UserItemDataDto {
    let json = #"{"PlaybackPositionTicks":\#(position),"Played":\#(played),"PlayCount":2}"#
    return try JSONDecoder().decode(UserItemDataDto.self, from: Data(json.utf8))
  }

  @Test func successfulFlushClearsPending() async throws {
    let (store, db, root) = try makeStore()
    defer { try? FileManager.default.removeItem(at: root) }
    try await store.replaceLibrary(items: [item("ep1")])
    try await store.markPlayback(itemId: "ep1", positionTicks: 456_000_000, played: false)

    let api = MockJellyfinAPI()
    await api.setUserDataResult(.success(try userData(position: 456_000_000)))
    let sync = ProgressSync(db: db, store: store, api: api)

    let result = await sync.flush()
    #expect(result == .success(1))
    #expect(try await store.pendingCount() == 0)

    let snapshot = try await store.snapshot()
    #expect(snapshot.item(id: "ep1")?.userData.positionTicks == 456_000_000)
    #expect(await api.updateCount == 1)
    #expect(await api.lastUpdate?.itemId == "ep1")
    #expect(await api.lastUpdate?.positionTicks == 456_000_000)
  }

  @Test func failedFlushKeepsPending() async throws {
    let (store, db, root) = try makeStore()
    defer { try? FileManager.default.removeItem(at: root) }
    try await store.replaceLibrary(items: [item("ep1")])
    try await store.markPlayback(itemId: "ep1", positionTicks: 123, played: false)

    let api = MockJellyfinAPI()
    await api.setUserDataResult(.failure(JellyfinError.network("offline")))
    let sync = ProgressSync(db: db, store: store, api: api)

    let result = await sync.flush()
    if case .success = result {
      Issue.record("expected failure")
    }
    #expect(try await store.pendingCount() == 1)
    let snapshot = try await store.snapshot()
    #expect(snapshot.item(id: "ep1")?.userData.positionTicks == 123)
  }

  @Test func progressAdvancedDuringFlightStaysPending() async throws {
    let (store, db, root) = try makeStore()
    defer { try? FileManager.default.removeItem(at: root) }
    try await store.replaceLibrary(items: [item("ep1")])
    try await store.markPlayback(itemId: "ep1", positionTicks: 100_000_000, played: false)

    let api = MockJellyfinAPI()
    await api.setUserDataResult(.success(try userData(position: 100_000_000)))
    await api.setWaitsForRelease(true)
    let sync = ProgressSync(db: db, store: store, api: api)

    let flushTask = Task { await sync.flush() }
    while await api.updateCount == 0 {
      try? await Task.sleep(for: .milliseconds(10))
    }

    try await Task.sleep(for: .milliseconds(20))
    try await store.markPlayback(itemId: "ep1", positionTicks: 200_000_000, played: false)
    await api.release()

    let result = await flushTask.value
    #expect(result == .success(1))
    #expect(try await store.pendingCount() == 1)
    let snapshot = try await store.snapshot()
    #expect(snapshot.item(id: "ep1")?.userData.positionTicks == 200_000_000)
  }

  @Test func markPlaybackWritesPendingRow() async throws {
    let (store, _, root) = try makeStore()
    defer { try? FileManager.default.removeItem(at: root) }
    try await store.replaceLibrary(items: [item("ep1")])
    try await store.markPlayback(itemId: "ep1", positionTicks: 42_000_000, played: false)

    let rows = try await store.pendingRows()
    #expect(rows.count == 1)
    #expect(rows.first?.positionTicks == 42_000_000)
    #expect(rows.first?.played == false)
  }
}

// MARK: - Mock API

actor MockJellyfinAPI: JellyfinAPI {
  struct Update: Sendable, Equatable {
    let itemId: String
    let positionTicks: Int64
    let played: Bool
  }

  private var result: Result<UserItemDataDto, Error> = .failure(JellyfinError.network("unset"))
  private(set) var updateCount = 0
  private(set) var lastUpdate: Update?
  private var waitsForRelease = false
  private var gate: CheckedContinuation<Void, Never>?

  func setUserDataResult(_ result: Result<UserItemDataDto, Error>) {
    self.result = result
  }

  func setWaitsForRelease(_ value: Bool) {
    waitsForRelease = value
  }

  func release() {
    gate?.resume()
    gate = nil
  }

  func fetchViews() async throws -> [LibraryView] { [] }

  func fetchItems(types: [ItemType]) async throws -> [ItemDto] { [] }

  func userData(itemId: String) async throws -> UserItemDataDto {
    switch result {
    case .success(let dto): return dto
    case .failure(let error): throw error
    }
  }

  func updateUserData(itemId: String, positionTicks: Int64, played: Bool) async throws -> UserItemDataDto {
    updateCount += 1
    lastUpdate = Update(itemId: itemId, positionTicks: positionTicks, played: played)
    if waitsForRelease {
      await withCheckedContinuation { continuation in
        gate = continuation
      }
    }
    switch result {
    case .success(let dto): return dto
    case .failure(let error): throw error
    }
  }

  func reportStart(_ payload: PlaybackStartPayload) async throws {}
  func reportProgress(_ payload: PlaybackProgressPayload) async throws {}
  func reportStop(_ payload: PlaybackStopPayload) async throws {}
}
