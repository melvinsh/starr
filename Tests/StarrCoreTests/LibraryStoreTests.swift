import Foundation
import Testing
@testable import StarrCore

struct LibraryStoreTests {
  private func makeDatabase() throws -> (StarrDatabase, URL) {
    let directory = FileManager.default.temporaryDirectory
      .appending(path: "starr-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return (try StarrDatabase(url: directory.appending(path: "test.sqlite")), directory)
  }

  private func item(
    _ id: String,
    type: ItemType,
    name: String? = nil,
    seriesId: String? = nil,
    seasonId: String? = nil,
    index: Int? = nil,
    parentIndex: Int? = nil,
    position: Int64 = 0,
    played: Bool = false,
    lastPlayed: String? = nil,
    created: String? = nil
  ) -> MediaItem {
    MediaItem(
      id: id,
      name: name ?? id,
      type: type,
      sortName: name ?? id,
      seriesId: seriesId,
      seasonId: seasonId,
      indexNumber: index,
      parentIndexNumber: parentIndex,
      runtimeTicks: 1_500_000_000,
      dateCreated: created,
      userData: UserDataSnapshot(
        positionTicks: position,
        played: played,
        lastPlayedDate: lastPlayed
      )
    )
  }

  // MARK: - Pending rule

  @Test func serverSnapshotDoesNotOverwritePendingUserData() async throws {
    let (db, directory) = try makeDatabase()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(db: db)

    var remote = item("ep1", type: .episode, position: 100_000_000)
    try await store.replaceLibrary(items: [remote])
    var snapshot = try await store.snapshot()
    #expect(snapshot.item(id: "ep1")?.userData.positionTicks == 100_000_000)
    #expect(try await store.pendingCount() == 0)

    try await store.markPlayback(itemId: "ep1", positionTicks: 400_000_000, played: false)
    #expect(try await store.pendingCount() == 1)

    remote.userData.positionTicks = 50_000_000
    try await store.replaceLibrary(items: [remote])

    snapshot = try await store.snapshot()
    #expect(snapshot.item(id: "ep1")?.userData.positionTicks == 400_000_000)
    #expect(try await store.pendingCount() == 1)
  }

  @Test func serverSnapshotUpdatesNonPendingUserData() async throws {
    let (db, directory) = try makeDatabase()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(db: db)

    var remote = item("ep1", type: .episode, position: 100_000_000)
    try await store.replaceLibrary(items: [remote])

    remote.userData.positionTicks = 250_000_000
    remote.userData.played = true
    try await store.replaceLibrary(items: [remote])

    let snapshot = try await store.snapshot()
    #expect(snapshot.item(id: "ep1")?.userData.positionTicks == 250_000_000)
    #expect(snapshot.item(id: "ep1")?.userData.played == true)
  }

  @Test func serverSnapshotDropsItemsRemovedFromServer() async throws {
    let (db, directory) = try makeDatabase()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(db: db)

    try await store.replaceLibrary(items: [
      item("series1", type: .series),
      item("season1", type: .season, seriesId: "series1", index: 1),
      item("ep1", type: .episode, seriesId: "series1", seasonId: "season1", index: 1),
      item("movie1", type: .movie),
    ])
    try await store.markPlayback(itemId: "ep1", positionTicks: 100_000_000, played: false)

    // The show was deleted on the server; only the movie remains in the snapshot.
    try await store.replaceLibrary(items: [item("movie1", type: .movie)])

    let snapshot = try await store.snapshot()
    #expect(snapshot.item(id: "movie1") != nil)
    #expect(snapshot.item(id: "series1") == nil)
    #expect(snapshot.item(id: "season1") == nil)
    #expect(snapshot.item(id: "ep1") == nil)
    #expect(snapshot.series.isEmpty)
    #expect(snapshot.seasonsBySeries.isEmpty)
    #expect(snapshot.episodesBySeason.isEmpty)

    // The outbox row for the removed episode is preserved.
    #expect(try await store.pendingCount() == 1)
  }

  @Test func markingSeenDropsEpisodeFromContinueWatching() async throws {
    let (db, directory) = try makeDatabase()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(db: db)

    try await store.replaceLibrary(items: [
      item("series1", type: .series),
      item("season1", type: .season, seriesId: "series1", index: 1),
      item(
        "ep1",
        type: .episode,
        seriesId: "series1",
        seasonId: "season1",
        index: 1,
        position: 400_000_000,
        lastPlayed: "2024-01-01T00:00:00Z"
      ),
    ])
    #expect(try await store.snapshot().continueWatching.map(\.id) == ["ep1"])

    try await store.markPlayback(itemId: "ep1", positionTicks: 1_500_000_000, played: true)
    let after = try await store.snapshot()
    #expect(after.continueWatching.isEmpty)
    #expect(after.item(id: "ep1")?.userData.played == true)
  }

  @Test func musicStaysOutOfTheVideoRails() async throws {
    let (db, directory) = try makeDatabase()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(db: db)

    try await store.replaceLibrary(items: [
      item("movie1", type: .movie, name: "A Film"),
      MediaItem(
        id: "album1",
        name: "Blue",
        type: .musicAlbum,
        sortName: "Blue",
        albumArtist: "Miles Davis"
      ),
      MediaItem(
        id: "song1",
        name: "So What",
        type: .audio,
        sortName: "So What",
        albumId: "album1",
        album: "Blue",
        albumArtist: "Miles Davis",
        indexNumber: 1,
        runtimeTicks: 500_000_000
      ),
      MediaItem(
        id: "song2",
        name: "Freddie Freeloader",
        type: .audio,
        sortName: "Freddie Freeloader",
        albumId: "album1",
        album: "Blue",
        albumArtist: "Miles Davis",
        indexNumber: 2
      ),
    ])

    let snapshot = try await store.snapshot()
    #expect(snapshot.movies.map(\.id) == ["movie1"])
    #expect(snapshot.continueWatching.isEmpty)
    #expect(snapshot.recent.map(\.id) == ["movie1"])
    #expect(snapshot.albums.map(\.id) == ["album1"])
    #expect(snapshot.tracksByAlbum["album1"]?.map(\.id) == ["song1", "song2"])
    #expect(snapshot.albumsByArtist["Miles Davis"]?.map(\.id) == ["album1"])
    #expect(snapshot.artistNames == ["Miles Davis"])
  }

  // MARK: - Grouping

  @Test func snapshotGroupsByTypeAndThreshold() async throws {
    let (db, directory) = try makeDatabase()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(db: db)

    let items = [
      item("movie1", type: .movie, position: 400_000_000, played: true, created: "2024-04-01T00:00:00Z"),
      item("series1", type: .series),
      item("season1", type: .season, seriesId: "series1", index: 1, parentIndex: 1),
      item("season2", type: .season, seriesId: "series1", index: 2, parentIndex: 2),
      item("ep1", type: .episode, seriesId: "series1", seasonId: "season1", index: 1, parentIndex: 1, position: 300_000_000, lastPlayed: "2024-01-01T00:00:00Z", created: "2024-02-01T00:00:00Z"),
      item("ep2", type: .episode, seriesId: "series1", seasonId: "season2", index: 1, parentIndex: 2, position: 310_000_000, lastPlayed: "2024-03-01T00:00:00Z", created: "2024-03-01T00:00:00Z"),
    ]
    try await store.replaceLibrary(items: items)
    let snapshot = try await store.snapshot()

    #expect(snapshot.movies.count == 1)
    #expect(snapshot.series.count == 1)
    #expect(snapshot.seasonsBySeries["series1"]?.count == 2)
    #expect(snapshot.episodesBySeason["season1"]?.count == 1)
    #expect(snapshot.episodesBySeason["season2"]?.count == 1)

    // Exactly 30 s is not above the threshold; the played movie and the 30 s episode are excluded.
    #expect(snapshot.continueWatching.count == 1)
    #expect(snapshot.continueWatching.first?.id == "ep2")

    #expect(snapshot.recent.first?.id == "movie1")
    #expect(snapshot.recent.count == 3)
  }
}
