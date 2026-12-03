import Foundation
import Testing
@testable import StarrCore

struct DownloadGroupingTests {
  private func item(
    _ id: String,
    type: ItemType,
    name: String? = nil,
    sortName: String? = nil,
    seriesId: String? = nil,
    seriesName: String? = nil,
    seasonId: String? = nil,
    albumId: String? = nil,
    album: String? = nil,
    albumArtist: String? = nil,
    index: Int? = nil,
    parentIndex: Int? = nil
  ) -> MediaItem {
    MediaItem(
      id: id,
      name: name ?? id,
      type: type,
      sortName: sortName ?? name ?? id,
      seriesId: seriesId,
      seasonId: seasonId,
      seriesName: seriesName,
      albumId: albumId,
      album: album,
      albumArtist: albumArtist,
      indexNumber: index,
      parentIndexNumber: parentIndex
    )
  }

  private func snapshot(
    _ itemId: String,
    state: DownloadState = .completed,
    bytes: Int64 = 100,
    total: Int64 = 100
  ) -> DownloadSnapshot {
    DownloadSnapshot(
      itemId: itemId,
      state: state,
      bytesDownloaded: bytes,
      totalBytes: total,
      createdAt: Date(timeIntervalSince1970: 1)
    )
  }

  @Test func episodesGroupBySeriesInSeasonAndEpisodeOrder() throws {
    let library = [
      item("show1", type: .series, name: "A Show"),
      item("ep2", type: .episode, name: "Second", seriesId: "show1", index: 2, parentIndex: 1),
      item("ep1", type: .episode, name: "First", seriesId: "show1", index: 1, parentIndex: 1),
      item("ep4", type: .episode, name: "Fourth", seriesId: "show1", index: 1, parentIndex: 2),
    ]

    let groups = DownloadGrouping.groups(
      downloads: [snapshot("ep2"), snapshot("ep4"), snapshot("ep1")],
      items: Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
    )

    let group = try #require(groups.first)
    #expect(groups.count == 1)
    #expect(group.kind == .series)
    #expect(group.id == "series:show1")
    #expect(group.title == "A Show")
    #expect(group.parent?.id == "show1")
    #expect(group.entries.map(\.id) == ["ep1", "ep2", "ep4"])
  }

  @Test func tracksGroupByAlbumWithArtistAndTrackOrder() throws {
    let library = [
      item("album1", type: .musicAlbum, name: "An Album", albumArtist: "An Artist"),
      item("track2", type: .audio, name: "Second", albumId: "album1", album: "An Album", index: 2),
      item("track1", type: .audio, name: "First", albumId: "album1", album: "An Album", index: 1),
    ]

    let groups = DownloadGrouping.groups(
      downloads: [snapshot("track2"), snapshot("track1")],
      items: Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
    )

    let group = try #require(groups.first)
    #expect(groups.count == 1)
    #expect(group.kind == .album)
    #expect(group.id == "album:album1")
    #expect(group.title == "An Album")
    #expect(group.subtitle == "An Artist")
    #expect(group.entries.map(\.id) == ["track1", "track2"])
  }

  @Test func moviesAndOrphanedDownloadsStaySeparate() {
    let library = [
      item("movie1", type: .movie, name: "Zulu", sortName: "Zulu"),
      item("movie2", type: .movie, name: "Alpha", sortName: "Alpha"),
    ]

    let groups = DownloadGrouping.groups(
      downloads: [snapshot("movie1"), snapshot("movie2"), snapshot("gone")],
      items: Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
    )

    #expect(groups.map(\.kind) == [.movie, .movie, .other])
    #expect(groups.map(\.title) == ["Alpha", "Zulu", "gone"])
    #expect(groups.allSatisfy { $0.entries.count == 1 })
    #expect(groups.last?.kind == .other)
  }

  @Test func missingParentStillGroupsByEpisodeSeriesMetadata() throws {
    let library = [
      item("ep1", type: .episode, name: "First", seriesId: "show1", seriesName: "A Show"),
      item("ep2", type: .episode, name: "Second", seriesId: "show1", seriesName: "A Show"),
    ]

    let groups = DownloadGrouping.groups(
      downloads: [snapshot("ep1"), snapshot("ep2")],
      items: Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
    )

    let group = try #require(groups.first)
    #expect(group.title == "A Show")
    #expect(group.parent == nil)
    #expect(group.entries.map(\.id) == ["ep1", "ep2"])
  }

  @Test func searchMatchesAlbumArtistAndKeepsTheWholeGroup() throws {
    let library = [
      item("album1", type: .musicAlbum, name: "An Album", albumArtist: "Hidden Artist"),
      item("track1", type: .audio, name: "First", albumId: "album1", album: "An Album", index: 1),
      item("track2", type: .audio, name: "Second", albumId: "album1", album: "An Album", index: 2),
    ]

    let groups = DownloadGrouping.groups(
      downloads: [snapshot("track1"), snapshot("track2")],
      items: Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) }),
      searchText: "hidden artist"
    )

    let group = try #require(groups.first)
    #expect(group.entries.map(\.id) == ["track1", "track2"])
  }

  @Test func groupAggregatesCountsAndBytesAcrossStates() throws {
    let library = [
      item("show1", type: .series, name: "A Show"),
      item("ep1", type: .episode, name: "First", seriesId: "show1", index: 1, parentIndex: 1),
      item("ep2", type: .episode, name: "Second", seriesId: "show1", index: 2, parentIndex: 1),
      item("ep3", type: .episode, name: "Third", seriesId: "show1", index: 3, parentIndex: 1),
    ]

    let groups = DownloadGrouping.groups(
      downloads: [
        snapshot("ep1", state: .completed, bytes: 100, total: 100),
        snapshot("ep2", state: .downloading, bytes: 40, total: 100),
        snapshot("ep3", state: .failed, bytes: 10, total: 100),
      ],
      items: Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
    )

    let group = try #require(groups.first)
    #expect(group.itemCount == 3)
    #expect(group.completedCount == 1)
    #expect(group.activeCount == 1)
    #expect(group.failedCount == 1)
    #expect(group.bytesDownloaded == 150)
    #expect(group.totalBytes == 300)
    #expect(abs(group.progress - 0.5) < 0.0001)
    #expect(!group.isComplete)
  }
}
